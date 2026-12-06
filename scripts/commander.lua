--[[
  指令器（selection-tool）：左键点选/框选无人机 -> 选模式；点类模式再右键选点。

  流程：
    1. 左键点击或拖框：选中"自己的"无人机，弹出模式面板
    2. 跟随 / 召回：立即对已选无人机生效
    3. 未点模式时右键地面：隐藏 move 模式（清空航点、到达自动转防御）
    4. 防御 / 攻击：点模式后，右键点/拖地面选择守卫点/攻击点（攻击整批共享 sortie）
    5. 巡逻：点模式后，右键点/拖地面添加一个航点；可连续右键添加多个，
       面板保持打开，点关闭结束
    6. 召回：可选二次确认（crot-confirm-commander-mode-change）

  为什么从"投掷胶囊"改成选择工具：
    投掷的落点半径无法精确控制选中了谁；用户需要点选/框选后按模式下命令。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")
local Capacity = require("scripts/capacity")
local AI = require("scripts/ai")
local UI = require("scripts/ui")
local PatrolView = require("scripts/patrol_view")
local Targeting = require("scripts/targeting")

local M = {}

local FRAME = "crot-commander-frame"
local PREFIX = "crot-mode-"

-- ============================================================
-- 小工具
-- ============================================================

local function state_of(player_index)
  return storage.crot.commander[player_index]
end

local function entity_of(unit_number, record)
  local group = storage.crot.group[record.group_key]
  local entity = group and group.member[unit_number]
  if entity and entity.valid then return entity end
  return nil
end

--- 港口/无人主编组（player_index == 0）同势力可操作；否则仅机主。
local function can_command(player, record)
  if not (player and player.valid) then return false end
  if record.player_index == 0 then return player.force.name == record.force_name end
  return record.player_index == player.index
end

local function area_center(area)
  return {
    x = (area.left_top.x + area.right_bottom.x) / 2,
    y = (area.left_top.y + area.right_bottom.y) / 2,
  }
end

local rebuilding = false
local apply_point -- 前置声明：on_player_selected_area 在定义之前就会用到

local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame then
    if player.opened == frame then
      rebuilding = true
      player.opened = nil
      rebuilding = false
    end
    if frame.valid then frame.destroy() end
  end
end

local function clear(player_index)
  storage.crot.commander[player_index] = nil
end

-- ============================================================
-- 面板
-- ============================================================

local function hint_caption(state)
  if not state then return { "crot.commander-hint", 0 } end
  if state.confirm == "recall" then
    return { "crot.commander-confirm-recall", #state.units }
  end
  if state.pending then
    return { "crot.commander-point", #state.units }
  end
  if (state.waypoints or 0) > 0 then
    return { "crot.commander-waypoints", #state.units, state.waypoints }
  end
  return { "crot.commander-hint", #state.units }
end

local function open_gui(player)
  close_gui(player)

  local state = state_of(player.index)
  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    caption = { "crot.commander-title" },
    direction = "vertical",
  })

  UI.label(frame, "crot-commander-hint", hint_caption(state), UI.COLOR.muted)
  UI.label(frame, "crot-commander-help", { "crot.commander-help" }, UI.COLOR.muted)

  UI.mode_buttons(frame, PREFIX, state and state.pending or nil, true)

  local actions = UI.flow(frame)
  actions.add({ type = "button", name = PREFIX .. "recall", caption = { "crot.mode-recall" } })
  actions.add({ type = "button", name = "crot-commander-patrol-start", caption = { "crot.drone-patrol-start" } })
  actions.add({ type = "button", name = "crot-commander-patrol-stop", caption = { "crot.drone-patrol-stop" } })
  actions.add({ type = "button", name = "crot-commander-clear", caption = { "crot.commander-clear" } })
  actions.add({ type = "button", name = "crot-commander-close", caption = { "crot.commander-close" } })

  local count = state and #state.units or 0
  local modes = { follow = 0, defend = 0, attack = 0, patrol = 0, move = 0 }
  if state then
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local mode = record and record.mode
      if mode and modes[mode] then modes[mode] = modes[mode] + 1 end
    end
  end
  UI.label(frame, "crot-commander-stats",
    { "crot.commander-stats", count, AI.attack_gather(nil) }, UI.COLOR.accent)
  UI.label(frame, "crot-commander-mode-counts",
    { "crot.commander-mode-counts", count,
      modes.follow, modes.defend, modes.attack, modes.patrol, modes.move },
    UI.COLOR.muted)

  -- 不要 force_auto_center：那会把面板强制放到屏幕中心。
  -- 面板放屏幕下方、工具栏上方；并按 E/Esc 关闭。
  local resolution = player.display_resolution
  local scale = player.display_scale or 1
  local x = math.max(8, resolution.width / scale / 2 - 190)
  local y = math.max(120, resolution.height / scale - 300)
  frame.location = { x = x, y = y }
  player.opened = frame
end

-- ============================================================
-- 选择 / 应用
-- ============================================================

--- 兼容 selection-tool 的 item 字段/光标物品两种判定
local function is_commander_item(event, player)
  if event.item == Models.COMMANDER then return true end
  local stack = player.cursor_stack
  return stack and stack.valid_for_read and stack.name == Models.COMMANDER
end

local function selected_units(player, entities)
  local units = {}
  for _, entity in ipairs(entities or {}) do
    local record = storage.crot.drone[entity.unit_number]
    if record and can_command(player, record) then
      units[#units + 1] = entity.unit_number
    end
  end
  return units
end

--- 选区里没选中实体时，直接在选区里找蜘蛛载具（兼容不同 selection mode）
local function units_in_area(player, event)
  local entities = event.entities
  if not entities or #entities == 0 then
    entities = event.surface.find_entities_filtered({
      area = event.area,
      type = "spider-vehicle",
    })
  end
  return selected_units(player, entities)
end

--- 左键/框选：选无人机，打开面板
function M.on_player_selected_area(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end
  if not is_commander_item(event, player) then return end

  -- 已经选了攻击/巡逻：左键点地面也作为"选点"，不必只依赖右键拖拽。
  local state = state_of(player.index)
  if state and state.pending then
    apply_point(player, state, area_center(event.area))
    return
  end

  local units = units_in_area(player, event)
  if #units == 0 then
    -- 已经选中一批无人机时，左键点空地也当作"移动"，避免只能依赖右键拖拽。
    local previous = state_of(player.index)
    if previous and #previous.units > 0 and not previous.pending then
      apply_point(player, previous, area_center(event.area))
      return
    end

    clear(player.index)
    close_gui(player)
    player.print({ "crot.commander-none" })
    return
  end

  storage.crot.commander[player.index] = {
    units = units,
    position = area_center(event.area),
    surface_index = event.surface.index,
    pending = nil,
    confirm = nil,
  }

  player.print({ "crot.commander-selected", #units })
  open_gui(player)
end

local function recall(player, units)
  local touched = 0
  for _, unit_number in ipairs(units) do
    local record = storage.crot.drone[unit_number]
    local entity = record and entity_of(unit_number, record)
    if record and entity then
      player.insert({ name = Models.capsule[record.model], count = 1 })
      Deploy.clear_ammo(entity)
      Deploy.unregister(unit_number)
      entity.destroy()
      touched = touched + 1
    end
  end
  return touched
end

local function apply_mode(player, state, mode, position)
  local touched = 0

  -- 攻击：同一批选择共享一个 sortie，避免每架都做一次区域扫描。
  local shared_sortie = nil
  if mode == "attack" then
    local first_record = storage.crot.drone[state.units[1]]
    local first_entity = first_record and entity_of(state.units[1], first_record)
    if first_entity then
      shared_sortie = Targeting.create_sortie(
        first_entity.surface, position, Targeting.attack_radius(), player.index)
    end
  end

  for _, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    local entity = record and entity_of(unit_number, record)
    if record and entity then
      local point = position
      if mode == "follow" then
        point = entity.position
      end

      local ok
      if mode == "move" then
        ok = Deploy.set_move(record, entity, point, player)
      else
        ok = Deploy.set_mode_at(record, entity, point, mode, player, shared_sortie)
      end

      if ok then
        touched = touched + 1
        local group = storage.crot.group[record.group_key]
        if group and (mode == "defend" or mode == "attack") then
          -- 把组扫描焦点移到命令点，避免扫描半径落空
          group.focus = { x = position.x, y = position.y }
        end
      end
    end
  end

  return touched
end

--- 左键/右键确认一个地面点：待定模式选点；没有待定模式时执行"移动"。
apply_point = function(player, state, position)
  local mode = state.pending or "move"
  local touched = apply_mode(player, state, mode, position)

  if mode == "patrol" then
    -- 保持选择与面板，允许连续点击添加航点；不要重建面板，避免选择状态被引擎关闭事件影响
    state.waypoints = (state.waypoints or 0) + 1
    state.pending = "patrol"
    player.print({ "crot.commander-waypoint", touched })
    return
  end

  if mode == "move" then
    player.print({ "crot.commander-move", touched })
  else
    player.print({ "crot.commander-applied", touched, { "crot.mode-" .. mode } })
  end
  clear(player.index)
  close_gui(player)
end

--- 右键/框选地面：待定模式选点；没有待定模式时直接执行"移动"。
function M.on_player_alt_selected_area(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end
  if not is_commander_item(event, player) then return end
  if not player.gui.screen[FRAME] then return end

  local state = state_of(player.index)
  if not state then return end

  apply_point(player, state, area_center(event.area))
end

-- ============================================================
-- GUI 点击
-- ============================================================

function M.on_gui_click(event)
  local element = event.element
  if not element or not element.valid then return false end

  local name = element.name
  if name ~= "crot-commander-close" and name ~= "crot-commander-clear"
    and name ~= "crot-commander-patrol-start" and name ~= "crot-commander-patrol-stop"
    and name:sub(1, #PREFIX) ~= PREFIX then
    return false
  end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  if name == "crot-commander-close" then
    clear(player.index)
    close_gui(player)
    return true
  end

  local state = state_of(player.index)
  if not state then
    close_gui(player)
    return true
  end

  if name == "crot-commander-patrol-start" or name == "crot-commander-patrol-stop" then
    local active = (name == "crot-commander-patrol-start")
    local touched = 0
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity and #record.waypoints > 0 then
        record.mode = "patrol"
        record.patrol_active = active
        record.arrived_tick = nil
        record.last_destination = nil
        Deploy.apply_mode(record, entity, player)
        PatrolView.refresh(record, entity)
        touched = touched + 1
      end
    end
    player.print({ active and "crot.commander-patrol-started" or "crot.commander-patrol-stopped", touched })
    return true
  end

  if name == "crot-commander-clear" then
    local touched = 0
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity then
        record.waypoints = {}
        record.waypoint_index = 1
        record.arrived_tick = nil
        record.last_destination = nil
        record.patrol_active = false
        record.mode = "patrol"
        PatrolView.refresh(record, entity)
        Deploy.apply_mode(record, entity, player)
        touched = touched + 1
      end
    end
    player.print({ "crot.commander-waypoints-cleared", touched })
    return true
  end

  local mode = name:sub(#PREFIX + 1)

  -- 防御是"就地防御"：不要求选点，直接以每架无人机当前位置为守卫点。
  if mode == "defend" then
    local touched = 0
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity then
        local point = { x = entity.position.x, y = entity.position.y }
        if Deploy.set_mode_at(record, entity, point, "defend", player) then
          touched = touched + 1
          local group = storage.crot.group[record.group_key]
          if group then group.focus = { x = point.x, y = point.y } end
        end
      end
    end
    player.print({ "crot.commander-defense-now", touched })
    clear(player.index)
    close_gui(player)
    return true
  end

  if mode == "recall" then
    local confirm_needed = player.mod_settings["crot-confirm-commander-mode-change"].value
    if confirm_needed and state.confirm ~= "recall" then
      state.confirm = "recall"
      open_gui(player)
      return true
    end

    local touched = recall(player, state.units)
    player.print({ "crot.commander-applied", touched, { "crot.mode-recall" } })
    clear(player.index)
    close_gui(player)
    return true
  end

  if mode == "follow" then
    local touched = apply_mode(player, state, "follow", state.position)
    player.print({ "crot.commander-applied", touched, { "crot.mode-follow" } })
    if touched < #state.units then
      player.print({ "crot.commander-follow-limit", Capacity.follow_limit(player.force) })
    end
    clear(player.index)
    close_gui(player)
    return true
  end

  -- 巡逻：立即切模式（等待右键添加航点）；防御/攻击保留待定点，右键时才应用。
  if mode == "patrol" then
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity then
        Deploy.prepare_mode(record, entity)
        record.mode = "patrol"
        record.patrol_active = false
        record.arrived_tick = nil
        record.last_destination = nil
        Deploy.apply_mode(record, entity, player)
        PatrolView.refresh(record, entity)
      end
    end
  end

  state.pending = mode
  state.confirm = nil
  state.waypoints = nil
  player.print({ "crot.commander-pick-point", { "crot.mode-" .. mode } })
  return true
end

--- 按 E/Esc 关闭指令器面板
--- 测试/调试用：按已存在的 commander state 重建面板。
function M.open(player)
  if player and player.valid then open_gui(player) end
end

function M.on_gui_closed(event)
  -- open_gui 重建时会主动把 player.opened 置空；这不是玩家关闭，不能清空选择
  if rebuilding then return end

  local element = event.element
  if not (element and element.valid and element.name == FRAME) then return end

  local player = game.get_player(event.player_index)
  if player and player.valid then
    -- 只销毁面板；不要在这里清空选择。否则按钮重建/引擎延迟事件会把 units 清零，
    -- 导致"选中数量变 0、模式/航点设置无效"。
    close_gui(player)
  end
end

return M
