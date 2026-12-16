--[[
  难度档自动选择的纯逻辑单测。真实 mod id 以 info.json 为准：
  Rampant Fixed 的内部名字是 RampantFixed。
]]

local Spec = require("tests.unit.spec")

local M = {}

function M.run()
  local T = Spec.new("difficulty/auto-tier")
  local Difficulty = require("prototypes/config/difficulty")

  T:eq(Difficulty.default_tier(nil), "1", "no mods table falls back to tier 1")
  T:eq(Difficulty.default_tier({}), "1", "vanilla defaults to tier 1")
  T:eq(Difficulty.default_tier({ base = true, ["combat-robot-legion"] = true }), "1",
    "unrelated mods keep tier 1")
  T:eq(Difficulty.default_tier({ base = true, rampant = true }), "3",
    "Rampant selects tier 3")
  T:eq(Difficulty.default_tier({ base = true, RampantFixed = true }), "3",
    "RampantFixed selects tier 3")
  T:eq(Difficulty.default_tier({ base = true, ["rampant-fixed"] = true }), "3",
    "legacy rampant-fixed id remains supported")
  T:eq(Difficulty.default_tier({ base = true, RampantFixed = { version = "2.03.08" } }), "3",
    "mods table version values are truthy")
  T:eq(Difficulty.default_tier({ base = true, RampantFixed = false }), "1",
    "disabled RampantFixed does not select tier 3")

  return T:report()
end

return M
