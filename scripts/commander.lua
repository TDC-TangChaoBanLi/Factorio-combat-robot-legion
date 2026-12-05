--[[
  指令器：对地投掷 -> 弹窗选模式 -> 对半径内"自己的"无人机批量生效。

  五种动作：
    follow  跟随：交给引擎原生 follow_target
    defend  防御：以投掷点为守卫点
    attack  攻击：以投掷点为集结点
    patrol  巡逻：把投掷点"追加"为该机航线上的一个新航点（连投几次就是一条路线）
    recall  召回：把无人机收回成胶囊

  作用半径 = 每用户设置 crot-commander-radius。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")

local M = {}

local FRAME = "crot-commander-frame"
local MODES = { "follow", "defend", "attack", "patrol" }

local function commander_position(player_index)
  local pending = storage.crot.commander[player_index]
  return pending and pending.position or nil
end

local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame then frame.destroy() end
end

local function open_gui(player)
  close_gui(player)

  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    caption = { "crot.commander-title" },
    direction = "vertical",
  })

  frame.add({
    type = "label",
    name = "crot-commander-hint",
    caption = { "crot.commander-hint" },
  })

  local buttons = frame.add({
    type = "table",
    name = "crot-commander-buttons",
    column_count = 2,
  })

  for _, mode in ipairs(MODES) do
    buttons.add({
      type = "button",
      name = "crot-mode-" .. mode,
      caption = { "crot.mode-" .. mode },
      style = "button",
    })
  end

  frame.add({
    type = "button",
    name = "crot-mode-recall",
    caption = { "crot.mode-recall" },
  })

  frame.add({
    type = "button",
    name = "crot-mode-close",
    caption = { "crot.commander-close" },
  })

  frame.force_auto_center()
end

--- 投掷指令器：记住落点并开面板
function M.on_player_used_capsule(event, item)
  if not item or item.name ~= Models.COMMANDER then return false end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  storage.crot.commander[player.index] = {
    position = { x = event.position.x, y = event.position.y },
    pending = nil,
  }

  open_gui(player)
  return true
end

-- ============================================================
-- 应用
-- ============================================================

local function drones_in_radius(player, position, radius)
  local found = {}
  local radius2 = radius * radius
  local surface_index = position.surface_index or player.physical_surface_index

  for unit_number, record in pairs(storage.crot.drone) do
    if record.player_index == player.index and record.surface_index == surface_index then
      local group = storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if entity and entity.valid then
        local dx, dy = entity.position.x - position.x, entity.position.y - position.y
        if dx * dx + dy * dy <= radius2 then
          found[#found + 1] = { unit_number = unit_number, entity = entity, record = record }
        end
      end
    end
  end

  return found
end

local function apply_mode(player, position, mode)
  local radius = player.mod_settings["crot-commander-radius"].value
  local drones = drones_in_radius(player, position, radius)

  local group = nil
  local touched = 0

  for _, entry in ipairs(drones) do
    local entity, record = entry.entity, entry.record
    group = storage.crot.group[record.group_key] or group

    if mode == "follow" then
      record.mode = "follow"
      record.anchor = { x = entity.position.x, y = entity.position.y }
      Deploy.apply_mode(record, entity, player)

    elseif mode == "defend" then
      record.mode = "defend"
      record.anchor = { x = position.x, y = position.y }
      record.arrived_tick = nil
      Deploy.apply_mode(record, entity, player)

    elseif mode == "attack" then
      record.mode = "attack"
      record.anchor = { x = position.x, y = position.y }
      record.arrived_tick = nil
      Deploy.apply_mode(record, entity, player)

    elseif mode == "patrol" then
      record.mode = "patrol"
      record.arrived_tick = nil
      record.waypoints[#record.waypoints + 1] = { x = position.x, y = position.y }
      if #record.waypoints == 1 then record.waypoint_index = 1 end
      record.last_destination = nil
      Deploy.apply_mode(record, entity, player)

    elseif mode == "recall" then
      player.insert({ name = Models.capsule[record.model], count = 1 })
      Deploy.unregister(entry.unit_number)
      entity.destroy()
    end

    touched = touched + 1
  end

  -- 防御/攻击组把扫描焦点移到投掷点，避免扫描半径落空
  if group and (mode == "defend" or mode == "attack") then
    group.focus = { x = position.x, y = position.y }
  end

  return touched
end

--- GUI 点击
function M.on_gui_click(event)
  local element = event.element
  if not element or not element.valid then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local name = element.name
  if name == "crot-mode-close" then
    close_gui(player)
    return
  end
  if name:sub(1, 9) ~= "crot-mode" then return end

  local position = commander_position(player.index)
  if not position then
    close_gui(player)
    return
  end

  local mode = name:sub(11)  -- "crot-mode-" 之后
  if mode == "close" then
    close_gui(player)
    return
  end

  local confirm_needed = player.mod_settings["crot-confirm-commander-mode-change"].value
  if mode ~= "recall" and confirm_needed then
    local pending = storage.crot.commander[player.index]
    if not (pending and pending.pending == mode) then
      storage.crot.commander[player.index].pending = mode
      local hint = player.gui.screen[FRAME] and player.gui.screen[FRAME]["crot-commander-hint"]
      if hint then
        hint.caption = { "crot.commander-confirm", { "crot.mode-" .. mode } }
      end
      return
    end
  end

  local touched = apply_mode(player, position, mode)
  player.print({ "crot-commander-applied", touched, { "crot.mode-" .. mode } })

  storage.crot.commander[player.index] = nil
  close_gui(player)
end

function M.on_gui_closed(event)
  if event.element and event.element.valid and event.element.name == FRAME then
    event.element.destroy()
  end
end

return M
