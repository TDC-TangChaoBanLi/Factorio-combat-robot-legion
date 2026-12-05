--[[
  科技层：只创建"新增"的三项科技。
  原版 defender / distractor / destroyer 三项不在这里重定义，
  它们的解锁效果在 data-final-fixes.lua 里被换成我们的配方。

  mk2 / mk3 科技不需要 effects —— 脚本读取
  force.technologies["crot-drone-upgrade-N"].researched 决定生成与换装。
]]

local T = require("config/technology")
local Models = require("config/models")

-- 需要挂 unlock-recipe 效果的科技
local UNLOCK = {
  [Models.TECH.port] = Models.DRONE_PORT,
}

local names = {}
for name in pairs(T) do names[#names + 1] = name end
table.sort(names)

local prototypes = {}

for _, name in ipairs(names) do
  local spec = T[name]

  local effects = {}
  if UNLOCK[name] and data.raw["recipe"][UNLOCK[name]] then
    effects[#effects + 1] = { type = "unlock-recipe", recipe = UNLOCK[name] }
  end

  prototypes[#prototypes + 1] = {
    type = "technology",
    name = name,
    icon = spec.icon,
    icon_size = 256,
    effects = effects,
    prerequisites = spec.prerequisites,
    unit = {
      count = spec.count,
      time = spec.time,
      ingredients = spec.ingredients,
    },
    order = "crot-" .. name,
  }
end

data:extend(prototypes)
