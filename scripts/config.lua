--[[
  运行时默认值与派生常量（唯一允许出现运行时数值字面量的地方）。
  玩家可调的项优先读 settings，读不到时才回落到这里。
]]

local C = {}

-- 组级 AI 间隔（tick）；对应 crot-ai-update-interval
C.ai_update_interval = 20

-- 防御模式防御半径（格）；对应 crot-aggro-radius
C.aggro_radius = 32

C.attack_radius = 120   -- 攻击模式最大交战距离（格）：范围外不再远征
C.orbit_radius = 12     -- 接敌后保持的目标距离（格）：必须小于最短枪射程（mg/laser = 15），否则打不到
C.orbit_approach_margin = 4  -- 距目标小于 orbit_radius + 该值后开始盘旋（格）
C.attack_gather = 5     -- 集结满几架才出击（兜底；优先读设置 crot-attack-gather）
C.attack_gather_radius = 10   -- 距集结点多近算"到位"（格）
C.attack_gather_timeout = 600 -- 集结等待上限（tick）兜底；优先读设置 crot-attack-delay（秒 × 60）

-- ============================================================
-- 攻击 sortie / 扫描预算（1000 架规模的关键节流）
-- ============================================================
C.attack_max_targets = 96     -- 每次攻击命令最多标记的建筑数
C.attack_scan_limit = 256     -- 区域扫描最多取回多少候选（再按距离截断）
C.zone_scan_ttl = 20          -- 共享区域扫描缓存有效期（tick）
C.zone_scan_limit = 40        -- 区域扫描最多返回的敌人
C.zone_scan_budget = 4        -- 每个 AI 轮最多实际执行几次区域扫描（多 anchor 公平性）
C.threat_scan_budget = 32     -- 每个 AI 轮最多执行几次局部威胁扫描
C.threat_scan_ticks = 60      -- 同一架无人机两次局部扫描的最小间隔（tick）
C.threat_scan_limit = 8       -- 局部威胁扫描最多返回的敌人
C.disengage_ticks = 60        -- 最后一个敌人消失后仍视为交战的时长（tick）

-- ============================================================
-- 战斗走位（所有模式叠加在基础目标上）
-- ============================================================
C.combat_retarget_distance = 5.0 -- 战斗/走位时目标位移阈值（格）
-- 交战盘旋采用"航点到达后再选下一段"的状态机：
--   * 每段只沿当前方向前进 60°~83°，至少约 12 格，不在原地随机换点；
--   * 距上一航点 3 格内才算到达，目标移动时整体平移轨道；
--   * 超时兜底：长时间无法到达/被障碍挡住时才放弃该段；正常情况不会触发。
C.combat_waypoint_arrive_radius = 3.0 -- 到达上一预设航点的判定半径（格）
C.combat_leg_timeout_ticks = 600     -- 单段航点最长等待（tick，10 秒），仅防不可达卡死
C.combat_reverse_unstick_legs = 2    -- 连续几段超时后允许强制换向脱困
C.orbit_arc_min = 1.05              -- 每段盘旋弧长下限（弧度，约 60°）
C.orbit_arc_max = 1.45              -- 每段盘旋弧长上限（弧度，约 83°）
C.orbit_direction_min_ticks = 900   -- 反转方向前至少保持同向的时间（tick，15 秒）
C.orbit_direction_min_legs = 4      -- 反转方向前至少完成的弧段数
C.orbit_reverse_chance = 0.2        -- 满足保持条件后，每个新弧段允许反转的概率

-- 跟随编队：每架绕玩家的环形偏移半径范围（格）
C.follow_formation_min = 3
C.follow_formation_max = 6

-- 卡住自愈（引擎蜘蛛的起步推力与 vehicle_speed_modifier 成正比：
-- 防御者 0.70 在密集堆叠/被挤住时会完全推不动，sentry 0.85 就正常）。
-- 有目的地却连续这么多 tick 没有位移，就临时摘掉速度贴纸用基础推力脱困；
-- Speed.ensure 会在维护分桶里（≤60 tick）补回本机型贴纸。
C.unstick_ticks = 90           -- 判定卡住所需的“无位移”时长（tick）
C.unstick_epsilon = 0.2        -- 每次检查的位移阈值（格）：小于该值视为没动
C.unstick_min_distance = 2     -- 距目的地小于该值不算卡住（正常停靠）
C.unstick_cooldown = 180       -- 首次脱困后的冷却（tick），连续失败时翻倍
C.unstick_cooldown_max = 3600  -- 连续失败时的冷却上限（tick）

-- 指令器批量命令的阵列间距（格）：中心到相邻槽位的距离。
-- 取大于最大机型（歼灭者 2.0 格）的碰撞箱，保证展开后不会互相推挤。
C.formation_spacing = 2.5

-- ============================================================
-- 标记渲染上限
-- ============================================================
C.max_zone_markers = 64          -- 防御范围圆上限
C.marker_target_limit = 128      -- 攻击目标标记上限
C.marker_target_radius = 1.6     -- 目标标记圆半径（格）
C.port_sortie_refresh_ticks = 600 -- 港口攻击 sortie 耗尽后重新标记的最小间隔（tick）

-- ============================================================
-- 移动 / 待命
-- ============================================================
C.move_arrive_radius = 3         -- 移动到位判定（格）
C.return_arrive_radius = 3       -- 返回 anchor 的到位判定（格）

-- ============================================================
-- 弹药清扫
-- ============================================================
C.ammo_sweep_delay = 2         -- 死亡点第一次补扫延迟（tick）
C.ammo_sweep_repeat = 3        -- 死亡点重复清扫间隔（tick）
C.ammo_sweep_tasks = 2         -- 每 tick 最多处理的任务数
C.ammo_sweep_radius = 8        -- 死亡点周围清扫半径（格）
C.ammo_sweep_ttl = 10          -- 死亡点重复清扫时长（tick）
C.ammo_sweep_queue_limit = 64  -- 待清扫队列上限
C.player_ammo_sweep_interval = 300 -- 玩家库存扫描间隔（tick）
C.port_ammo_sweep_interval = 300   -- 港口库存扫描间隔（tick）

-- 港口库存过滤：空槽在三种胶囊之间轮转的间隔（tick）
C.port_filter_rotate_ticks = 30

-- 无人机港：部署/召回半径兜底（优先读 crot-port-deploy-radius）
C.port_radius_default = 16

-- 指令器召回半径兜底（优先读 crot-commander-recall-radius）
C.commander_recall_radius = 30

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

-- 部署与换装节流兜底（对应 crot-swap-batch-size；港口部署间隔在主循环里按设置读取）
C.swap_per_tick = 20

-- 巡逻默认停留（tick）；对应 crot-patrol-wait-seconds
C.patrol_wait_ticks = 300

-- 巡逻模式"到达判定"的兜底轮询间隔（正常情况下靠 on_spider_command_completed 事件，不轮询）
C.patrol_watchdog_interval = 30

return C
