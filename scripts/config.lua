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
-- 接敌后保持的间距（格）：必须小于最短枪射程（mg/laser = 15），否则打不到。
-- 每个机型会再按武器最大射程减去 orbit_range_margin 封顶，避免以后改枪的射程后失效。
C.orbit_radius = 13.2             -- 环上基准距离；按 unit_number 错开 orbit_radius_spread
C.orbit_radius_spread = 0.20      -- 每档增加的半径：13.2 / 13.4 / 13.6 / 13.8；给射程/惯性留足余量
C.orbit_radius_levels = 4         -- 半径档数（避免同环重叠）
C.orbit_range_margin = 0.6        -- 最远环半径与武器最大射程之间至少留的余量
C.orbit_approach_margin = 2.5     -- 比期望半径远超过该值时全力接近，进入过渡带后切向分量渐增
C.orbit_retreat_margin = 0.65     -- 比期望半径近该值以内为正常误差；更深则进入向外规避
C.orbit_approach_tangent_drop = 1.0 -- 远距离接近时保留的切向分量 = 1 - 该值；1.0 表示先径向入环，再渐入切向
C.orbit_retreat_base = 0.25       -- 环内刚开始向外修正的基础径向力度
C.orbit_retreat_gain = 1.35       -- 侵入越深，额外向外力度；两项在 retreat_margin 处达到 1.6
C.orbit_retreat_tangent_drop = 0.6 -- 规避时减少切向权重（1 -> 0.4），优先拉开距离
C.orbit_avoid_margin = 2.0        -- 其它敌人的排斥距离 = 本机期望半径 + 该余量
C.orbit_avoid_gain = 1.5          -- 其它敌人排斥权重（越近越强，二次增长）
C.orbit_leash_return_gain = 1.5   -- 已经越出交战圆时的额外回拉增益
C.orbit_leash_push_gain = 1.0     -- 前视点将越界时抵消向外分量的比例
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
-- 战斗走位（防御/攻击/巡逻交战态；跟随与行军仍以编队点/命令点为先）
-- ============================================================
C.combat_retarget_distance = 2.0  -- 战斗目标点位移超过该值就更新（格）
C.combat_step = 6.0               -- 应急规避时每轮重新瞄准的前视距离（格）
C.combat_focus_hysteresis = 1.0   -- 新敌人要比当前目标近这么多格才切换主目标，避免在等距处抖动
C.combat_neighborhood_radius = 40 -- 攻击模式以当前 sortie 目标为中心共享扫描的邻近威胁半径（格）
C.orbit_arc_min = 0.45            -- 正常环绕的弧段下限（弧度，约 26°）；纯数学计算，不逐帧改目标
C.orbit_arc_max = 0.80            -- 正常环绕的弧段上限（约 46°）；弦切内缩很小，且仍能保持巡航速度
C.orbit_path_buffer = 1.2         -- 弧段上到任一敌人的最小允许间距 = 本机半径 - 该值
C.orbit_leash_margin = 2.0        -- 航点会被边界截断时，截断位置离交战圆边界的余量（惯性约滑出2格）
C.orbit_leash_ring_clearance = 1.5 -- 正常环上航点天然离交战圆边界至少这么多格时无需截断；更近的才夹到截断边界
C.orbit_arc_arrive_radius = 1.2   -- 到达当前固定航点的判定半径（格）
C.orbit_target_shift = 1.0        -- 主目标移动超过该值就重选弧段（格），静止目标完全不重算
C.orbit_leg_timeout_ticks = 300   -- 单个弧段最长执行时间（tick），防被同伴挤住时长时间卡在同一航点
C.orbit_panic_margin = 2.5        -- 到敌人的实际距离 < 半径 - 该值 才紧急规避；正常弧段/减速误差不触发
C.orbit_evade_resume = 0.4        -- 规避后距离恢复到 半径 - 该值 才重新环绕，形成滞回避免来回切相位
-- 说明：正常 orbit 用固定小弧段航点，只在到达/超时/目标移动/前向被堵时换点；
-- approach 也飞向固定停靠点。只有走到过近或所有候选弧段都不安全的 evade 才每轮用
-- combat_steering.steer 的短前视势场（径向 + 邻敌排斥 + 交战圈投影），不单独寻路。

-- 跟随编队：每架绕玩家的环形偏移半径范围（格）
C.follow_formation_min = 3
C.follow_formation_max = 6

-- 几何脱困：速度已统一为 1.00，不再摘速度贴纸。
-- 有目的地却连续 unstick_ticks 没有位移时，向目的地法向一侧短暂侧移；
-- 连续失败轮换转向并退避，结束后由模式 AI 重新下发当前目标。
C.unstick_ticks = 90           -- 判定卡住所需的“无位移”时长（tick）
C.unstick_epsilon = 0.2        -- 每次检查的位移阈值（格）：小于该值视为没动
C.unstick_min_distance = 2     -- 距最终目的地小于该值不算卡住（正常停靠）
C.unstick_cooldown = 180       -- 首次脱困后的冷却（tick），连续失败时翻倍
C.unstick_cooldown_max = 3600  -- 连续失败时的冷却上限（tick）
C.unstick_nudge_distance = 4   -- 脱困时侧移到的临时点距离（格）
C.unstick_escape_ticks = 60    -- 临时绕行持续时间（tick）；期间忽略原目的地，避免马上回到死角
C.unstick_turns = { 0.5, -0.5, 1.0, -1.0, 0.25, -0.25 } -- 依次尝试的转向（π 的倍数）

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
