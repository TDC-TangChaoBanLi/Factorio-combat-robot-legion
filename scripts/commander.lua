--[[
  指令器（spidertron-remote）：选中物品即打开面板；左键引擎选机，右键使用遥控器选点。

  流程：
    1. 把手上的无人机指令器选中（光标持有）→ 立即弹出模式面板；换掉物品 →
       面板自动消失，选择状态一并清空。
    2. 左键点击/框选由引擎写入 player.spidertron_remote_selection；
       Commander.tick 每 tick 同步到面板（2.1 没有选择变化事件）。
       只识别本模组已登记无人机，原版蜘蛛会被 entity_filters 挡住。
    3. 跟随 / 防御 / 召回：按钮立即对已选无人机生效（防御就地生效）。
    4. 攻击 / 移动：点模式后，右键使用遥控器选点；引擎会先把 autopilot 指向点击点，
       handler 立即把它清空，再按本模组阵列/共享 sortie 写入目标。
    5. 巡逻：点模式后，右键追加一个航点；可连续右键添加多个，面板保持打开。
    6. 未点任何模式时，右键地面 = 隐藏 move 模式（清空航点、到达自动转防御）。
    7. 召回：可选二次确认（crot-confirm-commander-mode-change）。

  与 SpidertronPatrols 相同：遥控器本身只提供“选中的蜘蛛 + 使用点”事件，
  真正的巡逻/攻击/移动目标由脚本写入；引擎设置的临时 autopilot 必须覆盖。

  为什么批量命令要算阵列槽位：
    autopilot_destination 是单点。若整批都写同一个坐标，所有无人机会挤在
    同一点互相碰撞（crot-drone-collision 开启时更明显）。这里按点击点生成
    矩形阵列，每架一个槽位；攻击的 sortie 圆心仍用点击点，巡逻的每个航点
    也按同样槽位展开，所以整批保持队形而不是叠在一起。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")
local Capacity = require("scripts/capacity")
local UI = require("scripts/ui")
local PatrolView = require("scripts/patrol_view")
local MoveView = require("scripts/move_view")
local Targeting = require("scripts/targeting")
local Markers = require("scripts/markers")
local Math = require("scripts/ai_math")
local Runtime = require("scripts/config")
local Recall = require("scripts/recall")

local M = {}

local FRAME = "crot-commander-frame"
local PREFIX = "crot-mode-"
local ACTIONS = "crot-commander-actions"
local HELP = "crot-commander-help"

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

local function is_commander_held(player)
  local stack = player and player.cursor_stack
  return stack and stack.valid_for_read and stack.name == Models.COMMANDER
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

--- 指令器面板不注册 player.opened：E/Esc 不会关闭，只有 Q/换物品（光标变化）
--- 或面板自身的生命周期结束才销毁。
local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame and frame.valid then frame.destroy() end
end

local function clear(player_index)
  storage.crot.commander[player_index] = nil
end

-- ============================================================
-- 面板
-- ============================================================

--- 顶部提示只保留"下一步该做什么"，不再显示已选数量/右键移动。
--- 返回 nil 表示这一行不需要显示。
local function hint_caption(state)
  if not (state and #state.units > 0) then
    return { "crot.commander-idle" }
  end
  if state.confirm == "recall" then
    return { "crot.commander-confirm-recall" }
  end
  if state.pending == "attack" then
    return { "crot.commander-attack-pick" }
  end
  if state.pending == "patrol" then
    return { "crot.commander-patrol-pick" }
  end
  return nil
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

local function counts_caption(state)
  local modes = mode_counts(state)
  return {
    "crot.commander-mode-counts-1", modes.follow, modes.defend,
  }, {
    "crot.commander-mode-counts-2", modes.attack, modes.patrol,
  }
end

--- 选择巡逻模式，或已选无人机里本来就有巡逻模式时，才显示巡逻操作按钮。
local function has_patrol(state)
  if not state then return false end
  if state.pending == "patrol" then return true end
  for _, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    if record and record.mode == "patrol" then return true end
  end
  return false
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

  local header = frame["crot-commander-header"]
  local hint = header and header.valid and header["crot-commander-hint"]
  if hint and hint.valid then
    local caption = hint_caption(state)
    hint.visible = caption ~= nil
    if caption then hint.caption = caption end
  end

  local line1 = frame["crot-commander-counts-1"]
  local line2 = frame["crot-commander-counts-2"]
  local caption1, caption2 = counts_caption(state)
  if line1 and line1.valid then line1.caption = caption1 end
  if line2 and line2.valid then line2.caption = caption2 end

  local row = frame[PREFIX .. "row"]
  if row and row.valid then
    for _, mode in ipairs(UI.MODES) do
      set_enabled(row[PREFIX .. mode], has_units and mode ~= (state and state.pending))
    end
  end

  local recall = frame[PREFIX .. "recall"]
  set_enabled(recall, has_units)

  local actions = frame[ACTIONS]
  if actions and actions.valid then
    actions.visible = has_patrol(state)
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

  local PANEL_WIDTH = 184

  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    direction = "vertical",
  })
  frame.style.width = PANEL_WIDTH

  -- 标题栏：帮助图标紧跟在标题后面（不再占第一行提示的位置）。
  UI.titlebar(frame, { "crot.commander-title" }, {
    help = {
      name = HELP,
      sprite = Models.HELP_SPRITE,
      tooltip = { "crot.commander-help-tooltip" },
    },
  })

  local header = frame.add({
    type = "flow",
    name = "crot-commander-header",
    direction = "horizontal",
  })
  local hint_caption_current = hint_caption(state)
  local hint = UI.label(header, "crot-commander-hint",
    hint_caption_current or "", UI.COLOR.muted)
  hint.visible = hint_caption_current ~= nil

  UI.separator(frame)

  -- 模式：原版图标，一排两个，整组在面板内居中。
  local mode_grid = UI.mode_buttons(frame, PREFIX, state.pending, has_units, nil, 2)
  mode_grid.style.horizontally_stretchable = true
  mode_grid.style.horizontal_align = "center"

  -- 巡逻操作：仅“选中巡逻模式”或“已选无人机里有巡逻模式”时显示。
  local actions = frame.add({
    type = "flow",
    name = ACTIONS,
    direction = "vertical",
  })
  local function action(name, caption, enabled)
    local button = actions.add({ type = "button", name = name, caption = caption })
    button.enabled = enabled and true or false
    return button
  end
  action("crot-commander-patrol-start", { "crot.drone-patrol-start" }, has_units and waypoints > 0)
  action("crot-commander-patrol-stop", { "crot.drone-patrol-stop" }, has_units and waypoints > 0)
  action("crot-commander-clear", { "crot.commander-clear" }, has_units)
  actions.visible = has_patrol(state)

  local recall = frame.add({
    type = "button",
    name = PREFIX .. "recall",
    caption = { "crot.mode-recall" },
  })
  recall.enabled = has_units

  UI.separator(frame)
  local caption1, caption2 = counts_caption(state)
  UI.label(frame, "crot-commander-counts-1", caption1, UI.COLOR.accent)
  UI.label(frame, "crot-commander-counts-2", caption2, UI.COLOR.muted)

  -- 固定在屏幕右侧贴边；纵向放在屏幕约 50% 处。
  -- location 的单位是物理显示像素（不是 display_resolution / display_scale 的 GUI 单位），
  -- 所以面板宽度要先乘 display_scale，否则 4K + 200% 缩放时会停在屏幕中间。
  local resolution = player.display_resolution
  local scale = player.display_scale or 1
  local screen_width = resolution.width
  local screen_height = resolution.height
  local x = math.max(8, screen_width - PANEL_WIDTH * scale)
  local y = math.max(80, math.floor(screen_height * 0.50))
  frame.location = { x = x, y = y }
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

local function same_units(a, b)
  if #a ~= #b then return false end
  for index = 1, #a do
    if a[index] ~= b[index] then return false end
  end
  return true
end

--- 把引擎的 player.spidertron_remote_selection 同步到指令器 state。
--- 遥控器选择由引擎维护；这里只做过滤/排序/面板刷新。
--- @return boolean changed
local function sync_selection(player, state)
  local units = selected_units(player, player.spidertron_remote_selection)
  if same_units(state.units, units) then return false end

  state.units = units
  local position = player.position or { x = 0, y = 0 }
  state.position = { x = position.x, y = position.y }
  state.surface_index = player.physical_surface_index
  -- 选择批次变了：旧待定点/待确认/航点计数/巡逻 route 不继承。
  state.pending = nil
  state.confirm = nil
  state.waypoints = nil
  state.patrol_route = nil

  if player.gui.screen[FRAME] then refresh_gui(player) end
  return true
end

--- 测试/调试入口：主动同步一次遥控器选择并保证面板存在。
function M.sync(player)
  if not (player and player.valid) then return end
  local state = request_state(player)
  sync_selection(player, state)
  if not player.gui.screen[FRAME] then
    open_gui(player)
  else
    refresh_gui(player)
  end
end

--- 只召回玩家召回半径内、同一地表的已选无人机；范围外的保持原样。
--- 胶囊会从无人机当前位置飞回玩家，落地后进入背包。
local function recall(player, units)
  local setting = player.mod_settings["crot-commander-recall-radius"]
  local radius = (setting and tonumber(setting.value)) or Runtime.commander_recall_radius
  local recalled, skipped = Recall.recall_player(player, units, radius)
  return recalled, skipped, radius
end

local function slot_point(position, index, count)
  return Math.formation_grid_point(position, index, count, Runtime.formation_spacing)
end

local function apply_mode(player, state, mode, position)
  local touched = 0
  local count = #state.units

  -- 巡逻：同一批选择共享一个 route key，地面只画一条带序号的航线。
  local patrol_route = nil
  if mode == "patrol" then
    patrol_route = state.patrol_route
    if not patrol_route then
      for _, unit_number in ipairs(state.units) do
        local record = storage.crot.drone[unit_number]
        if record then
          patrol_route = PatrolView.new_route(record)
          state.patrol_route = patrol_route
          break
        end
      end
    end
  end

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

  -- 共享航线的地面标记用点击中心；每架无人机自己的 waypoints 仍是阵列槽位。
  if mode == "patrol" and patrol_route then
    PatrolView.add_waypoint(patrol_route, position)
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

      if mode == "patrol" and patrol_route then
        if record.patrol_route and record.patrol_route ~= patrol_route then
          PatrolView.clear(record)
        end
        record.patrol_route = patrol_route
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
    -- 面板与已选批次保持；允许连续右键添加航点。标记已经画在点击中心，
    -- 不再刷屏提示“已添加航点”。
    state.waypoints = total_waypoints(state)
    state.pending = "patrol"
    refresh_gui(player)
    return
  end

  if mode == "attack" then
    player.print({ "crot.commander-attack-applied", touched })
  elseif mode ~= "move" then
    player.print({ "crot.commander-applied", touched, { "crot.mode-" .. mode } })
  end

  -- 选点在右键落地后结束；面板保持打开，无人机仍处于已选状态。
  state.pending = nil
  state.confirm = nil
  refresh_gui(player)
end

--- 遥控器右键使用后，引擎会先把选中蜘蛛的 autopilot 指向点击点。
--- SpidertronPatrols 也是在同一个事件里覆盖它；这里同样取消引擎临时移动，
--- 由本模组 AI 在下一轮写入自己的阵列目标/攻击集结/巡逻航点。
local function cancel_engine_move(state)
  for _, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    local entity = record and entity_of(unit_number, record)
    if entity then
      -- 只清目标；不要额外 stop_spider()，避免每次右键给整批播放停止/寻路事件。
      entity.autopilot_destination = nil
    end
  end
end

--- 右键使用 spidertron-remote：按 pending 模式应用移动/攻击/巡逻点。
--- held / skip_sync 只给测试用（benchmark 玩家没有 cursor_stack）。
function M.on_player_used_spidertron_remote(event, held, skip_sync)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end
  if held == nil then held = is_commander_held(player) end
  if not held then return end

  local state = state_of(player.index)
  if not state then return end
  if not player.gui.screen[FRAME] then return end

  if not skip_sync then sync_selection(player, state) end
  if #state.units == 0 then return end

  local position = event.position or player.position
  if not position then return end

  apply_point(player, state, { x = position.x, y = position.y })
  cancel_engine_move(state)
end

--- 每 tick 把引擎遥控器选择同步到面板；左键/框选由引擎处理，没有选择事件。
function M.tick()
  for _, player in pairs(game.players) do
    if player.valid and is_commander_held(player) then
      local state = request_state(player)
      sync_selection(player, state)
      if not player.gui.screen[FRAME] then open_gui(player) end
      MoveView.update(player, state)
    end
  end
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
    local state = request_state(player)
    sync_selection(player, state)
    if not player.gui.screen[FRAME] then
      open_gui(player)
    else
      refresh_gui(player)
    end
  else
    -- 取消指令器：面板消失，已选批次/待定点/航点计数全部清掉，
    -- 避免下次再拿指令器时左键地面还沿用旧的巡逻航点模式。
    MoveView.clear(player.index)
    close_gui(player)
    clear(player.index)
  end

  -- “仅在使用指令器时显示覆盖层”按玩家判断，光标进出都要重算一次。
  Markers.refresh_visibility()
  PatrolView.refresh_visibility()
end

function M.on_player_joined_game(event)
  -- 重新连接时按当前光标状态恢复：还拿着指令器就重建面板，否则清掉旧面板/状态。
  M.on_player_cursor_stack_changed(event)
end

function M.on_player_left_game(event)
  MoveView.clear(event.player_index)
  clear(event.player_index)
end

-- ============================================================
-- GUI 点击
-- ============================================================

function M.on_gui_click(event)
  local element = event.element
  if not element or not element.valid then return false end

  local name = element.name
  if name ~= "crot-commander-clear"
    and name ~= "crot-commander-patrol-start" and name ~= "crot-commander-patrol-stop"
    and name:sub(1, #PREFIX) ~= PREFIX then
    return false
  end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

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
    state.pending = nil
    state.confirm = nil
    refresh_gui(player)
    return true
  end

  if name == "crot-commander-clear" then
    local route_key = state.patrol_route
    if not route_key then
      for _, unit_number in ipairs(state.units) do
        local record = storage.crot.drone[unit_number]
        if record and record.patrol_route then
          route_key = record.patrol_route
          break
        end
      end
    end
    if route_key then PatrolView.clear_waypoints(route_key) end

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
    state.patrol_route = nil
    state.pending = "patrol"
    state.confirm = nil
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
  -- 但地面上的防御圈只画一个（整批共享），避免几十个圆叠在一起。
  if mode == "defend" then
    local sum_x, sum_y, positioned = 0, 0, 0
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if entity then
        sum_x = sum_x + entity.position.x
        sum_y = sum_y + entity.position.y
        positioned = positioned + 1
      end
    end

    local zone
    if positioned > 0 then
      state.defend_seq = (state.defend_seq or 0) + 1
      zone = {
        group_key = string.format("squad:%d:%d:%d",
          player.index, game.tick, state.defend_seq),
        center = { x = sum_x / positioned, y = sum_y / positioned },
      }
    end

    local touched = 0
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity then
        local point = { x = entity.position.x, y = entity.position.y }
        if Deploy.set_mode_at(record, entity, point, "defend", player, nil, zone) then
          touched = touched + 1
          local group = storage.crot.group[record.group_key]
          if group then group.focus = { x = zone and zone.center.x or point.x,
            y = zone and zone.center.y or point.y } end
        end
      end
    end
    state.pending = nil
    state.confirm = nil
    state.waypoints = nil
    state.patrol_route = nil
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

    local touched, skipped, radius = recall(player, state.units)
    if touched > 0 then
      player.print({ "crot.commander-recalled", touched, radius })
    end
    if skipped > 0 then
      player.print({ "crot.commander-recall-skipped", skipped, radius })
    end
    if touched == 0 and skipped == 0 then
      player.print({ "crot.commander-recall-none", radius })
    end
    -- 半径外的无人机保留在已选批次里，方便靠近后再召回。
    prune_units(state)
    state.pending = nil
    state.confirm = nil
    state.waypoints = nil
    state.patrol_route = nil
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
    state.patrol_route = nil
    refresh_gui(player)
    return true
  end

  -- 巡逻：立即切模式（等待右键添加航点）；攻击保留待定点，右键时才应用。
  if mode == "patrol" then
    -- 选中批次里已经有一条航线时沿用，避免重复建 route。
    state.patrol_route = nil
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      if record and record.patrol_route then
        state.patrol_route = record.patrol_route
        break
      end
    end

    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      local entity = record and entity_of(unit_number, record)
      if record and entity then
        Deploy.prepare_mode(record, entity)
        record.mode = "patrol"
        record.patrol_active = false
        record.arrived_tick = nil
        record.last_destination = nil
        -- 这批无人机已有别的航线时，切换前先解除旧航线引用。
        if record.patrol_route and state.patrol_route
          and record.patrol_route ~= state.patrol_route then
          PatrolView.clear(record)
        end
        Deploy.apply_mode(record, entity, player)
        PatrolView.refresh(record, entity)
      end
    end
    state.waypoints = total_waypoints(state)
  else
    state.waypoints = nil
    state.patrol_route = nil
  end

  state.pending = mode
  state.confirm = nil
  if mode == "attack" then
    player.print({ "crot.commander-attack-pick" })
  elseif mode == "patrol" then
    player.print({ "crot.commander-patrol-pick" })
  end
  refresh_gui(player)
  return true
end

--- 测试/调试用：按已存在的 commander state 重建面板。
function M.open(player)
  if player and player.valid then open_gui(player) end
end

return M
