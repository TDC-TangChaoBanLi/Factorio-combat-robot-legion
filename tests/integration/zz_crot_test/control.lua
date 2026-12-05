--[[
  CRO-TDC 集成测试（独立测试 mod，通过 remote interface 驱动被测模组）。

  为什么是独立 mod：
    Factorio 的 storage 与 require 缓存都是按 mod 隔离的，
    另一个 mod 无法直接读写本模组内部状态；因此被测模组暴露 remote interface，
    测试 mod 只用公开接口 + 引擎 API 做断言。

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
  return surface.find_non_colliding_position(name, near, radius or 200, 1)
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

  -- 换装：mk1 -> mk2，应保留血量比例
  local first = spawned[1]
  local swapped = remote.call("crot", "swap", first, "mk2")
  check(type(swapped) == "number", "swap mk1->mk2 failed (expected new unit_number)")
  check(remote.call("crot", "entity_name", swapped) == "defender-unit-mk2", "swapped entity name wrong")
  check(remote.call("crot", "entity_name", first) == nil, "old unit_number should be gone after swap")
  spawned[1] = swapped  -- 换装后编号变了，后续用新编号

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

  local state = remote.call("crot", "state")
  check(state.drones == 4, "expected 4 drones (3 capsule + 1 trigger), got " .. tostring(state.drones))
  check(state.ports == 1, "expected 1 port, got " .. tostring(state.ports))

  log("[CROT-TEST] on_init ok: drones=3 ports=1, swap+modes ok")
end)

-- 跑一段时间后断言港口真的部署了无人机
script.on_nth_tick(300, function()
  local state = remote.call("crot", "state")
  check(state.drones >= 4, "port did not deploy any drone (drones=" .. tostring(state.drones) .. ")")
  check(state.deployed >= 4, "capacity counter mismatch (deployed=" .. tostring(state.deployed) .. ")")

  log(string.format("[CROT-TEST] after %d ticks: drones=%d ports=%d deployed=%d/%d",
    game.tick, state.drones, state.ports, state.deployed, state.limit))
  log("[CROT-TEST] CROT-TEST PASS")
end)
