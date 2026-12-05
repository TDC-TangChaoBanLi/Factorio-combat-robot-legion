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

C.attack_radius = 120   -- 攻击模式最大交战距离（格）：范围外不再远征
C.orbit_radius = 12     -- 接敌后保持的目标距离（格）：必须小于最短枪射程（mg/laser = 15），否则打不到
C.orbit_tangent_step = 0.45  -- 盘旋时每个 AI 轮次沿圆周前进的角度（弧度）：0.45 ≈ 26°
C.orbit_arrive_radius = 2    -- 距上一个盘旋航点多近算"到达"，到达后下发下一个航点（格）
C.orbit_approach_margin = 4  -- 距目标小于 orbit_radius + 该值后开始盘旋（格）
C.attack_gather = 5     -- 集结满几架才出击（兜底；优先读设置 crot-attack-gather）
C.attack_gather_radius = 10   -- 距集结点多近算"到位"（格）
C.attack_gather_timeout = 600 -- 集结等待上限（tick）兜底；优先读设置 crot-attack-delay（秒 × 60）

-- 无人机港：半径默认值与 GUI 步进
C.port_radius_default = 20
C.port_radius_min = 5
C.port_radius_max = 100
C.port_radius_step = 5

-- 港口"攻击集结数量"覆盖值的范围（与 crot-attack-gather 设置一致）
C.attack_gather_min = 1
C.attack_gather_max = 50

-- 打开的 UI 面板刷新间隔（tick）
C.ui_refresh_interval = 30

-- 每 tick 自检（原版 GUI 关闭 / 涂装）分桶数：每 tick 处理 1/60 的无人机（≈17 架 @1000）
C.maintenance_buckets = 60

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
