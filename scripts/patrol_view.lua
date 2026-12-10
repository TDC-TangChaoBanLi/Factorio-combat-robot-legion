--[[
  巡逻航线地面显示（参考 SpidertronPatrols 的 waypoint rendering，但按“编队”聚合）：
    - 同一批指令器命令的无人机共享一个 route key，只画一条航线（队长航点）；
    - 每个航点画圆 + 顺序数字；
    - 相邻航点画线，首尾相连；线段两端留出空间，避免压住数字。

  没有 route key 的旧存档/单机巡逻仍按每架自己的 waypoints 画（兼容路径）。
]]

local Overlays = require("scripts/overlays")

local M = {}

local COLOR = { 0.25, 0.80, 1.0, 0.85 }
local TEXT_COLOR = { 0.85, 0.95, 1.0, 1.0 }
local CIRCLE_RADIUS = 0.55
local CIRCLE_WIDTH = 0.14
local LINE_WIDTH = 0.13
local LINE_GAP = 1.2
local TEXT_SCALE = 2.5

local function routes()
  storage.crot.patrol_route = storage.crot.patrol_route or {}
  return storage.crot.patrol_route
end

local function destroy_handle(handle)
  if handle and handle.valid then handle.destroy() end
end

local function clear_local(record)
  local renders = record and record.patrol_renders
  if not renders then return end
  for _, render in pairs(renders) do destroy_handle(render) end
  record.patrol_renders = nil
end

local function clear_route_renders(route)
  if not route then return end
  if route.renders then
    for _, render in pairs(route.renders) do destroy_handle(render) end
    route.renders = nil
  end
  route.count = 0
end

local function apply_visibility(renders, owner_index, force_name)
  local players, visible = Overlays.players_for(owner_index, force_name, Overlays.PATROL)
  for _, render in pairs(renders or {}) do
    Overlays.apply(render, players, visible)
  end
end

--- 线段两端各缩进 gap，避免数字被线压住；太短的线段不画。
local function shorten(a, b, gap)
  local dx, dy = b.x - a.x, b.y - a.y
  local distance = math.sqrt(dx * dx + dy * dy)
  if distance <= gap * 2 then return nil end
  local ux, uy = dx / distance, dy / distance
  return {
    x = a.x + ux * gap,
    y = a.y + uy * gap,
  }, {
    x = b.x - ux * gap,
    y = b.y - uy * gap,
  }
end

local function draw_waypoints(waypoints, surface, players, visible)
  local renders = {}
  local count = #waypoints

  for index, waypoint in ipairs(waypoints) do
    local circle = rendering.draw_circle({
      surface = surface,
      target = waypoint,
      radius = CIRCLE_RADIUS,
      width = CIRCLE_WIDTH,
      color = COLOR,
      players = players,
    })
    circle.visible = visible
    renders[#renders + 1] = circle

    local number = rendering.draw_text({
      surface = surface,
      target = waypoint,
      text = tostring(index),
      color = TEXT_COLOR,
      scale = TEXT_SCALE,
      alignment = "center",
      vertical_alignment = "middle",
      players = players,
    })
    number.visible = visible
    renders[#renders + 1] = number

    -- 两个航点时只画一条线，避免正反两条重叠。
    if count > 1 and not (count == 2 and index == 2) then
      local next_waypoint = waypoints[index + 1] or waypoints[1]
      local from, to = shorten(waypoint, next_waypoint, LINE_GAP)
      if from then
        local line = rendering.draw_line({
          surface = surface,
          from = from,
          to = to,
          width = LINE_WIDTH,
          color = COLOR,
          players = players,
        })
        line.visible = visible
        renders[#renders + 1] = line
      end
    end
  end

  return renders
end

--- 给一批无人机创建共享航线 key；record 用来确定归属/地表。
function M.new_route(record)
  storage.crot.patrol_route_id = (storage.crot.patrol_route_id or 0) + 1
  local key = "pr" .. storage.crot.patrol_route_id
  routes()[key] = {
    key = key,
    owner_index = record.player_index or 0,
    force_name = record.force_name,
    surface_index = record.surface_index,
    members = {},
    leader = nil,
    renders = nil,
    count = 0,
    -- 共享航线的“点击中心”列表：地面上的圆/序号/连线画在这里，
    -- 而不是队长的 formation 槽位（否则多选时标记会偏到左上/右下）。
    waypoints = {},
  }
  return key
end

--- 追加一个共享航线的点击中心。航点标记与航线只认这个列表，
--- 每架无人机自己的 record.waypoints 仍保存阵列展开后的实际目的地。
function M.add_waypoint(route_key, position)
  if not (route_key and position) then return end
  local route = routes()[route_key]
  if not route then return end

  if not route.waypoints then
    -- 旧存档的航线没有中心列表：先用队长的现有航点补齐，保证序号连续。
    route.waypoints = {}
    local leader_record = route.leader and storage.crot.drone[route.leader]
    for _, waypoint in ipairs((leader_record and leader_record.waypoints) or {}) do
      route.waypoints[#route.waypoints + 1] = { x = waypoint.x, y = waypoint.y }
    end
  end

  route.waypoints[#route.waypoints + 1] = { x = position.x, y = position.y }
end

--- 清除一条共享航线的点击中心（“清除航点”按钮）。
function M.clear_waypoints(route_key)
  if not route_key then return end
  local route = routes()[route_key]
  if not route then return end
  route.waypoints = {}
  clear_route_renders(route)
end

--- 换装会改变 unit_number：把航线成员/队长引用从旧编号换到新编号。
function M.rekey(route_key, old_unit_number, new_unit_number)
  if not route_key then return end
  local route = routes()[route_key]
  if not route then return end
  if route.members[old_unit_number] then
    route.members[old_unit_number] = nil
    route.members[new_unit_number] = true
  end
  if route.leader == old_unit_number then
    route.leader = new_unit_number
  end
end

local function refresh_leader(route)
  for unit_number in pairs(route.members) do
    local record = storage.crot.drone[unit_number]
    local group = record and storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if record and entity and entity.valid
      and record.mode == "patrol" and #record.waypoints > 0 then
      M.refresh(record, entity)
      return
    end
  end
  clear_route_renders(route)
end

--- 释放 record 当前航线的引用；队长离开时让下一位成员接替绘制。
function M.clear(record)
  if not record then return end
  clear_local(record)

  local key = record.patrol_route
  if not key then return end
  record.patrol_route = nil

  local route = routes()[key]
  if not route then return end
  route.members[record.unit_number] = nil

  if route.leader == record.unit_number then
    route.leader = nil
    clear_route_renders(route)
  end

  if next(route.members) then
    if not route.leader then refresh_leader(route) end
  else
    clear_route_renders(route)
    routes()[key] = nil
  end
end

local function refresh_route(record, entity)
  local key = record.patrol_route
  local route = routes()[key]
  if not route then
    -- 旧存档/异常路径丢了 route 表：按当前 record 重建。
    route = {
      key = key,
      owner_index = record.player_index or 0,
      force_name = record.force_name,
      surface_index = record.surface_index,
      members = {},
      leader = nil,
      renders = nil,
      count = 0,
    }
    routes()[key] = route
  end

  route.members[record.unit_number] = true
  route.owner_index = record.player_index or route.owner_index or 0
  route.force_name = record.force_name or route.force_name

  if not route.leader then route.leader = record.unit_number end
  if route.leader ~= record.unit_number then
    -- 只让队长画一条共享线。
    clear_local(record)
    return
  end

  if record.mode ~= "patrol" or #record.waypoints == 0 then
    clear_route_renders(route)
    return
  end

  local players, visible = Overlays.players_for(
    route.owner_index, route.force_name, Overlays.PATROL)

  -- 新航线用点击中心；旧存档没有中心列表时退回队长的实际航点。
  local waypoints = route.waypoints
  if not waypoints or #waypoints == 0 then waypoints = record.waypoints end

  if route.renders and route.count == #waypoints
    and route.surface_index == entity.surface.index then
    apply_visibility(route.renders, route.owner_index, route.force_name)
    return
  end

  clear_route_renders(route)
  route.renders = draw_waypoints(waypoints, entity.surface, players, visible)
  route.count = #waypoints
  route.surface_index = entity.surface.index
end

function M.refresh(record, entity)
  if not record then return end

  local valid = entity and entity.valid
    and record.mode == "patrol" and #record.waypoints > 0

  if record.patrol_route then
    if not valid then
      M.clear(record)
      return
    end
    refresh_route(record, entity)
    return
  end

  -- 兼容：没有共享 route key 的旧存档/单机巡逻，按本机 waypoints 画。
  clear_local(record)
  if not valid then return end

  local players, visible = Overlays.players_for(
    record.player_index or 0, record.force_name, Overlays.PATROL)
  record.patrol_renders = draw_waypoints(record.waypoints, entity.surface, players, visible)
end

--- 显示设置/指令器光标变化后，重算巡逻覆盖层可见玩家。
function M.refresh_visibility()
  for _, route in pairs(routes()) do
    apply_visibility(route.renders, route.owner_index, route.force_name)
  end

  for _, record in pairs(storage.crot.drone or {}) do
    if record.patrol_renders then
      apply_visibility(record.patrol_renders, record.player_index or 0, record.force_name)
    end
  end
end

--- 配置变化时只销毁 render；route key/成员关系保留，随后 refresh_all 懒重建。
function M.clear_all()
  for _, route in pairs(routes()) do
    clear_route_renders(route)
    route.members = {}
    route.leader = nil
  end
  for _, record in pairs(storage.crot.drone or {}) do
    clear_local(record)
  end
end

--- 配置变化后按现有 record/waypoints 重建共享航线。
function M.refresh_all()
  local units = {}
  for unit_number in pairs(storage.crot.drone or {}) do units[#units + 1] = unit_number end
  table.sort(units)

  for _, unit_number in ipairs(units) do
    local record = storage.crot.drone[unit_number]
    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if entity and entity.valid then
      M.refresh(record, entity)
    end
  end
end

return M
