--[[
  武器层：3 种枪 × 3 个 mk = 9 把隐藏 gun 原型。
  伤害数值全部来自 config/balance.lua × config/apply.lua 的合成结果，本文件不写字面量。
    - 机枪：projectile 类型，伤害直接写在枪上
    - 激光 / 电弧：beam 类型，真实伤害写在对应的 beam 原型（见 beams.lua），
      枪统一 damage_modifier = 1，避免"伤害数字散落两处"
  三把枪都设 ammo_consumption_modifier = 0（弹药用不消耗），
  但仍需要对应 ammo_category 的物品占位（见 items.lua）。
]]

local Models = require("config/models")
local B = require("config/balance")
local A = require("config/apply")

local sounds = require("__base__/prototypes/entity/sounds")

-- 图标：原版对应武器/装备图标 + 无人机角标（与原版画风一致）
local ELECTRIC_ICON = (data.raw["item"]["tesla-turret"] or data.raw["item"]["discharge-defense-equipment"]).icon
local ICON = {
  mg    = "__base__/graphics/icons/submachine-gun.png",
  laser = "__base__/graphics/icons/laser-turret.png",
  arc   = ELECTRIC_ICON,
}

local prototypes = {}

for _, weapon in ipairs(Models.WEAPONS) do
  local spec = B.guns[weapon]
  for _, mk in ipairs(Models.MKS) do
    local attack_parameters

    if spec.kind == "projectile" then
      attack_parameters = {
        type = "projectile",
        cooldown = spec.cooldown,
        cooldown_deviation = 0.2,
        projectile_center = { 0, 1 },
        projectile_creation_distance = 0.6,
        range = spec.range,
        ammo_category = spec.ammo_category,
        ammo_consumption_modifier = 0,
        sound = sounds.defender_gunshot,
        ammo_type = {
          category = spec.ammo_category,
          ammo_consumption_modifier = 0,
          action = {
            type = "direct",
            action_delivery = {
              type = "instant",
              source_effects = {
                { type = "create-explosion", entity_name = "explosion-gunshot-small" },
              },
              target_effects = {
                { type = "create-entity", entity_name = "explosion-hit" },
                {
                  type = "damage",
                  damage = { amount = A.gun_damage(weapon, mk), type = spec.damage_type },
                },
              },
            },
          },
        },
      }
    else
      attack_parameters = {
        type = "beam",
        cooldown = spec.cooldown,
        cooldown_deviation = 0.2,
        projectile_center = { 0, 1 },
        projectile_creation_distance = 0.6,
        range = spec.range,
        range_mode = "center-to-bounding-box",
        damage_modifier = 1,
        ammo_category = spec.ammo_category,
        ammo_consumption_modifier = 0,
        sound = make_laser_sounds(),
        ammo_type = {
          category = spec.ammo_category,
          action = {
            type = "direct",
            action_delivery = {
              type = "beam",
              beam = Models.beam_name(weapon, mk),
              max_length = spec.range + 6,
              duration = 20,
            },
          },
        },
      }
    end

    prototypes[#prototypes + 1] = {
      type = "gun",
      name = Models.gun_name(weapon, mk),
      icons = Models.item_icons(ICON[weapon], Models.BADGE.drone),
      hidden = true,
      subgroup = "gun",
      order = "z[crot]-" .. weapon .. "-" .. mk,
      stack_size = 1,
      attack_parameters = attack_parameters,
    }
  end
end

data:extend(prototypes)
