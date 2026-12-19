--[[
  Combat Robot Legion 集成测试（独立测试 mod，通过 remote interface 驱动被测模组）。

  覆盖：
    - 原型：height=0.02 / 机体自碰撞层 / 港口 6 格可过滤库存
    - 生成 / 换装 / 弹药 / 品质
    - 攻击：集结 -> 共享 sortie -> 最近建筑 -> 击杀后切下一个 -> 全部清除后回右键点
    - 防御：范围内敌人 -> 接近/交战 -> 击杀后回守卫点
    - 移动：到达后自动转防御
    - 巡逻：模式/航点设置
    - 弹药：死亡后不生成 item-on-ground；chest/地面清扫
    - 港口：6 格任意混放三种胶囊（>2 格同型）+ 非胶囊引擎拒绝 + 动态过滤器 +
      换装后本港统计/召回仍正确 + 品质部署 + 半径内多机全部召回 + 召回不留复制无人机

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

local CAPSULES = {
  ["defender-unit-capsule"] = true,
  ["sentry-unit-capsule"] = true,
  ["destroyer-unit-capsule"] = true,
}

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

  -- spider-leg 的 knee_height / part_length / 速度不在 LuaEntityPrototype 的
  -- 可读字段里；腿只保证存在。速度分档由隐藏贴纸的 vehicle_speed_modifier 实现，
  -- 实际速度由 tools/test-speed.ps1 逐 tick 测 LuaEntity.speed。
  local leg_proto = prototypes.entity["drone-leg"]
  check(leg_proto ~= nil, "missing drone-leg prototype")
  check(prototypes.entity["spidertron"] ~= nil, "missing vanilla spidertron prototype")

  -- 腿不能在地图/小地图上留下方块：否则每架无人机旁边都会有一个跟着走的
  -- 1×1 红方块（chart 默认敌方色 {1, 0.1, 0.1}），玩家会当成敌人。
  check(leg_proto.has_flag("not-on-map"), "drone-leg must have the not-on-map flag")
  local leg_map_color = leg_proto.map_color
  check(leg_map_color ~= nil, "drone-leg must define an explicit map_color")
  local leg_alpha = leg_map_color.a or leg_map_color[4] or 0
  check(leg_alpha <= 0.01, "drone-leg map_color must be transparent (alpha " .. tostring(leg_alpha) .. ")")

  local port_proto = prototypes.entity["crot-drone-port"]
  check(port_proto ~= nil, "missing crot-drone-port prototype")
  check(port_proto.inventory_type == "with_filters_and_bar",
    "drone port inventory_type should be filterable (with_filters_and_bar)")
  -- picture/layers 也不在 LuaEntityPrototype 的运行时字段里；尺寸由
  -- tools/check-assets.ps1 和 data 阶段负责，集成测试只验证库存契约。

  -- 部署上限：原版 defender 提供基础 +15，follower-robot-count-1..4 依次
  -- +25 / +30 / +50 / +80，5 级起每级 +100。每条科技还要附加显示用 nothing 效果，
  -- 文字包含 本级加成 [研究前累计 → 研究后累计]。
  local DEPLOY_FINITE = "modifier-description.crot-drone-deploy-capacity"
  local DEPLOY_INFINITE = "modifier-description.crot-drone-deploy-capacity-infinite"
  local function find_deploy_effect(tech_name)
    local tech = prototypes.technology[tech_name]
    check(tech and tech.effects, "missing effects on " .. tech_name)
    for _, effect in ipairs(tech.effects) do
      if effect.type == "nothing" and type(effect.effect_description) == "table" then
        local key = effect.effect_description[1]
        if key == DEPLOY_FINITE or key == DEPLOY_INFINITE then return effect end
      end
    end
    return nil
  end
  local function check_deploy_effect(tech_name, key, amount, before, after)
    local effect = find_deploy_effect(tech_name)
    check(effect ~= nil, "missing visible deploy-capacity effect on " .. tech_name)
    local d = effect.effect_description
    check(d[1] == key, "wrong deploy-capacity description key on " .. tech_name)
    check(d[2] == tostring(amount), "wrong deploy-capacity step amount on " .. tech_name)
    check(d[3] == tostring(before), "wrong pre-research cumulative amount on " .. tech_name)
    check(d[4] == tostring(after), "wrong post-research cumulative amount on " .. tech_name)
  end

  check_deploy_effect("defender", DEPLOY_FINITE, 15, 0, 15)
  local follower_amount = { 25, 30, 50, 80, 100 }
  local follower_before = { 15, 40, 70, 120, 200 }
  local follower_after  = { 40, 70, 120, 200, 300 }
  for level = 1, 5 do
    local tech_name = "follower-robot-count-" .. level
    check_deploy_effect(tech_name, level == 5 and DEPLOY_INFINITE or DEPLOY_FINITE,
      follower_amount[level], follower_before[level], follower_after[level])
    local tech = prototypes.technology[tech_name]
    local keeps_follow_bonus = false
    for _, effect in ipairs(tech.effects) do
      if effect.type == "maximum-following-robots-count" then keeps_follow_bonus = true end
    end
    check(keeps_follow_bonus, "vanilla following-count effect was lost on " .. tech_name)
  end

  -- 模拟已研究 defender：基础部署池来自它；记录研究前后的增量（新地图可能自带其它科技）。
  local pre_research = remote.call("crot", "state")
  log("[CROT-TEST] initial deploy limit before defender: " .. tostring(pre_research.limit))
  check(pre_research.limit == 0, "fresh map before defender must have no deploy capacity")
  for level = 1, 4 do
    local tech = force.technologies["follower-robot-count-" .. level]
    log(string.format("[CROT-TEST] follower-%d researched=%s level=%d", level, tostring(tech.researched), tech.level))
  end
  local infinite = force.technologies["follower-robot-count-5"]
  log(string.format("[CROT-TEST] follower-5 researched=%s level=%d", tostring(infinite.researched), infinite.level))
  force.technologies["defender"].researched = true
  local post_defender = remote.call("crot", "state")
  log("[CROT-TEST] deploy limit after defender: " .. tostring(post_defender.limit))
  check(post_defender.limit == pre_research.limit + 15,
    "defender research must grant exactly the 15 base deploy capacity")

  -- 为后续港口/换装场景提供足够的部署池，并验证新数值的完整累计链。
  for level = 1, 4 do
    force.technologies["follower-robot-count-" .. level].researched = true
  end
  force.technologies["follower-robot-count-5"].level = 6 -- one completed infinite level (starts at 5)
  force.maximum_following_robot_count = 2000
  local post_followers = remote.call("crot", "state")
  log("[CROT-TEST] deploy limit after all follower techs + one infinite level: " .. tostring(post_followers.limit))
  check(post_followers.limit == 300, "expected 15 + 25 + 30 + 50 + 80 + 100 = 300 deploy limit")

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

  -- Speed.ensure 在登记时给每架挂一个本机型隐藏贴纸；速度档靠 vehicle_speed_modifier 生效。
  for index, unit_number in ipairs(spawned) do
    local entity = remote.call("crot", "entity", unit_number)
    check(entity ~= nil, "spawned drone invalid")
    local stickers = entity.stickers or {}
    check(#stickers == 1, "drone #" .. index .. " should have exactly one speed sticker, got " .. #stickers)
    local sticker_name = "crot-drone-speed-" .. ({ "defender", "sentry", "destroyer" })[index]
    check(stickers[1] and stickers[1].name == sticker_name,
      "drone #" .. index .. " should use " .. sticker_name .. ", got "
      .. tostring(stickers[1] and stickers[1].name))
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

  -- 动态过滤器：6 格必须都能放任意胶囊。300 个 defender 需要占用 4 格
  -- （3 个已有 + 300 = 303），旧的“每型 2 格”会在这里失败。
  check(remote.call("crot", "port_insert", port, "defender-unit-capsule", 300),
    "bulk defender insert failed")
  local port_entity = remote.call("crot", "port_entity", port)
  local port_inventory = port_entity.get_inventory(defines.inventory.chest)
  check(port_inventory.get_item_count("defender-unit-capsule") == 303,
    "port should hold 303 defender capsules (any-slot filtering)")
  check(port_inventory.get_item_count("sentry-unit-capsule") == 2,
    "port should keep the 2 sentry capsules")

  local port_info = remote.call("crot", "port_inventory_info", port)
  check(port_info and port_info.slot_count == 6, "port should have exactly 6 slots")
  check(port_info.supports_filters == true, "port should support filters")
  for index = 1, 6 do
    check(CAPSULES[port_info.filters[index]],
      "port slot " .. index .. " filter should be a drone capsule")
  end
  -- 第一个港口只用于过滤器/容量断言；关掉自动部署，避免它在召回窗口里
  -- 新增无人机，干扰“召回不留下复制机”的全局计数断言。
  check(remote.call("crot", "port_set_auto", port, false), "port_set_auto failed")

  local quality_pos = land_position("crot-drone-port", { x = 720, y = 90 })
  check(quality_pos ~= nil, "cannot find quality port position")
  local quality_port = remote.call("crot", "create_port", quality_pos)
  check(quality_port ~= nil, "quality create_port returned nil")
  check(remote.call("crot", "port_insert", quality_port, "sentry-unit-capsule", 1, "rare"),
    "quality port insert failed")
  check(remote.call("crot", "port_deploy_once", quality_port), "quality port deploy_once failed")

  -- 多机召回：连排 3 架，召回前把它们拉到港口旁边（半径内），
  -- 验证"召回半径内全部无人机"而不是只召回其中一架。
  local multi_pos = land_position("crot-drone-port", { x = 780, y = 0 })
  check(multi_pos ~= nil, "cannot find multi-recall port position")
  local multi_port = remote.call("crot", "create_port", multi_pos)
  check(multi_port ~= nil, "multi-recall create_port returned nil")
  check(remote.call("crot", "port_insert", multi_port, "defender-unit-capsule", 10),
    "multi-recall port insert failed")
  for _ = 1, 10 do
    check(remote.call("crot", "port_deploy_once", multi_port),
      "multi-recall port deploy_once failed")
  end

  storage.port = {
    unit = port,
    stage = "check_container",
    quality = {
      unit = quality_port,
      stage = "wait_hatch",
      drone = nil,
    },
    multi = {
      unit = multi_port,
      position = multi_pos,
      stage = "wait_deploy",
    },
  }

  -- ============================================================
  -- 9. 环境伤害不算交战：站在敌方火焰里不会进入 "engaged"
  --
  --    火焰/酸液/毒云的持续伤害也会触发 on_entity_damaged，但 cause 为空；
  --    旧实现无条件刷新 engaged_until，于是无人机在酸火里每 10 tick 重新进入
  --    交战态、永远脱不了战（巡逻暂停、绕着着火点盘旋）。这里用原版
  --    fire-flame 复现：它和 Rampant 的酸火一样没有 health、带 not-on-map。
  -- ============================================================
  local fire_base = { x = -1200, y = 1200 }
  local fire_pos = land_position("destroyer-unit", fire_base)
  check(fire_pos ~= nil, "cannot find fire scenario position")

  -- 清掉测试点附近的天然敌人，避免"真的被咬"导致 engaged 合法为 true。
  local fire_clear_area = {
    { fire_pos.x - 60, fire_pos.y - 60 },
    { fire_pos.x + 60, fire_pos.y + 60 },
  }
  for _, enemy in ipairs(surface.find_entities_filtered({ area = fire_clear_area, force = "enemy" })) do
    if enemy.valid then enemy.destroy() end
  end

  local fire_unit = remote.call("crot", "spawn", "destroyer", "mk1", fire_pos, 0)
  check(fire_unit ~= nil, "fire scenario spawn failed")
  check(remote.call("crot", "set_mode", fire_unit, "defend", fire_pos.x, fire_pos.y) == true,
    "fire scenario set_mode failed")
  local fire_entity = surface.create_entity({
    name = "fire-flame",
    position = fire_pos,
    force = "enemy",
  })
  check(fire_entity ~= nil and fire_entity.valid, "cannot create the environmental fire")
  local fire_drone = remote.call("crot", "entity", fire_unit)
  check(fire_drone ~= nil, "fire scenario drone entity missing")
  fire_drone.teleport(fire_pos)

  storage.fire = {
    unit = fire_unit,
    position = fire_pos,
    fire = fire_entity,
    stage = "wait_damage",
  }

  local init_state = remote.call("crot", "state")
  log(string.format("[CROT-TEST] on_init state: drones=%d deployed=%d limit=%d",
    init_state.drones, init_state.deployed, init_state.limit))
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
  -- 环境伤害（火焰）不算交战
  -- ============================================================
  local fire = storage.fire
  if fire and fire.stage ~= "done" then
    if fire.stage == "wait_damage" then
      local entity = remote.call("crot", "entity", fire.unit)
      check(entity ~= nil, "fire scenario drone disappeared")
      if entity.health < entity.max_health then
        fire.stage = "check_engaged"
      elseif tick > 120 then
        -- 没烧到就不能算通过：补一把火继续等（无人机可能被推离原位）。
        fire.fire = surface.create_entity({
          name = "fire-flame",
          position = fire.position,
          force = "enemy",
        })
        check(fire.fire ~= nil, "cannot recreate the environmental fire")
        entity.teleport(fire.position)
      end
    elseif fire.stage == "check_engaged" then
      local state = ammo_state(fire.unit)
      check(state ~= nil, "fire scenario drone_state missing")
      check(state.engaged == false,
        "environmental fire damage must not count as combat engagement")
      check(state.threat_target_id == nil, "environmental fire must not become a threat target")
      if fire.fire and fire.fire.valid then fire.fire.destroy() end
      fire.stage = "done"
      log(string.format("[CROT-TEST] environmental fire did not engage the drone at tick %d", tick))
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
      check(info.supports_filters == true, "port should be a filterable container")
      for index = 1, 6 do
        check(CAPSULES[info.filters[index]],
          "port slot " .. index .. " filter should be a drone capsule")
      end

      local entity = remote.call("crot", "port_entity", port_state.unit)
      local inv = entity.get_inventory(defines.inventory.chest)
      check(not inv.can_insert({ name = "iron-plate", count = 5 }),
        "port should reject non-capsule items at insert time")
      check(inv.insert({ name = "iron-plate", count = 5 }) == 0,
        "port insert should reject non-capsule items")
      check(inv.get_item_count("iron-plate") == 0,
        "port should never store non-capsule items")
      check(not remote.call("crot", "port_insert", port_state.unit, "iron-plate", 5),
        "port_insert should reject non-capsule items")
      port_state.stage = "done"
      log(string.format("[CROT-TEST] port filter rejection verified at tick %d", tick))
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
          local old_unit = state.deployed[1]
          quality.drone = old_unit
          local drone = ammo_state(old_unit)
          check(drone and drone.quality == "rare",
            "ported drone did not inherit capsule quality (got "
            .. tostring(drone and drone.quality) .. ")")
          check(drone.zone_group == nil and drone.zone_center == nil,
            "port-deployed defend drone should use its own landing-based circle")
          local expected_zone = string.format("%d:%d:%d:%d",
            surface.index,
            math.floor(drone.anchor.x / 8),
            math.floor(drone.anchor.y / 8),
            math.floor(drone.defend_radius + 0.5))
          check(drone.zone_key == expected_zone,
            "port drone zone key should be anchored at its landing point, got "
            .. tostring(drone.zone_key) .. " expected " .. expected_zone)

          -- 换装会改 unit_number：港口部署表必须随之 rekey，
          -- 否则本港统计归零、召回找不到无人机。
          local swapped = remote.call("crot", "swap", old_unit, "mk2")
          check(type(swapped) == "number", "mk2 swap failed")
          check(remote.call("crot", "entity", old_unit) == nil,
            "old unit_number should be gone after swap")
          local after_swap = remote.call("crot", "port_state", quality.unit)
          check(after_swap and after_swap.deployed_count == 1,
            "port deployed count lost after mk2 swap")
          check(after_swap.deployed[1] == swapped,
            "port deployed table not rekeyed after mk2 swap")
          local swapped_state = ammo_state(swapped)
          check(swapped_state and swapped_state.quality == "rare",
            "swapped port drone lost rare quality")
          check(swapped_state.port_unit_number == quality.unit,
            "swapped port drone lost its port association")
          quality.drone = swapped
          quality.drones_before = remote.call("crot", "state").drones

          -- 拉回港口旁边，保证它在召回半径内（测试运行时它可能已经追敌走远）。
          local port_entity_for_recall = remote.call("crot", "port_entity", quality.unit)
          local swapped_entity = remote.call("crot", "entity", swapped)
          check(swapped_entity ~= nil, "swapped drone entity missing")
          swapped_entity.teleport({
            x = port_entity_for_recall.position.x + 4,
            y = port_entity_for_recall.position.y + 4,
          })

          local recalled, skipped = remote.call("crot", "port_recall", quality.unit)
          check(recalled == 1 and skipped == 0,
            "port recall expected 1/0, got " .. tostring(recalled) .. "/" .. tostring(skipped))
          quality.stage = "wait_recall"
          quality.recall_tick = tick
          log(string.format("[CROT-TEST] quality port deployed+swapped rare drone, recall started at tick %d", tick))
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
        check(state.recall_pending == 0, "recall projectile should have landed")
        local after_state = remote.call("crot", "state")
        log(string.format("[CROT-TEST] recall drone count before=%d after=%d",
          quality.drones_before, after_state.drones))
        check(after_state.drones == quality.drones_before - 1,
          "recall should not leave an extra drone behind (before="
          .. tostring(quality.drones_before) .. " after=" .. tostring(after_state.drones) .. ")")
        quality.stage = "done"
        log(string.format("[CROT-TEST] quality port recall verified at tick %d", tick))
      end
    end

    local multi = port_state.multi
    if multi then
      if multi.stage == "wait_deploy" then
        local state = remote.call("crot", "port_state", multi.unit)
        if state and state.deployed_count >= 5 then
          if multi.last_count ~= state.deployed_count then
            multi.last_count = state.deployed_count
            multi.stable_tick = tick
          elseif tick - (multi.stable_tick or tick) >= 30 then
            multi.units = state.deployed
            multi.count = state.deployed_count
            -- 全部叠到港口旁边同一点（部署半径 16 格内）：召回必须收回全部。
            for _, unit_number in ipairs(multi.units) do
              local entity = remote.call("crot", "entity", unit_number)
              check(entity ~= nil, "multi-recall drone entity missing")
              entity.teleport({
                x = multi.position.x + 4,
                y = multi.position.y + 4,
              })
            end

            local recalled, skipped = remote.call("crot", "port_recall", multi.unit)
            check(recalled == multi.count and skipped == 0,
              "port recall should recall ALL drones inside radius, got "
              .. tostring(recalled) .. "/" .. tostring(skipped) .. " expected " .. tostring(multi.count))
            multi.stage = "wait_recall"
            multi.recall_tick = tick
            log(string.format("[CROT-TEST] multi-recall: recalled %d/%d stacked drones inside deploy radius at tick %d",
              recalled, recalled + skipped, tick))
          end
        elseif tick > 200 then
          error("[CROT-TEST FAIL] multi-recall port never deployed 5 drones")
        end

      elseif multi.stage == "wait_recall" and tick >= (multi.recall_tick or 0) + 180 then
        local state = remote.call("crot", "port_state", multi.unit)
        check(state and state.deployed_count == 0, "multi-recall left drones deployed")
        check(state.recall_pending == 0, "multi-recall projectiles should have landed")
        for _, unit_number in ipairs(multi.units) do
          check(remote.call("crot", "entity", unit_number) == nil,
            "multi-recalled drone entity still exists")
        end

        local entity = remote.call("crot", "port_entity", multi.unit)
        local inv = entity.get_inventory(defines.inventory.chest)
        local total_returned = 0
        for _, capsule in ipairs({ "defender-unit-capsule", "sentry-unit-capsule", "destroyer-unit-capsule" }) do
          total_returned = total_returned + inv.get_item_count(capsule)
        end
        check(total_returned == multi.count,
          "multi-recall should return all " .. tostring(multi.count)
          .. " capsules, got " .. tostring(total_returned))
        multi.stage = "done"
        log(string.format("[CROT-TEST] multi-recall verified: all %d drones inside radius recalled at tick %d",
          multi.count, tick))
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
    check(fire and fire.stage == "done", "environmental damage scenario not done")
    check(ammo and ammo.checked and ammo.chest_checked and ammo.ground_checked, "ammo scenario not done")
    check(port_state and port_state.stage == "done", "port scenario not done")
    check(port_state and port_state.quality and port_state.quality.stage == "done",
      "port quality/recall scenario not done")
    check(port_state and port_state.multi and port_state.multi.stage == "done",
      "port multi-recall scenario not done")

    local state = remote.call("crot", "state")
    check(state.drones >= 3, "drone count self-check failed")
    storage.reported_pass = true
    log("[CROT-TEST] CROT-TEST PASS")
  end
end)
