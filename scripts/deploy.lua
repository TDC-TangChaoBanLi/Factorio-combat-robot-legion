--[[
  部署：胶囊投掷 -> 按"已研究最高 mk"生成实体 -> 注册进数量池 / 编组 -> 注入弹药。

  为什么在 on_player_used_capsule 里生成、而不是让投掷物 create-entity：
    1. 需要知道投掷者（last_user）来归属编组与数量池
    2. 需要按 force 的科技等级选择 mk2/mk3 原型
    3. 需要保留品质（event.quality）
  投掷物只负责视觉（见 prototypes/projectiles.lua）。

  弹药：三把枪的 ammo_category 分别是 bullet / laser / beam，
  各需要一枚对应物品在 spider_ammo 里占位；枪的 ammo_consumption_modifier = 0 所以永不消耗。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")
local Capacity = require("scripts/capacity")

local M = {}

-- 胶囊物品 -> 机型
local CAPSULE_MODEL = {}
for model, capsule in pairs(Models.capsule) do
  CAPSULE_MODEL[capsule] = model
end

-- 机型 -> 需要的弹药物品
local MODEL_AMMO = {}
for _, model in ipairs(Models.MODELS) do
  local list = {}
  for _, weapon in ipairs(B.model_guns[model]) do
    local ammo = Models.ammo[B.guns[weapon].ammo_category]
    if ammo then list[#list + 1] = ammo end
  end
  MODEL_AMMO[model] = list
end

local ENTITY_INDEX = Models.entity_index()

--- 投掷物落地时由 on_trigger_created_entity 调用：
--- 归属判定 -> 数量池检查 -> 注册 -> 返回目标 mk（由 control.lua 决定是否换装）
function M.on_trigger_created(event)
  local entity = event.entity
  if not (entity and entity.valid) then return nil end

  local info = ENTITY_INDEX[entity.name]
  if not info then return nil end
  if storage.crot.drone[entity.unit_number] then return nil end

  local user = entity.last_user
  if not Capacity.has_room(entity.force, entity.surface) then
    local capsule = Models.capsule[info.model]
    entity.destroy()
    if user and user.valid then user.insert({ name = capsule, count = 1 }) end
    return nil
  end

  local owner
  if user and user.valid then
    owner = { index = user.index, force = user.force, valid = true, character = user.character }
  else
    owner = { index = 0, force = entity.force, valid = false, character = nil }
  end

  M.register(entity, owner, info.model, info.mk)

  local record = storage.crot.drone[entity.unit_number]
  if record and user and user.valid then
    local mode_setting = user.mod_settings["crot-default-drone-mode"]
    if mode_setting and mode_setting.value then record.mode = mode_setting.value end
    M.rearm_attack(record)
    M.apply_mode(record, entity, user)
  end

  return entity.unit_number, M.highest_mk(entity.force)
end

--- 该势力已研究的最高 mk
function M.highest_mk(force)
  local upgrade3 = force.technologies[Models.TECH.upgrade3]
  if upgrade3 and upgrade3.researched then return "mk3" end

  local upgrade2 = force.technologies[Models.TECH.upgrade2]
  if upgrade2 and upgrade2.researched then return "mk2" end

  return "mk1"
end

--- 编组 key：一个玩家在一个地表一个组
local function group_key(player_index, surface_index)
  return player_index .. "|" .. surface_index
end

--- 把一架无人机登记进 storage（编组 / 数量池 / 反查表）
function M.register(entity, player, model, mk)
  if not entity or not entity.valid then return nil end

  local surface = entity.surface
  local unit_number = entity.unit_number
  local key = group_key(player.index, surface.index)

  local group = storage.crot.group[key]
  if not group then
    group = {
      key = key,
      player_index = player.index,
      surface_index = surface.index,
      force_name = player.force.name,
      member = {},
      enemies = {},        -- 缓存的敌人在本 tick 的 unit_number -> position
      last_scan = -1,
      focus = { x = entity.position.x, y = entity.position.y },
    }
    storage.crot.group[key] = group
  end

  -- 存实体本身：AI 每轮要读 position / autopilot_destination，避免 unit_number 反查
  group.member[unit_number] = entity

  storage.crot.drone[unit_number] = {
    unit_number = unit_number,
    model = model,
    mk = mk,
    player_index = player.index,
    force_name = player.force.name,
    surface_index = surface.index,
    group_key = key,
    mode = "follow",
    anchor = { x = entity.position.x, y = entity.position.y },
    waypoints = {},
    waypoint_index = 1,
    arrived_tick = nil,
    last_destination = nil,
    combat_target = nil,   -- 攻击模式：本轮批准打击的目标坐标（由组级 AI 写入）
    gather_start = nil,    -- 攻击模式：本次集结令的计时起点
    attack_gather = nil,   -- 攻击模式：集结数量覆盖值（港口部署时写入；nil = 用全局设置）
    attack_ready = false,  -- 攻击模式：已到过集结点（参与"集结了几架"的计数）
    attack_committed = false, -- 攻击模式：已获准出击（之后不再受集结数量限制）
  }

  Capacity.add(player.force.name, surface.index, 1)
  script.register_on_object_destroyed(entity)

  -- 注入弹药占位
  local ammo_inventory = entity.get_inventory(defines.inventory.spider_ammo)
  if ammo_inventory then
    for _, ammo in ipairs(MODEL_AMMO[model] or {}) do
      ammo_inventory.insert({ name = ammo, count = 1 })
    end
  end

  M.apply_mode(storage.crot.drone[unit_number], entity, player)
  return group
end

--- 新的攻击集结令：清掉上一轮打击目标与"已到位/已出击"状态，让 AI 重新计时。
--- 只有"下达攻击指令"的地方才调用；换装（apply_mode）不要调用，否则会打断进行中的攻击。
function M.rearm_attack(record)
  if not record then return end
  record.combat_target = nil
  record.gather_start = nil
  record.attack_ready = false
  record.attack_committed = false
end

--- 在某个坐标给单架无人机下达模式指令（指令器与无人机面板共用）。
--- recall 不在此处理（需要玩家库存，留在 commander.lua）。
function M.set_mode_at(record, entity, position, mode, player)
  if not (record and entity and entity.valid) then return false end

  if mode == "follow" then
    record.mode = "follow"
    record.anchor = { x = entity.position.x, y = entity.position.y }
    M.apply_mode(record, entity, player)

  elseif mode == "defend" or mode == "attack" then
    record.mode = mode
    record.anchor = { x = position.x, y = position.y }
    record.arrived_tick = nil
    M.rearm_attack(record)
    M.apply_mode(record, entity, player)

  elseif mode == "patrol" then
    record.mode = "patrol"
    record.arrived_tick = nil
    record.waypoints[#record.waypoints + 1] = { x = position.x, y = position.y }
    if #record.waypoints == 1 then record.waypoint_index = 1 end
    record.last_destination = nil
    M.apply_mode(record, entity, player)

  else
    return false
  end

  return true
end

--- 把 record.mode 落到实体上（follow 用引擎原生跟随）
function M.apply_mode(record, entity, player)
  if not (entity and entity.valid) then return end

  if record.mode == "follow" and player and player.valid and player.character then
    entity.follow_target = player.character
  else
    entity.follow_target = nil
  end

  if record.mode ~= "patrol" then
    record.waypoint_index = 1
    record.arrived_tick = nil
  end
end

--- 弹药是"占位符"：玩家若把 spider_ammo 里的弹药拖走，枪就哑火。
--- 这里只补缺失的、不删玩家塞进来的其它物品。
function M.ensure_ammo(entity, model)
  if not (entity and entity.valid) then return end
  local inventory = entity.get_inventory(defines.inventory.spider_ammo)
  if not inventory then return end

  for _, ammo in ipairs(MODEL_AMMO[model] or {}) do
    if inventory.get_item_count(ammo) <= 0 then
      inventory.insert({ name = ammo, count = 1 })
    end
  end
end

--- 定期自检弹药（按 unit_number 分桶，每 tick 只处理一个桶）
function M.tick()
  local buckets = Runtime.ammo_repair_buckets
  local bucket = game.tick % buckets

  for unit_number, record in pairs(storage.crot.drone) do
    if (unit_number % buckets) == bucket then
      local group = storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if entity and entity.valid then
        M.ensure_ammo(entity, record.model)
      end
    end
  end
end

--- 投掷胶囊时调用的入口
function M.on_player_used_capsule(event)
  local item = event.item
  if not item then return end

  local model = CAPSULE_MODEL[item.name]
  if not model then return end

  local player = game.get_player(event.player_index)
  if not (player and player.valid and player.character) then return end

  local force = player.force
  local surface = player.surface

  -- 数量池检查：满了就把胶囊退回
  if not Capacity.has_room(force, surface) then
    player.insert({ name = item.name, count = 1 })
    player.create_local_flying_text({
      text = { "crot.pool-full" },
      create_at_cursor = true,
    })
    return
  end

  local mk = M.highest_mk(force)
  local entity = surface.create_entity({
    name = Models.entity_name(model, mk),
    position = event.position,
    force = force,
    player = player,
    quality = event.quality,
    create_build_effect_smoke = true,
  })

  if not entity then
    player.insert({ name = item.name, count = 1 })
    return
  end

  local record = storage.crot.drone[entity.unit_number]
  if not record then
    -- register 之前先建 record 已被 register 处理，这里只是防御
    M.register(entity, player, model, mk)
    record = storage.crot.drone[entity.unit_number]
  end

  -- 默认模式来自每用户设置
  local mode_setting = player.mod_settings["crot-default-drone-mode"]
  if mode_setting and mode_setting.value then
    record.mode = mode_setting.value
  end
  M.rearm_attack(record)
  M.apply_mode(record, entity, player)
end

--- 换装机专用：不改变数量池计数，只重建记录并接续旧的模式 / 锚点 / 航点。
--- 调用前 swap 已把 group.member 的旧 key 换成新实体。
function M.register_no_side_effects(entity, old_record, mk)
  local unit_number = entity.unit_number

  storage.crot.drone[unit_number] = {
    unit_number = unit_number,
    model = old_record.model,
    mk = mk,
    player_index = old_record.player_index,
    force_name = old_record.force_name,
    surface_index = old_record.surface_index,
    group_key = old_record.group_key,
    mode = old_record.mode,
    anchor = old_record.anchor,
    waypoints = old_record.waypoints,
    waypoint_index = old_record.waypoint_index,
    arrived_tick = old_record.arrived_tick,
    last_destination = nil,
    -- 换装不打断进行中的攻击：目标、集结计数与出击状态原样继承
    combat_target = old_record.combat_target,
    gather_start = old_record.gather_start,
    attack_gather = old_record.attack_gather,
    attack_ready = old_record.attack_ready,
    attack_committed = old_record.attack_committed,
  }

  script.register_on_object_destroyed(entity)
  return storage.crot.drone[unit_number]
end

--- 实体被摧毁 / 被挖走时清理数据
function M.unregister(unit_number)
  local record = storage.crot.drone[unit_number]
  if not record then return end

  storage.crot.drone[unit_number] = nil
  Capacity.add(record.force_name, record.surface_index, -1)

  local group = storage.crot.group[record.group_key]
  if group then
    group.member[unit_number] = nil
    if not next(group.member) then
      storage.crot.group[record.group_key] = nil
    end
  end
end

return M
