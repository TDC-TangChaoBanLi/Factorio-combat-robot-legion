--[[
  物品层：
    - 9 个隐藏 item-with-entity-data（让蓝图能记住具体机型 + mk）
    - 9 个隐藏弹药（3 武器 × 3 mk；gun 不消耗，只决定这一发的效果）
    - 一个物品子分组
  图标策略：原版基础图标 + 无人机角标（mk2/mk3 用数字角标）。
  胶囊本体在 prototypes/capsules.lua，配方在 prototypes/recipes.lua。
]]

local Models = require("config/models")
local B = require("config/balance")
local A = require("config/apply")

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
      icons = Models.item_icons(BASE_ICON[model]),
      hidden = true,
      subgroup = "crot-drone",
      order = "a-" .. model .. "-" .. mk,
      place_result = entity_name,
      stack_size = 1,
    }
  end
end

-- 隐藏弹药：每种武器 × 每个 mk 一份。弹药永不消耗，只负责"这一发是什么效果"。
-- mg 用 instant 伤害 + 枪口/命中特效；laser/arc 用 beam 交付（伤害在 beam 里）。
local AMMO_ICON = {
  mg    = Models.icon("ammo-mg-gray.png"),
  laser = Models.icon("ammo-laser-gray.png"),
  arc   = Models.icon("ammo-arc-gray.png"),
}

local function ammo_action(weapon, mk)
  if B.guns[weapon].kind == "beam" then
    return {
      type = "direct",
      action_delivery = {
        type = "beam",
        beam = Models.beam_name(weapon, mk),
        max_length = 30,
        duration = 20,
      },
    }
  end

  return {
    type = "direct",
    action_delivery = {
      type = "instant",
      source_effects = {
        { type = "create-explosion", entity_name = "explosion-gunshot" },
      },
      target_effects = {
        {
          type = "create-entity",
          entity_name = "explosion-hit",
          offsets = { { 0, 1 } },
          offset_deviation = { { -0.5, -0.5 }, { 0.5, 0.5 } },
        },
        {
          type = "damage",
          damage = {
            amount = A.gun_damage(weapon, mk),
            type = B.guns[weapon].damage_type,
          },
        },
      },
    },
  }
end

for _, weapon in ipairs(Models.WEAPONS) do
  for _, mk in ipairs(Models.MKS) do
    prototypes[#prototypes + 1] = {
      type = "ammo",
      name = Models.ammo_name(weapon, mk),
      icons = {
        { icon = AMMO_ICON[weapon], icon_size = 64 },
        Models.item_badge("crot-badge-drone-gray.png"),
      },
      hidden = true,
      subgroup = "ammo",
      order = "z[crot]-" .. weapon .. "-" .. mk,
      ammo_category = B.guns[weapon].ammo_category,
      magazine_size = 1,
      stack_size = 1,
      ammo_type = {
        category = B.guns[weapon].ammo_category,
        action = ammo_action(weapon, mk),
      },
    }
  end
end

-- 指令器（选择工具）：左键只点选/框选无人机；右键才选点
prototypes[#prototypes + 1] = {
  type = "selection-tool",
  name = Models.COMMANDER,
  icons = Models.item_icons("__base__/graphics/icons/artillery-targeting-remote.png"),
  subgroup = "crot-drone",
  order = "b-commander",
  stack_size = 1,
  hidden = true,
  -- 和原版蜘蛛遥控器一样：不占背包，只从快捷栏生成到光标
  flags = { "not-stackable", "only-in-cursor", "spawnable", "always-show",
    "excluded-from-character-lift-weight" },
  select = {
    border_color = { 0.35, 0.65, 1.0 },
    -- 只选实体，不要 any-tile：左键框选不再把地面/建筑标成选区。
    -- entity_filters 把候选限制为本模组 9 种无人机。
    mode = { "any-entity" },
    entity_filters = Models.all_entity_names(),
    cursor_box_type = "entity",
  },
  alt_select = {
    border_color = { 1.0, 0.70, 0.25 },
    -- Shift+左键的备用选点入口；主路径是下面的 reverse_select（右键）。
    mode = { "any-tile" },
    cursor_box_type = "entity",
  },
  reverse_select = {
    border_color = { 1.0, 0.35, 0.30 },
    -- Factorio 的右键是 reverse_select（on_player_reverse_selected_area），
    -- 不是 alt_select（alt 默认是 Shift+左键）。any-tile 让单击地面也触发。
    mode = { "any-tile" },
    cursor_box_type = "entity",
  },
}

data:extend(prototypes)
