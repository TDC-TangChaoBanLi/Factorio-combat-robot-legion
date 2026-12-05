# Combat Robots Overhaul - TDC

Factorio 2.1 模组：把 **Combat Robots Overhaul**（MIT）重做为可修复、可编组、可升级的**多型号战斗无人机**。

当前版本 **0.1.3** · 不依赖 Space Age / Quality。

## 特点

- 三种机型（防御者 / 哨兵 / 歼灭者）× 三个等级（mk1 / mk2 / mk3），共 9 个 `spider-vehicle` 实体
- 原生抗性（不是脚本减伤）、按机型回血、mk 研究后全场自动换装（保留血量/模式/航点）
- **三种武器是脚本效果**：机枪 / 激光 / 电弧，不消耗弹药、不需要弹药物品；
  伤害由配置 × mk × 难度档结算，走原版抗性，特效为枪口/命中爆点与激光/电弧光束
- 四种模式：跟随 / 防御 / 攻击 / 巡逻；攻击模式**集结后出击**并绕目标**盘旋**
- 集结数量与等待时间可在游戏内设置；无人机港可按港覆盖集结数量
- 无人机港（2×2 容器 + 右侧控制面板）：部署 / 召回 / 存量计数 / 电路读库存
- 指令器是**选择工具**：左键点选/框选无人机 → 选模式；攻击/防御/巡逻再右键选点，巡逻可连续添加航点
- **点击无人机**打开只读面板（模式、血量、武器伤害/射程、集结数 + 单机模式按钮）；
  原版蜘蛛 GUI 会被立刻关掉，无法操作弹药
- 机型涂装：防御者天蓝 / 哨兵苹果绿 / 歼灭者红
- 图标沿用原版画风：原版图标 + 自产无人机角标；港口为自产 2×2 工业风贴图

## 文档

| 文档 | 内容 |
|---|---|
| [docs/README.md](docs/README.md) | 文档索引、快速开始 |
| [docs/功能说明.md](docs/功能说明.md) | 玩法、数值、模式、港口、指令器、设置、UI |
| [docs/程序架构.md](docs/程序架构.md) | 目录、模块、事件、storage、数据流、测试、性能 |
| [docs/设计约束.md](docs/设计约束.md) | 必须遵守的规则与已确认设计（武器效果、图标、UI、编码…） |
| [docs/待办与已知限制.md](docs/待办与已知限制.md) | 未实现、未接线设置、已知限制、待实测 |

## 安装

把 `combat-robot-overhaul-tdc` 文件夹放进 Factorio 的 `mods/`（或打包成 zip），启动时启用。
需要 Factorio **2.1**（`base >= 2.1.7`）。与 SpidertronEnhancements / SpidertronPatrols 主动隔离，
UnminableBots 有兼容补丁。旧 CRO 存档不支持迁移。

## 开发与测试

```powershell
Set-Location 'D:\Projects\FactorioMods\combat-robot-overhaul-tdc'
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

powershell -ExecutionPolicy Bypass -File tools\test-all.ps1   # 五层全绿才算完成
```

| 层 | 命令 | 内容 |
|---|---|---|
| 语法 | `tools\check.ps1` | 全部 .lua 的 LuaJIT 语法检查 |
| 资源 | `tools\check-assets.ps1` | 贴图路径 + `generated-manifest.txt` |
| 单测 | `tools\unittest.ps1` | 40 条数值断言 + 27 条 UI 渲染契约 |
| 冒烟 | `tools\test.ps1` | data 阶段 + `on_init` |
| 集成 | `tools\test-integration.ps1` | 生成/换装/模式/港口/攻击集结/武器伤害 |

美术由 Python + Pillow 生成（首次自动建 venv 并安装依赖）：

```powershell
powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
```

游戏内自检：`/crot-ui-selftest`、`/crot-dump-config`。测试全部在 `.harness/` 内进行，
不会写真实存档目录。

## 许可

MIT。原始模组 Copyright (c) 2020 Wannie；修改部分 Copyright (c) 2026 TDC。
见 [LICENSE](LICENSE)。
