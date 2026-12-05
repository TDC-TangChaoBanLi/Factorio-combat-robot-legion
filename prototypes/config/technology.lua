--[[
  作用：新增科技的成本 / 前置 / 科技包
  生效阶段：data（修改后必须重启）
  关联设置：无
  修改说明：原版 defender / distractor / destroyer 三项科技不在此定义，
            它们由 data-updates.lua 改写 effects 并恢复启用。
            这里的 count = 研究成本，ingredients = 科技包（数字为每轮消耗倍数）。
]]

local T = {}

-- 无人机港
T["crot-drone-port"] = {
  icon = "__base__/graphics/technology/logistic-robotics.png",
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
  icon = "__base__/graphics/technology/worker-robot-speed.png",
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
  icon = "__base__/graphics/technology/worker-robot-speed.png",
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

return T
