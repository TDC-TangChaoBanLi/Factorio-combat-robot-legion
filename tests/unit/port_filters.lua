--[[
  港口动态库存过滤器单测（LuaJIT，不碰 Factorio API）。

  覆盖：
    - 所有槽最终都是三种胶囊之一的过滤器（非胶囊没有匹配槽）；
    - 有胶囊的槽锁定为该胶囊；
    - 空槽随 phase 轮转；
    - ensure 能给指定胶囊开一个空槽；
    - demand 优先分配；
    - 非胶囊名被忽略。
]]

local Spec = require("tests.unit.spec")

local M = {}

local STACK_SIZE = 100

local function new_inventory()
  local inventory = {}
  local filters = {}
  for index = 1, 6 do
    inventory[index] = { valid_for_read = false }
    filters[index] = nil
  end

  function inventory.supports_filters() return true end

  function inventory.get_filter(index)
    return filters[index]
  end

  function inventory.set_filter(index, filter)
    filters[index] = filter and { name = filter.name, quality = filter.quality } or nil
    return true
  end

  function inventory.get_insertable_count(stack)
    local name = stack.name
    local quality = stack.quality or "normal"
    local room = 0
    for index = 1, #inventory do
      local slot = inventory[index]
      if slot.valid_for_read
        and slot.name == name
        and (slot.quality or "normal") == quality
        and slot.count < STACK_SIZE then
        room = room + (STACK_SIZE - slot.count)
      end
    end
    for index = 1, #inventory do
      local slot = inventory[index]
      local filter = filters[index]
      if not slot.valid_for_read
        and filter
        and filter.name == name
        and filter.quality == nil then
        room = room + STACK_SIZE
      end
    end
    return math.min(stack.count or 1, room)
  end

  function inventory.can_insert(stack)
    return inventory.get_insertable_count(stack) > 0
  end

  function inventory.set_slot(index, name, count, quality)
    inventory[index] = {
      valid_for_read = true,
      name = name,
      count = count or 1,
      quality = { name = quality or "normal" },
    }
  end

  function inventory.clear_slot(index)
    inventory[index] = { valid_for_read = false }
  end

  return inventory
end

function M.run()
  local T = Spec.new("port/filters")
  local Filters = require("scripts/port_filters")

  local order = Filters.CAPSULE_ORDER
  T:eq(#order, 3, "capsule order has 3 models")
  T:truthy(Filters.is_capsule(order[1]), "capsule set contains first capsule")
  T:eq(Filters.is_capsule("iron-plate"), false, "iron plate is not a capsule")

  -- 1) 全空 6 格：每格都有胶囊过滤器，轮转
  local inventory = new_inventory()
  local phase = Filters.refresh(inventory, 0, false, nil)
  T:eq(phase, 0, "refresh without advance keeps phase")
  for index = 1, 6 do
    T:truthy(Filters.is_capsule(Filters.filter_name(inventory, index)),
      "slot " .. index .. " has a capsule filter")
  end
  T:eq(Filters.filter_name(inventory, 1), order[1], "empty slot 1 phase 0")
  T:eq(Filters.filter_name(inventory, 2), order[2], "empty slot 2 phase 0")
  T:eq(Filters.filter_name(inventory, 3), order[3], "empty slot 3 phase 0")
  T:eq(Filters.filter_name(inventory, 4), order[1], "empty slot 4 phase 0")

  phase = Filters.refresh(inventory, 0, true, nil)
  T:eq(phase, 1, "advance moves to phase 1")
  T:eq(Filters.filter_name(inventory, 1), order[2], "empty slot 1 phase 1")

  -- 2) 有胶囊的槽锁定为该胶囊
  inventory = new_inventory()
  inventory.set_slot(1, order[3], 12)
  Filters.refresh(inventory, 0, false, nil)
  T:eq(Filters.filter_name(inventory, 1), order[3], "occupied slot locks to its capsule")

  -- 2b) 旧的品质限定过滤器要被覆盖成"任意品质"
  inventory = new_inventory()
  Filters.refresh(inventory, 0, false, nil)
  inventory.set_filter(1, { name = order[1], quality = "rare" })
  Filters.refresh(inventory, 0, false, nil)
  local quality_filter = inventory.get_filter(1)
  T:eq(quality_filter.quality, nil, "quality-restricted filter is normalized to any quality")

  -- 3) ensure：没有匹配槽时开一个空槽
  inventory = new_inventory()
  Filters.refresh(inventory, 0, false, nil)
  -- 先把所有 order[1] 槽填满，保证 order[1] 不能继续插
  for index = 1, 6 do
    if Filters.filter_name(inventory, index) == order[1] then
      inventory.set_slot(index, order[1], STACK_SIZE)
    end
  end
  T:eq(Filters.can_insert(inventory, order[1], "normal"), false, "full matching slots cannot insert")
  T:truthy(Filters.ensure(inventory, order[1], "normal"), "ensure opens an empty slot")
  T:truthy(Filters.can_insert(inventory, order[1], "normal"), "after ensure the capsule fits")
  T:eq(Filters.ensure(inventory, "iron-plate", "normal"), false, "ensure ignores non-capsule")

  -- 4) demand 优先
  inventory = new_inventory()
  Filters.refresh(inventory, 0, false, { [order[3]] = true })
  local has = false
  for index = 1, 6 do
    if Filters.filter_name(inventory, index) == order[3] then has = true end
  end
  T:truthy(has, "demand capsule gets a slot")

  -- 5) 旧非胶囊槽也会挂胶囊过滤器
  inventory = new_inventory()
  inventory.set_slot(2, "iron-plate", 5)
  Filters.refresh(inventory, 0, false, nil)
  T:truthy(Filters.is_capsule(Filters.filter_name(inventory, 2)),
    "legacy non-capsule slot gets a capsule filter")

  return T:report()
end

return M
