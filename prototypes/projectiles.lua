--[[
  投掷物层。

  投掷管线（与原 CRO 一致）：
    胶囊 capsule_action -> projectile（本文件）-> target_effects 里的
    create-entity + trigger_created_entity -> control.lua 的 on_trigger_created_entity
    -> scripts/deploy.lua 注册 / 注入弹药 / 按最高 mk 换装。

  所以这里必须保留 create-entity；只做视觉的是指令器的投掷物。

  注意：胶囊物品不要再设 place_result，否则引擎会把它当建筑直接放下，
  跳过投掷与注册（本模组曾经踩过：无人机没有编组、没有弹药）。
]]

local sounds = require("__base__/prototypes/entity/sounds")

local capsule_smoke = {
  {
    name = "smoke-fast",
    deviation = { 0.15, 0.15 },
    frequency = 1,
    position = { 0, 0 },
    starting_frame = 3,
    starting_frame_deviation = 5,
    starting_frame_speed_deviation = 5,
  },
}

-- 三种无人机胶囊的投掷外观（只保留视觉，不再创建实体）
local drone_capsules = {
  {
    name = "defender-unit-capsule",
    entity = "defender-unit",
    image = "defender-capsule",
    w = 28, h = 20,
    sw = 26, sh = 20,
  },
  {
    name = "sentry-unit-capsule",
    entity = "sentry-unit",
    image = "distractor-capsule",
    w = 36, h = 30,
    sw = 40, sh = 26,
  },
  {
    name = "destroyer-unit-capsule",
    entity = "destroyer-unit",
    image = "destroyer-capsule",
    w = 42, h = 34,
    sw = 48, sh = 32,
  },
}

local prototypes = {}

for _, spec in ipairs(drone_capsules) do
  prototypes[#prototypes + 1] = {
    type = "projectile",
    name = spec.name,
    flags = { "not-on-map" },
    acceleration = 0.005,
    action = {
      type = "direct",
      action_delivery = {
        type = "instant",
        target_effects = {
          { type = "create-entity", entity_name = spec.entity, trigger_created_entity = true, show_in_tooltip = false },
          { type = "create-entity", entity_name = "explosion-hit" },
          { type = "play-sound", sound = sounds.throw_projectile },
        },
      },
    },
    light = { intensity = 0.5, size = 4 },
    enable_drawing_with_mask = true,
    animation = {
      layers = {
        {
          filename = "__base__/graphics/entity/combat-robot-capsule/" .. spec.image .. ".png",
          flags = { "no-crop" },
          frame_count = 1,
          width = spec.w,
          height = spec.h,
          priority = "high",
        },
        {
          filename = "__base__/graphics/entity/combat-robot-capsule/" .. spec.image .. "-mask.png",
          flags = { "no-crop" },
          frame_count = 1,
          width = spec.w,
          height = spec.h,
          priority = "high",
          apply_runtime_tint = true,
        },
      },
    },
    shadow = {
      filename = "__base__/graphics/entity/combat-robot-capsule/" .. spec.image .. "-shadow.png",
      flags = { "no-crop" },
      frame_count = 1,
      width = spec.sw,
      height = spec.sh,
      priority = "high",
    },
    smoke = capsule_smoke,
  }
end

-- 指令器投掷物（纯视觉）
prototypes[#prototypes + 1] = {
  type = "projectile",
  name = "crot-commander-projectile",
  flags = { "not-on-map" },
  acceleration = 0.005,
  action = {
    type = "direct",
    action_delivery = {
      type = "instant",
      target_effects = {
        { type = "create-entity", entity_name = "explosion-hit" },
      },
    },
  },
  light = { intensity = 0.5, size = 4 },
  enable_drawing_with_mask = true,
  animation = {
    layers = {
      {
        filename = "__base__/graphics/entity/combat-robot-capsule/distractor-capsule.png",
        flags = { "no-crop" },
        frame_count = 1,
        width = 36,
        height = 30,
        priority = "high",
      },
      {
        filename = "__base__/graphics/entity/combat-robot-capsule/distractor-capsule-mask.png",
        flags = { "no-crop" },
        frame_count = 1,
        width = 36,
        height = 30,
        priority = "high",
        apply_runtime_tint = true,
      },
    },
  },
  shadow = {
    filename = "__base__/graphics/entity/combat-robot-capsule/distractor-capsule-shadow.png",
    flags = { "no-crop" },
    frame_count = 1,
    width = 40,
    height = 26,
    priority = "high",
  },
  smoke = capsule_smoke,
}

data:extend(prototypes)
