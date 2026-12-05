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

  武器（scripts/weapons.lua）：
    没有 gun / 弹药原型；每个 AI 轮次按 balance.guns 的 cooldown/range 直接结算伤害
    并生成特效。group.enemies 里缓存的是实体，供武器层取目标。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")
local Weapons = require("scripts/weapons")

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

local function global_number(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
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
    -- 存实体而不是坐标：武器效果层要直接对目标结算伤害（scripts/weapons.lua）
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

--- 盘旋航点：目标点移动了、或已经飞到上一个航点、或还没指令时才重写。
--- 注意不能用 set_destination（它有 retarget_distance 阈值，圆周小步进会被它吞掉）。
local function set_orbit_destination(entity, record, position)
  local last = record.last_destination
  local need = (last == nil)
    or (entity.autopilot_destination == nil)
    or (distance2(entity.position, last) <= Runtime.orbit_arrive_radius * Runtime.orbit_arrive_radius)
    or (distance2(last, position) > B.retarget_distance * B.retarget_distance)

  if need then
    entity.autopilot_destination = { x = position.x, y = position.y }
    record.last_destination = { x = position.x, y = position.y }
  end
end

local function update_attack(entity, record)
  local target = record.combat_target
  if target and not target.valid then
    target = nil
    record.combat_target = nil
  end

  if target then
    local target_position = target.position
    -- 接敌：先在 orbit_radius 环上就位，然后沿着圆周不断推进 -> 真正的"盘旋攻击"
    local dx = entity.position.x - target_position.x
    local dy = entity.position.y - target_position.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.001 then dx, dy, d = 1, 0, 1 end
    local ux, uy = dx / d, dy / d

    local point
    if d > Runtime.orbit_radius + Runtime.orbit_approach_margin then
      -- 还远：沿当前方位飞到环上
      point = {
        x = target_position.x + ux * Runtime.orbit_radius,
        y = target_position.y + uy * Runtime.orbit_radius,
      }
    else
      -- 已在环上：绕目标切向前进一个角度步进
      local step = Runtime.orbit_tangent_step
      local c, s = math.cos(step), math.sin(step)
      point = {
        x = target_position.x + (ux * c - uy * s) * Runtime.orbit_radius,
        y = target_position.y + (ux * s + uy * c) * Runtime.orbit_radius,
      }
    end

    set_orbit_destination(entity, record, point)
    return
  end

  -- 未获准出击 / 范围内没有已知目标：在集结点待命
  if distance(entity.position, record.anchor) > Runtime.attack_gather_radius then
    set_destination(entity, record, record.anchor)
  else
    stop(entity, record)
  end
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
      local target = nearest_target(record.surface_index, record.anchor, Runtime.attack_radius)

      -- 已知目标表里没有时：
      --   1) 保留上一轮锁定的附近敌人（weapons.lua 发现的目标）
      --   2) 每 60 tick 以无人机自身为中心扫一次，允许主动找附近虫群
      if not target and record.combat_target and record.combat_target.valid then
        target = record.combat_target
      end
      if not target and (now - (record.target_scan_tick or 0)) >= 60 then
        record.target_scan_tick = now
        target = Weapons.find_nearby_enemy(member.entity, Runtime.attack_radius)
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

  if record.arrived_tick then
    local wait_seconds = per_user_number(player, "crot-waypoint-wait-seconds",
      global_number("crot-patrol-wait-seconds", Runtime.patrol_wait_ticks / 60))
    if (game.tick - record.arrived_tick) >= wait_seconds * 60 then
      record.arrived_tick = nil
      record.waypoint_index = (record.waypoint_index % count) + 1
    end
  end

  if not record.arrived_tick then
    local waypoint = record.waypoints[record.waypoint_index]
    if waypoint then
      set_destination(entity, record, waypoint)
    end
  end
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
          update_follow(entity, record)
        elseif record.mode == "defend" then
          update_defend(entity, record, group)
        elseif record.mode == "patrol" then
          update_patrol(entity, record, player)
        end
        -- attack 已在 plan_attack 处理

        -- 武器效果：所有模式都在这里按 cooldown 自动开火（替代原版 gun）
        Weapons.fire(entity, record, group)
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
  if not record or record.mode ~= "patrol" then return end
  if #record.waypoints == 0 then return end

  record.arrived_tick = game.tick
  record.last_destination = nil
end

return M
