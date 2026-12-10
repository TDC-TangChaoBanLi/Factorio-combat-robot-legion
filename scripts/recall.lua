--[[
  召回：把无人机变回胶囊，用专用投掷物飞回港口 / 玩家。

  为什么走"胶囊投掷"而不是"无人机自己飞回"：
    - 不需要给 AI 增加"返航"状态，也不会出现玩家跑动、港口被拆、寻路卡住
      导致无人机永远回不来的问题；
    - 港口召回与指令器召回共用同一条投递路径，行为一致。

  实现要点：
    - send() 在无人机当前位置创建召回专用投掷物（prototypes/projectiles.lua），
      目标为港口/玩家；然后立刻 unregister + destroy 无人机。
    - 召回投掷物**不含 create-entity**，落地只触发 script 效果
      （on_script_trigger_effect），不会像旧实现那样临时生成第二架无人机。
    - 落地事件按“机型 + 目标类型 + 最近目标点”消费 pending，把胶囊放进目标库存。
    - 投掷物中途失效/超时：tick() 先销毁投掷物，再补发胶囊，不会二次落地。
    - 旧版本的部署胶囊投掷物仍可能存在于旧存档；consume() 保留为兼容兜底。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")
local Math = require("scripts/ai_math")
local PortFilters = require("scripts/port_filters")

local M = {}

local RECALL_TIMEOUT_TICKS = 1800

-- effect_id -> { model=, kind= }
local EFFECT_INDEX = {}
for _, model in ipairs(Models.MODELS) do
  for _, kind in ipairs(Models.RECALL_TARGET_KINDS) do
    EFFECT_INDEX[Models.recall_effect_id(model, kind)] = { model = model, kind = kind }
  end
end

local function pending()
  storage.crot.recall_projectile = storage.crot.recall_projectile or {}
  return storage.crot.recall_projectile
end

local function stack_of(entry)
  return {
    name = entry.capsule,
    count = 1,
    quality = entry.quality or "normal",
  }
end

local function spill(entry, position)
  local surface = game.get_surface(entry.surface_index)
  if not (surface and position) then return end
  surface.spill_item_stack({
    position = position,
    stack = stack_of(entry),
    force = entry.force_name,
    enable_looted = true,
  })
end

--- 把胶囊送进港口库存；满了/港口没了就掉在港口旁。
local function deliver_to_port(entry)
  local port = storage.crot.port[entry.port]
  local entity = port and port.entity
  if entity and entity.valid then
    local inventory = entity.get_inventory(defines.inventory.chest)
    if inventory then
      -- 召回胶囊可能属于当前没有匹配空槽的类型：先按需开一个匹配槽。
      PortFilters.ensure(inventory, entry.capsule, entry.quality)
      local inserted = inventory.insert(stack_of(entry)) or 0
      if inserted >= 1 then return end
    end
    spill(entry, entity.position)
    return
  end
  spill(entry, entry.target_position)
end

--- 把胶囊塞进玩家背包；背包满/玩家离线就掉在目标点。
local function deliver_to_player(entry)
  local player = game.get_player(entry.player_index)
  if player and player.valid then
    local inserted = player.insert(stack_of(entry)) or 0
    if inserted >= 1 then return end
    spill(entry, player.position or entry.target_position)
    return
  end
  spill(entry, entry.target_position)
end

local function deliver(entry)
  if entry.target_kind == "port" then
    deliver_to_port(entry)
  else
    deliver_to_player(entry)
  end
end

local function remove_pending(entry)
  local list = pending()
  for index = #list, 1, -1 do
    if list[index] == entry then
      table.remove(list, index)
      return true
    end
  end
  return false
end

--- 召回一架无人机。target:
---   { kind = "port", unit_number = n, position = {x,y} }
---   { kind = "player", player_index = n, position = {x,y} }
function M.send(drone, model, quality, target)
  if not (drone and drone.valid and target and target.position) then return false end
  if target.kind ~= "port" and target.kind ~= "player" then return false end

  local capsule = Models.capsule[model]
  if not capsule then return false end

  local projectile_name = Models.recall_projectile(model, target.kind)
  if not (prototypes.entity and prototypes.entity[projectile_name]) then
    return false
  end

  local entry = {
    model = model,
    capsule = capsule,
    quality = quality or "normal",
    force_name = drone.force.name,
    surface_index = drone.surface.index,
    target_kind = target.kind,
    target_position = { x = target.position.x, y = target.position.y },
    tick = game.tick,
    delivered = false,
  }
  if target.kind == "port" then
    entry.port = target.unit_number
  else
    entry.player_index = target.player_index
  end

  -- 先登记再创建：投掷物若立即命中，on_script_trigger_effect 也能找到这条 entry。
  local list = pending()
  list[#list + 1] = entry

  local projectile = drone.surface.create_entity({
    name = projectile_name,
    position = drone.position,
    target = target.position,
    force = drone.force,
    quality = entry.quality,
  })
  if not projectile then
    remove_pending(entry)
    return false
  end

  if not entry.delivered then
    entry.projectile = projectile
    entry.tick = game.tick
  end

  Deploy.clear_ammo(drone)
  Deploy.unregister(drone.unit_number)
  drone.destroy()
  return true
end

--- 召回投掷物落地（script 触发效果）：消费一条 pending 并把胶囊送到目标。
--- @return boolean handled
function M.on_script_trigger_effect(event)
  local meta = EFFECT_INDEX[event.effect_id]
  if not meta then return false end

  local position = event.target_position or event.source_position
  if not position and event.source_entity and event.source_entity.valid then
    position = event.source_entity.position
  end

  local list = pending()
  local chosen, chosen_index, best_d2
  for index, entry in ipairs(list) do
    if not entry.delivered
      and entry.model == meta.model
      and entry.target_kind == meta.kind then
      local d2 = position and Math.distance2(position, entry.target_position) or 0
      if not best_d2 or d2 < best_d2 then
        chosen, chosen_index, best_d2 = entry, index, d2
      end
    end
  end

  if not chosen then return false end

  table.remove(list, chosen_index)
  chosen.delivered = true
  chosen.projectile = nil
  deliver(chosen)
  return true
end

--- 旧存档兼容：旧版召回使用部署胶囊投掷物，落地会 create-entity 出临时无人机。
--- 识别到对应投掷物时销毁临时无人机并投递胶囊。新版本不会再走这里。
--- @return boolean handled
function M.consume(event)
  local source = event.source
  if not (source and source.valid) then return false end

  local list = pending()
  local found
  for index, entry in ipairs(list) do
    if entry.projectile == source then
      found = entry
      table.remove(list, index)
      break
    end
  end
  if not found then return false end

  local entity = event.entity
  if entity and entity.valid then entity.destroy() end

  found.delivered = true
  deliver(found)
  return true
end

--- 每 10 tick 检查一次：投掷物失效/超时就先销毁再补发胶囊，避免丢物品/重复。
function M.tick()
  if game.tick % 10 ~= 0 then return end
  local now = game.tick
  local list = pending()
  for index = #list, 1, -1 do
    local entry = list[index]
    local projectile = entry.projectile
    local expired = (not (projectile and projectile.valid))
      or (now - (entry.tick or now)) > RECALL_TIMEOUT_TICKS
    if expired then
      table.remove(list, index)
      if projectile and projectile.valid then projectile.destroy() end
      entry.delivered = true
      deliver(entry)
    end
  end
end

--- 配置变化/读档后：销毁在途投掷物并结算所有未完成召回，避免旧投掷物之后落地再触发。
function M.recover()
  local list = pending()
  for index = #list, 1, -1 do
    local entry = table.remove(list, index)
    local projectile = entry.projectile
    if projectile and projectile.valid then projectile.destroy() end
    entry.delivered = true
    deliver(entry)
  end
end

--- 指令器召回：只收回玩家半径内、同一地表的无人机。
--- @return recalled, skipped
function M.recall_player(player, units, radius)
  if not (player and player.valid) then return 0, #(units or {}) end

  local position = player.position or player.physical_position
  if not position then return 0, #(units or {}) end

  local limit2 = math.max(1, radius or 1) ^ 2
  local recalled, skipped = 0, 0

  for _, unit_number in ipairs(units or {}) do
    local record = storage.crot.drone[unit_number]
    local group = record and storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]

    if entity and entity.valid then
      local dx = entity.position.x - position.x
      local dy = entity.position.y - position.y
      if entity.surface.index == player.physical_surface_index
        and dx * dx + dy * dy <= limit2 then
        local quality = (entity.quality and entity.quality.name)
          or record.quality or "normal"
        if M.send(entity, record.model, quality, {
          kind = "player",
          player_index = player.index,
          position = { x = position.x, y = position.y },
        }) then
          recalled = recalled + 1
        else
          skipped = skipped + 1
        end
      else
        skipped = skipped + 1
      end
    else
      skipped = skipped + 1
    end
  end

  return recalled, skipped
end

--- 测试/诊断：未完成的召回投掷物数量。
function M.pending_count()
  return #pending()
end

return M
