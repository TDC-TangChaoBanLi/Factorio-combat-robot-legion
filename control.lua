--[[
  control.lua —— 阶段 1 只做三件事：
    1. 初始化 storage
    2. 执行与 SpidertronPatrols 的隔离（第三道闸）
    3. 注册 /crot-dump-config 诊断命令

  行为逻辑（四模式、数量池、换装、港口）在阶段 2-4 接入。
]]

local CompatSP = require("scripts/compat/spidertron-patrols")

local function setup_storage()
  storage.crot = storage.crot or {}
  storage.crot.capacity = storage.crot.capacity or {}   -- [force_name][surface_index] = deployed count
  storage.crot.groups = storage.crot.groups or {}
  storage.crot.patrol = storage.crot.patrol or {}
end

local function on_init()
  setup_storage()
  CompatSP.exclude_from_spidertron_patrols()
  local diag = CompatSP.diagnose()
  log(string.format("[crot] init ok (sp_loaded=%s, integration=%s, still_allowed_by_sp=%s)",
    tostring(diag.sp_loaded), tostring(diag.integration), tostring(diag.still_allowed_by_sp)))
end

local function on_load()
  -- 读档时不能访问 game，但可以安全地修正 SP 的全局白名单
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
-- 诊断命令
-- ============================================================
commands.add_command("crot-dump-config", "打印 CRO-TDC 当前生效的设置与派生常量", function(event)
  local player = event.player_index and game.get_player(event.player_index) or nil

  local lines = {}
  local function say(text)
    lines[#lines + 1] = text
  end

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

  local diag = CompatSP.diagnose()
  say(("SpidertronPatrols loaded=%s, integration=%s, still_allowed=%s")
    :format(tostring(diag.sp_loaded), tostring(diag.integration), tostring(diag.still_allowed_by_sp)))

  for _, line in ipairs(lines) do
    if player then
      player.print(line)
    else
      log(line)
    end
  end
end)
