--[[
  指令器（selection-tool）：左键点选/框选无人机 -> 选模式；点类模式再右键选点。

  流程：
    1. 左键点击或拖框：选中"自己的"无人机，弹出模式面板
    2. 跟随 / 召回：立即对已选无人机生效
    3. 防御 / 攻击：点模式后，右键点/拖地面选择守卫点/集结点
    4. 巡逻：点模式后，右键点/拖地面添加一个航点；可连续右键添加多个，
       面板保持打开，点关闭结束
    5. 召回：可选二次确认（crot-confirm-commander-mode-change）

  为什么从"投掷胶囊"改成选择工具：
    投掷的落点半径无法精确控制选中了谁；用户需要点选/框选后按模式下命令。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")
local AI = require("scripts/ai")
local UI = require("scripts/ui")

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

local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame then frame.destroy() end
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

  UI.mode_buttons(frame, PREFIX, state and state.pending or nil, true)

  local actions = UI.flow(frame)
  actions.add({ type = "button", name = PREFIX .. "recall", caption = { "crot.mode-recall" } })
  actions.add({ type = "button", name = "crot-commander-clear", caption = { "crot.commander-clear" } })
  actions.add({ type = "button", name = "crot-commander-close", caption = { "crot.commander-close" } })

  local count = state and #state.units or 0
  UI.label(frame, "crot-commander-stats",
    { "crot.commander-stats", count, AI.attack_gather(nil) }, UI.COLOR.accent)

  frame.force_auto_center()
end

-- ============================================================
-- 选择 / 应用
-- ============================================================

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

--- 左键/框选：选无人机，打开面板
function M.on_player_selected_area(event)
  if event.item ~= Models.COMMANDER then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local units = selected_units(player, event.entities)
  if #units == 0 then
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

  open_gui(player)
end

local function recall(player, units)
  local touched = 0
  for _, unit_number in ipairs(units) do
    local record = storage.crot.drone[unit_number]
    local entity = record and entity_of(unit_number, record)
    if record and entity then
      player.insert({ name = Models.capsule[record.model], count = 1 })
      Deploy.unregister(unit_number)
      entity.destroy()
      touched = touched + 1
    end
  end
  return touched
end

local function apply_mode(player, state, mode, position)
  local touched = 0

  for _, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    local entity = record and entity_of(unit_number, record)
    if record and entity then
      local point = position
      if mode == "follow" then
        point = entity.position
      end
      if Deploy.set_mode_at(record, entity, point, mode, player) then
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

--- 右键/框选地面：给"待定点"的模式选点；巡逻可连续添加航点
function M.on_player_alt_selected_area(event)
  if event.item ~= Models.COMMANDER then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local state = state_of(player.index)
  if not (state and state.pending) then return end

  local mode = state.pending
  local position = area_center(event.area)
  local touched = apply_mode(player, state, mode, position)

  if mode == "patrol" then
    -- 保持选择与面板，允许连续右键添加航点
    state.waypoints = (state.waypoints or 0) + 1
    state.pending = "patrol"
    open_gui(player)
    player.print({ "crot.commander-waypoint", touched })
    return
  end

  player.print({ "crot.commander-applied", touched, { "crot.mode-" .. mode } })
  clear(player.index)
  close_gui(player)
end

-- ============================================================
-- GUI 点击
-- ============================================================

function M.on_gui_click(event)
  local element = event.element
  if not element or not element.valid then return false end

  local name = element.name
  if name ~= "crot-commander-close" and name ~= "crot-commander-clear"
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
        record.mode = "patrol"
        Deploy.apply_mode(record, entity, player)
        touched = touched + 1
      end
    end
    player.print({ "crot.commander-waypoints-cleared", touched })
    return true
  end

  local mode = name:sub(#PREFIX + 1)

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
    clear(player.index)
    close_gui(player)
    return true
  end

  -- 防御 / 攻击 / 巡逻：等右键选点
  state.pending = mode
  state.confirm = nil
  state.waypoints = nil
  open_gui(player)
  return true
end

return M
