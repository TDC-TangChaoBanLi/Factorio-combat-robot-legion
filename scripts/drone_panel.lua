--[[
  无人机只读面板（点击无人机打开）。

  打开方式：点击无人机 -> on_gui_opened。
    无人机 operable = true，但这里立刻 `player.opened = nil` 把原版蜘蛛 GUI 关掉，
    再打开本面板 —— 所以玩家仍然看不到/碰不到弹药与自动武器切换。

  面板挂在 player.gui.left；点关闭按钮、或打开其它 GUI 时收起。
  注意：不要用 on_selected_entity_changed，那个事件是"鼠标悬停高亮"，
  面板会跟着鼠标出现/消失，无法点击。

  内容：
    - 机型名（标题）、当前模式、生命条
    - 武器（只读：名称 / mk / 伤害 / 射程；没有弹药）
    - 攻击集结数量（攻击模式）
    - 四个模式按钮（仅机主或同势力）
    - 关闭按钮
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local A = require("prototypes/config/apply")
local Deploy = require("scripts/deploy")
local AI = require("scripts/ai")
local UI = require("scripts/ui")
local PatrolView = require("scripts/patrol_view")
local Targeting = require("scripts/targeting")

local M = {}

local FRAME = "crot-droneui-frame"
local PREFIX = "crot-droneui-"
local MODE_PREFIX = PREFIX .. "mode-"

-- ============================================================
-- 小工具
-- ============================================================

local function entity_of(unit_number, record)
  local group = storage.crot.group[record.group_key]
  local entity = group and group.member[unit_number]
  if entity and entity.valid then return entity end
  return nil
end

--- 权限：港口/无人主编组（player_index == 0）同势力可操作；否则仅机主。
local function can_command(player, record)
  if not (player and player.valid) then return false end
  if record.player_index == 0 then return player.force.name == record.force_name end
  return record.player_index == player.index
end

local function health_text(entity)
  return {
    "crot.drone-health",
    math.floor(entity.health + 0.5),
    math.floor(entity.max_health + 0.5),
  }
end

local function health_ratio(entity)
  if entity.max_health <= 0 then return 0 end
  return entity.health / entity.max_health
end

--- 本机型的武器（只读）：基础伤害 + 加成伤害 = 最终伤害（含品质弹药倍率）
local function weapon_rows(record, entity)
  local rows = {}
  local quality = (entity and entity.quality and entity.quality.name) or "normal"
  local quality_mult = Models.quality_damage_multiplier(quality)

  for _, weapon in ipairs(B.model_guns[record.model]) do
    local base = B.guns[weapon].damage
    local normal_total = A.gun_damage(weapon, record.mk)
    local total = math.floor(normal_total * quality_mult + 0.5)
    rows[#rows + 1] = {
      weapon = weapon,
      name = Models.weapon_locale(weapon),
      mk = Models.MK_LEVEL[record.mk] or 1,
      base = base,
      bonus = total - base,
      damage = total,
      damage_type = { "crot.damage-" .. B.guns[weapon].damage_type },
      range = B.guns[weapon].range,
      quality = quality,
    }
  end
  return rows
end

local function weapon_caption(row)
  return {
    "crot.drone-weapon-line",
    { row.name }, row.mk, row.base, row.bonus, row.damage, row.damage_type, row.range,
  }
end

-- ============================================================
-- 渲染
-- ============================================================

function M.render(frame, player, record, entity)
  local ratio = health_ratio(entity)

  UI.label(frame, PREFIX .. "mode",
    { "crot.drone-mode", { "crot.mode-" .. record.mode } }, UI.COLOR.normal)

  UI.label(frame, PREFIX .. "health", health_text(entity), UI.health_color(ratio))
  UI.progress(frame, PREFIX .. "bar", ratio)

  UI.separator(frame)
  UI.label(frame, PREFIX .. "weapons-heading", { "crot.drone-weapons-heading" }, UI.COLOR.muted)

  for _, row in ipairs(weapon_rows(record, entity)) do
    UI.label(frame, PREFIX .. "weapon-" .. row.weapon, weapon_caption(row), UI.COLOR.normal)
  end

  UI.separator(frame)
  local allowed = can_command(player, record)
  UI.mode_buttons(frame, MODE_PREFIX, record.mode, allowed)
  if not allowed then
    UI.label(frame, PREFIX .. "owner", { "crot.drone-not-owner" }, UI.COLOR.muted)
  end

  if record.mode == "attack" then
    local source = record.attack_gather and { "crot.drone-gather-port" } or { "crot.drone-gather-global" }
    UI.label(frame, PREFIX .. "gather",
      { "crot.drone-gather", AI.attack_gather(record), source }, UI.COLOR.accent)

    if record.attack_done then
      UI.label(frame, PREFIX .. "attack-done", { "crot.drone-attack-done" }, UI.COLOR.warn)
    elseif record.sortie then
      UI.label(frame, PREFIX .. "attack-remaining",
        { "crot.drone-attack-remaining", #record.sortie.targets }, UI.COLOR.accent)
    end
  elseif record.mode == "defend" then
    UI.label(frame, PREFIX .. "defend-radius",
      { "crot.drone-defend-radius", Targeting.aggro_radius() }, UI.COLOR.accent)
  elseif record.mode == "move" then
    UI.label(frame, PREFIX .. "move", { "crot.mode-move" }, UI.COLOR.accent)
  end

  if #record.waypoints > 0 then
    frame.add({
      type = "button",
      name = PREFIX .. "patrol",
      caption = record.patrol_active and { "crot.drone-patrol-stop" } or { "crot.drone-patrol-start" },
    })
  end

  UI.label(frame, PREFIX .. "ammo-note", { "crot.drone-readonly" }, UI.COLOR.muted)
  frame.add({ type = "button", name = PREFIX .. "close", caption = { "crot.drone-close" } })
end

-- ============================================================
-- 打开 / 关闭 / 重绘
-- ============================================================

local function close(player)
  local frame = player.gui.left[FRAME]
  if frame and player.opened == frame then
    player.opened = nil
  end

  UI.close(player, FRAME)

  local open_state = storage.crot.ui[player.index]
  if open_state and open_state.kind == "drone" then storage.crot.ui[player.index] = nil end
end

local function rebuild(player)
  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "drone") then return end

  local record = storage.crot.drone[open_state.unit_number]
  local entity = record and entity_of(open_state.unit_number, record)
  local frame = player.gui.left[FRAME]

  if not (record and entity and frame) then
    close(player)
    return
  end

  frame.clear()
  M.render(frame, player, record, entity)
end

local function open(player, record, entity)
  local frame = player.gui.left[FRAME]
  if not frame then
    frame = player.gui.left.add({
      type = "frame",
      name = FRAME,
      caption = entity.localised_name,
      direction = "vertical",
    })
  else
    frame.caption = entity.localised_name
    frame.clear()
  end

  storage.crot.ui[player.index] = { kind = "drone", unit_number = record.unit_number }
  M.render(frame, player, record, entity)

  -- 让 Esc/E、以及打开其它 GUI 时能正常关闭（on_gui_closed / on_gui_opened）
  player.opened = frame
end

-- ============================================================
-- 事件
-- ============================================================

--- 点击无人机 -> 关掉原版蜘蛛 GUI -> 打开只读面板；打开其它 GUI 则收起面板
function M.on_gui_opened(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return false end

  -- 把自己设为 opened 时会再触发一次 on_gui_opened（element = 面板本身）
  if event.element and event.element.valid and event.element.name == FRAME then
    return true
  end

  local entity = event.entity
  if entity and entity.valid then
    local record = storage.crot.drone[entity.unit_number]
    if record then
      -- 关键：先关掉原版蜘蛛 GUI（弹药/自动武器面板），再显示我们的面板
      player.opened = nil
      open(player, record, entity)
      return true
    end
  end

  close(player)
  return false
end

--- 按 Esc/E 或打开其它 GUI 时，引擎会要求关闭 opened；这里销毁面板
function M.on_gui_closed(event)
  local element = event.element
  if not (element and element.valid and element.name == FRAME) then return end

  local player = game.get_player(event.player_index)
  if player and player.valid then close(player) end
end

function M.on_gui_click(event)
  local element = event.element
  if not (element and element.valid) then return false end

  local name = element.name
  if name:sub(1, #PREFIX) ~= PREFIX then return false end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "drone") then
    close(player)
    return true
  end

  if name == PREFIX .. "close" then
    close(player)
    return true
  end

  if name == PREFIX .. "patrol" then
    local record = storage.crot.drone[open_state.unit_number]
    local entity = record and entity_of(open_state.unit_number, record)
    if not (record and entity) then
      close(player)
      return true
    end
    record.patrol_active = not record.patrol_active
    record.arrived_tick = nil
    record.last_destination = nil
    PatrolView.refresh(record, entity)
    if not record.patrol_active then entity.autopilot_destination = nil end
    rebuild(player)
    return true
  end

  local record = storage.crot.drone[open_state.unit_number]
  local entity = record and entity_of(open_state.unit_number, record)
  if not (record and entity) then
    close(player)
    return true
  end

  if name:sub(1, #MODE_PREFIX) ~= MODE_PREFIX then return true end
  if not can_command(player, record) then return true end

  local mode = name:sub(#MODE_PREFIX + 1)
  if Deploy.set_mode_at(record, entity, entity.position, mode, player) then
    rebuild(player)
  end
  return true
end

-- ============================================================
-- 周期刷新（生命 / 弹药数量）
-- ============================================================

local function update_dynamic(player, open_state)
  local frame = player.gui.left[FRAME]
  local record = storage.crot.drone[open_state.unit_number]
  local entity = record and entity_of(open_state.unit_number, record)

  if not (frame and record and entity) then
    close(player)
    return
  end

  local ratio = health_ratio(entity)
  local label = frame[PREFIX .. "health"]
  if label then
    label.caption = health_text(entity)
    label.style.font_color = UI.health_color(ratio)
  end
  local bar = frame[PREFIX .. "bar"]
  if bar then bar.value = ratio end

  -- 武器伤害会随 mk / 难度档变化（换装后 unit_number 会变，通常面板已重开）；
  -- 这里只在轻微刷新时更新武器行，成本可忽略。
  for _, row in ipairs(weapon_rows(record, entity)) do
    local label = frame[PREFIX .. "weapon-" .. row.weapon]
    if label then label.caption = weapon_caption(row) end
  end
end

function M.refresh_ui()
  for player_index, open_state in pairs(storage.crot.ui) do
    if open_state.kind == "drone" then
      local player = game.players[player_index]
      if player and player.valid and player.connected then
        update_dynamic(player, open_state)
      end
    end
  end
end

M.close = close

return M
