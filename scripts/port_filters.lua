--[[
  港口库存过滤器（纯 Lua，可被 LuaJIT 单测）。

  为什么需要它：
    Factorio 的库存过滤器是"每槽一个 ItemFilter（单一物品名）"，没有
    "每槽接受多种物品"或"物品分类过滤器"。港口要求 6 个槽都能放三种
    无人机胶囊、且引擎层拒绝其它物品，所以采用动态过滤：

      - 有胶囊的槽：过滤器 = 槽内胶囊名（不带 quality，任意品质都匹配）；
      - 空槽：在三种胶囊之间轮转；可按 demand（玩家光标、附近机械臂
        手持物）优先分配；
      - 所有槽始终有一个胶囊过滤器，因此机械臂 / 玩家 Z / 脚本都无法
        插入非胶囊。

  这个模块只读写 LuaInventory，不访问 game/storage，方便单测。
]]

local Models = require("prototypes/config/models")

local M = {}

M.CAPSULE_ORDER = {}
M.CAPSULE_SET = {}

for _, model in ipairs(Models.MODELS) do
  local capsule = Models.capsule[model]
  if capsule then
    M.CAPSULE_ORDER[#M.CAPSULE_ORDER + 1] = capsule
    M.CAPSULE_SET[capsule] = true
  end
end

local CAPSULE_COUNT = #M.CAPSULE_ORDER

function M.is_capsule(name)
  return name ~= nil and M.CAPSULE_SET[name] == true
end

local function supports_filters(inventory)
  return inventory
    and inventory.supports_filters
    and inventory.supports_filters()
end

--- 读取某个槽的过滤器名；没有过滤器返回 nil。
function M.filter_name(inventory, index)
  if not (inventory and inventory.get_filter) then return nil end
  local filter = inventory.get_filter(index)
  return filter and filter.name or nil
end

--- 该槽是否已经是"只按物品名、不限品质"的过滤器。
--- 旧蓝图/玩家手动设置可能带 quality，会把其它品质拒之门外，必须覆盖。
local function is_open_filter(inventory, index, name)
  if not (inventory and inventory.get_filter) then return false end
  local filter = inventory.get_filter(index)
  return filter ~= nil
    and filter.name == name
    and (filter.quality == nil or filter.quality == "")
end

--- 当前过滤器快照（测试/诊断）。
function M.filter_names(inventory)
  local names = {}
  if not inventory then return names end
  for index = 1, #inventory do
    names[index] = M.filter_name(inventory, index)
  end
  return names
end

--- 该库存现在是否还能插入 1 个指定胶囊（考虑过滤器、品质、堆叠）。
function M.can_insert(inventory, capsule, quality)
  if not (inventory and M.is_capsule(capsule)) then return false end

  local stack = { name = capsule, count = 1, quality = quality or "normal" }

  if inventory.get_insertable_count then
    local ok, count = pcall(function()
      return inventory.get_insertable_count(stack)
    end)
    if ok then return (count or 0) > 0 end
  end

  if inventory.can_insert then
    local ok, can = pcall(function()
      return inventory.can_insert(stack)
    end)
    if ok then return can == true end
  end

  return false
end

--- 保证 1 个指定胶囊现在就能插进去：
--- 已经能插（有匹配槽/可合并堆）就返回 true；否则把第一个空槽的过滤器
--- 设为该胶囊。没有空槽且不能合并时返回 false。
function M.ensure(inventory, capsule, quality)
  if not supports_filters(inventory) then return false end
  if not M.is_capsule(capsule) then return false end
  if M.can_insert(inventory, capsule, quality) then return true end

  for index = 1, #inventory do
    local stack = inventory[index]
    if not (stack and stack.valid_for_read) then
      if not is_open_filter(inventory, index, capsule) then
        inventory.set_filter(index, { name = capsule })
      end
      return true
    end
  end

  return false
end

--- 刷新所有槽的过滤器。
--- @param inventory LuaInventory
--- @param phase number 空槽轮转相位（0..CAPSULE_COUNT-1）
--- @param advance boolean 是否推进相位
--- @param demand table|nil { [capsule_name] = true } 需要优先分配空槽的胶囊
--- @return number new_phase
function M.refresh(inventory, phase, advance, demand)
  phase = (phase or 0) % CAPSULE_COUNT
  if advance then
    phase = (phase + 1) % CAPSULE_COUNT
  end
  if not supports_filters(inventory) then return phase end

  local desired = {}
  local empty = {}

  for index = 1, #inventory do
    local stack = inventory[index]
    if stack and stack.valid_for_read then
      -- 胶囊槽锁定为该胶囊；旧存档里的非胶囊物品先挂一个胶囊过滤器，
      -- 随后由 clean_inventory 清出。
      desired[index] = M.is_capsule(stack.name) and stack.name or M.CAPSULE_ORDER[1]
    else
      empty[#empty + 1] = index
    end
  end

  -- 需求优先：每种被需要的胶囊先占一个空槽。
  local taken = {}
  if demand then
    for _, capsule in ipairs(M.CAPSULE_ORDER) do
      if demand[capsule] then
        for _, index in ipairs(empty) do
          if not taken[index] then
            desired[index] = capsule
            taken[index] = true
            break
          end
        end
      end
    end
  end

  -- 其余空槽轮转，保证所有槽最终都有胶囊过滤器。
  local offset = 0
  for _, index in ipairs(empty) do
    if not taken[index] then
      desired[index] = M.CAPSULE_ORDER[((phase + offset) % CAPSULE_COUNT) + 1]
      offset = offset + 1
    end
  end

  for index = 1, #inventory do
    local name = desired[index]
      or M.CAPSULE_ORDER[((phase + index - 1) % CAPSULE_COUNT) + 1]
    if not is_open_filter(inventory, index, name) then
      inventory.set_filter(index, { name = name })
    end
  end

  return phase
end

return M
