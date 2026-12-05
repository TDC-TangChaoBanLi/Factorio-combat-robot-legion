--[[
  无人机只读面板（docs 5.2 / 10.4）。

  打开方式：玩家点开我们的 spider-vehicle（原版蜘蛛窗口照常显示），
  本面板以 relative GUI 挂在窗口右侧。

  只读项：机型名、生命、当前模式、攻击集结数量。
  可写项：四个模式按钮（只影响这一架）。

  弹药：面板只显示说明；打开时 + Deploy.tick() 会补回被拖走的占位弹药，
  玩家拿不走"开火能力"（见 docs 5.2 的确认方案）。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")
local AI = require("scripts/ai")
local UI = require("scripts/ui")

local M = {}

local FRAME = "crot-droneui-frame"
local PREFIX = "crot-droneui-"
local MODE_PREFIX = PREFIX .. "mode-"

local DRONE_NAMES = Models.all_entity_names()

local function anchor()
  return UI.anchor(defines.relative_gui_type.spider_vehicle_gui,
    defines.relative_gui_position.right, nil, DRONE_NAMES)
end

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

-- ============================================================
-- 渲染
-- ============================================================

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

function M.render(frame, player, record, entity)
  local ratio = health_ratio(entity)

  UI.label(frame, PREFIX .. "mode",
    { "crot.drone-mode", { "crot.mode-" .. record.mode } }, UI.COLOR.normal)

  UI.label(frame, PREFIX .. "health", health_text(entity), UI.health_color(ratio))
  UI.progress(frame, PREFIX .. "bar", ratio)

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
  end

  UI.label(frame, PREFIX .. "ammo", { "crot.drone-ammo-note" }, UI.COLOR.muted)
end

local function close(player)
  UI.close(player, FRAME)
  local open = storage.crot.ui[player.index]
  if open and open.kind == "drone" then storage.crot.ui[player.index] = nil end
end

local function open(player, record, entity)
  local frame = UI.relative_frame(player, FRAME, entity.localised_name, anchor())
  storage.crot.ui[player.index] = { kind = "drone", unit_number = record.unit_number }
  M.render(frame, player, record, entity)
end

--- 重建当前面板（模式/集结数量变化后调用）
function M.refresh(player)
  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "drone") then return end

  local record = storage.crot.drone[open_state.unit_number]
  local entity = record and entity_of(open_state.unit_number, record)
  local frame = player.gui.relative[FRAME]

  if not (record and entity and frame) then
    close(player)
    return
  end

  frame.clear()
  M.render(frame, player, record, entity)
end

-- ============================================================
-- 事件
-- ============================================================

function M.on_gui_opened(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end

  local record = storage.crot.drone[entity.unit_number]
  if not record then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  -- 打开面板顺手把被拖走的占位弹药补回去（周期自检在 Deploy.tick）
  Deploy.ensure_ammo(entity, record.model)
  open(player, record, entity)
end

function M.on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "drone") then return end

  local entity = event.entity
  if entity and entity.unit_number == open_state.unit_number then
    close(player)
  end
end

function M.on_gui_click(event)
  local element = event.element
  if not (element and element.valid) then return false end

  local name = element.name
  if name:sub(1, #MODE_PREFIX) ~= MODE_PREFIX then return false end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "drone") then return true end

  local record = storage.crot.drone[open_state.unit_number]
  local entity = record and entity_of(open_state.unit_number, record)
  if not (record and entity) then
    close(player)
    return true
  end

  if not can_command(player, record) then return true end

  local mode = name:sub(#MODE_PREFIX + 1)
  if Deploy.set_mode_at(record, entity, entity.position, mode, player) then
    M.refresh(player)
  end
  return true
end

-- ============================================================
-- 周期刷新（血量）
-- ============================================================

local function update_dynamic(player, open_state)
  local frame = player.gui.relative[FRAME]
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
