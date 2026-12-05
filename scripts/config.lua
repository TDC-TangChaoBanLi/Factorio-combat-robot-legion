--[[
  运行时默认值与派生常量（唯一允许出现运行时数值字面量的地方）。
  玩家可调的项优先读 settings，读不到时才回落到这里。
]]

local C = {}

-- 组级 AI 间隔（tick）；对应 crot-ai-update-interval
C.ai_update_interval = 20

-- 数量池里"原版最大跟随数"的系数默认值；对应 crot-follower-coefficient
C.follower_coefficient = 1.0

-- 防御模式接敌 / 追击半径（格）；对应 crot-aggro-radius / crot-leash-radius
C.aggro_radius = 32
C.leash_radius = 48

-- 无敌人多久后休眠（tick）；对应 crot-dormant-timeout（秒 × 60）
C.dormant_timeout_ticks = 3600

-- 回血分桶：60 个桶，每 tick 处理 1 桶（1000 架 ≈ 17 次 health 读写/tick）
C.regen_buckets = 60

-- 每组建制（组级 AI 的粒度）
C.group_size = 50

-- 部署与换装节流
C.deploy_global_per_tick = 5
C.swap_per_tick = 20

-- 巡逻默认停留（tick）；对应 crot-patrol-wait-seconds
C.patrol_wait_ticks = 300

-- 巡逻模式"到达判定"的兜底轮询间隔（正常情况下靠 on_spider_command_completed 事件，不轮询）
C.patrol_watchdog_interval = 30

return C
