# Combat Robots Overhaul - TDC

Factorio 2.1 模组：把 Combat Robots Overhaul 重做成"可修复的多型号战斗无人机"。

- 三种机型（防御者 / 哨兵 / 歼灭者）× 三个等级（mk1/mk2/mk3）
- 原生抗性（不是脚本减伤）
- 机枪 / 激光 / 电弧 同时开火
- 跟随 / 防御 / 攻击 / 固定航点巡逻 四种模式
- 攻击模式"集结后出击"：集结数量与等待超时都可在游戏内设置，港口可按港覆盖
- 只读无人机面板（血量/模式/集结数）+ 模式按钮；港口面板嵌在原版容器窗口右侧
- 数量池、无人机港、与 SpidertronPatrols / SpidertronEnhancements 主动隔离
- 全部图标与港口贴图由 Python/Pillow 程序化生成（`tools/gen-art.py`），不依赖外部美术

完整设计文档：[docs/战斗无人机强化改造方案-v2.md](docs/战斗无人机强化改造方案-v2.md)

## 实现进度

| 阶段 | 内容 | 状态 |
|---|---|---|
| 1 | 配置层 + 9 实体 + 9 枪 + 6 光束 + 原生抗性 + 配方/科技 | ✅ 已完成 |
| 2 | 组级 AI（四模式）+ 指令器 + 数量池 | ✅ 已完成 |
| 3 | mk 换装 + 回血 + SE/SP 换装钩子（on_spidertron_replaced） | ✅ 已完成 |
| 4 | 无人机港（2×2 容器 + GUI + 部署/召回/电路读库存） | ✅ 已完成 |
| 5 | 本地化补全（中/英）+ 平衡默认值 | ✅ 已完成 |
| 6 | 攻击集结（可配置）+ 新版 UI（relative 面板）+ Python 美术管线 | ✅ 已完成 |

## 怎么改数值

**所有数值只在一个地方**：`prototypes/config/balance.lua`。

| 我想改 | 打开 | 改 |
|---|---|---|
| 生命 | `balance.lua` | `B.health[机型][mk]` |
| 抗性 | `balance.lua` | `B.resistances[mk][伤害类型]` |
| 枪械伤害/射程/冷却 | `balance.lua` | `B.guns[武器]` |
| 回血 | `balance.lua` | `B.regen_percent_per_second[机型]` |
| 数量池 | `balance.lua` | `B.capacity` |
| 配方材料/工时 | `config/recipes.lua` | 对应配方的 `ingredients` / `energy_required` |
| 科技成本/前置 | `config/technology.lua` | 对应科技的 `count` / `prerequisites` |
| 设置项默认值/范围 | `config/settings.lua` | `default_value` / `minimum_value` / `maximum_value` |
| 攻击集结数量 / 等待时间 | 游戏内设置 | `crot-attack-gather` / `crot-attack-delay`（港口可覆盖集结数量） |
| AI 节奏 / 部署节流 / 巡逻等待 | 游戏内设置 | `crot-ai-update-interval` / `crot-port-deploy-interval` / 等 |

运行时默认值与兜底常量在 `scripts/config.lua`（攻击半径、盘旋距离、港口半径步进等）。

不要在其它文件里写数值字面量 —— 那是本项目唯一的硬性代码规范。

改完后按下面"测试"跑一次；`crot-debug-print-balance` 设 true 会在日志里打印最终合成表。

## 测试

五层，从快到慢：

| 层 | 命令 | 耗时 | 覆盖 |
|---|---|---|---|
| 1. 语法预筛 | `powershell -ExecutionPolicy Bypass -File tools\check.ps1` | ~0.2s | 全部 .lua 的语法错误（LuaJIT） |
| 2. 资源校验 | `powershell -ExecutionPolicy Bypass -File tools\check-assets.ps1` | ~0.2s | Lua 里引用的贴图路径 + `graphics/generated-manifest.txt` 全部存在 |
| 3. 数值/契约单测 | `powershell -ExecutionPolicy Bypass -File tools\unittest.ps1` | ~0.3s | 生命/伤害/抗性/配方/数量池 40 条 + UI 渲染契约 24 条 |
| 4. 真机冒烟 | `powershell -ExecutionPolicy Bypass -File tools\test.ps1` | ~3s | data 阶段 + on_init（含新贴图/原型合法性） |
| 5. 行为集成 | `powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1` | ~10s | `remote.add_interface("crot", ...)`：生成 / mk 换装 / 四模式 / 港口部署 / 攻击集结（1 架不动 → 5 架出击 → 目标掉血） |

一键跑全部五层：`powershell -ExecutionPolicy Bypass -File tools\test-all.ps1`（约 12 秒，任一层失败即中断）。

前置：本机 Factorio 2.1 路径写在 `tools/test.ps1` 里；层 1/2/3 需要 `.harness\tools` 下的便携 LuaJIT（没有会自动跳过）。

测试全部在 `.harness/` 里进行（独立 config.ini、mods 目录、一次性存档），
不会写你的 `%APPDATA%\Factorio`，也不会改你真实存档的模组列表。

### 关于第三方测试框架

- [FactorioTest](https://github.com/GlassBricks/FactorioTest)（GlassBricks，mod 名 `Factorio Test`）：`describe/it` + 命令行运行 + 调试适配器集成，但面向 TypeScriptToLua，且需要从 mod 门户拉依赖。本项目用纯 Lua，引入收益不大。
- [FUnit](https://mods.factorio.com/mod/funit)：在游戏内跑测试的 mod，适合手工验证，不适合无人值守。
- [factorio-coverage](https://github.com/justarandomgeek/factorio-coverage)：覆盖率统计，需要测试框架配合。
- 无头确定性检查：同一存档跑两次 `--benchmark` 并比对脚本校验和，可发现会引发 desync 的代码（FkLua 的做法）。

当前项目选择零依赖的五层测试；如果后续要给 AI / 港口写断言式集成测试，最省事的方式是给模组加一个 `remote.add_interface`，再配一个独立的测试 mod。

测试全部在 `.harness/` 里进行（独立 config.ini、mods 目录、一次性存档），
不会写你的 `%APPDATA%\Factorio`，也不会改你真实存档的模组列表。

## 美术资源

**图标与原版一致**：物品/实体/科技图标都以原版图标为基础（通过 `__base__/...` 路径引用，
不复制原版素材），再叠加我们的"无人机角标"（IconData 图层）。弹药图标就是
原版弹夹 / 激光 / 电击装备图标 + 无人机角标；港口用原版机器人港图标 + 角标。

只有原版没有对应物、必须自制的部分由 `tools/gen-art.py`（Python + Pillow）程序化生成：

- 无人机角标（普通 / mk2 / mk3 / 科技大角标）
- 四个模式图标（透明线条，供 GUI 按钮）
- 三种机型的小地图表示
- 港口 2×2 建筑贴图（暖灰工业风 + 警示条纹 + 顶置停机坪）

```powershell
powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
```

首次运行会在 `.harness\tools\pyenv` 建 venv 并安装 Pillow（先走清华镜像，失败再回退官方源）。
生成结果提交进仓库，所以构建/测试不需要 Python；只有改美术时才重跑。
新增的贴图必须同时更新 `graphics/generated-manifest.txt`（脚本自动写），并由 `tools\check-assets.ps1` 校验。
预览图在 `.harness\art-preview\sheet.png`（不提交）。

进游戏后可用 `/crot-ui-selftest` 快速验证图标与 GUI 构件是否正常。

## 许可

MIT。原始模组 Copyright (c) 2020 Wannie；修改部分 Copyright (c) 2026 TDC。
见 [LICENSE](LICENSE)。
