--[[
  阶段 3：mk2 / mk3 研究完成后，把场上所有旧型号"原位静默替换"。

  替换顺序（不可颠倒）：
     读旧机状态 -> 原地创建新机型 -> 继承血量比例 / 品质 / 弹药
     -> raise "on_spidertron_replaced"（旧机必须仍 valid）-> 销毁旧机
     -> 把编组 / 模式 / 航点搬到新 unit_number

  为什么要 raise 那个事件：
     SpidertronPatrols 用 unit_number 索引航点、渲染线、dock 关联；
     Space Age / SEWS 等替换实体的模组也监听同一个自定义事件。
     不通知就会断链。事件由 SE / SP 在 data 阶段声明，所以要先判断存在性。

  节流：每 tick 处理 crot-swap-batch-size 架（默认 20），1000 架约 50 tick 完成。
]]

local Models = require("prototypes/config/models")
local Deploy = require("scripts/deploy")

local M = {}

local ENTITY_INDEX = Models.entity_index()

local function batch_size()
  local setting = settings.global["crot-swap-batch-size"]
  if setting and type(setting.value) == "number" then return math.max(1, setting.value) end
  return 20
end

--- 该势力已研究的最高 mk
local function highest_mk(force)
  local upgrade3 = force.technologies[Models.TECH.upgrade3]
  if upgrade3 and upgrade3.researched then return "mk3" end

  local upgrade2 = force.technologies[Models.TECH.upgrade2]
  if upgrade2 and upgrade2.researched then return "mk2" end

  return "mk1"
end

local function mk_rank(mk)
  return Models.MK_LEVEL[mk] or 1
end

--- 把旧机替换成同机型的高一档
local function swap(entity, record, target_mk)
  local surface = entity.surface
  local ratio = entity.max_health > 0 and (entity.health / entity.max_health) or 1
  local quality = entity.quality
  local new_name = Models.entity_name(record.model, target_mk)

  local new_entity = surface.create_entity({
    name = new_name,
    position = entity.position,
    force = entity.force,
    quality = quality,
    create_build_effect_smoke = false,
  })
  if not new_entity then return false end

  -- 血量按比例继承
  local health = math.max(1, math.floor(new_entity.max_health * ratio))
  new_entity.health = math.min(health, new_entity.max_health)

  -- 弹药（旧机里可能还有占位弹药，直接搬过去更稳）
  local old_ammo = entity.get_inventory(defines.inventory.spider_ammo)
  local new_ammo = new_entity.get_inventory(defines.inventory.spider_ammo)
  if old_ammo and new_ammo then
    for i = 1, #old_ammo do
      local stack = old_ammo[i]
      if stack and stack.valid_for_read then
        new_ammo.insert({ name = stack.name, count = stack.count })
      end
    end
  end

  -- 先把编组/模式数据搬过去，再通知外部模组，最后销毁旧机
  local old_unit_number = entity.unit_number
  local group = storage.crot.group[record.group_key]

  if group then
    group.member[old_unit_number] = nil
    group.member[new_entity.unit_number] = new_entity
  end

  Deploy.register_no_side_effects(new_entity, record, target_mk)
  storage.crot.drone[old_unit_number] = nil

  -- 跟随模式要把新的 follow_target 挂上
  local owner = (record.player_index > 0) and game.get_player(record.player_index) or nil
  Deploy.apply_mode(storage.crot.drone[new_entity.unit_number], new_entity, owner)

  if prototypes.custom_event["on_spidertron_replaced"] then
    script.raise_event("on_spidertron_replaced", {
      old_spidertron = entity,
      new_spidertron = new_entity,
    })
  end

  local new_unit_number = new_entity.unit_number
  entity.destroy()
  -- 换装后 unit_number 改变，返回新编号给调用方（指令器 / 港口 / remote API / 测试）
  return new_unit_number
end

--- 研究完成时建立换装队列
function M.on_research_finished(event)
  local tech = event.research
  if not tech then return end
  if tech.name ~= Models.TECH.upgrade2 and tech.name ~= Models.TECH.upgrade3 then return end

  local target_mk = (tech.name == Models.TECH.upgrade2) and "mk2" or "mk3"
  local force_name = tech.force.name

  local queue = {}
  for unit_number, record in pairs(storage.crot.drone) do
    if record.force_name == force_name and mk_rank(record.mk) < mk_rank(target_mk) then
      queue[#queue + 1] = unit_number
    end
  end

  storage.crot.swap_queue = storage.crot.swap_queue or {}
  storage.crot.swap_queue[force_name] = {
    target_mk = target_mk,
    list = queue,
    index = 1,
  }

  if #queue > 0 then
    log(string.format("[crot] swap queued: force=%s target=%s drones=%d", force_name, target_mk, #queue))
    for _, player in pairs(game.connected_players) do
      if player.force.name == force_name then
        player.print({ "crot-swap-started", #queue, target_mk })
      end
    end
  end
end

--- 每 tick 处理一小批
function M.tick()
  local queue_table = storage.crot.swap_queue
  if not queue_table then return end

  local budget = batch_size()

  for force_name, job in pairs(queue_table) do
    local processed = 0
    while processed < budget and job.index <= #job.list do
      local unit_number = job.list[job.index]
      job.index = job.index + 1
      processed = processed + 1

      local record = storage.crot.drone[unit_number]
      local group = record and storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]

      if entity and entity.valid and record and mk_rank(record.mk) < mk_rank(job.target_mk) then
        swap(entity, record, job.target_mk)
      end
    end

    if job.index > #job.list then
      queue_table[force_name] = nil
      local force = game.forces[force_name]
      if force then
        for _, player in pairs(game.connected_players) do
          if player.force.name == force_name then
            player.print({ "crot-swap-done", job.target_mk })
          end
        end
      end
    end
  end
end

--- 立即把某架无人机换成目标 mk（供指令器 / 港口 / 调试使用）
function M.swap_one(unit_number, target_mk)
  local record = storage.crot.drone[unit_number]
  if not record then return false end
  if mk_rank(record.mk) >= mk_rank(target_mk) then return false end

  local group = storage.crot.group[record.group_key]
  local entity = group and group.member[unit_number]
  if not (entity and entity.valid) then return false end

  return swap(entity, record, target_mk)
end

M.highest_mk = highest_mk

return M
