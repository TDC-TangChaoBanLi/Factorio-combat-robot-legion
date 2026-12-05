--[[
  无人机港逻辑：
    - 机械臂 / 物流机器人把三种胶囊送进港口库存
    - 每 crot-port-deploy-interval tick 尝试部署一架（全局轮询，避免所有港同 tick 爆发）
    - 部署位置在港口周围 radius 内找空位；机型按该势力已研究的最高 mk
    - GUI：模式四选一、半径、召回；显示已部署数量

  性能：
    - 端口之间用 round-robin，每 tick 只处理一个港口
    - 全局部署预算 crot-global-deploy-budget 限制每 tick 最多生成几架
    - 换装 / 部署都不会在同一 tick 处理上千架
]]

local Models = require("prototypes/config/models")
local Capacity = require("scripts/capacity")
local Deploy = require("scripts/deploy")
local Runtime = require("scripts/config")

local M = {}

local CAPSULE_TO_MODEL = {}
for model, capsule in pairs(Models.capsule) do
  CAPSULE_TO_MODEL[capsule] = model
end

local CAPSULE_ORDER = { "defender", "sentry", "destroyer" }

local FRAME = "crot-port-frame"

local function global_int(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return math.floor(setting.value) end
  return default
end

local function global_flag(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "boolean" then return setting.value end
  return default
end

-- ============================================================
-- 注册 / 注销
-- ============================================================

function M.register(entity)
  local unit_number = entity.unit_number
  if storage.crot.port[unit_number] then return end

  storage.crot.port[unit_number] = {
    unit_number = unit_number,
    entity = entity,
    mode = "defend",
    radius = Runtime.port_radius_default,
    attack_gather = nil,   -- nil = 跟随全局设置 crot-attack-gather
    deployed = {},
    next_tick = game.tick,
  }
  storage.crot.port_list[#storage.crot.port_list + 1] = unit_number
end

function M.unregister(unit_number)
  local port = storage.crot.port[unit_number]
  if not port then return end

  -- 港口没了，已部署的无人机保留，转为守卫当前位置
  for drone_unit_number, drone in pairs(port.deployed) do
    local record = storage.crot.drone[drone_unit_number]
    if record then
      record.mode = "defend"
      record.anchor = drone and drone.valid and { x = drone.position.x, y = drone.position.y } or record.anchor
    end
  end

  storage.crot.port[unit_number] = nil

  local list = storage.crot.port_list
  for i = #list, 1, -1 do
    if list[i] == unit_number then table.remove(list, i) end
  end
end

-- ============================================================
-- 部署
-- ============================================================

local function pick_capsule(inventory)
  local total = 0
  local counts = {}
  for _, model in ipairs(CAPSULE_ORDER) do
    local name = Models.capsule[model]
    local count = inventory.get_item_count(name)
    counts[model] = count
    total = total + count
  end
  if total <= 0 then return nil end

  -- 按库存比例加权随机
  local roll = math.random(total)
  local acc = 0
  for _, model in ipairs(CAPSULE_ORDER) do
    acc = acc + (counts[model] or 0)
    if roll <= acc then return model end
  end
  return CAPSULE_ORDER[1]
end

local function per_port_cap(port)
  if not global_flag("crot-port-cap-limit-switch", false) then return math.huge end
  local ports = math.max(1, #storage.crot.port_list)
  return math.max(1, math.ceil(Capacity.limit(port.entity.force) / ports))
end

local function count_deployed(port)
  local count = 0
  for unit_number, entity in pairs(port.deployed) do
    if entity and entity.valid then
      count = count + 1
    else
      -- 被拆/召回的残留在下一次计数时顺手清理
      port.deployed[unit_number] = nil
    end
  end
  return count
end

local function try_deploy(port)
  if game.tick < port.next_tick then return end

  local interval = math.max(5, global_int("crot-port-deploy-interval", 30))
  port.next_tick = game.tick + interval

  local entity = port.entity
  if not (entity and entity.valid) then return end

  local force = entity.force
  local surface = entity.surface

  if not Capacity.has_room(force, surface) then return end
  if count_deployed(port) >= per_port_cap(port) then return end

  local inventory = entity.get_inventory(defines.inventory.chest)
  if not inventory then return end

  local model = pick_capsule(inventory)
  if not model then return end

  local mk = Deploy.highest_mk(force)
  local name = Models.entity_name(model, mk)

  local position = surface.find_non_colliding_position(name, entity.position, port.radius, 1)
  if not position then return end

  local drone = surface.create_entity({
    name = name,
    position = position,
    force = force,
    create_build_effect_smoke = true,
  })
  if not drone then return end

  inventory.remove({ name = Models.capsule[model], count = 1 })

  -- 港口部署的无人机归属一个"无主编组"，但模式 / 守卫点来自港口
  local owner = { index = 0, force = force, valid = false, character = nil }
  Deploy.register(drone, owner, model, mk)

  local record = storage.crot.drone[drone.unit_number]
  if record then
    record.mode = port.mode
    record.anchor = { x = entity.position.x, y = entity.position.y }
    record.attack_gather = port.attack_gather   -- nil = 全局
    if record.mode == "attack" then Deploy.rearm_attack(record) end
    Deploy.apply_mode(record, drone, owner)
  end

  port.deployed[drone.unit_number] = drone
end

-- ============================================================
-- 召回
-- ============================================================

function M.recall(port)
  local entity = port.entity
  local force = entity and entity.valid and entity.force or nil

  for unit_number, drone in pairs(port.deployed) do
    local record = storage.crot.drone[unit_number]
    if record then
      local capsule = Models.capsule[record.model]
      local inserted = false

      if entity and entity.valid then
        local inventory = entity.get_inventory(defines.inventory.chest)
        if inventory then
          inserted = (inventory.insert({ name = capsule, count = 1 }) or 0) > 0
        end
      end

      if not inserted and drone and drone.valid then
        drone.surface.spawn_item({ name = capsule, position = drone.position, force = force })
      end

      Deploy.unregister(unit_number)
      if drone and drone.valid then drone.destroy() end
    end
    port.deployed[unit_number] = nil
  end
end

-- ============================================================
-- GUI
-- ============================================================

local MODES = { "follow", "defend", "attack", "patrol" }

local function close_gui(player)
  local frame = player.gui.screen[FRAME]
  if frame then frame.destroy() end
  storage.crot.port_gui[player.index] = nil
end

local function open_gui(player, port)
  close_gui(player)
  storage.crot.port_gui[player.index] = port.unit_number

  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    caption = { "crot.port-title" },
    direction = "vertical",
  })

  local deployed = frame.add({ type = "label", name = "crot-port-deployed", caption = "" })
  deployed.caption = { "crot.port-deployed", count_deployed(port) }

  local buttons = frame.add({ type = "table", column_count = 2 })
  for _, mode in ipairs(MODES) do
    buttons.add({
      type = "button",
      name = "crot-port-mode-" .. mode,
      caption = { "crot.mode-" .. mode },
      style = "button",
    })
  end

  frame.add({ type = "button", name = "crot-port-recall", caption = { "crot.port-recall" } })
  frame.add({ type = "button", name = "crot-port-close", caption = { "crot.commander-close" } })

  frame.force_auto_center()
end

function M.on_gui_opened(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == Models.DRONE_PORT) then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local port = storage.crot.port[entity.unit_number]
  if not port then
    M.register(entity)
    port = storage.crot.port[entity.unit_number]
  end

  if port then open_gui(player, port) end
end

function M.on_gui_click(event)
  local element = event.element
  if not (element and element.valid) then return end

  local name = element.name
  if name:sub(1, 10) ~= "crot-port-" then return false end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  local unit_number = storage.crot.port_gui[player.index]
  local port = unit_number and storage.crot.port[unit_number]
  if not port then
    close_gui(player)
    return true
  end

  if name == "crot-port-close" then
    close_gui(player)
  elseif name == "crot-port-recall" then
    M.recall(port)
    close_gui(player)
    player.print({ "crot.port-recalled" })
  else
    local mode = name:sub(16)  -- "crot-port-mode-" 之后
    if mode == "follow" or mode == "defend" or mode == "attack" or mode == "patrol" then
      port.mode = mode
      player.print({ "crot.port-mode-set", { "crot.mode-" .. mode } })
    end
  end

  return true
end

function M.on_gui_closed(event)
  if event.element and event.element.valid and event.element.name == FRAME then
    event.element.destroy()
  end
end

-- ============================================================
-- 主循环：round-robin，每个 tick 只推进一个港口
-- ============================================================

function M.tick()
  local list = storage.crot.port_list
  if #list == 0 then return end

  -- 每个 tick 只推进一个港口（round-robin），避免大量港口同 tick 爆兵
  local cursor = (storage.crot.port_cursor % #list) + 1
  storage.crot.port_cursor = cursor

  local port = storage.crot.port[list[cursor]]
  if port then
    try_deploy(port)
  else
    table.remove(list, cursor)
  end
end

return M
