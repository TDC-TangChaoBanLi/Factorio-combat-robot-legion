--[[
  物品层：
    - 9 个隐藏 item-with-entity-data（让蓝图能记住具体机型 + mk）
    - 2 个隐藏弹药物品（激光 / 电弧枪需要对应 ammo_category 的弹药占位）
    - 一个物品子分组
  图标策略：原版基础图标 + 无人机角标（mk2/mk3 用数字角标）。
  胶囊本体在 prototypes/capsules.lua，配方在 prototypes/recipes.lua。
]]

local Models = require("config/models")

-- 原版战斗机器人图标（120×64 mip 图集，icon_size = 64）
local BASE_ICON = {
  defender  = "__base__/graphics/icons/defender.png",
  sentry    = "__base__/graphics/icons/distractor.png",
  destroyer = "__base__/graphics/icons/destroyer.png",
}

local subgroup = {
  type = "item-subgroup",
  name = "crot-drone",
  group = "combat",
  order = "z[combatrobot]",
}

local prototypes = { subgroup }

-- 隐藏占位物品：9 个
for _, model in ipairs(Models.MODELS) do
  for _, mk in ipairs(Models.MKS) do
    local entity_name = Models.entity_name(model, mk)
    prototypes[#prototypes + 1] = {
      type = "item-with-entity-data",
      name = Models.hidden_item_name(model, mk),
      icons = Models.item_icons(BASE_ICON[model],
        (mk ~= "mk1") and Models.BADGE[mk] or nil),
      hidden = true,
      subgroup = "crot-drone",
      order = "a-" .. model .. "-" .. mk,
      place_result = entity_name,
      stack_size = 1,
    }
  end
end

-- 弹药：已移除。三种武器改为 scripts/weapons.lua 里的"效果"（直接结算伤害 +
-- 光束/枪口特效），不再需要任何弹药物品或 ammo_category 占位。

-- 指令器（对地投掷 -> 弹窗选模式）
prototypes[#prototypes + 1] = {
  type = "capsule",
  name = Models.COMMANDER,
  icons = Models.item_icons("__base__/graphics/icons/spidertron-remote.png",
    Models.BADGE.drone),
  subgroup = "crot-drone",
  order = "b-commander",
  stack_size = 10,
  capsule_action = {
    type = "throw",
    attack_parameters = {
      type = "projectile",
      activation_type = "throw",
      ammo_category = "capsule",
      projectile_creation_distance = 0.6,
      cooldown = 30,
      range = 50,
      ammo_type = {
        category = "capsule",
        target_type = "position",
        action = {
          {
            type = "direct",
            action_delivery = {
              type = "projectile",
              projectile = "crot-commander-projectile",
              starting_speed = 0.3,
            },
          },
        },
      },
    },
  },
}

data:extend(prototypes)
