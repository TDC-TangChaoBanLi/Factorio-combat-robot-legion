local surface
local player

local function check(ok, message)
  if not ok then error("[CROT-COMMAND FAIL] " .. message, 2) end
end

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local function land(name, near, radius)
  local r = radius or 40
  while r <= 400 do
    local pos = surface.find_non_colliding_position(name, near, r, 1)
    if pos then return pos end
    r = r + 20
  end
  return nil
end

local function state(unit)
  return remote.call("crot", "drone_state", unit)
end

local function cmd_state()
  return remote.call("crot", "commander_state")
end

local function all_mode(mode)
  for _, unit in ipairs(storage.units) do
    local s = state(unit)
    check(s and s.mode == mode, "unit " .. unit .. " mode is " .. tostring(s and s.mode) .. ", expected " .. mode)
  end
end

local function open_panel()
  check(remote.call("crot", "open_commander_ui", storage.units), "open_commander_ui failed")
end

script.on_init(function()
  surface = game.surfaces[1]
  player = game.players[1]
  if player and not player.character then
    pcall(function() player.create_character() end)
  end

  storage.units = {}
  for i = 1, 4 do
    local pos = land("defender-unit", { x = i * 2, y = 6 })
    check(pos ~= nil, "cannot place commander drone " .. i)
    local unit = remote.call("crot", "spawn", "defender", "mk1", pos, 0)
    check(unit ~= nil, "spawn failed")
    storage.units[#storage.units + 1] = unit
  end

  -- ?????
  local attack_pos = land("gun-turret", { x = 80, y = 80 })
  check(attack_pos ~= nil, "cannot place attack turret")
  local turret = surface.create_entity({ name = "gun-turret", position = attack_pos, force = "enemy" })
  check(turret and turret.valid, "cannot create attack turret")
  storage.attack_turret = turret

  -- 独立的交战运动测试：防御无人机 + 20 格外的炮台，观察接近/盘旋/返回。
  local combat_pos = land("defender-unit", { x = -60, y = 20 })
  local enemy_pos = land("gun-turret", { x = -40, y = 20 })
  check(combat_pos and enemy_pos, "cannot place combat test entities")
  local combat_unit = remote.call("crot", "spawn", "defender", "mk1", combat_pos, 0)
  check(remote.call("crot", "set_mode", combat_unit, "defend", combat_pos.x, combat_pos.y), "combat defend failed")
  local combat_turret = surface.create_entity({ name = "gun-turret", position = enemy_pos, force = "enemy" })
  check(combat_turret and combat_turret.valid, "cannot create combat turret")
  storage.combat = {
    unit = combat_unit,
    turret = combat_turret,
    anchor = combat_pos,
    stage = "wait",
    changed = false,
    last_destination = nil,
  }

  storage.stage = "defend_open"
  log("[CROT-COMMAND] on_init ok, " .. #storage.units .. " drones")
end)

script.on_nth_tick(10, function()
  if game.tick == 0 then return end
  surface = surface or game.surfaces[1]
  player = player or game.players[1]
  local tick = game.tick
  local stage = storage.stage

  if stage == "defend_open" then
    open_panel()
    local cs = cmd_state()
    check(cs and cs.panel and cs.units == #storage.units, "commander panel/units wrong")
    check(cs.modes.follow == #storage.units, "new drones should default to follow")
    check(remote.call("crot", "commander_click", "defend"), "defend click failed")
    check(cmd_state() == nil, "commander panel did not close after defend")
    all_mode("defend")
    for _, unit in ipairs(storage.units) do
      local s = state(unit)
      check(distance(s.position, s.anchor) < 3, "defend anchor not in place")
    end
    storage.stage = "attack_open"
    log("[CROT-COMMAND] defend-in-place ok at tick " .. tick)

  elseif stage == "attack_open" then
    open_panel()
    check(remote.call("crot", "commander_click", "attack"), "attack click failed")
    check(cmd_state() and cmd_state().pending == "attack", "attack pending missing")
    check(remote.call("crot", "commander_point", 80, 80), "attack point failed")
    check(cmd_state() == nil, "commander panel did not close after attack point")
    all_mode("attack")
    local sortie = remote.call("crot", "sortie_info", storage.units[1])
    check(sortie and sortie.total >= 1, "attack sortie did not mark turret")
    storage.stage = "patrol_open"
    log("[CROT-COMMAND] attack point/marking ok at tick " .. tick)

  elseif stage == "patrol_open" then
    open_panel()
    check(remote.call("crot", "commander_click", "patrol"), "patrol click failed")
    check(cmd_state() and cmd_state().pending == "patrol", "patrol pending missing")
    check(remote.call("crot", "commander_point", 20, 15), "patrol point 1 failed")
    check(cmd_state() and cmd_state().waypoints == 1, "patrol waypoint 1 missing")
    check(remote.call("crot", "commander_point", 30, 25), "patrol point 2 failed")
    check(cmd_state() and cmd_state().waypoints == 2, "patrol waypoint 2 missing")
    check(remote.call("crot", "commander_click", "patrol-start"), "patrol-start failed")
    storage.patrol_start = { x = state(storage.units[1]).position.x, y = state(storage.units[1]).position.y }
    storage.stage = "patrol_move"
    log("[CROT-COMMAND] patrol waypoints/start ok at tick " .. tick)

  elseif stage == "patrol_move" and tick >= 70 then
    local s = state(storage.units[1])
    local moved = distance(s.position, storage.patrol_start)
    check(moved > 0.5, "patrol drone did not move (moved " .. string.format("%.1f", moved) .. ")")
    check(remote.call("crot", "commander_click", "close"), "close click failed")
    storage.stage = "follow_open"
    log("[CROT-COMMAND] patrol movement ok at tick " .. tick)

  elseif stage == "follow_open" then
    open_panel()
    check(remote.call("crot", "commander_click", "follow"), "follow click failed")
    all_mode("follow")
    if player and player.character then
      storage.follow_from = { x = state(storage.units[1]).position.x, y = state(storage.units[1]).position.y }
      player.character.teleport({ x = 150, y = 0 })
      storage.stage = "follow_move"
    else
      storage.stage = "move_open"
    end
    log("[CROT-COMMAND] follow mode ok at tick " .. tick)

  elseif stage == "follow_move" and tick >= 130 then
    local d = distance(state(storage.units[1]).position, player.position)
    check(d < 190, "follow drone did not approach player, d=" .. string.format("%.1f", d))
    if player and player.character then
      player.character.teleport({ x = 600, y = 0 })
    end
    storage.stage = "follow_break"
    log("[CROT-COMMAND] follow approach ok at tick " .. tick)

  elseif stage == "follow_break" and tick >= 190 then
    all_mode("defend")
    storage.stage = "move_open"
    log("[CROT-COMMAND] follow break-to-defend ok at tick " .. tick)

  elseif stage == "move_open" then
    open_panel()
    check(remote.call("crot", "commander_point", 0, 40), "move point failed")
    all_mode("move")
    storage.stage = "done"
    log("[CROT-COMMAND] move command ok at tick " .. tick)
  end

  -- ============================================================
  -- 交战运动：接近 / 盘旋 / 返回
  -- ============================================================
  local combat = storage.combat
  if combat then
    local s = state(combat.unit)
    if combat.stage == "wait" then
      if s and s.combat_target_id == combat.turret.unit_number then
        combat.stage = "engage"
        combat.engage_tick = tick
        log("[CROT-COMMAND] combat target acquired at tick " .. tick)
      elseif tick > 200 then
        error("[CROT-COMMAND FAIL] defend drone did not acquire combat turret")
      end

    elseif combat.stage == "engage" then
      local d = distance(s.position, combat.turret.position)
      check(d >= 4 and d <= 25, "combat distance out of band: " .. string.format("%.1f", d))
      if s.destination and combat.last_destination then
        if distance(s.destination, combat.last_destination) > 0.5 then
          combat.changed = true
        end
      end
      combat.last_destination = s.destination
      if tick >= combat.engage_tick + 60 then
        check(combat.changed, "combat destination never changed (no orbit/strafe)")
        combat.turret.destroy()
        combat.stage = "return"
        log("[CROT-COMMAND] combat orbit/strafe ok at tick " .. tick)
      end

    elseif combat.stage == "return" then
      if s and s.combat_target == nil and distance(s.position, combat.anchor) < 10 then
        combat.stage = "done"
        log("[CROT-COMMAND] combat return ok at tick " .. tick)
      elseif tick > 400 then
        error("[CROT-COMMAND FAIL] combat drone did not return")
      end
    end
  end

  if tick >= 450 and not storage.reported then
    check(storage.stage == "done", "commander scenario not done at tick " .. tick)
    check(combat and combat.stage == "done", "combat scenario not done")
    check(storage.attack_turret and storage.attack_turret.valid, "attack turret disappeared")
    storage.reported = true
    log("[CROT-COMMAND] CROT-COMMAND PASS")
  end
end)
