local surface
local port
local units = {}

local function shot(name)
  game.take_screenshot({
    surface = surface or game.surfaces[1],
    position = { 3, 3 },
    resolution = { 1600, 1000 },
    zoom = 1.5,
    showgui = true,
    path = name,
  })
end

script.on_init(function()
  surface = game.surfaces[1]
  surface.create_entity({ name = "roboport", position = { 8, 0 }, force = "player" })
  port = remote.call("crot", "create_port", { x = 0, y = 0 })
  remote.call("crot", "port_insert", port, "defender-unit-capsule", 5)
  remote.call("crot", "port_insert", port, "sentry-unit-capsule", 2)
  remote.call("crot", "port_insert", port, "destroyer-unit-capsule", 1, "rare")
  for i = 1, 5 do
    local unit = remote.call("crot", "spawn", "defender", "mk1", { x = -4 + i, y = 6 }, 0)
    local entity = remote.call("crot", "entity", unit)
    units[#units + 1] = entity
  end
  storage.units = units
end)

script.on_nth_tick(30, function()
  local surface = game.surfaces[1]
  local port_entity = surface.find_entities_filtered({ name = "crot-drone-port" })[1]
  if port_entity then
    remote.call("crot", "open_port_ui", port_entity.unit_number)
  end
end)

script.on_nth_tick(60, function() shot("visual-port.png") end)

script.on_nth_tick(75, function()
  local player = game.players[1]
  if player then player.opened = nil end
end)

script.on_nth_tick(90, function()
  local unit_numbers = {}
  for _, entity in ipairs(storage.units) do
    if entity.valid then unit_numbers[#unit_numbers + 1] = entity.unit_number end
  end
  remote.call("crot", "open_commander_ui", unit_numbers)
end)

script.on_nth_tick(120, function() shot("visual-commander.png") end)

-- 共享巡逻航线 + 航点序号（走真实指令器命令路径）
script.on_nth_tick(100, function()
  -- benchmark 会把同一张图跑两遍；已有航线时不要重复追加航点。
  if remote.call("crot", "patrol_route_info").routes > 0 then return end
  remote.call("crot", "commander_click", "patrol")
  remote.call("crot", "commander_point", 0, 9)
  remote.call("crot", "commander_point", 5, 11)
  remote.call("crot", "commander_point", -3, 12)
end)

script.on_nth_tick(140, function() shot("visual-patrol.png") end)
