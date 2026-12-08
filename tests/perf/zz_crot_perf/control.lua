--[[
  Combat Robot Legion 1000 架性能场景。

  - 生成 N 架 defender（默认 1000）
  - 分成攻击 / 防御 / 巡逻 / 移动四组
  - 创建并持续回血若干敌方炮台，让 AI 一直处于交战/寻路状态
  - AI_DISABLED = true 的副本用于 "AI 关闭" 基线；tools/test-perf.ps1 会改写这一行

  所有状态放 storage；--create 与 --benchmark 是两次执行。
]]

local function distance(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

local surface

local AI_DISABLED = false

local function land_position(name, near, radius)
  local r = radius or 10
  while r <= 900 do
    local position = surface.find_non_colliding_position(name, near, r, 1)
    if position then return position end
    r = r + 20
  end
  return nil
end

local function create_turret(position)
  local turret = surface.create_entity({
    name = "gun-turret",
    position = position,
    force = "enemy",
  })
  return turret
end

local function add_turret(list, position)
  local turret = create_turret(position)
  if turret then
    list[#list + 1] = { position = { x = turret.position.x, y = turret.position.y } }
  end
end

script.on_init(function()
  surface = game.surfaces[1]
  local force = game.forces.player
  force.maximum_following_robot_count = 4000

  local spawned = {}
  local total = 1000
  local cluster_centers = {
    { x = -600, y = -400 },
    { x = -200, y = -400 },
    { x = 200, y = -400 },
    { x = 600, y = -400 },
  }

  for index = 1, total do
    local cluster = cluster_centers[((index - 1) % #cluster_centers) + 1]
    local col = math.floor(((index - 1) / #cluster_centers)) % 35
    local row = math.floor((index - 1) / (#cluster_centers * 35))
    local near = {
      x = cluster.x + (col - 17) * 1.6,
      y = cluster.y + (row - 14) * 1.6,
    }
    local position = surface.find_non_colliding_position("defender-unit", near, 8, 0.5)
    if position then
      local unit_number = remote.call("crot", "spawn", "defender", "mk1", position, 0)
      if unit_number then spawned[#spawned + 1] = unit_number end
    end
  end

  local count = #spawned
  log(string.format("[PERF] spawned %d/%d drones", count, total))

  local turrets = {}
  local attack_units = {}
  local defend_units = {}
  local patrol_units = {}
  local move_units = {}

  for index = 1, count do
    if index <= math.floor(count * 0.40) then
      attack_units[#attack_units + 1] = spawned[index]
    elseif index <= math.floor(count * 0.70) then
      defend_units[#defend_units + 1] = spawned[index]
    elseif index <= math.floor(count * 0.90) then
      patrol_units[#patrol_units + 1] = spawned[index]
    else
      move_units[#move_units + 1] = spawned[index]
    end
  end

  -- 攻击组：在集结点周围放炮台，保持在攻击半径内
  local rally = cluster_centers[1]
  for i = 1, 8 do
    local angle = (i / 8) * math.pi * 2
    local position = land_position("gun-turret", {
      x = rally.x + math.cos(angle) * 55,
      y = rally.y + math.sin(angle) * 55,
    }, 10)
    if position then add_turret(turrets, position) end
  end
  remote.call("crot", "set_attack", attack_units, rally.x, rally.y)

  -- 防御组：以第二个集结点为 anchor，附近放炮台
  local defend_anchor = cluster_centers[2]
  for i = 1, 6 do
    local angle = (i / 6) * math.pi * 2
    local position = land_position("gun-turret", {
      x = defend_anchor.x + math.cos(angle) * 45,
      y = defend_anchor.y + math.sin(angle) * 45,
    }, 10)
    if position then add_turret(turrets, position) end
  end
  for _, unit_number in ipairs(defend_units) do
    remote.call("crot", "set_mode", unit_number, "defend", defend_anchor.x, defend_anchor.y)
  end

  -- 巡逻组：给两个航点
  for _, unit_number in ipairs(patrol_units) do
    remote.call("crot", "set_mode", unit_number, "patrol", cluster_centers[3].x + 20, cluster_centers[3].y)
    remote.call("crot", "set_mode", unit_number, "patrol", cluster_centers[3].x + 40, cluster_centers[3].y + 20)
    remote.call("crot", "set_patrol_active", unit_number, true)
  end

  -- 移动组：给一个 40 格外的目标点
  for _, unit_number in ipairs(move_units) do
    remote.call("crot", "set_mode", unit_number, "move",
      cluster_centers[4].x + 40, cluster_centers[4].y + 30)
  end

  storage.perf = {
    turrets = turrets,
    units = count,
  }

  if AI_DISABLED then
    remote.call("crot", "set_ai_enabled", false)
    log("[PERF] AI disabled for baseline")
  end

  log(string.format("[PERF] ready: attack=%d defend=%d patrol=%d move=%d turrets=%d",
    #attack_units, #defend_units, #patrol_units, #move_units, #turrets))
end)

-- 保持炮台存活/回血，让 AI 持续处于交战状态
script.on_nth_tick(10, function()
  local perf = storage.perf
  if not perf then return end
  surface = surface or game.surfaces[1]

  for _, entry in ipairs(perf.turrets) do
    local turret = surface.find_entity("gun-turret", entry.position)
    if turret and turret.valid then
      turret.health = turret.max_health
    else
      turret = create_turret(entry.position)
    end
  end
end)
