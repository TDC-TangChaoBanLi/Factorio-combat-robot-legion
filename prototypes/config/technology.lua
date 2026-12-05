--[[
  作用：新增科技的成本 / 前置 / 科技包
  生效阶段：data（修改后必须重启）
  关联设置：无
  修改说明：原版 defender / distractor / destroyer 三项科技不在此定义，
            它们由 data-updates.lua 改写 effects 并恢复启用。
            这里的 count = 研究成本，ingredients = 科技包（数字为每轮消耗倍数）。
            图标统一用"原版科技图标 + 无人机角标"，由 prototypes/technology.lua 合成。
]]

local T = {}

-- 无人机港
T["crot-drone-port"] = {
  icon_base = "__base__/graphics/technology/robotics.png",
  count = 250,
  time = 30,
  ingredients = {
    { "automation-science-pack", 1 },
    { "logistic-science-pack",   1 },
    { "chemical-science-pack",   1 },
    { "military-science-pack",   1 },
  },
  prerequisites = { "distractor", "automation-2" },
}

-- mk2
T["crot-drone-upgrade-2"] = {
  icon_base = "__base__/graphics/technology/spidertron.png",
  count = 500,
  time = 45,
  ingredients = {
    { "automation-science-pack", 1 },
    { "logistic-science-pack",   1 },
    { "chemical-science-pack",   1 },
    { "military-science-pack",   1 },
    { "utility-science-pack",    1 },
  },
  prerequisites = { "destroyer", "utility-science-pack" },
}

-- mk3
T["crot-drone-upgrade-3"] = {
  icon_base = "__base__/graphics/technology/spidertron.png",
  count = 1500,
  time = 60,
  ingredients = {
    { "automation-science-pack", 1 },
    { "logistic-science-pack",   1 },
    { "chemical-science-pack",   1 },
    { "military-science-pack",   1 },
    { "utility-science-pack",    1 },
    { "production-science-pack", 1 },
  },
  prerequisites = { "crot-drone-upgrade-2", "production-science-pack" },
}

--[[ ===== 数量池科技 =====
     第 i 档对应 balance.capacity[i]；无限档每级 +balance.capacity_infinite_step。
     效果全部由脚本读取 researched / level 计算，不使用科技 effects。
     图标沿用原版 follower-robots 科技图标 + 无人机角标（与原版跟随数科技一致）。 ]]
local capacity_icon = "__base__/graphics/technology/follower-robots.png"
local capacity_packs = {
  { "automation-science-pack", 1 },
  { "logistic-science-pack",   1 },
}
local capacity_packs_mid = {
  { "automation-science-pack", 1 },
  { "logistic-science-pack",   1 },
  { "chemical-science-pack",   1 },
  { "military-science-pack",   1 },
}
local capacity_packs_high = {
  { "automation-science-pack", 1 },
  { "logistic-science-pack",   1 },
  { "chemical-science-pack",   1 },
  { "military-science-pack",   1 },
  { "utility-science-pack",    1 },
  { "production-science-pack", 1 },
}

local capacity_costs = { 100, 200, 300, 500, 750, 1000 }
for i = 1, 6 do
  local packs = capacity_packs
  if i >= 3 and i <= 4 then packs = capacity_packs_mid end
  if i >= 5 then packs = capacity_packs_high end
  T["crot-capacity-" .. i] = {
    icon_base = capacity_icon,
    count = capacity_costs[i],
    time = 30,
    ingredients = packs,
    prerequisites = (i == 1) and { "defender" } or { "crot-capacity-" .. (i - 1) },
  }
end

T["crot-capacity-inf"] = {
  icon_base = capacity_icon,
  infinite = true,
  count_formula = "1000*L",
  time = 60,
  ingredients = capacity_packs_high,
  prerequisites = { "crot-capacity-6" },
}

return T
