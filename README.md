# Combat Robot Legion

**Factorio 2.1 · 永久战斗无人机 · 可修复 / 可编组 / 可升级**

`Factorio 2.1` · `单人 / 多人` · `不依赖 Space Age / Quality` · `MIT`

当前版本 **1.0.6** · 需要 Factorio **2.1.7+**

[English version ↓](#english)

![三种机型：防御者 / 哨兵 / 歼灭者 / Defender, Sentry and Destroyer](docs/images/hero.png)

*图 1：三种机型

*Fig. 1: the three chassis 

把原版三种一次性战斗机器人，重做成 **9 种可以长期部署的战斗无人机**：
三种机型 × 三个等级，四种可切换行为 + 一个隐藏移动模式，配上 **无人机港** 和 **无人机指令器**。
灵感来自 Combat Robots Overhaul（CRO）；本模组是独立重写，机体、武器、UI、数值都重新实现。

---

## 这个模组做了什么

原版战斗机器人（`defender` / `distractor` / `destroyer`）只有几十秒到两分钟寿命，扔完就消失，不能修、不能编组、不能升级。
本模组把它们换成 **没有寿命倒计时** 的 `spider-vehicle` 无人机：

- **9 种机体**：防御者 / 哨兵 / 歼灭者 × mk1 / mk2 / mk3
- **三把武器全部走原版 gun 机制**：机枪、激光、电弧由引擎自动索敌开火；隐藏弹药永远不消耗
- **四种模式**：跟随 / 防御 / 攻击 / 巡逻；另有指令器右键地面触发的隐藏 **移动** 模式
- **攻击有完整流程**：命令时标记敌方建筑 → 集结 → 全队共享最近目标 → 逐栋清除 → 回命令点待命
- **防御有范围圈**：范围内出现敌人会主动接近/盘旋，清空后回守卫点
- **巡逻有共享航线**：一条带序号的地面航线，不是每架各画一条
- **威胁感知的交战走位**：防御 / 攻击 / 巡逻接敌时保持约 13~14 格间距，绕开敌群并受交战圈约束；跟随与移动仍优先编队/目的地
- **无人机港**：2×2 建筑、6 格过滤容器（只接受三种无人机胶囊）、品质部署、自动部署、半径内全部召回、电路读库存
- **无人机指令器**：快捷栏生成、框选无人机、批量阵列命令、路径预览
- **点击无人机** 打开只读面板：模式、血量、武器伤害/射程、内置弹药、攻击/防御状态
- **可维修 / 可回收 / 可蓝图化**：建设机器人能修；默认挖掉回收为对应胶囊；蓝图里的隐藏物品能重新放出无人机
- **机体自碰撞**：无人机之间会互相碰撞、不穿模；启动设置可关，用于极大规模 UPS 兜底
- **研究 mk2/mk3 后全场自动换装**，保留血量比例、品质、模式、锚点、航点和攻击状态
- **部署上限** 来自原版 `defender`（研究后基础 +15）和 `follower-robot-count` 科技；其效果列表同时显示“最大跟随机器人数”和本模组的“最大无人机部署数量”加成；`follow` 名额仍走原版按玩家限制
- **隐藏弹药全套清扫**：死亡、残骸、地面、容器、拾取、港口库存都不会漏；`/crot-clean-ammo` 手动兜底

---

## English

> English version of the introduction above. The rest of this README currently documents the mod in Chinese;
> the in-game UI is localized in both English and Chinese.

**Factorio 2.1 · Permanent combat drones · Repairable / commandable / upgradeable**

`Factorio 2.1` · `Single-player / multiplayer` · `No Space Age / Quality required` · `MIT`

Version **1.0.6** · Requires Factorio **2.1.7+**

Rebuild the three one-shot vanilla combat robots into **9 permanent combat drones**:
three chassis × three tiers, four switchable behaviors plus a hidden Move mode, with a **Drone Port** and a **Drone Commander**.
Inspired by Combat Robots Overhaul (CRO); this is an independent rewrite — chassis, weapons, UI and balance are all new.

### What This Mod Does

Vanilla combat robots (`defender` / `distractor` / `destroyer`) live for 45–120 seconds and then vanish;
they cannot be repaired, grouped or upgraded.
This mod replaces them with **`spider-vehicle` drones that have no lifetime timer**:

- **9 chassis**: Defender / Sentry / Destroyer × mk1 / mk2 / mk3
- **All three weapons use vanilla gun mechanics**: machine gun, laser and arc are auto-targeted and fired by the engine; the hidden ammo is never consumed
- **Four modes**: Follow / Defend / Attack / Patrol, plus a hidden **Move** mode triggered by right-clicking the ground with the commander
- **Full attack flow**: a command marks enemy buildings → the squad gathers → everyone shares the nearest target → targets are cleared one by one → the squad returns to the command point
- **Defend with a range circle**: enemies inside the radius are approached/orbited; drones return to their guard point when the area is clear
- **Patrol with a shared route**: one numbered ground route, not one line per drone
- **Combat weaving in every mode**: keep following / advancing / patrolling while weaving and firing
- **Drone Port**: 2×2 building, 6-slot plain container, quality deployment, auto-deploy, radius recall, circuit-readable inventory
- **Drone Commander**: spawn from the shortcut bar, box-select drones, batch formation commands, movement path preview
- **Click a drone** to open a read-only panel: mode, health, weapon damage/range, internal ammo, attack/defense state
- **Repairable / recyclable / blueprintable**: construction bots can repair them; mining returns the matching capsule; hidden blueprint items can spawn them again
- **Drone-vs-drone collision**: drones collide with each other instead of overlapping; can be disabled in startup settings for extreme UPS
- **Automatic refit after mk2/mk3 research**, preserving health ratio, quality, mode, anchor, waypoints and attack state
- **Deploy cap** comes from vanilla `defender` (base +15 after research) and `follower-robot-count` technologies; the `follow` slot limit is still the vanilla per-player cap
- **Full hidden-ammo cleanup**: death, corpses, ground, containers, pickups and port inventory; `/crot-clean-ammo` as a manual fallback

---

## 快速开始

1. **研究原版 `defender` 科技**：解锁防御者胶囊、基础部署上限 +15，快捷栏出现“生成无人机指令器”按钮（也可按 `Shift+Alt+A`）。
2. **造胶囊**：`defender-unit` → `sentry-unit` → `destroyer-unit`，后一级由前一级胶囊 4 合 1。
3. **部署**：把胶囊扔到地上，或研究 `crot-drone-port` 后造 **无人机港**，把胶囊放进 6 格库存自动部署。
4. **编组**：点快捷栏或按 `Shift+Alt+A` 生成指令器 → 左键点选/框选无人机 → 选模式 → 右键选点。
5. **成长**：研究 `crot-drone-upgrade-2` / `-3` 全场换装；研究原版 `follower-robot-count-*` 进一步提高部署上限。

> 指令器是**光标工具**，不占背包、没有配方；按 Q 清空光标时面板和选择状态一起消失。

---

## 四种模式 + 隐藏移动

| 模式 | 怎么触发 | 行为 | 什么时候结束 |
|---|---|---|---|
| **跟随 follow** | 指令器/面板选“跟随” | 引擎原生 `follow_target` 跟随，`follow_offset` 做环形队形；按角色物理位置判定，不受地图镜头影响 | 手动切换；或角色真实距离超限/跨地表自动转防御 |
| **防御 defend** | 指令器“防御”按钮（就地生效） | 驻守守卫点，画出防御圆；范围内有敌人主动接近/盘旋 | 手动切换；敌人清空后回守卫点 |
| **攻击 attack** | 指令器选“攻击”后右键点/拖地面 | 标记范围内敌方建筑，集结后全队共享目标出击，逐栋清除 | 全部标记清空 → 回攻击点转防御待命 |
| **巡逻 patrol** | 指令器选“巡逻”后右键追加航点，再点“开始巡逻” | 沿航点飞行，每个航点停留 `crot-patrol-wait-seconds` 秒 | 手动停止/清空航点 |
| **移动 move**（隐藏） | 指令器**未选模式**时右键地面 | 以落点为首要目标，清空巡逻航点，途中边走位边前进 | 到达后自动转防御 |

### 攻击：标记 → 集结 → 出击 → 返回

1. 下达攻击命令时，以右键点（`anchor`）为圆心、`crot-attack-radius`（默认 128 格）扫描**一次**，
   只标记敌方建筑：虫巢、worm 炮台、机枪/激光/火焰/火炮炮塔；最多 96 个，按距 `anchor` 排序。
2. 各机飞回 `anchor` 集结；`attack_ready` 是粘性记录，到过集结点就不会再折返。
3. 允许出击的条件（任一）：已到位数量 ≥ `crot-attack-gather`（默认 5）；
   距 sortie 创建超过 `crot-attack-delay` 秒（默认 30）；或 sortie 已经开始（迟到的无人机直接加入）。
4. 出击后全队共享 `sortie.current`：第一个目标 = 距 `anchor` 最近的标记建筑；
   当前目标被摧毁后，下一个目标 = 距上一个目标最近的剩余标记。
5. 接近时以**最近的敌方单位/建筑**为移动参照（不只是 sortie 里的深层建筑），在约 13~14 格处停住并
   开始小弧段环绕；攻击仍由引擎自动索敌开火，途中不会为了走到标记目标而穿过前排敌群。
6. **所有初始标记建筑摧毁后**：返回右键设置的攻击点，转为防御式待命，**不会自动重新标记**。
7. **命令时范围内没有任何建筑**：不集结，先回 `anchor`，再以该点为防御点待命。
8. 新的攻击命令会重建 sortie；换装会继承进行中的 sortie / 目标 / 集结状态，不打断攻击。

> 虫子不在标记集合里，由引擎 gun 顺手清理。攻击标记只是“建筑清单”，不是全图目标登记表。

### 防御：范围圈 + 主动接敌

- 守卫点 `anchor` 是**下命令时记录的坐标**，不是无人机实时位置。
- 以 `anchor` 为圆心、`crot-aggro-radius`（默认 32 格）为半径画防御圆；范围内出现敌人，
  无人机主动接近到约 13~14 格并保持间距环绕，靠近圆边界的机动会被约束在圈内；清空后回守卫点。
- 无人机是飞行单位：碰撞层只含 `crot_drone`，只与同类互撞，**不碰撞建筑、围墙或水面**。
  守卫点即使在厂房或围墙内部，也会直接飞越工事到达；不要为地面障碍增加绕路或停靠逻辑。
- 港口部署的防御无人机以**实际落点**为守卫点，不会走回港口。
- 同一批防御命令在画面上只共享**一个**防御圆（圆心取这批无人机的平均位置）；
  同一个港口部署的防御无人机也只画一个圆，不会几十个圆叠在一起。

### 巡逻：一条共享航线

- 每次右键**追加**一个航点，最多 16 个；地面只画**一条共享航线**，每个航点标 1、2、3… 顺序。
- 航点圆/序号画在**鼠标点击中心**；每架无人机仍按阵列槽位飞向各自落点，所以多选时标记不会偏。
- 设好航点后必须手动点“开始巡逻”；到点停留 `crot-patrol-wait-seconds`（默认 5 秒）再飞下一个。
- 途中遇敌在交战点附近走位，脱战后继续下一个航点；“停止巡逻”和“清除航点”随时可用。

### 跟随：不再瞬移

- 和平时期走引擎原生 `follow_target` + `follow_offset` 环形队形：每架排在玩家周围约 **3~6 格**，
  玩家移动后会持续跟上来；交战时清掉 follow_target、脚本走位，脱战后回到编队。
- 跟随距离与编队中心始终按**角色在物理世界的位置**计算。按 M 进入地图/远程视角后，
  镜头可以随便拖到几百格之外，不会再把无人机误判为“离玩家太远”；角色真正超过
  **200 格**或跨地表时仍**不再瞬移**，就地转防御并提示机主。
- `follow` 模式数量受原版 **按玩家** 的 `maximum_following_robot_count` 限制；
  满额时新的 follow 命令就地转防御，不影响全局部署上限。

### 交战走位

旧版“固定绕目标大弧段”有两个问题：从远处会直穿外围敌人；大弧段的弦会明显向内切，
目标靠近交战圈边界时还会被硬拽回去。1.0.6 改为**威胁感知 + 滞回的间距控制**：

- **先停在外围**：移动主目标取共享威胁缓存中距机体最近的敌人（1 格滞回，避免在等距目标间抖动），
  所以攻击建筑时也会先与挡在前面的单位/炮台保持距离，而不是只盯着最深处的 sortie 目标。
- **约 13~14 格间距**：按 `unit_number` 在 13.20 / 13.40 / 13.60 / 13.80 格分环，
  并自动按实际武器射程封顶。稳定环绕时用小弧段（约 26°~46°）的固定航点；
  弦向内切的深度约 1 格，仍留在武器射程内。
- **不钻敌群**：选下一段航点时对**所有**邻近敌人的位置做线段扫掠检查；前向弧段会靠旁边敌人太近时，
  先尝试同弧反向绕行，没有安全弧段才短时规避。规避用势场：短程二次排斥 + 切向盘绕 +
  径向向外拉开，带滞回，回到安全间距后恢复固定航点。
- **不跑出交战区**：防御的圆心/半径=守卫点/`crot-aggro-radius`，攻击=集结点/`crot-attack-radius`，
  巡逻=接敌点/`crot-aggro-radius`。边界外推的速度被抵消、航点硬夹在圈内并预留 2 格惯性余量；
  被敌人推到边上只会沿边界绕或向内退，不会把整场战斗带到远方。
- **高性能**：只在原来的分桶 AI 轮次运行；扫描走共享区域缓存（同目标/锚点只扫一次），
  正常环绕是低频“到点/目标漂移 >1 格才选下一段”的固定目标，不是每帧重算；只有接敌与规避
  才更新前视点。没有异步寻路、每敌扫描或逐 tick 循环。
- 节奏说明：1.0.6 的环绕弧段比旧版小，转向更平稳，平均巡航略低于直线极速；
  这是保持朝向与间距的代价，不再通过改速度数值补偿。
- 跟随仍在交战时回到玩家周围编队点，隐藏移动仍朝命令目的地前进；两者都不绕敌人转圈。
- 完整参数（半径、弧段、扫掠安全距离、排斥增益、惯性余量等）在 `scripts/config.lua`；
  纯数学内核在 `scripts/combat_steering.lua`。资料出处、权衡与实测见 [交战走位调研](docs/交战走位调研.md)。

---

## 交战动图

![攻击/巡逻途中边打边走位](docs/images/combat-demo.gif)

*图 2：交战走位与开火（游戏内实拍 GIF）。*

---

## 三种模式展示

![防御范围、共享巡逻航线、攻击目标标记](docs/images/overlays.png)

*图 3：防御 / 攻击 / 巡逻的地面覆盖层同屏实拍。*

- **防御范围圆**：按港口/批量命令语义合并，一个港口或一次命令只占 1 个圆。
- **共享巡逻航线**：一条带序号的航线，不是每架一条。
- **攻击目标标记**：命令时标记的敌方建筑，以及当前目标。
- 三项覆盖层可以**逐用户**开关：
  `crot-show-defense-range`、`crot-show-patrol-routes`、`crot-show-attack-markers`。
- 还可以打开 `crot-overlays-only-with-commander`：只在光标持有指令器时显示以上三项，平时画面更干净。

---

## 无人机港

![无人机港面板：6 格过滤容器、部署统计、模式与召回](docs/images/drone-port-ui.png)

*图 4：无人机港面板（游戏内实拍）。6 个真实容器格，支持普通容器的左键/右键/Shift 操作。*

- **2×2 建筑**，工业风 bpy 渲染模型，部署时播放 16 帧舱门开合动画；舱门完全打开后才释放胶囊。
- **6 格过滤容器**（2 排 × 3 格，每格最多堆叠 100 个）：6 个槽可以任意混放三种胶囊，某一型可以占满全部 6 格；
  机械臂 / 玩家 Z 键都无法放入其它物品（引擎级过滤，不再"先放入再退回背包"）。
  胶囊品质显示在图标左下角，部署后无人机保持同品质；旧存档里残留的非胶囊物品会在打开/维护时清出。
- 每 `crot-port-deploy-interval`（默认 300 tick = 5 秒，最小 30）尝试部署一架：
  - 按库存比例加权随机选胶囊（含品质），在全局 `crot-port-deploy-radius`（默认 16 格，5~200）内随机找空位；
  - 按该势力**已研究的最高 mk** 生成；
  - 新部署模式可选**防御 / 攻击**；防御以实际落点为守卫点；
  - 达到全局部署上限或本港上限（`crot-port-deploy-cap`，默认 0 = 不限）时暂停。
- **攻击集结覆盖**：港口面板可以给本港设置“集结数量”，只影响本港后续部署的无人机；点“默认”恢复跟随全局 `crot-attack-gather`。
- **召回无人机**：召回部署半径内的**全部**本港无人机；它们变成胶囊飞回港口库存，半径外的保持部署并提示数量。
- **自动部署**开关；面板显示“全局已部署 / 全局上限”和本港 2×2 部署统计。
- 港口自带容器“读内容物”，三种胶囊库存可直接输出到电路网络。
- 港口被拆除/摧毁：库存掉落，已部署无人机保留并转为防御。
- **太空平台 / 零重力表面不能部署**：港口原型带 `gravity >= 1` 条件，手抛胶囊也会退回。

---

## 无人机指令器

![无人机指令器面板：右侧贴边、模式一排两个、巡逻与召回按钮](docs/images/commander-ui.png)

*图 5：无人机指令器面板（游戏内实拍）。面板固定在屏幕右侧，宽 184。*

- **不是可制造/可存放物品**：研究 `defender` 后，快捷栏出现“生成无人机指令器”按钮，
  也可按默认快捷键 `Shift+Alt+A`；生成到光标的指令器不占背包、没有配方、不能存箱。
- **图标/光标**：快捷栏图标是由歼灭者图标生成的黑白灰度剪影；光标里显示原版蜘蛛机甲遥控器图标，
  并叠加十字准星图像光标，和原版遥控器一样是"十字 + 遥控器图标"。
- **光标持有期间面板常驻**：一选中就弹出；按 Q 清空光标或换成别的物品时面板立即消失，
  同时清空已选批次、待定模式和巡逻航点计数。E/Esc 不会关闭面板。
- **左键只选无人机**：点选/框选自己的无人机；左键点地面不会选点，也不会“顺带”选建筑。
  框选只标记本模组的 9 种无人机。
- **右键才是选点**：
  - 未选模式时右键地面 = 隐藏的 **移动** 模式；
  - 选“攻击”后右键点/拖地面选择攻击点；
  - 选“巡逻”后右键追加航点，可连续添加多个。
- **批量命令自动展开阵列**：同一批无人机执行移动、攻击集结或巡逻航点时，按固定 **2.5 格**间距
  排成矩形阵列，每架一个槽位，不会全挤在同一个坐标。攻击 sortie 的扫描圆心仍是点击点。
- **移动路径预览**：框选后下达移动命令，使用指令器期间为每架画“当前位置 → 自己的目标点”的直线和目的地圆点。
- **防御即点即生效**，不需要选点；每架以当前位置为守卫点，并提示“N 架无人机进入防御模式”。
- **召回**：只召回玩家周围 `crot-commander-recall-radius`（默认 30 格）内的已选无人机；
  半径外的保持部署。被召回的无人机变成胶囊、按抛物线飞回玩家，落地进背包（背包满则掉在落地处）。
- **任何非本模组的蜘蛛遥控器都不能选中/驱动本模组无人机**：原版遥控器、SpidertronPatrols 的巡逻遥控器、
  其它 mod 的遥控器都共用引擎的选择集，本模组每 tick 把它们从选择集中剔除。唯一例外是光标持有本模组指令器。
- 面板标题“无人机指令器”后面是原版问号帮助图标；简要操作说明在悬停 tooltip 里。

---

## 三种机型 × 三个等级

| 机型 | 生命 mk1 / mk2 / mk3 | 回血（% 最大生命/秒） | 武器位 | 体型 | 移动速度（格/秒） |
|---|---|---|---|---|---|
| 防御者 defender | 40 / 60 / 100 | 0.1 | 1 个：机枪 | 1.0 | 13.6 |
| 哨兵 sentry | 80 / 120 / 200 | 0.5 | 2 个：机枪 + 激光 | 1.5 | 13.6 |
| 歼灭者 destroyer | 120 / 180 / 300 | 1.0 | 3 个：机枪 + 激光 + 电弧 | 2.0 | 13.6 |

- **最终生命** = 本表 × 难度档生命倍率 × `crot-hp-multiplier`（四舍五入，最小 1）。
- **回血** = 最大生命 × 机型百分比 × `crot-regeneration-multiplier`，按 tick 分桶结算。
- 抗性、武器、DPS 的完整表见下一节；最终值还会乘 [难度档](#难度档与倍率)。
- **品质**会由引擎额外提高生命；隐藏弹药会按品质提高伤害（普通 1.0 / 优秀 1.3 / 稀有 1.6 / 史诗 1.9 / 传说 2.5）。
- 机体颜色跟随玩家自己的颜色；港口部署/无主无人机用势力色。移动时躯干有轻微晃动，机型越重越稳。
- **移动速度三机型统一**（实测）：防御者 / 哨兵 / 歼灭者均为 **13.6 格/秒**（0.2268 格/tick，≈49 km/h），
  与 1.0.1 的歼灭者原速一致；原版蜘蛛机甲实测约 13.3 格/秒作参照。隐藏贴纸的 modifier 统一为 1.00。
  低 modifier 会让引擎蜘蛛起步推力不足、在同伴密集时原地不动，所以不再按机型降速；
  卡住改由侧移脱困与外围走位解决，不再通过改速度补偿。加速度约 1.3 秒到 90% 速度；
  指令器批量命令仍按 **2.5 格**间距展开阵列。

---

## 武器与 DPS

三种武器都是 **原版 gun + 隐藏弹药**：gun 只负责弹药类别 / 射程 / 冷却，
伤害写在弹药物品或光束原型里，索敌、开火、弹道、命中、击杀全部交给引擎。

| 武器 | 单发伤害 mk1 / mk2 / mk3 | 伤害类型 | 冷却 | 射程 | 弹药类别 | 单武器位 DPS mk1 / mk2 / mk3 |
|---|---|---|---|---|---|---|
| 机枪 mg | 4 / 6 / 10 | physical | 20 tick | 15 格 | bullet | 12 / 18 / 30 |
| 激光 laser | 8 / 12 / 20 | laser | 30 tick | 15 格 | laser | 16 / 24 / 40 |
| 电弧 arc | 12 / 18 / 30 | electric | 40 tick | 20 格 | electric | 18 / 27 / 45 |

**单机总 DPS**（所有武器位同时开火，未计品质、伤害科技、抗性与未命中）：

| 机型 | mk1 | mk2 | mk3 |
|---|---|---|---|
| 防御者 | 12 | 18 | 30 |
| 哨兵 | 28 | 42 | 70 |
| 歼灭者 | 46 | 69 | 115 |

- 弹药是 **9 个隐藏弹药**（3 武器 × 3 mk），`ammo_consumption_modifier = 0`：永远不消耗，但必须存在于 `spider_ammo` 里，由模组自动注入/维护。
- 每架按机型装 1 / 2 / 3 种弹药；换装时自动换成新 mk 的弹药，品质跟随无人机。
- 原版 `bullet` / `laser` 伤害科技照常生效；电弧的 `electric` 类别只在 `laser-weapons-damage-6/7`（以及 Space Age 的 `electric-weapons-damage-3+`）上有加成，这是原版武器类别的设定。
- 原版蜘蛛 GUI 会被只读面板替换，玩家拿不到、也放不进弹药；面板只显示“内置弹药 ×1（不消耗）”。

---

## 抗性与回血

抗性全部是 **原生 `resistances`**（纯百分比，不走脚本减伤）；未列出的伤害类型（包括其它模组新增的）兜底 0%。

| 伤害类型 | mk1 | mk2 | mk3 |
|---|---|---|---|
| physical | 25 | 35 | 50 |
| impact | 100 | 100 | 100 |
| explosion | 25 | 35 | 45 |
| fire | 45 | 55 | 70 |
| acid | 35 | 45 | 60 |
| laser | 55 | 65 | 80 |
| electric | 55 | 65 | 80 |
| poison | 80 | 85 | 90 |
| 未列出类型 | 0 | 0 | 0 |

- `crot-resistance-offset` 统一加减百分点，`crot-resistance-cap` 封顶（默认 95，防止叠到 100% 免疫）。
- 抗性不随难度档缩放，避免和生命/伤害倍率复利。
- 高 mk 对 impact / poison 接近免疫，但对 physical / fire / acid 仍会被高单发、爆炸、穿甲武器有效击杀。

---

## 部署上限与升级

### 最大部署数量

按**势力 + 地表**计数，多人共享；独立于 `follow` 名额。

```
部署上限 = floor(
    ((已研究 defender ? 基础 15 : 0) + Σ follower-robot-count-1..4 加成
              + 已完成无限等级数 × 每级 +100)
    × crot-capacity-multiplier )
```

未研究 `defender` 时基础 15 不生效，部署上限为 0。`follower-robot-count-5` 的已完成无限等级数 = 其 `level` - 5（初始 level=5，第一次研究后为 6）。

| 科技 | 研究成本 | 科技包 | 部署上限加成 | 累计部署上限 | 跟随名额（累计） |
|---|---|---|---|---|---|
| defender | 100 | 红 1 / 绿 1 / 军 1 | +15 | 15 | 10 |
| follower-robot-count-1 | 100 | 红 1 / 绿 1 / 军 1 | +25 | 40 | 15 |
| follower-robot-count-2 | 200 | 红 1 / 绿 1 / 军 1 | +30 | 70 | 25 |
| follower-robot-count-3 | 300 | 红 1 / 绿 1 / 化 1 / 军 1 | +50 | 120 | 35 |
| follower-robot-count-4 | 400 | 红 1 / 绿 1 / 化 1 / 军 1 / 紫 1 | +80 | 200 | 55 |
| follower-robot-count-5 | `1000 × (L-4)` | 红/绿/化/军/紫/黄/白 各 1 | 每级 +100 | 首级 300，之后每级 +100 | 每级 +25 |

- 手动投掷时池满会退回胶囊；港口暂停部署并在面板上显示进度。
- `follow` 名额是**按玩家**计算的 `force.maximum_following_robot_count`，不参与部署上限；跟随名额累计从原版初始 6 起算，defender +4 后为 10。
- 部署上限没有另开无限科技；原版 `follower-robot-count-5` 就是无限科技。
- 每条相关科技的 `effects` 都附加一条仅用于显示的 `nothing` 效果，图标是原版防御无人机 + 金色圆圈下标（原版跟随数量效果是防御无人机 + 三个点）：defender 显示 `+15 [+0 → +15]`，follower 1~4 级依次显示 `+25 [+15 → +40]`、`+30 [+40 → +70]`、`+50 [+70 → +120]`、`+80 [+120 → +200]`，5 级显示 `每级 +100 [+200 → +300]`（首级）。实际数值仍由 `scripts/capacity.lua` 按 defender / follower 的 `researched` 与 `level` 计算。

### 换装（mk2 / mk3）

- 研究 `crot-drone-upgrade-2` / `crot-drone-upgrade-3` 后，脚本读取 `researched`，把全场旧机型分批换装
  （每 tick `crot-swap-batch-size` 架，默认 20）。
- 换装保留：**生命比例、品质、模式、锚点、巡逻航点、攻击 sortie / 目标 / 集结 / 出击 / 防御 zone / 移动状态**。
- 换装会改变 `unit_number`；sortie 成员会同步 rekey，SpidertronPatrols 等模组的关联通过先 `raise on_spidertron_replaced` 再销毁旧机来保持不断链。

---

## 科技与配方

### 新科技

| 科技 | 成本 | 工时 | 科技包 | 前置 |
|---|---|---|---|---|
| `crot-drone-port` | 250 | 30s | 红 / 绿 / 化 / 军 各 1 | `distractor` + `automation-2` |
| `crot-drone-upgrade-2` | 500 | 45s | 红 / 绿 / 化 / 军 / 紫 各 1 | `destroyer` + `utility-science-pack` |
| `crot-drone-upgrade-3` | 1500 | 60s | 红 / 绿 / 化 / 军 / 紫 / 黄 各 1 | `crot-drone-upgrade-2` + `production-science-pack` |

- 原版 `defender` / `distractor` / `destroyer` 科技解锁对应成品胶囊；原版胶囊、配方和 `combat-robot` 原型被隐藏。
- mk2 / mk3 科技没有 `effects`：脚本读取研究状态后自动换装。
- mk2 / mk3 科技图标由 `tools/gen-art.py` 读取原版三张无人机物品图标（`defender.png`、`distractor.png`、`destroyer.png` 的 64px 主图层），排成三角形，右上角加金色上升箭头角标；图标透明、无背景和方框，角标内 2 / 3 个短条区分等级。

### 配方

| 配方 | 材料 | 工时 | 产出 |
|---|---|---|---|
| `defender-unit` | 穿甲弹匣 ×3 + 电子电路 ×3 + 铁齿轮 ×3 | 8s | 防御者胶囊 ×1 |
| `sentry-unit` | 防御者胶囊 ×4 + 高级电路 ×3 | 15s | 哨兵胶囊 ×1 |
| `destroyer-unit` | 哨兵胶囊 ×4 + 速度模块 ×1 | 15s | 歼灭者胶囊 ×1 |
| `crot-drone-port` | 钢板 ×15 + 电子电路 ×10 + 高级电路 ×5 + 电池 ×4 | 20s | 无人机港 ×1 |

指令器由快捷栏生成，无配方；三种胶囊都走“投掷 → 投掷物 → 落地生成无人机”的管线，没有 `place_result`。

---

## 难度档与倍率

| 设置 / 档位 | 默认 | 效果 |
|---|---|---|
| `crot-difficulty-tier` | 1（检测到 rampant / rampant fixed 时默认 3） | 1：生命/伤害 ×1.0；2：×1.5；3：×2.0 |
| `crot-hp-multiplier` | 1.0（0.1~10） | 在难度档之外再乘生命 |
| `crot-damage-multiplier` | 1.0（0.1~10） | 在难度档之外再乘 gun / beam 伤害 |
| `crot-resistance-offset` | 0（-50~50） | 所有抗性统一加/减百分点 |
| `crot-resistance-cap` | 95（50~100） | 抗性上限（%） |
| `crot-capacity-multiplier` | 1.0（0.25~10） | 最大部署数量倍率 |
| `crot-drone-collision` | 开 | 无人机之间是否碰撞；关掉后互相穿过，用于极大规模 UPS 兜底（需重启） |

---

## 常用设置

| 设置 | 默认 | 作用 |
|---|---|---|
| `crot-aggro-radius` | 32 格 | 防御范围半径 / 防御扫描 / 回防判定 |
| `crot-attack-radius` | 128 格 | 攻击命令时扫描敌方建筑的半径 |
| `crot-attack-gather` | 5 | 集结点到位多少架后提前出击 |
| `crot-attack-delay` | 30 秒 | 集结超时，到点即使不够数也出击 |
| `crot-ai-update-interval` | 20 tick | AI 更新间隔；越小越灵敏，CPU 越高 |
| `crot-regeneration-multiplier` | 1.0 | 回血倍率 |
| `crot-port-deploy-radius` | 16 格（5~200） | 港口部署随机落点 / 港口召回半径 |
| `crot-port-deploy-interval` | 300 tick（5 秒，最小 30） | 每港部署一架的间隔 |
| `crot-port-deploy-cap` | 0（0~500，0 = 不限） | 每港自动部署上限 |
| `crot-swap-batch-size` | 20 | 每 tick 最多换装多少架 |
| `crot-patrol-wait-seconds` | 5 秒 | 巡逻航点停留时间 |
| `crot-default-drone-mode` | follow | 新部署无人机的默认模式（每用户） |
| `crot-commander-recall-radius` | 30 格（5~200） | 指令器召回半径（每用户） |
| `crot-confirm-commander-mode-change` | 开 | 召回是否需要二次确认（每用户） |
| `crot-show-defense-range` / `crot-show-patrol-routes` / `crot-show-attack-markers` | 全开 | 三项覆盖层逐用户开关 |
| `crot-overlays-only-with-commander` | 关 | 只在光标持有指令器时显示覆盖层 |

> 完整设置列表、每一项的默认值和作用见 [docs/功能说明.md](docs/功能说明.md#10-设置)；
> 所有平衡数值和最终公式见 [docs/数值对照.md](docs/数值对照.md)。

---

## 兼容性

### 兼容 / 无特殊适配

| 模组 | 结论 | 说明 |
|---|---|---|
| **Factorio 2.1**（`base >= 2.1.7`） | 必需 | 目标版本；旧 1.1 存档不适用 |
| **Space Age** | 兼容，不依赖 | 没有 SA 专用原型/图标；启用 SA 后 `segmented-unit`（拆毁者）/ `spider-unit`（五足虫）已在攻击/威胁扫描类型里；不能在太空平台部署 |
| **Quality** | 兼容，不依赖 | 品质提高生命；隐藏弹药品质提高伤害（普通 1.0 / 优秀 1.3 / 稀有 1.6 / 史诗 1.9 / 传说 2.5） |
| **SpidertronEnhancements** | 兼容 | 无人机 `allow_passengers=false`、`allow_remote_driving=false`；每 tick 从遥控器选择集剔除，并在右键事件里撤销引擎临时命令；SE 的残骸/库存会被清掉 |
| **SpidertronPatrols** | 兼容 | 巡逻遥控器不能选中/驱动本模组无人机；SP 的 Docks 会被拒绝；换装时保持 SP 关联 |
| **Jetpack** | 兼容 | 只加角色装备/燃料/科技，不碰无人机、蜘蛛载具、遥控器或战斗机器人原型 |
| **UnminableBots** | 兼容，但仅 1.1 | 原版只到 1.1；2.x 的继任者 `UnminableBotsContinued` 只处理物流/建造机器人，与本模组无交集。本模组保留一条历史补丁：启用 `UnminableBots` 时让无人机不可挖 |
| **Rampant / Rampant Fixed** | 兼容 | 检测到任意一个时，难度档默认改为 3；Rampant Fixed 的内部模组 ID 是 `RampantFixed` |
| **其它不碰原版战斗机器人/胶囊/科技的模组** | 一般兼容 | 本模组只替换原版三种战斗机器人的内容，不重写全局枪械、弹药或载具系统 |

### 不兼容（已在 `info.json` 声明硬冲突）

| 模组 | 原因 |
|---|---|
| **原 mod（CRO）及沿用其原型的 CRO 分支/继续维护版** | 原型名直接冲突：`defender-unit` / `sentry-unit` / `destroyer-unit` 以及 `defender-unit-capsule` 等胶囊同名，两套原型不能同时存在；旧 CRO 存档也无法迁移 |
| **Rework Combat Bots**（`rework-combat-bots`） | 重写原版战斗机器人，并把三种胶囊的解锁拆到不同星球；与本模组“隐藏原版胶囊 + 改写 defender/distractor/destroyer 科技解锁”互相覆盖，同开会留下隐藏胶囊/错乱解锁 |
| **Pacifist** | 删除军事科技、武器、弹药；本模组 `crot-drone-port` / 升级科技依赖 `distractor` / `destroyer`，前置会被删掉 |
| **Auto Combat Robots**（`auto-combat-robots`） | 自动消耗背包里的原版 defender/destroyer 胶囊来维持原版跟随数量；本模组已经隐藏原版胶囊和机器人，并换成永久 `spider-vehicle`，同开没有可操作目标 |
| **Auto deploy combat robots**（`auto-deploy-combat-robots`） | 同上：自动部署原版战斗机器人胶囊；本模组已把它们隐藏/替换 |
| **Reusable Robots**（`Reusable_Robots`） | 给原版战斗机器人“寿命结束掉壳”；本模组无人机没有寿命倒计时、且原版机器人被隐藏，同开无效/行为错乱 |

> 以上 `!` 冲突已写进 `info.json`：游戏会在启用组合时直接拒绝加载，而不是进游戏后才报错。
> 这些模组都是“修改/替换原版战斗机器人”的类型；如果你只想要其中某一个玩法，请二选一。

### 三个旧可选依赖的核对结果

旧版 `info.json` 里曾有三个可选依赖，本次逐一核对：

| 条目 | 结论 | 处理 |
|---|---|---|
| `(?) UnminableBots` | 原版只发布到 Factorio **1.1**，2.1 无法启用；2.x 的 `UnminableBotsContinued` 只改物流/建造机器人，不碰战斗无人机。**兼容，但没有交集** | 从依赖移除；保留历史兼容补丁与说明 |
| `(?) IndustrialRevolution` | `IndustrialRevolution`（IR2）和 `IndustrialRevolution3` 都只到 **1.1**，不能和 2.1 同时启用。**不是冲突，是不适用** | 从依赖移除 |
| `(?) jetpack` | 2.1 版 `jetpack` 只加角色装备/燃料/科技，不碰无人机、蜘蛛载具、遥控器。**兼容** | 从依赖移除（不需要加载顺序）；兼容性保留在上表 |

### 未适配，但未列入硬冲突

下面这些模组不是“原版战斗机器人替换”类，未做长时间联测；同开前建议单独开档验证：

- **KS Combat Revival**（`KS_Combat_Updated`）：会全局把枪械/炮塔/防御者改成真实弹道，并让胶囊走抛物线；
  本模组的隐藏弹药和 DPS 可能受它影响，**未适配**。
- **Robot Army / Robot Army Redux**：自成体系的机器人军队，和本模组的编组/选择集互不感知；
  不会替换原版战斗机器人，但两套 AI/单位同场时未做联测。
- **大型 overhaul**（Krastorio 2、Pyanodons、Space Exploration 等）：只要不替换原版 `combat-robot` / 胶囊 /
  `defender` / `distractor` / `destroyer` 科技，通常可以共存；但数值平衡未按 overhaul 重做。

### 存档

- **旧 CRO / 旧 `combat-robot-overhaul-tdc` 存档不支持迁移**：本模组 1.0.0 起 mod id 从 `combat-robot-overhaul-tdc`
  改为 `combat-robot-legion`，`storage` 按 mod 隔离；旧 `sentry-unit` 类型也不同。建议新开档。
- 同一存档内研究 mk2/mk3、换装、港口/指令器状态都支持；删掉本模组后无人机与港口会因原型缺失被清理/报错，不建议中途移除。

---

## 安装

1. 在 Factorio Mod Portal 订阅（发布后），或把 `combat-robot-legion` 文件夹 / `combat-robot-legion_<version>.zip`
   放进 `mods/`。
2. 启动 Factorio **2.1.7 或更高**，在模组列表启用。
3. 不需要 Space Age / Quality；启用 DLC 也能正常运行。
4. 首次进入存档建议新开档（旧 CRO 存档不支持）。

---

## 性能

- 1000 架无人机、攻击/防御/巡逻/移动混合、碰撞开启的基准场景：
  模组自身 AI 开/关差值约 **0.95~1.75 ms/tick**（本机多次运行；AI 开 1.8~3.6，AI 关 0.9~1.8，
  基线也包含 1000 架静止时的引擎开销）。
- 碰撞是最大不确定项；极大规模基地可用启动设置 `crot-drone-collision=false` 退回“互相穿过”。
- 攻击目标只在命令时扫描一次；防御/威胁扫描有每轮预算和 TTL；AI 按 `unit_number` 分桶，不会一次处理全部。
- 默认 AI 间隔 20 tick；想更灵敏可调小 `crot-ai-update-interval`，但 CPU 开销会上升。

---

## 常见问题

**Q：为什么无人机不能像原版机器人那样扔完就消失？**
A：本模组的目标就是永久单位：没有寿命倒计时，靠血量、抗性、回血和维修持续作战。死亡时不会掉隐藏弹药，残骸/掉落会被清掉。

**Q：为什么我点无人机弹出的是只读面板，不能换弹药？**
A：原版蜘蛛 GUI 会被立刻关掉，换成只读面板。弹药是模组注入的隐藏弹药，玩家不需要也不应该手动管理。

**Q：为什么无人机不瞬移到我身边？**
A：跟随超过 200 格或跨地表时会就地转防御并提示，这是设计（避免把无人机从战斗中拉走/隔地表瞬移）。

**Q：攻击命令下去了，为什么还不飞？**
A：先集结。到位 5 架、超过 30 秒、或 sortie 已开始，三个条件任一满足就出击。港口可以单独覆盖集结数量。

**Q：为什么港口不能建在太空平台？**
A：港口原型带 `gravity >= 1` 条件；零重力表面不能部署无人机，手抛胶囊也会退回。

**Q：指令器面板怎么关？**
A：按 Q 清空光标（或换成别的物品）即可；面板跟光标绑定，E/Esc 不会关闭它。

**Q：怎么清掉残留的隐藏弹药？**
A：正常情况下模组会自动清扫；极端存档可执行 `/crot-clean-ammo [半径]`（默认 100 格）。

**Q：怎么快速检查 GUI 资源？**
A：执行 `/crot-ui-selftest`；`/crot-dump-config` 可输出当前配置。

**Q：地图/小地图上无人机旁边那些红色小方块是什么？是敌人吗？**
A：1.0.4 已处理。低缩放地图上的 1×1 方块有两个已知来源，都跟"无人机"绑定：
① 无人机隐藏的**蜘蛛腿**（`spider-leg`）：图表不认它的势力，会按 chart 默认敌方色
`{1, 0.1, 0.1}`（渲染为 255,25,25）在腿的落点画方块，所以总在无人机附近；
② **WaterTurret** 的火焰代理实体（`WT-fire-dummy` / `WT-acid-dummy`）：它在每处酸液/火焰
生成一个 combat-robot 代理，代理势力对玩家是敌人，所以也会画成红方块。
1.0.4 给腿加了 `not-on-map` + 透明 `map_color` + 0 尺寸 `selection_box`，
并在 `data-final-fixes` 里把 WaterTurret 的代理设为非军事目标、地图颜色透明。
（无人机自己的地图图标是"灰色底盘 + 圆点"：防御者天蓝、哨兵苹果绿、歼灭者红。）

**Q：无人机站在 Rampant 的酸液/火焰里为什么一直不脱战、绕着火堆转？**
A：1.0.4 已修复。根因是火焰/酸液的持续伤害也触发 `on_entity_damaged`（`cause` 为空），
旧版把所有受伤都当成"进入交战"，于是每 10 tick 刷新一次交战计时、永远脱不了战。
现在只有被真实敌方战斗单位/建筑打中才进入交战，火焰、酸液、毒云、弹丸也不会被选成目标。

**Q：为什么无人机会朝地上的酸液/火焰开火？**
A：开火是**引擎的 gun 自动索敌**（本模组只负责移动，不逐发下命令）。原版 `fire` 原型没有生命值、
不可攻击，引擎不会选它；真正被选中的是 **WaterTurret** 在每处火焰生成的代理实体
（`WT-fire-dummy` / `WT-acid-dummy`，类型是 `combat-robot`、势力对玩家是敌人）。
代理只对水/灭火伤害有效、其它伤害 100% 免疫，所以无人机"一直打却打不掉"。
1.0.4 在 `data-final-fixes` 里把这些代理标记为非军事目标，无人机不再自动索敌；
WaterTurret 自己的水炮塔仍按 `attack_target_mask` 正常工作。
这不是 Rampant 的问题（它的酸火是正常伤害），1.0.4 同时修了"被火烧到就永久交战"。

**Q：设置了"新机：默认模式"为防御，为什么手抛的无人机还是跟随？**
A：1.0.4 已修复。胶囊投掷时 `on_trigger_created_entity` 的 `event.source` 是投掷者的
character（没有 `last_user`），旧版解析不到投掷者，既不应用默认模式也不记机主，
所以新机永远停在 follow。现在用 `character.player` 反查投掷者，默认模式与机主都会生效。

---

## 文档

| 文档 | 适合谁 | 内容 |
|---|---|---|
| [docs/功能说明.md](docs/功能说明.md) | 玩家 / 策划 | 玩法、模式、港口、指令器、设置、UI |
| [docs/数值对照.md](docs/数值对照.md) | 玩家 / 策划 / 开发者 | **唯一数值表**：机体/武器/DPS/抗性、科技成本、部署上限、原版对照 |
| [docs/程序架构.md](docs/程序架构.md) | 开发者 | 目录、模块、事件、storage、数据流、测试、性能 |
| [docs/设计约束.md](docs/设计约束.md) | 开发者 | 必须遵守的硬规则与已确认设计 |
| [docs/开发文章.md](docs/开发文章.md) | 开发者 | 开发流程、关键实现、bpy 美术生成、测试 |
| [docs/发布指南.md](docs/发布指南.md) | 维护者 | 开源到 GitHub、打包、发布到 Factorio Mod Portal |
| [docs/images/README.md](docs/images/README.md) | 维护者 | README 图片位清单与截图建议 |

---

## 开发与测试

<details>
<summary>展开：本地测试命令</summary>

```powershell
Set-Location 'D:\Projects\FactorioMods\combat-robot-legion'
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
$env:FACTORIO_EXE = '<你的 factorio.exe>'

powershell -ExecutionPolicy Bypass -File tools\test-all.ps1   # 全部测试层
```

| 层 | 命令 | 内容 |
|---|---|---|
| 语法 | `tools\check.ps1` | 全部 .lua 的 LuaJIT 语法检查 |
| 资源 | `tools\check-assets.ps1` | 贴图路径 + `generated-manifest.txt` |
| 单测 | `tools\unittest.ps1` | 数值 + AI 数学 + 交战走位内核 + 弹药 + UI 渲染契约 |
| 冒烟 | `tools\test.ps1` | data 阶段 + `on_init` |
| 测速 | `tools\test-speed.ps1` | 逐 tick 读 `LuaEntity.speed`，校验三机型同为歼灭者原速（0.2268 格/tick） |
| 卡住自愈 | `tools\test-stuck.ps1` | 80 架防御者挤成一堆后下达移动，必须全部靠几何脱困离开并保留速度贴纸 |
| 交战间距 | `tools\test-combat.ps1` | 单目标环绕、六炮台敌群、交战圈边界、飞越石墙围栏回守卫点四个无头场景：最小间距、射程带、圈内约束、越障到达 |
| 集成 | `tools\test-integration.ps1` | 攻击/防御/移动/弹药/港口容器/品质/召回 |
| 太空时代 | `tools\test-space-age.ps1` | 启用 SA / Quality 后 data + `on_init` |
| 指令器/运动 | `tools\test-command.ps1` | 图形客户端：面板、选点、模式、地图镜头跟随、原版遥控器事件隔离、交战间距带与返回、召回半径 |
| 视觉 / 性能（可选） | `tools\test-visual.ps1` / `tools\test-perf.ps1` | 面板截图 / 1000 架基准 |

测试全部在 `.harness/` 内进行，不会写真实存档目录。更多细节见 [docs/README.md](docs/README.md)。

</details>

---

## 开源与发布

本模组以 MIT 许可开源，计划发布到 GitHub 与 Factorio Mod Portal。仓库已包含
[.github/workflows/release.yml](.github/workflows/release.yml)：发布 GitHub Release 时自动打包，
并按“首次创建 / 后续更新”发布到 Mod Portal（首次自动创建 mod 页面）。
发布流程、`info.json` 字段、`thumbnail.png` / `changelog.txt` 要求、API Key 权限、
`init_publish` / `init_upload` 的区别，见 **[docs/发布指南.md](docs/发布指南.md)**。

---

## 许可

MIT。版权与许可全文见 [LICENSE](LICENSE)。
物品/实体图标通过 `__base__/` 路径引用；MK2/MK3 升级科技图标是生成时从本机 Factorio 读取原版三张无人机图标合成的衍生图；港口/角标/模式图标为自产。
