--[[
  数量池：按"势力 + 地表"统计已部署无人机，并计算上限。

  上限公式（docs 第 8 章）：
      池上限 = (crot-capacity-1..6 的科技值之和 + 无限科技等级 × 每级步长) × crot-capacity-multiplier
               + crot-follower-coefficient × force.maximum_following_robot_count

  为什么不用 maximum_following_robot_count 直接封顶：
  那是给"临时护航机器人"用的，本 mod 的无人机是永久单位，需要独立池；
  但仍保留该值作为系数项，这样任何修改跟随数的模组都会自动放大本 mod 上限。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")

local M = {}

local function global_number(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

local function startup_number(name, default)
  local setting = settings.startup[name]
  if setting and type(setting.value) == "number" then return setting.value end
  return default
end

--- 科技提供的"基础容量"（未乘倍率）
function M.tech_value(force)
  local total = 0

  for i = 1, #B.capacity do
    local tech = force.technologies["crot-capacity-" .. i]
    if tech and tech.researched then
      total = total + B.capacity[i]
    end
  end

  local infinite = force.technologies["crot-capacity-inf"]
  if infinite and infinite.researched then
    total = total + infinite.level * B.capacity_infinite_step
  end

  return total
end

--- 当前势力的池上限
function M.limit(force)
  local multiplier = startup_number("crot-capacity-multiplier", 1.0)
  local coefficient = global_number("crot-follower-coefficient", Runtime.follower_coefficient)
  local followers = force.maximum_following_robot_count or 0

  local value = M.tech_value(force) * multiplier + coefficient * followers
  return math.max(0, math.floor(value))
end

--- 已部署数量（按势力 + 地表）
function M.count(force_name, surface_index)
  local by_force = storage.crot.count[force_name]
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
  return M.count(force.name, surface.index) < M.limit(force)
end

return M
