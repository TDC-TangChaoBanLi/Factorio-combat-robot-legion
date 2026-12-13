--[[
  目标校验的纯 Lua 单测（LuaJIT，不碰 Factorio API）。

  背景：Rampant, fixed 的酸液/火焰是 fire 类型：health = nil、带 not-on-map，
  引擎本身不可攻击；但它们的持续伤害会触发 on_entity_damaged（cause 为空）。
  目标集合里只要混进这种"效果实体"，无人机就会对着火堆/酸液交战。
]]

local Spec = require("tests.unit.spec")

--- 最小实体桩：只实现目标校验会读到的字段/方法。
local function mock(kind, force, health, flags)
  return {
    valid = true,
    type = kind,
    health = health,
    force = { name = force },
    has_flag = function(flag) return (flags and flags[flag]) or false end,
  }
end

return {
  run = function()
    local Targeting = require("scripts.targeting")
    local T = Spec.new("targeting/valid-target")

    -- 正常敌人
    T:truthy(Targeting.is_valid_target(mock("unit", "enemy", 10), Targeting.COMBAT_ENEMY_TYPE_SET),
      "enemy unit with health is a valid combat target")
    T:truthy(Targeting.is_valid_target(mock("turret", "enemy", 200), Targeting.ATTACK_BUILDING_TYPE_SET),
      "enemy turret is a valid attack target")
    T:truthy(Targeting.is_valid_target(mock("unit-spawner", "enemy", 350), Targeting.ATTACK_BUILDING_TYPE_SET),
      "enemy spawner is a valid attack target")

    -- 无效：nil / 势力 / 生命值 / 类型集合
    T:truthy(not Targeting.is_valid_target(nil), "nil is not a valid target")
    T:truthy(not Targeting.is_valid_target(mock("unit", "player", 10), Targeting.COMBAT_ENEMY_TYPE_SET),
      "player unit is not a valid target")
    T:truthy(not Targeting.is_valid_target(mock("unit", "enemy", 0), Targeting.COMBAT_ENEMY_TYPE_SET),
      "0-health entity is not a valid target")
    T:truthy(not Targeting.is_valid_target(mock("unit", "enemy", 10), Targeting.ATTACK_BUILDING_TYPE_SET),
      "unit must not be an attack-building target")

    -- 效果实体：fire 没有生命值、带 not-on-map
    T:truthy(not Targeting.is_valid_target(
      mock("fire", "enemy", nil, { ["not-on-map"] = true }), Targeting.COMBAT_ENEMY_TYPE_SET),
      "fire is not a valid target")
    T:truthy(not Targeting.is_valid_target(
      mock("fire", "enemy", nil, { ["not-on-map"] = true }), Targeting.ATTACK_BUILDING_TYPE_SET),
      "fire is not an attack target")

    -- 伤害来源：只有真实敌方战斗实体才算"交战"
    T:truthy(Targeting.is_combat_source(mock("unit", "enemy", 50)), "enemy unit damage counts as combat")
    T:truthy(Targeting.is_combat_source(mock("turret", "enemy", 200)), "enemy turret damage counts as combat")
    T:truthy(not Targeting.is_combat_source(nil), "nil damage cause is not combat")
    T:truthy(not Targeting.is_combat_source(mock("fire", "enemy", nil, { ["not-on-map"] = true })),
      "fire damage is not combat")
    T:truthy(not Targeting.is_combat_source(mock("unit", "player", 50)),
      "friendly damage is not combat")

    return T:report()
  end,
}
