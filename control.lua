--[[
  control.lua —— 事件接线。

  模块分工：
    scripts/capacity.lua    数量池
    scripts/deploy.lua      胶囊投掷 -> 生成 / 注册 / 弹药 / 清理
    scripts/ai.lua          组级 AI 与四种模式
    scripts/commander.lua   指令器 GUI 与批量改模式
    scripts/upgrade.lua     mk2 / mk3 换装
    scripts/regen.lua       被动回血（分桶）
    scripts/drone_port.lua  无人机港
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

-- ============================================================
-- storage 初始化 / 迁移
-- ============================================================

local function setup_storage()
  storage.crot = storage.crot or {}
  local s = storage.crot

  s.drone = s.drone or {}             -- [unit_number] = record
  s.group = s.group or {}             -- ["owner|surface"] = group
  s.target = s.target or {}           -- [surface_index] = { [unit_number] = LuaEntity }
  s.commander = s.commander or {}     -- [player_index] = { position, pending }
  s.count = s.count or {}             -- [force_name][surface_index] = deployed count

  s.port = s.port or {}               -- [unit_number] = port
  s.port_list = s.port_list or {}     -- array of port unit numbers
  s.port_cursor = s.port_cursor or 0
  s.port_gui = s.port_gui or {}       -- [player_index] = port unit number

  s.swap_queue = s.swap_queue or {}   -- [force_name] = { target_mk, list, index }
end

local function on_init()
  setup_storage()
  CompatSP.exclude_from_spidertron_patrols()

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
end

script.on_init(on_init)
script.on_load(on_load)
script.on_configuration_changed(on_configuration_changed)

-- ============================================================
-- 部署 / 指令器
-- ============================================================

script.on_event(defines.events.on_player_used_capsule, function(event)
  if Commander.on_player_used_capsule(event, event.item) then return end
  Deploy.on_player_used_capsule(event)
end)

-- ============================================================
-- 无人机港：注册
-- ============================================================

local function on_built(event)
  local entity = event.entity or event.created_entity
  if entity and entity.valid and entity.name == require("prototypes/config/models").DRONE_PORT then
    DronePort.register(entity)
  end
end

script.on_event(defines.events.on_built_entity, on_built)
script.on_event(defines.events.on_robot_built_entity, on_built)
script.on_event(defines.events.script_raised_built, on_built)

-- ============================================================
-- 清理
-- ============================================================

script.on_event(defines.events.on_object_destroyed, function(event)
  if event.type ~= defines.target_type.entity then return end
  DronePort.unregister(event.useful_id)
  Deploy.unregister(event.useful_id)
end)

script.on_event(defines.events.on_entity_died, function(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end

  if entity.force.name == "enemy" then
    local list = storage.crot.target[entity.surface.index]
    if list then list[entity.unit_number] = nil end
  end
end)

-- ============================================================
-- 攻击模式的目标来源：已探明的巢穴 / 炮台
-- ============================================================

local TARGET_TYPES = { "unit-spawner", "turret", "segmented-unit", "spider-unit" }

script.on_event(defines.events.on_chunk_charted, function(event)
  local surface = game.get_surface(event.surface_index)
  if not surface then return end

  local list = storage.crot.target[event.surface_index]
  if not list then
    list = {}
    storage.crot.target[event.surface_index] = list
  end

  for _, entity in ipairs(surface.find_entities_filtered({
    area = event.area,
    force = "enemy",
    type = TARGET_TYPES,
  })) do
    list[entity.unit_number] = entity
  end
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
  Upgrade.tick()
  DronePort.tick()
end)

-- ============================================================
-- GUI
-- ============================================================

script.on_event(defines.events.on_gui_opened, function(event)
  DronePort.on_gui_opened(event)
end)

script.on_event(defines.events.on_gui_click, function(event)
  if DronePort.on_gui_click(event) then return end
  Commander.on_gui_click(event)
end)

script.on_event(defines.events.on_gui_closed, function(event)
  Commander.on_gui_closed(event)
  DronePort.on_gui_closed(event)
end)

-- ============================================================
-- 诊断命令
-- ============================================================

commands.add_command("crot-dump-config", "打印 CRO-TDC 当前生效的设置与派生常量", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil

  local lines = {}
  local function say(text) lines[#lines + 1] = text end

  say("=== CRO-TDC active settings ===")

  local global_names = {
    "crot-follower-coefficient", "crot-ai-update-interval", "crot-aggro-radius",
    "crot-leash-radius", "crot-dormant-timeout", "crot-regeneration-multiplier",
    "crot-auto-return-health", "crot-base-defence-perimeter", "crot-attack-delay",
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
