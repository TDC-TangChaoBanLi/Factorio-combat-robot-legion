--[[
  测速场景（独立测试 mod，只在 .harness 中启用）。

  目的：量化三种机型（以及原版 spidertron 参照）的机体移动速度和加速段。

  做法：
    - 关闭 CROT 的 AI，避免它每轮覆盖 autopilot_destination；
    - 在出生区空地按车道各生成 1 架 mk1 无人机（防御者 / 哨兵 / 歼灭者），
      再加 1 架原版 spidertron 作参照（只记录，不断言）；
    - 一次性写入远处 autopilot_destination，让它们直线巡航；
    - 每 tick 读 LuaEntity.speed（只读，单位格/tick），存 840 个样本；
    - 结束后输出 [CROT-SPEED] 行：max / steady / t90 / 位移 / 有效样本。

  为什么不用 position 差分：entity.speed 就是引擎给出的当前速度（格/tick），
  比两点差分更稳，也不受目标点重发影响。

  基线跑法：tools/test-speed.ps1 -Baseline
    （例如测 1.0.1 三机型同速的旧值；此模式只看数字，忽略 PASS）
]]

local MODELS = { "defender", "sentry", "destroyer" }
local LANE_Y = { defender = 0, sentry = 40, destroyer = 80, vanilla = 120 }
local START_X = -120
local GOAL_X = 900
-- 注意：--benchmark-ticks N 只跑 tick 0..N-1，所以汇总点必须小于它（runner 默认 900）。
local SAMPLE_TICKS = 840

-- 目标稳态速度（格/tick）：基线 C≈0.2268 的 70% / 85% / 100%（由隐藏贴纸的
-- vehicle_speed_modifier 实现；1.0.1 三机型共用一条腿，实测同速）。
-- 0.55 / 0.60 实测在部分短距离目标上完全推不动（引擎蜘蛛推力下限），所以最慢档取 70%。
-- 0.70 在密集堆叠里仍可能推不动，由 scripts/ai.lua 的卡住自愈兜底（tools/test-stuck.ps1），
-- 不要再为了这个坑抬高最慢档。
local TARGETS = {
  defender  = 0.1588,
  sentry    = 0.1928,
  destroyer = 0.2268,
}
local TOLERANCE = 0.08       -- 与目标的相对误差
local MIN_MOVE = 20          -- 采样窗口内至少移动这么多格
local MIN_MOVING_RATIO = 0.9 -- 有速度的样本占比
local MIN_STEP_RATIO = 1.15  -- 相邻档位至少快 15%
local MOVING_EPSILON = 0.005 -- 低于该速度视为没动

local function land_position(name, near, radius)
  local r = radius or 10
  while r <= 400 do
    local position = game.surfaces[1].find_non_colliding_position(name, near, r, 1)
    if position then return position end
    r = r + 20
  end
  return nil
end

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function summarize(series)
  local count = #series
  if count == 0 then
    return { count = 0, max = 0, steady = 0, moving = 0, t50 = -1, t90 = -1 }
  end

  local max_speed, moving = 0, 0
  for i = 1, count do
    local speed = series[i]
    if speed > max_speed then max_speed = speed end
    if speed > MOVING_EPSILON then moving = moving + 1 end
  end

  -- 稳态取后 40% 样本的平均值（前段是起步加速）
  local from = math.max(1, math.floor(count * 0.6) + 1)
  local sum, samples = 0, 0
  for i = from, count do
    sum = sum + series[i]
    samples = samples + 1
  end
  local steady = samples > 0 and sum / samples or 0

  local t50, t90
  for i = 1, count do
    if not t50 and series[i] >= steady * 0.5 then t50 = i end
    if not t90 and series[i] >= steady * 0.9 then t90 = i end
  end

  return {
    count = count,
    max = max_speed,
    steady = steady,
    moving = moving,
    t50 = t50 or -1,
    t90 = t90 or -1,
  }
end

local function log_lane(lane)
  local stats = summarize(lane.series)
  local moved = lane.last_position and distance(lane.start, lane.last_position) or 0
  local per_second = stats.steady * 60
  log(string.format(
    "[CROT-SPEED] model=%-9s leg=%-20s max=%.4f steady=%.4f tiles_s=%.2f kmh=%.1f t50=%-3d t90=%-3d moved=%.1f samples=%d",
    lane.model,
    lane.leg_name or "n/a",
    stats.max,
    stats.steady,
    per_second,
    per_second * 3.6,
    stats.t50,
    stats.t90,
    moved,
    stats.count))
  return stats, moved
end

local function report()
  local speed = storage.speed
  if not speed or speed.reported then return end
  speed.reported = true

  local by_model = {}
  local failures = {}

  for _, lane in ipairs(speed.lanes) do
    local stats, moved = log_lane(lane)
    by_model[lane.model] = { stats = stats, moved = moved, lane = lane }

    if lane.model ~= "vanilla" then
      if not lane.entity or not lane.entity.valid then
        failures[#failures + 1] = lane.model .. ": entity invalid"
      end
      if stats.count == 0 then
        failures[#failures + 1] = lane.model .. ": no samples"
      elseif stats.moving / stats.count < MIN_MOVING_RATIO then
        failures[#failures + 1] = string.format("%s: only %.0f%% samples moving",
          lane.model, 100 * stats.moving / stats.count)
      end
      if moved < MIN_MOVE then
        failures[#failures + 1] = string.format("%s: moved only %.1f tiles", lane.model, moved)
      end
      local target = TARGETS[lane.model]
      if target and stats.steady > 0 then
        local error_ratio = math.abs(stats.steady - target) / target
        if error_ratio > TOLERANCE then
          failures[#failures + 1] = string.format(
            "%s: steady %.4f vs target %.4f (%.1f%% off)", lane.model, stats.steady, target, 100 * error_ratio)
        end
      end
    end
  end

  local defender = by_model.defender and by_model.defender.stats
  local sentry = by_model.sentry and by_model.sentry.stats
  local destroyer = by_model.destroyer and by_model.destroyer.stats
  if not (defender and sentry and destroyer) then
    failures[#failures + 1] = "missing a model lane"
  else
    if defender.steady * MIN_STEP_RATIO > sentry.steady then
      failures[#failures + 1] = string.format(
        "defender %.4f -> sentry %.4f is not %.0f%% faster", defender.steady, sentry.steady, 100 * (MIN_STEP_RATIO - 1))
    end
    if sentry.steady * MIN_STEP_RATIO > destroyer.steady then
      failures[#failures + 1] = string.format(
        "sentry %.4f -> destroyer %.4f is not %.0f%% faster", sentry.steady, destroyer.steady, 100 * (MIN_STEP_RATIO - 1))
    end
    log(string.format("[CROT-SPEED] ladder defender=%.4f sentry=%.4f destroyer=%.4f ratio=%.2f/%.2f",
      defender.steady, sentry.steady, destroyer.steady,
      sentry.steady / math.max(defender.steady, 1e-9),
      destroyer.steady / math.max(sentry.steady, 1e-9)))
  end

  if #failures == 0 then
    log("[CROT-SPEED] PASS")
  else
    log("[CROT-SPEED] FAIL: " .. table.concat(failures, "; "))
  end
end

script.on_init(function()
  local surface = game.surfaces[1]
  remote.call("crot", "set_ai_enabled", false)

  local lanes = {}
  for _, model in ipairs(MODELS) do
    local y = LANE_Y[model]
    local position = land_position(model .. "-unit", { x = START_X, y = y })
    if not position then
      log("[CROT-SPEED] FAIL: cannot find spawn position for " .. model)
      return
    end
    local unit_number = remote.call("crot", "spawn", model, "mk1", position, 0)
    local entity = unit_number and remote.call("crot", "entity", unit_number) or nil
    if not entity then
      log("[CROT-SPEED] FAIL: spawn returned no entity for " .. model)
      return
    end
    entity.autopilot_destination = { x = GOAL_X, y = y }
    lanes[#lanes + 1] = {
      model = model,
      unit_number = unit_number,
      entity = entity,
      leg_name = entity.prototype.spider_engine and entity.prototype.spider_engine.legs[1]
        and entity.prototype.spider_engine.legs[1].leg or "n/a",
      start = { x = entity.position.x, y = entity.position.y },
      series = {},
    }
    log(string.format("[CROT-SPEED] spawned %s leg=%s at (%.1f,%.1f)",
      model, lanes[#lanes].leg_name, entity.position.x, entity.position.y))
  end

  -- 原版参照：只打印数字，不参与 PASS/FAIL（地形可能让它跑不满）
  local vanilla_position = land_position("spidertron", { x = START_X, y = LANE_Y.vanilla })
  if vanilla_position then
    local vanilla = surface.create_entity({ name = "spidertron", position = vanilla_position, force = "player" })
    if vanilla then
      vanilla.autopilot_destination = { x = GOAL_X, y = LANE_Y.vanilla }
      lanes[#lanes + 1] = {
        model = "vanilla",
        entity = vanilla,
        leg_name = "spidertron-leg-1",
        start = { x = vanilla.position.x, y = vanilla.position.y },
        series = {},
      }
      log(string.format("[CROT-SPEED] spawned vanilla spidertron at (%.1f,%.1f)",
        vanilla.position.x, vanilla.position.y))
    end
  end

  storage.speed = { lanes = lanes, done = false, reported = false }
end)

script.on_nth_tick(1, function()
  local speed = storage.speed
  if not (speed and not speed.done) then return end

  local tick = game.tick
  if tick < 1 then return end

  if not speed.started then
    speed.started = true
    log(string.format("[CROT-SPEED] sampling started at tick %d, lanes=%d", tick, #speed.lanes))
    for _, lane in ipairs(speed.lanes) do
      local entity = lane.entity
      local stickers = ""
      if entity and entity.valid then
        for _, sticker in pairs(entity.stickers or {}) do
          stickers = stickers .. tostring(sticker.name) .. " "
        end
      end
      log(string.format("[CROT-SPEED] tick1 %s stickers=[%s]", lane.model, stickers))
    end
  end

  for _, lane in ipairs(speed.lanes) do
    local entity = lane.entity
    if entity and entity.valid then
      local value = entity.speed
      if value == nil then
        lane.speed_missing = true
      else
        lane.series[#lane.series + 1] = value
      end
      lane.last_position = { x = entity.position.x, y = entity.position.y }
    else
      lane.entity = nil
    end
  end

  if tick >= SAMPLE_TICKS then
    speed.done = true
    report()
  end
end)
