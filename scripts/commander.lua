--[[
  指令器（selection-tool）：选中物品即打开面板；左键只选无人机，右键选点。

  流程：
    1. 把手上的无人机指令器选中（光标持有）→ 立即弹出模式面板；换掉物品 →
       面板自动消失，选择状态一并清空。
    2. 左键点击/框选"自己的"无人机 → 更新已选批次；只识别本模组无人机，
       不会把建筑、地面或原版蜘蛛算进来。
    3. 跟随 / 防御 / 召回：按钮立即对已选无人机生效（防御就地生效）。
    4. 攻击 / 移动：点模式后，右键点/拖地面选点；攻击整批共享 sortie，
       集结点按每架的阵列槽位展开。
    5. 巡逻：点模式后，右键点/拖地面追加一个航点；可连续右键添加多个，
       面板保持打开。
    6. 未点任何模式时，右键地面 = 隐藏 move 模式（清空航点、到达自动转防御）。
    7. 召回：可选二次确认（crot-confirm-commander-mode-change）。

  为什么从"投掷胶囊"改成选择工具：
    投掷的落点半径无法精确控制选中了谁；用户需要点选/框选后按模式下命令。

  为什么批量命令要算阵列槽位：
    autopilot_destination 是单点。若整批都写同一个坐标，所有无人机会挤在
    同一点互相碰撞（crot-drone-collision 开启时更明显）。这里按点击点生成
    矩形阵列，每架一个槽位；攻击的 sortie 圆心仍用点击点，巡逻的每个航点
    也按同样槽位展开，所以整批保持队形而不是叠在一起。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")
local Capacity = require("scripts/capacity")
local AI = require("scripts/ai")
local UI = require("scripts/ui")
local PatrolView = require("scripts/patrol_view")
local Targeting = require("scripts/targeting")
local Math = require("scripts/ai_math")
local Runtime = require("scripts/config")

local M = {}

local FRAME = "crot-commander-frame"
local PREFIX = "crot-mode-"
local ACTIONS = "crot-commander-actions"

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

local function is_commander_held(player)
  local stack = player and player.cursor_stack
  return stack and stack.valid_for_read and stack.name == Models.COMMANDER
end

--- 兼容 selection-tool 的 item 字段/光标物品两种判定
local function is_commander_item(event, player)
  if event and event.item == Models.COMMANDER then return true end
  return is_commander_held(player)
end

--- 取/建当前玩家的指令器状态。光标持有指令器时也可以没有任何已选无人机。
local function request_state(player)
  local state = state_of(player.index)
  if not state then
    local position = player.position or { x = 0, y = 0 }
    state = {
      units = {},
      position = { x = position.x, y = position.y },
      surface_index = player.physical_surface_index,
      pending = nil,
      confirm = nil,
      waypoints = nil,
    }
    storage.crot.commander[player.index] = state
  end
  return state
end

--- 已选无人机可能在面板打开期间被摧毁/回收：刷新时剔除失效记录，
--- 避免面板继续显示"已选择 N 架"却对空编号下命令。
local function prune_units(state)
  if not state then return end
  local live = {}
  for _, unit_number in ipairs(state.units) do
    if storage.crot.drone[unit_number] then
      live[#live + 1] = unit_number
    end
  end
  state.units = live
end

local function total_waypoints(state)
  if not (state and #state.units > 0) then return 0 end
  local most = 0
  for _, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    local count = (record and record.waypoints and #record.waypoints) or 0
    if count > most then most = count end
  end
  return most
end

local rebuilding = false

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
  if not (state and #state.units > 0) then
    return { "crot.commander-idle" }
  end
  if state.confirm == "recall" then
    return { "crot.commander-confirm-recall", #state.units }
  end
  local waypoints = total_waypoints(state)
  if state.pending then
    -- 巡逻在连续加航点时优先显示已有航点数，而不是一直提示"请选点"。
    if state.pending == "patrol" and waypoints > 0 then
      return { "crot.commander-waypoints", #state.units, waypoints }
    end
    return { "crot.commander-point", #state.units }
  end
  if waypoints > 0 then
    return { "crot.commander-waypoints", #state.units, waypoints }
  end
  return { "crot.commander-hint", #state.units }
end

local function mode_counts(state)
  local modes = { follow = 0, defend = 0, attack = 0, patrol = 0, move = 0 }
  if state then
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local mode = record and record.mode
      if mode and modes[mode] then modes[mode] = modes[mode] + 1 end
    end
  end
  return modes
end

local function stats_caption(state)
  return { "crot.commander-stats", state and #state.units or 0, AI.attack_gather(nil) }
end

local function counts_caption(state)
  local modes = mode_counts(state)
  return {
    "crot.commander-mode-counts",
    state and #state.units or 0,
    modes.follow, modes.defend, modes.attack, modes.patrol, modes.move,
  }
end

local function set_enabled(element, enabled)
  if element and element.valid then
    element.enabled = enabled and true or false
  end
end

local function refresh_gui(player)
  local frame = player.gui.screen[FRAME]
  if not (frame and frame.valid) then return false end

  local state = state_of(player.index)
  prune_units(state)
  local has_units = state and #state.units > 0

  local hint = frame["crot-commander-hint"]
  if hint and hint.valid then hint.caption = hint_caption(state) end

  local stats = frame["crot-commander-stats"]
  if stats and stats.valid then stats.caption = stats_caption(state) end

  local counts = frame["crot-commander-mode-counts"]
  if counts and counts.valid then counts.caption = counts_caption(state) end

  local row = frame[PREFIX .. "row"]
  if row and row.valid then
    for _, mode in ipairs(UI.MODES) do
      set_enabled(row[PREFIX .. mode], has_units and mode ~= (state and state.pending))
    end
  end

  local actions = frame[ACTIONS]
  if actions and actions.valid then
    set_enabled(actions[PREFIX .. "recall"], has_units)
    local waypoints = total_waypoints(state)
    set_enabled(actions["crot-commander-patrol-start"], has_units and waypoints > 0)
    set_enabled(actions["crot-commander-patrol-stop"], has_units and waypoints > 0)
    set_enabled(actions["crot-commander-clear"], has_units)
  end

  return true
end

local function open_gui(player)
  close_gui(player)

  local state = request_state(player)
  prune_units(state)
  local has_units = #state.units > 0
  local waypoints = total_waypoints(state)

  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    caption = { "crot.commander-title" },
    direction = "vertical",
  })

  UI.label(frame, "crot-commander-hint", hint_caption(state), UI.COLOR.muted)
  UI.label(frame, "crot-commander-help", { "crot.commander-help" }, UI.COLOR.muted)

  UI.mode_buttons(frame, PREFIX, state.pending, has_units)

  local actions = frame.add({
    type = "flow",
    name = ACTIONS,
    direction = "horizontal",
  })

  local function action(name, caption, enabled)
    local button = actions.add({ type = "button", name = name, caption = caption })
    button.enabled = enabled and true or false
    return button
  end

  action(PREFIX .. "recall", { "crot.mode-recall" }, has_units)
  action("crot-commander-patrol-start", { "crot.drone-patrol-start" }, has_units and waypoints > 0)
  action("crot-commander-patrol-stop", { "crot.drone-patrol-stop" }, has_units and waypoints > 0)
  action("crot-commander-clear", { "crot.commander-clear" }, has_units)
  action("crot-commander-close", { "crot.commander-close" }, true)

  UI.label(frame, "crot-commander-stats", stats_caption(state), UI.COLOR.accent)
  UI.label(frame, "crot-commander-mode-counts", counts_caption(state), UI.COLOR.muted)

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

local function selected_units(player, entities)
  local units = {}
  for _, entity in ipairs(entities or {}) do
    local record = storage.crot.drone[entity.unit_number]
    if record and can_command(player, record) then
      units[#units + 1] = entity.unit_number
    end
  end
  -- 按 unit_number 排序：同一批无人机每次命令拿到稳定的阵列槽位。
  table.sort(units)
  return units
end

--- event.entities 在 select.mode={"any-entity"} 下就是过滤后的实体列表。
--- 只有事件没带 entities（旧测试/特殊调用）时才回退到按区域找蜘蛛载具；
--- 空列表表示"框内没有本模组无人机"，不要再去全区域扫描。
local function units_in_area(player, event)
  local entities = event.entities
  if entities == nil then
    entities = event.surface.find_entities_filtered({
      area = event.area,
      type = "spider-vehicle",
    })
  end
  return selected_units(player, entities)
end

--- 左键/框选：只选无人机，更新面板；绝不在这里选点。
function M.on_player_selected_area(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end
  if not is_commander_item(event, player) then return end

  local units = units_in_area(player, event)
  local state = request_state(player)
  local center = area_center(event.area)

  state.units = units
  state.position = center
  state.surface_index = event.surface and event.surface.index or player.physical_surface_index
  -- 重新选一批无人机时，旧模式的待定点/待确认/航点计数不继承。
  state.pending = nil
  state.confirm = nil
  state.waypoints = nil

  if #units == 0 then
    player.print({ "crot.commander-none" })
  else
    player.print({ "crot.commander-selected", #units })
  end

  if not refresh_gui(player) then open_gui(player) end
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

local function slot_point(position, index, count)
  return Math.formation_grid_point(position, index, count, Runtime.formation_spacing)
end

local function apply_mode(player, state, mode, position)
  local touched = 0
  local count = #state.units

  -- 攻击：同一批选择共享一个 sortie，圆心仍是玩家点击的点，避免每架都扫描一次。
  -- 用第一架仍存活的无人机建 sortie，避免队长恰好阵亡时整批退化成各自扫描。
  local shared_sortie = nil
  if mode == "attack" then
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity then
        shared_sortie = Targeting.create_sortie(
          entity.surface, position, Targeting.attack_radius(), player.index)
        break
      end
    end
  end

  for index, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    local entity = record and entity_of(unit_number, record)
    if record and entity then
      -- 每架一个槽位：移动/攻击集结/巡逻航点都按阵列展开，不再全部挤在点击点。
      local point = slot_point(position, index, count)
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

--- 右键确认一个地面点：待定模式选点；没有待定模式时执行"移动"。
local function apply_point(player, state, position)
  local mode = state.pending or "move"
  local touched = apply_mode(player, state, mode, position)

  if mode == "patrol" then
    -- 面板与已选批次保持；允许连续右键添加航点。
    state.waypoints = total_waypoints(state)
    state.pending = "patrol"
    player.print({ "crot.commander-waypoint", touched })
    refresh_gui(player)
    return
  end

  if mode == "move" then
    player.print({ "crot.commander-move", touched })
  else
    player.print({ "crot.commander-applied", touched, { "crot.mode-" .. mode } })
  end

  -- 选点在右键落地后结束；面板保持打开，无人机仍处于已选状态。
  state.pending = nil
  state.confirm = nil
  refresh_gui(player)
end

--- 右键/框选地面：待定模式选点；没有待定模式时直接执行"移动"。
function M.on_player_alt_selected_area(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end
  if not is_commander_item(event, player) then return end

  local state = state_of(player.index)
  if not (state and #state.units > 0) then return end

  -- 面板被 E/关闭按钮收起后，右键不再误下发命令；重新左键选机即可恢复。
  if not player.gui.screen[FRAME] then return end

  apply_point(player, state, area_center(event.area))
end

-- ============================================================
-- 生命周期：光标持有指令器 = 面板存在
-- ============================================================

--- held 参数只给测试用：无头/benchmark 客户端没有 cursor_stack，
--- 无法通过真实光标事件模拟；正常事件只传 event。
function M.on_player_cursor_stack_changed(event, held)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  if held == nil then held = is_commander_held(player) end

  if held then
    request_state(player)
    if not player.gui.screen[FRAME] then
      open_gui(player)
    else
      refresh_gui(player)
    end
  else
    -- 取消指令器：面板消失，已选批次/待定点/航点计数全部清掉，
    -- 避免下次再拿指令器时左键地面还沿用旧的巡逻航点模式。
    close_gui(player)
    clear(player.index)
  end
end

function M.on_player_joined_game(event)
  -- 重新连接时按当前光标状态恢复：还拿着指令器就重建面板，否则清掉旧面板/状态。
  M.on_player_cursor_stack_changed(event)
end

function M.on_player_left_game(event)
  clear(event.player_index)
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
    refresh_gui(player)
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
    state.waypoints = nil
    player.print({ "crot.commander-waypoints-cleared", touched })
    refresh_gui(player)
    return true
  end

  local mode = name:sub(#PREFIX + 1)
  -- 模式行/未知元素即使冒泡出 click 也不能当成模式。
  if mode ~= "follow" and mode ~= "defend" and mode ~= "attack"
    and mode ~= "patrol" and mode ~= "recall" then
    return true
  end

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
    state.pending = nil
    state.confirm = nil
    state.waypoints = nil
    player.print({ "crot.commander-defense-now", touched })
    refresh_gui(player)
    return true
  end

  if mode == "recall" then
    local confirm_needed = player.mod_settings["crot-confirm-commander-mode-change"].value
    if confirm_needed and state.confirm ~= "recall" then
      state.confirm = "recall"
      refresh_gui(player)
      return true
    end

    local touched = recall(player, state.units)
    player.print({ "crot.commander-applied", touched, { "crot.mode-recall" } })
    state.units = {}
    state.pending = nil
    state.confirm = nil
    state.waypoints = nil
    refresh_gui(player)
    return true
  end

  if mode == "follow" then
    local touched = apply_mode(player, state, "follow", state.position)
    player.print({ "crot.commander-applied", touched, { "crot.mode-follow" } })
    if touched < #state.units then
      player.print({ "crot.commander-follow-limit", Capacity.follow_limit(player.force) })
    end
    state.pending = nil
    state.confirm = nil
    refresh_gui(player)
    return true
  end

  -- 巡逻：立即切模式（等待右键添加航点）；攻击保留待定点，右键时才应用。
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
    state.waypoints = total_waypoints(state)
  else
    state.waypoints = nil
  end

  state.pending = mode
  state.confirm = nil
  player.print({ "crot.commander-pick-point", { "crot.mode-" .. mode } })
  refresh_gui(player)
  return true
end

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
    -- 只销毁面板；不要在这里清空选择。取消指令器由光标事件负责清理，
    -- 而 E/Esc 收起面板后仍可重新左键选机恢复。
    close_gui(player)
  end
end

return M
