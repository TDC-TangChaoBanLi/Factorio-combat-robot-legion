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

--- --benchmark-graphics 里玩家对象存在但没有角色（--create 阶段还没有玩家），
--- 而跟随模式必须挂上真实 character 才会被 AI 接管。先把控制器切成 god 再生成角色；
--- 角色放到出生区附近，后续移动/召回场景都在这一带。
local function ensure_character()
  if storage.character_ready then return player end
  player = player or game.players[1]
  if not player then return nil end

  if not player.character then
    pcall(function() player.set_controller({ type = defines.controllers.god }) end)
    pcall(function() player.create_character() end)
  end

  if player.character then
    local pos = land("character", { x = 0, y = 0 }, 10)
    if pos then player.character.teleport(pos) end
    storage.character_ready = true
    log(string.format("[CROT-COMMAND] character ready at (%.1f,%.1f) tick %d",
      player.position.x, player.position.y, game.tick))
  end
  return player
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

local function total_waypoints()
  local total = 0
  for _, unit in ipairs(storage.units) do
    total = total + (state(unit).waypoint_count or 0)
  end
  return total
end

local function min_pair_distance(points)
  local best = math.huge
  for i = 1, #points do
    for j = i + 1, #points do
      local d = distance(points[i], points[j])
      if d < best then best = d end
    end
  end
  return best
end

local function find_gui(element, target)
  if not element then return nil end
  if element.name == target then return element end
  for _, child in ipairs(element.children) do
    local found = find_gui(child, target)
    if found then return found end
  end
  return nil
end

local function button_enabled(name)
  local frame = player.gui.screen["crot-commander-frame"]
  local button = find_gui(frame, name)
  if not button then return nil end
  return button.enabled
end

--- 清掉区域内的敌人和出生点残骸火焰。
--- crash-site-fire-flame 会持续灼烧停在原地的无人机，伤害事件让 AI 一直认为在交战，
--- 跟随场景永远等不到脱战；地图种子也可能偶尔把虫子/巢穴放进测试区域。
--- keep 是测试自己的炮台 unit_number 集合，不能被误删。
--- @return integer, integer 清掉的敌人数、火焰数
local function clear_dangers(center, radius, keep)
  local area = {
    { center.x - radius, center.y - radius },
    { center.x + radius, center.y + radius },
  }
  local enemies, flames = 0, 0
  for _, enemy in ipairs(surface.find_entities_filtered({ area = area, force = "enemy" })) do
    if enemy.valid and not (keep and keep[enemy.unit_number]) then
      enemy.destroy()
      enemies = enemies + 1
    end
  end
  for _, flame in ipairs(surface.find_entities_filtered({ area = area, name = "crash-site-fire-flame" })) do
    if flame.valid then
      flame.destroy()
      flames = flames + 1
    end
  end
  return enemies, flames
end

--- 交战中 AI 会按设计清掉 follow_target（脚本走位），脱战后要等下一轮 AI 才挂回。
--- 留一个宽限期，避免在“刚脱战、AI 还没跑”的窗口里误报 follow_target 丢失。
--- @return boolean 现在可以断言跟随状态
local function follow_ready_to_assert()
  -- 跟随期间持续清掉玩家附近的敌人/残骸火焰：任何漏网的危险源都会让无人机驻留交战。
  -- 地图/远程视角下 player.position 是镜头位置；角色真实位置在 physical_position。
  local player_position = player.physical_position or player.position
  local enemies, flames = clear_dangers(player_position, 64, storage.test_turrets)
  if enemies + flames > 0 then
    log(string.format("[CROT-DBG] removed %d enemies / %d flames near the follow area",
      enemies, flames))
  end

  local any_engaged, any_missing = false, false
  for _, unit in ipairs(storage.follow.units) do
    local s = state(unit)
    if s and s.engaged then any_engaged = true end
    local entity = remote.call("crot", "entity", unit)
    if not (entity and entity.follow_target) then any_missing = true end
  end

  if any_engaged then
    storage.follow.grace_until = game.tick + 120
  end
  if (any_engaged or any_missing) and game.tick < (storage.follow.grace_until or 0) then
    if not storage.follow.wait_log or game.tick - storage.follow.wait_log >= 50 then
      storage.follow.wait_log = game.tick
      local parts = {}
      for _, unit in ipairs(storage.follow.units) do
        local s = state(unit)
        local entity = remote.call("crot", "entity", unit)
        parts[#parts + 1] = string.format(
          "#%s mode=%s engaged=%s target=%s threat_pos=%s hp=%s pos=(%.1f,%.1f)",
          tostring(unit), tostring(s and s.mode), tostring(s and s.engaged),
          tostring(s and s.threat_target_id),
          s and s.threat_target and string.format("(%.1f,%.1f)", s.threat_target.x, s.threat_target.y) or "nil",
          tostring(entity and entity.health),
          s and s.position.x or -1, s and s.position.y or -1)
      end
      log(string.format("[CROT-DBG] follow wait: char=%s player=(%.1f,%.1f) | %s",
        tostring(player.character ~= nil), player_position.x, player_position.y,
        table.concat(parts, " | ")))
    end
    return false
  end
  return true
end

script.on_event(defines.events.on_entity_damaged, function(event)
  local follow = storage.follow
  local entity = event.entity
  if not (follow and entity) then return end
  for _, unit in ipairs(follow.units) do
    if unit == entity.unit_number then
      log(string.format("[CROT-DMG] tick=%d unit=%s cause=%s source=%s amount=%.2f type=%s",
        game.tick, tostring(entity.unit_number),
        tostring(event.cause and event.cause.name),
        tostring(event.source and event.source.name),
        event.final_damage_amount or -1,
        tostring(event.damage_type and event.damage_type.name)))
      return
    end
  end
end, { { filter = "type", type = "spider-vehicle" } })

script.on_init(function()
  surface = game.surfaces[1]
  player = game.players[1]
  if player and not player.character then
    pcall(function() player.create_character() end)
  end

  -- 跟随场景要求出生区全程无交战/无灼烧：
  --   1) 地图种子偶尔会把流浪虫子/巢穴放进检索范围；
  --   2) 出生点残骸的 crash-site-fire-flame 会持续灼烧停在原地的无人机，
  --      伤害事件让 AI 一直认为在交战（follow_target 按设计被清），测试永远等不到脱战。
  -- 先拆残骸（拆残骸可能溅出新的火焰），再统一清敌人/火焰；必须在创建测试炮台之前。
  for _, entity in ipairs(surface.find_entities_filtered({})) do
    if entity.valid and entity.name:sub(1, #"crash-site") == "crash-site" then
      entity.destroy()
    end
  end
  local enemies, flames = clear_dangers({ x = 0, y = 0 }, 220)
  log(string.format("[CROT-COMMAND] spawn area cleaned: enemies=%d flames=%d", enemies, flames))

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
  }

  -- 场景清理只杀"野生"敌人，测试自己的炮台要保留。
  storage.test_turrets = {
    [turret.unit_number] = true,
    [combat_turret.unit_number] = true,
  }

  storage.stage = "defend_open"
  log("[CROT-COMMAND] on_init ok, " .. #storage.units .. " drones")
end)

script.on_nth_tick(10, function()
  if game.tick == 0 then return end
  surface = surface or game.surfaces[1]
  player = player or game.players[1]
  ensure_character()
  if not storage.spawn_cleaned then
    -- 拆残骸可能在下一次 tick 才溅出火焰，开场再补一次清理。
    storage.spawn_cleaned = true
    local enemies, flames = clear_dangers({ x = 0, y = 0 }, 220, storage.test_turrets)
    if enemies + flames > 0 then
      log(string.format("[CROT-COMMAND] tick cleanup: enemies=%d flames=%d", enemies, flames))
    end
  end
  local tick = game.tick
  local stage = storage.stage
  local combat = storage.combat

  -- 通关判定放在最前面：任何场景（包括等脱战的跟随断言）卡住都会明确失败，
  -- 而不是让 handler 提前 return 后静默跑完 tick 预算。
  if storage.reported then return end
  if tick >= 1050 then
    check(stage == "done", "commander scenario not done at tick " .. tick)
    check(combat and combat.stage == "done", "combat scenario not done")
    check(storage.attack_turret and storage.attack_turret.valid, "attack turret disappeared")
    check(storage.default_mode and storage.default_mode.checked, "default mode scenario not done")
    storage.reported = true
    log("[CROT-COMMAND] CROT-COMMAND PASS")
    return
  end

  if stage == "defend_open" then
    -- 光标选中指令器就应立即出现面板（尚未选任何无人机）
    check(remote.call("crot", "commander_cursor", true), "commander_cursor(held) failed")
    local cs = cmd_state()
    check(cs and cs.panel and cs.units == 0, "commander panel did not open on cursor hold")
    local frame = player.gui.screen["crot-commander-frame"]
    check(player.opened ~= frame, "commander panel must not be registered as player.opened")
    check(find_gui(frame, "crot-commander-close") == nil, "commander panel should not have a close button")
    local help = find_gui(frame, "crot-commander-help")
    check(help ~= nil and help.type == "sprite", "commander panel should have a help sprite")
    check(cs.location and cs.location.x > cs.screen_width - 400,
      "commander panel should be anchored to the right edge")
    check(cs.location and cs.location.y >= cs.screen_height * 0.25,
      "commander panel should sit lower than the top minimap")
    check(find_gui(frame, "crot-commander-actions").visible == false,
      "patrol action group should be hidden outside patrol")
    check(button_enabled("crot-mode-follow") == false,
      "mode buttons should be disabled with 0 selected units")
    check(button_enabled("crot-mode-recall") == false,
      "recall should be disabled with 0 selected units")

    check(remote.call("crot", "commander_select", storage.units), "commander_select failed")
    cs = cmd_state()
    check(cs and cs.panel and cs.units == #storage.units, "commander panel/units wrong")
    check(cs.modes.follow == #storage.units, "new drones should default to follow")
    check(button_enabled("crot-mode-follow") == true,
      "mode buttons should enable after selecting units")
    check(button_enabled("crot-mode-recall") == true,
      "recall should enable after selecting units")
    check(button_enabled("crot-commander-patrol-start") == false,
      "patrol-start should be disabled without waypoints")

    check(remote.call("crot", "commander_click", "defend"), "defend click failed")
    cs = cmd_state()
    check(cs and cs.panel and cs.units == #storage.units, "panel should stay open after defend")
    check(cs.pending == nil, "defend should not leave a pending point")
    all_mode("defend")
    for _, unit in ipairs(storage.units) do
      local s = state(unit)
      check(distance(s.position, s.anchor) < 3, "defend anchor not in place")
    end
    -- 手上拿着本模组指令器时，选择集必须保留（右键命令依赖它）；其它遥控器的
    -- 剔除行为放在最后的 remote_guard 场景（那时已经放下指令器）。
    storage.remote_seeded = remote.call("crot", "set_remote_selection", storage.units)
    storage.remote_seed_visible = #remote.call("crot", "remote_selection")
    storage.stage = "attack_open"
    log("[CROT-COMMAND] defend-in-place ok at tick " .. tick)

  elseif stage == "attack_open" then
    check(storage.remote_seeded == #storage.units, "could not seed remote selection")
    check(storage.remote_seed_visible == #storage.units,
      "engine cleared remote selection before guard ran")
    check(#remote.call("crot", "remote_selection") == #storage.units,
      "commander-held selection must be preserved for right-click commands")
    check(remote.call("crot", "commander_click", "attack"), "attack click failed")
    check(cmd_state() and cmd_state().pending == "attack", "attack pending missing")
    check(button_enabled("crot-mode-attack") == false,
      "pending attack button should be disabled")
    check(button_enabled("crot-mode-follow") == true,
      "non-pending mode button should stay enabled")

    check(remote.call("crot", "commander_point", 80, 80), "attack point failed")
    local cs = cmd_state()
    check(cs and cs.panel and cs.units == #storage.units, "panel should stay open after attack point")
    check(cs.pending == nil, "attack pending should clear after point")
    check(button_enabled("crot-mode-attack") == true,
      "attack button should re-enable after applying the point")
    all_mode("attack")
    local sortie = remote.call("crot", "sortie_info", storage.units[1])
    check(sortie and sortie.total >= 1, "attack sortie did not mark turret")

    local anchors = {}
    for _, unit in ipairs(storage.units) do anchors[#anchors + 1] = state(unit).anchor end
    check(min_pair_distance(anchors) >= 2.4,
      "attack gather points overlap: " .. string.format("%.2f", min_pair_distance(anchors)))
    storage.stage = "patrol_open"
    log("[CROT-COMMAND] attack point/marking/formation ok at tick " .. tick)

  elseif stage == "patrol_open" then
    check(remote.call("crot", "commander_click", "patrol"), "patrol click failed")
    check(cmd_state() and cmd_state().pending == "patrol", "patrol pending missing")
    check(find_gui(player.gui.screen["crot-commander-frame"], "crot-commander-actions").visible == true,
      "patrol action group should show after selecting patrol")

    check(remote.call("crot", "commander_point", 20, 15), "patrol point 1 failed")
    check(cmd_state() and cmd_state().waypoints == 1, "patrol waypoint 1 missing")
    local first = {}
    for _, unit in ipairs(storage.units) do
      local s = state(unit)
      check(s.waypoint_count == 1, "unit missing waypoint 1")
      first[#first + 1] = s.waypoints[1]
    end
    check(min_pair_distance(first) >= 2.4, "patrol waypoint 1 formation overlaps")

    check(remote.call("crot", "commander_point", 30, 25), "patrol point 2 failed")
    check(cmd_state() and cmd_state().waypoints == 2, "patrol waypoint 2 missing")
    local second = {}
    for _, unit in ipairs(storage.units) do
      local s = state(unit)
      check(s.waypoint_count == 2, "unit missing waypoint 2")
      second[#second + 1] = s.waypoints[2]
    end
    check(min_pair_distance(second) >= 2.4, "patrol waypoint 2 formation overlaps")
    check(button_enabled("crot-commander-patrol-start") == true,
      "patrol-start should enable after waypoints exist")

    local route_info = remote.call("crot", "patrol_route_info")
    check(route_info.routes == 1, "patrol should use exactly one shared route")
    check(route_info.list[1].count == 2, "shared route should have 2 waypoints")
    check(route_info.list[1].members == #storage.units, "shared route should include all selected drones")
    check(route_info.list[1].renders > 0, "shared route should create render objects (line + numbered waypoints)")

    -- 地面航点圆/序号必须画在鼠标点击中心，而不是队长的阵列槽位；
    -- 每架无人机自己的 waypoints 仍按阵列展开（上面的 min_pair_distance 断言）。
    local route_points = route_info.list[1].waypoints
    check(route_points and #route_points == 2, "shared route should store click-center waypoints")
    check(math.abs(route_points[1].x - 20) < 0.01 and math.abs(route_points[1].y - 15) < 0.01,
      "patrol marker 1 must be at the clicked point, got "
      .. tostring(route_points[1].x) .. "," .. tostring(route_points[1].y))
    check(math.abs(route_points[2].x - 30) < 0.01 and math.abs(route_points[2].y - 25) < 0.01,
      "patrol marker 2 must be at the clicked point, got "
      .. tostring(route_points[2].x) .. "," .. tostring(route_points[2].y))

    -- 左键点空地只更新选择，绝不追加航点
    local before = total_waypoints()
    check(remote.call("crot", "commander_select", {}), "empty left-click failed")
    check(cmd_state() and cmd_state().units == 0, "empty selection should clear units")
    check(total_waypoints() == before, "left-click ground added a patrol waypoint")

    -- 重新选机；取消指令器必须同时清掉 pending 巡逻，重新打开后右键不能继续加航点
    check(remote.call("crot", "commander_select", storage.units), "reselect failed")
    check(remote.call("crot", "commander_cursor", false), "commander_cursor(cleared) failed")
    check(cmd_state() == nil, "cursor clear did not close/clear commander")
    check(total_waypoints() == before, "cursor clear added waypoints")

    check(remote.call("crot", "commander_cursor", true), "commander_cursor(reopen) failed")
    local reopened = cmd_state()
    check(reopened and reopened.panel and reopened.units == 0, "commander did not reopen")
    check(reopened.pending == nil, "pending patrol leaked across commander selection")
    check(button_enabled("crot-mode-recall") == false,
      "reopened panel should disable actions with 0 units")
    check(remote.call("crot", "patrol_route_info").routes == 1,
      "shared patrol route should survive a commander cursor cycle")
    remote.call("crot", "commander_point", 5, 5)
    check(total_waypoints() == before, "right-click with no units added waypoints")

    -- 旧航点仍在；重新选机后直接开始巡逻
    check(remote.call("crot", "commander_select", storage.units), "reselect after reopen failed")
    check(total_waypoints() == before, "existing waypoints lost on cursor cycle")
    check(remote.call("crot", "commander_click", "patrol-start"), "patrol-start failed")
    storage.patrol_start = { x = state(storage.units[1]).position.x, y = state(storage.units[1]).position.y }
    storage.stage = "patrol_move"
    log("[CROT-COMMAND] patrol waypoints/formation/cursor lifecycle ok at tick " .. tick)

  elseif stage == "patrol_move" and tick >= 70 then
    local s = state(storage.units[1])
    local moved = distance(s.position, storage.patrol_start)
    check(moved > 0.5, "patrol drone did not move (moved " .. string.format("%.1f", moved) .. ")")
    storage.stage = "follow_open"
    log("[CROT-COMMAND] patrol movement ok at tick " .. tick)

  elseif stage == "follow_open" then
    check(cmd_state() and cmd_state().panel and cmd_state().units == #storage.units,
      "panel should stay open between modes")
    check(remote.call("crot", "commander_click", "follow"), "follow click failed")
    check(find_gui(player.gui.screen["crot-commander-frame"], "crot-commander-actions").visible == false,
      "patrol action group should hide after leaving patrol")
    all_mode("follow")

    -- 跟随必须测真正走 AI 的一路：玩家自己的角色 + player_index=1 的无人机。
    -- 指令器的 4 架是 owner 0（没有机主），AI 根本不会处理它们的 follow 分支。
    ensure_character()
    check(player and player.character, "follow scenario needs a real character")
    player.force.maximum_following_robot_count = 50

    local follow_units = {}
    for i = 1, 3 do
      local pos = land("defender-unit", {
        x = player.position.x + (i - 2) * 4,
        y = player.position.y + 18,
      }, 20)
      check(pos ~= nil, "cannot place follow drone " .. i)
      local unit = remote.call("crot", "spawn", "defender", "mk1", pos, player.index)
      check(unit ~= nil, "follow drone spawn failed")
      check(remote.call("crot", "set_mode", unit, "follow", pos.x, pos.y),
        "setting follow mode failed")
      follow_units[#follow_units + 1] = unit
    end

    storage.follow = { units = follow_units, tick = tick }
    storage.stage = "follow_approach"
    log(string.format("[CROT-COMMAND] follow mode with %d owned drones at tick %d",
      #follow_units, tick))

  elseif stage == "follow_approach" and tick >= storage.follow.tick + 240 then
    if not follow_ready_to_assert() then return end

    local worst = 0
    for _, unit in ipairs(storage.follow.units) do
      local s = state(unit)
      check(s and s.mode == "follow", "owned follow drone lost follow mode")
      local entity = remote.call("crot", "entity", unit)
      if not (entity and entity.follow_target) then
        log(string.format(
          "[CROT-DBG] FAIL #%s valid=%s health=%s mode=%s engaged=%s off=%s ap=%s d=%.1f stickers=%d",
          tostring(unit), tostring(entity and entity.valid), tostring(entity and entity.health),
          tostring(s and s.mode), tostring(s and s.engaged),
          tostring(entity and entity.follow_offset ~= nil),
          tostring(entity and entity.autopilot_destination ~= nil),
          s and distance(s.position, player.position) or -1,
          entity and #(entity.stickers or {}) or -1))
      end
      -- 回归点：写 autopilot_destination 会清掉引擎 follow_target（旧版因此完全不动）。
      check(entity and entity.follow_target ~= nil,
        "engine follow_target was cleared by the AI")
      check(entity and entity.follow_offset ~= nil, "follow_offset missing")
      worst = math.max(worst, distance(s.position, player.position))
    end
    check(worst < 12, "follow drones did not come near the player (max "
      .. string.format("%.1f", worst) .. ")")

    storage.follow.tick = tick
    player.character.teleport({
      x = player.position.x + 20,
      y = player.position.y,
    })
    storage.stage = "follow_move"
    log(string.format("[CROT-COMMAND] follow approach ok (max %.1f) at tick %d",
      worst, tick))

  elseif stage == "follow_move" and tick >= storage.follow.tick + 260 then
    if not follow_ready_to_assert() then return end

    local worst = 0
    for _, unit in ipairs(storage.follow.units) do
      local s = state(unit)
      check(s and s.mode == "follow", "follow drone left follow mode after the player moved")
      worst = math.max(worst, distance(s.position, player.position))
    end
    check(worst < 12, "follow drones did not catch up after the player moved (max "
      .. string.format("%.1f", worst) .. ")")

    -- 地图视角回归：只平移镜头到 350 格外，角色物理位置不动。旧实现用
    -- player.position（镜头）判断跟随距离，会在下一轮误把无人机转成防御。
    local physical = player.physical_position or player.position
    local camera = { x = physical.x + 350, y = physical.y }
    local ok, err = pcall(function()
      player.set_controller({
        type = defines.controllers.remote,
        surface = surface,
        position = camera,
      })
    end)
    check(ok, "could not enter remote view: " .. tostring(err))
    check(player.controller_type == defines.controllers.remote,
      "player did not enter remote controller")
    storage.follow.tick = tick
    storage.follow.physical = { x = physical.x, y = physical.y }
    storage.follow.camera = camera
    storage.stage = "follow_remote_view"
    log(string.format("[CROT-COMMAND] follow remote-view entered at tick %d; physical=(%.1f,%.1f) camera=(%.1f,%.1f)",
      tick, physical.x, physical.y, camera.x, camera.y))

  elseif stage == "follow_remote_view" and tick >= storage.follow.tick + 120 then
    if not follow_ready_to_assert() then return end

    check(player.controller_type == defines.controllers.remote,
      "player left remote view during follow remote-view test")
    local physical = player.physical_position or player.position
    check(distance(player.position, physical) > 300,
      "remote camera did not move beyond the follow break distance")
    check(distance(physical, storage.follow.physical) < 4,
      "panning map moved the player's physical position")
    check(player.character and distance(player.character.position, physical) < 4,
      "character position does not match physical_position in remote view")

    local worst = 0
    for _, unit in ipairs(storage.follow.units) do
      local s = state(unit)
      check(s and s.mode == "follow",
        "camera pan in remote view made follow drone switch to " .. tostring(s and s.mode))
      local entity = remote.call("crot", "entity", unit)
      check(entity and entity.follow_target ~= nil,
        "remote view camera pan cleared engine follow_target")
      worst = math.max(worst, distance(s.position, physical))
    end
    check(worst < 12, "follow drones left their physical character in remote view (max "
      .. string.format("%.1f", worst) .. ")")

    local restored, restore_err = pcall(function()
      player.set_controller({ type = defines.controllers.character, character = player.character })
    end)
    check(restored, "could not restore character controller: " .. tostring(restore_err))
    check(player.controller_type == defines.controllers.character,
      "player did not return to character controller")

    -- 恢复角色视角后，真正把角色瞬移 250 格，验证旧的超距转防御规则仍有效。
    storage.follow.tick = tick
    player.character.teleport({
      x = player.position.x + 250,
      y = player.position.y,
    })
    storage.stage = "follow_break"
    log(string.format("[CROT-COMMAND] follow remote-view pan ok (max %.1f) at tick %d",
      worst, tick))

  elseif stage == "follow_break" and tick >= storage.follow.tick + 60 then
    for _, unit in ipairs(storage.follow.units) do
      local s = state(unit)
      check(s and s.mode == "defend", "follow drone beyond break distance should switch to defend")
    end
    -- 角色回到出生区，后面的移动/召回场景继续在附近进行。
    local home = land("character", { x = 0, y = 0 }, 10)
    if home then player.character.teleport(home) end
    storage.stage = "move_open"
    log("[CROT-COMMAND] follow break-to-defend ok at tick " .. tick)

  elseif stage == "move_open" then
    check(cmd_state() and cmd_state().panel and cmd_state().units == #storage.units,
      "panel should stay open before move")
    check(remote.call("crot", "commander_point", 0, 40), "move point failed")
    all_mode("move")
    local targets = {}
    for _, unit in ipairs(storage.units) do targets[#targets + 1] = state(unit).move_target end
    check(min_pair_distance(targets) >= 2.4,
      "move targets overlap: " .. string.format("%.2f", min_pair_distance(targets)))
    check(cmd_state().pending == nil, "move should not leave pending mode")
    storage.stage = "recall_open"
    log("[CROT-COMMAND] move command/formation ok at tick " .. tick)

  elseif stage == "recall_open" then
    -- 指令器召回：只收回半径内的无人机，半径外的保持部署
    local base = player.position or { x = -55, y = 12 }
    local near = {}
    for i = 1, 3 do
      local pos = land("defender-unit", { x = base.x + i * 2, y = base.y + 6 })
      check(pos ~= nil, "cannot place recall drone " .. i)
      local unit = remote.call("crot", "spawn", "defender", "mk1", pos, 0)
      check(unit ~= nil, "recall drone spawn failed")
      near[#near + 1] = unit
    end
    local far_pos = land("defender-unit", { x = base.x + 120, y = base.y + 80 })
    check(far_pos ~= nil, "cannot place far recall drone")
    local far = remote.call("crot", "spawn", "defender", "mk1", far_pos, 0)
    check(far ~= nil, "far recall drone spawn failed")

    local all = {}
    for _, unit in ipairs(near) do all[#all + 1] = unit end
    all[#all + 1] = far
    check(remote.call("crot", "commander_select", all), "recall select failed")
    log(string.format("[CROT-COMMAND] recall selection=%d player=(%.1f,%.1f) nearD=%.1f farD=%.1f",
      cmd_state().units,
      player.position.x, player.position.y,
      distance(state(near[1]).position, player.position),
      distance(state(far).position, player.position)))
    local drones_before = remote.call("crot", "state").drones
    check(remote.call("crot", "commander_click", "recall"), "recall click failed")
    -- 召回二次确认是逐用户设置：默认开时第一次只进入确认态，再点一次才执行。
    if remote.call("crot", "entity", near[1]) ~= nil then
      check(remote.call("crot", "commander_click", "recall"), "recall confirm click failed")
    end
    log(string.format("[CROT-COMMAND] recall state units=%d pending=%s",
      cmd_state() and cmd_state().units or -1,
      tostring(cmd_state() and cmd_state().pending)))

    for _, unit in ipairs(near) do
      check(remote.call("crot", "entity", unit) == nil,
        "near drone was not recalled")
    end
    check(remote.call("crot", "entity", far) ~= nil,
      "far drone should stay deployed outside recall radius")

    storage.recall = {
      near = near,
      far = far,
      tick = tick,
      drones_before = drones_before,
    }
    storage.stage = "recall_wait"
    log("[CROT-COMMAND] recall radius filtering ok at tick " .. tick)

  elseif stage == "recall_wait" and tick >= storage.recall.tick + 120 then
    check(remote.call("crot", "entity", storage.recall.far) ~= nil,
      "far drone disappeared after recall")
    if player.character then
      local inv = player.get_inventory(defines.inventory.character_main)
      local returned = inv and inv.get_item_count("defender-unit-capsule") or 0
      check(returned >= 3, "recalled capsules did not reach the player inventory")
    end

    local after = remote.call("crot", "state")
    check(after.drones == storage.recall.drones_before - 3,
      "recall left an extra drone behind (before=" .. tostring(storage.recall.drones_before)
      .. " after=" .. tostring(after.drones) .. ")")
    check(after.recall_pending == 0, "recall projectiles should have landed")

    -- 放下指令器（面板关闭），模拟其它蜘蛛遥控器选中我方无人机：
    -- 每 tick 的 guard 必须把它们从选择集里剔除。这里明确把原版遥控器拿在
    -- 光标里（之前测试没有持有真实遥控器，无法覆盖光标分支）。
    check(remote.call("crot", "commander_cursor", false), "commander_cursor(cleared) failed")
    player.cursor_stack.set_stack({ name = "spidertron-remote", count = 1 })
    check(player.cursor_stack.valid_for_read and player.cursor_stack.name == "spidertron-remote",
      "could not hold vanilla spidertron remote")
    check(remote.call("crot", "set_remote_selection", storage.units) == #storage.units,
      "could not seed foreign remote selection")
    check(#remote.call("crot", "remote_selection") == #storage.units,
      "foreign remote selection seed did not stick")
    storage.stage = "remote_guard"
    log("[CROT-COMMAND] recall capsule delivery ok at tick " .. tick)

  elseif stage == "remote_guard" then
    check(#remote.call("crot", "remote_selection") == 0,
      "foreign remote selection still contains CRO drones after guard")

    -- 1) 右键事件本身：模拟引擎已经把 autopilot_destination 写到远处，再派发
    -- on_player_used_spidertron_remote。仅靠下一 tick 的 guard 来不及阻止这
    -- 个瞬间的引擎移动，所以事件处理器必须立即恢复 AI 的上一轮合法目标。
    local foreign_unit = storage.units[1]
    local foreign_entity = remote.call("crot", "entity", foreign_unit)
    check(foreign_entity and foreign_entity.valid, "foreign remote test drone missing")
    local before = state(foreign_unit)
    local expected_dest = before.destination
    check(remote.call("crot", "set_remote_selection", { foreign_unit }) == 1,
      "could not seed foreign remote selection for event test")
    foreign_entity.autopilot_destination = { x = 300, y = -300 }
    check(remote.call("crot", "debug_use_spidertron_remote", 300, -300),
      "could not dispatch foreign remote-use event")
    check(#remote.call("crot", "remote_selection") == 0,
      "foreign remote event did not immediately clear the selection")
    if expected_dest then
      local actual = foreign_entity.autopilot_destination
      check(actual and distance(actual, expected_dest) <= 0.5,
        "foreign remote event did not restore the drone's own AI destination")
    else
      check(foreign_entity.autopilot_destination == nil,
        "foreign remote event left an engine destination without an AI target")
    end
    log("[CROT-COMMAND] foreign remote command cancelled on event at tick " .. tick)

    -- 2) 本模组指令器的同一事件仍必须工作：dispatcher 不能把两者都拦截。
    check(remote.call("crot", "commander_cursor", true), "commander_cursor(reopen) failed")
    check(remote.call("crot", "commander_select", { foreign_unit }), "commander_select for event failed")
    local command_pos = { x = player.physical_position.x + 7, y = player.physical_position.y }
    check(remote.call("crot", "debug_use_spidertron_remote", command_pos.x, command_pos.y),
      "could not dispatch own commander remote-use event")
    local after = state(foreign_unit)
    check(after and after.mode == "move",
      "own commander event did not apply move mode (got " .. tostring(after and after.mode) .. ")")
    check(after.move_target and distance(after.move_target, command_pos) <= 0.25,
      "own commander event did not use the clicked position")
    check(#remote.call("crot", "remote_selection") == 1,
      "own commander event must keep its engine selection")
    check(remote.call("crot", "commander_cursor", false), "commander_cursor(clear after event) failed")
    log("[CROT-COMMAND] own commander event remains active at tick " .. tick)

    storage.stage = "done"
    log("[CROT-COMMAND] foreign remote selection guard + event cancel ok at tick " .. tick)

  elseif stage == "done" then
    -- 默认模式回归：手抛胶囊时 event.source 是 character（没有 last_user），
    -- 旧实现解析不到投掷者 → 新机永远 follow。这里用真实投掷路径验证。
    if not storage.default_mode then
      check(remote.call("crot", "debug_set_default_mode", "defend"), "debug_set_default_mode failed")
      local position = { x = player.position.x + 6, y = player.position.y }
      player.cursor_stack.set_stack({ name = "defender-unit-capsule", count = 1 })
      player.use_from_cursor(position)
      storage.default_mode = { tick = tick, position = position }
      log("[CROT-COMMAND] default-mode capsule thrown at tick " .. tick)
    elseif not storage.default_mode.checked and tick >= storage.default_mode.tick + 90 then
      local position = storage.default_mode.position
      local drones = surface.find_entities_filtered({
        area = { { position.x - 14, position.y - 14 }, { position.x + 14, position.y + 14 } },
        name = "defender-unit",
      })
      check(#drones >= 1, "capsule-thrown drone did not land near the throw point")
      local s = state(drones[1].unit_number)
      check(s ~= nil, "capsule-thrown drone_state missing")
      check(s.mode == "defend",
        "capsule-thrown drone must use the default mode setting, got " .. tostring(s.mode))
      storage.default_mode.checked = true
      log("[CROT-COMMAND] capsule-thrown drone used the default mode (defend) at tick " .. tick)
    end
  end

  -- ============================================================
  -- 交战运动：接近 / 盘旋 / 返回
  -- ============================================================
  if combat then
    local s = state(combat.unit)
    if combat.stage == "wait" then
      if s and s.combat_target_id == combat.turret.unit_number then
        combat.stage = "engage"
        combat.engage_tick = tick
        combat.engage_position = { x = s.position.x, y = s.position.y }
        combat.transitions = 0
        combat.reversals = 0
        combat.last_leg_index = nil
        combat.last_leg = nil
        combat.last_direction = nil
        log("[CROT-COMMAND] combat target acquired at tick " .. tick)
      elseif tick > 200 then
        error("[CROT-COMMAND FAIL] defend drone did not acquire combat turret")
      end

    elseif combat.stage == "engage" then
      -- 测试炮台/机体都保持满血，以便观察长时间盘旋（不改变 AI 逻辑）。
      local combat_entity = remote.call("crot", "entity", combat.unit)
      if combat_entity and combat_entity.valid then
        combat_entity.health = combat_entity.max_health
      end
      if combat.turret and combat.turret.valid then
        combat.turret.health = combat.turret.max_health
      end

      local d = distance(s.position, combat.turret.position)
      check(d >= 4 and d <= 25, "combat distance out of band: " .. string.format("%.1f", d))

      local cm = s.combat_move
      if cm and cm.phase == "orbit" and cm.leg then
        if combat.last_leg then
          if cm.leg_index ~= combat.last_leg_index then
            -- 新弧段只能在到达上一预设航点附近后才会产生（测试炮台固定不动，
            -- 且 330 tick 远小于 600 tick 的超时兜底，因此这里必须真正到点）。
            local arrival = distance(s.position, combat.last_leg)
            check(arrival <= 4.0,
              "new orbit leg chosen before reaching previous leg (distance "
              .. string.format("%.2f", arrival) .. ")")
            check(distance(cm.leg, combat.last_leg) >= 6.0,
              "next orbit leg jumps back near the previous point")
            combat.transitions = combat.transitions + 1
            if combat.last_direction and cm.direction ~= combat.last_direction then
              combat.reversals = combat.reversals + 1
            end
            combat.last_leg_index = cm.leg_index
            combat.last_leg = { x = cm.leg.x, y = cm.leg.y }
          end
        else
          combat.last_leg_index = cm.leg_index
          combat.last_leg = { x = cm.leg.x, y = cm.leg.y }
        end
        combat.last_direction = cm.direction
      end
      if distance(s.position, combat.engage_position) > 1.5 then
        combat.moved = true
      end
      if tick >= combat.engage_tick + 330 then
        check(combat.moved, "combat drone never moved into orbit")
        check(combat.transitions >= 1,
          "combat drone did not complete an orbit leg and select the next one")
        check(combat.reversals == 0,
          "orbit reversed direction inside the 15 second minimum hold window")
        check(combat.transitions <= 8,
          "orbit leg was retargeted too frequently (" .. combat.transitions .. " transitions in 330 ticks)")
        combat.turret.destroy()
        combat.stage = "return"
        combat.return_deadline = tick + 400
        log(string.format("[CROT-COMMAND] combat orbit arrival-gated ok: %d transitions, %d reversals at tick %d",
          combat.transitions, combat.reversals, tick))
      end

    elseif combat.stage == "return" then
      if s and s.combat_target == nil and distance(s.position, combat.anchor) < 10 then
        combat.stage = "done"
        log("[CROT-COMMAND] combat return ok at tick " .. tick)
      elseif tick > (combat.return_deadline or (combat.engage_tick + 800)) then
        error("[CROT-COMMAND FAIL] combat drone did not return")
      end
    end
  end
end)
