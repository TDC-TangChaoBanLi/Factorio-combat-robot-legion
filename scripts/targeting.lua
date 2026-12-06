--[[
  攻击 sortie / 扫描预算。

  sortie = 一次"攻击命令"的共享状态：
    - targets：命令时标记的敌方建筑快照（≤ attack_max_targets）
    - current：全队共享的当前目标（保证"一起前往"）
    - ready：已到集结点的成员数（O(1) 增量，不每轮遍历成员）
    - started/exhausted：是否已获准出击 / 是否已没有目标

  扫描预算（1000 架规模的关键）：
    - 区域扫描按 anchor 去重 + TTL 缓存，每个 AI 轮最多 zone_scan_budget 次
    - 局部威胁扫描每架有最小间隔，每个 AI 轮最多 threat_scan_budget 次
    - 攻击标记只在命令时扫描一次
]]

local Runtime = require("scripts/config")
local Math = require("scripts/ai_math")
local Markers = require("scripts/markers")

local M = {}

-- 攻击目标：敌方建筑。虫子不在标记集合里（由引擎 gun 顺手清理）。
local ATTACK_BUILDING_TYPES = {
  "unit-spawner",
  "turret",          -- 原版 worm（small/medium/big/behemoth-worm-turret）是 type="turret"
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
}

-- 防御/威胁扫描：建筑 + 单位
local COMBAT_ENEMY_TYPES = {
  "unit",
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
  "turret",
  "unit-spawner",
  "segmented-unit",
  "spider-unit",
}

M.ATTACK_BUILDING_TYPES = ATTACK_BUILDING_TYPES
M.COMBAT_ENEMY_TYPES = COMBAT_ENEMY_TYPES

-- ============================================================
-- 设置读取
-- ============================================================

local function global_number(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

function M.attack_radius()
  return global_number("crot-attack-radius", Runtime.attack_radius)
end

function M.aggro_radius()
  return global_number("crot-aggro-radius", Runtime.aggro_radius)
end

function M.gather_timeout_ticks()
  local setting = settings.global["crot-attack-delay"]
  if setting and type(setting.value) == "number" then
    return math.max(1, math.floor(setting.value * 60))
  end
  return Runtime.attack_gather_timeout
end

-- ============================================================
-- storage 访问
-- ============================================================

local function sorties()
  storage.crot.sortie = storage.crot.sortie or {}
  return storage.crot.sortie
end

local function sortie_by_anchor()
  storage.crot.sortie_by_anchor = storage.crot.sortie_by_anchor or {}
  return storage.crot.sortie_by_anchor
end

local function scan_round()
  local round = storage.crot.scan_round
  if not round then
    round = { tick = -1, zone_used = 0, threat_used = 0, sorties_created = 0 }
    storage.crot.scan_round = round
  end
  return round
end

--- 每个 AI 轮开始时重置扫描/建 sortie 预算。
function M.begin_round(tick)
  storage.crot.scan_round = {
    tick = tick,
    zone_used = 0,
    threat_used = 0,
    sorties_created = 0,
  }
end

function M.is_alive(sortie)
  if not sortie or sortie.released then return false end
  return sorties()[sortie.id] == sortie
end

-- ============================================================
-- sortie 生命周期
-- ============================================================

--- 在 center 周围扫描一次敌方建筑，生成共享 sortie。
function M.create_sortie(surface, center, radius, player_index)
  if not (surface and center) then return nil end

  local area = {
    { center.x - radius, center.y - radius },
    { center.x + radius, center.y + radius },
  }

  local candidates = surface.find_entities_filtered({
    area = area,
    force = "enemy",
    type = ATTACK_BUILDING_TYPES,
    limit = Runtime.attack_scan_limit,
  })

  local sorted = {}
  for _, entity in ipairs(candidates) do
    if entity and entity.valid then
      sorted[#sorted + 1] = {
        entity = entity,
        d2 = Math.distance2(center, entity.position),
      }
    end
  end
  table.sort(sorted, function(a, b) return a.d2 < b.d2 end)

  local targets = {}
  local limit = math.min(#sorted, Runtime.attack_max_targets)
  for index = 1, limit do
    targets[index] = sorted[index].entity
  end

  local owner = (player_index and player_index > 0) and game.get_player(player_index) or nil

  storage.crot.sortie_id = (storage.crot.sortie_id or 0) + 1
  local sortie = {
    id = storage.crot.sortie_id,
    surface_index = surface.index,
    center = { x = center.x, y = center.y },
    radius = radius,
    targets = targets,
    current = nil,
    last_target_position = nil,
    ready = 0,
    started = false,
    exhausted = (#targets == 0),
    released = false,
    created_tick = game.tick,
    users = {},
    markers = nil,
    marker_count = 0,
    current_marker = nil,
    player_index = player_index or 0,
    force_name = owner and owner.valid and owner.force.name or nil,
  }

  sorties()[sortie.id] = sortie
  return sortie
end

--- 释放旧 sortie 引用；最后一个用户离开时销毁标记并从 storage 删除。
function M.release(record)
  if not record then return end
  local sortie = record.sortie
  if not sortie then return end

  if record.attack_counted and sortie.ready > 0 then
    sortie.ready = sortie.ready - 1
  end
  record.attack_counted = false

  sortie.users[record.unit_number] = nil

  if not next(sortie.users) then
    Markers.release_sortie(sortie)
    sortie.released = true
    sorties()[sortie.id] = nil
    for key, value in pairs(sortie_by_anchor()) do
      if value == sortie then sortie_by_anchor()[key] = nil end
    end
  end

  record.sortie = nil
  record.attack_ready = false
  record.attack_committed = false
  record.attack_done = false
  record.gather_start = nil
  record.combat_target = nil
  record.threat_target = nil
  record.threat = nil
  record.engaged_until = 0
  record.threat_forced = false
end

function M.assign(record, sortie)
  if not (record and sortie) then return false end
  if record.sortie == sortie then return true end

  M.release(record)

  record.sortie = sortie
  sortie.users[record.unit_number] = true
  record.attack_ready = false
  record.attack_counted = false
  record.attack_committed = sortie.started or sortie.exhausted
  record.attack_done = sortie.exhausted
  record.gather_start = game.tick
  record.combat_target = nil
  record.threat_target = nil
  record.threat = nil
  record.engaged_until = 0

  Markers.ensure_sortie(sortie)
  if sortie.current and sortie.current.valid then
    Markers.set_current(sortie, sortie.current)
  end
  return true
end

--- 换装后 unit_number 改变：把 users 的 key 从旧编号换成新编号。
function M.rekey(sortie, old_unit_number, new_unit_number)
  if not sortie then return end
  if sortie.users[old_unit_number] then
    sortie.users[new_unit_number] = true
    sortie.users[old_unit_number] = nil
  end
end

function M.add_ready(record)
  local sortie = record and record.sortie
  if not sortie or record.attack_counted then return end
  sortie.ready = sortie.ready + 1
  record.attack_counted = true
end

function M.remove_ready(record)
  local sortie = record and record.sortie
  if not sortie or not record.attack_counted then return end
  sortie.ready = math.max(0, sortie.ready - 1)
  record.attack_counted = false
end

-- ============================================================
-- 目标选择
-- ============================================================

--- 全队共享的当前目标：current 有效就继续打；失效则按"上一个目标位置/集结点"
--- 选最近的剩余有效目标；没有则标记 exhausted。
function M.current(sortie)
  if not M.is_alive(sortie) then return nil end

  local current = sortie.current
  if current and current.valid then
    Markers.ensure_sortie(sortie)
    return current
  end

  if current and not current.valid then
    sortie.current = nil
    Markers.clear_current(sortie)
  end

  local origin = sortie.last_target_position or sortie.center
  local best, best_index, best2 = nil, nil, nil

  -- 从后往前压缩无效目标，顺带找最近的有效目标
  local targets = sortie.targets
  for index = #targets, 1, -1 do
    local target = targets[index]
    if not (target and target.valid) then
      table.remove(targets, index)
    else
      local d2 = Math.distance2(origin, target.position)
      if not best2 or d2 < best2 then
        best, best_index, best2 = target, index, d2
      end
    end
  end

  if not best then
    sortie.current = nil
    sortie.exhausted = true
    Markers.clear_current(sortie)
    return nil
  end

  sortie.current = best
  sortie.last_target_position = { x = best.position.x, y = best.position.y }
  Markers.ensure_sortie(sortie)
  Markers.set_current(sortie, best)
  return best
end

--- 旧存档/remote 直接设置 attack 时，按 anchor 懒建共享 sortie。
--- 每个 AI 轮最多建 2 个，避免 1000 架同 tick 各扫一次。
function M.ensure_sortie(record, entity)
  if not record or not entity then return nil end
  if record.sortie and M.is_alive(record.sortie) then return record.sortie end
  record.sortie = nil

  local surface = entity.surface
  if not surface then return nil end

  local radius = M.attack_radius()
  local key = Math.zone_key(surface.index, record.anchor, radius, 8)

  local existing = sortie_by_anchor()[key]
  if existing and M.is_alive(existing) then
    M.assign(record, existing)
    return existing
  end
  sortie_by_anchor()[key] = nil

  local round = scan_round()
  if round.sorties_created >= 2 then return nil end
  round.sorties_created = round.sorties_created + 1

  local sortie = M.create_sortie(surface, record.anchor, radius, record.player_index or 0)
  if not sortie then return nil end
  sortie_by_anchor()[key] = sortie
  M.assign(record, sortie)
  return sortie
end

-- ============================================================
-- 区域扫描（防御 / 攻击待命）
-- ============================================================

local function zone_cache()
  storage.crot.zone_scan = storage.crot.zone_scan or {}
  return storage.crot.zone_scan
end

--- 共享区域扫描：同 anchor + 同半径在 TTL 内复用；每轮有实际扫描预算。
function M.scan_zone(surface, center, radius)
  if not (surface and center) then return nil end

  local key = Math.zone_key(surface.index, center, radius, 8)
  local cache = zone_cache()[key]
  local now = game.tick
  if cache and (now - cache.tick) < Runtime.zone_scan_ttl then
    return cache.enemies
  end

  local round = scan_round()
  if round.zone_used >= Runtime.zone_scan_budget then
    return cache and cache.enemies or nil
  end
  round.zone_used = round.zone_used + 1

  local enemies = surface.find_entities_filtered({
    area = {
      { center.x - radius, center.y - radius },
      { center.x + radius, center.y + radius },
    },
    force = "enemy",
    type = COMBAT_ENEMY_TYPES,
    limit = Runtime.zone_scan_limit,
  })

  zone_cache()[key] = { tick = now, enemies = enemies }
  return enemies
end

--- 定期清理过期区域缓存，避免 anchor 很多时无限增长。
function M.gc_zone_cache(now)
  local max_age = Runtime.zone_scan_ttl * 20
  for key, entry in pairs(zone_cache()) do
    if now - entry.tick > max_age then zone_cache()[key] = nil end
  end
end

--- 区域扫描结果里找：距 center ≤ radius 且距 from 最近的敌人。
function M.nearest_zone_enemy(enemies, center, radius, from)
  if not enemies then return nil end

  local radius2 = radius * radius
  local best, best2 = nil, nil
  for _, enemy in ipairs(enemies) do
    if enemy and enemy.valid then
      local d_center2 = Math.distance2(center, enemy.position)
      if d_center2 <= radius2 then
        local d2 = Math.distance2(from, enemy.position)
        if not best2 or d2 < best2 then
          best, best2 = enemy, d2
        end
      end
    end
  end
  return best
end

-- ============================================================
-- 局部威胁扫描
-- ============================================================

function M.find_nearby_enemy(entity, range)
  if not (entity and entity.valid) then return nil end

  local position = entity.position
  local enemies = entity.surface.find_entities_filtered({
    area = {
      { position.x - range, position.y - range },
      { position.x + range, position.y + range },
    },
    force = "enemy",
    type = COMBAT_ENEMY_TYPES,
    limit = Runtime.threat_scan_limit,
  })

  local best, best2 = nil, range * range
  for _, enemy in ipairs(enemies) do
    if enemy and enemy.valid then
      local d2 = Math.distance2(position, enemy.position)
      if d2 <= best2 then
        best, best2 = enemy, d2
      end
    end
  end
  return best
end

--- 申请一次局部威胁扫描（有每架最小间隔 + 每轮总预算）。
function M.request_threat_scan(record, now)
  if not record then return false end
  if not record.threat_forced and now < (record.next_threat_scan or 0) then
    return false
  end

  local round = scan_round()
  if round.threat_used >= Runtime.threat_scan_budget then
    return false
  end

  round.threat_used = round.threat_used + 1
  record.next_threat_scan = now + Runtime.threat_scan_ticks
  record.threat_forced = false
  return true
end

return M
