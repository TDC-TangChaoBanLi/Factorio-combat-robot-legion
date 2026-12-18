--[[
  交战走位 + 飞越工事返航的无头回归（独立测试 mod）。

  并发场景（互距 > 80 格）：
    solo     单个炮台在守卫圈内 16 格：稳定环绕，保持间距且在射程内
    cluster  六个炮台挤成小块：任意时刻到最近敌人不低于安全下限，不冲出交战圈
    edge     单个炮台在守卫点 24 格外：靠近边界时被夹在圈内，仍能绕开
    flying   守卫点在石墙围栏内：无人机碰撞层不含建筑/墙，应直接飞越并停靠圆心
  前三个场景在 2100 tick 后销毁炮台，3000 tick 检查返回守卫点；flying 全程检查。
]]

local COMBAT_END_TICK = 2100
local REPORT_TICK = 3000
local failures = {}
local surface
local S

local function dist(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function check(ok, message)
  if not ok then failures[#failures + 1] = message end
end
local function land(name, near, radius)
  for r = radius or 10, 300, 10 do
    local pos = surface.find_non_colliding_position(name, near, r, 0.5)
    if pos then return pos end
  end
end
local function state(unit)
  return remote.call("crot", "drone_state", unit)
end

local function add_combat(store, id, anchor, offsets)
  local unit = remote.call("crot", "spawn", "defender", "mk1", anchor, 0)
  if not unit then error("[CROT-COMBAT] spawn failed for " .. id) end
  check(remote.call("crot", "set_mode", unit, "defend", anchor.x, anchor.y) == true,
    id .. ": set_mode defend failed")
  local enemies = {}
  for i, off in ipairs(offsets) do
    local pos = land("gun-turret", { x = anchor.x + off[1], y = anchor.y + off[2] }, 12)
    local turret = surface.create_entity({ name = "gun-turret", position = pos, force = "enemy" })
    if not turret then error("[CROT-COMBAT] cannot create turret for " .. id) end
    enemies[i] = turret
  end
  local rec = {
    id = id, unit = unit, anchor = { x = anchor.x, y = anchor.y }, enemies = enemies,
    minAny = math.huge, maxHome = 0, orbitSamples = 0, approachSamples = 0, evadeSamples = 0,
    orbitMinNear = math.huge, orbitMaxNear = 0, travel = 0, orbitTravel = 0,
    legChanges = 0, lastLegIndex = 0, prevPos = nil, firstOrbitTick = nil, done = false,
    maxSpeedAfterOrbit = 0,
  }
  store[#store + 1] = rec
  return rec
end

script.on_init(function()
  surface = game.surfaces[1]
  S = { solo = {}, cluster = {}, edge = {}, flying = {} }
  storage.combat = S
  -- 清掉出生区天然敌人和残骸，避免污染防御扫描。
  for _, enemy in ipairs(surface.find_entities_filtered({ area = {{ -220, -180 }, { 220, 80 }}, force = "enemy" })) do
    if enemy.valid then enemy.destroy() end
  end
  for _, entity in ipairs(surface.find_entities_filtered({ area = {{ -20, -20 }, { 20, 20 }} })) do
    if entity.valid and entity.name:sub(1, 10) == "crash-site" then entity.destroy() end
  end

  add_combat(S.solo, "solo", land("defender-unit", { x = -90, y = -60 }, 20), { { 16, 0 } })
  add_combat(S.cluster, "cluster", land("defender-unit", { x = 0, y = -80 }, 20), {
    { 20, 0 }, { 24, 0 }, { 20, 4 }, { 24, 4 }, { 20, -4 }, { 24, -4 },
  })
  add_combat(S.edge, "edge", land("defender-unit", { x = 90, y = -60 }, 20), { { 24, 0 } })

  -- 飞越工事：约 12×12 的石墙方框，守卫圆心在 (0,0)，机体从栏外起飞。
  -- prototypes/entities.lua 的碰撞掩码只含 crot_drone；石墙绝不应当挡住在飞行的无人机。
  for x = -6, 6 do
    for y = -6, 6 do
      if math.max(math.abs(x), math.abs(y)) == 6 then
        surface.create_entity({ name = "stone-wall", position = { x = x + 0.5, y = y + 0.5 }, force = "player" })
      end
    end
  end
  local flying_unit = remote.call("crot", "spawn", "defender", "mk1",
    land("defender-unit", { x = -12, y = 0 }, 20), 0)
  check(remote.call("crot", "set_mode", flying_unit, "defend", 0, 0) == true,
    "flying: set_mode defend failed")
  S.flying.unit = flying_unit
  S.flying.prev = nil
  S.flying.lateTravel = 0
  S.flying.lateMaxSpeed = 0
  S.flying.lateNilDestination = 0
  S.flying.lateSamples = 0
  S.flying.minDist = math.huge
  local initial = state(flying_unit)
  S.flying.startDist = initial and dist(initial.position, { x = 0, y = 0 }) or -1
  log(string.format("[CROT-COMBAT] init ok: solo=%s cluster=%s edge=%s flying=%s",
    tostring(S.solo[1].unit), tostring(S.cluster[1].unit), tostring(S.edge[1].unit), tostring(flying_unit)))
end)

local function sample(rec, tick)
  local entity = remote.call("crot", "entity", rec.unit)
  local s = state(rec.unit)
  if not (entity and entity.valid and s) then return end
  entity.health = entity.max_health
  local near = math.huge
  for _, turret in ipairs(rec.enemies) do
    if turret.valid then
      turret.health = turret.max_health
      local d = dist(s.position, turret.position)
      if d < near then near = d end
    end
  end
  if near == math.huge then return end
  if near < rec.minAny then
    rec.minAny = near
    rec.minAt = { tick = tick, x = s.position.x, y = s.position.y, phase = s.combat_move and s.combat_move.phase or "nil" }
  end
  rec.maxHome = math.max(rec.maxHome, dist(s.position, rec.anchor))
  local cm = s.combat_move
  if cm then
    if cm.phase == "orbit" then
      rec.orbitSamples = rec.orbitSamples + 1
      -- 前 300 tick 是接近/入环过渡；间距带只统计过渡后的稳态环绕。
      if tick >= 300 then
        rec.orbitMinNear = math.min(rec.orbitMinNear, near)
        if near > rec.orbitMaxNear then
          rec.orbitMaxNear = near
          rec.peak = { x = s.position.x, y = s.position.y, tick = tick, radius = cm.radius, leg = cm.leg and { x = cm.leg.x, y = cm.leg.y } or nil }
        end
      end
      rec.firstOrbitTick = rec.firstOrbitTick or tick
      rec.maxSpeedAfterOrbit = math.max(rec.maxSpeedAfterOrbit, entity.speed or 0)
    elseif cm.phase == "approach" then
      rec.approachSamples = rec.approachSamples + 1
    elseif cm.phase == "evade" then
      rec.evadeSamples = rec.evadeSamples + 1
    end
    if cm.leg_index and cm.leg_index ~= rec.lastLegIndex then
      if rec.lastLegIndex ~= 0 then rec.legChanges = rec.legChanges + 1 end
      rec.lastLegIndex = cm.leg_index
    end
  end
  if rec.prevPos then
    local step = dist(s.position, rec.prevPos)
    rec.travel = rec.travel + step
    if cm and cm.phase == "orbit" then rec.orbitTravel = rec.orbitTravel + step end
  end
  rec.prevPos = { x = s.position.x, y = s.position.y }
end

local function report_combat(rec)
  local label = rec.id
  log(string.format(
    "[CROT-COMBAT] %s ticks: orbit=%d approach=%d evade=%d minAny=%.2f orbitNear=[%.2f,%.2f] maxHome=%.2f travel=%.1f orbitTravel=%.1f legChanges=%d",
    label, rec.orbitSamples, rec.approachSamples, rec.evadeSamples, rec.minAny,
    rec.orbitMinNear, rec.orbitMaxNear, rec.maxHome, rec.travel, rec.orbitTravel, rec.legChanges))
  if rec.peak then
    log(string.format("[CROT-COMBAT] %s steady-peak tick=%d pos=(%.2f,%.2f) radius=%.2f leg=%s", label, rec.peak.tick, rec.peak.x, rec.peak.y, rec.peak.radius or -1, rec.peak.leg and string.format("(%.2f,%.2f)", rec.peak.leg.x, rec.peak.leg.y) or "nil"))
  end
  if rec.minAt then
    log(string.format("[CROT-COMBAT] %s closest tick=%d pos=(%.2f,%.2f) phase=%s", label, rec.minAt.tick, rec.minAt.x, rec.minAt.y, rec.minAt.phase))
  end
  check(rec.orbitSamples >= 1500, label .. ": too little time spent orbiting (" .. rec.orbitSamples .. ")")
  check(rec.orbitTravel >= 80, label .. ": drone barely moved while orbiting (" .. string.format("%.1f", rec.orbitTravel) .. " tiles)")
  check(rec.maxHome <= 32.5, label .. ": left defense zone, maxHome=" .. string.format("%.2f", rec.maxHome))
  check(rec.legChanges >= 2 and rec.legChanges <= 140, label .. ": orbit waypoint churn out of bounds (" .. rec.legChanges .. ")")
end

script.on_nth_tick(1, function()
  if game.tick == 0 then return end
  S = storage.combat
  if not (S and not S.reported) then return end
  for _, store in ipairs({ S.solo, S.cluster, S.edge }) do
    local rec = store[1]
    if not rec.done then
      sample(rec, game.tick)
      if game.tick >= COMBAT_END_TICK then
        rec.done = true
        report_combat(rec)
        for _, turret in ipairs(rec.enemies) do if turret.valid then turret.destroy() end end
      end
    end
  end

  -- 飞越工事：全程记录到守卫圆心的最近距离；500 tick 后应已停稳（不位移/无速度）。
  do
    local e = remote.call("crot", "entity", S.flying.unit)
    local s = state(S.flying.unit)
    if e and e.valid and s then
      e.health = e.max_health
      local here = dist(s.position, { x = 0, y = 0 })
      S.flying.minDist = math.min(S.flying.minDist, here)
      if game.tick >= 500 then
        if S.flying.prev then S.flying.lateTravel = S.flying.lateTravel + dist(s.position, S.flying.prev) end
        S.flying.prev = { x = s.position.x, y = s.position.y }
        S.flying.lateMaxSpeed = math.max(S.flying.lateMaxSpeed, e.speed or 0)
        S.flying.lateSamples = S.flying.lateSamples + 1
        if s.destination == nil then S.flying.lateNilDestination = S.flying.lateNilDestination + 1 end
      end
    end
  end

  if game.tick < REPORT_TICK then return end
  S.reported = true
  -- 返回守卫点：清敌 900 tick 后，交战时状态应全部清掉且已回 anchor。
  for _, store in ipairs({ S.solo, S.cluster, S.edge }) do
    local rec = store[1]
    local s = state(rec.unit)
    local back = s and dist(s.position, rec.anchor) or math.huge
    log(string.format("[CROT-COMBAT] %s return: backDist=%.2f target=%s combatMove=%s mode=%s",
      rec.id, back, tostring(s and s.combat_target), tostring(s and s.combat_move), tostring(s and s.mode)))
    check(s ~= nil, rec.id .. ": drone state missing at report")
    if s then
      check(s.combat_target == nil, rec.id .. ": combat target not cleared after enemies died")
      check(s.combat_move == nil, rec.id .. ": combat_move not cleared after disengage")
      check(s.mode == "defend", rec.id .. ": mode changed from defend")
      check(back <= 10, rec.id .. ": did not return near anchor (" .. string.format("%.2f", back) .. ")")
    end
  end

  local enc = state(S.flying.unit)
  local encEntity = remote.call("crot", "entity", S.flying.unit)
  local finalDist = enc and dist(enc.position, { x = 0, y = 0 }) or -1
  log(string.format("[CROT-COMBAT] flying-over-walls: startDist=%.2f minDist=%.2f finalDist=%.2f lateTravel=%.4f lateMaxSpeed=%.5f nilDest=%d/%d",
    S.flying.startDist, S.flying.minDist, finalDist,
    S.flying.lateTravel, S.flying.lateMaxSpeed, S.flying.lateNilDestination, S.flying.lateSamples))
  check(S.flying.startDist > 10, "flying: test drone did not start outside the wall ring")
  check(S.flying.minDist <= 1.5, "flying: drone was obstructed by walls and never reached the enclosed guard point")
  check(finalDist <= 3.5, "flying: drone did not settle at the enclosed guard point (" .. string.format("%.2f", finalDist) .. ")")
  check(S.flying.lateSamples > 1000, "flying: insufficient late samples")
  check(S.flying.lateTravel < 1.0, "flying: drone never settled after crossing the walls")
  check(S.flying.lateMaxSpeed < 0.005, "flying: residual speed after crossing walls")
  check(enc and enc.combat_move == nil and enc.combat_target == nil, "flying: unexpected combat state")
  check(encEntity and encEntity.valid, "flying: drone missing")

  -- 稳态（tick>=300）环绕距离带：单目标14.1~14.85；敌群/边界11.3~15.3，均不进入近身范围。
  log("[CROT-COMBAT] solo steady orbitNear min=" .. string.format("%.2f", S.solo[1].orbitMinNear) .. " max=" .. string.format("%.2f", S.solo[1].orbitMaxNear))
  check(S.solo[1].orbitMinNear >= 13.0, "solo: steady orbit came too close (" .. string.format("%.2f", S.solo[1].orbitMinNear) .. ")")
  check(S.solo[1].orbitMaxNear <= 15.0, "solo: steady orbit wandered outside fire range (" .. string.format("%.2f", S.solo[1].orbitMaxNear) .. ")")
  -- 全时段到任一敌人的最近距离：入环过渡/规避可能比稳态环半径低约4格，仍须远离近身线。
  check(S.cluster[1].minAny >= 9.0, "cluster: approached too close to an enemy (" .. string.format("%.2f", S.cluster[1].minAny) .. ")")
  check(S.cluster[1].orbitMaxNear <= 16.0, "cluster: steady orbit drifted out of range (" .. string.format("%.2f", S.cluster[1].orbitMaxNear) .. ")")
  check(S.cluster[1].evadeSamples <= COMBAT_END_TICK * 0.20, "cluster: too much time in emergency evasion")
  check(S.edge[1].minAny >= 9.0, "edge: approached too close to an enemy (" .. string.format("%.2f", S.edge[1].minAny) .. ")")
  check(S.edge[1].orbitMaxNear <= 16.0, "edge: steady orbit drifted out of range (" .. string.format("%.2f", S.edge[1].orbitMaxNear) .. ")")
  check(S.edge[1].evadeSamples <= COMBAT_END_TICK * 0.20, "edge: too much time in emergency evasion")

  if #failures > 0 then
    for _, failure in ipairs(failures) do log("[CROT-COMBAT FAIL] " .. failure) end
    error("[CROT-COMBAT FAIL] " .. #failures .. " assertion(s) failed")
  end
  log("[CROT-COMBAT] CROT-COMBAT PASS")
end)
