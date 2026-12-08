--[[
  Combat Robot Legion 集成测试（独立测试 mod，通过 remote interface 驱动被测模组）。

  覆盖：
    - 原型：height=0.02 / 机体自碰撞层 / 港口 6 格普通库存
    - 生成 / 换装 / 弹药 / 品质
    - 攻击：集结 -> 共享 sortie -> 最近建筑 -> 击杀后切下一个 -> 全部清除后回右键点
    - 防御：范围内敌人 -> 接近/交战 -> 击杀后回守卫点
    - 移动：到达后自动转防御
    - 巡逻：模式/航点设置
    - 弹药：死亡后不生成 item-on-ground；chest/地面清扫
    - 港口：6 格容器 + 非胶囊物品被清出 + 品质部署 + 半径召回

  状态全部放 storage（--create 与 --benchmark 是两次执行）。
  失败 = error()（退出码非 0）；成功 = 打印 "CROT-TEST PASS"。
]]

local function check(condition, message)
  if not condition then
    error("[CROT-TEST FAIL] " .. message)
  end
end

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local surface

local function land_position(name, near, radius)
  local r = radius or 200
  while r <= 900 do
    local position = surface.find_non_colliding_position(name, near, r, 1)
    if position then return position end
    r = r + 40
  end
  return nil
end

local function create_turret(position, name)
  local turret = surface.create_entity({
    name = name or "gun-turret",
    position = position,
    force = "enemy",
  })
  check(turret and turret.valid, "cannot create enemy turret")
  return turret
end

local function ammo_state(unit_number)
  return remote.call("crot", "drone_state", unit_number)
end

local function find_ground_ammo(position, radius)
  local entities = surface.find_entities_filtered({
    area = {
      { position.x - radius, position.y - radius },
      { position.x + radius, position.y + radius },
    },
    type = "item-on-ground",
  })
  local found = {}
  for _, entity in ipairs(entities) do
    local stack = entity.stack
    if stack and stack.valid_for_read and stack.name:find("^drone%-ammo%-") then
      found[#found + 1] = entity
    end
  end
  return found
end

script.on_init(function()
  surface = game.surfaces[1]
  local force = game.forces.player

  -- 跟随上限：默认 follow 的新机超过 maximum_following_robot_count 时就地防御。
  force.maximum_following_robot_count = 2
  local cap_units = {}
  for i = 1, 3 do
    local pos = land_position("defender-unit", { x = 1500 + i, y = 1500 })
    local unit = remote.call("crot", "spawn", "defender", "mk1", pos, 1)
    check(unit ~= nil, "follow-cap spawn failed")
    cap_units[#cap_units + 1] = unit
  end
  local follow_count, defend_count = 0, 0
  for _, unit in ipairs(cap_units) do
    local state = ammo_state(unit)
    if state.mode == "follow" then follow_count = follow_count + 1 end
    if state.mode == "defend" then defend_count = defend_count + 1 end
  end
  check(follow_count == 2 and defend_count == 1,
    "follow cap failed: follow=" .. follow_count .. " defend=" .. defend_count)
  force.maximum_following_robot_count = 2000

  -- ============================================================
  -- 1. 原型断言
  -- ============================================================
  local defender = prototypes.entity["defender-unit"]
  check(defender ~= nil, "missing defender-unit prototype")
  -- 不能是严格的 0：单腿 IK 在髋/膝/脚共面时会算 NaN，2.1 渲染线程会崩。
  check(defender.height > 0 and defender.height <= 0.1,
    "drone height should be a tiny positive value, got " .. tostring(defender.height))
  -- allow_remote_driving 不在 LuaEntityPrototype 的可读字段里；由 data 阶段和
  -- 运行期 guard_remote_selection 双重保证。
  check(defender.collision_mask_collides_with_self == true,
    "drone collision_mask_collides_with_itself should be true (not_colliding_with_itself = false)")
  check(defender.collision_mask and defender.collision_mask.layers
    and defender.collision_mask.layers.crot_drone == true,
    "drone collision mask should contain crot_drone")
  check(prototypes.collision_layer["crot_drone"] ~= nil, "missing crot_drone collision layer")

  -- spider-leg 的 knee_height / part_length 不在 LuaEntityPrototype 的
  -- 可读字段里；这里只保证原型存在，几何值由 data 阶段和实机渲染验证。
  check(prototypes.entity["drone-leg"] ~= nil, "missing drone-leg prototype")

  local port_proto = prototypes.entity["crot-drone-port"]
  check(port_proto ~= nil, "missing crot-drone-port prototype")
  check(port_proto.inventory_type == "normal",
    "drone port inventory_type should be normal (6-slot container)")
  -- picture/layers 也不在 LuaEntityPrototype 的运行时字段里；尺寸由
  -- tools/check-assets.ps1 和 data 阶段负责，集成测试只验证库存契约。

  -- ============================================================
  -- 2. 生成 / 换装 / 品质
  -- ============================================================
  local spawned = {}
  for _, model in ipairs({ "defender", "sentry", "destroyer" }) do
    local position = land_position(model .. "-unit", { 0, 0 })
    check(position ~= nil, "cannot find spawn position for " .. model)
    local unit_number = remote.call("crot", "spawn", model, "mk1", position, 0)
    check(unit_number ~= nil, "spawn returned nil for " .. model)
    spawned[#spawned + 1] = unit_number
  end

  local EXPECT_AMMO = {
    defender  = { "mg" },
    sentry    = { "mg", "laser" },
    destroyer = { "mg", "laser", "arc" },
  }
  for index, model in ipairs({ "defender", "sentry", "destroyer" }) do
    local state = ammo_state(spawned[index])
    check(state ~= nil, "drone_state missing for " .. model)
    for _, weapon in ipairs(EXPECT_AMMO[model]) do
      check((state.ammo["drone-ammo-" .. weapon .. "-mk1"] or 0) >= 1,
        model .. " is missing drone-ammo-" .. weapon .. "-mk1")
    end
  end

  local first = spawned[1]
  local swapped = remote.call("crot", "swap", first, "mk2")
  check(type(swapped) == "number", "swap mk1->mk2 failed")
  check(remote.call("crot", "entity_name", swapped) == "defender-unit-mk2", "swapped entity name wrong")
  check(remote.call("crot", "entity_name", first) == nil, "old unit_number should be gone after swap")
  check((ammo_state(swapped).ammo["drone-ammo-mg-mk2"] or 0) >= 1, "swap did not install mk2 ammo")

  -- 品质跟随隐藏弹药
  do
    local position = land_position("defender-unit", { 0, -40 }, 30)
    local unit_number = remote.call("crot", "spawn", "defender", "mk2", position, 0, "rare")
    local state = ammo_state(unit_number)
    check(state and state.quality == "rare", "quality test drone is not rare")
    check(state.ammo_quality["drone-ammo-mg-mk2"] == "rare", "ammo did not inherit drone quality")
  end

  -- ============================================================
  -- 3. 攻击：集结 -> 最近目标 -> 下一个 -> 回右键点
  -- ============================================================
  local attack_base = { x = -400, y = -250 }
  local rally = land_position("sentry-unit", attack_base)
  check(rally ~= nil, "cannot find attack rally")
  local turret_a_pos = land_position("gun-turret", { x = rally.x + 40, y = rally.y }, 60)
  local turret_b_pos = land_position("small-worm-turret", { x = rally.x + 50, y = rally.y + 20 }, 60)
  check(turret_a_pos and turret_b_pos, "cannot find attack turret positions")
  local turret_a = create_turret(turret_a_pos)
  -- 第二个目标用原版 worm（type="turret"），专门覆盖攻击标记对普通 turret 的扫描。
  local turret_b = create_turret(turret_b_pos, "small-worm-turret")
  -- land_position 可能把两个炮台放到与请求点不同的位置；按实际距离确定"最近/次近"
  if distance(rally, turret_b.position) < distance(rally, turret_a.position) then
    turret_a, turret_b = turret_b, turret_a
  end
  log(string.format("[CROT-TEST] attack rally=(%.1f,%.1f) A=(%.1f,%.1f) d=%.1f B=(%.1f,%.1f) d=%.1f",
    rally.x, rally.y,
    turret_a.position.x, turret_a.position.y, distance(rally, turret_a.position),
    turret_b.position.x, turret_b.position.y, distance(rally, turret_b.position)))

  local attack_units = {}
  for i = 1, 5 do
    local position = land_position("sentry-unit", { x = rally.x + i * 0.5, y = rally.y }, 20)
    local unit_number = remote.call("crot", "spawn", "sentry", "mk1", position, 0)
    check(unit_number ~= nil, "attack drone spawn failed")
    attack_units[#attack_units + 1] = unit_number
  end
  local sortie_id = remote.call("crot", "set_attack", attack_units, rally.x, rally.y)
  check(sortie_id ~= nil, "set_attack returned nil")

  storage.attack = {
    rally = rally,
    units = attack_units,
    turret_a = turret_a,
    turret_b = turret_b,
    stage = "gather",
    sortie_id = sortie_id,
  }

  -- ============================================================
  -- 4. 防御：范围内敌人 -> 接近 -> 击杀后回守卫点
  -- ============================================================
  local defend_base = { x = 400, y = -250 }
  local defend_turret_pos = land_position("gun-turret", defend_base)
  check(defend_turret_pos ~= nil, "cannot find defend turret position")
  local defend_turret = create_turret(defend_turret_pos)
  local defend_pos = land_position("defender-unit",
    { x = defend_turret.position.x + 20, y = defend_turret.position.y }, 40)
  check(defend_pos ~= nil, "cannot find defend position")
  local defend_unit = remote.call("crot", "spawn", "defender", "mk1", defend_pos, 0)
  check(remote.call("crot", "set_mode", defend_unit, "defend", defend_pos.x, defend_pos.y) == true,
    "setting defend mode failed")
  log(string.format("[CROT-TEST] defend anchor=(%.1f,%.1f) turret=(%.1f,%.1f) d=%.1f",
    defend_pos.x, defend_pos.y,
    defend_turret.position.x, defend_turret.position.y, distance(defend_pos, defend_turret.position)))
  storage.defend = {
    anchor = defend_pos,
    unit = defend_unit,
    turret = defend_turret,
    stage = "wait_target",
  }

  -- ============================================================
  -- 5. 移动：到达后自动转防御
  -- ============================================================
  local move_base = { x = -400, y = 300 }
  local move_pos = land_position("defender-unit", move_base)
  local move_target = land_position("defender-unit", { x = move_pos.x + 35, y = move_pos.y }, 40)
  check(move_pos and move_target, "cannot find move positions")
  local move_unit = remote.call("crot", "spawn", "defender", "mk1", move_pos, 0)
  check(remote.call("crot", "set_mode", move_unit, "move", move_target.x, move_target.y) == true,
    "setting move mode failed")
  storage.move = { unit = move_unit, target = move_target }

  -- ============================================================
  -- 6. 巡逻：航点设置（不要求精确走位，细节进游戏确认）
  -- ============================================================
  local patrol_base = { x = 400, y = 300 }
  local patrol_pos = land_position("defender-unit", patrol_base)
  local patrol_unit = remote.call("crot", "spawn", "defender", "mk1", patrol_pos, 0)
  check(remote.call("crot", "set_mode", patrol_unit, "patrol", patrol_pos.x + 8, patrol_pos.y) == true,
    "patrol waypoint 1 failed")
  check(remote.call("crot", "set_mode", patrol_unit, "patrol", patrol_pos.x + 8, patrol_pos.y + 8) == true,
    "patrol waypoint 2 failed")
  check(remote.call("crot", "set_patrol_active", patrol_unit, true) == true, "starting patrol failed")
  storage.patrol = { unit = patrol_unit }

  -- ============================================================
  -- 7. 弹药：死亡不生成 ground ammo；chest/地面可清扫
  -- ============================================================
  local ammo_base = { x = 0, y = 500 }
  local ammo_pos = land_position("defender-unit", ammo_base)
  local ammo_unit = remote.call("crot", "spawn", "defender", "mk1", ammo_pos, 0)
  local ammo_entity = remote.call("crot", "entity", ammo_unit)
  check(ammo_entity ~= nil, "ammo test drone missing")

  local chest_pos = land_position("wooden-chest", { x = ammo_pos.x + 12, y = ammo_pos.y }, 20)
  local chest = surface.create_entity({ name = "wooden-chest", position = chest_pos, force = "player" })
  local chest_inv = chest.get_inventory(defines.inventory.chest)
  chest_inv.insert({ name = "drone-ammo-mg-mk1", count = 1 })

  storage.ammo = {
    unit = ammo_unit,
    entity = ammo_entity,
    position = ammo_pos,
    chest = chest,
    ground_position = { x = ammo_pos.x + 20, y = ammo_pos.y },
    killed = false,
  }

  -- ============================================================
  -- 8. 港口：过滤库存
  -- ============================================================
  local port_pos = land_position("crot-drone-port", { x = 700, y = 0 })
  check(port_pos ~= nil, "cannot find port position")
  local port = remote.call("crot", "create_port", port_pos)
  check(port ~= nil, "create_port returned nil")
  check(remote.call("crot", "port_insert", port, "defender-unit-capsule", 3), "port insert failed")
  check(remote.call("crot", "port_insert", port, "sentry-unit-capsule", 2), "port insert failed")

  local quality_pos = land_position("crot-drone-port", { x = 720, y = 90 })
  check(quality_pos ~= nil, "cannot find quality port position")
  local quality_port = remote.call("crot", "create_port", quality_pos)
  check(quality_port ~= nil, "quality create_port returned nil")
  check(remote.call("crot", "port_insert", quality_port, "sentry-unit-capsule", 1, "rare"),
    "quality port insert failed")
  check(remote.call("crot", "port_deploy_once", quality_port), "quality port deploy_once failed")

  storage.port = {
    unit = port,
    stage = "check_container",
    quality = {
      unit = quality_port,
      stage = "wait_hatch",
      drone = nil,
    },
  }

  log("[CROT-TEST] on_init ok: attack/defend/move/patrol/ammo/port scenarios ready")
end)

script.on_nth_tick(10, function()
  if game.tick == 0 then return end
  -- on_init 的模块级 local 不跨存档（--create 与 --benchmark 是两次执行）
  surface = surface or game.surfaces[1]
  local tick = game.tick

  -- ============================================================
  -- 攻击
  -- ============================================================
  local attack = storage.attack
  if attack then
    local info = remote.call("crot", "sortie_info", attack.units[1])
    local leader_state = ammo_state(attack.units[1])

    if attack.stage == "gather" then
      check(leader_state ~= nil, "attack leader state missing")
      check(leader_state.mode == "attack", "leader lost attack mode")
      if info and info.started then
        if info.current_id ~= attack.turret_a.unit_number then
          error(string.format(
            "[CROT-TEST FAIL] first attack target wrong: current=%s A=%s B=%s total=%s",
            tostring(info.current_id), tostring(attack.turret_a.unit_number),
            tostring(attack.turret_b.unit_number), tostring(info.total)))
        end
        attack.stage = "kill_a"
        log(string.format("[CROT-TEST] attack gathered at tick %d, target A", tick))
      elseif tick > 320 then
        error("[CROT-TEST FAIL] attack squad never gathered/started")
      end

    elseif attack.stage == "kill_a" then
      attack.turret_a.destroy()
      attack.stage = "wait_b"
      log(string.format("[CROT-TEST] turret A destroyed at tick %d", tick))

    elseif attack.stage == "wait_b" then
      if info and info.current_id == attack.turret_b.unit_number then
        attack.stage = "kill_b"
        log(string.format("[CROT-TEST] switched to turret B at tick %d", tick))
      elseif tick > 600 then
        error("[CROT-TEST FAIL] did not switch to the second marked turret")
      end

    elseif attack.stage == "kill_b" then
      attack.turret_b.destroy()
      attack.stage = "wait_done"
      log(string.format("[CROT-TEST] turret B destroyed at tick %d", tick))

    elseif attack.stage == "wait_done" then
      local done = true
      for _, unit_number in ipairs(attack.units) do
        local state = ammo_state(unit_number)
        if not (state and state.attack_done) then done = false end
      end
      if done then attack.stage = "return" end
      if tick > 800 and not done then
        error("[CROT-TEST FAIL] attack drones did not mark task done")
      end

    elseif attack.stage == "return" then
      local max_distance = 0
      for _, unit_number in ipairs(attack.units) do
        local state = ammo_state(unit_number)
        if state then
          max_distance = math.max(max_distance, distance(state.position, attack.rally))
        end
      end
      if max_distance < 12 then
        attack.stage = "done"
        log(string.format("[CROT-TEST] attack squad returned to rally at tick %d", tick))
      elseif tick > 1120 then
        error(string.format("[CROT-TEST FAIL] attack drones did not return (max %.1f)", max_distance))
      end
    end
  end

  -- ============================================================
  -- 防御
  -- ============================================================
  local defend = storage.defend
  if defend then
    local state = ammo_state(defend.unit)
    if defend.stage == "wait_target" then
      if state and state.combat_target_id == defend.turret.unit_number then
        defend.stage = "kill"
        log(string.format("[CROT-TEST] defend engaged turret at tick %d", tick))
      elseif tick == 100 or tick == 200 then
        log(string.format(
          "[CROT-TEST] defend wait: mode=%s pos=(%.1f,%.1f) target=%s turret=%s valid=%s",
          tostring(state and state.mode),
          state and state.position.x or 0, state and state.position.y or 0,
          tostring(state and state.combat_target_id), tostring(defend.turret.unit_number),
          tostring(defend.turret.valid)))
      elseif tick > 300 then
        error("[CROT-TEST FAIL] defend drone did not acquire intruder in its zone")
      end
    elseif defend.stage == "kill" then
      defend.turret.destroy()
      defend.stage = "wait_return"
      log(string.format("[CROT-TEST] defend turret destroyed at tick %d", tick))
    elseif defend.stage == "wait_return" then
      if state and state.combat_target == nil and distance(state.position, defend.anchor) < 10 then
        defend.stage = "done"
        log(string.format("[CROT-TEST] defend drone returned at tick %d", tick))
      elseif tick > 800 then
        error("[CROT-TEST FAIL] defend drone did not return to its anchor")
      end
    end
  end

  -- ============================================================
  -- 移动
  -- ============================================================
  local move = storage.move
  if move and move.stage ~= "done" then
    local state = ammo_state(move.unit)
    if state and state.mode == "defend" and distance(state.position, move.target) < 8 then
      move.stage = "done"
      log(string.format("[CROT-TEST] move arrived and switched to defend at tick %d", tick))
    elseif tick > 1000 then
      error("[CROT-TEST FAIL] move drone did not arrive/switch to defend")
    end
  end

  -- ============================================================
  -- 弹药
  -- ============================================================
  local ammo = storage.ammo
  if ammo then
    if not ammo.killed and tick >= 20 then
      ammo.entity.die()
      ammo.killed = true
      log(string.format("[CROT-TEST] ammo test drone killed at tick %d", tick))
    elseif ammo.killed and not ammo.checked and tick >= 60 then
      local found = find_ground_ammo(ammo.position, 10)
      check(#found == 0, "drone death leaked ammo onto the ground")
      ammo.checked = true
    end

    if not ammo.chest_checked and tick >= 40 then
      remote.call("crot", "clean_ammo", ammo.chest.position.x, ammo.chest.position.y, 12)
      local inv = ammo.chest.get_inventory(defines.inventory.chest)
      check(inv.get_item_count("drone-ammo-mg-mk1") == 0, "clean_ammo did not clear the chest")
      ammo.chest_checked = true
    end

    if not ammo.ground_created and tick >= 50 then
      surface.create_entity({
        name = "item-on-ground",
        position = ammo.ground_position,
        stack = { name = "drone-ammo-mg-mk1", count = 1 },
      })
      ammo.ground_created = true
    elseif ammo.ground_created and not ammo.ground_checked and tick >= 60 then
      remote.call("crot", "clean_ammo", ammo.ground_position.x, ammo.ground_position.y, 8)
      local found = find_ground_ammo(ammo.ground_position, 5)
      check(#found == 0, "clean_ammo did not remove ground ammo")
      ammo.ground_checked = true
    end
  end

  -- ============================================================
  -- 港口
  -- ============================================================
  local port_state = storage.port
  if port_state then
    if port_state.stage == "check_container" and tick >= 300 then
      local info = remote.call("crot", "port_inventory_info", port_state.unit)
      check(info ~= nil, "port inventory info missing")
      check(info.slot_count == 6, "port should have exactly 6 slots")
      check(not info.supports_filters, "port should be a plain 6-slot container")

      local entity = remote.call("crot", "port_entity", port_state.unit)
      local inv = entity.get_inventory(defines.inventory.chest)
      inv.insert({ name = "iron-plate", count = 5 })
      port_state.stage = "wait_clean"
      log(string.format("[CROT-TEST] port 6-slot container verified, inserted iron plate at tick %d", tick))

    elseif port_state.stage == "wait_clean" and tick >= 700 then
      local entity = remote.call("crot", "port_entity", port_state.unit)
      local inv = entity.get_inventory(defines.inventory.chest)
      check(inv.get_item_count("iron-plate") == 0, "port did not clean up non-capsule item")
      port_state.stage = "done"
      log(string.format("[CROT-TEST] port cleanup verified at tick %d", tick))
    end

    local quality = port_state.quality
    if quality then
      if quality.stage == "wait_hatch" and tick >= 10 then
        local state = remote.call("crot", "port_state", quality.unit)
        check(state ~= nil, "quality port state missing")
        check(state.launch_pending == 1,
          "port should hold the capsule until the hatch opens")
        check(state.deployed_count == 0,
          "port deployed a drone before the hatch animation opened")
        quality.stage = "wait_deploy"
        log(string.format("[CROT-TEST] port hatch delay verified at tick %d", tick))

      elseif quality.stage == "wait_deploy" and tick >= 330 then
        local state = remote.call("crot", "port_state", quality.unit)
        check(state ~= nil, "quality port state missing")
        if state.deployed_count >= 1 then
          local unit = state.deployed[1]
          quality.drone = unit
          local drone = ammo_state(unit)
          check(drone and drone.quality == "rare",
            "ported drone did not inherit capsule quality (got "
            .. tostring(drone and drone.quality) .. ")")
          local recalled, skipped = remote.call("crot", "port_recall", quality.unit)
          check(recalled == 1 and skipped == 0,
            "port recall expected 1/0, got " .. tostring(recalled) .. "/" .. tostring(skipped))
          quality.stage = "wait_recall"
          quality.recall_tick = tick
          log(string.format("[CROT-TEST] quality port deployed rare drone, recall started at tick %d", tick))
        elseif tick > 700 then
          error("[CROT-TEST FAIL] quality port never deployed a drone")
        end

      elseif quality.stage == "wait_recall" and tick >= (quality.recall_tick or 0) + 180 then
        local state = remote.call("crot", "port_state", quality.unit)
        check(state and state.deployed_count == 0, "port recall left drones deployed")
        check(remote.call("crot", "entity", quality.drone) == nil,
          "recalled drone entity still exists")

        local entity = remote.call("crot", "port_entity", quality.unit)
        local inv = entity.get_inventory(defines.inventory.chest)
        local returned = inv.get_item_count({
          name = "sentry-unit-capsule",
          quality = "rare",
        })
        check(returned >= 1, "recalled rare capsule was not returned to the port")
        quality.stage = "done"
        log(string.format("[CROT-TEST] quality port recall verified at tick %d", tick))
      end
    end
  end

  -- ============================================================
  -- 通关判定
  -- ============================================================
  if tick >= 1120 and not storage.reported_pass then
    check(attack and attack.stage == "done", "attack scenario not done")
    check(defend and defend.stage == "done", "defend scenario not done")
    check(move and move.stage == "done", "move scenario not done")
    check(ammo and ammo.checked and ammo.chest_checked and ammo.ground_checked, "ammo scenario not done")
    check(port_state and port_state.stage == "done", "port scenario not done")
    check(port_state and port_state.quality and port_state.quality.stage == "done",
      "port quality/recall scenario not done")

    local state = remote.call("crot", "state")
    check(state.drones >= 3, "drone count self-check failed")
    storage.reported_pass = true
    log("[CROT-TEST] CROT-TEST PASS")
  end
end)
