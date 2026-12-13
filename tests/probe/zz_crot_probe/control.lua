--[[
  CROT probe: diagnostics for two reported problems.

    1) "red markers on the minimap while drones move"  -> are spider legs / drones
       rendered as red squares at map zoom, or are the squares enemy units?
    2) "drones keep attacking Rampant acid/fire entities" -> does the engine
       auto-target `fire` / acid entities, and can the mod's scans even see them?

  Run with `powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-probe.ps1`.
  Output: [CROT-PROBE] lines in .harness/probe-run.out, screenshots in
  .harness/write/script-output/probe-*.png (copied to .harness/art-preview/).
]]

local PROBE = "CROT-PROBE"

local function logf(fmt, ...)
  log("[" .. PROBE .. "] " .. string.format(fmt, ...))
end

local function safe_prototype(name)
  local ok, proto = pcall(function() return prototypes.entity[name] end)
  if not ok or not proto then return nil end
  local info = { type = proto.type, name = proto.name }
  local ok2, value = pcall(function() return proto.is_military_target end)
  info.is_military_target = ok2 and value or nil
  local ok3, color = pcall(function() return proto.enemy_map_color end)
  info.enemy_map_color = ok3 and color or nil
  return info
end

local function describe(entity)
  if not (entity and entity.valid) then return "invalid" end
  local force = (entity.force and entity.force.name) or "nil"
  return string.format("%s(type=%s,force=%s,valid=%s)",
    entity.name, entity.type, force, tostring(entity.valid))
end

--- Surface area used by the probe (entity coordinates must stay inside).
local AREA = { { x = -140, y = -60 }, { x = 140, y = 60 } }

local function enemy_units_in_area(surface)
  return surface.find_entities_filtered({
    area = AREA,
    force = "enemy",
    type = { "unit", "spider-unit", "segmented-unit", "unit-spawner", "turret" },
  })
end

local function try_create(surface, name, position, force)
  local attempts = {}
  if force then attempts[#attempts + 1] = force end
  attempts[#attempts + 1] = nil

  for _, forced in ipairs(attempts) do
    local ok, entity = pcall(function()
      return surface.create_entity({
        name = name,
        position = position,
        force = forced,
        create_build_effect_smoke = false,
      })
    end)
    if ok and entity and entity.valid then
      logf("create %s at (%.0f,%.0f) -> %s", name, position.x, position.y, describe(entity))
      return entity
    end
    logf("create %s with force=%s failed: %s", name, tostring(forced), tostring(entity))
  end
  return nil
end

local function spawn_drone(surface, position, weapon, entity_name)
  local drone = surface.create_entity({
    name = entity_name or "defender-unit",
    position = position,
    force = "player",
  })
  if not (drone and drone.valid) then
    logf("drone create FAILED at (%.0f,%.0f)", position.x, position.y)
    return nil
  end

  local ammo = drone.get_inventory(defines.inventory.spider_ammo)
  local inserted = ammo.insert({ name = "drone-ammo-" .. (weapon or "mg") .. "-mk1", count = 1 })
  logf("drone ammo insert -> %d (inventory size %d)", inserted, #ammo)

  local params_ok, params = pcall(function() return drone.vehicle_automatic_targeting_parameters end)
  if params_ok and type(params) == "table" then
    local parts = {}
    for key, value in pairs(params) do parts[#parts + 1] = key .. "=" .. tostring(value) end
    table.sort(parts)
    logf("drone at (%.0f,%.0f) targeting params: %s", position.x, position.y, table.concat(parts, ","))
  else
    logf("drone at (%.0f,%.0f) targeting params unreadable: %s", position.x, position.y, tostring(params))
  end

  logf("drone at (%.0f,%.0f) -> %s", position.x, position.y, describe(drone))
  return drone
end

script.on_init(function()
  local surface = game.surfaces[1]
  surface.always_day = true

  -- Clear enemy entities in the probe area so the scenes below are deterministic.
  local removed = 0
  for _, entity in ipairs(enemy_units_in_area(surface)) do
    if entity.valid then
      entity.destroy()
      removed = removed + 1
    end
  end
  logf("cleared %d enemy entities in probe area", removed)

  local probe = {
    scene = {},
    fires = {},
    enemies = {},
  }
  storage.probe = probe

  -- Scene A: drone alone (does its leg show as a red map square / line?)
  probe.scene.drone_a = spawn_drone(surface, { x = -90, y = 0 })

  -- Scene B: drone vs vanilla enemies (control group)
  probe.scene.drone_b = spawn_drone(surface, { x = -30, y = 0 })
  for index, position in ipairs({ { x = -22, y = 0 }, { x = -20, y = 2 }, { x = -24, y = -1 } }) do
    local biter = try_create(surface, "small-biter", position, "enemy")
    if biter then probe.enemies[#probe.enemies + 1] = biter end
    if biter and probe.scene.drone_b then
      pcall(function()
        biter.set_command({ type = defines.command.attack, target = probe.scene.drone_b })
      end)
    end
    logf("scene B biter #%d", index)
  end

  -- Scene C: drone vs Rampant units (their enemy_map_color is a faction tint)
  probe.scene.drone_c = spawn_drone(surface, { x = 0, y = 0 })
  for _, position in ipairs({ { x = 8, y = 0 }, { x = 10, y = 2 }, { x = 6, y = -1 } }) do
    local unit = try_create(surface, "small-biter-rampant", position, "enemy")
      or try_create(surface, "small-spitter-rampant", position, "enemy")
    if unit then probe.enemies[#probe.enemies + 1] = unit end
    if unit and probe.scene.drone_c then
      pcall(function()
        unit.set_command({ type = defines.command.attack, target = probe.scene.drone_c })
      end)
    end
  end

  -- Scene D: drone vs Rampant acid/fire entities (the reported "keep attacking" bug)
  probe.scene.drone_d = spawn_drone(surface, { x = 30, y = 0 }, "laser")
  local fire_positions = { { x = 36, y = 0 }, { x = 38, y = 2 }, { x = 34, y = -2 } }
  local fire_names = {
    "acid-ball-fire-rampant",
    "acid-ball-acid-fire-rampant",
    "acid-ball-5-fire-rampant",
    "biters-safe-fire-rampant",
    "fire-flame",
  }
  for index, name in ipairs(fire_names) do
    local position = fire_positions[((index - 1) % #fire_positions) + 1]
    local info = safe_prototype(name)
    if info then
      logf("prototype %s: type=%s is_military_target=%s enemy_map_color=%s",
        name, tostring(info.type), tostring(info.is_military_target), tostring(info.enemy_map_color))
    else
      logf("prototype %s: not found", name)
    end
    local fire = try_create(surface, name, position, "enemy")
    if fire then probe.fires[#probe.fires + 1] = fire end
  end

  -- Extra: existing world entities with type fire/projectile near scene D, if any.
  local leftovers = surface.find_entities_filtered({
    area = { { x = 20, y = -20 }, { x = 60, y = 20 } },
    type = { "fire", "projectile", "smoke-with-trigger", "sticker", "stream" },
  })
  for _, entity in ipairs(leftovers) do
    logf("existing effect entity: %s health=%s max_health=%s not_on_map=%s",
      describe(entity), tostring(entity.health), tostring(entity.max_health),
      tostring(entity.has_flag("not-on-map")))
  end

  -- Scene E: spitter projectile damage -> what does on_entity_damaged report as cause?
  probe.scene.drone_e = spawn_drone(surface, { x = 60, y = 0 }, "laser")
  local spitter = try_create(surface, "small-spitter", { x = 72, y = 0 }, "enemy")
  if spitter and probe.scene.drone_e then
    probe.enemies[#probe.enemies + 1] = spitter
    pcall(function()
      spitter.set_command({ type = defines.command.attack, target = probe.scene.drone_e })
    end)
  end

  -- Scene F: sentry (mg + laser) vs fires only.  If the engine auto-targets `fire`
  -- entities at all, a laser beam must be drawn from the drone to a fire.
  probe.scene.drone_f = spawn_drone(surface, { x = 90, y = 0 }, "laser", "sentry-unit")
  probe.fire_f = try_create(surface, "fire-flame", { x = 98, y = 0 }, "enemy")
  if probe.fire_f then probe.fires[#probe.fires + 1] = probe.fire_f end

  -- Chart defaults: per-type colors decide how entities without explicit map
  -- colors are drawn on the map (see ChartUtilityConstants).
  do
    local ok, constants = pcall(function() return prototypes.utility_constants end)
    logf("utility_constants ok=%s", tostring(ok))
    if ok and constants then
      local function fmt(color)
        if type(color) ~= "table" then return tostring(color) end
        local r = color.r or color[1] or 0
        local g = color.g or color[2] or 0
        local b = color.b or color[3] or 0
        local a = color.a or color[4]
        return string.format("(%.2f,%.2f,%.2f,%s)", r, g, b, tostring(a))
      end
      for name, constant in pairs(constants) do
        local chart = constant and constant.chart
        logf("utility %s chart=%s", tostring(name), tostring(chart ~= nil))
        if chart then
          logf("  default_friendly=%s default_enemy=%s default_color_by_type_n=%s friendly_by_type_n=%s",
            fmt(chart.default_friendly_color), fmt(chart.default_enemy_color),
            tostring(chart.default_color_by_type ~= nil), tostring(chart.default_friendly_color_by_type ~= nil))
          if chart.default_color_by_type then
            for type_name, color in pairs(chart.default_color_by_type) do
              logf("  color_by_type[%s]=%s", tostring(type_name), fmt(color))
            end
          end
          if chart.default_friendly_color_by_type then
            for type_name, color in pairs(chart.default_friendly_color_by_type) do
              logf("  friendly_by_type[%s]=%s", tostring(type_name), fmt(color))
            end
          end
        end
        break
      end
    end
  end

  -- Leg diagnostics: chart color of the shared leg prototype + live leg entities.
  local function dump_entity_proto(name)
    local ok, proto = pcall(function() return prototypes.entity[name] end)
    if not ok or not proto then
      logf("proto %s missing: %s", name, tostring(proto))
      return
    end
    local map_ok, map_color = pcall(function() return proto.map_color end)
    local friendly_ok, friendly = pcall(function() return proto.friendly_map_color end)
    local enemy_ok, enemy = pcall(function() return proto.enemy_map_color end)
    local function fmt(ok, value)
      if not ok then return "err" end
      if type(value) ~= "table" then return tostring(value) end
      local r = value.r or value[1] or 0
      local g = value.g or value[2] or 0
      local b = value.b or value[3] or 0
      local a = value.a or value[4]
      return string.format("(%.2f,%.2f,%.2f,%s)", r, g, b, tostring(a))
    end
    logf("proto %s type=%s map_color=%s friendly=%s enemy=%s",
      name, tostring(proto.type), fmt(map_ok, map_color), fmt(friendly_ok, friendly), fmt(enemy_ok, enemy))
  end

  dump_entity_proto("drone-leg")
  dump_entity_proto("spidertron-leg-1")
  dump_entity_proto("spidertron-leg-2")

  local legs = surface.find_entities_filtered({ type = "spider-leg" })
  logf("live spider-legs=%d", #legs)
  for index, leg in ipairs(legs) do
    if index <= 6 then
      local force = leg.force
      logf("leg[%d] name=%s force=%s pos=(%.1f,%.1f)",
        index, leg.name, force and force.name or "nil", leg.position.x, leg.position.y)
    end
  end

  -- WaterTurret "fire dummies": it adds a created_effect to every fire prototype that
  -- spawns a combat-robot at the fire position.  Those are valid targets for the
  -- drones' engine guns, which is the "drones attack acid/fire" report.
  local dummies = surface.find_entities_filtered({ type = "combat-robot" })
  logf("combat-robots after fires: %d", #dummies)
  for index, dummy in ipairs(dummies) do
    if index <= 8 then
      logf("dummy[%d] %s force=%s health=%s max=%s not_on_map=%s pos=(%.1f,%.1f)",
        index, dummy.name, dummy.force and dummy.force.name or "nil",
        tostring(dummy.health), tostring(dummy.max_health),
        tostring(dummy.has_flag("not-on-map")),
        dummy.position.x, dummy.position.y)
    end
  end

  -- Scene H: defender (mg ammo) next to a fire whose WaterTurret dummy sits 6 tiles away.
  probe.scene.drone_h = spawn_drone(surface, { x = 70, y = 0 }, "mg", "defender-unit")
  probe.fire_h = try_create(surface, "fire-flame", { x = 76, y = 0 }, "enemy")
  if probe.fire_h then probe.fires[#probe.fires + 1] = probe.fire_h end

  -- Scene I: WaterTurret water turret vs a fire dummy.  With is_military_target=false
  -- the turret must still extinguish the fire (dummy dies, water is consumed).
  probe.water_turret = try_create(surface, "WT-water-turret", { x = 120, y = 0 }, "player")
  if probe.water_turret then
    probe.water_turret.insert_fluid({ name = "water", amount = 2000 })
    logf("water turret water=%s", tostring(probe.water_turret.get_fluid_count("water")))
  end
  probe.fire_i = try_create(surface, "fire-flame", { x = 126, y = 0 }, "enemy")
  if probe.fire_i then probe.fires[#probe.fires + 1] = probe.fire_i end

  -- Scene I2: water turret + a fire that is kept alive, to verify the turret still
  -- extinguishes fires after the dummy compat patch.
  probe.water_turret_i2 = try_create(surface, "WT-water-turret", { x = 100, y = 0 }, "player")
  if probe.water_turret_i2 then
    probe.water_turret_i2.insert_fluid({ name = "water", amount = 2000 })
  end
  probe.fire_i2 = try_create(surface, "fire-flame", { x = 106, y = 0 }, "enemy")

  -- Scene J: water turret vs a directly spawned fire dummy (A/B test for the
  -- is_military_target patch: the turret must still shoot it).
  probe.water_turret_j = try_create(surface, "WT-water-turret", { x = 110, y = 0 }, "player")
  if probe.water_turret_j then
    probe.water_turret_j.insert_fluid({ name = "water", amount = 2000 })
  end
  probe.dummy_j = try_create(surface, "WT-fire-dummy", { x = 116, y = 0 }, "WT-fire-dummy")

  -- Control: a vanilla spidertron has 8 vanilla legs.  If vanilla legs also show
  -- up in chart mode, the map squares are an engine behavior for spider-legs.
  probe.vanilla_spidertron = try_create(surface, "spidertron", { x = 150, y = 0 }, "player")

  -- Start in the remote (map) view so a graphical run renders the chart LOD:
  -- take_screenshot never captures it, but the live window does.
  local player = game.players[1]
  if player and player.valid then
    local ok, err = pcall(function()
      player.set_controller({
        type = defines.controllers.remote,
        surface = surface,
        position = { x = 30, y = 0 },
      })
      player.zoom = 0.4
    end)
    logf("player remote view: ok=%s ctrl=%s zoom=%s err=%s",
      tostring(ok), tostring(player.controller_type), tostring(player.zoom), tostring(err))
  end

  storage.probe = probe
end)

-- ============================================================
-- Reporting
-- ============================================================

local function report_shooting_targets()
  local probe = storage.probe
  if not probe then return end
  for key, drone in pairs(probe.scene) do
    if drone and drone.valid then
      local ok, target = pcall(function() return drone.shooting_target end)
      local text = "unreadable"
      if ok then text = target and describe(target) or "nil" end
      logf("%s health=%.0f shooting_target=%s", key, drone.health or -1, text)
    else
      logf("%s invalid", key)
    end
  end
end

local function report_effects()
  local probe = storage.probe
  if not probe then return end
  for index, fire in ipairs(probe.fires) do
    logf("fire[%d] %s", index, describe(fire))
  end
end

script.on_nth_tick(60, function()
  local tick = game.tick
  if tick % 300 == 0 then
    logf("tick %d", tick)
    report_shooting_targets()
    report_effects()
  end
end)

local function is_probe_drone(entity)
  local probe = storage.probe
  if not (probe and entity) then return false end
  for _, drone in pairs(probe.scene) do
    if drone == entity then return true end
  end
  return false
end

script.on_event(defines.events.on_entity_damaged, function(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local name = entity.name or ""
  local damage = tostring(event.damage_type and event.damage_type.name)
  local cause = event.cause
  if is_probe_drone(entity) then
    logf("drone damaged: %s dmg=%s cause=%s", describe(entity), damage, describe(cause))
  elseif entity.type == "combat-robot" then
    logf("dummy damaged: %s dmg=%s cause=%s", describe(entity), damage, describe(cause))
  elseif entity.type == "fire" or entity.type == "projectile" or name:find("acid") or name:find("fire-rampant") then
    logf("effect damaged: %s dmg=%s cause=%s", describe(entity), damage, describe(cause))
  end
end)

script.on_event(defines.events.on_entity_died, function(event)
  local entity = event.entity
  if entity and entity.type == "combat-robot" then
    logf("dummy died: %s cause=%s", describe(entity), describe(event.cause))
  end
end)

-- ============================================================
-- Screenshots (benchmark-graphics only)
-- ============================================================

local function shot(path, position, zoom, resolution)
  game.take_screenshot({
    surface = game.surfaces[1],
    position = position,
    resolution = resolution or { x = 1600, y = 700 },
    zoom = zoom,
    show_gui = false,
    force_render = true,
    path = path,
  })
  logf("screenshot %s zoom=%s at (%.0f,%.0f)", path, tostring(zoom), position.x, position.y)
end

script.on_nth_tick(120, function()
  if storage.probe and storage.probe.shot_wide then return end
  if storage.probe then storage.probe.shot_wide = true end
  shot("probe-wide.png", { x = -30, y = 0 }, 0.4, { x = 2200, y = 800 })
end)

script.on_nth_tick(140, function()
  if storage.probe and storage.probe.shot_close then return end
  if storage.probe then storage.probe.shot_close = true end
  shot("probe-scene-a.png", { x = -90, y = 0 }, 1.0, { x = 900, y = 700 })
  shot("probe-scene-b.png", { x = -30, y = 0 }, 1.0, { x = 900, y = 700 })
  shot("probe-scene-c.png", { x = 0, y = 0 }, 1.0, { x = 900, y = 700 })
  shot("probe-scene-d.png", { x = 30, y = 0 }, 1.0, { x = 900, y = 700 })
  shot("probe-map-a.png", { x = -90, y = 0 }, 0.4, { x = 900, y = 700 })
  shot("probe-map-b.png", { x = -30, y = 0 }, 0.4, { x = 900, y = 700 })
  shot("probe-map-c.png", { x = 0, y = 0 }, 0.4, { x = 900, y = 700 })
  shot("probe-map-d.png", { x = 30, y = 0 }, 0.4, { x = 900, y = 700 })
end)

script.on_nth_tick(200, function()
  logf("tick %d summary", game.tick)
  report_shooting_targets()
  report_effects()
  local probe = storage.probe
  if probe and probe.water_turret then
    logf("water turret water=%s valid=%s", tostring(probe.water_turret.get_fluid_count("water")),
      tostring(probe.water_turret.valid))
  end
  local dummies = game.surfaces[1].find_entities_filtered({ type = "combat-robot" })
  logf("combat-robots at tick %d: %d", game.tick, #dummies)
  for index, dummy in ipairs(dummies) do
    if index <= 6 then
      logf("  dummy[%d] %s health=%s pos=(%.1f,%.1f)", index, dummy.name,
        tostring(dummy.health), dummy.position.x, dummy.position.y)
    end
  end
end)

-- Scene D: keep sampling at a fast cadence to catch beams between the drone and the fires.
-- Scene K: capsule throw must honor the per-user "new drone default mode" setting.
script.on_nth_tick(35, function()
  local player = game.players[1]
  if not (player and player.valid) then return end
  local tick = game.tick
  if tick == 35 then
    if not player.character then
      pcall(function()
        player.set_controller({ type = defines.controllers.god })
        player.create_character()
      end)
    end
    local character = player.character
    if not character then
      logf("K no character")
      return
    end
    character.teleport({ x = 200, y = 0 })
    remote.call("crot", "debug_set_default_mode", "defend")
    player.cursor_stack.set_stack({ name = "defender-unit-capsule", count = 1 })
    local ok, err = pcall(function() player.use_from_cursor({ x = 208, y = 0 }) end)
    logf("K throw ok=%s err=%s", tostring(ok), tostring(err))
  elseif tick == 140 then
    local drones = game.surfaces[1].find_entities_filtered({
      area = { { 196, -16 }, { 220, 16 } },
      name = "defender-unit",
    })
    logf("K deployed drones near throw point: %d", #drones)
    for _, drone in ipairs(drones) do
      local state = remote.call("crot", "drone_state", drone.unit_number)
      logf("K deployed drone unit=%s mode=%s", tostring(drone.unit_number),
        tostring(state and state.mode))
    end
  end
end)

-- Scene J: water turret vs fire dummy (must still shoot with the compat patch).
script.on_nth_tick(50, function()
  local probe = storage.probe
  if not (probe and probe.water_turret_j) then return end
  local dummy = probe.dummy_j
  logf("J tick %d water=%s dummy=%s health=%s", game.tick,
    tostring(probe.water_turret_j.get_fluid_count("water")),
    dummy and dummy.valid and dummy.name or "gone",
    dummy and dummy.valid and tostring(dummy.health) or "-")
end)

-- Scene I2: keep recreating a fire next to a water turret.  If the turret still
-- targets the fire dummy, its water count must drop.
script.on_nth_tick(40, function()
  local probe = storage.probe
  if not (probe and probe.water_turret_i2) then return end
  local surface = game.surfaces[1]
  if not (probe.fire_i2 and probe.fire_i2.valid) then
    probe.fire_i2 = surface.create_entity({
      name = "fire-flame",
      position = { x = 106, y = 0 },
      force = "enemy",
    })
  end
  if game.tick % 40 == 0 then
    logf("I2 tick %d water=%s dummy_count=%d", game.tick,
      tostring(probe.water_turret_i2.get_fluid_count("water")),
      #surface.find_entities_filtered({ area = { { 100, -8 }, { 112, 8 } }, type = "combat-robot" }))
  end
end)

script.on_nth_tick(30, function()
  local tick = game.tick
  if tick < 150 or tick > 340 then return end
  if tick % 30 ~= 0 then return end
  shot("probe-fire-" .. tick .. ".png", { x = 32, y = 0 }, 0.8, { x = 700, y = 500 })
end)

-- Scene G: try to capture the map/chart LOD (map icons + 1x1 entity squares) through
-- the remote controller.  game.take_screenshot normally renders the world, so this
-- only works if the camera keeps the chart-mode low-zoom rendering.
script.on_nth_tick(90, function()
  local tick = game.tick
  if tick ~= 90 and tick ~= 300 then return end
  local player = game.players[1]
  if not (player and player.valid) then
    logf("chart screenshot skipped: no player")
    return
  end
  local ok, err = pcall(function()
    -- Close the Space Age intro / Rampant settings screen GUIs so the chart view is visible.
    if player.gui and player.gui.screen then player.gui.screen.clear() end
    player.set_controller({
      type = defines.controllers.remote,
      surface = game.surfaces[1],
      position = { x = 30, y = 0 },
    })
    player.zoom = 0.4
  end)
  if not ok then
    logf("chart controller failed: %s", tostring(err))
    return
  end
  game.take_screenshot({
    player = player,
    show_gui = false,
    force_render = true,
    path = "probe-chart-" .. tick .. ".png",
  })
  logf("chart screenshot at tick %d (controller=%s zoom=%s)",
    tick, tostring(player.controller_type), tostring(player.zoom))
end)

-- Scene H: mg drone next to a fire dummy (WaterTurret). Damage/death of the dummy
-- would prove the engine auto-targets it.
script.on_nth_tick(25, function()
  local probe = storage.probe
  if not probe or not probe.scene.drone_h then return end
  local tick = game.tick
  if tick < 40 or tick > 240 then return end
  if not (probe.fire_h and probe.fire_h.valid) then
    probe.fire_h = game.surfaces[1].create_entity({
      name = "fire-flame",
      position = { x = 76, y = 0 },
      force = "enemy",
    })
  end
  shot("probe-dummy-" .. tick .. ".png", { x = 73, y = 0 }, 1.2, { x = 700, y = 500 })
end)

-- Scene F: sentry + laser ammo next to a fire. Any beam from the drone to the fire
-- would mean the engine auto-targets `fire` entities; none is expected.
script.on_nth_tick(20, function()
  local probe = storage.probe
  if not probe or not probe.scene.drone_f then return end
  local tick = game.tick
  if tick < 40 or tick > 220 then return end
  if not (probe.fire_f and probe.fire_f.valid) then
    probe.fire_f = game.surfaces[1].create_entity({
      name = "fire-flame",
      position = { x = 98, y = 0 },
      force = "enemy",
    })
  end
  shot("probe-fire-target-" .. tick .. ".png", { x = 94, y = 0 }, 1.2, { x = 700, y = 500 })
end)
