--[[
  作用：本 mod 的全部数值（生命 / 抗性 / 武器 / 回血 / 数量池 / 难度 / AI 阈值）
  生效阶段：data（修改后必须重启游戏）
  关联设置：crot-difficulty-tier / crot-hp-multiplier / crot-damage-multiplier /
            crot-resistance-offset / crot-resistance-cap / crot-capacity-multiplier
  修改说明：只改本文件的数字；其它文件不得出现数值字面量
]]

local B = {}

--[[ ===== 生命 =====
     未乘难度档，已含 mk 成长（相对 mk1 基准 ×2 / ×4）
     最终值 = 本表 × difficulty[tier].hp × startup crot-hp-multiplier
     取整：四舍五入，最小 1 ]]
B.health = {
  defender  = { mk1 =   80, mk2 =  160, mk3 =  320 },
  sentry    = { mk1 =  180, mk2 =  360, mk3 =  720 },
  destroyer = { mk1 =  300, mk2 =  600, mk3 = 1200 },
}

--[[ ===== 原生抗性 =====
     纯百分比（0~100），不要写 decrease —— 见 docs 第 4 章：只设 percent 时
     伤害公式退化为 D × (1 - P)，与"按比例回血"完全等价，且没有受击事件开销。
     三种机型共用同一套 mk 抗性；机型差异体现在生命 / 武器 / 回血。
     未在此列出的伤害类型（含其它模组新增的）使用下面的兜底值。 ]]
B.resistances = {
  mk1 = { physical = 25, impact = 60, explosion = 25, fire = 80, acid = 75, laser = 50, electric = 50, poison = 30 },
  mk2 = { physical = 35, impact = 70, explosion = 35, fire = 85, acid = 80, laser = 60, electric = 60, poison = 40 },
  mk3 = { physical = 45, impact = 80, explosion = 45, fire = 90, acid = 85, laser = 70, electric = 70, poison = 50 },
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
  mg    = { kind = "projectile", damage =  8, damage_type = "physical", cooldown = 20, range = 15, ammo_category = "bullet" },
  laser = { kind = "beam",       damage = 12, damage_type = "laser",    cooldown = 20, range = 15, ammo_category = "laser"  },
  arc   = { kind = "beam",       damage = 30, damage_type = "electric", cooldown = 20, range = 20, ammo_category = "electric" },
}

-- mk 伤害倍率（乘在基准伤害上，四舍五入，最小 1）
B.mk_damage_multiplier = { mk1 = 1.0, mk2 = 1.5, mk3 = 2.25 }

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
  [2] = { hp = 1.5, dmg = 2.0 },
  [3] = { hp = 2.5, dmg = 3.5 },
}

--[[ ===== 数量池 =====
     不再单独开 crot-capacity-* 科技：直接读取原版 follower-robot-count 科技。
     最终值 = floor((base + 已研究档位加成 + 无限档等级 × 每级加成) × crot-capacity-multiplier)
     原版 1..4 档各给一次加成；第 5 档（无限）每级给 follower_infinite_step。
     1000 架目标在 follower-robot-count-4 达成，2000 架在无限 1 级达成。 ]]
B.capacity = {
  base = 20,
  follower = { 55, 125, 300, 500 }, -- follower-robot-count-1..4 的额外数量
  follower_infinite_step = 1000,    -- follower-robot-count-5 每级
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
