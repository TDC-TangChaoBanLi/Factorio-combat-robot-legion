--[[
  卡住自愈回归测试（独立测试 mod，无头 benchmark）。

  背景（旧版）：引擎蜘蛛的起步推力与隐藏速度贴纸的 vehicle_speed_modifier 成正比；
  旧的 0.70 防御者在密集堆叠时即使 autopilot_destination 已下发也恒不动。
  1.0.6 三机型统一为 1.00；卡住自愈不再是摘贴纸，而是向目的地法向侧移数格。

  场景：
    1. 在同一个防御锚点上堆 80 架防御者 + 16 架哨兵（对照组）；
    2. 等它们挤成一团（900 tick）后，全部下达 move 命令；
    3. 720 tick 后要求所有防御者都离开起点（自愈把卡住的机体救出来），
       并且每架仍然恰好 1 个本机型速度贴纸（Speed.ensure 已补回）；
    4. 哨兵（本来就推得动）必须全部移动，确认自愈没有破坏正常路径。

  失败 = error()（退出码非 0）；成功 = 打印 "CROT-STUCK PASS"。
]]

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function check(condition, message)
  if not condition then
    error("[CROT-STUCK FAIL] " .. message)
  end
end

local function spawn_group(model, base_x, count)
  local surface = game.surfaces[1]
  local units = {}
  local name = model .. "-unit"
  for i = 1, count do
    local near = {
      x = base_x + (i % 10) * 3,
      y = -40 + math.floor((i - 1) / 10) * 3,
    }
    local position = surface.find_non_colliding_position(name, near, 40, 0.5)
    if position then
      local unit = remote.call("crot", "spawn", model, "mk1", position, 0)
      if unit then units[#units + 1] = unit end
    end
  end
  return units
end

script.on_init(function()
  game.forces.player.maximum_following_robot_count = 2000

  local defenders = spawn_group("defender", -300, 80)
  local sentries = spawn_group("sentry", 100, 16)
  check(#defenders == 80, "expected 80 defenders, got " .. #defenders)
  check(#sentries == 16, "expected 16 sentries, got " .. #sentries)

  -- 同一个锚点：80 架挤在一起，制造引擎推不动的堆叠
  for _, unit in ipairs(defenders) do
    remote.call("crot", "set_mode", unit, "defend", -260, 0)
  end
  for _, unit in ipairs(sentries) do
    remote.call("crot", "set_mode", unit, "defend", 140, 0)
  end

  storage.stuck_test = {
    defenders = defenders,
    sentries = sentries,
    phase = "gather",
  }
  log(string.format("[CROT-STUCK] on_init ok: defenders=%d sentries=%d",
    #defenders, #sentries))
end)

local function issue_move(data)
  data.start = {}
  data.move_tick = game.tick
  for i, unit in ipairs(data.defenders) do
    local s = remote.call("crot", "drone_state", unit)
    data.start[unit] = { x = s.position.x, y = s.position.y }
    remote.call("crot", "set_mode", unit, "move",
      -200 + (i % 10) * 2.5, 80 + math.floor((i - 1) / 10) * 2.5)
  end
  for i, unit in ipairs(data.sentries) do
    local s = remote.call("crot", "drone_state", unit)
    data.start[unit] = { x = s.position.x, y = s.position.y }
    remote.call("crot", "set_mode", unit, "move",
      200 + (i % 10) * 2.5, 80 + math.floor((i - 1) / 10) * 2.5)
  end
  data.phase = "moving"
  log("[CROT-STUCK] move issued at tick " .. game.tick)
end

local function count_moved(units, starts)
  local moved, stuck = 0, 0
  for _, unit in ipairs(units) do
    local s = remote.call("crot", "drone_state", unit)
    if s and starts[unit] and distance(s.position, starts[unit]) > 2 then
      moved = moved + 1
    else
      stuck = stuck + 1
    end
  end
  return moved, stuck
end

script.on_nth_tick(120, function()
  if game.tick == 0 then return end
  local data = storage.stuck_test
  if not data then return end

  if data.phase == "gather" then
    if game.tick >= 900 then issue_move(data) end
    return
  end

  if data.phase ~= "moving" then return end

  local elapsed = game.tick - data.move_tick
  if elapsed == 720 then
    local moved, stuck = count_moved(data.defenders, data.start)
    local sentry_moved, sentry_stuck = count_moved(data.sentries, data.start)
    log(string.format(
      "[CROT-STUCK] elapsed=%d defenders moved=%d stuck=%d | sentries moved=%d stuck=%d",
      elapsed, moved, stuck, sentry_moved, sentry_stuck))

    check(stuck == 0, tostring(stuck) .. " defenders are still stuck after 720 ticks")
    check(sentry_stuck == 0, tostring(sentry_stuck) .. " sentries are still stuck (normal path broken)")

    -- 自愈只临时摘贴纸；维护必须把本机型速度贴纸补回来。
    for _, unit in ipairs(data.defenders) do
      local entity = remote.call("crot", "entity", unit)
      local expected = "crot-drone-speed-defender"
      local count = 0
      for _, sticker in ipairs((entity and entity.stickers) or {}) do
        if sticker.name == expected then count = count + 1 end
      end
      check(count == 1, string.format(
        "drone #%s should have exactly 1 %s sticker after unstick, got %d",
        tostring(unit), expected, count))
    end

    data.phase = "done"
    log("[CROT-STUCK] CROT-STUCK PASS")
  elseif elapsed > 900 then
    error("[CROT-STUCK FAIL] scenario did not finish in time")
  end
end)
