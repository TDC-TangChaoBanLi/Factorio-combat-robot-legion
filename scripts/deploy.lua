--[[
  部署：胶囊投掷 / 建造 -> 按"已研究最高 mk"生成实体 -> 注册进最大部署数量 / 编组。

  两条入口：
    1. 投掷胶囊：projectile 的 target_effects 里 create-entity + trigger_created_entity
       -> on_trigger_created_entity -> M.on_trigger_created（原 CRO 的做法）
    2. 建造（蓝图 / 隐藏 item-with-entity-data 直接放置）
       -> on_built_entity / on_robot_built_entity / script_raised_built -> M.on_built

  为什么不再用 on_player_used_capsule 直接 create_entity：
    那样没有投掷飞行过程，而且胶囊若带 place_result 会被引擎当成建筑直接放下。

  武器：原版 gun + 隐藏弹药（不消耗）；引擎负责索敌/开火/弹道，
  脚本只负责在生成/换装/维护时把对应 mk 的弹药放进 spider_ammo，
  并保证每架挂着本机型的隐藏速度贴纸（见 scripts/speed.lua）。

  GUI：无人机 operable = true，但 on_gui_opened 会立刻把原版蜘蛛 GUI 关掉
  （player.opened = nil），换成 scripts/drone_panel.lua 的只读面板。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")
local Capacity = require("scripts/capacity")
local PatrolView = require("scripts/patrol_view")
local Ammo = require("scripts/ammo")
local Targeting = require("scripts/targeting")
local Markers = require("scripts/markers")
local Speed = require("scripts/speed")

local M = {}

local ENTITY_INDEX = Models.entity_index()

local sync_ammo = Ammo.sync

--- 回收/换装/死亡前清空隐藏弹药，避免它们作为掉落物进入玩家背包
function M.clear_ammo(entity)
  return Ammo.clear(entity)
end

--- 无人机颜色跟随玩家；无主无人机（港口）用势力色，最后兜底灰色。
local function owner_color(player_index, force)
  local player = (player_index and player_index > 0) and game.get_player(player_index) or nil
  if player and player.valid then return player.color end
  if force and force.valid and force.color then return force.color end
  return Models.FALLBACK_COLOR
end

--- 新生无人机应用默认模式；follow 名额满时就地转防御。
--- 模式来源：storage.crot.debug_default_mode（测试钩子）> 玩家设置 > 记录默认值。
local function apply_spawn_mode(record, entity, user)
  if not (record and user and user.valid) then return end
  local mode = storage.crot.debug_default_mode
  if not mode then
    local setting = user.mod_settings["crot-default-drone-mode"]
    mode = setting and setting.value or record.mode
  end
  if mode == "follow" and not Capacity.can_follow(user, record.unit_number) then
    mode = "defend"
  end
  record.mode = mode
end

--- 太空平台/零重力表面不能放无人机（无人机靠腿行走）。
--- 港口本体在原型上带 gravity 条件；这里兜底手抛胶囊 / 蓝图 / 旧存档：
--- 销毁刚生成的实体，并把胶囊还给投掷者。
local function reject_on_platform(entity, info, user)
  local surface = entity and entity.surface
  if not (surface and surface.platform) then return false end

  entity.destroy()
  if info and user and user.valid then
    user.insert({ name = Models.capsule[info.model], count = 1 })
  end
  return true
end

--- 投掷物落地时由 on_trigger_created_entity 调用：
--- 归属判定 -> 最大部署数量检查 -> 注册 -> 返回目标 mk（由 control.lua 决定是否换装）
function M.on_trigger_created(event)
  local entity = event.entity
  if not (entity and entity.valid) then return nil end

  local info = ENTITY_INDEX[entity.name]
  if not info then return nil end
  if storage.crot.drone[entity.unit_number] then return nil end

  local user = entity.last_user
  -- create-entity 出来的实体经常没有 last_user；投掷物的所有者才是真正的投掷者。
  -- 2.1 实测：胶囊投掷时 event.source 是**投掷者的 character**（不是投掷物），
  -- character 没有 last_user，必须用 entity.player 反查；否则 user=nil，
  -- 默认模式/归属都不会应用，新机永远停在 follow（设置"新机默认模式"失效）。
  if not (user and user.valid) then
    local source = event.source
    if source and source.valid then
      user = source.last_user
      if not (user and user.valid) and source.type == "character" then
        user = source.player
      end
    end
  end

  if reject_on_platform(entity, info, user) then return nil end

  if not Capacity.has_room(entity.force, entity.surface) then
    local capsule = Models.capsule[info.model]
    entity.destroy()
    if user and user.valid then user.insert({ name = capsule, count = 1 }) end
    return nil
  end

  local owner
  if user and user.valid then
    owner = { index = user.index, force = user.force, valid = true, character = user.character }
  else
    owner = { index = 0, force = entity.force, valid = false, character = nil }
  end

  M.register(entity, owner, info.model, info.mk)

  local record = storage.crot.drone[entity.unit_number]
  if record and user and user.valid then
    apply_spawn_mode(record, entity, user)
    M.rearm_attack(record)
    M.apply_mode(record, entity, user)
  end

  return entity.unit_number, M.highest_mk(entity.force)
end

--- 实体被"建造"出来（蓝图 / 隐藏物品 / 其它 mod 脚本）时也要登记并补弹药。
--- 胶囊投掷走的是 on_trigger_created_entity，不会进这里。
function M.on_built(event)
  local entity = event.entity or event.created_entity or event.destination
  if not (entity and entity.valid) then return nil end

  local info = ENTITY_INDEX[entity.name]
  if not info then return nil end
  if storage.crot.drone[entity.unit_number] then return nil end

  local user = entity.last_user
  -- 玩家手动建造（on_built_entity）没有 last_user 时用事件里的 player_index 兜底，
  -- 让"新机默认模式"对手动放置/蓝图（有 player_index 时）也生效。
  if not (user and user.valid) and event.player_index then
    user = game.get_player(event.player_index)
  end

  if reject_on_platform(entity, info, user) then return nil end

  local owner
  if user and user.valid then
    owner = { index = user.index, force = user.force, valid = true, character = user.character }
  else
    owner = { index = 0, force = entity.force, valid = false, character = nil }
  end

  M.register(entity, owner, info.model, info.mk)

  local record = storage.crot.drone[entity.unit_number]
  if record and user and user.valid then
    apply_spawn_mode(record, entity, user)
    M.rearm_attack(record)
    M.apply_mode(record, entity, user)
  end

  return entity.unit_number
end

--- 该势力已研究的最高 mk
function M.highest_mk(force)
  local upgrade3 = force.technologies[Models.TECH.upgrade3]
  if upgrade3 and upgrade3.researched then return "mk3" end

  local upgrade2 = force.technologies[Models.TECH.upgrade2]
  if upgrade2 and upgrade2.researched then return "mk2" end

  return "mk1"
end

--- 编组 key：一个玩家在一个地表一个组
local function group_key(player_index, surface_index)
  return player_index .. "|" .. surface_index
end

--- 把一架无人机登记进 storage（编组 / 最大部署数量 / 反查表）
function M.register(entity, player, model, mk)
  if not entity or not entity.valid then return nil end

  local surface = entity.surface
  local unit_number = entity.unit_number
  local key = group_key(player.index, surface.index)

  local group = storage.crot.group[key]
  if not group then
    group = {
      key = key,
      player_index = player.index,
      surface_index = surface.index,
      force_name = player.force.name,
      member = {},
      enemies = {},        -- 缓存的敌人在本 tick 的 unit_number -> position
      last_scan = -1,
      focus = { x = entity.position.x, y = entity.position.y },
    }
    storage.crot.group[key] = group
  end

  -- 存实体本身：AI 每轮要读 position / autopilot_destination，避免 unit_number 反查
  group.member[unit_number] = entity

  storage.crot.drone[unit_number] = {
    unit_number = unit_number,
    model = model,
    mk = mk,
    quality = (entity.quality and entity.quality.name) or "normal",
    player_index = player.index,
    force_name = player.force.name,
    surface_index = surface.index,
    group_key = key,
    mode = "follow",
    anchor = { x = entity.position.x, y = entity.position.y },
    waypoints = {},
    waypoint_index = 1,
    arrived_tick = nil,
    last_destination = nil,

    -- 卡住自愈（见 scripts/ai.lua 的 maybe_unstick）：运行时状态，不必持久化
    stuck_x = nil,
    stuck_y = nil,
    stuck_since = nil,
    unstick_until = nil,
    unstick_attempts = nil,
    escape_goal = nil,
    escape_until = nil,

    -- 港口归属 / 防御范围圈合并 key（仅标记渲染用，AI 仍按自己的 anchor 行动）
    port_unit_number = nil,
    zone_group = nil,
    zone_center = nil,

    -- 攻击：共享 sortie + 集结/出击状态
    sortie = nil,
    combat_target = nil,     -- 当前主目标（攻击=建筑；防御=范围内敌人）
    attack_ready = false,    -- 已到过集结点（粘性，参与 ready 计数）
    attack_counted = false,  -- 是否已经计入 sortie.ready（防止重复加减）
    attack_committed = false,-- 已获准出击
    attack_done = false,     -- 目标全部清除，已进入返回/待命
    gather_start = nil,
    attack_gather = nil,     -- 港口部署时的集结数量覆盖值

    -- 交战/走位
    threat = nil,            -- { entity = LuaEntity, tick = n }
    threat_target = nil,
    engaged_until = 0,
    threat_forced = false,   -- 被攻击后允许下一次 AI 轮补扫
    next_threat_scan = 0,
    maneuver_phase = ((unit_number or 0) % 628) / 100,
    combat_origin = nil,     -- 巡逻模式：进入交战时的位置
    combat_move = nil,       -- 威胁感知走位状态：方向、前视目标、相位（见 ai.lua）

    -- 防御范围标记（与其它无人机共享）
    zone_key = nil,

    -- 隐藏移动模式
    move_target = nil,
    move_arrived = false,

    patrol_active = false,
    patrol_pause_start = nil,
    follow_cleared = false,
    follow_offset_pending = false,
    follow_offset_warned = nil,
  }

  local record = storage.crot.drone[unit_number]
  Capacity.add(player.force.name, surface.index, 1)

  -- 脚本直接 spawn（remote / 港口以外）也走这里；先按玩家 follow 名额决定默认模式。
  if player.valid and player.index and player.index > 0
    and not Capacity.can_follow(player, unit_number) then
    record.mode = "defend"
  end

  script.register_on_object_destroyed(entity)

  -- 无人机可以点击打开 GUI：on_gui_opened 里会立刻把原版蜘蛛 GUI 关掉
  -- （player.opened = nil），换成 scripts/drone_panel.lua 的只读面板。
  entity.operable = true
  entity.color = player.color or owner_color(player.index, player.force)
  sync_ammo(entity, model, mk)
  Speed.ensure(entity, model)

  M.apply_mode(storage.crot.drone[unit_number], entity, player)
  return group
end

local function clear_move(record)
  record.move_target = nil
  record.move_arrived = false
  record.combat_origin = nil
  record.patrol_pause_start = nil
end

local function reset_threat(record)
  record.threat = nil
  record.threat_target = nil
  record.engaged_until = 0
  record.threat_forced = false
  record.next_threat_scan = 0
end

--- 清掉上一轮攻击状态（下新的攻击命令/切模式时调用；换装不调用）。
function M.rearm_attack(record)
  if not record then return end
  Targeting.release(record)
  record.attack_ready = false
  record.attack_counted = false
  record.attack_committed = false
  record.attack_done = false
  record.gather_start = nil
  record.combat_target = nil
  record.combat_move = nil
  record.last_destination = nil
  reset_threat(record)
end

--- 切模式前的公共清理：释放旧攻击 sortie / 防御范围 / 移动目标 / 威胁状态。
function M.prepare_mode(record, entity)
  Targeting.release(record)
  Markers.release_zone(record)
  record.zone_group = nil
  record.zone_center = nil
  -- port_unit_number 是"由哪个港口部署"的长期归属：玩家改模式不解除归属，
  -- 否则换装/港口召回会找不到港口。港口被拆/召回时由 DronePort 清除。
  clear_move(record)
  record.arrived_tick = nil
  record.last_destination = nil
  record.combat_move = nil
  -- 模式切换视为新的目的地：清掉上一模式的卡住检测/冷却状态
  record.stuck_x = nil
  record.stuck_y = nil
  record.stuck_since = nil
  record.unstick_until = nil
  record.unstick_attempts = nil
  record.escape_goal = nil
  record.escape_until = nil
  reset_threat(record)
end

--- 就地转防御（跟随名额满时的兜底）。
local function defend_here(record, entity, player)
  record.mode = "defend"
  record.anchor = { x = entity.position.x, y = entity.position.y }
  Markers.assign_zone(record, record.anchor, Targeting.aggro_radius(), "defend")
  M.apply_mode(record, entity, player)
  PatrolView.refresh(record, entity)
end

--- 在某个坐标给单架无人机下达模式指令（指令器 / 无人机面板 / 港口 / remote 共用）。
--- shared_sortie：同一批攻击命令共享一个 sortie，避免每架都扫描一次。
--- zone：防御范围圈的合并信息 { group_key = "squad:...", center = {x,y} }；
---       批量防御时共用同一个圆，避免几十架各画一个。
function M.set_mode_at(record, entity, position, mode, player, shared_sortie, zone)
  if not (record and entity and entity.valid) then return false end

  -- 任何模式切换都先释放旧攻击 sortie / 防御范围引用
  M.prepare_mode(record, entity)

  if mode == "follow" then
    -- 原版 maximum_following_robot_count 按玩家限制 follow 模式数量。
    if player and player.valid and record.player_index ~= 0
      and record.mode ~= "follow"
      and not Capacity.can_follow(player, record.unit_number) then
      defend_here(record, entity, player)
      return false
    end
    record.mode = "follow"
    record.anchor = { x = entity.position.x, y = entity.position.y }
    M.apply_mode(record, entity, player)

  elseif mode == "defend" then
    record.mode = "defend"
    record.anchor = { x = position.x, y = position.y }
    if zone then
      record.zone_group = zone.group_key
      record.zone_center = zone.center
    end
    Markers.assign_zone(record, record.zone_center or record.anchor,
      Targeting.aggro_radius(), "defend", record.zone_group)
    M.apply_mode(record, entity, player)

  elseif mode == "attack" then
    record.mode = "attack"
    record.anchor = { x = position.x, y = position.y }
    local player_index = (player and player.valid and player.index) or record.player_index or 0
    local sortie = shared_sortie
      or Targeting.create_sortie(entity.surface, position, Targeting.attack_radius(), player_index)
    if sortie then Targeting.assign(record, sortie) end
    record.gather_start = game.tick
    M.apply_mode(record, entity, player)

  elseif mode == "patrol" then
    record.mode = "patrol"
    record.waypoints[#record.waypoints + 1] = { x = position.x, y = position.y }
    if #record.waypoints == 1 then record.waypoint_index = 1 end
    M.apply_mode(record, entity, player)

  elseif mode == "move" then
    record.mode = "move"
    record.anchor = { x = position.x, y = position.y } -- 到达后转防御的落点
    record.move_target = { x = position.x, y = position.y }
    record.move_arrived = false
    record.waypoints = {}
    record.waypoint_index = 1
    record.patrol_active = false
    M.apply_mode(record, entity, player)

  else
    return false
  end

  PatrolView.refresh(record, entity)
  return true
end

--- 指令器右键地面：移动到目标点，到达后自动转防御。
function M.set_move(record, entity, position, player)
  return M.set_mode_at(record, entity, position, "move", player)
end

--- 把 record.mode 落到实体上（follow 用引擎原生跟随）
function M.apply_mode(record, entity, player)
  if not (entity and entity.valid) then return end

  if record.mode == "follow" and player and player.valid and player.character then
    entity.follow_target = player.character
    -- follow_offset 由 AI 在下一轮设置（包 pcall，兼容不可写的情况）
    record.follow_offset_pending = true
    record.follow_cleared = false
  else
    entity.follow_target = nil
    record.follow_offset_pending = false
  end

  if record.mode ~= "patrol" then
    record.waypoint_index = 1
    record.arrived_tick = nil
  end
end

--- 定期自检：可点击状态 / 玩家颜色 / 弹药（按 unit_number 分桶，每 tick 只处理一个桶）
function M.tick()
  local buckets = Runtime.maintenance_buckets
  local bucket = game.tick % buckets

  for unit_number, record in pairs(storage.crot.drone) do
    if (unit_number % buckets) == bucket then
      local group = storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if entity and entity.valid then
        -- 旧存档里的无人机：恢复可点击（GUI 由面板接管）并同步颜色/弹药
        if not entity.operable then entity.operable = true end
        entity.color = owner_color(record.player_index, game.forces[record.force_name])
        sync_ammo(entity, record.model, record.mk)
        Speed.ensure(entity, record.model)
      end
    end
  end
end

--- 换装机专用：不改变已部署数量，只重建记录并接续旧的模式 / 锚点 / 航点。
--- 调用前 swap 已把 group.member 的旧 key 换成新实体。
function M.register_no_side_effects(entity, old_record, mk)
  local unit_number = entity.unit_number
  local old_unit_number = old_record.unit_number
  local old_patrol_route = old_record.patrol_route

  PatrolView.clear(old_record)

  storage.crot.drone[unit_number] = {
    unit_number = unit_number,
    model = old_record.model,
    mk = mk,
    quality = (entity.quality and entity.quality.name) or old_record.quality or "normal",
    player_index = old_record.player_index,
    force_name = old_record.force_name,
    surface_index = old_record.surface_index,
    group_key = old_record.group_key,
    mode = old_record.mode,
    anchor = old_record.anchor,
    waypoints = old_record.waypoints,
    waypoint_index = old_record.waypoint_index,
    arrived_tick = old_record.arrived_tick,
    last_destination = nil,
    stuck_x = nil,
    stuck_y = nil,
    stuck_since = nil,
    unstick_until = nil,
    unstick_attempts = nil,
    escape_goal = nil,
    escape_until = nil,

    port_unit_number = old_record.port_unit_number,
    zone_group = old_record.zone_group,
    zone_center = old_record.zone_center,

    -- 换装不打断进行中的攻击：sortie / 目标 / 集结计数与出击状态原样继承
    sortie = old_record.sortie,
    combat_target = old_record.combat_target,
    attack_ready = old_record.attack_ready,
    attack_counted = old_record.attack_counted,
    attack_committed = old_record.attack_committed,
    attack_done = old_record.attack_done,
    gather_start = old_record.gather_start,
    attack_gather = old_record.attack_gather,

    threat = old_record.threat,
    threat_target = old_record.threat_target,
    engaged_until = old_record.engaged_until or 0,
    threat_forced = old_record.threat_forced,
    next_threat_scan = old_record.next_threat_scan or 0,
    maneuver_phase = old_record.maneuver_phase,
    combat_origin = old_record.combat_origin,
    combat_move = old_record.combat_move,
    zone_key = old_record.zone_key,
    move_target = old_record.move_target,
    move_arrived = old_record.move_arrived,
    patrol_active = old_record.patrol_active,
    patrol_pause_start = old_record.patrol_pause_start,
    patrol_route = old_patrol_route,
    follow_cleared = old_record.follow_cleared,
  }

  -- 港口部署表按 unit_number 索引：换装后必须把旧编号换成新编号，
  -- 否则港口面板统计/召回会丢失这架无人机。
  local port = old_record.port_unit_number and storage.crot.port[old_record.port_unit_number]
  if not port then
    -- 旧存档/手动改模式可能没有 port_unit_number；按部署表反查一次。
    for _, candidate in pairs(storage.crot.port) do
      if candidate.deployed[old_unit_number] then
        port = candidate
        break
      end
    end
  end
  if port then
    port.deployed[old_unit_number] = nil
    port.deployed[unit_number] = entity
  end

  -- sortie.users 按 unit_number 索引：换装后必须把旧编号换成新编号，
  -- 否则 sortie 的引用计数永远减不掉。
  if old_record.sortie then
    Targeting.rekey(old_record.sortie, old_unit_number, unit_number)
    old_record.sortie = nil
  end

  script.register_on_object_destroyed(entity)

  -- 换装出来的新机体：可点击、继承玩家颜色、换成新 mk 的弹药
  entity.operable = true
  entity.color = owner_color(old_record.player_index, game.forces[old_record.force_name])
  sync_ammo(entity, old_record.model, mk)
  Speed.ensure(entity, old_record.model)

  local record = storage.crot.drone[unit_number]
  PatrolView.refresh(record, entity)
  return record
end

--- 实体被摧毁 / 被挖走时清理数据
function M.unregister(unit_number)
  local record = storage.crot.drone[unit_number]
  if not record then return end

  -- 港口部署表：死亡/被挖/召回后立即从本港统计中移除。
  local port = record.port_unit_number and storage.crot.port[record.port_unit_number]
  if port then
    port.deployed[unit_number] = nil
  end

  Targeting.release(record)
  Markers.release_zone(record)
  PatrolView.clear(record)
  storage.crot.drone[unit_number] = nil
  Capacity.add(record.force_name, record.surface_index, -1)

  local group = storage.crot.group[record.group_key]
  if group then
    group.member[unit_number] = nil
    if not next(group.member) then
      storage.crot.group[record.group_key] = nil
    end
  end
end

return M
