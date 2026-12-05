--[[
  control.lua —— 事件接线。

  模块分工：
    scripts/capacity.lua    数量池
    scripts/deploy.lua      胶囊投掷 -> 生成 / 注册 / 弹药 / 清理
    scripts/ai.lua          组级 AI 与四种模式
    scripts/commander.lua   指令器 GUI 与批量改模式
    scripts/drone_panel.lua 无人机只读面板（relative GUI）
    scripts/ui.lua          共享 UI 构件
    scripts/upgrade.lua     mk2 / mk3 换装
    scripts/regen.lua       被动回血（分桶）
    scripts/drone_port.lua  无人机港 + 港口面板（relative GUI）
    scripts/compat/*        与 SpidertronEnhancements / SpidertronPatrols 的隔离
]]

local CompatSP = require("scripts/compat/spidertron-patrols")
local Capacity = require("scripts/capacity")
local Deploy = require("scripts/deploy")
local AI = require("scripts/ai")
local Commander = require("scripts/commander")
local Upgrade = require("scripts/upgrade")
local Regen = require("scripts/regen")
local DronePort = require("scripts/drone_port")
local DronePanel = require("scripts/drone_panel")
local UI = require("scripts/ui")
local Models = require("prototypes/config/models")
local Runtime = require("scripts/config")

-- 攻击模式的"已知目标"来源：已探明的巢穴 / 炮台
-- 注意：炮台的具体原型类型是 ammo-/electric-/fluid-/artillery-turret，
-- 没有单独的 "turret" 类型（docs 第 7.4 节里的写法是笼统叫法）。
local TARGET_TYPES = {
  "unit-spawner",
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
  "segmented-unit",
  "spider-unit",
}

--- 扫描并登记敌方目标；返回本次扫描到的数量（on_chunk_charted 与 remote 复用）
local function scan_enemy_targets(surface, area)
  local list = storage.crot.target[surface.index]
  if not list then
    list = {}
    storage.crot.target[surface.index] = list
  end

  local found = 0
  for _, entity in ipairs(surface.find_entities_filtered({
    area = area,
    force = "enemy",
    type = TARGET_TYPES,
  })) do
    list[entity.unit_number] = entity
    found = found + 1
  end
  return found
end

-- ============================================================
-- 集成接口（供其它模组 / 自动化测试调用）
-- ============================================================
remote.add_interface("crot", {
  --- 生成一架无人机并登记（测试用；正常游玩请用胶囊）
  spawn = function(model, mk, position, owner_index, quality)
    local force = game.forces.player
    local player = owner_index and owner_index > 0 and game.get_player(owner_index) or nil
    if player then force = player.force end

    local surface = game.surfaces[1]
    local name = Models.entity_name(model, mk)
    local entity = surface.create_entity({
      name = name,
      position = position,
      force = force,
      quality = quality,
    })
    if not entity then return nil end

    local owner = {
      index = owner_index or 0,
      force = force,
      valid = false,
      character = nil,
    }
    Deploy.register(entity, owner, model, mk)
    return entity.unit_number
  end,

  --- 创建并登记一个无人机港
  create_port = function(position)
    local surface = game.surfaces[1]
    local entity = surface.create_entity({
      name = Models.DRONE_PORT,
      position = position,
      force = game.forces.player,
    })
    if not entity then return nil end
    DronePort.register(entity)
    return entity.unit_number
  end,

  --- 往港口塞胶囊
  port_insert = function(unit_number, capsule, count)
    local port = storage.crot.port[unit_number]
    if not (port and port.entity and port.entity.valid) then return false end
    local inventory = port.entity.get_inventory(defines.inventory.chest)
    if not inventory then return false end
    inventory.insert({ name = capsule, count = count or 1 })
    return true
  end,

  set_mode = function(unit_number, mode, x, y)
    local record = storage.crot.drone[unit_number]
    if not record then return false end

    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if entity and entity.valid and x and y then
      local player = (record.player_index > 0) and game.get_player(record.player_index) or nil
      return Deploy.set_mode_at(record, entity, { x = x, y = y }, mode, player)
    end

    record.mode = mode
    if x and y then record.anchor = { x = x, y = y } end
    record.last_destination = nil
    record.arrived_tick = nil
    Deploy.rearm_attack(record)
    return true
  end,

  --- 测试/调试：开关单架无人机的巡逻自动运行
  set_patrol_active = function(unit_number, active)
    local record = storage.crot.drone[unit_number]
    if not record then return false end
    record.patrol_active = active and true or false
    record.arrived_tick = nil
    record.last_destination = nil
    return true
  end,

  --- 单架无人机的运行时状态（测试与调试用）
  drone_state = function(unit_number)
    local record = storage.crot.drone[unit_number]
    if not record then return nil end

    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    if not (entity and entity.valid) then return nil end

    local target = record.combat_target
    if target and not target.valid then target = nil end
    local destination = record.last_destination

    local ammo = {}
    local ammo_quality = {}
    local inventory = entity.get_inventory(defines.inventory.spider_ammo)
    if inventory then
      for i = 1, #inventory do
        local stack = inventory[i]
        if stack and stack.valid_for_read then
          ammo[stack.name] = (ammo[stack.name] or 0) + stack.count
          ammo_quality[stack.name] = stack.quality and stack.quality.name or "normal"
        end
      end
    end

    return {
      mode = record.mode,
      position = { x = entity.position.x, y = entity.position.y },
      anchor = { x = record.anchor.x, y = record.anchor.y },
      combat_target = target and { x = target.position.x, y = target.position.y } or nil,
      combat_target_id = target and target.unit_number or nil,
      destination = destination and { x = destination.x, y = destination.y } or nil,
      gather_start = record.gather_start,
      gather = AI.attack_gather(record),
      ready = record.attack_ready,
      committed = record.attack_committed,
      waypoint_index = record.waypoint_index,
      waypoint_count = #record.waypoints,
      arrived_tick = record.arrived_tick,
      operable = entity.operable,
      quality = entity.quality and entity.quality.name or "normal",
      ammo = ammo,
      ammo_quality = ammo_quality,
    }
  end,

  --- 重新扫描某位置周围的敌方目标（on_chunk_charted 之外的补扫入口）
  scan_targets = function(x, y, radius)
    local surface = game.surfaces[1]
    if not surface or not radius then return 0 end
    return scan_enemy_targets(surface, {
      { x - radius, y - radius },
      { x + radius, y + radius },
    })
  end,

  --- 走真实投掷落地路径（create_entity + on_trigger_created）的测试入口
  spawn_via_trigger = function(model, mk, position)
    local surface = game.surfaces[1]
    local entity = surface.create_entity({ name = Models.entity_name(model, mk), position = position, force = game.forces.player })
    if not entity then return nil end
    Deploy.on_trigger_created({ entity = entity })
    return entity.unit_number
  end,

  swap = function(unit_number, mk)
    return Upgrade.swap_one(unit_number, mk)
  end,

  entity_name = function(unit_number)
    local record = storage.crot.drone[unit_number]
    if not record then return nil end
    local group = storage.crot.group[record.group_key]
    local entity = group and group.member[unit_number]
    return entity and entity.valid and entity.name or nil
  end,

  state = function()
    local drones = 0
    for _ in pairs(storage.crot.drone) do drones = drones + 1 end
    local force = game.forces.player
    return {
      drones = drones,
      ports = #storage.crot.port_list,
      deployed = Capacity.count(force.name, game.surfaces[1].index),
      limit = Capacity.limit(force),
    }
  end,
})

-- ============================================================
-- storage 初始化 / 迁移
-- ============================================================

local function setup_storage()
  storage.crot = storage.crot or {}
  local s = storage.crot

  s.drone = s.drone or {}             -- [unit_number] = record
  s.group = s.group or {}             -- ["owner|surface"] = group
  s.target = s.target or {}           -- [surface_index] = { [unit_number] = LuaEntity }
  s.commander = s.commander or {}     -- [player_index] = { units = {...}, position, pending }
  s.count = s.count or {}             -- [force_name][surface_index] = deployed count

  s.port = s.port or {}               -- [unit_number] = port
  s.port_list = s.port_list or {}     -- array of port unit numbers
  s.port_cursor = s.port_cursor or 0
  s.port_gui = s.port_gui or {}       -- 旧版港口浮窗（保留字段以兼容旧存档）

  s.ui = s.ui or {}                   -- [player_index] = { kind = "port"|"drone", unit_number }

  s.swap_queue = s.swap_queue or {}   -- [force_name] = { target_mk, list, index }
  s.sp_dock = s.sp_dock or {}         -- [unit_number] = SpidertronPatrols dock（禁止我方无人机停靠）
  s.port_deploy = s.port_deploy or {} -- 港口投掷中的胶囊（数组，按落点匹配）
  s.se_cleanup = s.se_cleanup or {}  -- 待清理的 SpidertronEnhancements 残骸
end

local function on_init()
  setup_storage()
  CompatSP.exclude_from_spidertron_patrols()
  CompatSP.scan_docks()

  local diagnostics = CompatSP.diagnose()
  log(string.format(
    "[crot] init: sp_loaded=%s integration=%s still_allowed_by_sp=%s",
    tostring(diagnostics.sp_loaded),
    tostring(diagnostics.integration),
    tostring(diagnostics.still_allowed_by_sp)
  ))
end

local function on_load()
  -- 读档时不能访问 game；只修正 SP 的全局白名单（幂等）
  CompatSP.exclude_from_spidertron_patrols()
end

local function on_configuration_changed()
  setup_storage()
  CompatSP.exclude_from_spidertron_patrols()
  CompatSP.scan_docks()
end

script.on_init(on_init)
script.on_load(on_load)
script.on_configuration_changed(on_configuration_changed)

-- ============================================================
-- 部署 / 指令器
-- ============================================================

-- 指令器是 selection-tool：左键/框选无人机，右键/框选地面选点
script.on_event(defines.events.on_player_selected_area, Commander.on_player_selected_area)
script.on_event(defines.events.on_player_alt_selected_area, Commander.on_player_alt_selected_area)
script.on_event(defines.events.on_player_used_spidertron_remote, Commander.on_vanilla_remote)

-- 胶囊投掷物落地时由 projectile 的 create-entity 触发：注册 + 按科技升级到最高 mk
script.on_event(defines.events.on_trigger_created_entity, function(event)
  local source = event.source
  local pending = DronePort.take_pending_deploy(source and source.position or event.entity.position)

  local unit_number, wanted_mk = Deploy.on_trigger_created(event)

  if unit_number and pending then
    local port = storage.crot.port[pending.port]
    local record = storage.crot.drone[unit_number]
    local group = record and storage.crot.group[record.group_key]
    local drone = group and group.member[unit_number]
    if port and drone then DronePort.apply_deployment(port, drone) end
  end

  if unit_number and wanted_mk then
    local record = storage.crot.drone[unit_number]
    if record and Models.MK_LEVEL[wanted_mk] > Models.MK_LEVEL[record.mk] then
      Upgrade.swap_one(unit_number, wanted_mk)
    end
  end
end)

-- ============================================================
-- 无人机港：注册
-- ============================================================

local function on_built(event)
  local entity = event.entity or event.created_entity
  if not (entity and entity.valid) then return end

  if entity.name == Models.DRONE_PORT then
    DronePort.register(entity)
  elseif entity.name == "sp-spidertron-dock" then
    CompatSP.register_dock(entity)
  else
    Deploy.on_built(event)
  end
end

script.on_event(defines.events.on_built_entity, on_built)
script.on_event(defines.events.on_robot_built_entity, on_built)
script.on_event(defines.events.script_raised_built, on_built)

script.on_event(defines.events.on_entity_cloned, function(event)
  if event.destination and event.destination.name == "sp-spidertron-dock" then
    CompatSP.register_dock(event.destination)
  else
    Deploy.on_built({ entity = event.destination })
  end
end)

-- ============================================================
-- 清理
-- ============================================================

script.on_event(defines.events.on_object_destroyed, function(event)
  if event.type ~= defines.target_type.entity then return end
  DronePort.unregister(event.useful_id)
  CompatSP.unregister_dock(event.useful_id)
  Deploy.unregister(event.useful_id)
end)

-- SpidertronEnhancements 的"残骸保留库存"是脚本在 on_entity_died 里创建
-- spidertron-enhancements-corpse，和 corpse 原型无关；发现我方无人机死亡后
-- 在当 tick 和随后几 tick 清理同位置的 SE 残骸，避免掉落隐藏弹药。
local SE_CORPSE = "spidertron-enhancements-corpse"

local function remove_se_corpse(entity)
  if not (entity and entity.valid) then return end
  if not (script.active_mods and script.active_mods["SpidertronEnhancements"]) then return end

  local corpses = entity.surface.find_entities_filtered({
    name = SE_CORPSE,
    position = entity.position,
    radius = 2,
  })
  for _, corpse in ipairs(corpses) do
    if corpse.valid then corpse.destroy() end
  end
end

local function track_se_corpse(entity)
  if not (entity and entity.valid) then return end
  remove_se_corpse(entity)
  storage.crot.se_cleanup[#storage.crot.se_cleanup + 1] = {
    surface_index = entity.surface.index,
    position = { x = entity.position.x, y = entity.position.y },
    tick = game.tick,
  }
end

local function cleanup_se_corpses()
  local list = storage.crot.se_cleanup
  for i = #list, 1, -1 do
    local item = list[i]
    if game.tick - item.tick > 5 then
      table.remove(list, i)
    else
      local surface = game.surfaces[item.surface_index]
      if surface then
        local corpses = surface.find_entities_filtered({
          name = SE_CORPSE,
          position = item.position,
          radius = 2,
        })
        for _, corpse in ipairs(corpses) do
          if corpse.valid then corpse.destroy() end
        end
      end
    end
  end
end
-- 回收/挖掘/死亡前清空隐藏弹药，不让专属弹药掉落
local function clear_drone_ammo(entity)
  if entity and entity.valid and storage.crot.drone[entity.unit_number] then
    Deploy.clear_ammo(entity)
  end
end

script.on_event(defines.events.on_pre_player_mined_item, function(event)
  clear_drone_ammo(event.entity)
end)
script.on_event(defines.events.on_robot_pre_mined, function(event)
  clear_drone_ammo(event.entity)
end)
script.on_event(defines.events.on_entity_died, function(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  clear_drone_ammo(entity)

  if entity.force.name == "enemy" then
    local list = storage.crot.target[entity.surface.index]
    if list then list[entity.unit_number] = nil end
  end
end)

-- ============================================================
-- 攻击模式的目标来源：已探明的巢穴 / 炮台
-- ============================================================

script.on_event(defines.events.on_chunk_charted, function(event)
  local surface = game.get_surface(event.surface_index)
  if not surface then return end
  scan_enemy_targets(surface, event.area)
end)

-- ============================================================
-- 研究 -> 换装
-- ============================================================

script.on_event(defines.events.on_research_finished, function(event)
  Upgrade.on_research_finished(event)
end)

-- ============================================================
-- 巡逻到达
-- ============================================================

script.on_event(defines.events.on_spider_command_completed, function(event)
  AI.on_spider_command_completed(event)
end)

-- ============================================================
-- 每 tick：AI / 回血 / 换装 / 港口
-- 用 tick 取模而不是 on_nth_tick，玩家在游戏内改间隔后立刻生效
-- ============================================================

script.on_event(defines.events.on_tick, function()
  AI.update()
  Regen.tick()
  Deploy.tick()
  Upgrade.tick()
  DronePort.tick()

  -- SpidertronPatrols 的 dock 不允许停靠我方无人机（发现即强制离站）
  if game.tick % 20 == 0 then
    CompatSP.guard_docks()
  end
  -- 手持 SP 巡逻遥控器时，不让它把我们的无人机留在 remote selection 里
  CompatSP.guard_remote_selection()

  if game.tick % Runtime.ui_refresh_interval == 0 then
    DronePort.refresh_ui()
    DronePanel.refresh_ui()
  end
end)

-- ============================================================
-- GUI
-- ============================================================

script.on_event(defines.events.on_gui_opened, function(event)
  -- 无人机：关掉原版蜘蛛 GUI，打开只读面板
  if DronePanel.on_gui_opened(event) then return end
  -- 其它实体：港口面板（内部会判断是不是 crot-drone-port）
  if event.entity then DronePort.on_gui_opened(event) end
end)

script.on_event(defines.events.on_gui_click, function(event)
  if DronePort.on_gui_click(event) then return end
  if DronePanel.on_gui_click(event) then return end
  if UI.on_gui_click(event) then return end
  Commander.on_gui_click(event)
end)

script.on_event(defines.events.on_gui_closed, function(event)
  DronePanel.on_gui_closed(event)
  Commander.on_gui_closed(event)
  DronePort.on_gui_closed(event)
end)

-- ============================================================
-- 诊断命令
-- ============================================================

commands.add_command("crot-ui-selftest", "构建一次 CRO-TDC 的 UI 组件自检面板（图标/进度条/颜色）", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil
  if not (player and player.valid) then return end

  local ok, err = UI.selftest(player)
  if ok then
    player.print("[crot] UI selftest OK")
  else
    player.print("[crot] UI selftest FAILED: " .. tostring(err))
  end
end)

commands.add_command("crot-dump-config", "打印 CRO-TDC 当前生效的设置与派生常量", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil

  local lines = {}
  local function say(text) lines[#lines + 1] = text end

  say("=== CRO-TDC active settings ===")

  local global_names = {
    "crot-follower-coefficient", "crot-ai-update-interval", "crot-aggro-radius",
    "crot-leash-radius", "crot-dormant-timeout", "crot-regeneration-multiplier",
    "crot-base-defence-perimeter", "crot-attack-delay",
    "crot-attack-gather",
    "crot-port-deploy-interval", "crot-port-cap-limit-switch", "crot-global-deploy-budget",
    "crot-swap-batch-size", "crot-patrol-wait-seconds",
  }
  for _, name in ipairs(global_names) do
    local setting = settings.global[name]
    if setting then say(("%s = %s"):format(name, tostring(setting.value))) end
  end

  local diagnostics = CompatSP.diagnose()
  say(("SpidertronPatrols loaded=%s integration=%s still_allowed=%s")
    :format(tostring(diagnostics.sp_loaded), tostring(diagnostics.integration), tostring(diagnostics.still_allowed_by_sp)))

  if player and player.valid then
    local drones = 0
    for _, record in pairs(storage.crot.drone) do
      if record.player_index == player.index then drones = drones + 1 end
    end
    say(("drones=%d ports=%d pool=%d/%d"):format(
      drones,
      #storage.crot.port_list,
      Capacity.count(player.force.name, player.physical_surface_index),
      Capacity.limit(player.force)
    ))
  end

  for _, line in ipairs(lines) do
    if player and player.valid then player.print(line) else log(line) end
  end
end)
