--[[
  指令器移动路径预览：框选无人机并下达 move 后，为每架画
  “当前位置 -> move_target”的直线和目的地圆点。

  只在指令器面板打开且玩家持有遥控器时更新；每 10 tick 重建一次，
  因为 render 的 from/to 不是稳定可写属性，直接重建最省心。
  目的地在无人机到达后会被 AI 清掉（move -> defend），预览随之消失。
]]

local M = {}

local UPDATE_INTERVAL = 10
local LINE_WIDTH = 0.12
local CIRCLE_RADIUS = 0.7
local CIRCLE_WIDTH = 0.15
local FALLBACK_COLOR = { r = 0.35, g = 0.78, b = 0.90 }

local function handles_for(player_index)
  storage.crot.move_view = storage.crot.move_view or {}
  storage.crot.move_view[player_index] = storage.crot.move_view[player_index] or {}
  return storage.crot.move_view[player_index]
end

local function destroy_all(handles)
  for _, handle in pairs(handles) do
    if handle and handle.valid then handle.destroy() end
  end
  for key in pairs(handles) do handles[key] = nil end
end

local function color_for(player)
  local color = player.color or FALLBACK_COLOR
  return {
    r = color.r or FALLBACK_COLOR.r,
    g = color.g or FALLBACK_COLOR.g,
    b = color.b or FALLBACK_COLOR.b,
    a = 0.85,
  }
end

--- 立即清掉某个玩家的移动预览（取消指令器/离开游戏/配置变化）。
function M.clear(player_index)
  if storage.crot.move_view and storage.crot.move_view[player_index] then
    destroy_all(storage.crot.move_view[player_index])
    storage.crot.move_view[player_index] = nil
  end
end

function M.clear_all()
  for player_index in pairs(storage.crot.move_view or {}) do
    M.clear(player_index)
  end
end

--- 每 10 tick 按当前选择重画；非 move 模式不画。
function M.update(player, state)
  if game.tick % UPDATE_INTERVAL ~= 0 then return end
  if not (player and player.valid and state) then return end

  local handles = handles_for(player.index)
  destroy_all(handles)

  if #state.units == 0 or not player.gui.screen["crot-commander-frame"] then
    return
  end

  local color = color_for(player)
  local players = { player.index }

  for _, unit_number in ipairs(state.units) do
    local record = storage.crot.drone[unit_number]
    local group = record and storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if record and entity and entity.valid
      and record.mode == "move" and record.move_target then
      local from = { x = entity.position.x, y = entity.position.y }
      local to = record.move_target
      local dx, dy = to.x - from.x, to.y - from.y
      if dx * dx + dy * dy > 0.01 then
        handles[#handles + 1] = rendering.draw_line({
          surface = entity.surface,
          from = from,
          to = to,
          width = LINE_WIDTH,
          color = color,
          players = players,
        })
      end
      handles[#handles + 1] = rendering.draw_circle({
        surface = entity.surface,
        target = { x = to.x, y = to.y },
        radius = CIRCLE_RADIUS,
        width = CIRCLE_WIDTH,
        color = color,
        filled = false,
        players = players,
      })
    end
  end
end

return M
