--[[
  投掷物层。

  重要变更（相对 CRO）：
    原版 CRO 的胶囊投掷物用 target_effects = create-entity 直接把无人机"变"出来，
    但那样无法按"已研究的最高 mk"选择原型、也拿不到投掷者的 last_user。
    所以这里把 create-entity 去掉：投掷物只负责视觉与落地反馈，
    真正的生成在 scripts/deploy.lua 的 on_player_used_capsule 里完成。

  指令器的投掷物同理，只做视觉；模式选择在 scripts/commander.lua。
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
