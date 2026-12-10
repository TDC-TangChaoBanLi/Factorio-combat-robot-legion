--[[
  无人机港逻辑：
    - 6 格可过滤容器库存（2 排 × 3 格）：6 个槽可任意混放三种无人机胶囊；
      每槽始终挂三种胶囊之一的过滤器，空槽轮转，机械臂 / Z 键 / 脚本都放不进其它物品
    - 每 crot-port-deploy-interval tick 尝试部署一架（全局轮询，避免所有港同 tick 爆发）
    - 部署位置在全局 crot-port-deploy-radius 内找空位；机型按该势力已研究最高 mk
    - GUI：6 个容器格、本港部署统计、防御/攻击模式、集结数量输入、召回

  性能：
    - 端口之间用 round-robin，每 tick 只处理一个港口
    - 部署间隔按 crot-port-deploy-interval；每港上限按 crot-port-deploy-cap（0 = 不限）
    - 换装 / 部署都不会在同一 tick 处理上千架
]]

local Models = require("prototypes/config/models")
local Capacity = require("scripts/capacity")
local Deploy = require("scripts/deploy")
local Runtime = require("scripts/config")
local AI = require("scripts/ai")
local UI = require("scripts/ui")
local Targeting = require("scripts/targeting")
local Markers = require("scripts/markers")
local Recall = require("scripts/recall")
local PortFilters = require("scripts/port_filters")

local M = {}

local CAPSULE_TO_MODEL = {}
for model, capsule in pairs(Models.capsule) do
  CAPSULE_TO_MODEL[capsule] = model
end

local CAPSULE_ORDER = { "defender", "sentry", "destroyer" }

local CAPSULE_SET = {}
for _, model in ipairs(CAPSULE_ORDER) do
  local capsule = Models.capsule[model]
  CAPSULE_SET[capsule] = true
end

local function global_int(name, default)
  local setting = settings.global[name]
  if setting and type(setting.value) == "number" then return math.floor(setting.value) end
  return default
end

--- 全局部署/召回半径（取代旧版每港半径设置）。
function M.deploy_radius()
  return math.max(1, global_int("crot-port-deploy-radius", Runtime.port_radius_default))
end

-- ============================================================
-- 库存
-- ============================================================

local function stack_quality(stack)
  return (stack and stack.quality and stack.quality.name) or "normal"
end

-- 过滤器函数在下面先定义；port_inventory 稍后赋值（Lua 局部变量前向声明）。
local port_inventory

-- ============================================================
-- 动态库存过滤器
--
-- Factorio 的库存过滤器只能"每槽一个物品"。为了 6 个槽都能放三种胶囊，
-- 这里让每个槽始终挂一个胶囊过滤器：
--   - 有胶囊的槽锁定为该胶囊名（任意品质）；
--   - 空槽在三种胶囊之间轮转；
--   - 玩家光标 / 附近机械臂手持物优先分配空槽。
-- 非胶囊物品因此永远没有匹配槽，机械臂 / Z 键 / 脚本都无法插入。
-- ============================================================

--- 玩家光标持有胶囊时，该类型需要优先一个空槽。
--- 面板开着、或玩家站在港口附近（准备按 Z）都算。
local function player_demand(port)
  local demand
  local entity = port.entity
  if not (entity and entity.valid) then return nil end
  local position = entity.position
  local surface_index = entity.surface and entity.surface.index

  for _, player in pairs(game.connected_players or {}) do
    if player and player.valid then
      local cursor = player.cursor_stack
      if cursor and cursor.valid_for_read and CAPSULE_SET[cursor.name] then
        local open_state = storage.crot.ui[player.index]
        local panel_open = open_state
          and open_state.kind == "port"
          and open_state.unit_number == port.unit_number

        local nearby = false
        if position and player.position
          and player.physical_surface_index == surface_index then
          local dx = player.position.x - position.x
          local dy = player.position.y - position.y
          nearby = dx * dx + dy * dy <= 9
        end

        if panel_open or nearby then
          demand = demand or {}
          demand[cursor.name] = true
        end
      end
    end
  end
  return demand
end

--- 港口附近机械臂手里的胶囊类型（落料前提前给它们安排匹配槽）。
local function inserter_demand(port)
  local entity = port.entity
  if not (entity and entity.valid) then return nil end
  local surface = entity.surface
  if not (surface and surface.find_entities_filtered) then return nil end

  local position = entity.position
  local demand
  local inserters = surface.find_entities_filtered({
    area = {
      { position.x - 3, position.y - 3 },
      { position.x + 3, position.y + 3 },
    },
    type = "inserter",
  })

  for _, inserter in ipairs(inserters) do
    if inserter.valid then
      local held = inserter.held_stack
      if held and held.valid_for_read and CAPSULE_SET[held.name] then
        local drop = inserter.drop_position
        if drop then
          local dx = drop.x - position.x
          local dy = drop.y - position.y
          if dx * dx + dy * dy <= 9 then
            demand = demand or {}
            demand[held.name] = true
          end
        end
      end
    end
  end

  return demand
end

--- 当前需要优先分配空槽的胶囊集合。
function M.capsule_demand(port)
  local demand = player_demand(port)
  local from_inserters = inserter_demand(port)
  if from_inserters then
    demand = demand or {}
    for name in pairs(from_inserters) do demand[name] = true end
  end
  return demand
end

--- 刷新港口 6 个槽的过滤器。advance=true 时推进空槽轮转相位。
function M.refresh_filters(port, advance)
  if not (port and port.entity and port.entity.valid) then return end
  local inventory = port_inventory(port)
  if not inventory then return end

  port.filter_phase = PortFilters.refresh(
    inventory,
    port.filter_phase or 0,
    advance and true or false,
    M.capsule_demand(port)
  )
  if advance then
    port.filter_rotate_tick = game.tick
  end
end

--- 往港口插入一批胶囊（可跨多个槽）；返回实际插入数量。
--- 用于 remote port_insert 与面板批量放入。
function M.insert_capsules(port, capsule, count, quality)
  local inventory = port_inventory(port)
  if not (inventory and CAPSULE_SET[capsule]) then return 0 end

  count = math.max(0, math.floor(count or 1))
  local inserted_total = 0

  while count > 0 do
    if not PortFilters.ensure(inventory, capsule, quality) then break end
    local moved = inventory.insert({
      name = capsule,
      count = count,
      quality = quality or "normal",
    }) or 0
    if moved <= 0 then break end
    inserted_total = inserted_total + moved
    count = count - moved
  end

  if inserted_total > 0 then
    M.refresh_filters(port, false)
  end
  return inserted_total
end

--- 玩家光标变化：如果该玩家的港口面板正开着，按光标胶囊刷新过滤器，
--- 保证紧接着的 Z 键一定有匹配空槽。
function M.on_player_cursor_stack_changed(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return end

  local port = storage.crot.port[open_state.unit_number]
  if port then M.refresh_filters(port, false) end
end


port_inventory = function(port)
  local entity = port and port.entity
  if not (entity and entity.valid) then return nil end
  return entity.get_inventory(defines.inventory.chest)
end

--- 把移出的物品还给定玩家 / last_user，失败则丢在港口旁。
local function return_items(port, player, items)
  if #items == 0 then return end

  local entity = port.entity
  local target = (player and player.valid) and player or (entity and entity.valid and entity.last_user) or nil
  local surface = entity and entity.valid and entity.surface or nil
  local position = entity and entity.valid and entity.position or nil

  for _, item in ipairs(items) do
    local inserted = 0
    if target and target.valid then
      inserted = target.insert({
        name = item.name,
        count = item.count,
        quality = item.quality,
      }) or 0
    end

    local left = item.count - inserted
    if left > 0 and surface and position then
      surface.spill_item_stack({
        position = position,
        stack = {
          name = item.name,
          count = left,
          quality = item.quality,
        },
        enable_looted = true,
      })
    end
  end

  if target and target.valid then
    storage.crot.port_clean_notice = storage.crot.port_clean_notice or {}
    local last = storage.crot.port_clean_notice[target.index] or -100000
    if game.tick - last >= 300 then
      storage.crot.port_clean_notice[target.index] = game.tick
      target.print({ "crot.port-rejected-items", #items })
    end
  end
end

--- 移除非胶囊物品，保持 6 个格子只放无人机胶囊。
function M.clean_inventory(port, player)
  local inventory = port_inventory(port)
  if not inventory then return 0 end

  local items = {}
  for index = #inventory, 1, -1 do
    local stack = inventory[index]
    if stack and stack.valid_for_read and not CAPSULE_SET[stack.name] then
      items[#items + 1] = {
        name = stack.name,
        count = stack.count,
        quality = stack_quality(stack),
      }
      inventory.remove({
        name = stack.name,
        count = stack.count,
        quality = stack_quality(stack),
      })
    end
  end

  return_items(port, player, items)
  M.refresh_filters(port, false)
  return #items
end

--- 测试/诊断：库存格数。
function M.inventory_info(unit_number)
  local port = storage.crot.port[unit_number]
  local inventory = port_inventory(port)
  if not inventory then return nil end

  return {
    slot_count = #inventory,
    supports_filters = inventory.supports_filters and inventory.supports_filters() or false,
    filters = PortFilters.filter_names(inventory),
  }
end

-- ============================================================
-- 注册 / 注销
-- ============================================================

function M.register(entity)
  local unit_number = entity.unit_number
  if storage.crot.port[unit_number] then
    M.refresh_filters(storage.crot.port[unit_number], false)
    return
  end

  storage.crot.port[unit_number] = {
    unit_number = unit_number,
    entity = entity,
    mode = "defend",
    attack_gather = nil,
    auto_deploy = true,
    deployed = {},
    pending = 0,
    next_tick = game.tick,
    sortie = nil,
    sortie_tick = nil,
    filter_tick = game.tick,
    filter_rotate_tick = game.tick,
    filter_phase = 0,
    door_tick = nil,
    stock_sig = nil,
  }
  storage.crot.port_list[#storage.crot.port_list + 1] = unit_number
  M.refresh_filters(storage.crot.port[unit_number], false)
end

function M.unregister(unit_number)
  local port = storage.crot.port[unit_number]
  if not port then return end

  for drone_unit_number, drone in pairs(port.deployed) do
    local record = storage.crot.drone[drone_unit_number]
    if record then
      Targeting.release(record)
      Markers.release_zone(record)
      record.mode = "defend"
      record.anchor = drone and drone.valid and { x = drone.position.x, y = drone.position.y } or record.anchor
      record.combat_target = nil
      record.last_destination = nil
      record.port_unit_number = nil
      record.zone_group = nil
      record.zone_center = nil
      if drone and drone.valid then
        Markers.assign_zone(record, record.anchor, Targeting.aggro_radius(), "defend")
        Deploy.apply_mode(record, drone, nil)
      end
    end
  end

  port.sortie = nil
  storage.crot.port[unit_number] = nil

  local list = storage.crot.port_list
  for i = #list, 1, -1 do
    if list[i] == unit_number then table.remove(list, i) end
  end
end

-- ============================================================
-- 部署
-- ============================================================

--- 从 6 个格子中按数量比例随机挑一个胶囊；品质原样带回。
local function pick_capsule(inventory)
  local entries = {}
  local total = 0

  for index = 1, #inventory do
    local stack = inventory[index]
    if stack and stack.valid_for_read and CAPSULE_SET[stack.name] and stack.count > 0 then
      local model = CAPSULE_TO_MODEL[stack.name]
      if model then
        entries[#entries + 1] = {
          model = model,
          capsule = stack.name,
          quality = stack_quality(stack),
          count = stack.count,
        }
        total = total + stack.count
      end
    end
  end

  if total <= 0 then return nil end

  local roll = math.random(total)
  local acc = 0
  for _, entry in ipairs(entries) do
    acc = acc + entry.count
    if roll <= acc then return entry end
  end
  return entries[1]
end

--- 本港自动部署上限；0 = 不限（只受全局最大部署数量限制）。
--- 取代旧的 crot-port-cap-limit-switch：那个开关把全局上限均分给所有港口，
--- 数值随港口数量浮动且面板上看不出来，实际很难用。
local function per_port_cap()
  local cap = global_int("crot-port-deploy-cap", 0)
  if cap <= 0 then return math.huge end
  return cap
end

local function count_deployed(port)
  local count = 0
  for unit_number, entity in pairs(port.deployed) do
    if entity and entity.valid then
      count = count + 1
    else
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

local play_door

local function schedule_launch(port, pick, position)
  storage.crot.port_launch = storage.crot.port_launch or {}
  storage.crot.port_launch[#storage.crot.port_launch + 1] = {
    port = port.unit_number,
    model = pick.model,
    capsule = pick.capsule,
    quality = pick.quality,
    position = { x = position.x, y = position.y },
    launch_tick = game.tick + Models.PORT_HATCH_OPEN_TICKS,
  }
  port.pending = (port.pending or 0) + 1
end

--- 舱门动画播到"完全打开"那一帧后，才真正生成投掷物。
function M.process_launches()
  local list = storage.crot.port_launch
  if not list or #list == 0 then return end

  for index = #list, 1, -1 do
    local launch = list[index]
    if game.tick >= launch.launch_tick then
      table.remove(list, index)

      local port = storage.crot.port[launch.port]
      local entity = port and port.entity
      local launched = false

      if entity and entity.valid then
        local inventory = port_inventory(port)
        local removed = inventory and inventory.remove({
          name = launch.capsule,
          count = 1,
          quality = launch.quality,
        }) or 0

        if removed >= 1 then
          local projectile = entity.surface.create_entity({
            name = launch.capsule,
            position = entity.position,
            target = launch.position,
            force = entity.force,
            quality = launch.quality,
          })
          if projectile then
            storage.crot.port_deploy[#storage.crot.port_deploy + 1] = {
              port = port.unit_number,
              position = launch.position,
              quality = launch.quality,
              tick = game.tick,
            }
            launched = true
          else
            -- 投掷物创建失败：把已扣除的胶囊退回库存。
            if inventory then
              inventory.insert({
                name = launch.capsule,
                count = 1,
                quality = launch.quality,
              })
            end
          end
          -- 扣掉一个胶囊后槽可能空了：重新锁定/轮转过滤器。
          M.refresh_filters(port, false)
        end
      end

      if not launched and port then
        port.pending = math.max(0, (port.pending or 0) - 1)
      end
    end
  end
end

local function try_deploy(port)
  if game.tick < port.next_tick then return end

  local interval = math.max(30, global_int("crot-port-deploy-interval", 120))
  port.next_tick = game.tick + interval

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

  -- 太空平台/零重力表面不部署（港口本体也带 gravity 条件；这里防旧存档/脚本放置）。
  if surface.platform then return end

  if not Capacity.has_room(force, surface) then return end
  if count_deployed(port) + (port.pending or 0) >= per_port_cap() then return end

  local inventory = port_inventory(port)
  if not inventory then return end

  local pick = pick_capsule(inventory)
  if not pick then return end

  local mk = Deploy.highest_mk(force)
  local name = Models.entity_name(pick.model, mk)

  local position = find_deploy_position(surface, entity, name, M.deploy_radius())
  if not position then return end

  -- 先开舱门；胶囊在动画播到"完全打开"那一帧时才生成（见 process_launches）。
  play_door(port)
  schedule_launch(port, pick, position)
end

--- 测试/调试：立即尝试部署一次（不等部署间隔）。
function M.deploy_once(port)
  if not port then return end
  port.next_tick = 0
  try_deploy(port)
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

--- 攻击模式下港口的共享 sortie：耗尽后按 port_sortie_refresh_ticks 才重新标记。
local function attack_sortie(port, anchor)
  local sortie = port.sortie
  if sortie and Targeting.is_alive(sortie) then
    if not sortie.exhausted
      or (game.tick - sortie.created_tick) < Runtime.port_sortie_refresh_ticks then
      return sortie
    end
  end

  local entity = port.entity
  if not (entity and entity.valid) then return nil end

  sortie = Targeting.create_sortie(entity.surface, anchor, Targeting.attack_radius(), 0)
  port.sortie = sortie
  port.sortie_tick = game.tick
  return sortie
end

--- 部署落地的舱门开合动画（同一港 30 tick 内只播一次）。
function play_door(port)
  local entity = port.entity
  if not (entity and entity.valid) then return end
  if game.tick - (port.door_tick or -100000) < Models.PORT_HATCH_TICKS then return end

  port.door_tick = game.tick
  rendering.draw_animation({
    animation = Models.PORT_HATCH_ANIMATION,
    surface = entity.surface,
    target = entity,
    render_layer = "higher-object-under",
    time_to_live = Models.PORT_HATCH_TICKS,
    animation_speed = 1,
  })
end

--- 胶囊落地后由 control.lua 调用：套用港口的模式 / 守卫点 / 攻击 sortie。
function M.apply_deployment(port, drone)
  if not (port and drone and drone.valid) then return end

  local record = storage.crot.drone[drone.unit_number]
  if record then
    local port_position = (port.entity and port.entity.valid) and port.entity.position or drone.position
    local landing = { x = drone.position.x, y = drone.position.y }

    Deploy.rearm_attack(record)
    Markers.release_zone(record)

    record.quality = (drone.quality and drone.quality.name) or record.quality or "normal"
    record.mode = port.mode
    if record.mode ~= "attack" then record.mode = "defend" end
    record.port_unit_number = port.unit_number
    local anchor = (record.mode == "defend") and landing or port_position
    record.anchor = { x = anchor.x, y = anchor.y }
    record.attack_gather = port.attack_gather

    if record.mode == "attack" then
      record.zone_group = nil
      record.zone_center = nil
      local sortie = attack_sortie(port, anchor)
      if sortie then Targeting.assign(record, sortie) end
      record.gather_start = game.tick
    else
      -- 每架按自己的落点守备/画圈；不再共用港口圆心的"port:"组。
      record.zone_group = nil
      record.zone_center = nil
      Markers.assign_zone(record, record.anchor, Targeting.aggro_radius(), "defend")
    end

    Deploy.apply_mode(record, drone, nil)
  end

  port.deployed[drone.unit_number] = drone
  port.pending = math.max(0, (port.pending or 0) - 1)
end

--- 周期维护：清理非胶囊物品。
function M.maintain(port)
  if not (port and port.entity and port.entity.valid) then return end
  local now = game.tick
  if now - (port.filter_tick or 0) < Runtime.port_ammo_sweep_interval then return end

  port.filter_tick = now
  M.clean_inventory(port, nil)
end

--- 配置变化/读档后扫描全图港口：登记、清理历史残留、补齐港口归属。
function M.scan_all_ports()
  -- 1) 登记/清理所有港口，并修正 port.deployed 里的失效条目。
  for _, surface in pairs(game.surfaces) do
    for _, entity in ipairs(surface.find_entities_filtered({ name = Models.DRONE_PORT })) do
      M.register(entity)
      local port = storage.crot.port[entity.unit_number]
      if port then
        M.clean_inventory(port, nil)
        for unit_number in pairs(port.deployed) do
          local record = storage.crot.drone[unit_number]
          local group = record and storage.crot.group[record.group_key]
          local current = group and group.member[unit_number]
          if record and current and current.valid then
            record.port_unit_number = port.unit_number
            port.deployed[unit_number] = current
          else
            port.deployed[unit_number] = nil
          end
        end
      end
    end
  end

  -- 2) 反向补齐：记录里写了港口，但 port.deployed 丢失（1.0.0 的换装 bug）。
  for unit_number, record in pairs(storage.crot.drone) do
    local port_unit_number = record.port_unit_number
    if port_unit_number then
      local port = storage.crot.port[port_unit_number]
      if port then
        local group = storage.crot.group[record.group_key]
        local entity = group and group.member[unit_number]
        if entity and entity.valid then
          port.deployed[unit_number] = entity
        else
          port.deployed[unit_number] = nil
        end
      else
        record.port_unit_number = nil
      end
    end
  end

  -- 3) 清除旧版港口共享防御圈；重新应用动态过滤器。
  for _, port in pairs(storage.crot.port) do
    for unit_number in pairs(port.deployed) do
      local record = storage.crot.drone[unit_number]
      if record and record.zone_group and record.zone_group:sub(1, 5) == "port:" then
        record.zone_group = nil
        record.zone_center = nil
      end
    end
    M.refresh_filters(port, false)
  end
end

--- 玩家把物品丢进港口时清理。
function M.on_item_dropped_into_entity(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == Models.DRONE_PORT) then return end

  local player = game.get_player(event.player_index)
  local port = storage.crot.port[entity.unit_number]
  if not port then
    M.register(entity)
    port = storage.crot.port[entity.unit_number]
  end
  if port then
    M.clean_inventory(port, player)
    -- clean_inventory 已刷新过滤器；这里再按光标胶囊确保一个匹配空槽，
    -- 让玩家连续按 Z 时放满一格后能自动换到下一个空槽。
    M.refresh_filters(port, false)
    local open_state = player and storage.crot.ui[player.index]
    if open_state and open_state.kind == "port"
      and open_state.unit_number == port.unit_number then
      M.refresh(player)
    end
  end
end

-- ============================================================
-- 召回
-- ============================================================

--- 召回部署半径内、由本港部署的全部无人机。胶囊飞回港口后进库存。
--- @return recalled, skipped
function M.recall(port)
  local entity = port and port.entity
  if not (entity and entity.valid) then return 0, 0 end

  local radius = M.deploy_radius()
  local limit2 = radius * radius
  local port_position = { x = entity.position.x, y = entity.position.y }

  port.auto_deploy = false
  port.sortie = nil

  -- 旧版本换装/改模式可能让 port.deployed 丢掉条目，但 record.port_unit_number
  -- 仍是长期归属。召回前按记录把属于本港的无人机补回部署表。
  for unit_number, record in pairs(storage.crot.drone) do
    if record.port_unit_number == port.unit_number then
      local group = storage.crot.group[record.group_key]
      local drone = group and group.member[unit_number]
      if drone and drone.valid then
        port.deployed[unit_number] = drone
      end
    end
  end

  -- 先快照半径内的目标：Recall.send -> Deploy.unregister 会修改 port.deployed，
  -- 快照保证半径内的每一架都会被处理，不依赖表的遍历顺序。
  local targets = {}
  local skipped = 0
  for unit_number, drone in pairs(port.deployed) do
    local record = storage.crot.drone[unit_number]
    if record and drone and drone.valid then
      local dx = drone.position.x - port_position.x
      local dy = drone.position.y - port_position.y
      if dx * dx + dy * dy <= limit2 then
        targets[#targets + 1] = { unit_number = unit_number, drone = drone }
      else
        skipped = skipped + 1
      end
    else
      port.deployed[unit_number] = nil
    end
  end

  local recalled = 0
  for _, item in ipairs(targets) do
    local drone = item.drone
    local record = storage.crot.drone[item.unit_number]
    if drone.valid and record then
      local quality = (drone.quality and drone.quality.name) or record.quality or "normal"
      if Recall.send(drone, record.model, quality, {
        kind = "port",
        unit_number = port.unit_number,
        position = port_position,
      }) then
        recalled = recalled + 1
        port.deployed[item.unit_number] = nil
      else
        skipped = skipped + 1
      end
    else
      port.deployed[item.unit_number] = nil
    end
  end

  return recalled, skipped
end

-- ============================================================
-- GUI：居中的屏幕窗口
-- ============================================================

local FRAME = "crot-port-ui"
local PREFIX = "crot-port-"
local MODE_PREFIX = PREFIX .. "mode-"
local LEGACY_FRAME = "crot-port-frame"

local PORT_MODES = { "defend", "attack" }
local PORT_MODE_SET = {}
for _, mode in ipairs(PORT_MODES) do PORT_MODE_SET[mode] = true end

local opening = false

local function find_element(root, name)
  if not (root and root.valid) then return nil end
  if root[name] then return root[name] end
  for _, child in ipairs(root.children) do
    local found = find_element(child, name)
    if found then return found end
  end
  return nil
end

local function port_limit(port)
  local entity = port.entity
  if not (entity and entity.valid) then return 0 end
  return Capacity.deploy_limit(entity.force)
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function set_attack_gather(port, value)
  port.attack_gather = value
  for unit_number in pairs(port.deployed) do
    local record = storage.crot.drone[unit_number]
    if record then record.attack_gather = value end
  end
end

local function deployed_stats(port)
  local counts = { defender = 0, sentry = 0, destroyer = 0, other = 0 }
  for unit_number, drone in pairs(port.deployed) do
    if drone and drone.valid then
      local record = storage.crot.drone[unit_number]
      local model = record and record.model
      if counts[model] then
        counts[model] = counts[model] + 1
      else
        counts.other = counts.other + 1
      end
    else
      port.deployed[unit_number] = nil
    end
  end
  return counts
end

local function stock_signature(port)
  local inventory = port_inventory(port)
  if not inventory then return "" end
  local parts = {}
  for index = 1, #inventory do
    local stack = inventory[index]
    if stack and stack.valid_for_read then
      parts[#parts + 1] = string.format("%d:%s:%s:%d",
        index, stack.name, stack_quality(stack), stack.count)
    else
      parts[#parts + 1] = index .. ":-"
    end
  end
  return table.concat(parts, "|")
end

local function used_slot_count(port)
  local inventory = port_inventory(port)
  if not inventory then return 0 end
  local used = 0
  for index = 1, #inventory do
    local stack = inventory[index]
    if stack and stack.valid_for_read then used = used + 1 end
  end
  return used
end

local function slot_tooltip(stack)
  if not (stack and stack.valid_for_read) then
    return { "crot.port-slot-empty" }
  end
  return {
    "crot.port-slot-tooltip",
    { "item-name." .. stack.name },
    stack.count,
    { "quality." .. stack_quality(stack) },
  }
end

local function add_stock_slots(parent, port)
  local inventory = port_inventory(port)
  for index = 1, 6 do
    local stack = inventory and inventory[index] or nil
    local spec = {
      type = "sprite-button",
      name = PREFIX .. "slot-" .. index,
      style = "slot_button",
      tooltip = slot_tooltip(stack),
    }
    if stack and stack.valid_for_read then
      spec.sprite = "item/" .. stack.name
      spec.number = stack.count
      spec.quality = stack_quality(stack)
    end
    parent.add(spec)
  end
end

local function stat_caption(model, count)
  if model then
    return {
      "",
      "[img=entity/" .. Models.entity_name(model, "mk1") .. "] ×",
      tostring(count),
    }
  end
  return { "", "[img=virtual-signal/signal-question-mark] ×", tostring(count) }
end

function M.render(frame, player, port)
  local port_deployed = count_deployed(port)
  local entity = port.entity
  local global_deployed = (entity and entity.valid)
    and Capacity.count(entity.force.name, entity.surface.index) or 0
  local limit = port_limit(port)

  UI.titlebar(frame, { "crot.port-title" }, {
    close = { name = PREFIX .. "close" },
  })

  -- 顶部显示势力/地表级别的总部署量；本港数量在右侧统计里。
  UI.label(frame, PREFIX .. "deployed",
    { "crot.port-deployed", global_deployed, limit }, UI.COLOR.normal)
  UI.progress(frame, PREFIX .. "bar", limit > 0 and global_deployed / limit or 0)

  UI.separator(frame)

  -- 上半部分左右两栏：左边 6 个容器格，右边本港部署统计。
  local top = UI.flow(frame)
  top.style.horizontal_spacing = 16
  top.style.vertical_align = "top"
  top.style.horizontally_stretchable = true
  top.style.horizontal_align = "center"

  local stock_col = top.add({ type = "flow", direction = "vertical" })
  UI.label(stock_col, PREFIX .. "stock-heading",
    { "crot.port-stock-heading", used_slot_count(port), 6 }, UI.COLOR.muted)
  local stock = stock_col.add({
    type = "table",
    name = PREFIX .. "stock",
    column_count = 3,
  })
  add_stock_slots(stock, port)
  port.stock_sig = stock_signature(port)

  local stats_col = top.add({ type = "flow", direction = "vertical" })
  UI.label(stats_col, PREFIX .. "stats-heading",
    { "crot.port-stats-heading" }, UI.COLOR.muted)
  local counts = deployed_stats(port)
  local stats = stats_col.add({
    type = "table",
    name = PREFIX .. "stats",
    column_count = 2,
  })
  for _, model in ipairs(CAPSULE_ORDER) do
    UI.label(stats, PREFIX .. "stat-" .. model, stat_caption(model, counts[model]), UI.COLOR.normal)
  end
  UI.label(stats, PREFIX .. "stat-other", stat_caption(nil, counts.other), UI.COLOR.normal)
  UI.label(stats_col, PREFIX .. "stat-total",
    { "crot.port-stats-total", port_deployed }, UI.COLOR.muted)
  local cap = per_port_cap()
  UI.label(stats_col, PREFIX .. "stats-cap",
    cap == math.huge and { "crot.port-stats-cap-none" }
      or { "crot.port-stats-cap", cap }, UI.COLOR.muted)

  UI.separator(frame)
  local mode_row = UI.flow(frame)
  mode_row.style.horizontal_spacing = 8
  mode_row.style.horizontally_stretchable = true
  mode_row.style.horizontal_align = "center"
  UI.label(mode_row, PREFIX .. "mode-heading", { "crot.port-mode-heading" }, UI.COLOR.muted)
  UI.mode_buttons(mode_row, MODE_PREFIX, port.mode, true, PORT_MODES, 2)

  UI.separator(frame)
  local global_gather = AI.attack_gather(nil)
  local gather_value = port.attack_gather or global_gather
  UI.label(frame, PREFIX .. "gather-heading",
    { "crot.port-gather-heading", gather_value }, UI.COLOR.muted)

  local gather_row = UI.flow(frame)
  gather_row.style.horizontal_spacing = 4
  gather_row.style.horizontally_stretchable = true
  gather_row.style.horizontal_align = "center"
  local input = gather_row.add({
    type = "textfield",
    name = PREFIX .. "gather-input",
    text = tostring(gather_value),
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
  })
  input.style.width = 44
  local confirm = gather_row.add({
    type = "button",
    name = PREFIX .. "gather-confirm",
    caption = { "crot.port-gather-confirm" },
    enabled = false,
  })
  confirm.style.width = 68
  local default = gather_row.add({
    type = "button",
    name = PREFIX .. "gather-default",
    caption = { "crot.port-gather-default" },
    enabled = port.attack_gather ~= nil,
  })
  default.style.width = 68

  UI.separator(frame)
  local actions = UI.flow(frame)
  actions.style.horizontal_spacing = 8
  actions.style.horizontally_stretchable = true
  actions.style.horizontal_align = "center"
  local auto = actions.add({
    type = "button",
    name = PREFIX .. "auto",
    caption = port.auto_deploy and { "crot.port-auto-on" } or { "crot.port-auto-off" },
  })
  auto.style.width = 118
  local recall = actions.add({
    type = "button",
    name = PREFIX .. "recall",
    caption = { "crot.port-recall" },
    tooltip = { "crot.port-recall-tooltip", M.deploy_radius() },
  })
  recall.style.width = 118
end

local function close(player)
  local open_state = storage.crot.ui[player.index]
  if open_state and open_state.kind == "port" then storage.crot.ui[player.index] = nil end

  local frame = player.gui.screen[FRAME]
  if frame and player.opened == frame then
    player.opened = nil
  end

  UI.close(player, FRAME)
  local legacy = player.gui.screen[LEGACY_FRAME]
  if legacy then legacy.destroy() end
end

local function open(player, port)
  UI.close(player, FRAME)
  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    direction = "vertical",
  })
  frame.style.width = 280
  storage.crot.ui[player.index] = { kind = "port", unit_number = port.unit_number }
  port.open_tick = game.tick
  M.render(frame, player, port)

  -- 注册为玩家当前打开的 GUI：E/Esc 或打开其它容器/界面时由 on_gui_closed 关闭，
  -- 而不是让原版把玩家背包一并弹出来。
  player.opened = frame

  -- 显示在屏幕正中间。
  frame.force_auto_center()
end

function M.refresh(player)
  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return end

  local port = storage.crot.port[open_state.unit_number]
  local frame = player.gui.screen[FRAME]
  if not (port and frame) then
    close(player)
    return
  end

  frame.clear()
  M.render(frame, player, port)
end

--- 容器格点击：左键取/放，右键取一半/放一个，Shift 快速转移。
local function set_slot_filter(inventory, index, capsule)
  if inventory and inventory.set_filter and capsule then
    inventory.set_filter(index, { name = capsule })
  end
end

local function on_slot_click(player, port, index, event)
  local inventory = port_inventory(port)
  if not inventory then return end

  local slot = inventory[index]
  local cursor = player.cursor_stack
  if not cursor then return end

  local function same_stack(a, b)
    return a.valid_for_read and b.valid_for_read
      and a.name == b.name
      and stack_quality(a) == stack_quality(b)
  end

  if event.shift then
    if slot and slot.valid_for_read then
      local main = player.get_inventory(defines.inventory.character_main)
      if main then main.transfer_from_stack(slot) end
    elseif cursor.valid_for_read and CAPSULE_SET[cursor.name] then
      PortFilters.ensure(inventory, cursor.name, stack_quality(cursor))
      local moved = inventory.transfer_from_stack(cursor)
      if moved == 0 then
        M.insert_capsules(port, cursor.name, cursor.count, stack_quality(cursor))
      end
    end
  elseif event.button == defines.mouse_button_type.right then
    if slot and slot.valid_for_read then
      if cursor.valid_for_read then
        if same_stack(slot, cursor) then
          local moved = slot.transfer_stack(cursor, 1)
          if moved == 0 then
            M.insert_capsules(port, cursor.name, 1, stack_quality(cursor))
          end
        end
      else
        local half = math.ceil(slot.count / 2)
        if half > 0 and cursor.set_stack({
          name = slot.name,
          count = half,
          quality = stack_quality(slot),
        }) then
          inventory.remove({
            name = slot.name,
            count = half,
            quality = stack_quality(slot),
          })
        end
      end
    elseif cursor.valid_for_read and CAPSULE_SET[cursor.name] then
      -- 手动点击哪个空槽，就临时把哪个槽的过滤器设成光标胶囊。
      set_slot_filter(inventory, index, cursor.name)
      local moved = slot.transfer_stack(cursor, 1)
      if moved == 0 then
        M.insert_capsules(port, cursor.name, 1, stack_quality(cursor))
      end
    end
  else
    if cursor.valid_for_read then
      if not CAPSULE_SET[cursor.name] then
        player.print({ "crot.port-store-empty" })
        return
      end
      set_slot_filter(inventory, index, cursor.name)
      local moved = slot.transfer_stack(cursor)
      if moved == 0 then
        if slot.valid_for_read and not same_stack(slot, cursor) then
          -- 槽里是另一种胶囊：保留原来的 swap 语义；swap 后锁定新物品。
          cursor.swap_stack(slot)
          if slot.valid_for_read and CAPSULE_SET[slot.name] then
            set_slot_filter(inventory, index, slot.name)
          end
        else
          M.insert_capsules(port, cursor.name, cursor.count, stack_quality(cursor))
        end
      end
    else
      cursor.swap_stack(slot)
    end
  end

  M.clean_inventory(port, player)
  M.refresh(player)
end

local function update_gather_confirm(player, port, text)
  local frame = player.gui.screen[FRAME]
  local confirm = frame and find_element(frame, PREFIX .. "gather-confirm")
  if not confirm then return end

  local value = tonumber(text)
  local current = port.attack_gather or AI.attack_gather(nil)
  if value == nil then
    confirm.enabled = false
    return
  end

  local clamped = clamp(math.floor(value + 0.5),
    Runtime.attack_gather_min, Runtime.attack_gather_max)
  confirm.enabled = clamped ~= current
end

function M.on_gui_text_changed(event)
  local element = event.element
  if not (element and element.valid) then return false end
  if element.name ~= PREFIX .. "gather-input" then return false end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return true end

  local open_state = storage.crot.ui[player.index]
  local port = open_state and open_state.kind == "port"
    and storage.crot.port[open_state.unit_number]
  if port then update_gather_confirm(player, port, element.text) end
  return true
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

  if port then
    M.clean_inventory(port, player)
    opening = true
    player.opened = nil
    opening = false
    open(player, port)
    -- 面板已登记到 storage.crot.ui，cursor 优先的空槽分配现在才看得到。
    M.refresh_filters(port, false)
  end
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

  if name == PREFIX .. "close" then
    close(player)
    return true
  end

  if name:sub(1, #(PREFIX .. "slot-")) == PREFIX .. "slot-" then
    local index = tonumber(name:sub(#(PREFIX .. "slot-") + 1))
    if index then on_slot_click(player, port, index, event) end
    return true
  end

  if name == PREFIX .. "auto" then
    port.auto_deploy = not port.auto_deploy
    M.refresh(player)
    return true
  end

  if name == PREFIX .. "recall" then
    local recalled, skipped = M.recall(port)
    player.print({ "crot.port-recalled", recalled, skipped })
    M.refresh(player)
    return true
  end

  if name == PREFIX .. "gather-confirm" then
    local frame = player.gui.screen[FRAME]
    local input = frame and find_element(frame, PREFIX .. "gather-input")
    local value = input and tonumber(input.text)
    if value then
      set_attack_gather(port, clamp(math.floor(value + 0.5),
        Runtime.attack_gather_min, Runtime.attack_gather_max))
      M.refresh(player)
    end
    return true
  end

  if name == PREFIX .. "gather-default" then
    set_attack_gather(port, nil)
    M.refresh(player)
    return true
  end

  if name:sub(1, #MODE_PREFIX) == MODE_PREFIX then
    local mode = name:sub(#MODE_PREFIX + 1)
    if not PORT_MODE_SET[mode] then return true end
    port.mode = mode
    port.sortie = nil
    player.print({ "crot.port-mode-set", { "crot.mode-" .. mode } })
    M.refresh(player)
    return true
  end

  return true
end

function M.on_gui_closed(event)
  if opening then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return end

  local port = storage.crot.port[open_state.unit_number]
  if port and port.open_tick and (game.tick - port.open_tick) <= 1 then return end

  local element = event.element
  if element and element.valid and (element.name == FRAME
    or element.name == PREFIX .. "close") then
    local current = storage.crot.port[open_state.unit_number]
    if current then M.clean_inventory(current, player) end
    close(player)
    return
  end

  local entity = event.entity
  if entity and entity.unit_number == open_state.unit_number then
    local current = storage.crot.port[open_state.unit_number]
    if current then M.clean_inventory(current, player) end
    close(player)
  end
end

local function update_dynamic(player, open_state)
  local frame = player.gui.screen[FRAME]
  local port = storage.crot.port[open_state.unit_number]
  if not (frame and port) then
    close(player)
    return
  end

  local port_deployed = count_deployed(port)
  local entity = port.entity
  local global_deployed = (entity and entity.valid)
    and Capacity.count(entity.force.name, entity.surface.index) or 0
  local limit = port_limit(port)

  local label = find_element(frame, PREFIX .. "deployed")
  if label then label.caption = { "crot.port-deployed", global_deployed, limit } end
  local bar = find_element(frame, PREFIX .. "bar")
  if bar then bar.value = limit > 0 and global_deployed / limit or 0 end

  local counts = deployed_stats(port)
  for _, model in ipairs(CAPSULE_ORDER) do
    local stat = find_element(frame, PREFIX .. "stat-" .. model)
    if stat then stat.caption = stat_caption(model, counts[model]) end
  end
  local other = find_element(frame, PREFIX .. "stat-other")
  if other then other.caption = stat_caption(nil, counts.other) end
  local total = find_element(frame, PREFIX .. "stat-total")
  if total then total.caption = { "crot.port-stats-total", port_deployed } end

  local cap_label = find_element(frame, PREFIX .. "stats-cap")
  if cap_label then
    local cap = per_port_cap()
    cap_label.caption = cap == math.huge and { "crot.port-stats-cap-none" }
      or { "crot.port-stats-cap", cap }
  end

  local heading = find_element(frame, PREFIX .. "stock-heading")
  if heading then
    heading.caption = { "crot.port-stock-heading", used_slot_count(port), 6 }
  end

  local sig = stock_signature(port)
  if sig ~= port.stock_sig then
    port.stock_sig = sig
    local stock = find_element(frame, PREFIX .. "stock")
    if stock then
      stock.clear()
      add_stock_slots(stock, port)
    end
  end

  local global_gather = AI.attack_gather(nil)
  local gather_heading = find_element(frame, PREFIX .. "gather-heading")
  if gather_heading then
    gather_heading.caption = {
      "crot.port-gather-heading",
      port.attack_gather or global_gather,
    }
  end

  local auto = find_element(frame, PREFIX .. "auto")
  if auto then
    auto.caption = port.auto_deploy and { "crot.port-auto-on" } or { "crot.port-auto-off" }
  end
end

function M.refresh_ui()
  for player_index, open_state in pairs(storage.crot.ui) do
    if open_state.kind == "port" then
      local player = game.players[player_index]
      if player and player.valid and player.connected then
        local port = storage.crot.port[open_state.unit_number]
        if port then M.refresh_filters(port, false) end
        update_dynamic(player, open_state)
      end
    end
  end
end

M.close = close
M.open = open

function M.tick()
  M.process_launches()

  local list = storage.crot.port_list
  if #list == 0 then return end

  local cursor = (storage.crot.port_cursor % #list) + 1
  storage.crot.port_cursor = cursor

  local port = storage.crot.port[list[cursor]]
  if port then
    M.maintain(port)
    if game.tick - (port.filter_rotate_tick or -100000) >= Runtime.port_filter_rotate_ticks then
      M.refresh_filters(port, true)
    end
    try_deploy(port)
  else
    table.remove(list, cursor)
  end
end

return M
