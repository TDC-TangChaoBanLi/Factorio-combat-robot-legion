--[[
  光束层：激光 / 电弧两种 weapon × 3 mk = 6 条隐藏 beam。

  使用原版 beam 交付：弹药物品（items.lua）的 action 里指定 beam，
  引擎在开火时生成光束并把 beam.action 里的伤害结算给目标。
  伤害 = A.gun_damage(weapon, mk)；与 ammo 的 ammo_category 配合，
  原版激光/电击伤害科技也会照常生效。

  外观来源：激光用 laser-beam，电弧用 electric-beam。
]]

local Models = require("config/models")
local B = require("config/balance")
local A = require("config/apply")

local SOURCE_BEAM = {
  laser = "laser-beam",
  arc   = "electric-beam",
}

local prototypes = {}

for weapon, source_name in pairs(SOURCE_BEAM) do
  local source = data.raw["beam"][source_name]
  if not source then
    log("[crot] WARNING: base beam prototype missing: " .. source_name)
  else
    for _, mk in ipairs(Models.MKS) do
      local prototype = util.table.deepcopy(source)
      prototype.name = Models.beam_name(weapon, mk)
      prototype.hidden = true

      -- 声音：上千架同时开火会非常吵，且每个音源都是开销
      prototype.working_sound = nil

      -- 把伤害改成配置值（原版 target_effects 第一项就是 damage）
      local delivery = prototype.action and prototype.action.action_delivery
      local target_effects = delivery and delivery.target_effects
      if target_effects and target_effects[1] then
        target_effects[1].damage = {
          amount = A.gun_damage(weapon, mk),
          type = B.guns[weapon].damage_type,
        }
      else
        log("[crot] WARNING: unexpected beam action structure for " .. source_name)
      end

      prototypes[#prototypes + 1] = prototype
    end
  end
end

data:extend(prototypes)
