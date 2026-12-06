--[[
  作用：全部模组设置项定义（启动 / 全局运行 / 每用户运行）
  生效阶段：data（设置项本身修改后需重启；其中 runtime 类的"值"可在游戏内改）
  关联设置：见各项注释；被读取的位置见 docs 第 13.4 节
  修改说明：只想改"默认值"就改 default_value；改范围就改 minimum_value / maximum_value。
            真正的数值计算在 prototypes/config/apply.lua 与各 scripts 模块里。
]]

local S = {}

-- ============================================================
-- 启动设置（改完必须重启游戏；影响原型，无法在运行中生效）
-- ============================================================
S[#S + 1] = {
  type = "string-setting",
  name = "crot-difficulty-tier",
  setting_type = "startup",
  default_value = (type(mods) == "table" and (mods["rampant"] or mods["rampant-fixed"])) and "3" or "1",
  allowed_values = { "1", "2", "3" },
  order = "a1",
}
S[#S + 1] = {
  type = "double-setting",
  name = "crot-hp-multiplier",
  setting_type = "startup",
  default_value = 1.0,
  minimum_value = 0.1,
  maximum_value = 10.0,
  order = "a2",
}
S[#S + 1] = {
  type = "double-setting",
  name = "crot-damage-multiplier",
  setting_type = "startup",
  default_value = 1.0,
  minimum_value = 0.1,
  maximum_value = 10.0,
  order = "a3",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-resistance-offset",
  setting_type = "startup",
  default_value = 0,
  minimum_value = -50,
  maximum_value = 50,
  order = "a4",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-resistance-cap",
  setting_type = "startup",
  default_value = 95,
  minimum_value = 50,
  maximum_value = 100,
  order = "a5",
}
S[#S + 1] = {
  type = "double-setting",
  name = "crot-capacity-multiplier",
  setting_type = "startup",
  default_value = 1.0,
  minimum_value = 0.25,
  maximum_value = 10.0,
  order = "a7",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-drone-collision",
  setting_type = "startup",
  default_value = true,
  order = "b2",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-debug-print-balance",
  setting_type = "startup",
  default_value = false,
  order = "c1",
}

-- ============================================================
-- 全局运行设置（游戏内可改，存档内生效，仅影响脚本行为）
-- ============================================================
S[#S + 1] = {
  type = "int-setting",
  name = "crot-ai-update-interval",
  setting_type = "runtime-global",
  default_value = 20,
  minimum_value = 5,
  maximum_value = 120,
  order = "a2",
}
S[#S + 1] = {
  type = "double-setting",
  name = "crot-aggro-radius",
  setting_type = "runtime-global",
  default_value = 128,
  minimum_value = 8,
  maximum_value = 200,
  order = "a3",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-dormant-timeout",
  setting_type = "runtime-global",
  default_value = 60,
  minimum_value = 0,
  maximum_value = 600,
  order = "a5",
}
S[#S + 1] = {
  type = "double-setting",
  name = "crot-regeneration-multiplier",
  setting_type = "runtime-global",
  default_value = 1.0,
  minimum_value = 0.0,
  maximum_value = 5.0,
  order = "a6",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-attack-delay",
  setting_type = "runtime-global",
  default_value = 10,
  minimum_value = 1,
  maximum_value = 60,
  order = "b2",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-attack-gather",
  setting_type = "runtime-global",
  default_value = 5,
  minimum_value = 1,
  maximum_value = 50,
  order = "b3",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-attack-radius",
  setting_type = "runtime-global",
  default_value = 120,
  minimum_value = 16,
  maximum_value = 512,
  order = "b4",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-port-deploy-interval",
  setting_type = "runtime-global",
  default_value = 30,
  minimum_value = 5,
  maximum_value = 600,
  order = "c1",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-port-cap-limit-switch",
  setting_type = "runtime-global",
  default_value = false,
  order = "c2",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-global-deploy-budget",
  setting_type = "runtime-global",
  default_value = 5,
  minimum_value = 1,
  maximum_value = 60,
  order = "c3",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-swap-batch-size",
  setting_type = "runtime-global",
  default_value = 20,
  minimum_value = 1,
  maximum_value = 200,
  order = "c4",
}
S[#S + 1] = {
  type = "int-setting",
  name = "crot-patrol-wait-seconds",
  setting_type = "runtime-global",
  default_value = 5,
  minimum_value = 0,
  maximum_value = 60,
  order = "d1",
}
S[#S + 1] = {
  type = "string-setting",
  name = "crot-defence-exclude-list",
  setting_type = "runtime-global",
  default_value = "crot-drone-port,crot-drone-commander,gun-turret,laser-turret,stone-wall,gate,spidertron",
  allow_blank = true,
  order = "e1",
}

-- ============================================================
-- 每用户运行设置（每个玩家各自一份）
-- ============================================================
S[#S + 1] = {
  type = "double-setting",
  name = "crot-defender-distance",
  setting_type = "runtime-per-user",
  default_value = 0,
  minimum_value = 0,
  maximum_value = 100,
  order = "a2",
}
S[#S + 1] = {
  type = "string-setting",
  name = "crot-default-drone-mode",
  setting_type = "runtime-per-user",
  default_value = "follow",
  allowed_values = { "follow", "defend", "attack", "patrol" },
  order = "a3",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-mode-icons",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "a5",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-confirm-commander-mode-change",
  setting_type = "runtime-per-user",
  default_value = false,
  order = "a6",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-defense-range",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "b1",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-patrol-routes",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "b2",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-attack-markers",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "b3",
}
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-overlays-only-with-commander",
  setting_type = "runtime-per-user",
  default_value = false,
  order = "b4",
}

return S
