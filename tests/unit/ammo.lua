--[[
  隐藏弹药命名/期望列表单测（LuaJIT）。不访问 game。
]]

local Spec = require("tests.unit.spec")

local M = {}

function M.run()
  local T = Spec.new("ammo")
  local Ammo = require("scripts.ammo")

  T:eq(Ammo.is_drone_ammo("drone-ammo-mg-mk1"), true, "mg mk1 ammo")
  T:eq(Ammo.is_drone_ammo("drone-ammo-laser-mk3"), true, "laser mk3 ammo")
  T:eq(Ammo.is_drone_ammo("drone-ammo-"), true, "bare prefix")
  T:eq(Ammo.is_drone_ammo("iron-plate"), false, "iron plate is not ammo")
  T:eq(Ammo.is_drone_ammo("xdrone-ammo-mg-mk1"), false, "prefix must be at start")
  T:eq(Ammo.is_drone_ammo(nil), false, "nil is not ammo")

  local defender = Ammo.expected_ammo("defender", "mk1")
  T:eq(#defender, 1, "defender has 1 ammo")
  T:eq(defender[1], "drone-ammo-mg-mk1", "defender mg mk1")

  local sentry = Ammo.expected_ammo("sentry", "mk2")
  T:eq(#sentry, 2, "sentry has 2 ammo")
  T:eq(sentry[1], "drone-ammo-mg-mk2", "sentry mg mk2")
  T:eq(sentry[2], "drone-ammo-laser-mk2", "sentry laser mk2")

  local destroyer = Ammo.expected_ammo("destroyer", "mk3")
  T:eq(#destroyer, 3, "destroyer has 3 ammo")
  T:eq(destroyer[1], "drone-ammo-mg-mk3", "destroyer mg mk3")
  T:eq(destroyer[2], "drone-ammo-laser-mk3", "destroyer laser mk3")
  T:eq(destroyer[3], "drone-ammo-arc-mk3", "destroyer arc mk3")

  return T:report()
end

return M
