--[[
  ai_math 纯函数单测（LuaJIT）。不访问 game/storage。
]]

local Spec = require("tests.unit.spec")

local M = {}

local function round(value)
  return math.floor(value * 1000 + 0.5) / 1000
end

function M.run()
  local T = Spec.new("ai_math")
  local Math = require("scripts.ai_math")

  T:eq(Math.distance2({ x = 0, y = 0 }, { x = 3, y = 4 }), 25, "distance2 3-4-5")
  T:eq(Math.distance({ x = 0, y = 0 }, { x = 3, y = 4 }), 5, "distance 3-4-5")

  local items = {
    { x = 10, y = 0 },
    { position = { x = 2, y = 0 } },
    { x = 5, y = 0 },
  }
  local best, index, d2 = Math.nearest_position(items, { x = 0, y = 0 }, 20)
  T:eq(index, 2, "nearest_position index")
  T:eq(d2, 4, "nearest_position distance2")
  T:eq(best.position.x, 2, "nearest_position returns item")

  best, index = Math.nearest_position(items, { x = 0, y = 0 }, 1)
  T:eq(best, nil, "nearest_position respects max_range")

  local ring = Math.ring_point({ x = 10, y = 0 }, { x = 0, y = 0 }, 4)
  T:eq(round(ring.x), 4, "ring_point x")
  T:eq(round(ring.y), 0, "ring_point y")

  local orbit_far = Math.orbit_point({ x = 10, y = 0 }, { x = 0, y = 0 }, 4, 0)
  T:eq(round(orbit_far.x), 4, "orbit_point far snaps to ring")

  local orbit_close = Math.orbit_point({ x = 4, y = 0 }, { x = 0, y = 0 }, 4, math.pi / 2)
  T:eq(round(orbit_close.x), 0, "orbit_point close x")
  T:eq(round(orbit_close.y), 4, "orbit_point close y")

  -- tick=period/4, phase=0 -> sin(pi/2)=1，垂直方向偏移 3
  local weave = Math.weave_point({ x = 0, y = 0 }, { x = 10, y = 0 }, 20, 0, 3, 80)
  T:eq(round(weave.x), 10, "weave keeps forward x")
  T:eq(round(weave.y), 3, "weave lateral offset")

  local weave_zero = Math.weave_point({ x = 0, y = 0 }, { x = 0, y = 0 }, 20, 0, 3, 80)
  T:eq(weave_zero.x, 0, "weave degenerate base x")
  T:eq(weave_zero.y, 0, "weave degenerate base y")

  for n = 1, 50 do
    local offset = Math.formation_offset(n, 3, 6)
    local radius = math.sqrt(offset.x * offset.x + offset.y * offset.y)
    T:truthy(radius >= 3 - 1e-9 and radius <= 6 + 1e-9, "formation radius in range " .. n)
  end

  -- 指令器阵列：单机原地；多机每个槽位互不重合，最近间距不小于 spacing。
  local alone = Math.formation_grid_slot(1, 1, 2.5)
  T:eq(alone.x, 0, "grid slot single x")
  T:eq(alone.y, 0, "grid slot single y")

  local square = Math.formation_grid_slot(1, 4, 2.5)
  T:eq(round(square.x), -1.25, "grid slot 2x2 x")
  T:eq(round(square.y), -1.25, "grid slot 2x2 y")

  local slots = {}
  for i = 1, 9 do slots[i] = Math.formation_grid_slot(i, 9, 2.5) end
  for i = 1, 9 do
    for j = i + 1, 9 do
      local d2 = Math.distance2(slots[i], slots[j])
      T:truthy(d2 >= 2.5 * 2.5 - 1e-9,
        "grid slots do not overlap (" .. i .. "," .. j .. ")")
    end
  end

  local center = Math.formation_grid_point({ x = 10, y = -4 }, 4, 4, 2.5)
  T:eq(round(center.x), 11.25, "grid point applies offset x")
  T:eq(round(center.y), -2.75, "grid point applies offset y")

  T:eq(Math.follow_should_break(200 * 200, 200), false, "follow break at threshold")
  T:eq(Math.follow_should_break(201 * 201, 200), true, "follow break beyond threshold")
  T:eq(Math.follow_should_break(100, 0), false, "follow break disabled with 0")

  T:eq(Math.zone_key(1, { x = 3.2, y = -0.1 }, 10, 8), "1:0:-1:10", "zone key rounds to cell")
  T:eq(Math.zone_key(2, { x = 8.1, y = 8.1 }, 128, 8), "2:1:1:128", "zone key next cell")

  T:eq(Math.combat_orbit_radius(0, 12, 0.8, 4), 12, "orbit radius slot 0")
  T:eq(Math.combat_orbit_radius(1, 12, 0.8, 4), 12.8, "orbit radius slot 1")
  T:eq(Math.combat_orbit_radius(4, 12, 0.8, 4), 12, "orbit radius wraps")

  -- 新的威胁感知走位测试见 tests/unit/combat_steering.lua。

  return T:report()
end

return M
