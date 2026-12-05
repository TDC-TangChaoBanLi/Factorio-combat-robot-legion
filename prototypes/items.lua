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

-- 弹药占位：不消耗，只需要"在对应 ammo_category 插槽里存在"。
-- 图标按用户要求：原版弹夹 / 激光 / 电击类图标 + 无人机角标。
local ELECTRIC_ICON = (data.raw["item"]["tesla-turret"] or data.raw["item"]["discharge-defense-equipment"]).icon
local LASER_ICON = data.raw["item"]["laser-turret"].icon

local ammo = {
  {
    name = Models.ammo.laser,
    ammo_category = "laser",
    icon = LASER_ICON,
    beam = Models.beam_name("laser", "mk1"),
    order = "z[crot]-a[laser]",
  },
  {
    name = Models.ammo.electric,
    ammo_category = "electric",
    icon = ELECTRIC_ICON,
    beam = Models.beam_name("arc", "mk1"),
    order = "z[crot]-b[beam]",
  },
}

for _, spec in ipairs(ammo) do
  prototypes[#prototypes + 1] = {
    type = "ammo",
    name = spec.name,
    icons = Models.item_icons(spec.icon or ELECTRIC_ICON, Models.BADGE.drone),
    hidden = true,
    subgroup = "ammo",
    order = spec.order,
    ammo_category = spec.ammo_category,
    magazine_size = 1,
    stack_size = 1,
    ammo_type = {
      category = spec.ammo_category,
      action = {
        type = "direct",
        action_delivery = {
          type = "beam",
          beam = spec.beam,
          max_length = 30,
          duration = 20,
        },
      },
    },
  }
end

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
