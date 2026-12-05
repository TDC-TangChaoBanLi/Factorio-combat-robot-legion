--[[
  枪械层：3 把隐藏 gun（mg / laser / arc），交给引擎自动索敌与开火。

  为什么是 gun + 隐藏弹药：
    spider-vehicle 的武器必须是 gun 原型，gun 又必须从 spider_ammo 里取对应
    ammo_category 的弹药物品；不存在"无弹药的原版枪"。所以用 3 把隐藏 gun +
    9 个隐藏弹药（每武器 × mk），gun 的 ammo_consumption_modifier = 0，
    弹药永远不会被消耗，但引擎会正常索敌、开火、生成弹道/光束特效。

  伤害不在 gun 上：每发效果由对应 mk 的弹药物品决定（见 items.lua / beams.lua），
  这样 mk2/mk3 的伤害不会被原版弹药的固定伤害覆盖。
]]

local Models = require("config/models")
local B = require("config/balance")

local ICON = {
  mg    = "__base__/graphics/icons/submachine-gun.png",
  laser = "__base__/graphics/icons/laser-turret.png",
  arc   = "__base__/graphics/icons/discharge-defense-equipment.png",
}

local prototypes = {}

for _, weapon in ipairs(Models.WEAPONS) do
  local spec = B.guns[weapon]
  prototypes[#prototypes + 1] = {
    type = "gun",
    name = Models.gun_name(weapon),
    icons = Models.item_icons(ICON[weapon], Models.BADGE.drone),
    hidden = true,
    subgroup = "gun",
    order = "z[crot]-" .. weapon,
    stack_size = 1,
    attack_parameters = {
      type = (spec.kind == "beam") and "beam" or "projectile",
      ammo_category = spec.ammo_category,
      cooldown = spec.cooldown,
      range = spec.range,
      ammo_consumption_modifier = 0,
    },
  }
end

data:extend(prototypes)
