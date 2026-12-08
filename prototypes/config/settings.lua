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
-- 默认值就是 default_value；运行时兜底/派生常量在 scripts/config.lua，
-- 生命/伤害/部署数量等平衡数值在 prototypes/config/balance.lua。
-- ============================================================

-- 难度档位：1 原版平衡 / 2 强化 / 3 高难度；检测到 rampant 时默认 3。
S[#S + 1] = {
  type = "string-setting",
  name = "crot-difficulty-tier",
  setting_type = "startup",
  default_value = (type(mods) == "table" and (mods["rampant"] or mods["rampant-fixed"])) and "3" or "1",
  allowed_values = { "1", "2", "3" },
  order = "a1",
}
-- 在难度档位之外再乘生命；默认 1.0（0.1~10）。
S[#S + 1] = {
  type = "double-setting",
  name = "crot-hp-multiplier",
  setting_type = "startup",
  default_value = 1.0,
  minimum_value = 0.1,
  maximum_value = 10.0,
  order = "a2",
}
-- 在难度档位之外再乘 gun/beam 伤害；默认 1.0（0.1~10）。
S[#S + 1] = {
  type = "double-setting",
  name = "crot-damage-multiplier",
  setting_type = "startup",
  default_value = 1.0,
  minimum_value = 0.1,
  maximum_value = 10.0,
  order = "a3",
}
-- 所有原生抗性统一加减的百分点；默认 0（-50~50）。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-resistance-offset",
  setting_type = "startup",
  default_value = 0,
  minimum_value = -50,
  maximum_value = 50,
  order = "a4",
}
-- 抗性上限（%）；默认 95，防止叠加到 100% 免疫。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-resistance-cap",
  setting_type = "startup",
  default_value = 95,
  minimum_value = 50,
  maximum_value = 100,
  order = "a5",
}
-- 最大部署数量的最终倍率；默认 1.0（0.25~10）。
S[#S + 1] = {
  type = "double-setting",
  name = "crot-capacity-multiplier",
  setting_type = "startup",
  default_value = 1.0,
  minimum_value = 0.25,
  maximum_value = 10.0,
  order = "a7",
}
-- 无人机是否互相碰撞；默认开。关闭后机体会重叠，但不会影响 AI 阵列目标。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-drone-collision",
  setting_type = "startup",
  default_value = true,
  order = "b2",
}
-- 启动时把最终平衡数值写到日志；默认关。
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
-- AI 更新间隔（tick）；默认 20。越小越灵敏，CPU 开销越高。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-ai-update-interval",
  setting_type = "runtime-global",
  default_value = 20,
  minimum_value = 5,
  maximum_value = 120,
  order = "a2",
}
-- 防御范围半径（格）；默认 48。防御圆/防御扫描/回防判定都用它。
S[#S + 1] = {
  type = "double-setting",
  name = "crot-aggro-radius",
  setting_type = "runtime-global",
  default_value = 48,
  minimum_value = 16,
  maximum_value = 64,
  order = "a3",
}
-- 无敌人后多久进入休眠（秒）；默认 60。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-dormant-timeout",
  setting_type = "runtime-global",
  default_value = 60,
  minimum_value = 0,
  maximum_value = 600,
  order = "a5",
}
-- 回血倍率；默认 1.0。按“最大生命 × 机型百分比 × 本值”结算。
S[#S + 1] = {
  type = "double-setting",
  name = "crot-regeneration-multiplier",
  setting_type = "runtime-global",
  default_value = 1.0,
  minimum_value = 0.0,
  maximum_value = 5.0,
  order = "a6",
}
-- 攻击集结等待上限（秒）；默认 30。到点即使未凑够数量也出击。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-attack-delay",
  setting_type = "runtime-global",
  default_value = 30,
  minimum_value = 1,
  maximum_value = 120,
  order = "b2",
}
-- 攻击集结数量；默认 5。至少这么多架到达集结点才提前出击。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-attack-gather",
  setting_type = "runtime-global",
  default_value = 5,
  minimum_value = 1,
  maximum_value = 50,
  order = "b3",
}
-- 攻击标记/最大交战半径（格）；默认 128。右键攻击点周围这个半径内扫描建筑。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-attack-radius",
  setting_type = "runtime-global",
  default_value = 128,
  minimum_value = 16,
  maximum_value = 512,
  order = "b4",
}
-- 港口部署半径（格）；默认 24。部署随机落点与"召回无人机"都用它。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-port-deploy-radius",
  setting_type = "runtime-global",
  default_value = 24,
  minimum_value = 4,
  maximum_value = 48,
  order = "c0",
}
-- 港口部署间隔（tick）；默认 120（2 秒），最小 30。越大部署越慢。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-port-deploy-interval",
  setting_type = "runtime-global",
  default_value = 120,
  minimum_value = 30,
  maximum_value = 1200,
  order = "c1",
}
-- 港口是否按“每港独立上限”而不是全局池；默认关（共享最大部署数量）。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-port-cap-limit-switch",
  setting_type = "runtime-global",
  default_value = false,
  order = "c2",
}
-- 全局每轮最多部署数；默认 5。多港口时限制瞬时部署峰值。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-global-deploy-budget",
  setting_type = "runtime-global",
  default_value = 5,
  minimum_value = 1,
  maximum_value = 60,
  order = "c3",
}
-- 每 tick 最多换装多少架；默认 20。1000 架约 50 tick 完成。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-swap-batch-size",
  setting_type = "runtime-global",
  default_value = 20,
  minimum_value = 1,
  maximum_value = 200,
  order = "c4",
}
-- 巡逻航点停留时间（秒）；默认 5。到点后等待这么久再飞下一个。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-patrol-wait-seconds",
  setting_type = "runtime-global",
  default_value = 5,
  minimum_value = 0,
  maximum_value = 60,
  order = "d1",
}
-- 防御模式排除清单（实体名，逗号分隔）；默认排除港口/炮塔/墙/门/原版蜘蛛。 --! 这是啥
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
-- 历史遗留的跟随间距；当前 AI 使用 scripts/config.lua 的 follow_formation_min/max。  --! 还有用吗？
S[#S + 1] = {
  type = "double-setting",
  name = "crot-defender-distance",
  setting_type = "runtime-per-user",
  default_value = 0,
  minimum_value = 0,
  maximum_value = 100,
  order = "a2",
}
-- 新部署无人机的默认模式；默认 follow。跟随名额满时自动改 defend。
S[#S + 1] = {
  type = "string-setting",
  name = "crot-default-drone-mode",
  setting_type = "runtime-per-user",
  default_value = "follow",
  allowed_values = { "follow", "defend", "attack", "patrol" },
  order = "a3",
}
-- 地图上是否绘制模式图标；默认开。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-mode-icons",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "a5",
}
-- 指令器召回是否需要二次确认；默认开。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-confirm-commander-mode-change",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "a6",
}
-- 指令器"召回"只收回玩家这个半径内的无人机（格）；默认 30。
S[#S + 1] = {
  type = "int-setting",
  name = "crot-commander-recall-radius",
  setting_type = "runtime-per-user",
  default_value = 16,
  minimum_value = 4,
  maximum_value = 48,
  order = "a7",
}
-- 是否绘制防御范围圆；默认开。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-defense-range",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "b1",
}
-- 是否绘制共享巡逻航线和航点序号；默认开。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-patrol-routes",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "b2",
}
-- 是否绘制攻击目标标记/当前目标；默认开。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-show-attack-markers",
  setting_type = "runtime-per-user",
  default_value = true,
  order = "b3",
}
-- 以上三类覆盖层是否仅在光标持有指令器时显示；默认关。
S[#S + 1] = {
  type = "bool-setting",
  name = "crot-overlays-only-with-commander",
  setting_type = "runtime-per-user",
  default_value = false,
  order = "b4",
}

return S
