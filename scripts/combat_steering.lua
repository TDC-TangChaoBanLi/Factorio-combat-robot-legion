--[[
  交战走位内核（纯 Lua，无 game/storage/prototype 访问，可 LuaJIT 单测）。

  目标不是“绕着一个点乱跑”，而是同时满足三件事：
    1. 对最近敌人保持约 orbit_radius 的间距；太近时优先向外退，太远时才靠近；
       距离合适时主要沿切向盘绕，不往敌群里钻。
    2. 对附近其它敌人做短程排斥，避免绕过一个敌人时撞进旁边敌人的近身范围；
       最近目标一直在变，但所有附近敌人都会参与排斥，所以不会在两个敌人之间来回抖。
    3. 以 home + leash 为硬边界：候选方向如果会把无人机带出交战圆，就把向外的分量
       投影掉，并把最终目标点夹回圆内。这样受到压迫会沿边界绕开或向内退，
       不会因为一路躲避被赶到离交战区很远的地方。

  性能：每个 AI 轮次（默认 20 tick，且按 unit_number 分桶）只做常数次距离平方/少量
  开方和加权向量加法；不寻路、不创建临时数组、不扫描表面。地图查询仍走 Targeting
  的共享缓存。最终只写一个 autopilot 目标点。
]]

local M = {}

--- 计算一拍的走位目标。
--- @param px number 当前无人机 x
--- @param py number 当前无人机 y
--- @param tx number 当前主目标 x
--- @param ty number 当前主目标 y
--- @param threats table 附近敌人数组（LuaEntity 形如 { position = {x=,y=} }）
--- @param skip_index integer|nil threats 中主目标的下标（避免重复计入排斥）
--- @param radius number 期望的盘旋间距（格）
--- @param direction integer 1 / -1，盘旋方向
--- @param home table 交战区圆心 {x,y}
--- @param leash number 交战区半径（格）
--- @param step number 前视步长（格），也是写出的目标点距离
--- @param cfg table 运行时参数（scripts/config.lua）
--- @return number gx 目标 x
--- @return number gy 目标 y
--- @return string phase "approach" | "orbit" | "evade"
--- @return number distance 到主目标中心的距离
function M.steer(px, py, tx, ty, threats, skip_index, radius, direction, home, leash, step, cfg)
  local dx, dy = px - tx, py - ty
  local d2 = dx * dx + dy * dy
  local d = math.sqrt(d2)
  local ux, uy
  if d < 1e-6 then
    ux, uy, d = 1, 0, 0
  else
    ux, uy = dx / d, dy / d
  end

  -- 以主目标为圆心的径向 + 切向基向量。
  local tanx, tany = -uy * direction, ux * direction
  local error = d - radius
  local radial, tangent_weight
  if error >= 0 then
    -- 太远或刚好在环外：平滑增加向内的径向分量；很远处几乎直追，近环后切向占主导。
    local k = error / cfg.orbit_approach_margin
    if k > 1 then k = 1 end
    radial = -k
    tangent_weight = 1 - cfg.orbit_approach_tangent_drop * k
  else
    -- 比期望距离更近：向外退的力度随侵入深度增长，切向权重减小，优先拉开距离。
    local k = -error / cfg.orbit_retreat_margin
    if k > 1 then k = 1 end
    radial = cfg.orbit_retreat_base + cfg.orbit_retreat_gain * k
    tangent_weight = 1 - cfg.orbit_retreat_tangent_drop * k
  end

  local vx = ux * radial + tanx * tangent_weight
  local vy = uy * radial + tany * tangent_weight

  -- 对其它敌人的短程排斥：越近越强（二次），在 orbit_radius + avoid_margin 处自然衰减为零。
  local reach = radius + cfg.orbit_avoid_margin
  local reach2 = reach * reach
  local margin = cfg.orbit_avoid_margin
  local gain = cfg.orbit_avoid_gain
  local count = #threats
  for i = 1, count do
    if i ~= skip_index then
      local enemy = threats[i]
      -- 真实 LuaEntity 的缓存可能夹带同轮死亡的引用；.valid=false 跳过（单测 mock 无此字段）。
      if enemy.valid ~= false then
        local pos = enemy.position
        local qx, qy = px - pos.x, py - pos.y
        local de2 = qx * qx + qy * qy
        if de2 < reach2 then
          local de = math.sqrt(de2)
          if de < 1e-6 then
            -- 完全重叠的退化情况：沿离开主目标的方向推开，避免除零和 NaN。
            qx, qy, de = ux, uy, 1
          end
          local ratio = (reach - de) / margin
          local weight = gain * ratio * ratio
          vx = vx + (qx / de) * weight
          vy = vy + (qy / de) * weight
        end
      end
    end
  end

  -- 归一化方向。
  local length = math.sqrt(vx * vx + vy * vy)
  if length < 1e-6 then
    vx, vy, length = tanx, tany, 1
  else
    vx, vy = vx / length, vy / length
  end

  -- 交战区边界：用前视点检测是否会越界；向外的速度分量被抵消，并把过冲拉回。
  local hx, hy = px - home.x, py - home.y
  local home_distance = math.sqrt(hx * hx + hy * hy)
  if home_distance > 1e-6 then
    local nx, ny = hx / home_distance, hy / home_distance
    local ahead = home_distance + step * (vx * nx + vy * ny)
    local push = ahead - leash
    if home_distance > leash then
      push = push + (home_distance - leash) * cfg.orbit_leash_return_gain
    end
    if push > 0 then
      local correction = push * cfg.orbit_leash_push_gain
      vx = vx - nx * correction
      vy = vy - ny * correction
    end
  end

  -- 二次归一化；若边界投影把向量抵消为零，就沿边界切向走（仍留在交战区）。
  length = math.sqrt(vx * vx + vy * vy)
  if length < 1e-6 then
    if home_distance > 1e-6 then
      vx, vy, length = -hy / home_distance, hx / home_distance, 1
    else
      vx, vy, length = tanx, tany, 1
    end
  else
    vx, vy = vx / length, vy / length
  end

  local gx, gy = px + vx * step, py + vy * step
  -- 最终硬夹紧：写出的目标点绝不越出交战圆。
  local ghx, ghy = gx - home.x, gy - home.y
  local gh2 = ghx * ghx + ghy * ghy
  if gh2 > leash * leash then
    local gh = math.sqrt(gh2)
    local scale = leash / gh
    gx, gy = home.x + ghx * scale, home.y + ghy * scale
  end

  local phase
  if error < -cfg.orbit_retreat_margin then
    phase = "evade"
  elseif error > cfg.orbit_approach_margin then
    phase = "approach"
  else
    phase = "orbit"
  end
  return gx, gy, phase, d
end

return M
