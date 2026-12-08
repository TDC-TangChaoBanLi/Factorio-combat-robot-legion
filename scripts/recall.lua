--[[
  召回：把无人机变回胶囊，用现有的胶囊投掷物飞回港口 / 玩家。

  为什么走"胶囊投掷"而不是"无人机自己飞回"：
    - 复用 prototypes/projectiles.lua 的 3 个无人机胶囊投掷物，不需要新原型；
    - 不需要给 AI 增加"返航"状态，也不会出现玩家跑动、港口被拆、寻路卡住
      导致无人机永远回不来的问题；
    - 港口召回与指令器召回共用同一条投递路径，行为一致。

  实现要点：
    - send() 在无人机当前位置创建对应胶囊投掷物，目标为港口/玩家；
      然后立刻 unregister + destroy 无人机，避免它继续参战/被重复召回。
    - 投掷物落地时引擎会先 create-entity 出一架新无人机（target_effects），
      control.lua 在 on_trigger_created_entity 里先调用 consume()：
      识别这是召回投掷物后销毁这架临时无人机，把胶囊放进目标库存。
    - 投掷物中途失效/超时：tick() 直接补发胶囊，不会丢物品。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")

local M = {}

local RECALL_TIMEOUT_TICKS = 1800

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

--- 记录一个投掷物。投掷物不一定有 unit_number（not-on-map），
--- 所以用数组保存并在事件里按对象引用匹配。
local function track(projectile, entry)
  entry.projectile = projectile
  entry.tick = game.tick
  pending()[#pending() + 1] = entry
end

--- 召回一架无人机。target:
---   { kind = "port", unit_number = n, position = {x,y} }
---   { kind = "player", player_index = n, position = {x,y} }
function M.send(drone, model, quality, target)
  if not (drone and drone.valid and target and target.position) then return false end

  local capsule = Models.capsule[model]
  if not capsule then return false end

  local projectile = drone.surface.create_entity({
    name = capsule,
    position = drone.position,
    target = target.position,
    force = drone.force,
    quality = quality or "normal",
  })
  if not projectile then return false end

  if target.kind == "port" then
    track(projectile, {
      capsule = capsule,
      quality = quality or "normal",
      force_name = drone.force.name,
      surface_index = drone.surface.index,
      target_kind = "port",
      port = target.unit_number,
      target_position = { x = target.position.x, y = target.position.y },
    })
  else
    track(projectile, {
      capsule = capsule,
      quality = quality or "normal",
      force_name = drone.force.name,
      surface_index = drone.surface.index,
      target_kind = "player",
      player_index = target.player_index,
      target_position = { x = target.position.x, y = target.position.y },
    })
  end

  Deploy.clear_ammo(drone)
  Deploy.unregister(drone.unit_number)
  drone.destroy()
  return true
end

--- 投掷物落地：引擎 create-entity 出的临时无人机要被销毁，胶囊进目标库存。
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

  deliver(found)
  return true
end

--- 每 10 tick 检查一次：投掷物失效/超时就补发胶囊，避免召回丢物品。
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
      deliver(entry)
    end
  end
end

--- 配置变化/读档后投掷物可能已经失效：立即结算所有未完成召回。
function M.recover()
  local list = pending()
  for index = #list, 1, -1 do
    local entry = table.remove(list, index)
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
