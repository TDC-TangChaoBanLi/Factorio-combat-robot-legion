# Combat Robot Legion · 文档

Factorio 2.1 模组：把 **Combat Robots Overhaul**（MIT）重做为"可修复的多型号战斗无人机"。
当前版本 **1.0.5**。

| 文档 | 适合谁 | 内容 |
|---|---|---|
| [功能说明](功能说明.md) | 玩家 / 策划 | 三种机型、武器效果、五种行为（含隐藏移动）、攻击标记/集结/返回、防御范围、指令器、港口、最大部署数量、设置、UI |
| [数值对照](数值对照.md) | 玩家 / 策划 / 开发者 | **唯一数值表**：本模组机体/武器/DPS/抗性、科技成本、最大部署数量、原版虫子/虫巢/虫子炮塔、炮塔/车辆对照 |
| [程序架构](程序架构.md) | 开发者 | 目录结构、data / runtime 模块、事件表、storage、关键数据流、测试体系、性能设计 |
| [设计约束](设计约束.md) | 开发者 | 必须遵守的硬规则与已确认设计：数值单一来源、武器效果、sortie/扫描预算、图标原版优先、UI、编码、测试 |
| [开发文章](开发文章.md) | 开发者 | 开发流程、关键实现、bpy 材质生成、测试分层与独立版 CLI |
| [发布指南](发布指南.md) | 维护者 | 开源到 GitHub、打包、Mod Portal API / GitHub Actions 发布 |
| [AI 开发笔记](../ai-note.md) | AI / 开发者 | 截图与缩放、PowerShell 编码、测试 harness、数值/设置审计等踩坑记录 |

## 快速开始

```powershell
Set-Location 'D:\Projects\FactorioMods\combat-robot-overhaul-tdc'
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

# 推荐用独立版 Factorio（无 Steam 警告；也支持 Steam 版）
$env:FACTORIO_EXE = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe'

# 全部测试层（语法 → 资源 → 数值/AI/UI → data+on_init → 测速 → 卡住脱困 → 交战间距 → 集成 → Space Age）
powershell -ExecutionPolicy Bypass -File tools\test-all.ps1

# 单独跑某一层
powershell -ExecutionPolicy Bypass -File tools\check.ps1
powershell -ExecutionPolicy Bypass -File tools\check-assets.ps1
powershell -ExecutionPolicy Bypass -File tools\unittest.ps1
powershell -ExecutionPolicy Bypass -File tools\test.ps1
powershell -ExecutionPolicy Bypass -File tools\test-speed.ps1
powershell -ExecutionPolicy Bypass -File tools\test-stuck.ps1
powershell -ExecutionPolicy Bypass -File tools\test-combat.ps1
powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1
powershell -ExecutionPolicy Bypass -File tools\test-space-age.ps1

# 1000 架性能基准（可选，耗时；会重建 mods 目录）
powershell -ExecutionPolicy Bypass -File tools\test-perf.ps1

# 图形/截图测试（独立版图形客户端，--benchmark-graphics）
powershell -ExecutionPolicy Bypass -File tools\test-visual.ps1

# 指令器 + 各模式/交战运动测试（独立版图形客户端，1100 tick；含光标开关/阵列/右键选点/共享航线序号/跟随接近/召回半径）
powershell -ExecutionPolicy Bypass -File tools\test-command.ps1

# 美术：角标/图标（Pillow）与港口（bpy）
powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
powershell -ExecutionPolicy Bypass -File tools\gen-port.ps1
```

- 游戏内自检：`/crot-ui-selftest`、`/crot-dump-config`、`/crot-clean-ammo`
- 美术预览（不提交）：`.harness\art-preview\sheet.png`、`port-sheet.png`
- 所有测试都在 `.harness/` 内进行，不会写 `%APPDATA%\Factorio` 或真实存档
- `FACTORIO_EXE` 未设置时，测试脚本回退到本机独立版
  `D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe`

## 版本与依赖

- 目标 Factorio **2.1**；默认测试只加载 base + 本模组（验证无 DLC 也能跑）；
  `tools\test-space-age.ps1` 额外启用 space-age / quality / elevated-rails / recycler，
  验证 SA 下 data 阶段与 `on_init` 正常
- 本模组**不依赖** Space Age / Quality：没有 SA 专用原型、图标或数据引用；
  仅使用 base 的 `surface_conditions`（gravity）禁止在太空平台部署
- 与 **SpidertronEnhancements / SpidertronPatrols** 主动隔离（`allow_passengers=false`、
  `allow_remote_driving=false`、SP 白名单/dock 兜底）
- **Jetpack** 兼容（只加角色装备）；**UnminableBots** 原版只到 1.1（2.x 的
  `UnminableBotsContinued` 只处理物流/建造机器人，与本模组无交集）；
  **IndustrialRevolution / IndustrialRevolution3** 只到 1.1，不适用
- `info.json` 用 `!` 声明硬冲突：CRO（原型名冲突）、Rework Combat Bots、Pacifist、
  Auto Combat Robots、Auto deploy combat robots、Reusable Robots；旧 CRO 存档不支持迁移
  （storage 按 mod 隔离，旧版 sentry-unit 类型不同）

## 目录速览

```
data.lua / data-updates.lua / data-final-fixes.lua   原型入口
prototypes/config/*                                  数值/命名/配方/科技/设置（唯一数据源）
prototypes/*                                         items / beams / ui-sprites / entities / projectiles / …
scripts/*                                            capacity / deploy / ai / combat_steering / ai_math / targeting /
                                                     ammo / ammo_cleanup / commander / drone_port / …
tests/unit, tests/integration, tests/perf, tests/speed, tests/combat   测试层 + 性能 + 同速 + 交战间距
tools/                                               测试脚本 + Pillow/bpy 美术管线
graphics/                                            自产角标/模式图标/小地图/港口贴图
```
