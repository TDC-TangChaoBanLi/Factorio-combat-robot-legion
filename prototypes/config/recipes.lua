--[[
  作用：配方表（材料 / 工时）
  生效阶段：data（修改后必须重启）
  关联设置：crot-recipe-cost-multiplier（材料数量倍率，向上取整，最小 1）
  修改说明：三张无人机配方的材料与工时 = 原版同名配方，只把产物换成本 mod 胶囊。
            原版基准（base/prototypes/recipe.lua）：
              defender-capsule   穿甲弹匣×3 + 电子电路×3 + 铁齿轮×3, 8s
              distractor-capsule defender-capsule×4 + 高级电路×3, 15s
              destroyer-capsule  distractor-capsule×4 + 速度模块×1, 15s
            result 字段是"产物物品名"；工时单位秒。 ]]

local R = {}

R["defender-unit"] = {
  energy_required = 8,
  ingredients = {
    { type = "item", name = "piercing-rounds-magazine", amount = 3 },
    { type = "item", name = "electronic-circuit",       amount = 3 },
    { type = "item", name = "iron-gear-wheel",          amount = 3 },
  },
  result = "defender-unit-capsule",
}

R["sentry-unit"] = {
  energy_required = 15,
  ingredients = {
    { type = "item", name = "defender-unit-capsule", amount = 4 },
    { type = "item", name = "advanced-circuit",      amount = 3 },
  },
  result = "sentry-unit-capsule",
}

R["destroyer-unit"] = {
  energy_required = 15,
  ingredients = {
    { type = "item", name = "sentry-unit-capsule", amount = 4 },
    { type = "item", name = "speed-module",        amount = 1 },
  },
  result = "destroyer-unit-capsule",
}

--[[ 以下两项的成品原型分别在阶段 2（指令器物品）与阶段 4（港口建筑）实现。
     在它们的原型就绪前，用 stage 字段把配方暂时压下；实现后把 stage 改成 0。 ]]
R["crot-drone-port"] = {
  stage = 0,
  energy_required = 20,
  ingredients = {
    { type = "item", name = "steel-plate",        amount = 15 },
    { type = "item", name = "electronic-circuit", amount = 10 },
    { type = "item", name = "advanced-circuit",   amount = 5 },
    { type = "item", name = "battery",            amount = 4 },
  },
  result = "crot-drone-port",
}

R["crot-drone-commander"] = {
  stage = 0,
  energy_required = 5,
  ingredients = {
    { type = "item", name = "iron-plate",         amount = 5 },
    { type = "item", name = "electronic-circuit", amount = 3 },
  },
  result = "crot-drone-commander",
}

return R
