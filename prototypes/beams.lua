--[[
  光束层：激光 / 电弧两种 weapon × 3 mk = 6 条 beam 原型，**仅作视觉**。

  为什么这里没有伤害：
    三种武器已改为 scripts/weapons.lua 里的"效果"——伤害由 A.gun_damage() 直接
    通过 LuaEntity.damage() 结算（走原版抗性），弹药与 gun 原型都已删除。
    beam 只负责画线，所以清空 action，避免脚本 create_entity 时意外造成伤害。

  外观来源：激光用 laser-beam，电弧用 electric-beam。
]]

local Models = require("config/models")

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

      -- 纯视觉：不挂 action（脚本创建时不会结算伤害）
      prototype.action = nil

      -- 声音：上千架同时开火会非常吵，且每个音源都是开销
      prototype.working_sound = nil

      prototypes[#prototypes + 1] = prototype
    end
  end
end

data:extend(prototypes)
