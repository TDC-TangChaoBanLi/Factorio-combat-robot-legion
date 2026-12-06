--[[
  overlay 可见性设置单测（纯玩家表 mock，不访问 game）。
]]

local Spec = require("tests.unit.spec")

local M = {}

function M.run()
  local T = Spec.new("overlays")
  local O = require("scripts.overlays")
  local Models = require("models")

  local player = { valid = true, mod_settings = {}, cursor_stack = nil }
  T:eq(O.player_enabled(player, O.DEFENSE), true, "defense default visible")
  T:eq(O.player_enabled(player, O.PATROL), true, "patrol default visible")
  T:eq(O.player_enabled(player, O.ATTACK), true, "attack default visible")

  player.mod_settings["crot-show-defense-range"] = { value = false }
  T:eq(O.player_enabled(player, O.DEFENSE), false, "defense can be hidden")
  T:eq(O.player_enabled(player, O.PATROL), true, "defense toggle does not affect patrol")

  player.mod_settings["crot-overlays-only-with-commander"] = { value = true }
  T:eq(O.player_enabled(player, O.PATROL), false, "commander-only hides when commander not held")

  player.cursor_stack = {
    valid_for_read = true,
    name = Models.COMMANDER,
  }
  T:eq(O.player_enabled(player, O.PATROL), true, "commander-only shows when commander held")
  T:eq(O.player_enabled(player, O.DEFENSE), false, "per-kind toggle still wins")

  player.cursor_stack = { valid_for_read = true, name = "iron-plate" }
  T:eq(O.player_enabled(player, O.PATROL), false, "other cursor item does not enable commander-only")

  player.valid = false
  T:eq(O.player_enabled(player, O.PATROL), false, "invalid player never sees overlays")

  return T:report()
end

return M
