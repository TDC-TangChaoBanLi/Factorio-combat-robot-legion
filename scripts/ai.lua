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

local ENEMY_TYPES = { "unit", "turret", "unit-spawner", "segmented-unit", "spider-unit" }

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
    group.enemies[enemy.unit_number] = { x = enemy.position.x, y = enemy.position.y }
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
  for _, position in pairs(group.enemies) do
    if distance2(anchor, position) <= aggro2 then
      target = position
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

local function update_attack(entity, record)
  -- 只在 attack_radius 内交战；接敌后绕着目标盘旋（保持在 orbit_radius 上），不再站着不动
  local target = nearest_target(record.surface_index, record.anchor, Runtime.attack_radius)

  if target then
    local dx = entity.position.x - target.position.x
    local dy = entity.position.y - target.position.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.001 then dx, dy, d = 1, 0, 1 end
    local k = Runtime.orbit_radius / d
    set_destination(entity, record, {
      x = target.position.x + dx * k,
      y = target.position.y + dy * k,
    })
    return
  end

  -- 范围内没有已知目标：回集结点待命
  if distance(entity.position, record.anchor) > 10 then
    set_destination(entity, record, record.anchor)
  else
    stop(entity, record)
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

      local player = (group.player_index > 0) and game.get_player(group.player_index) or nil
      for unit_number, entity in pairs(group.member) do
        local record = storage.crot.drone[unit_number]
        if not (entity and entity.valid) or not record then
          -- 掉线/被拆的清理交给 on_object_destroyed；这里兜底
          group.member[unit_number] = nil
        else
          if record.mode == "follow" then
            update_follow(entity, record)
          elseif record.mode == "defend" then
            update_defend(entity, record, group)
          elseif record.mode == "attack" then
            update_attack(entity, record)
          elseif record.mode == "patrol" then
            update_patrol(entity, record, player)
          end
        end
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
