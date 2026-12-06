--[[
  弹药外泄清理。

  已知泄漏路径：
    1. 无人机死亡 -> 引擎把 spider_ammo 变成 event.loot（item-on-ground）
    2. SpidertronEnhancements 的"保留残骸库存" -> 脚本创建
       spidertron-enhancements-corpse，把隐藏弹药转移进去
    3. 玩家手动拾取 -> 进入玩家主库存/光标
    4. 玩家把弹药丢进其它容器
    5. 港口库存被塞入本模组弹药

  策略：
    - 死亡当 tick：清实体库存 + 清 event.loot + 清/删附近 SE 残骸 + 立即小范围清扫
    - 短时队列：死亡点每 3 tick 重扫一次，持续 10 tick，覆盖 SE 的时序
    - 主动拾取/手动放入：事件里直接清掉
    - 玩家/港口：每 300 tick 扫描一次
    - 提供 /crot-clean-ammo 手动全量兜底

  性能：死亡事件 O(槽位)；队列有上限；清扫半径 8 且按实体类型过滤。
]]

local Runtime = require("scripts/config")
local Ammo = require("scripts/ammo")
local Models = require("prototypes/config/models")

local M = {}

local ENTITY_INDEX = Models.entity_index()
local SE_CORPSE = "spidertron-enhancements-corpse"

local SWEEP_TYPES = {
  "item-on-ground",
  "container",
  "logistic-container",
  "character-corpse",
  "spider-vehicle",
}

-- ============================================================
-- 小工具
-- ============================================================

local function sweep_table()
  storage.crot.ammo_sweep = storage.crot.ammo_sweep or {}
  return storage.crot.ammo_sweep
end

local function is_empty_inventory(inventory)
  if not inventory then return true end
  for index = 1, #inventory do
    local stack = inventory[index]
    if stack and stack.valid_for_read then return false end
  end
  return true
end

--- 清一个实体；返回是否处理了本模组弹药/残骸。
local function clean_entity(entity)
  if not (entity and entity.valid) then return false end

  if entity.type == "item-on-ground" then
    local stack = entity.stack
    if stack and stack.valid_for_read and Ammo.is_drone_ammo(stack.name) then
      entity.destroy()
      return true
    end
    return false
  end

  if entity.name == SE_CORPSE then
    local inventory = entity.get_inventory(defines.inventory.character_corpse)
    local removed = Ammo.remove_from_inventory(inventory)
    if removed > 0 and is_empty_inventory(inventory) then
      entity.destroy()
      return true
    end
    return removed > 0
  end

  if entity.type == "character-corpse"
    or entity.type == "container"
    or entity.type == "logistic-container" then
    return Ammo.remove_from_entity(entity) > 0
  end

  if entity.type == "spider-vehicle" then
    -- 我方无人机由 Ammo.sync 维护，不能在这里清掉正常弹药。
    if storage.crot.drone[entity.unit_number] then return false end
    return Ammo.remove_from_entity(entity) > 0
  end

  return false
end

--- 在 position 周围 radius 内清扫本模组弹药；返回处理数量。
function M.sweep(surface, position, radius)
  if not (surface and position) then return 0 end
  radius = radius or Runtime.ammo_sweep_radius

  local entities = surface.find_entities_filtered({
    area = {
      { position.x - radius, position.y - radius },
      { position.x + radius, position.y + radius },
    },
    type = SWEEP_TYPES,
  })

  local cleaned = 0
  for _, entity in ipairs(entities) do
    if clean_entity(entity) then
      cleaned = cleaned + 1
    end
  end
  return cleaned
end

--- 清掉指定位置附近的 SE 残骸（清空后销毁）。
function M.clean_se_corpse(surface, position)
  if not (surface and position) then return 0 end
  -- SE 未安装时该原型不存在；find_entities_filtered 用未知名字会直接报错。
  if not (prototypes.entity and prototypes.entity[SE_CORPSE]) then return 0 end

  local cleaned = 0
  local corpses = surface.find_entities_filtered({
    name = SE_CORPSE,
    position = position,
    radius = 3,
  })
  for _, corpse in ipairs(corpses) do
    if clean_entity(corpse) then cleaned = cleaned + 1 end
  end
  return cleaned
end

-- ============================================================
-- 队列
-- ============================================================

function M.queue(surface_index, position)
  local list = sweep_table()[surface_index]
  if not list then
    list = {}
    sweep_table()[surface_index] = list
  end

  if #list >= Runtime.ammo_sweep_queue_limit then
    table.remove(list, 1)
  end

  list[#list + 1] = {
    position = { x = position.x, y = position.y },
    next_tick = game.tick + Runtime.ammo_sweep_delay,
    expire_tick = game.tick + Runtime.ammo_sweep_ttl,
  }
end

-- ============================================================
-- 事件
-- ============================================================

function M.on_entity_died(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end

  local info = ENTITY_INDEX[entity.name]
  local record = storage.crot.drone[entity.unit_number]
  if not info and not record then return end

  local surface = entity.surface
  local position = { x = entity.position.x, y = entity.position.y }

  -- 1) 无人机自身库存（SE 若先执行，这里可能已经空了）
  Ammo.remove_from_entity(entity)

  -- 2) 引擎的掉落清单：清掉后就不会生成 item-on-ground
  if event.loot then
    Ammo.remove_from_inventory(event.loot)
  end

  -- 3) SE 残骸（如果 SE 的 on_entity_died 先执行，残骸已经存在）
  M.clean_se_corpse(surface, position)

  -- 4) 立即小范围清扫 + 10 tick 内重复清扫，覆盖 SE 的时序
  M.sweep(surface, position, Runtime.ammo_sweep_radius)
  M.queue(surface.index, position)
end

function M.on_picked_up_item(event)
  local stack = event.item_stack
  if not (stack and Ammo.is_drone_ammo(stack.name)) then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid) then return end

  local inventory = player.get_inventory(defines.inventory.character_main)
  if inventory then Ammo.remove_from_inventory(inventory) end

  local cursor = player.cursor_stack
  if cursor and cursor.valid_for_read and Ammo.is_drone_ammo(cursor.name) then
    cursor.clear()
  end

  storage.crot.ammo_notice = storage.crot.ammo_notice or {}
  local last = storage.crot.ammo_notice[player.index] or -100000
  if game.tick - last >= 300 then
    storage.crot.ammo_notice[player.index] = game.tick
    player.print({ "crot.ammo-cleaned" })
  end
end

function M.on_player_dropped_item_into_entity(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  Ammo.remove_from_entity(entity)
end

-- ============================================================
-- 定期清扫
-- ============================================================

function M.clean_player(player)
  if not (player and player.valid and player.character) then return 0 end

  local removed = 0
  local inventory = player.get_inventory(defines.inventory.character_main)
  if inventory then removed = removed + Ammo.remove_from_inventory(inventory) end

  local cursor = player.cursor_stack
  if cursor and cursor.valid_for_read and Ammo.is_drone_ammo(cursor.name) then
    cursor.clear()
    removed = removed + 1
  end
  return removed
end

function M.tick()
  local now = game.tick
  local budget = Runtime.ammo_sweep_tasks
  local processed = 0

  for surface_index, list in pairs(sweep_table()) do
    local surface = game.get_surface(surface_index)
    for index = #list, 1, -1 do
      if processed >= budget then break end

      local task = list[index]
      if not surface or now >= task.expire_tick then
        table.remove(list, index)
      elseif now >= task.next_tick then
        M.sweep(surface, task.position, Runtime.ammo_sweep_radius)
        M.clean_se_corpse(surface, task.position)
        task.next_tick = now + Runtime.ammo_sweep_repeat
        processed = processed + 1
      end
    end
    if not next(list) then sweep_table()[surface_index] = nil end
    if processed >= budget then break end
  end

  if now - (storage.crot.player_ammo_sweep or 0) >= Runtime.player_ammo_sweep_interval then
    storage.crot.player_ammo_sweep = now
    for _, player in pairs(game.connected_players) do
      M.clean_player(player)
    end
  end
end

--- 手动兜底：以 position 为中心清扫地面/容器。
function M.clean_area(surface, position, radius)
  return M.sweep(surface, position, radius or 100)
end

return M
