--[[
  光束层：激光 / 电弧两种 weapon × 3 个 mk = 6 条隐藏 beam 原型。

  为什么要自定义 beam 而不是复用原版 laser-beam / electric-beam：
    原版 beam 的伤害是写死在原型里的（laser-beam 固定 10 激光），
    枪上只能靠 damage_modifier 间接缩放 —— 那样"配置里的 12"和
    "实际打出的伤害"就永远对不上，违反单一数据源原则。
    这里直接克隆原版 beam 的完整外观，只替换伤害数字，
    保证 balance.lua 里写多少就打多少。

  伤害 = A.gun_damage(weapon, mk)，与 guns.lua 里枪的 damage_modifier = 1 相乘后即最终值。
]]

local Models = require("config/models")
local B = require("config/balance")
local A = require("config/apply")

-- 外观来源：激光用 laser-beam，电弧用 electric-beam
local SOURCE_BEAM = {
  laser = "laser-beam",
  arc   = "electric-beam",
}

local prototypes = {}

for _, weapon in ipairs({ "laser", "arc" }) do
  local source = data.raw["beam"][SOURCE_BEAM[weapon]]
  if not source then
    log("[crot] WARNING: base beam prototype missing: " .. SOURCE_BEAM[weapon])
  else
    for _, mk in ipairs(Models.MKS) do
      local prototype = util.table.deepcopy(source)
      prototype.name = Models.beam_name(weapon, mk)
      prototype.hidden = true

      -- 声音：上千架同时开火会非常吵，且每个音源都是开销
      prototype.working_sound = nil

      -- 替换伤害（原版 target_effects 是 { {type="damage", ...} }）
      local delivery = prototype.action and prototype.action.action_delivery
      local target_effects = delivery and delivery.target_effects
      if target_effects and target_effects[1] then
        target_effects[1].damage = {
          amount = A.gun_damage(weapon, mk),
          type = B.guns[weapon].damage_type,
        }
      else
        log("[crot] WARNING: unexpected beam action structure for " .. SOURCE_BEAM[weapon])
      end

      prototypes[#prototypes + 1] = prototype
    end
  end
end

data:extend(prototypes)
