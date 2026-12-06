--[[
  地面覆盖层的可见性（防御范围 / 巡逻航线 / 攻击目标标记）。

  每项都有独立的“显示”设置；另外一个“仅在使用无人机指令器时显示”设置，
  打开后只有光标持有指令器的玩家能看到这些覆盖层。

  rendering 的 players 列表是“谁能看到这个对象”。注意空 players 在 Factorio
  里表示“所有人可见”，所以本模块同时返回 visible；列表为空时必须把
  render.visible 设为 false，不能只写 players = {}。
]]

local Models = require("prototypes/config/models")

local O = {}

O.DEFENSE = "defense"
O.PATROL = "patrol"
O.ATTACK = "attack"

local SHOW_SETTING = {
  [O.DEFENSE] = "crot-show-defense-range",
  [O.PATROL] = "crot-show-patrol-routes",
  [O.ATTACK] = "crot-show-attack-markers",
}

local ONLY_WITH_COMMANDER = "crot-overlays-only-with-commander"

local function setting_value(player, name, default)
  local setting = player.mod_settings[name]
  if setting and setting.value ~= nil then return setting.value end
  return default
end

function O.is_commander_held(player)
  local stack = player and player.cursor_stack
  return stack and stack.valid_for_read and stack.name == Models.COMMANDER
end

--- 某个玩家是否应看到某类覆盖层。
function O.player_enabled(player, kind)
  if not (player and player.valid) then return false end

  if setting_value(player, SHOW_SETTING[kind], true) == false then
    return false
  end
  if setting_value(player, ONLY_WITH_COMMANDER, false)
    and not O.is_commander_held(player) then
    return false
  end
  return true
end

--- 计算某个覆盖层应显示给哪些玩家。
--- player_index > 0：只给机主；player_index == 0（港口/无人主编组）：给同势力玩家。
--- @return integer[] players, boolean visible
function O.players_for(player_index, force_name, kind)
  local players = {}

  if player_index and player_index > 0 then
    local player = game.get_player(player_index)
    if player and player.valid and O.player_enabled(player, kind) then
      players[1] = player_index
    end
  else
    -- 用 game.players 而不是 connected_players：单机 benchmark / 读档瞬间
    -- connected_players 可能为空；断线玩家放进 rendering.players 也不会显示。
    for _, player in pairs(game.players or {}) do
      if player and player.valid
        and (not force_name or player.force.name == force_name)
        and O.player_enabled(player, kind) then
        players[#players + 1] = player.index
      end
    end
  end

  table.sort(players)
  return players, #players > 0
end

--- 把可见性写到一个 rendering handle 上。
function O.apply(handle, players, visible)
  if not (handle and handle.valid) then return end
  handle.players = players or {}
  handle.visible = visible and true or false
end

return O
