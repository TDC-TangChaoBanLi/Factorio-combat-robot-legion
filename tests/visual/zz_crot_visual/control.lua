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
