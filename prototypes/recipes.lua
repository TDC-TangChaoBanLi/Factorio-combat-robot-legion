--[[
  配方层：把 config/recipes.lua 的配方表展开成原型。
  材料数量经过 crot-recipe-cost-multiplier 缩放（向上取整，最小 1），
  因此默认 1.0 时与上表 / 原版完全一致。
]]

local R = require("config/recipes")
local A = require("config/apply")

-- 固定顺序生成，保证原型顺序可复现
local names = {}
for name in pairs(R) do names[#names + 1] = name end
table.sort(names)

local prototypes = {}

for _, name in ipairs(names) do
  local spec = R[name]

  -- stage 字段用于"成品原型还没实现"的过渡期；0 / nil 表示现在就注册
  if spec.stage and spec.stage > 0 then
    log("[crot] recipe '" .. name .. "' deferred to stage " .. spec.stage)
  else
    local ingredients = {}
    for _, ingredient in ipairs(spec.ingredients) do
      ingredients[#ingredients + 1] = {
        type = "item",
        name = ingredient.name,
        amount = A.recipe_amount(ingredient.amount),
      }
    end

    prototypes[#prototypes + 1] = {
      type = "recipe",
      name = name,
      enabled = false,
      energy_required = spec.energy_required,
      ingredients = ingredients,
      results = {
        { type = "item", name = spec.result, amount = 1 },
      },
    }
  end
end

data:extend(prototypes)
