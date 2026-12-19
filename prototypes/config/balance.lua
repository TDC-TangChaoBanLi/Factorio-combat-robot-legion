--[[
  作用：本 mod 的全部数值（生命 / 抗性 / 武器 / 回血 / 最大部署数量 / 难度 / AI 阈值）
  生效阶段：data（修改后必须重启游戏）
  关联设置：crot-difficulty-tier / crot-hp-multiplier / crot-damage-multiplier /
            crot-resistance-offset / crot-resistance-cap / crot-capacity-multiplier
  修改说明：只改本文件的数字；其它文件不得出现数值字面量
]]

local B = {}

--[[ ===== 生命 =====
     显式写出每个 mk 的值（mk2 = mk1 ×1.5，mk3 = mk1 ×2.5），与 docs/数值对照 1.1 一致。
     最终值 = 本表 × difficulty[tier].hp × startup crot-hp-multiplier
     取整：四舍五入，最小 1 ]]
B.health = {
  defender  = { mk1 =  40, mk2 =  60, mk3 = 100 },
  sentry    = { mk1 =  80, mk2 = 120, mk3 = 200 },
  destroyer = { mk1 = 120, mk2 = 180, mk3 = 300 },
}

--[[ ===== 原生抗性 =====
     纯百分比（0~100），不要写 decrease —— 见 docs 第 4 章：只设 percent 时
     伤害公式退化为 D × (1 - P)，与"按比例回血"完全等价，且没有受击事件开销。
     三种机型共用同一套 mk 抗性；机型差异体现在生命 / 武器 / 回血。
     未在此列出的伤害类型（含其它模组新增的）使用下面的兜底值。 ]]
B.resistances = {
  mk1 = { physical = 25, impact = 100, explosion = 25, fire = 45, acid = 35, laser = 55, electric = 55, poison = 80 },
  mk2 = { physical = 35, impact = 100, explosion = 35, fire = 55, acid = 45, laser = 65, electric = 65, poison = 85 },
  mk3 = { physical = 50, impact = 100, explosion = 45, fire = 70, acid = 60, laser = 80, electric = 80, poison = 90 },
}

-- 未列出伤害类型的兜底抗性（0 = 无抗性）
B.unlisted_damage_resistance = 0

--[[ ===== 武器基准（mk1 数值）=====
     原版 gun + 隐藏弹药：引擎负责索敌/开火/弹道，弹药不消耗。
     每把武器一种隐藏弹药（mg/laser/arc），每个 mk 一份（9 个隐藏 ammo），
     伤害写在弹药/光束里；gun 只负责 ammo_category / 射程 / 冷却。
     kind = "projectile"：弹药 action 为 instant 伤害 + 枪口/命中特效
     kind = "beam"      ：弹药 action 为 beam 交付（伤害在 beam 原型里）
     cooldown 单位 tick；range 单位格 ]]
B.guns = {
  mg    = { kind = "projectile", damage =  4, damage_type = "physical", cooldown = 20, range = 15, ammo_category = "bullet" },
  laser = { kind = "beam",       damage =  8, damage_type = "laser",    cooldown = 30, range = 15, ammo_category = "laser"  },
  arc   = { kind = "beam",       damage = 12, damage_type = "electric", cooldown = 40, range = 20, ammo_category = "electric" },
}

-- mk 伤害倍率（乘在基准伤害上，四舍五入，最小 1）：mk2 = ×1.5，mk3 = ×2.5
B.mk_damage_multiplier = { mk1 = 1.0, mk2 = 1.5, mk3 = 2.5 }

-- 机型 → 武器组合（决定挂几把枪；同时开火）
B.model_guns = {
  defender  = { "mg" },
  sentry    = { "mg", "laser" },
  destroyer = { "mg", "laser", "arc" },
}

--[[ ===== 回血 =====
     每秒回复"最大生命"的百分比；运行时再乘 crot-regeneration-multiplier
     0 = 该机型不回血 ]]
B.regen_percent_per_second = {
  defender  = 0.1,
  sentry    = 0.5,
  destroyer = 1.0,
}

--[[ ===== 难度档 =====
     由 startup crot-difficulty-tier 选择；抗性不随档位缩放（避免复利） ]]
B.difficulty = {
  [1] = { hp = 1.0, dmg = 1.0 },
  [2] = { hp = 1.5, dmg = 1.5 },
  [3] = { hp = 2.0, dmg = 2.0 },
}

--[[ ===== 最大无人机部署数量 =====
     这是独立于 follow 名额的"可部署上限"。
     最终值 = floor(((defender 已研究 ? base : 0) + Σ follower-robot-count-1..4
                        + follower-robot-count-5 等级 × 每级) × crot-capacity-multiplier)
     base 由原版 defender 科技提供（和原版该科技提高最大跟随名额一样，不再白送）。
     累计：defender 15 → 1 级 40 → 2 级 70 → 3 级 120 → 4 级 200 → 5 级起每级再 +100。 ]]
B.deploy = {
  base = 15,                    -- 原版 defender 科技：基础部署数量
  follower = { 25, 30, 50, 80 }, -- follower-robot-count-1..4 的额外部署数
  follower_infinite_step = 100,   -- follower-robot-count-5 每级
}

--[[ ===== 移动速度（三机型统一）=====
     2.1 实测：spider-leg 的 initial_movement_speed / movement_acceleration
     只影响腿的落脚动画；机体速度由引擎硬编码的动量模型决定
     （推力 0.007/tick、阻尼 0.97/tick，上限 ≈0.233 格/tick）。
     速度统一用隐藏贴纸的 vehicle_speed_modifier（直接缩放载具速度；
     不用装备网格，避免隐藏装备被蓝图复制、卡住蓝图施工）：
     三机型均为 1.00，即与歼灭者原速完全一致。较低 modifier 会让引擎蜘蛛
     的起步推力不足（在同伴密集时容易原地不动），因此不再按机型降速，
     卡住问题由走位与脱困逻辑解决，不再拿速度当平衡旋钮。
     最终值由 tools/test-speed.ps1 实测验证（需重启游戏）。 ]]
B.speed_modifier = {
  defender  = 1.00,
  sentry    = 1.00,
  destroyer = 1.00,
}

--[[ ===== AI / 行为阈值 =====
     这里的只是"默认值"；对玩家可调的项，脚本优先读 runtime setting ]]
B.retarget_distance     = 8      -- 目标位移超过该值才重发寻路（格）
B.follow_break_distance = 200    -- 跟随模式距离玩家超过该值时转防御（格，不再瞬移）
-- 攻击集结：数量走设置 crot-attack-gather、超时走 crot-attack-delay，
-- 两者都由运行时读取，兜底值见 scripts/config.lua（本文件只管 data 阶段数值）。
B.patrol_max_waypoints  = 16     -- 单机最大航点数

--[[ ===== 机体姿态（纯视觉）=====
     原版蜘蛛的躯干靠"弹簧腿"模拟晃动。torso_bob_speed 越大，移动时晃得越明显；
     torso_rotation_speed 是躯干转向速度（0.05 会显得很僵）。
     这两个值不影响伤害/射程，只影响观感。机型越轻越灵活。 ]]
B.torso_bob_speed = { defender = 0.5, sentry = 0.45, destroyer = 0.4 }
B.torso_rotation_speed = { defender = 0.6, sentry = 0.5, destroyer = 0.4 }

return B
