# Combat Robots Overhaul - TDC · 文档

Factorio 2.1 模组：把 **Combat Robots Overhaul**（MIT）重做为"可修复的多型号战斗无人机"。
当前版本 **0.2.2**。

| 文档 | 适合谁 | 内容 |
|---|---|---|
| [功能说明](功能说明.md) | 玩家 / 策划 | 三种机型、武器效果、五种行为（含隐藏移动）、攻击标记/集结/返回、防御范围、指令器、港口、数量池、设置、UI |
| [数值对照](数值对照.md) | 玩家 / 策划 | 本模组默认数值、原版无人机、汽车/坦克/蜘蛛机甲对照 |
| [程序架构](程序架构.md) | 开发者 | 目录结构、data / runtime 模块、事件表、storage、关键数据流、测试体系、性能设计 |
| [设计约束](设计约束.md) | 开发者 | 必须遵守的硬规则与已确认设计：数值单一来源、武器效果、sortie/扫描预算、图标原版优先、UI、编码、测试 |
| [港口实现调研](港口实现调研.md) | 开发者 | container / linked-container / 组装机 / 物流箱 / 无限箱的过滤、电路、优缺点与推荐 |
| [待办与已知限制](待办与已知限制.md) | 下一个会话 | 未实现功能、未接线设置、已知限制、待实测清单 |

## 快速开始

```powershell
Set-Location 'D:\Projects\FactorioMods\combat-robot-overhaul-tdc'
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

# 推荐用独立版 Factorio（无 Steam 警告；也支持 Steam 版）
$env:FACTORIO_EXE = 'D:\Factorio_2.1.25\bin\x64\factorio.exe'

# 五层测试（语法 → 资源 → 数值/AI/UI → data+on_init → 集成）
powershell -ExecutionPolicy Bypass -File tools\test-all.ps1

# 单独跑某一层
powershell -ExecutionPolicy Bypass -File tools\check.ps1
powershell -ExecutionPolicy Bypass -File tools\check-assets.ps1
powershell -ExecutionPolicy Bypass -File tools\unittest.ps1
powershell -ExecutionPolicy Bypass -File tools\test.ps1
powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1

# 1000 架性能基准（可选，耗时；会重建 mods 目录）
powershell -ExecutionPolicy Bypass -File tools\test-perf.ps1

# 图形/截图测试（独立版图形客户端，--benchmark-graphics）
powershell -ExecutionPolicy Bypass -File tools\test-visual.ps1

# 指令器 + 各模式/交战运动测试（独立版图形客户端，500 tick）
powershell -ExecutionPolicy Bypass -File tools\test-command.ps1

# 美术：角标/图标（Pillow）与港口（bpy）
powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
powershell -ExecutionPolicy Bypass -File tools\gen-port.ps1
```

- 游戏内自检：`/crot-ui-selftest`、`/crot-dump-config`、`/crot-clean-ammo`
- 美术预览（不提交）：`.harness\art-preview\sheet.png`、`port-sheet.png`
- 所有测试都在 `.harness/` 内进行，不会写 `%APPDATA%\Factorio` 或真实存档
- `FACTORIO_EXE` 未设置时，`tools\test.ps1` / `test-integration.ps1` / `test-perf.ps1`
  回退到仓库里原来的 Steam 路径；`test-visual.ps1` 需要独立版图形客户端

## 版本与依赖

- 目标 Factorio **2.1**；测试环境为本机 2.1.25（始终加载 Space Age / Quality 等官方 DLC）
- 本模组**不依赖** Space Age / Quality：没有 SA 专用原型、图标或数据引用
- 与 **SpidertronEnhancements / SpidertronPatrols** 主动隔离（`allow_passengers=false`、
  `allow_remote_driving=false`、SP 白名单/dock 兜底）
- **UnminableBots** 有兼容补丁；与 CRO 旧存档不兼容（storage 按 mod 隔离，旧版 sentry-unit 类型不同）

## 目录速览

```
data.lua / data-updates.lua / data-final-fixes.lua   原型入口
prototypes/config/*                                  数值/命名/配方/科技/设置（唯一数据源）
prototypes/*                                         items / beams / ui-sprites / entities / projectiles / …
scripts/*                                            capacity / deploy / ai / ai_math / targeting / markers /
                                                     ammo / ammo_cleanup / commander / drone_port / …
tests/unit, tests/integration, tests/perf            五层测试 + 1000 架性能场景
tools/                                               测试脚本 + Pillow/bpy 美术管线
graphics/                                            自产角标/模式图标/小地图/港口贴图
```
