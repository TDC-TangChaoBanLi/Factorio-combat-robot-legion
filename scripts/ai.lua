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
local Steering = require("scripts/combat_steering")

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

--- 有目的地却长时间原地不动时的脱困。
---
--- 速度统一后不再通过摘速度贴纸“加速”；无人机使用独立碰撞层，不碰撞建筑/围墙/水，
--- 无位移只会是起步推力不足或与同伴互相挤住。连续 unstick_ticks 没有位移时，
--- 朝目的地法向的一侧短暂侧移（下一种失败换另一侧），期间忽略原目的地；
--- 结束后再由各模式重新下发目标。连续失败用翻倍冷却退避。
local function maybe_unstick(entity, record, position, now)
  if now < (record.unstick_until or 0) then return false end

  if not entity.autopilot_destination then
    record.stuck_since = nil
    return false
  end

  local px, py = entity.position.x, entity.position.y
  local dx, dy = px - position.x, py - position.y
  if dx * dx + dy * dy <= Runtime.unstick_min_distance * Runtime.unstick_min_distance then
    record.stuck_since = nil
    return false
  end

  if not record.stuck_since then
    record.stuck_x, record.stuck_y = px, py
    record.stuck_since = now
    record.unstick_attempts = record.unstick_attempts or 0
    return false
  end

  local sx = px - (record.stuck_x or px)
  local sy = py - (record.stuck_y or py)
  if sx * sx + sy * sy > Runtime.unstick_epsilon * Runtime.unstick_epsilon then
    record.stuck_x, record.stuck_y = px, py
    record.stuck_since = now
    record.unstick_attempts = 0
    record.unstick_until = nil
    return false
  end

  if (now - record.stuck_since) < Runtime.unstick_ticks then return false end

  local attempts = (record.unstick_attempts or 0) + 1
  record.unstick_attempts = attempts
  record.unstick_until = now + math.min(
    Runtime.unstick_cooldown * 2 ^ (attempts - 1),
    Runtime.unstick_cooldown_max
  )
  record.stuck_since = nil

  local turns = Runtime.unstick_turns
  local turn = turns[((attempts - 1) % #turns) + 1] * math.pi
  local heading = math.atan2(dy, dx) + turn
  local gx = px + math.cos(heading) * Runtime.unstick_nudge_distance
  local gy = py + math.sin(heading) * Runtime.unstick_nudge_distance
  record.escape_goal = { x = gx, y = gy }
  record.escape_until = now + Runtime.unstick_escape_ticks
  record.last_destination = { x = gx, y = gy }
  entity.autopilot_destination = { x = gx, y = gy }
  return true
end

--- 写入引擎自动驾驶目标。脱困绕行期间只走临时点；冷却只限制再次判定，不阻塞正常寻路。
local function set_destination(entity, record, position, threshold)
  local now = game.tick

  if record.escape_goal then
    if now < (record.escape_until or 0) then return end
    record.escape_goal = nil
    record.escape_until = nil
    record.last_destination = nil
    record.stuck_x = nil
    record.stuck_y = nil
    record.stuck_since = nil
  end

  if maybe_unstick(entity, record, position, now) then return end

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
  record.escape_goal = nil
  record.escape_until = nil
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
    -- 地图/远程视角下 player.position 是镜头位置，physical_position 才是角色所在位置。
    -- 敌人缓存必须围绕角色的真实位置扫描，不能跟着镜头飞。
    center = player.physical_position or player.position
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

local function clear_combat_move(record)
  record.combat_move = nil
end

--- 从共享威胁列表中选主目标；对当前目标保留 1 格滞回，避免等距敌人之间来回切换。
--- threats 由 Targeting.scan_zone 过滤，命中缓存时不会产生额外扫描。
local function choose_combat_focus(entity, threats, fallback, preferred)
  local px, py = entity.position.x, entity.position.y
  local best, best_index, best_d2 = nil, nil, nil
  local keep_index, keep_d2 = nil, nil
  for i = 1, #threats do
    local enemy = threats[i]
    if enemy.valid then
      local pos = enemy.position
      local dx, dy = px - pos.x, py - pos.y
      local d2 = dx * dx + dy * dy
      if not best_d2 or d2 < best_d2 then
        best, best_index, best_d2 = enemy, i, d2
      end
      if enemy == preferred then
        keep_index, keep_d2 = i, d2
      end
    end
  end
  if keep_d2 and best_d2 and keep_d2 <= (math.sqrt(best_d2) + Runtime.combat_focus_hysteresis) ^ 2 then
    best, best_index, best_d2 = preferred, keep_index, keep_d2
  end
  if best then
    local pos = best.position
    return best, best_index, pos.x, pos.y
  end
  if fallback and fallback.valid and Targeting.is_valid_target(fallback, Targeting.COMBAT_ENEMY_TYPE_SET) then
    local pos = fallback.position
    return fallback, nil, pos.x, pos.y
  end
  return nil
end

local EMPTY_THREATS = {}

--- 到线段的最近距离（纯数学，用于选择一条不擦着其它敌人过去的弧段）。
local function segment_clearance(ax, ay, bx, by, threats)
  local vx, vy = bx - ax, by - ay
  local length2 = vx * vx + vy * vy
  local best2 = math.huge
  for i = 1, #threats do
    local threat = threats[i]
    -- 共享缓存可能刚过期，列表里夹着本轮已死亡的实体；.valid 读取安全，位置不安全。
    if threat.valid then
      local pos = threat.position
      local ex, ey = pos.x - ax, pos.y - ay
    local t = length2 > 0 and (ex * vx + ey * vy) / length2 or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + vx * t - pos.x, ay + vy * t - pos.y
      local d2 = qx * qx + qy * qy
      if d2 < best2 then best2 = d2 end
    end
  end
  return math.sqrt(best2)
end

local function clamp_to_leash(x, y, home, leash)
  local dx, dy = x - home.x, y - home.y
  local d2 = dx * dx + dy * dy
  if d2 <= leash * leash then return x, y end
  local scale = leash / math.sqrt(d2)
  return home.x + dx * scale, home.y + dy * scale
end

--- 威胁感知的交战走位（防御/攻击/巡逻交战态共用）。
---
--- 状态机只有三段：
---   approach 直飞最近敌人外侧的停靠点（引擎会在环上刹停，不会穿过敌人）；
---   orbit    固定方向、小弧段换点；选下一段前用线段扫掠检查所有敌人的间距，
---            前向弧段会擦到旁边敌人时先试同弧反向；无安全弧段才进入 evade；
---   evade    间距过近时每轮用连续势场（短程排斥 + 切向外退 + 交战圈投影）
---            拉开，恢复到安全间距并有滞回后才重新环绕。
--- 因此正常环绕是“低频状态切换 + 固定航点”，不是每轮追着一个移动点抖方向；
--- 只有规避/接近时才更频繁更新。所有威胁来自共享区域缓存，无额外寻路/扫描。
--- home/leash 是交战区硬边界：防御=守卫点/防御半径，攻击=集结点/攻击半径，
--- 巡逻=接敌位置/警戒半径。
local function combat_steer(entity, record, fallback_target, threats, home, leash, now)
  threats = threats or EMPTY_THREATS
  local state = record.combat_move
  local focus, focus_index, tx, ty = choose_combat_focus(
    entity, threats, fallback_target, state and state.focus)
  if not focus then return nil end

  local unit_number = record.unit_number or 0
  local radius = Math.combat_orbit_radius(
    unit_number, Runtime.orbit_radius, Runtime.orbit_radius_spread, Runtime.orbit_radius_levels)
  -- 射程较短的机型/以后改动枪械时仍然保证环在射程内，留出轨道误差余量。
  local max_radius = max_weapon_range(record) - Runtime.orbit_range_margin
  if radius > max_radius then radius = max_radius end
  if radius < 1 then radius = 1 end

  if not state then
    state = {
      direction = Math.orbit_initial_direction(unit_number),
      direction_since = now,
      leg_index = 0,
      leg_started = now,
      leg = nil,
      anchor = { x = tx, y = ty },
    }
    record.combat_move = state
  end

  -- 主目标变了：丢弃旧目标的航点，但保留盘旋方向，不反转绕圈。
  if state.focus ~= focus then
    state.focus = focus
    state.key = focus.unit_number or focus.name or "enemy"
    state.leg = nil
    state.phase = nil
    state.anchor.x, state.anchor.y = tx, ty
  elseif state.leg and state.phase ~= "evade" then
    local ax, ay = tx - state.anchor.x, ty - state.anchor.y
    if ax * ax + ay * ay > Runtime.orbit_target_shift * Runtime.orbit_target_shift then
      -- 移动目标离开了当前航点锚点：下一轮按新位置重新选弧段。
      state.leg = nil
      state.anchor.x, state.anchor.y = tx, ty
    end
  end

  record.combat_target = focus
  local px, py = entity.position.x, entity.position.y
  local dx, dy = px - tx, py - ty
  local d = math.sqrt(dx * dx + dy * dy)
  local ux, uy = dx, dy
  if d > 1e-6 then ux, uy = dx / d, dy / d else ux, uy, d = 1, 0, 0 end

  -- 引擎有惯性/滑行：写出的航点离交战圆边界留出余量，实际位置才不会越界。
  local boundary = leash - Runtime.orbit_leash_margin
  if boundary < 1 then boundary = leash end
  boundary = math.max(0, boundary)

  local retarget = Runtime.combat_retarget_distance
  local phase = state.phase
  if not phase then
    phase = d > radius + Runtime.orbit_approach_margin and "approach" or "orbit"
    state.phase = phase
  end

  -- 过近触发滞回规避；连续势场只在这段短时间运行。
  if phase ~= "evade" and d < radius - Runtime.orbit_panic_margin then
    phase = "evade"
    state.phase = phase
    state.leg = nil
  elseif phase == "evade" and d >= radius - Runtime.orbit_evade_resume then
    phase = d > radius + Runtime.orbit_approach_margin and "approach" or "orbit"
    state.phase = phase
    state.leg = nil
  end

  state.angle = math.atan2(py - ty, px - tx)
  state.phase = phase
  state.radius = radius
  state.distance = d

  if phase == "approach" then
    if d <= radius + Runtime.orbit_approach_margin then
      -- 抵达过渡带后改为固定弧段的环绕（同轮直接选第一段，不额外等一轮）。
      phase = "orbit"
      state.phase = phase
      state.leg = nil
    else
      -- 固定停靠点：目标由当前位置沿径向向外，放在环上。引擎会在到点前减速，
      -- 不会高速冲过环；目标移动 >orbit_target_shift 时上面的锚点检查会重选。
      local leg = state.leg
      if not leg then
        local gx, gy = tx + ux * radius, ty + uy * radius
        local raw_dx, raw_dy = gx - home.x, gy - home.y
        local free_limit = leash - Runtime.orbit_leash_ring_clearance
        if raw_dx * raw_dx + raw_dy * raw_dy > free_limit * free_limit then
          -- 环上的自然航点已顶到交战圆边缘时才截到带惯性余量的安全边界。
          gx, gy = clamp_to_leash(gx, gy, home, boundary)
        end
        leg = { x = gx, y = gy }
        state.leg = leg
        state.leg_index = state.leg_index + 1
        state.leg_started = now
      end
      set_destination(entity, record, leg, retarget)
      return leg
    end
  elseif phase == "evade" then
    -- 规避使用短前视连续控制：每轮向远离所有威胁的方向重新瞄准，向外交战区边界投影。
    local gx, gy = Steering.steer(
      px, py, tx, ty, threats, focus_index, radius, state.direction, home, boundary,
      Runtime.combat_step, Runtime)
    local leg = state.leg
    if not leg then
      leg = { x = gx, y = gy }
      state.leg = leg
      state.leg_index = state.leg_index + 1
      state.leg_started = now
    else
      leg.x, leg.y = gx, gy
    end
    set_destination(entity, record, leg, retarget)
    return leg
  end

  -- orbit：没有当前航点、已到达，或超时才选择下一段。
  local arrive = Runtime.orbit_arc_arrive_radius
  local leg = state.leg
  local leg_age = now - (state.leg_started or now)
  if leg and ((not record.escape_goal and entity.autopilot_destination == nil)
      or Math.distance2(entity.position, leg) <= arrive * arrive
      or leg_age >= Runtime.orbit_leg_timeout_ticks) then
    if leg_age >= Runtime.orbit_leg_timeout_ticks then
      state.direction = -state.direction
      state.direction_since = now
    end
    leg = nil
    state.leg = nil
  end

  if not leg then
    local alpha = math.atan2(py - ty, px - tx)
    local minimum = radius - Runtime.orbit_path_buffer
    local chosen_gx, chosen_gy
    local mid = (Runtime.orbit_arc_min + Runtime.orbit_arc_max) * 0.5
    local arcs = { Runtime.orbit_arc_max, mid, Runtime.orbit_arc_min }
    -- 先试当前方向里最长仍安全的弧段，保证巡航速度；被迫反向只作安全兜底。
    for pass = 1, 2 do
      local direction = pass == 1 and state.direction or -state.direction
      for i = 1, #arcs do
        local angle = alpha + direction * arcs[i]
        local gx = tx + math.cos(angle) * radius
        local gy = ty + math.sin(angle) * radius
        local raw_dx, raw_dy = gx - home.x, gy - home.y
        local free_limit = leash - Runtime.orbit_leash_ring_clearance
        if raw_dx * raw_dx + raw_dy * raw_dy > free_limit * free_limit then
          -- 只有真正会越过交战圆的环上点才投影到带余量的边界；圈内完整环不截断。
          gx, gy = clamp_to_leash(gx, gy, home, boundary)
        end
        if not chosen_gx and segment_clearance(px, py, gx, gy, threats) >= minimum then
          chosen_gx, chosen_gy = gx, gy
          if pass == 2 then
            state.direction = direction
            state.direction_since = now
          end
        end
      end
      if chosen_gx then break end
    end

    if not chosen_gx then
      -- 周围被围死，没有安全弧段：转入短程规避，下一步由势场拉开间距。
      state.phase = "evade"
      state.leg = nil
      local gx, gy = Steering.steer(
        px, py, tx, ty, threats, focus_index, radius, state.direction, home, boundary,
        Runtime.combat_step, Runtime)
      leg = { x = gx, y = gy }
      state.leg = leg
      state.leg_index = state.leg_index + 1
      state.leg_started = now
      set_destination(entity, record, leg, retarget)
      return leg
    end

    leg = { x = chosen_gx, y = chosen_gy }
    state.leg = leg
    state.leg_index = state.leg_index + 1
    state.leg_started = now
  end

  set_destination(entity, record, leg, retarget)
  return leg
end

--- 防御式待命（防御模式 + 攻击任务结束后的待命共用）。
local function defend_like(entity, record, group, now)
  local anchor = record.anchor
  local aggro = Targeting.aggro_radius()
  local enemies = Targeting.scan_zone(entity.surface, anchor, aggro)

  if enemies and #enemies > 0 then
    if combat_steer(entity, record, nil, enemies, anchor, aggro, now) then
      return
    end
  end

  record.combat_target = nil
  clear_combat_move(record)
  local radius = Runtime.return_arrive_radius
  -- 无人机不碰撞建筑/围墙，可以直接飞越工事回守卫点；不要为“地面受阻”另设停靠逻辑。
  if Math.distance2(entity.position, anchor) > radius * radius then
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

  -- 玩家按 M 进入远程视角后：
  --   player.position = 镜头中心（可以拖到几百格之外）
  --   player.physical_position = 角色仍在世界里的真实位置
  -- 跟随距离、跨地表判断与编队中心只能看物理位置，否则平移地图会被误判为
  -- “无人机离玩家太远”并转防御。引擎的 follow_target 仍然挂在 player.character 上。
  local player_position = player.physical_position or player.position

  if player.physical_surface_index ~= record.surface_index then
    break_follow_to_defend(entity, record, player)
    return
  end

  if Math.follow_should_break(
      Math.distance2(entity.position, player_position),
      B.follow_break_distance) then
    break_follow_to_defend(entity, record, player)
    return
  end

  local _, engaged = threat_of(entity, record, group, now)
  local base = Math.formation_point(
    player_position,
    record.unit_number,
    Runtime.follow_formation_min,
    Runtime.follow_formation_max
  )
  clear_combat_move(record)
  if engaged then
    clear_follow(entity, record)
    set_destination(entity, record, base, Runtime.combat_retarget_distance)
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
      clear_combat_move(record)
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

  -- 刷新交战计时（脱战拖尾/缓存）。移动时看整个邻近威胁列表，而不是只盯着
  -- sortie 的深层目标直线冲过去：外围敌人会作为最近目标先被保持距离地盘绕。
  threat_of(entity, record, group, now)
  local threats = Targeting.scan_zone(
    entity.surface, target.position, Runtime.combat_neighborhood_radius)
  local center = sortie.center or record.anchor
  local leash = sortie.radius or Targeting.attack_radius()
  combat_steer(entity, record, target, threats, center, leash, now)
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

    -- 不绕固定的 combat_origin 转圈：身边哪个真实威胁最近就与它保持间距，
    -- 同时把走位范围限制在接敌点周围一个警戒半径内，脱战后能回到原航点。
    local origin = record.combat_origin
    local aggro = Targeting.aggro_radius()
    local threats = Targeting.scan_zone(entity.surface, origin, aggro)
    local fallback = record.threat_target or record.combat_target
    if combat_steer(entity, record, fallback, threats, origin, aggro, now) then
      return
    end
    stop(entity, record)
    return
  end

  clear_combat_move(record)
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
  clear_combat_move(record)
  set_destination(entity, record, target,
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
