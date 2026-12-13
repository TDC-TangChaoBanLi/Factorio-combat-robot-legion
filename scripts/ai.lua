--[[
  行为层：组级扫描 + 五种模式（跟随 / 防御 / 攻击 / 巡逻 / 隐藏移动）。

  性能设计（docs 第 10 章）：
    - 不按 tick 跑全量：按 crot-ai-update-interval（默认 20）分桶，
      每 tick 只处理 unit_number % interval == bucket 的那一批（1000 架 ≈ 50 次/tick）
    - 敌人扫描：组缓存每轮一次；防御/待命用 anchor 去重的共享区域扫描（每轮有预算）；
      局部威胁扫描有每架间隔 + 每轮总预算
    - 攻击目标：命令时一次扫描生成共享 sortie；每架只在 current 失效时重选
    - 移动指令只在目标位移超过阈值时写 autopilot_destination
    - 跟随：和平时期交给引擎 follow_target；交战时才清掉并脚本走位；
      距离超过 follow_break_distance 或跨地表时转防御，不再瞬移。
      注意：引擎跟随期间禁止写 autopilot_destination（包括 nil），否则会清掉 follow_target

  各模式的 anchor 语义：
    - follow：基本不用（引擎跟随）
    - defend：守卫点 / 防御圆圆心；无敌人回这里
    - attack：右键攻击点 = 集结点 + 攻击范围圆心 + 全部目标摧毁后的返回点
    - patrol：使用 waypoints，不用 anchor
    - move：移动目标点；到达后自动转防御，anchor 设为该点
]]

local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")
local Math = require("scripts/ai_math")
local Targeting = require("scripts/targeting")
local Markers = require("scripts/markers")
local PatrolView = require("scripts/patrol_view")
local Deploy = require("scripts/deploy")
local Speed = require("scripts/speed")

local M = {}

-- ============================================================
-- 小工具
-- ============================================================

local function global_number(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

local function owner_player(record)
  if record and record.player_index and record.player_index > 0 then
    return game.get_player(record.player_index)
  end
  return nil
end

local function max_weapon_range(record)
  local max_range = 0
  for _, weapon in ipairs(B.model_guns[record.model]) do
    max_range = math.max(max_range, B.guns[weapon].range)
  end
  return max_range
end

--- 有目的地却长时间原地不动时的自愈。
---
--- 引擎蜘蛛的起步推力与 vehicle_speed_modifier 成正比：最慢的防御者（0.70）
--- 在密集堆叠/被同伴挤住时会完全推不动，速度和位置都恒为 0（sentry 0.85 正常）。
--- 连续 unstick_ticks 没有位移时，临时摘掉速度贴纸让机体用基础推力挣脱；
--- 维护分桶里的 Speed.ensure 会在 ≤60 tick 内补回本机型贴纸。
--- 连续失败用翻倍冷却退避，避免对真正不可达的目的地无限空转。
local function maybe_unstick(entity, record, position, now)
  if now < (record.unstick_until or 0) then return end

  if not entity.autopilot_destination then
    record.stuck_since = nil
    return
  end

  local px, py = entity.position.x, entity.position.y
  local dx, dy = px - position.x, py - position.y
  if dx * dx + dy * dy <= Runtime.unstick_min_distance * Runtime.unstick_min_distance then
    record.stuck_since = nil
    return
  end

  if not record.stuck_since then
    record.stuck_x, record.stuck_y = px, py
    record.stuck_since = now
    record.unstick_attempts = nil
    return
  end

  local sx = px - (record.stuck_x or px)
  local sy = py - (record.stuck_y or py)
  if sx * sx + sy * sy > Runtime.unstick_epsilon * Runtime.unstick_epsilon then
    record.stuck_x, record.stuck_y = px, py
    record.stuck_since = now
    record.unstick_attempts = nil
    return
  end

  if (now - record.stuck_since) < Runtime.unstick_ticks then return end

  local attempts = (record.unstick_attempts or 0) + 1
  record.unstick_attempts = attempts
  record.unstick_until = now + math.min(
    Runtime.unstick_cooldown * 2 ^ (attempts - 1),
    Runtime.unstick_cooldown_max
  )
  record.stuck_since = nil
  Speed.strip(entity)
  -- 下一轮 set_destination 会重新下发目的地（重新寻路），提高脱困成功率。
  record.last_destination = nil
end

local function set_destination(entity, record, position, threshold)
  maybe_unstick(entity, record, position, game.tick)

  local retarget = threshold or B.retarget_distance
  local last = record.last_destination
  local needs_update = (last == nil)
    or (Math.distance2(last, position) > retarget * retarget)
    or (entity.autopilot_destination == nil)
  if needs_update then
    entity.autopilot_destination = { x = position.x, y = position.y }
    record.last_destination = { x = position.x, y = position.y }
  end
end

local function stop(entity, record)
  if entity.autopilot_destination then
    entity.autopilot_destination = nil
    entity.stop_spider()
  end
  record.last_destination = nil
  record.stuck_x = nil
  record.stuck_y = nil
  record.stuck_since = nil
  record.unstick_until = nil
  record.unstick_attempts = nil
end

local function clear_follow(entity, record)
  if entity.follow_target then
    entity.follow_target = nil
    entity.autopilot_destination = nil
    record.follow_cleared = true
    record.last_destination = nil
  end
end

local function resume_follow(entity, record, player)
  -- 引擎的 follow_target 与脚本 autopilot 互斥：给 autopilot_destination 赋值
  -- （包括赋 nil）会立刻清掉 follow_target，引擎跟随就再也不会移动。
  -- 恢复跟随时只挂 target / offset，绝不能碰 autopilot_destination。
  if entity.follow_target ~= player.character then
    entity.follow_target = player.character
  end

  -- 跟随目标写入时引擎会随机化 follow_offset，所以 offset 必须放在 target 之后写。
  -- follow_offset 在部分版本/实体上可能不可写；失败时只提示一次并退回引擎默认间距。
  local offset = Math.formation_offset(
    record.unit_number,
    Runtime.follow_formation_min,
    Runtime.follow_formation_max
  )
  local ok = pcall(function() entity.follow_offset = offset end)
  if not ok and not record.follow_offset_warned then
    record.follow_offset_warned = true
    log("[crot] follow_offset is not writable; drone formation spacing disabled")
  end

  record.follow_cleared = false
  record.follow_offset_pending = false
  record.last_destination = nil
end

--- 跟随过远/跨地表：不再瞬移，就地转防御。
local function break_follow_to_defend(entity, record, player)
  local position = { x = entity.position.x, y = entity.position.y }
  record.follow_cleared = false
  Deploy.set_mode_at(record, entity, position, "defend", player)

  if player and player.valid then
    storage.crot.follow_notice = storage.crot.follow_notice or {}
    local last = storage.crot.follow_notice[player.index] or -100000
    if game.tick - last >= 600 then
      storage.crot.follow_notice[player.index] = game.tick
      player.print({ "crot.follow-break" })
    end
  end
end

-- ============================================================
-- 组级敌人缓存（每轮一次/组）
-- ============================================================

local function refresh_enemies(group)
  group.enemies = {}

  local surface = game.get_surface(group.surface_index)
  if not surface then return end

  local center = group.focus
  local player = (group.player_index > 0) and game.get_player(group.player_index) or nil
  if player and player.valid and player.character and player.physical_surface_index == group.surface_index then
    center = player.position
  end

  local aggro = global_number("crot-aggro-radius", Runtime.aggro_radius)
  local radius = aggro + 32
  local area = {
    { center.x - radius, center.y - radius },
    { center.x + radius, center.y + radius },
  }

  local enemies = surface.find_entities_filtered({
    area = area,
    force = "enemy",
    type = Targeting.COMBAT_ENEMY_TYPES,
    limit = 40,
  })
  for _, enemy in ipairs(enemies) do
    -- 只缓存真实战斗实体（有生命值、非 not-on-map 效果实体）。
    if Targeting.is_valid_target(enemy, Targeting.COMBAT_ENEMY_TYPE_SET) then
      group.enemies[enemy.unit_number] = enemy
    end
  end
end

-- ============================================================
-- 交战判定 / 走位
-- ============================================================

local function group_enemy(entity, group, range)
  if not group or not group.enemies then return nil end

  local best, best2 = nil, range * range
  for _, enemy in pairs(group.enemies) do
    if enemy and enemy.valid then
      local d2 = Math.distance2(entity.position, enemy.position)
      if d2 <= best2 then
        best, best2 = enemy, d2
      end
    end
  end
  return best
end

--- 返回 (threat, engaged)。threat 用于面板/调试，engaged 带 60 tick 的脱战拖尾。
local function threat_of(entity, record, group, now)
  local range = max_weapon_range(record) + 2
  local enemy = group_enemy(entity, group, range)

  if not enemy and record.threat then
    local cached = record.threat
    if cached.entity and cached.entity.valid
      and (now - cached.tick) <= Runtime.threat_scan_ticks
      and Math.distance2(entity.position, cached.entity.position) <= (range * 1.35) * (range * 1.35) then
      enemy = cached.entity
    else
      record.threat = nil
    end
  end

  if not enemy and Targeting.request_threat_scan(record, now) then
    enemy = Targeting.find_nearby_enemy(entity, range + 2)
    if enemy then
      record.threat = { entity = enemy, tick = now }
    end
  end

  if enemy then
    record.threat = { entity = enemy, tick = now }
    record.threat_target = enemy
    record.engaged_until = now + Runtime.disengage_ticks
    return enemy, true
  end

  record.threat_target = nil
  if now < (record.engaged_until or 0) then
    return nil, true
  end
  return nil, false
end

--- 在基础目标上叠加正弦横向走位。
local function maneuver_point(entity, record, base, now)
  local phase = record.maneuver_phase
  if not phase then
    phase = ((record.unit_number or 0) % 628) / 100
    record.maneuver_phase = phase
  end
  return Math.weave_point(
    entity.position,
    base,
    now,
    phase,
    Runtime.strafe_amplitude,
    Runtime.strafe_period_ticks
  )
end

--- 接近/盘旋点：远则飞向目标 ring，近则沿切线推进。
local function combat_point(entity, record, target_position, now)
  local radius = Math.combat_orbit_radius(record.unit_number or 0, Runtime.orbit_radius, 0.8, 4)
  local ring = radius + Runtime.orbit_approach_margin

  if Math.distance2(entity.position, target_position) > ring * ring then
    return Math.ring_point(entity.position, target_position, radius)
  end
  return Math.orbit_point(entity.position, target_position, radius, Runtime.combat_orbit_step)
end

--- 防御式待命（防御模式 + 攻击任务结束后的待命共用）。
local function defend_like(entity, record, group, now)
  local anchor = record.anchor
  local aggro = Targeting.aggro_radius()
  local enemies = Targeting.scan_zone(entity.surface, anchor, aggro)
  local target = Targeting.nearest_zone_enemy(enemies, anchor, aggro, entity.position)

  if target then
    record.combat_target = target
    local point = combat_point(entity, record, target.position, now)
    point = maneuver_point(entity, record, point, now)
    set_destination(entity, record, point, Runtime.combat_retarget_distance)
    return
  end

  record.combat_target = nil
  if Math.distance2(entity.position, anchor) > Runtime.return_arrive_radius * Runtime.return_arrive_radius then
    set_destination(entity, record, anchor, B.retarget_distance)
  else
    stop(entity, record)
  end
end

-- ============================================================
-- 五种模式
-- ============================================================

local function update_follow(entity, record, group, now)
  local player = owner_player(record)
  if not (player and player.valid and player.character) then return end

  if player.physical_surface_index ~= record.surface_index then
    break_follow_to_defend(entity, record, player)
    return
  end

  if Math.follow_should_break(
      Math.distance2(entity.position, player.position),
      B.follow_break_distance) then
    break_follow_to_defend(entity, record, player)
    return
  end

  local _, engaged = threat_of(entity, record, group, now)
  local base = Math.formation_point(
    player.position,
    record.unit_number,
    Runtime.follow_formation_min,
    Runtime.follow_formation_max
  )
  if engaged then
    clear_follow(entity, record)
    set_destination(entity, record, maneuver_point(entity, record, base, now),
      Runtime.combat_retarget_distance)
  else
    if record.follow_cleared
      or record.follow_offset_pending
      or entity.follow_target ~= player.character then
      resume_follow(entity, record, player)
    end
    -- 引擎跟随也可能被同伴挤住：用编队点做目的地，走同一套脱困检查。
    maybe_unstick(entity, record, base, now)
  end
end

local function update_defend(entity, record, group, now)
  Markers.assign_zone(record, record.zone_center or record.anchor,
    Targeting.aggro_radius(), "defend", record.zone_group)
  defend_like(entity, record, group, now)
end

local function update_attack(entity, record, group, now)
  local sortie = record.sortie
  if not (sortie and Targeting.is_alive(sortie)) then
    sortie = Targeting.ensure_sortie(record, entity)
    if not sortie then return end
  end

  -- 命令时范围内没有建筑：不集结，先回右键点，再防御待命。
  if sortie.exhausted or #sortie.targets == 0 then
    record.attack_done = true
    record.combat_target = nil
    defend_like(entity, record, group, now)
    return
  end

  -- 集结阶段
  if not record.attack_committed then
    local gather2 = Runtime.attack_gather_radius * Runtime.attack_gather_radius
    if Math.distance2(entity.position, record.anchor) <= gather2 then
      if not record.attack_ready then
        record.attack_ready = true
        Targeting.add_ready(record)
      end
    end

    local threshold = M.attack_gather(record)
    local timeout = Targeting.gather_timeout_ticks()
    if sortie.started
      or sortie.ready >= threshold
      or (now - sortie.created_tick) >= timeout then
      sortie.started = true
      record.attack_committed = true
    else
      if Math.distance2(entity.position, record.anchor) > gather2 then
        set_destination(entity, record, record.anchor, B.retarget_distance)
      else
        stop(entity, record)
      end
      return
    end
  end

  local target = Targeting.current(sortie)
  if not target then
    record.attack_done = true
    record.combat_target = nil
    defend_like(entity, record, group, now)
    return
  end

  record.attack_done = false
  record.combat_target = target

  local _, engaged = threat_of(entity, record, group, now)
  local point = combat_point(entity, record, target.position, now)
  if engaged then
    point = maneuver_point(entity, record, point, now)
  end
  set_destination(entity, record, point, Runtime.combat_retarget_distance)
end

local function update_patrol(entity, record, player, group, now)
  -- 配置变化后 rendering 句柄会失效：懒重建地面航点。
  if #record.waypoints > 0
    and (not record.patrol_renders
      or (record.patrol_renders[1] and not record.patrol_renders[1].valid)) then
    PatrolView.refresh(record, entity)
  end

  local _, engaged = threat_of(entity, record, group, now)
  if engaged then
    if not record.combat_origin then
      record.combat_origin = { x = entity.position.x, y = entity.position.y }
    end
    record.patrol_pause_start = record.patrol_pause_start or now

    local point = combat_point(entity, record, record.combat_origin, now)
    point = maneuver_point(entity, record, point, now)
    set_destination(entity, record, point, Runtime.combat_retarget_distance)
    return
  end

  if record.patrol_pause_start then
    local paused = now - record.patrol_pause_start
    if record.arrived_tick then
      record.arrived_tick = record.arrived_tick + paused
    end
    record.patrol_pause_start = nil
    record.combat_origin = nil
  end

  local count = #record.waypoints
  if count == 0 then
    if Math.distance2(entity.position, record.anchor) > 9 then
      set_destination(entity, record, record.anchor, B.retarget_distance)
    else
      stop(entity, record)
    end
    return
  end

  if not record.patrol_active then
    stop(entity, record)
    return
  end

  if record.arrived_tick then
    local waypoint = record.waypoints[record.waypoint_index]
    if waypoint and Math.distance2(entity.position, waypoint) > 9 then
      record.arrived_tick = nil
    else
      local wait_seconds = global_number("crot-patrol-wait-seconds", Runtime.patrol_wait_ticks / 60)
      if (now - record.arrived_tick) >= wait_seconds * 60 then
        record.arrived_tick = nil
        record.waypoint_index = (record.waypoint_index % count) + 1
        record.last_destination = nil
      end
      return
    end
  end

  local waypoint = record.waypoints[record.waypoint_index]
  if not waypoint then return end

  if Math.distance2(entity.position, waypoint) <= 2.5 * 2.5 then
    record.arrived_tick = now
    record.last_destination = nil
    stop(entity, record)
    return
  end

  set_destination(entity, record, waypoint, B.retarget_distance)
end

local function update_move(entity, record, group, now)
  local target = record.move_target
  local player = owner_player(record)

  if not target then
    Deploy.set_mode_at(record, entity, { x = entity.position.x, y = entity.position.y }, "defend", player)
    return
  end

  if Math.distance2(entity.position, target) <= Runtime.move_arrive_radius * Runtime.move_arrive_radius then
    Deploy.set_mode_at(record, entity, target, "defend", player)
    return
  end

  local _, engaged = threat_of(entity, record, group, now)
  local point = target
  if engaged then
    point = maneuver_point(entity, record, target, now)
  end
  set_destination(entity, record, point,
    engaged and Runtime.combat_retarget_distance or B.retarget_distance)
end

local function update_drone(entity, record, group, player, now)
  if record.mode == "follow" then
    update_follow(entity, record, group, now)
  elseif record.mode == "defend" then
    update_defend(entity, record, group, now)
  elseif record.mode == "attack" then
    update_attack(entity, record, group, now)
  elseif record.mode == "patrol" then
    update_patrol(entity, record, player, group, now)
  elseif record.mode == "move" then
    update_move(entity, record, group, now)
  else
    stop(entity, record)
  end
end

-- ============================================================
-- 主循环（分桶）
-- ============================================================

function M.update()
  if storage.crot.ai_enabled == false then return end

  local interval = math.max(5, math.floor(global_number("crot-ai-update-interval", Runtime.ai_update_interval)))
  local tick = game.tick
  local bucket = tick % interval

  if bucket == 0 then
    Targeting.begin_round(tick)

    for key, group in pairs(storage.crot.group) do
      local surface = game.get_surface(group.surface_index)
      if not surface then
        storage.crot.group[key] = nil
      else
        refresh_enemies(group)
      end
    end

    if tick % 600 == 0 then
      Markers.gc(tick)
      Targeting.gc_zone_cache(tick)
    end
  end

  for key, group in pairs(storage.crot.group) do
    local player = (group.player_index > 0) and game.get_player(group.player_index) or nil

    for unit_number, entity in pairs(group.member) do
      if not (entity and entity.valid) then
        group.member[unit_number] = nil
      elseif (unit_number % interval) == bucket then
        local record = storage.crot.drone[unit_number]
        if record then
          update_drone(entity, record, group, player, tick)
        else
          group.member[unit_number] = nil
        end
      end
    end

    if not next(group.member) then
      storage.crot.group[key] = nil
    end
  end
end

-- ============================================================
-- 事件
-- ============================================================

--- 当前架无人机生效的集结数量：港口覆盖 > 全局设置 > 兜底常量
function M.attack_gather(record)
  if record and record.attack_gather then return record.attack_gather end

  local setting = settings.global["crot-attack-gather"]
  if setting and type(setting.value) == "number" then return setting.value end
  return Runtime.attack_gather
end

function M.attack_radius()
  return Targeting.attack_radius()
end

--- 被攻击时强制下一轮 AI 轮做一次局部威胁扫描（仍受每架 40 tick 节流）。
---
--- 只有"真实敌人攻击"才进入交战态：火焰/酸液/毒云等环境伤害同样会触发
--- on_entity_damaged，但 event.cause 为空或无效（2.1 实测：Rampant 的酸火
--- 每 10 tick 掉一次血，cause = invalid）。旧实现无条件刷新 engaged_until，
--- 于是站在酸火里的无人机每 10 tick 重新"进入交战"、永远不会脱战：
--- 巡逻会暂停并绕着着火点盘旋，看起来像把酸液/火焰当成了攻击目标。
function M.on_entity_damaged(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local record = storage.crot.drone[entity.unit_number]
  if not record then return end
  if not Targeting.is_combat_source(event.cause) then return end

  record.threat_forced = true
  record.engaged_until = game.tick + Runtime.disengage_ticks
end

function M.on_spider_command_completed(event)
  local vehicle = event.vehicle
  if not (vehicle and vehicle.valid) then return end

  local record = storage.crot.drone[vehicle.unit_number]
  if not record then return end

  if record.mode == "move" and record.move_target then
    if Math.distance2(vehicle.position, record.move_target) <= Runtime.move_arrive_radius * Runtime.move_arrive_radius then
      Deploy.set_mode_at(record, vehicle, record.move_target, "defend", owner_player(record))
    else
      record.last_destination = nil
    end
    return
  end

  if record.mode == "patrol" then
    if not record.patrol_active then return end
    if #record.waypoints == 0 then return end

    local waypoint = record.waypoints[record.waypoint_index]
    if waypoint and Math.distance2(vehicle.position, waypoint) > 9 then
      record.last_destination = nil
      return
    end

    record.arrived_tick = game.tick
    record.last_destination = nil
    return
  end

  if record.mode == "attack" then
    record.last_destination = nil
  end
end

return M
