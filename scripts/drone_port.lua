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
local AI = require("scripts/ai")
local UI = require("scripts/ui")

local M = {}

local CAPSULE_TO_MODEL = {}
for model, capsule in pairs(Models.capsule) do
  CAPSULE_TO_MODEL[capsule] = model
end

local CAPSULE_ORDER = { "defender", "sentry", "destroyer" }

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
    auto_deploy = true,    -- 是否自动部署；召回后自动关闭
    deployed = {},
    pending = 0,           -- 已投出、尚未落地的胶囊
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

--- 部署点附近 2 格内是否已有无人机（避免多架重叠在同一点）
local function has_nearby_drone(surface, position)
  local area = {
    { position.x - 2, position.y - 2 },
    { position.x + 2, position.y + 2 },
  }
  for _, entity in ipairs(surface.find_entities_filtered({
    area = area,
    type = "spider-vehicle",
  })) do
    if entity.valid and entity.unit_number then
      local dx = entity.position.x - position.x
      local dy = entity.position.y - position.y
      if dx * dx + dy * dy < 4 then return true end
    end
  end
  return false
end

--- 在港口周围随机取点（3~radius 格），要求不与已有无人机重叠。
--- 不再用"最近空位"单点，否则多架会挤在同一个位置。
local function find_deploy_position(surface, port_entity, name, radius)
  local max_radius = math.max(4, math.floor(radius))
  for _ = 1, 20 do
    local angle = math.random() * 2 * math.pi
    local distance = math.random(3, max_radius)
    local candidate = {
      x = port_entity.position.x + math.cos(angle) * distance,
      y = port_entity.position.y + math.sin(angle) * distance,
    }
    local position = surface.find_non_colliding_position(name, candidate, 2, 0.5)
    if position and not has_nearby_drone(surface, position) then
      return position
    end
  end
  return nil
end

local function try_deploy(port)
  if game.tick < port.next_tick then return end

  local interval = math.max(5, global_int("crot-port-deploy-interval", 30))
  port.next_tick = game.tick + interval

  -- 清理长时间未落地的投掷物（异常情况）
  local pending_list = storage.crot.port_deploy
  for i = #pending_list, 1, -1 do
    local pending = pending_list[i]
    if game.tick - pending.tick > 600 then
      table.remove(pending_list, i)
      local owner = storage.crot.port[pending.port]
      if owner then owner.pending = math.max(0, (owner.pending or 0) - 1) end
    end
  end

  if port.auto_deploy == false then return end

  local entity = port.entity
  if not (entity and entity.valid) then return end

  local force = entity.force
  local surface = entity.surface

  if not Capacity.has_room(force, surface) then return end
  if count_deployed(port) + (port.pending or 0) >= per_port_cap(port) then return end

  local inventory = entity.get_inventory(defines.inventory.chest)
  if not inventory then return end

  local model = pick_capsule(inventory)
  if not model then return end

  local mk = Deploy.highest_mk(force)
  local name = Models.entity_name(model, mk)

  local position = find_deploy_position(surface, entity, name, port.radius)
  if not position then return end

  -- 走真正的胶囊投掷物：飞行 + 落地特效 + trigger_created_entity 注册
  local projectile = surface.create_entity({
    name = Models.capsule[model],
    position = entity.position,
    target = position,
    force = force,
  })
  if not projectile then return end

  inventory.remove({ name = Models.capsule[model], count = 1 })
  storage.crot.port_deploy[#storage.crot.port_deploy + 1] = {
    port = port.unit_number,
    position = { x = position.x, y = position.y },
    tick = game.tick,
  }
  port.pending = (port.pending or 0) + 1
end

--- 投掷物落地：按落点找最近的 pending 港口任务
function M.take_pending_deploy(position)
  if not position then return nil end
  local list = storage.crot.port_deploy
  local best, best_index, best_d2
  for i, pending in ipairs(list) do
    local dx = pending.position.x - position.x
    local dy = pending.position.y - position.y
    local d2 = dx * dx + dy * dy
    if d2 <= 64 and (not best_d2 or d2 < best_d2) then
      best, best_index, best_d2 = pending, i, d2
    end
  end
  if not best then return nil end
  table.remove(list, best_index)
  return best
end

--- 胶囊落地后由 control.lua 调用：套用港口的模式 / 守卫点
function M.apply_deployment(port, drone)
  if not (port and drone and drone.valid) then return end

  local record = storage.crot.drone[drone.unit_number]
  if record then
    local anchor = (port.entity and port.entity.valid) and port.entity.position or drone.position
    record.mode = port.mode
    record.anchor = { x = anchor.x, y = anchor.y }
    record.attack_gather = port.attack_gather
    if record.mode == "attack" then Deploy.rearm_attack(record) end
    Deploy.apply_mode(record, drone, nil)
  end

  port.deployed[drone.unit_number] = drone
  port.pending = math.max(0, (port.pending or 0) - 1)
end

-- ============================================================
-- 召回
-- ============================================================

function M.recall(port)
  local entity = port.entity
  local force = entity and entity.valid and entity.force or nil

  -- 召回后停止自动部署，避免刚召回又立刻补满
  port.auto_deploy = false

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

      if drone and drone.valid then Deploy.clear_ammo(drone) end
      Deploy.unregister(unit_number)
      if drone and drone.valid then drone.destroy() end
    end
    port.deployed[unit_number] = nil
  end
end

-- ============================================================
-- GUI：挂在原版容器窗口右侧（relative）
-- ============================================================

local FRAME = "crot-port-ui"
local PREFIX = "crot-port-"
local MODE_PREFIX = PREFIX .. "mode-"
local LEGACY_FRAME = "crot-port-frame"   -- 旧版 screen 浮窗，打开时顺手清掉

local MODE_SET = {}
for _, mode in ipairs(UI.MODES) do
  MODE_SET[mode] = true
end

local function anchor()
  return UI.anchor(defines.relative_gui_type.container_gui,
    defines.relative_gui_position.right, Models.DRONE_PORT, nil)
end

--- 显示用的上限：开启每港上限时用每港配额，否则用全局池
local function port_limit(port)
  local entity = port.entity
  if not (entity and entity.valid) then return 0 end

  local cap = per_port_cap(port)
  if cap ~= math.huge then return cap end
  return Capacity.limit(entity.force)
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

--- 集结数量覆盖值：nil = 跟随全局；同时同步本港已部署的无人机
local function set_attack_gather(port, value)
  port.attack_gather = value
  for unit_number in pairs(port.deployed) do
    local record = storage.crot.drone[unit_number]
    if record then record.attack_gather = value end
  end
end

function M.render(frame, player, port)
  local deployed = count_deployed(port)
  local limit = port_limit(port)

  UI.label(frame, PREFIX .. "deployed",
    { "crot.port-deployed", deployed, limit }, UI.COLOR.normal)
  UI.progress(frame, PREFIX .. "bar", limit > 0 and deployed / limit or 0)

  UI.separator(frame)
  UI.label(frame, PREFIX .. "mode-heading", { "crot.port-mode-heading" }, UI.COLOR.muted)
  UI.mode_buttons(frame, MODE_PREFIX, port.mode, true)

  UI.separator(frame)
  local global_gather = AI.attack_gather(nil)
  local gather_caption
  if port.attack_gather then
    gather_caption = { "crot.port-gather-value-port", port.attack_gather }
  else
    gather_caption = { "crot.port-gather-value-global", global_gather }
  end

  UI.label(frame, PREFIX .. "gather-heading", { "crot.port-gather-heading" }, UI.COLOR.muted)
  local gather_row = UI.stepper(frame, PREFIX .. "gather-value",
    PREFIX .. "gather-dec", PREFIX .. "gather-inc", gather_caption)
  gather_row.add({
    type = "button",
    name = PREFIX .. "gather-global",
    caption = { "crot.port-gather-follow" },
    enabled = port.attack_gather ~= nil,
  })

  UI.label(frame, PREFIX .. "radius-heading", { "crot.port-radius-heading" }, UI.COLOR.muted)
  UI.stepper(frame, PREFIX .. "radius-value", PREFIX .. "radius-dec", PREFIX .. "radius-inc",
    { "crot.port-radius-value", port.radius })

  UI.separator(frame)
  frame.add({
    type = "button",
    name = PREFIX .. "auto",
    caption = port.auto_deploy and { "crot.port-auto-on" } or { "crot.port-auto-off" },
  })
  frame.add({ type = "button", name = PREFIX .. "recall", caption = { "crot.port-recall" } })
  UI.label(frame, PREFIX .. "hint", { "crot.port-hint" }, UI.COLOR.muted)
end

local function close(player)
  UI.close(player, FRAME)
  local legacy = player.gui.screen[LEGACY_FRAME]
  if legacy then legacy.destroy() end

  local open_state = storage.crot.ui[player.index]
  if open_state and open_state.kind == "port" then storage.crot.ui[player.index] = nil end
end

local function open(player, port)
  local frame = UI.relative_frame(player, FRAME, { "crot.port-title" }, anchor())
  storage.crot.ui[player.index] = { kind = "port", unit_number = port.unit_number }
  M.render(frame, player, port)
end

--- 重建当前面板（模式/集结/半径变化后调用）
function M.refresh(player)
  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return end

  local port = storage.crot.port[open_state.unit_number]
  local frame = player.gui.relative[FRAME]
  if not (port and frame) then
    close(player)
    return
  end

  frame.clear()
  M.render(frame, player, port)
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

  if port then open(player, port) end
end

function M.on_gui_click(event)
  local element = event.element
  if not (element and element.valid) then return false end

  local name = element.name
  if name:sub(1, #PREFIX) ~= PREFIX then return false end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return true end

  local port = storage.crot.port[open_state.unit_number]
  if not port then
    close(player)
    return true
  end

  if name == PREFIX .. "recall" then
    M.recall(port)
    player.print({ "crot.port-recalled" })
    M.refresh(player)
    return true
  end

  if name == PREFIX .. "gather-global" then
    set_attack_gather(port, nil)
  elseif name == PREFIX .. "auto" then
    port.auto_deploy = not port.auto_deploy
  elseif name == PREFIX .. "gather-inc" or name == PREFIX .. "gather-dec" then
    local delta = (name == PREFIX .. "gather-inc") and 1 or -1
    local base = port.attack_gather or AI.attack_gather(nil)
    set_attack_gather(port, clamp(base + delta,
      Runtime.attack_gather_min, Runtime.attack_gather_max))
  elseif name == PREFIX .. "radius-inc" or name == PREFIX .. "radius-dec" then
    local delta = (name == PREFIX .. "radius-inc") and Runtime.port_radius_step
      or -Runtime.port_radius_step
    port.radius = clamp(port.radius + delta,
      Runtime.port_radius_min, Runtime.port_radius_max)
  else
    local mode = name:sub(#MODE_PREFIX + 1)
    if not MODE_SET[mode] then return true end
    port.mode = mode
    player.print({ "crot.port-mode-set", { "crot.mode-" .. mode } })
  end

  M.refresh(player)
  return true
end

function M.on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return end

  local entity = event.entity
  if entity and entity.unit_number == open_state.unit_number then
    close(player)
  end
end

--- 周期刷新（部署数/进度条）
local function update_dynamic(player, open_state)
  local frame = player.gui.relative[FRAME]
  local port = storage.crot.port[open_state.unit_number]
  if not (frame and port) then
    close(player)
    return
  end

  local deployed = count_deployed(port)
  local limit = port_limit(port)

  local label = frame[PREFIX .. "deployed"]
  if label then label.caption = { "crot.port-deployed", deployed, limit } end
  local bar = frame[PREFIX .. "bar"]
  if bar then bar.value = limit > 0 and deployed / limit or 0 end
end

function M.refresh_ui()
  for player_index, open_state in pairs(storage.crot.ui) do
    if open_state.kind == "port" then
      local player = game.players[player_index]
      if player and player.valid and player.connected then
        update_dynamic(player, open_state)
      end
    end
  end
end

M.close = close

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
