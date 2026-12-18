--[[
  control.lua —— 事件接线。

  模块分工：
    scripts/capacity.lua    最大部署数量 + follow 名额
    scripts/deploy.lua      胶囊投掷 -> 生成 / 注册 / 弹药 / 清理
    scripts/speed.lua       按机型挂隐藏速度贴纸（vehicle_speed_modifier）
    scripts/ai.lua          组级 AI 与四种模式
    scripts/commander.lua   指令器 GUI 与批量改模式
    scripts/patrol_view.lua 共享巡逻航线（一条线 + 航点序号）
    scripts/overlays.lua    防御/航线/攻击覆盖层可见性
    scripts/markers.lua     防御范围圆 + 攻击目标标记
    scripts/drone_panel.lua 无人机只读面板（relative GUI）
    scripts/ui.lua          共享 UI 构件
    scripts/upgrade.lua     mk2 / mk3 换装
    scripts/regen.lua       被动回血（分桶）
    scripts/drone_port.lua  无人机港 + 港口面板（relative GUI）
    scripts/compat/*        与 SpidertronEnhancements / SpidertronPatrols 的隔离
]]

local CompatSP = require("scripts/compat/spidertron-patrols")
local Capacity = require("scripts/capacity")
local Deploy = require("scripts/deploy")
local AI = require("scripts/ai")
local Commander = require("scripts/commander")
local Upgrade = require("scripts/upgrade")
local Regen = require("scripts/regen")
local DronePort = require("scripts/drone_port")
local DronePanel = require("scripts/drone_panel")
local UI = require("scripts/ui")
local Models = require("prototypes/config/models")
local Runtime = require("scripts/config")
local Ammo = require("scripts/ammo")
local AmmoCleanup = require("scripts/ammo_cleanup")
local Targeting = require("scripts/targeting")
local Markers = require("scripts/markers")
local PatrolView = require("scripts/patrol_view")
local MoveView = require("scripts/move_view")
local Recall = require("scripts/recall")

-- ============================================================
-- 集成接口（供其它模组 / 自动化测试调用）
-- ============================================================
-- 由文件后部的 on_player_used_spidertron_remote 注册处赋值；测试遥控器事件
-- 本身不能被 script.raise_event 触发（2.1 限制），所以通过同一个 dispatcher 验证。
local dispatch_spidertron_remote

remote.add_interface("crot", {
  --- 生成一架无人机并登记（测试用；正常游玩请用胶囊）
  spawn = function(model, mk, position, owner_index, quality)
    local force = game.forces.player
    local player = owner_index and owner_index > 0 and game.get_player(owner_index) or nil
    if player then force = player.force end

    local surface = game.surfaces[1]
    local name = Models.entity_name(model, mk)
    local entity = surface.create_entity({
      name = name,
      position = position,
      force = force,
      quality = quality,
    })
    if not entity then return nil end

    local owner = {
      index = owner_index or 0,
      force = force,
      valid = (owner_index or 0) > 0,
      character = player and player.character or nil,
    }
    Deploy.register(entity, owner, model, mk)
    return entity.unit_number
  end,

  --- 测试/调试：覆盖"新机默认模式"。per-user 设置只能由定义它的模组修改，
  --- 测试 mod 改不了玩家的 mod_settings，所以留一个显式钩子。
  debug_set_default_mode = function(value)
    storage.crot.debug_default_mode = value
    return true
  end,

  --- 创建并登记一个无人机港
  create_port = function(position)
    local surface = game.surfaces[1]
    local entity = surface.create_entity({
      name = Models.DRONE_PORT,
      position = position,
      force = game.forces.player,
    })
    if not entity then return nil end
    DronePort.register(entity)
    return entity.unit_number
  end,

  --- 往港口塞胶囊（可选品质）
  port_insert = function(unit_number, capsule, count, quality)
    local port = storage.crot.port[unit_number]
    if not (port and port.entity and port.entity.valid) then return false end
    return DronePort.insert_capsules(port, capsule, count or 1, quality or "normal") > 0
  end,

  --- 测试/调试：立即尝试部署一次（不等部署间隔）
  port_deploy_once = function(unit_number)
    local port = storage.crot.port[unit_number]
    if not (port and port.entity and port.entity.valid) then return false end
    DronePort.deploy_once(port)
    return true
  end,

  --- 测试/调试：召回部署半径内的本港无人机
  port_recall = function(unit_number)
    local port = storage.crot.port[unit_number]
    if not port then return 0, 0 end
    return DronePort.recall(port)
  end,

  --- 测试/调试：开关某个港口的自动部署（不影响手动部署/召回）
  port_set_auto = function(unit_number, enabled)
    local port = storage.crot.port[unit_number]
    if not port then return false end
    port.auto_deploy = enabled and true or false
    return true
  end,

  --- 测试/调试：港口部署数量/统计/召回中的投掷物
  port_state = function(unit_number)
    local port = storage.crot.port[unit_number]
    if not port then return nil end

    local deployed = {}
    local by_model = { defender = 0, sentry = 0, destroyer = 0, other = 0 }
    for unit, entity in pairs(port.deployed) do
      if entity and entity.valid then
        deployed[#deployed + 1] = unit
        local record = storage.crot.drone[unit]
        local model = record and record.model
        if by_model[model] then
          by_model[model] = by_model[model] + 1
        else
          by_model.other = by_model.other + 1
        end
      end
    end

    local launches = 0
    for _, launch in ipairs(storage.crot.port_launch or {}) do
      if launch.port == unit_number then launches = launches + 1 end
    end

    return {
      unit_number = unit_number,
      mode = port.mode,
      auto_deploy = port.auto_deploy,
      attack_gather = port.attack_gather,
      deploy_radius = DronePort.deploy_radius(),
      deployed = deployed,
      deployed_count = #deployed,
      by_model = by_model,
      launch_pending = launches,
      recall_pending = Recall.pending_count(),
    }
  end,

  set_mode = function(unit_number, mode, x, y)
    local record = storage.crot.drone[unit_number]
    if not record then return false end

    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if entity and entity.valid and x and y then
      local player = (record.player_index > 0) and game.get_player(record.player_index) or nil
      return Deploy.set_mode_at(record, entity, { x = x, y = y }, mode, player)
    end

    if mode == "move" and x and y then
      record.mode = "move"
      record.anchor = { x = x, y = y }
      record.move_target = { x = x, y = y }
      record.move_arrived = false
      record.waypoints = {}
      record.waypoint_index = 1
      record.patrol_active = false
    else
      record.mode = mode
      if x and y then record.anchor = { x = x, y = y } end
    end
    record.last_destination = nil
    record.arrived_tick = nil
    Deploy.rearm_attack(record)
    return true
  end,

  --- 测试/调试：一批无人机共享一个攻击 sortie（真实指令器路径也是共享的）
  set_attack = function(units, x, y)
    local sortie
    for _, unit_number in ipairs(units or {}) do
      local record = storage.crot.drone[unit_number]
      local group = record and storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if record and entity and entity.valid then
        if not sortie then
          sortie = Targeting.create_sortie(
            entity.surface, { x = x, y = y }, Targeting.attack_radius(), record.player_index or 0)
        end
        Deploy.set_mode_at(record, entity, { x = x, y = y }, "attack", nil, sortie)
      end
    end
    return sortie and sortie.id or nil
  end,

  --- 测试/调试：按 unit_number 取无人机实体
  entity = function(unit_number)
    local record = storage.crot.drone[unit_number]
    if not record then return nil end
    local group = storage.crot.group[record.group_key]
    return group and group.member[unit_number] or nil
  end,

  --- 测试/调试：按 unit_number 取港口实体
  port_entity = function(unit_number)
    local port = storage.crot.port[unit_number]
    return port and port.entity or nil
  end,

  --- 测试/调试：开关单架无人机的巡逻自动运行
  set_patrol_active = function(unit_number, active)
    local record = storage.crot.drone[unit_number]
    if not record then return false end
    record.patrol_active = active and true or false
    record.arrived_tick = nil
    record.last_destination = nil
    return true
  end,

  --- 单架无人机的运行时状态（测试与调试用）
  drone_state = function(unit_number)
    local record = storage.crot.drone[unit_number]
    if not record then return nil end

    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if not (entity and entity.valid) then return nil end

    local target = record.combat_target
    if target and not target.valid then target = nil end
    local threat_target = record.threat_target
    if threat_target and not threat_target.valid then threat_target = nil end
    local destination = record.last_destination
    local sortie = record.sortie
    local combat_move = record.combat_move

    local ammo = {}
    local ammo_quality = {}
    local inventory = entity.get_inventory(defines.inventory.spider_ammo)
    if inventory then
      for i = 1, #inventory do
        local stack = inventory[i]
        if stack and stack.valid_for_read then
          ammo[stack.name] = (ammo[stack.name] or 0) + stack.count
          ammo_quality[stack.name] = stack.quality and stack.quality.name or "normal"
        end
      end
    end

    return {
      mode = record.mode,
      position = { x = entity.position.x, y = entity.position.y },
      anchor = { x = record.anchor.x, y = record.anchor.y },
      combat_target = target and { x = target.position.x, y = target.position.y } or nil,
      combat_target_id = target and target.unit_number or nil,
      threat_target = threat_target and { x = threat_target.position.x, y = threat_target.position.y } or nil,
      threat_target_id = threat_target and threat_target.unit_number or nil,
      destination = destination and { x = destination.x, y = destination.y } or nil,
      combat_move = combat_move and {
        key = combat_move.key,
        phase = combat_move.phase,
        leg = combat_move.leg and { x = combat_move.leg.x, y = combat_move.leg.y } or nil,
        leg_index = combat_move.leg_index,
        leg_started = combat_move.leg_started,
        direction = combat_move.direction,
        direction_since = combat_move.direction_since,
        last_reverse_leg = combat_move.last_reverse_leg,
        timeouts = combat_move.timeouts,
        angle = combat_move.angle,
        radius = combat_move.radius,
        distance = combat_move.distance,
      } or nil,
      gather_start = record.gather_start,
      gather = AI.attack_gather(record),
      gather_ready = sortie and sortie.ready or 0,
      ready = record.attack_ready,
      committed = record.attack_committed,
      attack_done = record.attack_done,
      sortie_id = sortie and sortie.id or nil,
      sortie_total = sortie and #sortie.targets or 0,
      sortie_started = sortie and sortie.started or false,
      sortie_exhausted = sortie and sortie.exhausted or false,
      sortie_target = (sortie and sortie.current and sortie.current.valid)
        and { x = sortie.current.position.x, y = sortie.current.position.y } or nil,
      sortie_target_id = (sortie and sortie.current and sortie.current.valid)
        and sortie.current.unit_number or nil,
      move_target = record.move_target and { x = record.move_target.x, y = record.move_target.y } or nil,
      move_arrived = record.move_arrived,
      engaged = game.tick < (record.engaged_until or 0),
      defend_radius = Targeting.aggro_radius(),
      attack_radius = Targeting.attack_radius(),
      zone_key = record.zone_key,
      zone_group = record.zone_group,
      zone_center = record.zone_center and { x = record.zone_center.x, y = record.zone_center.y } or nil,
      port_unit_number = record.port_unit_number,
      waypoint_index = record.waypoint_index,
      waypoint_count = #record.waypoints,
      waypoints = record.waypoints,
      arrived_tick = record.arrived_tick,
      operable = entity.operable,
      quality = entity.quality and entity.quality.name or "normal",
      ammo = ammo,
      ammo_quality = ammo_quality,
    }
  end,

  --- 港口库存过滤信息（测试/诊断）
  port_inventory_info = function(unit_number)
    return DronePort.inventory_info(unit_number)
  end,

  --- 手动清扫某个位置附近的本模组弹药（测试/兜底）
  clean_ammo = function(x, y, radius)
    local surface = game.surfaces[1]
    if not (surface and x and y) then return 0 end
    return AmmoCleanup.clean_area(surface, { x = x, y = y }, radius or 100)
  end,

  --- 性能基准：临时关闭 AI（仅测试用）
  set_ai_enabled = function(enabled)
    storage.crot.ai_enabled = enabled and true or false
    return storage.crot.ai_enabled
  end,

  --- 测试/调试：把一组无人机塞进玩家的蜘蛛遥控器选择集
  --- （模拟原版 / SpidertronPatrols / 其它遥控器先选中）
  set_remote_selection = function(units)
    local player = game.players[1]
    if not (player and player.valid) then return 0 end

    local entities = {}
    for _, unit_number in ipairs(units or {}) do
      local record = storage.crot.drone[unit_number]
      local group = record and storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if entity and entity.valid then entities[#entities + 1] = entity end
    end
    player.spidertron_remote_selection = entities
    return #entities
  end,

  --- 测试/调试：当前玩家的蜘蛛遥控器选择集（unit_number 数组）
  remote_selection = function()
    local player = game.players[1]
    if not (player and player.valid) then return {} end

    local out = {}
    for _, entity in ipairs(player.spidertron_remote_selection or {}) do
      out[#out + 1] = entity and entity.valid and entity.unit_number or -1
    end
    return out
  end,

  --- 测试/调试：立即执行一次遥控器选择清理（正常由 on_tick 每 tick 执行）
  guard_remote_selection = function()
    return CompatSP.guard_remote_selection()
  end,

  --- 测试/调试：共享巡逻航线状态（一条线/序号渲染）
  patrol_route_info = function()
    local list = {}
    for key, route in pairs(storage.crot.patrol_route or {}) do
      local members = 0
      for _ in pairs(route.members or {}) do members = members + 1 end
      list[#list + 1] = {
        key = key,
        count = route.count or 0,
        leader = route.leader,
        members = members,
        renders = route.renders and #route.renders or 0,
        -- 地面标记/序号使用的点击中心（测试断言用）。
        waypoints = route.waypoints,
      }
    end
    return { routes = #list, list = list }
  end,

  --- 攻击 sortie 状态（测试/调试）
  sortie_info = function(unit_number)
    local record = storage.crot.drone[unit_number]
    local sortie = record and record.sortie
    if not (sortie and Targeting.is_alive(sortie)) then return nil end
    return {
      id = sortie.id,
      total = #sortie.targets,
      ready = sortie.ready,
      started = sortie.started,
      exhausted = sortie.exhausted,
      current_id = sortie.current and sortie.current.unit_number or nil,
      current_position = (sortie.current and sortie.current.valid)
        and { x = sortie.current.position.x, y = sortie.current.position.y } or nil,
    }
  end,

  --- 测试/调试：直接打开港口自绘面板（无头/图形截图用）
  open_port_ui = function(unit_number)
    local player = game.players[1]
    local port = storage.crot.port[unit_number]
    if player and player.valid and port then
      DronePort.open(player, port)
      return true
    end
    return false
  end,

  --- 测试/调试：用一组无人机打开指令器面板
  open_commander_ui = function(units)
    local player = game.players[1]
    if not (player and player.valid) then return false end
    local position = nil
    if units and units[1] then
      local record = storage.crot.drone[units[1]]
      local group = record and storage.crot.group[record.group_key]
      local entity = group and group.member[units[1]]
      if entity and entity.valid then position = { x = entity.position.x, y = entity.position.y } end
    end
    storage.crot.commander[player.index] = {
      units = units or {},
      position = position or { x = 0, y = 0 },
      surface_index = player.physical_surface_index,
    }
    Commander.open(player)
    return true
  end,

  --- 测试/调试：模拟点击指令器面板上的按钮
  commander_click = function(name)
    local player = game.players[1]
    local frame = player and player.gui.screen["crot-commander-frame"]
    if not (frame and frame.valid) then return false end

    local function find(element)
      if element.name == name
        or element.name == "crot-mode-" .. name
        or element.name == "crot-commander-" .. name then
        return element
      end
      for _, child in ipairs(element.children) do
        local found = find(child)
        if found then return found end
      end
      return nil
    end

    local element = find(frame)
    if not (element and element.valid) then return false end
    return Commander.on_gui_click({ player_index = player.index, element = element })
  end,

  --- 测试/调试：模拟右键使用指令器遥控器（on_player_used_spidertron_remote）
  commander_point = function(x, y)
    local player = game.players[1]
    if not (player and player.valid) then return false end
    Commander.on_player_used_spidertron_remote({
      player_index = player.index,
      position = { x = x, y = y },
    }, true, true)
    return true
  end,

  --- 测试/调试：按真实 on_player_used_spidertron_remote 的接线走一遍分发器。
  --- 注意不是直接调用 Commander：它用来验证“本模组指令器放行、外来遥控器
  --- 立即撤销引擎临时命令”的事件级隔离。调用前可先设置光标和选择集。
  debug_use_spidertron_remote = function(x, y)
    local player = game.players[1]
    if not (player and player.valid and dispatch_spidertron_remote) then return false end
    dispatch_spidertron_remote({
      name = defines.events.on_player_used_spidertron_remote,
      tick = game.tick,
      player_index = player.index,
      position = { x = x, y = y },
    })
    return true
  end,

  --- 测试/调试：模拟遥控器左键选中一批无人机，然后同步面板
  commander_select = function(units)
    local player = game.players[1]
    if not (player and player.valid) then return false end

    local entities = {}
    for _, unit_number in ipairs(units or {}) do
      local record = storage.crot.drone[unit_number]
      local group = record and storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if entity and entity.valid then entities[#entities + 1] = entity end
    end

    player.spidertron_remote_selection = entities
    Commander.sync(player)
    return true
  end,

  --- 测试/调试：模拟任务栏选中/取消指令器。
  --- benchmark 客户端没有 cursor_stack（玩家未实际连接），所以有光标时走
  --- 真实 set_stack/clear_cursor，没有光标时直接走同一个 handler 的 held 分支。
  commander_cursor = function(held)
    local player = game.players[1]
    if not (player and player.valid) then return false end

    if player.cursor_stack then
      if held then
        player.cursor_stack.set_stack({ name = Models.COMMANDER, count = 1 })
      else
        player.clear_cursor()
      end
    end
    if not held then
      -- benchmark 没有真实光标，引擎不会帮我们清选择集；手动模拟 Q 的行为。
      player.spidertron_remote_selection = {}
    end
    Commander.on_player_cursor_stack_changed({ player_index = player.index }, held and true or false)
    return true
  end,

  --- 测试/调试：查看指令器选择状态
  commander_state = function()
    local player = game.players[1]
    local state = player and storage.crot.commander[player.index]
    if not state then return nil end
    local modes = { follow = 0, defend = 0, attack = 0, patrol = 0, move = 0 }
    for _, unit_number in ipairs(state.units) do
      local record = storage.crot.drone[unit_number]
      if record and modes[record.mode] then modes[record.mode] = modes[record.mode] + 1 end
    end
    local frame = player.gui.screen["crot-commander-frame"]
    return {
      units = #state.units,
      pending = state.pending,
      waypoints = state.waypoints,
      modes = modes,
      panel = frame ~= nil and frame.valid or false,
      location = frame and frame.location or nil,
      screen_width = player.display_resolution.width / (player.display_scale or 1),
      screen_height = player.display_resolution.height,
      stats = frame and frame["crot-commander-counts-1"]
        and frame["crot-commander-counts-1"].caption or nil,
    }
  end,

  --- 走真实投掷落地路径（create_entity + on_trigger_created）的测试入口
  spawn_via_trigger = function(model, mk, position)
    local surface = game.surfaces[1]
    local entity = surface.create_entity({ name = Models.entity_name(model, mk), position = position, force = game.forces.player })
    if not entity then return nil end
    Deploy.on_trigger_created({ entity = entity })
    return entity.unit_number
  end,

  swap = function(unit_number, mk)
    return Upgrade.swap_one(unit_number, mk)
  end,

  entity_name = function(unit_number)
    local record = storage.crot.drone[unit_number]
    if not record then return nil end
    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    return entity and entity.valid and entity.name or nil
  end,

  state = function()
    local drones = 0
    for _ in pairs(storage.crot.drone) do drones = drones + 1 end
    local force = game.forces.player
    return {
      drones = drones,
      ports = #storage.crot.port_list,
      deployed = Capacity.count(force.name, game.surfaces[1].index),
      limit = Capacity.deploy_limit(force),
      recall_pending = Recall.pending_count(),
    }
  end,
})

-- ============================================================
-- storage 初始化 / 迁移
-- ============================================================

local function setup_storage()
  storage.crot = storage.crot or {}
  local s = storage.crot

  s.drone = s.drone or {}             -- [unit_number] = record
  s.group = s.group or {}             -- ["owner|surface"] = group
  s.commander = s.commander or {}     -- [player_index] = { units = {...}, position, pending }
  s.count = s.count or {}             -- [force_name][surface_index] = deployed count

  s.port = s.port or {}               -- [unit_number] = port
  s.port_list = s.port_list or {}     -- array of port unit numbers
  s.port_cursor = s.port_cursor or 0
  s.port_gui = s.port_gui or {}       -- 旧版港口浮窗（保留字段以兼容旧存档）

  s.ui = s.ui or {}                   -- [player_index] = { kind = "port"|"drone", unit_number }

  s.swap_queue = s.swap_queue or {}   -- [force_name] = { target_mk, list, index }
  s.sp_dock = s.sp_dock or {}         -- [unit_number] = SpidertronPatrols dock（禁止我方无人机停靠）
  s.port_deploy = s.port_deploy or {} -- 港口投掷中的胶囊（数组，按落点匹配）
  s.port_launch = s.port_launch or {} -- 舱门打开后待发射的胶囊（数组）
  s.recall_projectile = s.recall_projectile or {} -- 召回胶囊投掷物

  -- 攻击 sortie / 扫描缓存 / 地面标记
  s.sortie = s.sortie or {}           -- [id] = sortie
  s.sortie_id = s.sortie_id or 0
  s.sortie_by_anchor = s.sortie_by_anchor or {}
  s.zone_scan = s.zone_scan or {}     -- [key] = { tick, enemies }
  s.scan_round = s.scan_round or { tick = -1, zone_used = 0, threat_used = 0, sorties_created = 0 }
  s.zone = s.zone or {}               -- [key] = { refs, render, center, radius, ... }
  s.marker_counts = s.marker_counts or { zone = 0, target = 0 }
  s.patrol_route = s.patrol_route or {} -- [key] = 共享巡逻航线（一条线 + 序号）
  s.patrol_route_id = s.patrol_route_id or 0
  s.move_view = s.move_view or {}       -- [player_index] = 指令器移动路径预览 handles

  -- 弹药清扫 / 提示节流
  s.ammo_sweep = s.ammo_sweep or {}   -- [surface_index] = { {position, next_tick, expire_tick}, ... }
  s.ammo_notice = s.ammo_notice or {}
  s.port_clean_notice = s.port_clean_notice or {}
  s.follow_notice = s.follow_notice or {}
  s.player_ammo_sweep = s.player_ammo_sweep or 0
  s.ai_enabled = (s.ai_enabled ~= false)

  -- 旧版数据：目标登记表已被攻击 sortie 取代，清空释放内存
  s.target = nil
  s.se_cleanup = nil
end

local function on_init()
  setup_storage()
  CompatSP.exclude_from_spidertron_patrols()
  CompatSP.scan_docks()

  local diagnostics = CompatSP.diagnose()
  log(string.format(
    "[crot] init: sp_loaded=%s still_allowed_by_sp=%s",
    tostring(diagnostics.sp_loaded),
    tostring(diagnostics.still_allowed_by_sp)
  ))
end

local function on_load()
  -- 读档时不能访问 game；只修正 SP 的全局白名单（幂等）
  CompatSP.exclude_from_spidertron_patrols()
end

local function migrate_records()
  for _, record in pairs(storage.crot.drone) do
    -- maneuver_phase / attack_counted 是 0.2.0 新字段：没有它们的就是旧存档 record。
    local is_old = (record.maneuver_phase == nil) or (record.attack_counted == nil)

    if is_old then
      -- 旧攻击状态全部重置，由 AI 按 anchor 懒建 sortie
      record.sortie = nil
      record.attack_origin = nil
      record.target_scan_tick = nil
      record.attack_ready = false
      record.attack_counted = false
      record.attack_committed = false
      record.attack_done = false
      record.combat_target = nil
      record.maneuver_phase = ((record.unit_number or 0) % 628) / 100
      record.zone_key = nil
      record.move_target = nil
      record.move_arrived = false
      record.combat_origin = nil
      record.combat_move = nil
      record.patrol_pause_start = nil
      record.follow_cleared = false
    end

    -- 所有存档：补齐可能缺的字段；威胁/缓存是易失数据，清掉重算。
    record.attack_counted = record.attack_counted or false
    record.attack_ready = record.attack_ready or false
    record.attack_committed = record.attack_committed or false
    record.attack_done = record.attack_done or false
    record.quality = record.quality or "normal"
    record.port_unit_number = record.port_unit_number or nil
    record.zone_group = record.zone_group or nil
    record.zone_center = record.zone_center or nil
    record.threat = nil
    record.threat_target = nil
    record.engaged_until = 0
    record.threat_forced = false
    record.next_threat_scan = 0
    -- 交战盘旋状态引用目标 unit_number / 当前航点；配置变化后清掉重新接入。
    record.combat_move = nil
    -- 卡住自愈的运行时状态（旧存档没有这些字段）：清掉重算
    record.stuck_x = nil
    record.stuck_y = nil
    record.stuck_since = nil
    record.unstick_until = nil
    record.unstick_attempts = nil
    record.escape_goal = nil
    record.escape_until = nil
    -- 渲染句柄由 PatrolView.clear_all/refresh_all 统一处理，这里只清字段，
    -- 不要释放 route 成员关系（否则配置变化后共享航线会散架）。
    record.patrol_renders = nil
  end
end

local function on_configuration_changed()
  setup_storage()
  migrate_records()

  -- 旧渲染句柄全部失效；清掉后由 AI/PatrolView 懒重建
  Markers.clear_all()
  PatrolView.clear_all()
  PatrolView.refresh_all()
  MoveView.clear_all()
  storage.crot.zone_scan = {}
  storage.crot.ammo_sweep = {}

  CompatSP.exclude_from_spidertron_patrols()
  CompatSP.scan_docks()
  DronePort.scan_all_ports()

  -- 旧版港口有每港半径 / 四模式 / 过滤器；2.7 统一改成全局部署半径、
  -- 防御/攻击两种模式、6 格普通容器。
  for _, port in pairs(storage.crot.port) do
    port.radius = nil
    port.stock_sig = nil
    port.pending = 0
    if port.mode ~= "defend" and port.mode ~= "attack" then port.mode = "defend" end
  end

  -- 舱门打开期间等待发射的胶囊还没从库存扣除，直接清空队列即可。
  storage.crot.port_launch = {}

  -- 投掷物在配置变化后可能失效：把未完成的召回胶囊直接结算，避免丢失。
  Recall.recover()
end

script.on_init(on_init)
script.on_load(on_load)
script.on_configuration_changed(on_configuration_changed)

-- ============================================================
-- 部署 / 指令器
-- ============================================================

-- 指令器是 spidertron-remote：左键由引擎选中蜘蛛，右键触发
-- on_player_used_spidertron_remote；选择集变化没有事件，由 Commander.tick 每 tick 同步。
-- 光标持有指令器时面板常驻；取消指令器（清空光标/换物品）时面板与选择状态一起清掉。
-- 同一个事件处理器必须同时接两种来源：
--   1) 本模组指令器 -> Commander 应用自己的移动/攻击/巡逻命令；
--   2) 原版或其它 mod 的蜘蛛遥控器 -> 立即撤销引擎在事件之前写下的临时自动移动。
-- Factorio 每个 mod 对同一事件只能注册一个 handler，后注册会覆盖前一个，因此这里
-- 必须由一个 dispatcher 顺序调用两者。
dispatch_spidertron_remote = function(event)
  Commander.on_player_used_spidertron_remote(event)
  CompatSP.on_player_used_spidertron_remote(event)
end
script.on_event(defines.events.on_player_used_spidertron_remote, dispatch_spidertron_remote)

-- 快捷栏按钮 / 默认快捷键（Shift+Alt+A）：把指令器放进光标。
-- 注意：custom-input 的 action="lua" 触发的是同名 CustomInputEvent
-- （script.on_event("give-crot-drone-commander")），不是 on_lua_shortcut；
-- 快捷栏按钮才走 on_lua_shortcut。两个入口共用下面的发放逻辑。
local function give_commander(player_index)
  local player = game.get_player(player_index)
  if not (player and player.valid) then return end

  local tech = player.force.technologies["defender"]
  if not (tech and tech.researched) then return end

  local cursor = player.cursor_stack
  if not cursor then return end
  if cursor.valid_for_read and cursor.name == Models.COMMANDER then return end
  cursor.set_stack({ name = Models.COMMANDER, count = 1 })
end

script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name ~= "give-crot-drone-commander" then return end
  give_commander(event.player_index)
end)

script.on_event("give-crot-drone-commander", function(event)
  give_commander(event.player_index)
end)

script.on_event(defines.events.on_player_cursor_stack_changed, function(event)
  Commander.on_player_cursor_stack_changed(event)
  DronePort.on_player_cursor_stack_changed(event)
  -- 玩家把本模组指令器换成原版/其它蜘蛛遥控器的同一 tick 内，立即把前一刻
  -- 还留在引擎选择集里的本模组无人机清掉（光标仍持有本模组指令器时 guard 会跳过）。
  CompatSP.guard_remote_selection()
end)
script.on_event(defines.events.on_player_joined_game, function(event)
  Commander.on_player_joined_game(event)
  Markers.refresh_visibility()
  PatrolView.refresh_visibility()
end)
script.on_event(defines.events.on_player_left_game, function(event)
  Commander.on_player_left_game(event)
  Markers.refresh_visibility()
  PatrolView.refresh_visibility()
end)
script.on_event(defines.events.on_player_removed, Commander.on_player_left_game)

-- 覆盖层显示开关（逐用户）变化后立即重算 players/visible。
script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  local setting = event.setting or ""
  if setting:sub(1, #"crot-show-") == "crot-show-"
    or setting == "crot-overlays-only-with-commander" then
    Markers.refresh_visibility()
    PatrolView.refresh_visibility()
  end
end)

-- 胶囊投掷物落地时由 projectile 的 create-entity 触发：注册 + 按科技升级到最高 mk
script.on_event(defines.events.on_trigger_created_entity, function(event)
  -- 旧存档兼容：旧版召回使用部署胶囊投掷物，落地会创建临时无人机。
  if Recall.consume(event) then return end

  local source = event.source
  local pending = DronePort.take_pending_deploy(source and source.position or event.entity.position)

  local unit_number, wanted_mk = Deploy.on_trigger_created(event)

  if unit_number and pending then
    local port = storage.crot.port[pending.port]
    local record = storage.crot.drone[unit_number]
    local group = record and storage.crot.group[record.group_key]
    local drone = group and group.member[unit_number]
    if port and drone then DronePort.apply_deployment(port, drone) end
  end

  if unit_number and wanted_mk then
    local record = storage.crot.drone[unit_number]
    if record and Models.MK_LEVEL[wanted_mk] > Models.MK_LEVEL[record.mk] then
      Upgrade.swap_one(unit_number, wanted_mk)
    end
  end
end)

-- 召回专用投掷物落地：脚本事件直接投递胶囊，不创建任何临时实体。
script.on_event(defines.events.on_script_trigger_effect, function(event)
  Recall.on_script_trigger_effect(event)
end)

-- ============================================================
-- 无人机港：注册
-- ============================================================

local function on_built(event)
  local entity = event.entity or event.created_entity
  if not (entity and entity.valid) then return end

  if entity.name == Models.DRONE_PORT then
    DronePort.register(entity)
  elseif entity.name == "sp-spidertron-dock" then
    CompatSP.register_dock(entity)
  else
    Deploy.on_built(event)
  end
end

script.on_event(defines.events.on_built_entity, on_built)
script.on_event(defines.events.on_robot_built_entity, on_built)
script.on_event(defines.events.script_raised_built, on_built)

script.on_event(defines.events.on_entity_cloned, function(event)
  local destination = event.destination
  if not (destination and destination.valid) then return end

  if destination.name == "sp-spidertron-dock" then
    CompatSP.register_dock(destination)
  elseif destination.name == Models.DRONE_PORT then
    DronePort.register(destination)
  else
    Deploy.on_built({ entity = destination })
  end
end)

-- ============================================================
-- 清理
-- ============================================================

script.on_event(defines.events.on_object_destroyed, function(event)
  if event.type ~= defines.target_type.entity then return end
  DronePort.unregister(event.useful_id)
  CompatSP.unregister_dock(event.useful_id)
  Deploy.unregister(event.useful_id)
end)

-- 回收/挖掘前清空隐藏弹药，不让专属弹药掉落
local function clear_drone_ammo(entity)
  if entity and entity.valid and storage.crot.drone[entity.unit_number] then
    Deploy.clear_ammo(entity)
  end
end

script.on_event(defines.events.on_pre_player_mined_item, function(event)
  clear_drone_ammo(event.entity)
end)
script.on_event(defines.events.on_robot_pre_mined, function(event)
  clear_drone_ammo(event.entity)
end)

-- 死亡：清实体/掉落清单、清 SE 残骸、短时队列清扫。
-- 只处理 spider-vehicle，避免大规模战斗里每个死亡都进 Lua。
script.on_event(defines.events.on_entity_died, function(event)
  AmmoCleanup.on_entity_died(event)
end, { { filter = "type", type = "spider-vehicle" } })

-- 玩家捡到本模组弹药：从主库存/光标移除
script.on_event(defines.events.on_picked_up_item, function(event)
  AmmoCleanup.on_picked_up_item(event)
end)

-- 玩家把物品丢进实体：港口过滤 + 通用弹药清理
script.on_event(defines.events.on_player_dropped_item_into_entity, function(event)
  DronePort.on_item_dropped_into_entity(event)
  AmmoCleanup.on_player_dropped_item_into_entity(event)
end)

-- 被攻击：允许下一轮 AI 立即做一次局部威胁扫描（仍有每架节流）
script.on_event(defines.events.on_entity_damaged, function(event)
  AI.on_entity_damaged(event)
end, { { filter = "type", type = "spider-vehicle" } })

-- ============================================================
-- 研究 -> 换装
-- ============================================================

script.on_event(defines.events.on_research_finished, function(event)
  Upgrade.on_research_finished(event)
end)

-- ============================================================
-- 巡逻到达
-- ============================================================

script.on_event(defines.events.on_spider_command_completed, function(event)
  AI.on_spider_command_completed(event)
end)

-- ============================================================
-- 每 tick：AI / 回血 / 换装 / 港口
-- 用 tick 取模而不是 on_nth_tick，玩家在游戏内改间隔后立刻生效
-- ============================================================

script.on_event(defines.events.on_tick, function()
  Commander.tick()
  AI.update()
  Regen.tick()
  Deploy.tick()
  Upgrade.tick()
  DronePort.tick()
  Recall.tick()
  AmmoCleanup.tick()

  -- SpidertronPatrols 的 dock 不允许停靠我方无人机（发现即强制离站）
  if game.tick % 20 == 0 then
    CompatSP.guard_docks()
  end
  -- 原版/SP/其它任何蜘蛛遥控器：把本模组无人机从选择集里剔除（不按物品名判断）
  CompatSP.guard_remote_selection()

  if game.tick % Runtime.ui_refresh_interval == 0 then
    DronePort.refresh_ui()
    DronePanel.refresh_ui()
  end
end)

-- ============================================================
-- GUI
-- ============================================================

script.on_event(defines.events.on_gui_opened, function(event)
  -- 无人机：关掉原版蜘蛛 GUI，打开只读面板
  if DronePanel.on_gui_opened(event) then return end
  -- 其它实体：港口面板（内部会判断是不是 crot-drone-port）
  if event.entity then DronePort.on_gui_opened(event) end
end)

script.on_event(defines.events.on_gui_click, function(event)
  if DronePort.on_gui_click(event) then return end
  if DronePanel.on_gui_click(event) then return end
  if UI.on_gui_click(event) then return end
  Commander.on_gui_click(event)
end)

script.on_event(defines.events.on_gui_text_changed, function(event)
  if DronePort.on_gui_text_changed(event) then return end
end)

script.on_event(defines.events.on_gui_closed, function(event)
  DronePanel.on_gui_closed(event)
  DronePort.on_gui_closed(event)
end)

-- ============================================================
-- 诊断命令
-- ============================================================

commands.add_command("crot-ui-selftest", "构建一次 Combat Robot Legion 的 UI 组件自检面板（图标/进度条/颜色）", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil
  if not (player and player.valid) then return end

  local ok, err = UI.selftest(player)
  if ok then
    player.print("[crot] UI selftest OK")
  else
    player.print("[crot] UI selftest FAILED: " .. tostring(err))
  end
end)

commands.add_command("crot-dump-config", "打印 Combat Robot Legion 当前生效的设置与派生常量", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil

  local lines = {}
  local function say(text) lines[#lines + 1] = text end

  say("=== Combat Robot Legion active settings ===")

  local global_names = {
    "crot-ai-update-interval", "crot-aggro-radius",
    "crot-regeneration-multiplier",
    "crot-attack-delay", "crot-attack-gather", "crot-attack-radius",
    "crot-port-deploy-radius", "crot-port-deploy-interval", "crot-port-deploy-cap",
    "crot-swap-batch-size", "crot-patrol-wait-seconds",
  }
  for _, name in ipairs(global_names) do
    local setting = settings.global[name]
    if setting then say(("%s = %s"):format(name, tostring(setting.value))) end
  end

  local collision = settings.startup["crot-drone-collision"]
  if collision then say(("crot-drone-collision = %s"):format(tostring(collision.value))) end

  local diagnostics = CompatSP.diagnose()
  say(("SpidertronPatrols loaded=%s still_allowed=%s")
    :format(tostring(diagnostics.sp_loaded), tostring(diagnostics.still_allowed_by_sp)))

  if player and player.valid then
    local drones = 0
    for _, record in pairs(storage.crot.drone) do
      if record.player_index == player.index then drones = drones + 1 end
    end
    say(("drones=%d ports=%d pool=%d/%d"):format(
      drones,
      #storage.crot.port_list,
      Capacity.count(player.force.name, player.physical_surface_index),
      Capacity.deploy_limit(player.force)
    ))
  end

  for _, line in ipairs(lines) do
    if player and player.valid then player.print(line) else log(line) end
  end
end)

commands.add_command("crot-clean-ammo", "清扫指定半径内不在无人机本体里的本模组弹药（默认 100 格）", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil
  if not (player and player.valid and player.physical_surface) then return end

  local radius = tonumber(event.parameter) or 100
  local cleaned = AmmoCleanup.clean_area(player.physical_surface, player.physical_position, radius)
  player.print(("[crot] cleaned %d ammo/corpse entit(ies) within %d tiles"):format(cleaned, radius))
end)
