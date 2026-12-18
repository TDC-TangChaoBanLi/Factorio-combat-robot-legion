--[[
  scripts/combat_steering.lua 的纯数学单测（LuaJIT，无 Factorio API）。
  验证：远距接近、环上切向、近距外退、邻近敌人排斥、交战圈硬约束、退化点。
]]

local Spec = require("tests.unit.spec")

local function hypot(x, y) return math.sqrt(x * x + y * y) end
local function threat(x, y) return { position = { x = x, y = y } } end

return {
  run = function()
    local Steering = require("scripts.combat_steering")
    local C = require("scripts.config")
    local T = Spec.new("combat_steering")
    local home = { x = 0, y = 0 }
    local R, step, leash = 13.2, C.combat_step, 32
    local single = { threat(0, 0) }

    -- 远处接近：目标在 -x 方向，径向朝主目标，且不许越过它。
    local gx, gy, phase, d = Steering.steer(-25, 0, 0, 0, single, 1, R, 1, home, leash, step, C)
    T:truthy(gx > -25 and gx <= -25 + step + 1e-6, "far target triggers inward approach")
    T:eq(gy, 0, "head-on approach has no lateral drift")
    T:eq(phase, "approach", "far distance is approach phase")
    T:eq(d, 25, "reports distance to primary")

    -- 环上：主要沿切向走，方向由 direction 决定，目标点不超过前视步长。
    local ax, ay, ap = Steering.steer(R, 0, 0, 0, single, 1, R, 1, home, leash, step, C)
    T:eq(ap, "orbit", "on-ring distance is orbit phase")
    T:truthy(ay > 0, "positive direction orbits counter-clockwise (+y)")
    T:truthy(ax > R - 0.5 and math.abs(ax - R) < 1, "orbit stays on the ring instead of diving inward")
    T:truthy(hypot(ax - R, ay) <= step + 1e-6, "look-ahead point is within one step")
    local _, by = Steering.steer(R, 0, 0, 0, single, 1, R, -1, home, leash, step, C)
    T:truthy(by < 0, "negative direction orbits clockwise (-y)")

    -- 过近：径向分量必须向外（远离主目标），不再往敌人怀里钻。
    local cx, cy, cp = Steering.steer(R - 3, 0, 0, 0, single, 1, R, 1, home, leash, step, C)
    T:eq(cp, "evade", "inside panic band is evade phase")
    T:truthy(cx > R - 3 + step * 0.5, "evade moves decisively away along radius")
    T:truthy(math.abs(cy) < step * 0.8, "evade keeps tangential motion but radical radial retreat")

    -- 隔着主目标的另一个敌人：从环上朝它转会被排斥压低切向分量，不能装没看见。
    local other = { threat(0, 0), threat(R + 1, 3) }
    local nx, ny = Steering.steer(R, 0, 0, 0, other, 1, R, 1, home, leash, step, C)
    T:truthy(ny < ay - 0.5, "nearby non-primary enemy repels the orbit heading")
    T:truthy(hypot(nx - R, ny) > 0, "avoidance goal remains finite")
    local ix, iy = Steering.steer(R, 0, 0, 0, other, nil, R, 1, home, leash, step, C)
    T:truthy(ix ~= nx or iy ~= ny, "skipped primary is not counted twice as repulsor")

    -- 交战圈：被敌人向外推时目标点仍硬夹在圆内（正常边界/外侧敌人都成立）。
    local edge_home = { x = 0, y = 0 }
    local edge = { threat(R + 7, 0) }
    local ex, ey, ep = Steering.steer(R + 1, 0, R + 7, 0, edge, 1, R, 1, edge_home, R + 2, step, C)
    T:truthy(hypot(ex, ey) <= R + 2 + 1e-6, "written goal never leaves the combat leash")
    T:eq(ep, "evade", "outer-edge enemy too close still triggers evasion")
    T:truthy(ex < R + 1, "evasion near edge cannot push outward past boundary")

    -- 已经因惯性站到圆外：修正方向必须指向圈内。
    local ox, oy = Steering.steer(35, 0, 30, 0, { threat(30, 0) }, 1, R, 1, home, leash, step, C)
    T:truthy(ox < 35, "already-outside position is pulled back toward home")
    T:truthy(hypot(ox, oy) <= leash + 1e-6, "recovery goal is clamped to leash")

    -- 退化输入不产生 NaN/Inf。
    local dx, dy, _, dd = Steering.steer(5, 5, 5, 5, { threat(5, 5), threat(5, 5) }, 1, R, 1, home, leash, step, C)
    T:eq(dd, 0, "coincident primary reports zero distance")
    T:truthy(dx == dx and dy == dy and math.abs(dx) < 1e100 and math.abs(dy) < 1e100,
      "coincident threats produce finite goal")
    T:truthy(hypot(dx - 5, dy - 5) <= step + 1e-6, "degenerate goal stays within step")

    -- 函数不得修改输入/配置（共享威胁缓存与运行时配置是只读的）。
    T:eq(#other, 2, "threat list is not mutated")
    T:eq(other[2].position.x, R + 1, "threat positions are not mutated")
    T:eq(C.orbit_radius, 13.2, "runtime config is not mutated")

    return T:report()
  end,
}
