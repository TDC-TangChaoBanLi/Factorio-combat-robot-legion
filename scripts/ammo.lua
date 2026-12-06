--[[
  隐藏弹药（drone-ammo-*）的唯一维护点。

  约束：
    - 弹药只应该存在于无人机自己的 spider_ammo 里。
    - sync 会先清掉该库存里所有本模组弹药，再按机型/mk/品质精确插入 1 个；
      这样旧 mk、重复栈、被其它模组塞进来的本模组弹药都会被收口。
    - clear 会清掉实体所有可能持有弹药的库存（spider_ammo/trunk/trash/fuel/...），
      用于回收、换装、死亡前清空。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")

local M = {}

local AMMO_PREFIX = "drone-ammo-"

-- defines.inventory 的数值在运行时才存在；第一次用到时才构建（也方便 LuaJIT 单测）。
local INVENTORY_IDS

local function inventory_ids()
  if INVENTORY_IDS then return INVENTORY_IDS end

  local ids = {}
  local function add(id)
    if id ~= nil then ids[#ids + 1] = id end
  end
  add(defines.inventory.spider_ammo)
  add(defines.inventory.spider_trunk)
  add(defines.inventory.spider_trash)
  add(defines.inventory.fuel)
  add(defines.inventory.burnt_result)
  add(defines.inventory.chest)
  add(defines.inventory.character_corpse)

  INVENTORY_IDS = ids
  return ids
end

function M.is_drone_ammo(name)
  return type(name) == "string" and name:sub(1, #AMMO_PREFIX) == AMMO_PREFIX
end

--- 清掉一个库存里所有本模组弹药；返回移除的栈数。
function M.remove_from_inventory(inventory)
  if not inventory then return 0 end

  local removed = 0
  for index = #inventory, 1, -1 do
    local stack = inventory[index]
    if stack and stack.valid_for_read and M.is_drone_ammo(stack.name) then
      local quality = stack.quality and stack.quality.name or "normal"
      inventory.remove({
        name = stack.name,
        quality = quality,
        count = stack.count,
      })
      removed = removed + 1
    end
  end
  return removed
end

--- 清掉实体所有可能库存里的本模组弹药（死亡/回收/换装用）。
function M.remove_from_entity(entity)
  if not (entity and entity.valid) then return 0 end

  local removed = 0
  for _, id in ipairs(inventory_ids()) do
    local inventory = entity.get_inventory(id)
    if inventory then
      removed = removed + M.remove_from_inventory(inventory)
    end
  end
  return removed
end

--- 兼容旧调用名
function M.clear(entity)
  return M.remove_from_entity(entity)
end

local function expected_ammo(model, mk)
  local list = {}
  for _, weapon in ipairs(B.model_guns[model]) do
    list[#list + 1] = Models.ammo_name(weapon, mk)
  end
  return list
end

--- 把 spider_ammo 同步成"当前 mk 的隐藏弹药"，每个 1 个、品质跟随机体。
function M.sync(entity, model, mk)
  if not (entity and entity.valid) then return end
  local inventory = entity.get_inventory(defines.inventory.spider_ammo)
  if not inventory then return end

  -- 先清掉所有本模组弹药（含旧 mk / 重复栈）
  M.remove_from_inventory(inventory)

  local quality = (entity.quality and entity.quality.name) or "normal"
  for _, ammo in ipairs(expected_ammo(model, mk)) do
    local count = inventory.get_item_count({ name = ammo, quality = quality })
    if count <= 0 then
      inventory.insert({ name = ammo, count = 1, quality = quality })
    end
  end
end

M.expected_ammo = expected_ammo

return M
