--[[
  纯数学工具：不访问 game / storage / prototypes，方便 LuaJIT 单测。

  这些函数是 1000 架规模 AI 的"廉价部分"：只做坐标运算，
  真正的开销在寻路/扫描/碰撞，见 scripts/ai.lua 与 scripts/targeting.lua。
]]

local M = {}

local TWO_PI = 2 * math.pi
local GOLDEN_ANGLE = 2.399963229728653 -- 黄金角（弧度），用于环形队形/相位
local GOLDEN_CONJUGATE = 0.6180339887498949 -- 1/φ：低差异序列的步长（小数部分）

function M.distance2(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

function M.distance(a, b)
  return math.sqrt(M.distance2(a, b))
end

function M.clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

--- 从 items（{x,y} 或 {position={x,y}}）里找距 position 最近的一个。
--- 返回 item, index, distance2；max_range 为 nil 时不限制。
function M.nearest_position(items, position, max_range)
  local best, best_index, best2 = nil, nil, nil
  local limit2 = max_range and (max_range * max_range) or nil
  for index, item in ipairs(items) do
    local pos = item.position or item
    if pos and pos.x and pos.y then
      local d2 = M.distance2(position, pos)
      if (not limit2 or d2 <= limit2) and (not best2 or d2 < best2) then
        best, best_index, best2 = item, index, d2
      end
    end
  end
  return best, best_index, best2
end

--- 旧版无状态盘旋点：先切到目标的 ring 上，进环后沿切线推进一个角度。
--- 现 AI 已改用有状态 combat_orbit + orbit_point_at / orbit_leg_arc；本函数仅为
--- 历史纯数学工具保留，不要在战斗 AI 中重新使用它逐轮重算目标。
function M.orbit_point(entity_pos, target_pos, radius, step)
  local dx, dy = entity_pos.x - target_pos.x, entity_pos.y - target_pos.y
  local d = math.sqrt(dx * dx + dy * dy)
  if d < 0.001 then
    dx, dy, d = 1, 0, 1
  end
  local ux, uy = dx / d, dy / d

  if d > radius then
    -- 远处先切到环上
    return {
      x = target_pos.x + ux * radius,
      y = target_pos.y + uy * radius,
    }
  end

  local c, s = math.cos(step), math.sin(step)
  return {
    x = target_pos.x + (ux * c - uy * s) * radius,
    y = target_pos.y + (ux * s + uy * c) * radius,
  }
end

--- 目标 ring 上离 entity 最近的点（接近用）。
function M.ring_point(entity_pos, target_pos, radius)
  local dx, dy = entity_pos.x - target_pos.x, entity_pos.y - target_pos.y
  local d = math.sqrt(dx * dx + dy * dy)
  if d < 0.001 then
    return { x = target_pos.x + radius, y = target_pos.y }
  end
  return {
    x = target_pos.x + (dx / d) * radius,
    y = target_pos.y + (dy / d) * radius,
  }
end

--- 旧版正弦横向走位（现 AI 已不使用，避免短周期来回摆动）。
--- 保留作历史纯数学工具/单测；base 与 entity 重合时直接返回 base，避免除零/抖动。
function M.weave_point(entity_pos, base, tick, phase, amplitude, period_ticks)
  local dx, dy = base.x - entity_pos.x, base.y - entity_pos.y
  local d = math.sqrt(dx * dx + dy * dy)
  if d < 0.001 then return { x = base.x, y = base.y } end

  local ux, uy = dx / d, dy / d
  local px, py = -uy, ux
  local period = math.max(1, period_ticks or 80)
  local offset = math.sin((tick / period) * TWO_PI + (phase or 0)) * (amplitude or 0)

  return {
    x = base.x + px * offset,
    y = base.y + py * offset,
  }
end

--- 每架无人机相对玩家的环形编队偏移（复用为 follow_offset）。
function M.formation_offset(unit_number, min_radius, max_radius)
  local n = unit_number or 0
  local low = min_radius or 3
  local high = max_radius or 6
  local span = math.max(1, math.floor(high - low + 1))
  local radius = low + (n % span)
  local angle = (n * GOLDEN_ANGLE) % TWO_PI
  return {
    x = math.cos(angle) * radius,
    y = math.sin(angle) * radius,
  }
end

function M.formation_point(center, unit_number, min_radius, max_radius)
  local offset = M.formation_offset(unit_number, min_radius, max_radius)
  return {
    x = center.x + offset.x,
    y = center.y + offset.y,
  }
end

--- 指令器批量命令的矩形阵列槽位（相对点击点的偏移）。
--- index 从 1 开始；count 为本次命令的无人机数；spacing 为中心间距（格）。
--- 单机返回 {0,0}，保证"点哪去哪"；多机按近似正方形的行列排布，
--- 使每架都有自己的目标点，不会全部叠在同一个坐标上。
function M.formation_grid_slot(index, count, spacing)
  if not count or count <= 1 then return { x = 0, y = 0 } end
  local step = spacing or error("formation_grid_slot: spacing is required")
  local columns = math.ceil(math.sqrt(count))
  local rows = math.ceil(count / columns)
  local slot = math.max(1, math.min(index or 1, count))
  local column = (slot - 1) % columns
  local row = math.floor((slot - 1) / columns)
  return {
    x = (column - (columns - 1) / 2) * step,
    y = (row - (rows - 1) / 2) * step,
  }
end

function M.formation_grid_point(center, index, count, spacing)
  local offset = M.formation_grid_slot(index, count, spacing)
  return {
    x = center.x + offset.x,
    y = center.y + offset.y,
  }
end

--- 跟随模式是否应该断开（距离超过阈值）。保留为纯函数方便单测。
function M.follow_should_break(distance2, break_distance)
  if not break_distance or break_distance <= 0 then return false end
  return distance2 > break_distance * break_distance
end

--- 共享区域扫描的 key：anchor 按 cell 格取整，避免每架都建一个 key。
function M.zone_key(surface_index, position, radius, cell)
  local size = cell or 8
  return string.format("%d:%d:%d:%d",
    surface_index or 0,
    math.floor(position.x / size),
    math.floor(position.y / size),
    math.floor((radius or 0) + 0.5))
end

--- 每架的盘旋半径错开，避免 1000 架挤在同一条环上。
function M.combat_orbit_radius(unit_number, base_radius, spread, count)
  local n = unit_number or 0
  local levels = math.max(1, count or 4)
  return (base_radius or 12) + (n % levels) * (spread or 0.8)
end

--- 把角度折回 [-π, π)，避免长时间盘旋后角度累积过大。
function M.wrap_angle(angle)
  angle = (angle + math.pi) % TWO_PI
  if angle < 0 then angle = angle + TWO_PI end
  return angle - math.pi
end

--- entity 相对 target 的轨道角（与 atan2(y, x) 一致）。
function M.orbit_angle(entity_pos, target_pos)
  return math.atan2(entity_pos.y - target_pos.y, entity_pos.x - target_pos.x)
end

--- 极坐标点：target 周围 radius、方位角 angle。
function M.orbit_point_at(target_pos, radius, angle)
  return {
    x = target_pos.x + math.cos(angle) * radius,
    y = target_pos.y + math.sin(angle) * radius,
  }
end

--- 初始盘旋方向：按 unit_number 奇偶分散到顺/逆时针，稳定且无需全局 RNG。
function M.orbit_initial_direction(unit_number)
  return ((unit_number or 0) % 2 == 0) and 1 or -1
end

--- 每段轨道弧长：用黄金比例低差异序列在 [min_arc, max_arc] 内取值。
---
--- 与"每次独立均匀随机一个方位/点"不同，低差异序列不会连续抽到同一扇区，
--- 也不会因为随机种子差而挤成一团；配合固定方向与较大的最小弧长，相邻航点
--- 至少相隔约 60°（默认半径 12 时弦长 >12 格），不会退回旧随机游走那种
--- "在一点附近来回换目标"的抖动。结果只依赖 unit_number/leg_index，存档、
--- 多人同步可复现。
function M.orbit_leg_arc(unit_number, leg_index, min_arc, max_arc)
  local low = min_arc or 1.05
  local high = max_arc or 1.45
  if high < low then low, high = high, low end
  local n = unit_number or 0
  local index = leg_index or 0
  local fraction = ((n + index) * GOLDEN_CONJUGATE) % 1
  return low + fraction * (high - low)
end

--- 确定性的 32 位整数哈希，映射到 [0, 1)。不用 math.random，避免共享状态/存档差异。
local function hash01(unit_number, leg_index, salt)
  local n = math.floor(unit_number or 0) % 2147483647
  local leg = math.floor(leg_index or 0) % 2147483647
  local s = math.floor(salt or 1) % 2147483647
  local value = (n * 1103515245 + leg * 12345 + s * 2654435761) % 2147483647
  if value < 0 then value = -value end
  value = (value * 48271) % 2147483647
  return value / 2147483647
end

--- 盘旋是否允许在本轮航点切换时反转方向。
--- 默认至少保持 15 秒且 4 段弧以后才掷一次 20% 的概率；绝大多数航点不反转，
--- 不会像短周期正弦摆动那样在小段范围内反复折返。
function M.orbit_should_reverse(unit_number, leg_index, now, direction_since,
    last_reverse_leg, min_ticks, min_legs, chance)
  if (now or 0) - (direction_since or 0) < (min_ticks or 900) then return false end
  local min_between = min_legs or 4
  if (leg_index or 0) - (last_reverse_leg or -100000) < min_between then return false end
  local roll = hash01(unit_number, leg_index, 29)
  return roll < (chance or 0.2)
end

-- 供测试使用
M.GOLDEN_ANGLE = GOLDEN_ANGLE
M.TWO_PI = TWO_PI

return M
