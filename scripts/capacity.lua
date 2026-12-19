--[[
  最大无人机部署数量 + follow 名额。

  部署上限（独立于 follow 名额）按"势力 + 地表"计数：
      部署上限 = floor(
          ((defender 已研究 ? base : 0) + Σ follower-robot-count-1..4 的加成
                + (follower-robot-count-5 等级 - 5) × 每级加成)
          × crot-capacity-multiplier )

  基础 base 由原版 defender 科技提供（同原版该科技给最大跟随名额 +4）；
  原版 follower-robot-count 科技既是"跟随数量"来源，也是额外最大部署数量来源；
  不再创建 crot-capacity-* 科技，也不再拿 maximum_following_robot_count 当部署上限。
]]

local B = require("prototypes/config/balance")

local M = {}

local function startup_number(name, default)
  local setting = settings.startup[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

--- 科技提供的"基础容量"（未乘倍率）
function M.tech_value(force)
  local total = 0

  -- 基础部署数量来自原版 defender 科技；未研究时没有白送的基础池。
  local defender = force.technologies["defender"]
  if defender and defender.researched then
    total = total + (B.deploy.base or 0)
  end

  for level = 1, 4 do
    local tech = force.technologies["follower-robot-count-" .. level]
    if tech and tech.researched then
      total = total + (B.deploy.follower[level] or 0)
    end
  end

  local infinite = force.technologies["follower-robot-count-5"]
  if infinite then
    -- LuaTechnology.level 从科技名后缀开始（follower-robot-count-5 的初始 level=5）；
    -- 每完成一次无限研究 level+1。所以已完成的无限等级数 = level - 5，
    -- 不能直接用 level 乘，否则未研究会白送 5 级并吃掉预算。
    local completed_levels = math.max(0, (infinite.level or 5) - 5)
    total = total + completed_levels * B.deploy.follower_infinite_step
  end

  return total
end

--- 当前势力的最大无人机部署数量（与 follow 名额独立）
function M.deploy_limit(force)
  local multiplier = startup_number("crot-capacity-multiplier", 1.0)
  return math.max(0, math.floor(M.tech_value(force) * multiplier))
end

-- 兼容旧调用；新代码用 deploy_limit。
M.limit = M.deploy_limit

--- 已部署数量（按势力 + 地表）
function M.count(force_name, surface_index)
  local by_force = storage.crot.count and storage.crot.count[force_name]
  if not by_force then return 0 end
  return by_force[surface_index] or 0
end

function M.add(force_name, surface_index, delta)
  local by_force = storage.crot.count[force_name]
  if not by_force then
    by_force = {}
    storage.crot.count[force_name] = by_force
  end
  by_force[surface_index] = math.max(0, (by_force[surface_index] or 0) + delta)
end

--- 是否还能再部署一架
function M.has_room(force, surface)
  return M.count(force.name, surface.index) < M.deploy_limit(force)
end

-- ============================================================
-- 跟随模式限制（原版 maximum_following_robot_count，按玩家分别计数）
-- ============================================================

--- 原版跟随上限；科技/模组修改 force 属性后自动生效。
function M.follow_limit(force)
  return math.max(0, force.maximum_following_robot_count or 0)
end

--- 某玩家当前 follow 模式的无人机数量；exclude 用于"正在切换的这架"。
function M.follow_count(player_index, exclude_unit_number)
  local count = 0
  for unit_number, record in pairs(storage.crot.drone) do
    if record.player_index == player_index
      and record.mode == "follow"
      and unit_number ~= exclude_unit_number then
      count = count + 1
    end
  end
  return count
end

--- 该玩家是否还能让一架无人机进入 follow；exclude 是即将切换的那架。
function M.can_follow(player, exclude_unit_number)
  if not (player and player.valid) then return false end
  return M.follow_count(player.index, exclude_unit_number) < M.follow_limit(player.force)
end

return M
