# Combat Robots Overhaul - TDC · 文档

Factorio 2.1 模组：把 **Combat Robots Overhaul**（MIT）重做为"可修复的多型号战斗无人机"。
当前版本 **0.1.12**。

| 文档 | 适合谁 | 内容 |
|---|---|---|
| [功能说明](功能说明.md) | 玩家 / 策划 | 三种机型、武器效果、四种模式、集结与盘旋、指令器、港口、数量池、设置、UI |
| [数值对照](数值对照.md) | 玩家 / 策划 | 本模组默认数值、原版无人机、汽车/坦克/蜘蛛机甲对照 |
| [程序架构](程序架构.md) | 开发者 | 目录结构、data / runtime 模块、事件表、storage、关键数据流、测试体系、性能设计 |
| [设计约束](设计约束.md) | 开发者 | 必须遵守的硬规则与已确认设计：数值单一来源、武器效果（无弹药）、图标原版优先、UI、编码、测试 |
| [待办与已知限制](待办与已知限制.md) | 下一个会话 | 未实现功能、未接线设置、已知限制、待实测清单 |

## 快速开始

```powershell
Set-Location 'D:\Projects\FactorioMods\combat-robot-overhaul-tdc'
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

# 五层测试（语法 → 资源 → 数值/契约 → data+on_init → 集成）
powershell -ExecutionPolicy Bypass -File tools\test-all.ps1

# 单独跑某一层
powershell -ExecutionPolicy Bypass -File tools\check.ps1
powershell -ExecutionPolicy Bypass -File tools\check-assets.ps1
powershell -ExecutionPolicy Bypass -File tools\unittest.ps1
powershell -ExecutionPolicy Bypass -File tools\test.ps1
powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1

# 重新生成美术（首次会建 .harness\tools\pyenv 并安装 Pillow）
powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
```

- 游戏内自检：`/crot-ui-selftest`（图标/GUI 构件）、`/crot-dump-config`（运行时设置）
- 美术预览（不提交）：`.harness\art-preview\sheet.png`
- 所有测试都在 `.harness/` 内进行，不会写 `%APPDATA%\Factorio` 或真实存档

## 版本与依赖

- 目标 Factorio **2.1**；测试环境为本机 2.1.25（始终加载 Space Age / Quality 等官方 DLC）
- 本模组**不依赖** Space Age / Quality：没有 SA 专用原型、图标或数据引用
- 与 **SpidertronEnhancements / SpidertronPatrols** 主动隔离（三道闸）
- **UnminableBots** 有兼容补丁；与 CRO 旧存档不兼容（storage 按 mod 隔离，旧版 sentry-unit 类型不同）

## 目录速览

```
data.lua / data-updates.lua / data-final-fixes.lua   原型入口
prototypes/config/*                                  数值/命名/配方/科技/设置（唯一数据源）
prototypes/*                                         items / beams / ui-sprites / entities / projectiles / …
scripts/*                                            capacity / deploy / ai / weapons / commander / ui / …
tests/unit, tests/integration                        五层测试
tools/                                               测试脚本 + Python 美术管线
graphics/                                            自产角标/模式图标/小地图/港口贴图
```
