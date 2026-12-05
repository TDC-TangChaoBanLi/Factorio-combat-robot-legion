--[[
  CRO-TDC 集成测试（独立测试 mod，通过 remote interface 驱动被测模组）。

  为什么是独立 mod：
    Factorio 的 storage 与 require 缓存都是按 mod 隔离的，
    另一个 mod 无法直接读写本模组内部状态；因此被测模组暴露 remote interface，
    测试 mod 只用公开接口 + 引擎 API 做断言。

  注意：本文件在 --create 时执行 on_init，在 --benchmark 时重新加载存档并继续跑 tick。
  模块级 local 不跨存档，所以"攻击集结"场景的状态全部放 storage.attack。

  断言方式：
    失败 = error()（进程退出码非 0，tools/test-integration.ps1 会捕获）
    成功 = 打印 "CROT-TEST PASS"
]]

local function check(condition, message)
  if not condition then
    error("[CROT-TEST FAIL] " .. message)
  end
end

local surface, force

local function land_position(name, near, radius)
  local r = radius or 200
  while r <= 600 do
    local position = surface.find_non_colliding_position(name, near, r, 1)
    if position then return position end
    r = r + 40
  end
  return nil
end

script.on_init(function()
  surface = game.surfaces[1]
  force = game.forces.player
  -- 测试需要足够大的数量池
  force.maximum_following_robot_count = 500

  local spawned = {}
  for _, model in ipairs({ "defender", "sentry", "destroyer" }) do
    local name = model .. "-unit"
    local position = land_position(name, { 0, 0 })
    check(position ~= nil, "cannot find spawn position for " .. name)
    local unit_number = remote.call("crot", "spawn", model, "mk1", position, 0)
    check(unit_number ~= nil, "spawn returned nil for " .. name)
    check(remote.call("crot", "entity_name", unit_number) == name, "entity name mismatch for " .. name)
    spawned[#spawned + 1] = unit_number
  end

  -- 无人机可点击（on_gui_opened 会关掉原版蜘蛛 GUI，改成只读面板），并带有隐藏弹药
  local EXPECT_AMMO = {
    defender  = { "mg" },
    sentry    = { "mg", "laser" },
    destroyer = { "mg", "laser", "arc" },
  }
  for index, model in ipairs({ "defender", "sentry", "destroyer" }) do
    local state = remote.call("crot", "drone_state", spawned[index])
    check(state ~= nil, "drone_state missing for " .. model)
    check(state.operable == true, model .. " should be clickable (operable = true)")
    for _, weapon in ipairs(EXPECT_AMMO[model]) do
      local ammo = "drone-ammo-" .. weapon .. "-mk1"
      check((state.ammo[ammo] or 0) >= 1, model .. " is missing " .. ammo)
    end
  end

  -- 换装：mk1 -> mk2，应保留血量比例
  local first = spawned[1]
  local swapped = remote.call("crot", "swap", first, "mk2")
  check(type(swapped) == "number", "swap mk1->mk2 failed (expected new unit_number)")
  check(remote.call("crot", "entity_name", swapped) == "defender-unit-mk2", "swapped entity name wrong")
  check(remote.call("crot", "entity_name", first) == nil, "old unit_number should be gone after swap")
  spawned[1] = swapped  -- 换装后编号变了，后续用新编号

  -- 换装后弹药也应换成 mk2
  local swapped_state = remote.call("crot", "drone_state", swapped)
  check((swapped_state.ammo["drone-ammo-mg-mk2"] or 0) >= 1, "swap did not install mk2 ammo")
  check((swapped_state.ammo["drone-ammo-mg-mk1"] or 0) == 0, "swap left mk1 ammo behind")

  -- 四种模式都能设置（不崩即合格）
  for i, mode in ipairs({ "follow", "defend", "attack", "patrol" }) do
    local unit_number = spawned[((i - 1) % #spawned) + 1]
    check(remote.call("crot", "set_mode", unit_number, mode, 10, 10) == true, "set_mode failed: " .. mode)
  end

  -- 走真实"投掷落地"路径（projectile create-entity -> on_trigger_created_entity）
  local trigger_position = land_position("sentry-unit", { -30, 0 })
  local trigger_unit = remote.call("crot", "spawn_via_trigger", "sentry", "mk1", trigger_position)
  check(trigger_unit ~= nil, "trigger path did not register the drone")

  -- 港口
  local port_position = land_position("crot-drone-port", { 30, 0 })
  check(port_position ~= nil, "cannot find port position")
  local port = remote.call("crot", "create_port", port_position)
  check(port ~= nil, "create_port returned nil")
  check(remote.call("crot", "port_insert", port, "defender-unit-capsule", 5), "port insert failed")
  check(remote.call("crot", "port_insert", port, "sentry-unit-capsule", 3), "port insert failed")

  local baseline = remote.call("crot", "state")
  check(baseline.drones == 4, "expected 4 drones (3 capsule + 1 trigger), got " .. tostring(baseline.drones))
  check(baseline.ports == 1, "expected 1 port, got " .. tostring(baseline.ports))

  -- 巡逻航点场景：两个相邻航点，验证"到达 -> 等待 -> 下一个"
  do
    local spawn_position = land_position("defender-unit", { 250, 0 }, 40)
    check(spawn_position ~= nil, "patrol test spawn position missing")
    local unit_number = remote.call("crot", "spawn", "defender", "mk1", spawn_position, 0)
    check(unit_number ~= nil, "patrol test drone missing")
    local p1 = { x = spawn_position.x + 8, y = spawn_position.y }
    local p2 = { x = spawn_position.x + 8, y = spawn_position.y + 8 }
    check(remote.call("crot", "set_mode", unit_number, "patrol", p1.x, p1.y) == true,
      "patrol waypoint 1 failed")
    check(remote.call("crot", "set_mode", unit_number, "patrol", p2.x, p2.y) == true,
      "patrol waypoint 2 failed")
    check(remote.call("crot", "set_patrol_active", unit_number, true) == true,
      "starting patrol failed")
    storage.patrol_test = { drone = unit_number, p1 = p1, p2 = p2 }
  end

  -- 巡逻测试机也算进后续攻击场景的基线
  baseline = remote.call("crot", "state")

  -- ============================================================
  -- 攻击集结场景：
  --   1 架先就位（不允许出击）-> 再补 4 架 -> 5 架集齐后出击 -> 目标掉血
  -- ============================================================
  local turret_position = land_position("gun-turret", { -120, 80 }, 60)
  check(turret_position ~= nil, "cannot find a position for the test target")
  local turret = surface.create_entity({
    name = "gun-turret",
    position = turret_position,
    force = "enemy",
  })
  check(turret and turret.valid, "cannot create the test target")

  local registered = remote.call("crot", "scan_targets", turret_position.x, turret_position.y, 8)
  check(registered >= 1, "test target was not registered as a known enemy")

  local rally = { x = turret_position.x + 40, y = turret_position.y }
  local leader = remote.call("crot", "spawn", "sentry", "mk1", rally, 0)
  check(leader ~= nil, "spawn attack leader failed")
  check(remote.call("crot", "set_mode", leader, "attack", rally.x, rally.y) == true,
    "setting the leader to attack failed")

  local followers = {}
  for i = 1, 4 do
    local unit_number = remote.call("crot", "spawn", "sentry", "mk1",
      { x = rally.x + i, y = rally.y }, 0)
    check(unit_number ~= nil, "spawn follower failed")
    followers[#followers + 1] = unit_number
  end

  storage.attack = {
    stage = "gather",
    rally = rally,
    turret = turret,
    leader = leader,
    followers = followers,
    all = { leader, followers[1], followers[2], followers[3], followers[4] },
    probe_tick = nil,
  }

  local after_spawn = remote.call("crot", "state")
  check(after_spawn.drones == baseline.drones + 5,
    "attack scenario drones not registered (" .. tostring(after_spawn.drones) .. ")")

  -- 武器效果伤害与"本地扫描"：把靶子放到离组焦点很远的地方（300,300），
  -- 组级敌人缓存扫不到它，只能靠 weapons.lua 的无人机自身范围扫描才能开火。
  do
    local target_position = land_position("gun-turret", { 300, 300 }, 40)
    check(target_position ~= nil, "weapon test target position missing")
    local target = surface.create_entity({
      name = "gun-turret", position = target_position, force = "enemy",
    })
    check(target and target.valid, "weapon test target missing")
    local position = { x = target_position.x + 10, y = target_position.y }
    local unit_number = remote.call("crot", "spawn", "defender", "mk3", position, 0)
    check(unit_number ~= nil, "weapon test drone missing")
    remote.call("crot", "set_mode", unit_number, "defend", position.x, position.y)
    storage.weapon_test = { target = target, drone = unit_number }
  end

  -- 防御者随机机动场景：目标在 10 格内，攻击等待 10 秒后应开始 5~15 格随机移动
  do
    local origin = land_position("defender-unit", { 400, 0 }, 40)
    check(origin ~= nil, "defender test spawn missing")
    local target = surface.create_entity({
      name = "gun-turret",
      position = { x = origin.x, y = origin.y + 10 },
      force = "enemy",
    })
    check(target and target.valid, "defender test target missing")
    local unit_number = remote.call("crot", "spawn", "defender", "mk1", origin, 0)
    check(unit_number ~= nil, "defender test drone missing")
    check(remote.call("crot", "set_mode", unit_number, "attack", origin.x, origin.y) == true,
      "defender test attack mode failed")
    storage.defender_test = { origin = origin, drone = unit_number, target = target }
  end

  -- 品质：无人机实体的品质应同步到自动注入的隐藏弹药
  do
    local position = land_position("defender-unit", { 0, -40 }, 30)
    check(position ~= nil, "quality test spawn position missing")
    local unit_number = remote.call("crot", "spawn", "defender", "mk2", position, 0, "rare")
    check(unit_number ~= nil, "quality test drone missing")
    local state = remote.call("crot", "drone_state", unit_number)
    check(state and state.quality == "rare", "quality test drone is not rare")
    check(state.ammo_quality["drone-ammo-mg-mk2"] == "rare",
      "auto-inserted ammo did not inherit the drone quality")
  end

  -- 非攻击模式的交战：防御模式在敌进入武器射程后也应随机机动
  do
    local origin = land_position("defender-unit", { 450, 0 }, 40)
    check(origin ~= nil, "defend combat spawn missing")
    local target = surface.create_entity({
      name = "gun-turret",
      position = { x = origin.x, y = origin.y + 10 },
      force = "enemy",
    })
    check(target and target.valid, "defend combat target missing")
    local unit_number = remote.call("crot", "spawn", "defender", "mk1", origin, 0)
    check(unit_number ~= nil, "defend combat drone missing")
    check(remote.call("crot", "set_mode", unit_number, "defend", origin.x, origin.y) == true,
      "defend combat mode failed")
    storage.defend_combat = { origin = origin, drone = unit_number, target = target }
  end

  log("[CROT-TEST] on_init ok: drones=4 ports=1, swap+modes ok, attack scenario ready")
end)

-- 攻击集结状态机 + 武器靶子回血。
-- on_nth_tick 同一个 tick 只能注册一个处理器，所以靶子回血必须并进这个 10 tick 处理器。
script.on_nth_tick(10, function()
  local attack = storage.attack
  if not attack or game.tick == 0 then return end

  local tick = game.tick

  -- 武器测试靶子：记录单次齐射伤害并回满，避免 300 tick 内被打死
  local weapon_test = storage.weapon_test
  if weapon_test and weapon_test.target and weapon_test.target.valid then
    local missing = weapon_test.target.max_health - weapon_test.target.health
    if missing > (weapon_test.max_damage or 0) then weapon_test.max_damage = missing end
    weapon_test.target.health = weapon_test.target.max_health
  end

  -- 防御者随机机动靶子：保持存活，观察移动
  local defender_test = storage.defender_test
  if defender_test and defender_test.target and defender_test.target.valid then
    defender_test.target.health = defender_test.target.max_health
    local state = remote.call("crot", "drone_state", defender_test.drone)
    if state then
      local dx = state.position.x - defender_test.origin.x
      local dy = state.position.y - defender_test.origin.y
      local moved = math.sqrt(dx * dx + dy * dy)
      if moved > (defender_test.max_moved or 0) then
        defender_test.max_moved = moved
      end
    end
  end

  local defend_combat = storage.defend_combat
  if defend_combat and defend_combat.target and defend_combat.target.valid then
    defend_combat.target.health = defend_combat.target.max_health
    local state = remote.call("crot", "drone_state", defend_combat.drone)
    if state then
      local dx = state.position.x - defend_combat.origin.x
      local dy = state.position.y - defend_combat.origin.y
      local moved = math.sqrt(dx * dx + dy * dy)
      if moved > (defend_combat.max_moved or 0) then
        defend_combat.max_moved = moved
      end
    end
  end

  if attack.stage == "gather" then
    local state = remote.call("crot", "drone_state", attack.leader)
    check(state ~= nil, "leader state missing")
    check(state.mode == "attack", "leader lost attack mode")
    check(state.combat_target == nil, "leader advanced before the squad assembled")
    check(state.destination == nil, "leader left the rally before the squad assembled")
    check(state.gather == 5, "gather count from settings should be 5, got " .. tostring(state.gather))

    if tick >= 100 then
      for _, unit_number in ipairs(attack.followers) do
        check(remote.call("crot", "set_mode", unit_number, "attack",
          attack.rally.x, attack.rally.y) == true, "set_mode attack failed for a follower")
      end
      attack.stage = "wait_move"
      log("[CROT-TEST] attack: 4 more drones ordered in at tick " .. tick)
    end

  elseif attack.stage == "wait_move" then
    local moving = 0
    for _, unit_number in ipairs(attack.all) do
      local state = remote.call("crot", "drone_state", unit_number)
      if state and state.combat_target ~= nil then moving = moving + 1 end
    end

    if moving == #attack.all then
      attack.stage = "wait_damage"
      attack.probe_tick = tick
      log(string.format("[CROT-TEST] attack: %d/%d advancing at tick %d",
        moving, #attack.all, tick))
    elseif tick > 300 then
      error(string.format("[CROT-TEST FAIL] drones never advanced after gathering (%d/%d moving)",
        moving, #attack.all))
    end

  elseif attack.stage == "wait_damage" then
    local turret = attack.turret

    -- 保持靶子存活，专门观察"盘旋"（否则 5 架无人机几轮就打死了）
    if turret.valid then
      if turret.health < turret.max_health then attack.damaged = true end
      turret.health = turret.max_health
    end

    -- 采样队长位置：在环上（6~18 格）且相邻采样有明显位移，计一次盘旋
    local state = remote.call("crot", "drone_state", attack.leader)
    if state and turret.valid then
      local dx = state.position.x - turret.position.x
      local dy = state.position.y - turret.position.y
      local d = math.sqrt(dx * dx + dy * dy)
      if d >= 6 and d <= 18 then
        if attack.last_sample then
          local mx = state.position.x - attack.last_sample.x
          local my = state.position.y - attack.last_sample.y
          if math.sqrt(mx * mx + my * my) > 0.5 then
            attack.orbit_steps = (attack.orbit_steps or 0) + 1
          end
        end
        attack.last_sample = { x = state.position.x, y = state.position.y }
      end
    end

    local orbit_steps = attack.orbit_steps or 0
    if (attack.damaged or not turret.valid) and orbit_steps >= 2 then
      attack.stage = "done"
      log(string.format("[CROT-TEST] attack: target hit + orbit confirmed at tick %d (%d moves)",
        tick, orbit_steps))
      log("[CROT-TEST] CROT-TEST PASS")
    elseif tick - attack.probe_tick >= 900 then
      error(string.format("[CROT-TEST FAIL] no damage/orbit (damaged=%s, orbit_steps=%d)",
        tostring(attack.damaged or false), orbit_steps))
    end
  end
end)

-- 港口 / 武器伤害断言（on_nth_tick(300) 也会在 tick 0 触发，跳过 0）
script.on_nth_tick(300, function()
  if game.tick == 0 then return end

  local baseline = remote.call("crot", "state")
  check(baseline.drones >= 4, "port did not deploy any drone (drones=" .. tostring(baseline.drones) .. ")")
  check(baseline.deployed >= 4, "capacity counter mismatch (deployed=" .. tostring(baseline.deployed) .. ")")

  log(string.format("[CROT-TEST] after %d ticks: drones=%d ports=%d deployed=%d/%d",
    game.tick, baseline.drones, baseline.ports, baseline.deployed, baseline.limit))

  -- 巡逻航点：300 tick 时应在第 1 个航点等待；600 tick 时应已切到第 2 个航点
  local patrol_test = storage.patrol_test
  local patrol_state = patrol_test and remote.call("crot", "drone_state", patrol_test.drone)
  if patrol_state then
    local target_point = (game.tick >= 600) and patrol_test.p2 or patrol_test.p1
    local dx = patrol_state.position.x - target_point.x
    local dy = patrol_state.position.y - target_point.y
    local distance = math.sqrt(dx * dx + dy * dy)

    check(distance <= 4,
      string.format("patrol drone is %.1f tiles from its target waypoint", distance))
    if game.tick == 600 then
      check(patrol_state.waypoint_index == 2,
        "patrol did not advance to waypoint 2 (index=" .. tostring(patrol_state.waypoint_index) .. ")")
    elseif game.tick == 300 then
      check(patrol_state.arrived_tick ~= nil, "patrol did not arrive at waypoint 1")
    end
  end

  -- 防御者随机机动：900 tick 时应已进入攻击并离开起始点 ≥5 格
  local defender_test = storage.defender_test
  local defender_state = defender_test and remote.call("crot", "drone_state", defender_test.drone)
  if defender_state and game.tick >= 600 then
    check(defender_state.combat_target ~= nil, "defender did not acquire a target")
    check((defender_test.max_moved or 0) >= 5,
      string.format("defender random movement too small (max %.1f tiles)",
        defender_test.max_moved or 0))
    log(string.format("[CROT-TEST] defender random movement: %.1f tiles",
      defender_test.max_moved or 0))
  end

  local defend_combat = storage.defend_combat
  local defend_state = defend_combat and remote.call("crot", "drone_state", defend_combat.drone)
  if defend_state and game.tick >= 900 then
    check((defend_combat.max_moved or 0) >= 5,
      string.format("defend-mode combat movement too small (max %.1f tiles)",
        defend_combat.max_moved or 0))
    log(string.format("[CROT-TEST] defend-mode combat movement: %.1f tiles",
      defend_combat.max_moved or 0))
  end

  -- 武器效果伤害：mk3 机枪每次 18 点（旧的 gun + 原版弹夹方案只有 8 点）
  local weapon_test = storage.weapon_test
  if weapon_test and weapon_test.target and weapon_test.target.valid then
    check((weapon_test.max_damage or 0) >= 18,
      string.format("weapon effect damage too low: max volley damage %.1f (expected >= 18)",
        weapon_test.max_damage or 0))
    log(string.format("[CROT-TEST] weapon test: max volley damage %.1f", weapon_test.max_damage or 0))

    -- 隐藏弹药必须"不消耗"：打了几轮后仍然在弹匣里
    local weapon_state = remote.call("crot", "drone_state", weapon_test.drone)
    if weapon_state then
      check((weapon_state.ammo["drone-ammo-mg-mk3"] or 0) >= 1,
        "hidden ammo was consumed (ammo_consumption_modifier should be 0)")
    end
  else
    error("[CROT-TEST FAIL] weapon test target is gone")
  end
end)
