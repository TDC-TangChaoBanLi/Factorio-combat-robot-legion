--[[
  作用：新增科技的成本 / 前置 / 科技包
  生效阶段：data（修改后必须重启）
  关联设置：无
  修改说明：原版 defender / distractor / destroyer 三项科技不在此定义，
            它们由 data-updates.lua 改写 effects 并恢复启用。
            这里的 count = 研究成本，ingredients = 科技包（数字为每轮消耗倍数）。
            无人机港沿用原版科技图标；MK2/MK3 使用 gen-art.py 读取原版三张无人机物品图标
            合成的“三角排列 + 右上角升级箭头角标”科技图标（256px，透明无背景/方框）。
]]

local Models = require("models")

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
  icon_base = Models.icon("crot-drone-upgrade-2.png"),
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
  icon_base = Models.icon("crot-drone-upgrade-3.png"),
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

-- 最大部署数量不再单开科技：基础读取原版 defender 的 researched，额外数量读取
-- follower-robot-count-1..5 的 researched / level（无限档已完成等级 = level - 5）。
-- 数量映射在 balance.lua 的 B.deploy。

return T
