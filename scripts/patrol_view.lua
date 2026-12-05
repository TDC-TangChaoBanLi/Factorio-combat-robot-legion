--[[
  巡逻航点的地面显示（参考 SpidertronPatrols 的 waypoint rendering）：
  每个航点画一个圆，相邻航点之间画线（首尾相连）。
  只对 mode == "patrol" 且有航点的无人机绘制；切换模式/清除航点/回收/换装时销毁。
]]

local M = {}

local COLOR = { 0.25, 0.80, 1.0, 0.85 }
local CIRCLE_RADIUS = 0.7
local CIRCLE_WIDTH = 0.15
local LINE_WIDTH = 0.12

local function players_for(record)
  if record.player_index and record.player_index > 0 then
    return { record.player_index }
  end
  return nil
end

function M.clear(record)
  local renders = record and record.patrol_renders
  if not renders then return end

  for _, render in pairs(renders) do
    if render and render.valid then render.destroy() end
  end
  record.patrol_renders = nil
end

function M.refresh(record, entity)
  if not record then return end
  M.clear(record)

  if not (entity and entity.valid) then return end
  if record.mode ~= "patrol" or #record.waypoints == 0 then return end

  local surface = entity.surface
  local players = players_for(record)
  local renders = {}

  for index, waypoint in ipairs(record.waypoints) do
    renders[#renders + 1] = rendering.draw_circle({
      surface = surface,
      target = waypoint,
      radius = CIRCLE_RADIUS,
      width = CIRCLE_WIDTH,
      color = COLOR,
      players = players,
    })

    local next_waypoint = record.waypoints[index + 1] or record.waypoints[1]
    renders[#renders + 1] = rendering.draw_line({
      surface = surface,
      from = waypoint,
      to = next_waypoint,
      width = LINE_WIDTH,
      color = COLOR,
      players = players,
    })
  end

  record.patrol_renders = renders
end

return M
