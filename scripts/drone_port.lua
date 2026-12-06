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
local Targeting = require("scripts/targeting")
local Markers = require("scripts/markers")

local M = {}

local CAPSULE_TO_MODEL = {}
for model, capsule in pairs(Models.capsule) do
  CAPSULE_TO_MODEL[capsule] = model
end

local CAPSULE_ORDER = { "defender", "sentry", "destroyer" }

local CAPSULE_SET = {}
local CAPSULE_CYCLE = {}
for _, model in ipairs(CAPSULE_ORDER) do
  local capsule = Models.capsule[model]
  CAPSULE_SET[capsule] = true
  CAPSULE_CYCLE[#CAPSULE_CYCLE + 1] = capsule
end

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
-- 库存过滤：港口只接受三种无人机胶囊
-- ============================================================

--- 过滤槽位只允许三种无人机胶囊（每型 4 槽，12 槽循环）。
local function apply_filters(entity)
  if not (entity and entity.valid) then return end
  local inventory = entity.get_inventory(defines.inventory.chest)
  if not inventory then return end
  if not (inventory.supports_filters and inventory.supports_filters()) then return end

  for index = 1, #inventory do
    local capsule = CAPSULE_CYCLE[((index - 1) % #CAPSULE_CYCLE) + 1]
    inventory.set_filter(index, { name = capsule })
  end
end

local function stack_quality(stack)
  return (stack and stack.quality and stack.quality.name) or "normal"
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

--- 移除非胶囊物品 + 本模组弹药，重新应用过滤器。
function M.clean_inventory(port, player)
  local entity = port and port.entity
  if not (entity and entity.valid) then return 0 end

  local inventory = entity.get_inventory(defines.inventory.chest)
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

  apply_filters(entity)
  return_items(port, player, items)
  return #items
end

--- 测试/诊断：过滤器和库存能力。
function M.inventory_info(unit_number)
  local port = storage.crot.port[unit_number]
  local entity = port and port.entity
  if not (entity and entity.valid) then return nil end

  local inventory = entity.get_inventory(defines.inventory.chest)
  if not inventory then return nil end

  local filters = {}
  for index = 1, #inventory do
    local filter = inventory.get_filter(index)
    filters[index] = filter and filter.name or nil
  end

  return {
    supports_filters = inventory.supports_filters and inventory.supports_filters() or false,
    filters = filters,
  }
end

-- ============================================================
-- 注册 / 注销
-- ============================================================

function M.register(entity)
  local unit_number = entity.unit_number
  if storage.crot.port[unit_number] then
    apply_filters(entity)
    return
  end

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
    sortie = nil,          -- 攻击模式的共享 sortie 缓存
    sortie_tick = nil,
    filter_tick = game.tick,
    door_tick = nil,
  }
  storage.crot.port_list[#storage.crot.port_list + 1] = unit_number
  apply_filters(entity)
end

function M.unregister(unit_number)
  local port = storage.crot.port[unit_number]
  if not port then return end

  -- 港口没了，已部署的无人机保留，转为守卫当前位置
  for drone_unit_number, drone in pairs(port.deployed) do
    local record = storage.crot.drone[drone_unit_number]
    if record then
      Targeting.release(record)
      Markers.release_zone(record)
      record.mode = "defend"
      record.anchor = drone and drone.valid and { x = drone.position.x, y = drone.position.y } or record.anchor
      record.combat_target = nil
      record.last_destination = nil
      if drone and drone.valid then Deploy.apply_mode(record, drone, nil) end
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
  return math.max(1, math.ceil(Capacity.deploy_limit(port.entity.force) / ports))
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

  local interval = math.max(30, global_int("crot-port-deploy-interval", 120))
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
local function play_door(port)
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

    -- 先释放旧的攻击/范围引用（例如换装/重复登记）
    Deploy.rearm_attack(record)
    Markers.release_zone(record)

    record.mode = port.mode
    -- 防御：守在“实际落点”，否则会在 24 格范围内随机落地后又走回港口。
    -- 攻击：sortie 仍以港口为圆心，方便整港共享目标。
    local anchor = (record.mode == "defend") and landing or port_position
    record.anchor = { x = anchor.x, y = anchor.y }
    record.attack_gather = port.attack_gather

    if record.mode == "attack" then
      local sortie = attack_sortie(port, anchor)
      if sortie then Targeting.assign(record, sortie) end
      record.gather_start = game.tick
    elseif record.mode == "defend" then
      Markers.assign_zone(record, record.anchor, Targeting.aggro_radius(), "defend")
    end

    Deploy.apply_mode(record, drone, nil)
  end

  port.deployed[drone.unit_number] = drone
  port.pending = math.max(0, (port.pending or 0) - 1)
  play_door(port)
end

--- 周期维护：清理非胶囊物品并重新应用过滤器。
function M.maintain(port)
  if not (port and port.entity and port.entity.valid) then return end
  local now = game.tick
  if now - (port.filter_tick or 0) < Runtime.port_ammo_sweep_interval then return end

  port.filter_tick = now
  M.clean_inventory(port, nil)
end

--- 配置变化/读档后扫描全图港口：登记、清理历史残留、重设过滤器。
function M.scan_all_ports()
  for _, surface in pairs(game.surfaces) do
    for _, entity in ipairs(surface.find_entities_filtered({ name = Models.DRONE_PORT })) do
      M.register(entity)
      local port = storage.crot.port[entity.unit_number]
      if port then M.clean_inventory(port, nil) end
    end
  end
end

--- 玩家把物品丢进港口时清理（配合 AmmoCleanup 的通用弹药清理）。
function M.on_item_dropped_into_entity(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == Models.DRONE_PORT) then return end

  local port = storage.crot.port[entity.unit_number]
  if not port then
    M.register(entity)
    port = storage.crot.port[entity.unit_number]
  end
  if port then
    M.clean_inventory(port, game.get_player(event.player_index))
  end
end

-- ============================================================
-- 召回
-- ============================================================

function M.recall(port)
  local entity = port.entity
  local force = entity and entity.valid and entity.force or nil

  -- 召回后停止自动部署，避免刚召回又立刻补满
  port.auto_deploy = false
  port.sortie = nil
  if entity and entity.valid then apply_filters(entity) end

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
        drone.surface.spill_item_stack({
          position = drone.position,
          stack = { name = capsule, count = 1 },
          force = force and force.name or nil,
          enable_looted = true,
        })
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

-- 打开港口时我们会主动关掉原版容器窗口，用自绘面板隐藏具体槽位；
-- 这个标志用来避免关闭事件把刚打开的面板又关掉。
local opening = false

local QUALITY_ORDER = { "normal", "uncommon", "rare", "epic", "legendary" }
local QUALITY_RANK = {}
for index, quality in ipairs(QUALITY_ORDER) do QUALITY_RANK[quality] = index end

--- 按胶囊种类 + 品质聚合库存（不暴露具体槽位）。
local function collect_stock(port)
  local entity = port and port.entity
  if not (entity and entity.valid) then return {} end
  local inventory = entity.get_inventory
    and entity.get_inventory(defines.inventory.chest)
  if not inventory then return {} end

  local counts = {}
  for index = 1, #inventory do
    local stack = inventory[index]
    if stack and stack.valid_for_read and CAPSULE_SET[stack.name] then
      local quality = stack_quality(stack)
      local per_quality = counts[stack.name]
      if not per_quality then
        per_quality = {}
        counts[stack.name] = per_quality
      end
      per_quality[quality] = (per_quality[quality] or 0) + stack.count
    end
  end
  return counts
end

--- 品质排序：原版顺序优先，未知品质按名字排在后面。
local function sorted_qualities(per_quality)
  local list = {}
  for quality in pairs(per_quality) do list[#list + 1] = quality end
  table.sort(list, function(a, b)
    local ra, rb = QUALITY_RANK[a] or 99, QUALITY_RANK[b] or 99
    if ra ~= rb then return ra < rb end
    return a < b
  end)
  return list
end

--- 显示用的上限：开启每港上限时用每港配额，否则用全局池
local function port_limit(port)
  local entity = port.entity
  if not (entity and entity.valid) then return 0 end

  local cap = per_port_cap(port)
  if cap ~= math.huge then return cap end
  return Capacity.deploy_limit(entity.force)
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

  -- 只显示胶囊种类/品质/总数，不显示容器槽位；机械臂/机器人仍可正常输入。
  UI.separator(frame)
  UI.label(frame, PREFIX .. "stock-heading", { "crot.port-stock-heading" }, UI.COLOR.muted)
  local stock = collect_stock(port)
  local any_stock = false
  for _, model in ipairs(CAPSULE_ORDER) do
    local capsule = Models.capsule[model]
    local per_quality = stock[capsule]
    if per_quality then
      for _, quality in ipairs(sorted_qualities(per_quality)) do
        local count = per_quality[quality]
        if count and count > 0 then
          any_stock = true
          UI.label(frame, PREFIX .. "stock-" .. model .. "-" .. quality,
            { "crot.port-stock-row", { "item-name." .. capsule }, count, { "quality." .. quality } },
            UI.COLOR.normal)
        end
      end
    end
  end
  if not any_stock then
    UI.label(frame, PREFIX .. "stock-empty", { "crot.port-stock-empty" }, UI.COLOR.muted)
  end
  local stock_actions = UI.flow(frame)
  stock_actions.add({ type = "button", name = PREFIX .. "store", caption = { "crot.port-store" } })
  stock_actions.add({ type = "button", name = PREFIX .. "take", caption = { "crot.port-take" } })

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
  frame.add({ type = "button", name = PREFIX .. "close", caption = { "crot.ui-close" } })
  UI.label(frame, PREFIX .. "filter-hint", { "crot.port-filter-hint" }, UI.COLOR.muted)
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
  UI.close(player, FRAME)
  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME,
    caption = { "crot.port-title" },
    direction = "vertical",
  })
  storage.crot.ui[player.index] = { kind = "port", unit_number = port.unit_number }
  port.open_tick = game.tick
  M.render(frame, player, port)

  -- 自绘面板放屏幕左侧、工具栏上方；不要 force_auto_center。
  local resolution = player.display_resolution
  local scale = player.display_scale or 1
  frame.location = {
    x = 16,
    y = math.max(80, resolution.height / scale - 560),
  }
  player.opened = frame
end

--- 重建当前面板（模式/集结/半径变化后调用）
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

--- 把光标上的胶囊存进港口（替代被隐藏的原版容器槽位）。
local function store_cursor(player, port)
  local stack = player.cursor_stack
  if not (stack and stack.valid_for_read and CAPSULE_SET[stack.name]) then
    player.print({ "crot.port-store-empty" })
    return
  end

  local entity = port.entity
  local inventory = entity and entity.valid and entity.get_inventory(defines.inventory.chest)
  if not inventory then return end

  local count = stack.count
  local quality = stack_quality(stack)
  local inserted = inventory.insert({ name = stack.name, count = count, quality = quality }) or 0
  if inserted >= count then
    stack.clear()
  else
    stack.count = count - inserted
  end

  M.clean_inventory(port, player)
  player.print({ "crot.port-stored", inserted })
end

--- 取出港口里的全部胶囊；玩家背包满时掉在港口旁。
local function take_all(player, port)
  local entity = port.entity
  if not (entity and entity.valid) then return end
  local inventory = entity.get_inventory(defines.inventory.chest)
  if not inventory then return end

  local taken = 0
  for index = #inventory, 1, -1 do
    local stack = inventory[index]
    if stack and stack.valid_for_read and CAPSULE_SET[stack.name] then
      local count = stack.count
      local quality = stack_quality(stack)
      local inserted = player.insert({ name = stack.name, count = count, quality = quality }) or 0
      local left = count - inserted
      if left > 0 then
        entity.surface.spill_item_stack({
          position = entity.position,
          stack = { name = stack.name, count = left, quality = quality },
          enable_looted = true,
        })
      end
      inventory.remove({ name = stack.name, count = count, quality = quality })
      taken = taken + count
    end
  end

  M.clean_inventory(port, player)
  player.print({ "crot.port-taken", taken })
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
    -- 主动关掉原版容器窗口：内容物槽位不暴露给玩家，只显示自绘的胶囊汇总。
    opening = true
    player.opened = nil
    opening = false
    open(player, port)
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

  if name == PREFIX .. "store" then
    store_cursor(player, port)
    M.refresh(player)
    return true
  end

  if name == PREFIX .. "take" then
    take_all(player, port)
    M.refresh(player)
    return true
  end

  if name == PREFIX .. "close" then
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
    port.sortie = nil -- 模式变化后下一次部署重新标记
    player.print({ "crot.port-mode-set", { "crot.mode-" .. mode } })
  end

  M.refresh(player)
  return true
end

function M.on_gui_closed(event)
  if opening then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local open_state = storage.crot.ui[player.index]
  if not (open_state and open_state.kind == "port") then return end

  -- 打开港口时我们会主动关掉原版容器窗口；这个关闭事件可能晚一个 tick 到达，
  -- 不能让它把刚打开的自绘面板又关掉。
  local port = storage.crot.port[open_state.unit_number]
  if port and port.open_tick and (game.tick - port.open_tick) <= 1 then return end

  local element = event.element
  if element and element.valid and element.name == FRAME then
    local port = storage.crot.port[open_state.unit_number]
    if port then M.clean_inventory(port, player) end
    close(player)
    return
  end

  local entity = event.entity
  if entity and entity.unit_number == open_state.unit_number then
    local port = storage.crot.port[open_state.unit_number]
    if port then M.clean_inventory(port, player) end
    close(player)
  end
end

--- 周期刷新（部署数/进度条）
local function update_dynamic(player, open_state)
  local frame = player.gui.screen[FRAME]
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
--- 测试/调试用：直接打开港口自绘面板（不依赖点击事件）。
M.open = open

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
    M.maintain(port)
    try_deploy(port)
  else
    table.remove(list, cursor)
  end
end

return M
