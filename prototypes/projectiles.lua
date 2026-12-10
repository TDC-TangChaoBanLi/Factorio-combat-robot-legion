--[[
  投掷物层。

  投掷管线（与原 CRO 一致）：
    胶囊 capsule_action -> projectile（本文件）-> target_effects 里的
    create-entity + trigger_created_entity -> control.lua 的 on_trigger_created_entity
    -> scripts/deploy.lua 注册 / 注入弹药 / 按最高 mk 换装。

  所以部署投掷物必须保留 create-entity；只做视觉的是指令器的投掷物。

  召回投掷物：
    不能用同一个部署投掷物，否则落地会 create-entity 出一架临时无人机，
    只能靠 on_trigger_created_entity 的 source 身份去销毁，容易留下复制无人机。
    这里为每个机型 × 目标类型生成一个专用投掷物：落地只触发 script 效果
    （on_script_trigger_effect），不创建任何实体。召回胶囊由 control 层直接结算。

  注意：胶囊物品不要再设 place_result，否则引擎会把它当建筑直接放下，
  跳过投掷与注册（本模组曾经踩过：无人机没有编组、没有弹药）。
]]

local sounds = require("__base__/prototypes/entity/sounds")
local Models = require("config/models")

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
    model = "defender",
    name = Models.capsule.defender,
    entity = "defender-unit",
    image = "defender-capsule",
    w = 28, h = 20,
    sw = 26, sh = 20,
  },
  {
    model = "sentry",
    name = Models.capsule.sentry,
    entity = "sentry-unit",
    image = "distractor-capsule",
    w = 36, h = 30,
    sw = 40, sh = 26,
  },
  {
    model = "destroyer",
    name = Models.capsule.destroyer,
    entity = "destroyer-unit",
    image = "destroyer-capsule",
    w = 42, h = 34,
    sw = 48, sh = 32,
  },
}

local function make_projectile(name, spec, target_effects)
  return {
    type = "projectile",
    name = name,
    flags = { "not-on-map" },
    acceleration = 0.005,
    action = {
      type = "direct",
      action_delivery = {
        type = "instant",
        target_effects = target_effects,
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

local prototypes = {}

for _, spec in ipairs(drone_capsules) do
  -- 部署投掷物：落地创建无人机，由 on_trigger_created_entity 注册。
  prototypes[#prototypes + 1] = make_projectile(spec.name, spec, {
    { type = "create-entity", entity_name = spec.entity, trigger_created_entity = true, show_in_tooltip = false },
    { type = "create-entity", entity_name = "explosion-hit" },
    { type = "play-sound", sound = sounds.throw_projectile },
  })

  -- 召回投掷物：落地只触发脚本事件，绝不创建无人机。
  for _, target_kind in ipairs(Models.RECALL_TARGET_KINDS) do
    prototypes[#prototypes + 1] = make_projectile(
      Models.recall_projectile(spec.model, target_kind),
      spec,
      {
        { type = "script", effect_id = Models.recall_effect_id(spec.model, target_kind) },
        { type = "create-entity", entity_name = "explosion-hit" },
        { type = "play-sound", sound = sounds.throw_projectile },
      }
    )
  end
end

data:extend(prototypes)
