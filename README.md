# Combat Robot Legion

Factorio 2.1 模组：把 **Combat Robots Overhaul**（MIT）重做为可修复、可编组、可升级的**多型号战斗无人机**。

当前版本 **1.0.0** · 不依赖 Space Age / Quality（启用 SA 时港口会拒绝建在太空平台）。

> 1.0.0 起由 **Combat Robots Overhaul - TDC** 更名为 **Combat Robot Legion**：
> 内部 id 改为 `combat-robot-legion`，资源命名空间改为 `__combat-robot-legion__`。
> 旧存档因 mod id 变化无法直接加载；原型/设置/locale 里的 `crot` 前缀作为历史命名空间保留。

## 特点

- 三种机型（防御者 / 哨兵 / 歼灭者）× 三个等级（mk1 / mk2 / mk3），共 9 个 `spider-vehicle` 实体
- 原生抗性（不是脚本减伤）、按机型回血、mk 研究后全场自动换装（保留血量/模式/航点/sortie 状态）
- **三种武器用原版 gun 机制**：机枪 / 激光 / 电弧由引擎自动索敌开火；
  配 9 个隐藏弹药（不消耗），伤害按 mk 写进弹药/光束
- 四种可切换模式：跟随 / 防御 / 攻击 / 巡逻；另有指令器右键地面触发的**隐藏移动模式**
- 攻击模式：命令时**标记范围内敌方建筑**，集结后全队共享最近目标一起出击，逐栋清除后返回右键点待命
- 防御模式：画出防御范围圆，范围内出现敌人时主动接近/盘旋，清空后回守卫点
- 交战走位叠加在所有模式：攻击/移动途中边打边走位，跟随边跟边走位，巡逻在交战点附近走位
- 跟随不再瞬移：超过 `balance.follow_break_distance` 或跨地表时**就地转防御**并提示机主；
  follow 模式数量受原版 `maximum_following_robot_count` 按玩家限制
- 机体启用**自碰撞**（启动设置可关），不再重叠；枪口高度修正到机体中心
- 无人机港：2×2 **bpy 渲染**的工业风建筑（正交 45° 从南向北，不做任何拉伸）+ 舱门开合动画；
  **6 格普通容器**（2 排 × 3 格，品质图标、左键/右键/Shift 操作）、品质部署、存量统计、
  全局部署半径、半径召回（胶囊飞回港口）/ 自动部署 / 电路读库存；
  物品与建筑图标只用建筑渲染图本身（透明背景）
- 指令器是**快捷栏工具**：光标选中即出现面板，取消即消失；左键只点选/框选无人机，
  右键才是选点（未点模式 = 移动；攻击/巡逻再右键选点）；批量移动/集结/航点按固定间距阵列展开，
  不再叠在同一个坐标；巡逻只画一条带序号航线；移动时显示每架路径和目的地；
  右侧贴边 UI 宽度 184、标题后问号、模式一排两个、底部两行计数；防御就地生效且整批共用一个防御圆；
  召回只收回召回半径内的无人机（胶囊飞回玩家）；任何非本模组蜘蛛遥控器都不能选中/驱动无人机
- 覆盖层可分别开关防御范围 / 巡逻航线 / 攻击标记，也可设为**仅在使用指令器时显示**；
  港口/批量防御的防御圆按语义组合并，不再几十个圆重叠
- **点击无人机**打开只读面板（模式、血量、武器伤害/射程、内置弹药、攻击剩余/防御半径、集结数 + 单机模式按钮）；
  原版蜘蛛 GUI 会被立刻关掉；Esc/E 或打开其它界面时面板关闭
- 隐藏弹药死亡/残骸/地面/容器/拾取/港口全覆盖清扫；`/crot-clean-ammo` 手动兜底
- 图标沿用原版画风：原版图标 + 自产无人机角标；港口为自产 bpy 工业风贴图

## 文档

| 文档 | 内容 |
|---|---|
| [docs/README.md](docs/README.md) | 文档索引、快速开始 |
| [docs/功能说明.md](docs/功能说明.md) | 玩法、模式、港口、指令器、设置、UI |
| [docs/数值对照.md](docs/数值对照.md) | **唯一数值表**：本模组/科技/虫子/炮塔/车辆/DPS |
| [docs/程序架构.md](docs/程序架构.md) | 目录、模块、事件、storage、数据流、测试、性能 |
| [docs/设计约束.md](docs/设计约束.md) | 必须遵守的规则与已确认设计（武器效果、图标、UI、编码…） |
| [docs/开发文章.md](docs/开发文章.md) | 开发流程、关键实现、bpy 美术生成、测试 |
| [ai-note.md](ai-note.md) | AI 智能体：截图/缩放、PowerShell 编码、测试 harness、设置审计的踩坑记录 |

## 安装

把 `combat-robot-legion` 文件夹放进 Factorio 的 `mods/`（或打包成 zip），启动时启用。
需要 Factorio **2.1**（`base >= 2.1.7`）。与 SpidertronEnhancements / SpidertronPatrols 主动隔离，
UnminableBots 有兼容补丁。旧 CRO 存档不支持迁移。

## 开发与测试

```powershell
Set-Location 'D:\Projects\FactorioMods\combat-robot-overhaul-tdc'
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

$env:FACTORIO_EXE = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe'
powershell -ExecutionPolicy Bypass -File tools\test-all.ps1   # 全部测试层通过才算完成
```

| 层 | 命令 | 内容 |
|---|---|---|
| 语法 | `tools\check.ps1` | 全部 .lua 的 LuaJIT 语法检查 |
| 资源 | `tools\check-assets.ps1` | 贴图路径 + `generated-manifest.txt` |
| 单测 | `tools\unittest.ps1` | 数值 + AI 数学 + 弹药 + UI 渲染契约 |
| 冒烟 | `tools\test.ps1` | data 阶段 + `on_init` |
| 集成 | `tools\test-integration.ps1` | 攻击标记/集结/返回、防御、移动、弹药、港口 6 格容器/品质/召回 |
| 太空时代 | `tools\test-space-age.ps1` | 启用 SA/Quality 等官方 DLC 后 data + `on_init` 冒烟 |
| 指令器/运动 | `tools\test-command.ps1` | 图形客户端：面板按钮/选点、各模式、交战盘旋/返回、召回半径 |
| 视觉（可选） | `tools\test-visual.ps1` | 面板构建 + 截图 |
| 性能（可选） | `tools\test-perf.ps1` | 1000 架 AI 开/关 benchmark 差值 |

美术分两条管线（首次自动建 venv 并安装依赖）：

```powershell
powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1    # 角标/模式图标/小地图 + manifest
powershell -ExecutionPolicy Bypass -File tools\gen-port.ps1   # bpy：港口/舱门/阴影 + 预览
```

游戏内自检：`/crot-ui-selftest`、`/crot-dump-config`、`/crot-clean-ammo`。测试全部在 `.harness/` 内进行，
不会写真实存档目录。

## 许可

MIT。原始模组 Copyright (c) 2020 Wannie；修改部分 Copyright (c) 2026 TDC。
见 [LICENSE](LICENSE)。
