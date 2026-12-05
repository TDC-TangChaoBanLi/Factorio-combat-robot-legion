--[[
  行为层：组级 AI + 四种模式（跟随 / 防御 / 攻击 / 巡逻）。

  性能设计（docs 第 9 章）：
    - 不按 tick 跑：由 crot-ai-update-interval 控制（默认 20 tick 一次）
    - 敌人扫描是"每组一次" find_entities_filtered（limit=40），不是每架一次
    - 移动指令只在"目标位移 > retarget_distance"或"当前无指令"时才写，避免每 tick 寻路
    - 跟随模式完全交给引擎（follow_target），脚本只在掉队时补一次 teleport

  各组员的方向性：
    每条 record 自带 mode / anchor / waypoints，因此同一组里可以混模式，
    指令器只改半径内那些无人机的 record。

  攻击模式（见 docs 7.4）：
    先到 record.anchor 集结：组内"到过集结点"的攻击成员达到 attack_gather
    （设置 crot-attack-gather，默认 5；港口可覆盖）或单机等待超过 crot-attack-delay 秒后，
    才把最近目标写进 record.combat_target 并出击；未达标时在集结点 stop()。
    attack_ready 粘性记录"到过集结点"，出击后不会因队形散开而折返；
    目标丢失时解除 committed 并返回集结点。目标存实体，每轮重算。

  武器（原版 gun + 隐藏弹药）：
    引擎负责索敌/开火/弹道；AI 只负责移动与"打谁"（combat_target）。
    group.enemies 缓存实体，供攻击模式在没有已登记目标时寻找附近敌人。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")

local M = {}

-- ============================================================
-- 小工具
-- ============================================================

local function distance2(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

local function distance(a, b)
  return math.sqrt(distance2(a, b))
end

-- 与扫描/目标过滤一致（原版没有抽象的 "turret" 类型）
local ENEMY_TYPES = {
  "unit",
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
  "unit-spawner",
  "segmented-unit",
  "spider-unit",
}

--- 以无人机自身为中心扫描最近敌人（攻击模式找附近虫群、没有登记目标时用）
function M.find_nearby_enemy(entity, range)
  if not (entity and entity.valid) then return nil end

  local position = entity.position
  local area = {
    { position.x - range, position.y - range },
    { position.x + range, position.y + range },
  }

  local best, best2 = nil, range * range
  for _, enemy in ipairs(entity.surface.find_entities_filtered({
    area = area,
    force = "enemy",
    type = ENEMY_TYPES,
    limit = 20,
  })) do
    if enemy.valid then
      local d2 = distance2(position, enemy.position)
      if d2 < best2 then
        best, best2 = enemy, d2
      end
    end
  end

  return best
end

local function global_number(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

local function attack_radius()
  return global_number("crot-attack-radius", Runtime.attack_radius)
end

local function per_user_number(player, name, default)
  if not (player and player.valid) then return default end
  local setting = player.mod_settings[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

local function set_destination(entity, record, position)
  local retarget = B.retarget_distance
  local last = record.last_destination
  local needs_update = (last == nil)
    or (distance2(last, position) > retarget * retarget)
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
end

-- ============================================================
-- 敌人缓存（每组每轮扫描一次）
-- ============================================================

-- 注意：炮台的具体类型是 ammo-/electric-/fluid-/artillery-turret，没有抽象的 "turret"
local ENEMY_TYPES = {
  "unit",
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
  "unit-spawner",
  "segmented-unit",
  "spider-unit",
}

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

  for _, enemy in ipairs(surface.find_entities_filtered({
    area = area,
    force = "enemy",
    type = ENEMY_TYPES,
    limit = 40,
  })) do
    -- 存实体而不是坐标：攻击模式要围绕它盘旋（原版 gun 负责开火）
    group.enemies[enemy.unit_number] = enemy
  end
end

-- ============================================================
-- 四种模式
-- ============================================================

local function update_follow(entity, record)
  local player = (record.player_index > 0) and game.get_player(record.player_index) or nil
  if not (player and player.valid and player.character) then return end

  if entity.follow_target ~= player.character then
    entity.follow_target = player.character
  end

  local limit = B.follow_teleport_distance
  if distance2(entity.position, player.position) > limit * limit then
    entity.teleport({
      x = player.position.x + math.random(-3, 3),
      y = player.position.y + math.random(-3, 3),
    })
  end
end

local function update_defend(entity, record, group)
  local anchor = record.anchor
  local aggro = global_number("crot-aggro-radius", Runtime.aggro_radius)
  local leash = global_number("crot-leash-radius", Runtime.leash_radius)
  local aggro2 = aggro * aggro

  local target = nil
  for _, enemy in pairs(group.enemies) do
    if enemy.valid and distance2(anchor, enemy.position) <= aggro2 then
      target = enemy.position
      break
    end
  end

  if target then
    -- 目的地限制在守卫点的 leash 半径内
    local dx, dy = target.x - anchor.x, target.y - anchor.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d > leash and d > 0 then
      local k = leash / d
      target = { x = anchor.x + dx * k, y = anchor.y + dy * k }
    end
    set_destination(entity, record, target)
  elseif distance(entity.position, anchor) > 3 then
    set_destination(entity, record, anchor)
  else
    stop(entity, record)
  end
end

local function nearest_target(surface_index, position, max_distance)
  local list = storage.crot.target[surface_index]
  if not list then return nil end

  local best, best2 = nil, max_distance * max_distance
  for _, entity in pairs(list) do
    if entity.valid then
      local d2 = distance2(position, entity.position)
      if d2 < best2 then
        best, best2 = entity, d2
      end
    end
  end
  return best
end

--- 盘旋航点：每轮都按当前方位算出"前方一点"。不能等到达再算，
--- 否则会在环上停一下再走，看起来像顿挫而不是盘旋。
local function set_orbit_destination(entity, record, position)
  local last = record.last_destination
  local changed = (last == nil) or (distance2(last, position) > 0.25)
  if changed or entity.autopilot_destination == nil then
    entity.autopilot_destination = { x = position.x, y = position.y }
    record.last_destination = { x = position.x, y = position.y }
  end
end

--- 在目标周围算下一个盘旋点：远处先切到环上，进环后沿切线推进一个角度。
local function orbit_point(entity, target)
  local target_position = target.position
  local dx = entity.position.x - target_position.x
  local dy = entity.position.y - target_position.y
  local d = math.sqrt(dx * dx + dy * dy)
  if d < 0.001 then dx, dy, d = 1, 0, 1 end
  local ux, uy = dx / d, dy / d

  if d > Runtime.orbit_radius + Runtime.orbit_approach_margin then
    return {
      x = target_position.x + ux * Runtime.orbit_radius,
      y = target_position.y + uy * Runtime.orbit_radius,
    }
  end

  local step = Runtime.orbit_tangent_step
  local c, s = math.cos(step), math.sin(step)
  return {
    x = target_position.x + (ux * c - uy * s) * Runtime.orbit_radius,
    y = target_position.y + (ux * s + uy * c) * Runtime.orbit_radius,
  }
end

--- 防御者攻击机动：以进入攻击时的位置为中心，15 格内随机选点；
--- 每次移动至少 5 格，到达后立刻再选下一个点（不停运动）。
local function random_defender_point(origin, current)
  for _ = 1, 12 do
    local angle = math.random() * 2 * math.pi
    local radius = math.random(5, 15)
    local point = {
      x = origin.x + math.cos(angle) * radius,
      y = origin.y + math.sin(angle) * radius,
    }
    local dx = point.x - current.x
    local dy = point.y - current.y
    if dx * dx + dy * dy >= 25 then
      return point
    end
  end
  return { x = origin.x + 5, y = origin.y }
end

local function max_weapon_range(record)
  local max_range = 0
  for _, weapon in ipairs(B.model_guns[record.model]) do
    max_range = math.max(max_range, B.guns[weapon].range)
  end
  return max_range
end

--- 交战机动：防御者随机换点；哨兵/歼灭者绕目标盘旋。
--- 同一套函数用于攻击模式和其它模式的“交战中”状态。
local function combat_move(entity, record, target, origin)
  origin = origin or record.attack_origin or record.anchor or entity.position
  if record.model == "defender" then
    local last = record.last_destination
    local need = (last == nil)
      or (entity.autopilot_destination == nil)
      or (distance2(entity.position, last) <= 16)  -- 4 格内换点
      or ((game.tick - (record.attack_move_tick or 0)) >= 25)

    if need then
      local point = random_defender_point(origin, entity.position)
      entity.autopilot_destination = point
      record.last_destination = point
      record.attack_move_tick = game.tick
    end
  else
    set_orbit_destination(entity, record, orbit_point(entity, target))
  end
end

local function update_attack(entity, record)
  local target = record.combat_target
  if target and not target.valid then
    target = nil
    record.combat_target = nil
  end

  if target then
    combat_move(entity, record, target, record.attack_origin or record.anchor)
    return
  end

  -- 未获准出击 / 范围内没有已知目标：在集结点待命
  if distance(entity.position, record.anchor) > Runtime.attack_gather_radius then
    set_destination(entity, record, record.anchor)
  else
    stop(entity, record)
  end
end

--- 非攻击模式的交战判定：敌人进入本机最大武器射程就视为交火。
--- group.enemies 是每轮组扫描的缓存；缓存没有时每 40 tick 做一次本机扫描。
local function update_engagement(entity, record, group)
  if record.mode == "attack" then return false end

  local radius = max_weapon_range(record)
  local target = nil
  local best2 = radius * radius
  for _, enemy in pairs(group.enemies or {}) do
    if enemy and enemy.valid then
      local d2 = distance2(entity.position, enemy.position)
      if d2 <= best2 then target, best2 = enemy, d2 end
    end
  end

  if not target and (game.tick - (record.combat_scan_tick or 0) >= 40) then
    record.combat_scan_tick = game.tick
    target = M.find_nearby_enemy(entity, radius)
  end

  if target then
    if record.mode == "follow" and entity.follow_target then
      entity.follow_target = nil
    end
    record.combat_target = target
    record.combat_origin = record.combat_origin or {
      x = entity.position.x,
      y = entity.position.y,
    }
    combat_move(entity, record, target, record.combat_origin)
    return true
  end

  record.combat_target = nil
  record.combat_origin = nil
  return false
end

--- 本架无人机生效的集结数量：港口覆盖 > 全局设置 > 兜底常量
function M.attack_gather(record)
  if record and record.attack_gather then return record.attack_gather end

  local setting = settings.global["crot-attack-gather"]
  if setting and type(setting.value) == "number" then return setting.value end
  return Runtime.attack_gather
end

--- 集结等待上限（tick）：优先读 crot-attack-delay（秒）
local function gather_timeout_ticks()
  local setting = settings.global["crot-attack-delay"]
  if setting and type(setting.value) == "number" then
    return math.max(1, math.floor(setting.value * 60))
  end
  return Runtime.attack_gather_timeout
end

--- 组级预扫描：清掉失效成员，统计攻击成员与"已到位"数量。
--- attack_ready 是粘性的：一旦到过集结点就保持 true，这样出击后不会因为
--- 队形散开导致 gathered 掉回阈值以下、被误判成"还没集结完"而折返（曾实测到来回振荡）。
local function prepare_attack(group, now)
  local members = {}
  local gathered = 0
  local radius = Runtime.attack_gather_radius
  local radius2 = radius * radius

  for unit_number, entity in pairs(group.member) do
    local record = storage.crot.drone[unit_number]
    if not (entity and entity.valid) or not record then
      group.member[unit_number] = nil
    elseif record.mode == "attack" then
      if not record.gather_start then record.gather_start = now end
      if not record.attack_ready and distance2(entity.position, record.anchor) <= radius2 then
        record.attack_ready = true
      end
      if record.attack_ready then
        gathered = gathered + 1
      end
      members[#members + 1] = { entity = entity, record = record }
    end
  end

  return members, gathered
end

--- 对每个攻击成员决定"是否出击"，并写入 combat_target / 集结点待命。
--- 一旦获准出击就记为 committed：之后即使集结数掉下来也继续打，直到没有目标为止。
local function plan_attack(members, gathered, now)
  if #members == 0 then return end

  local timeout = gather_timeout_ticks()

  for _, member in ipairs(members) do
    local record = member.record
    local allowed = record.attack_committed
      or gathered >= M.attack_gather(record)
      or (now - record.gather_start) >= timeout

    if allowed then
      local target = nearest_target(record.surface_index, record.anchor, attack_radius())

      -- 已知目标表里没有时：
      --   1) 保留上一轮锁定的附近敌人
      --   2) 每 60 tick 以无人机自身为中心扫一次，允许主动找附近虫群
      if not target and record.combat_target and record.combat_target.valid then
        target = record.combat_target
      end
      if not target and (now - (record.target_scan_tick or 0)) >= 60 then
        record.target_scan_tick = now
        target = M.find_nearby_enemy(member.entity, attack_radius())
      end

      if target then
        record.attack_committed = true
        -- 直接存实体：武器效果层要拿它结算伤害（死亡后 valid 变 false，下一轮会重算）
        record.combat_target = target
      else
        -- 没有目标：解除出击状态，回集结点待命；下一次有目标时再集结
        record.attack_committed = false
        record.combat_target = nil
      end
    else
      record.combat_target = nil
    end

    update_attack(member.entity, record)
  end
end

local function update_patrol(entity, record, player)
  local count = #record.waypoints
  if count == 0 then
    -- 还没设航线：在投放点待命
    if distance(entity.position, record.anchor) > 3 then
      set_destination(entity, record, record.anchor)
    else
      stop(entity, record)
    end
    return
  end

  if not record.patrol_active then
    -- 已设航点但未点"开始巡逻"：原地待命
    stop(entity, record)
    return
  end

  if record.arrived_tick then
    -- 到达事件可能因为障碍/提前停靠而误报；距离不对就继续走
    local waypoint = record.waypoints[record.waypoint_index]
    if waypoint and distance(entity.position, waypoint) > 3 then
      record.arrived_tick = nil
    else
      local wait_seconds = global_number("crot-patrol-wait-seconds", Runtime.patrol_wait_ticks / 60)
      if (game.tick - record.arrived_tick) >= wait_seconds * 60 then
        record.arrived_tick = nil
        record.waypoint_index = (record.waypoint_index % count) + 1
        record.last_destination = nil
      end
      return
    end
  end

  local waypoint = record.waypoints[record.waypoint_index]
  if not waypoint then return end

  -- 不依赖 on_spider_command_completed：每轮轮询距离，到了就停（防止蜘蛛冲过头）
  if distance(entity.position, waypoint) <= 2.5 then
    record.arrived_tick = game.tick
    record.last_destination = nil
    stop(entity, record)
    return
  end

  set_destination(entity, record, waypoint)
end

-- ============================================================
-- 主循环
-- ============================================================

function M.update()
  local interval = math.max(5, math.floor(global_number("crot-ai-update-interval", Runtime.ai_update_interval)))
  if game.tick % interval ~= 0 then return end

  for key, group in pairs(storage.crot.group) do
    local surface = game.get_surface(group.surface_index)
    if not surface then
      storage.crot.group[key] = nil
    else
      refresh_enemies(group)

      -- 攻击模式先做一次组级集结判定，再逐机下发指令
      local attack_members, gathered = prepare_attack(group, game.tick)
      plan_attack(attack_members, gathered, game.tick)

      local player = (group.player_index > 0) and game.get_player(group.player_index) or nil
      for unit_number, entity in pairs(group.member) do
        local record = storage.crot.drone[unit_number]
        if not (entity and entity.valid) or not record then
          -- 掉线/被拆的清理交给 on_object_destroyed；这里兜底
          group.member[unit_number] = nil
        elseif record.mode == "follow" then
          if not update_engagement(entity, record, group) then
            update_follow(entity, record)
          end
        elseif record.mode == "defend" then
          if not update_engagement(entity, record, group) then
            update_defend(entity, record, group)
          end
        elseif record.mode == "patrol" then
          if not update_engagement(entity, record, group) then
            update_patrol(entity, record, player)
          end
        end
        -- attack 已在 plan_attack 处理


      end

      if not next(group.member) then
        storage.crot.group[key] = nil
      end
    end
  end
end

-- ============================================================
-- 巡逻：到达航点事件
-- ============================================================

function M.on_spider_command_completed(event)
  local vehicle = event.vehicle
  if not (vehicle and vehicle.valid) then return end

  local record = storage.crot.drone[vehicle.unit_number]
  if not record then return end

  -- 攻击模式：到达后立刻准备下一个机动点
  if record.mode == "attack" then
    local target = record.combat_target
    if record.model == "defender" then
      -- 下一次 AI 轮次立即随机换点
      record.last_destination = nil
      record.attack_move_tick = 0
    elseif target and target.valid then
      local point = orbit_point(vehicle, target)
      vehicle.autopilot_destination = { x = point.x, y = point.y }
      record.last_destination = { x = point.x, y = point.y }
    end
    return
  end

  if record.mode ~= "patrol" then return end
  if not record.patrol_active then return end
  if #record.waypoints == 0 then return end

  -- 只有真的到了当前航点才算到达；否则下一轮重新下发
  local waypoint = record.waypoints[record.waypoint_index]
  if waypoint and distance(vehicle.position, waypoint) > 3 then
    record.last_destination = nil
    return
  end

  record.arrived_tick = game.tick
  record.last_destination = nil
end

return M
