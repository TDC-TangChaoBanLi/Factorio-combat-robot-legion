# Combat Robots Overhaul - TDC

Factorio 2.1 模组：把 Combat Robots Overhaul 重做成"可修复的多型号战斗无人机"。

- 三种机型（防御者 / 哨兵 / 歼灭者）× 三个等级（mk1/mk2/mk3）
- 原生抗性（不是脚本减伤）
- 机枪 / 激光 / 电弧 同时开火
- 跟随 / 防御 / 攻击 / 固定航点巡逻 四种模式
- 数量池、无人机港、与 SpidertronPatrols / SpidertronEnhancements 主动隔离

完整设计文档：[docs/战斗无人机强化改造方案-v2.md](docs/战斗无人机强化改造方案-v2.md)

## 实现进度

| 阶段 | 内容 | 状态 |
|---|---|---|
| 1 | 配置层 + 9 实体 + 9 枪 + 6 光束 + 原生抗性 + 配方/科技 | ✅ 已完成 |
| 2 | 组级 AI（四模式）+ 指令器 + 数量池 | ✅ 已完成 |
| 3 | mk 换装 + 回血 + SE/SP 换装钩子（on_spidertron_replaced） | ✅ 已完成 |
| 4 | 无人机港（2×2 容器 + GUI + 部署/召回/电路读库存） | ✅ 已完成 |
| 5 | 本地化补全（中/英）+ 平衡默认值 | ✅ 已完成 |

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

不要在其它文件里写数值字面量 —— 那是本项目唯一的硬性代码规范。

改完后按下面"测试"跑一次；`crot-debug-print-balance` 设 true 会在日志里打印最终合成表。

## 测试

三层，从快到慢：

| 层 | 命令 | 耗时 | 覆盖 |
|---|---|---|---|
| 1. 语法预筛 | `powershell -ExecutionPolicy Bypass -File tools\check.ps1` | ~0.2s | 全部 .lua 的语法错误（LuaJIT） |
| 2. 数值单测 | `powershell -ExecutionPolicy Bypass -File tools\unittest.ps1` | ~0.2s | 生命/伤害/抗性夹取/配方取整/数量池倍率（40 条断言） |
| 3. 真机冒烟 | `powershell -ExecutionPolicy Bypass -File tools\test.ps1` | ~3s | data 阶段 + on_init；`--benchmark` 跑 tick 抓运行时错误 |
| 4. 行为集成 | `powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1` | ~8s | 通过 `remote.add_interface("crot", ...)` 断言：生成 / mk 换装（含编号变化）/ 四模式切换 / 港口部署 |

一键跑全部四层：`powershell -ExecutionPolicy Bypass -File tools\test-all.ps1`（约 12 秒，任一层失败即中断）。

前置：本机 Factorio 2.1 路径写在 `tools/test.ps1` 里；层 1/2 需要 `.harness\tools` 下的便携 LuaJIT（没有会自动跳过）。

测试全部在 `.harness/` 里进行（独立 config.ini、mods 目录、一次性存档），
不会写你的 `%APPDATA%\Factorio`，也不会改你真实存档的模组列表。

### 关于第三方测试框架

- [FactorioTest](https://github.com/GlassBricks/FactorioTest)（GlassBricks，mod 名 `Factorio Test`）：`describe/it` + 命令行运行 + 调试适配器集成，但面向 TypeScriptToLua，且需要从 mod 门户拉依赖。本项目用纯 Lua，引入收益不大。
- [FUnit](https://mods.factorio.com/mod/funit)：在游戏内跑测试的 mod，适合手工验证，不适合无人值守。
- [factorio-coverage](https://github.com/justarandomgeek/factorio-coverage)：覆盖率统计，需要测试框架配合。
- 无头确定性检查：同一存档跑两次 `--benchmark` 并比对脚本校验和，可发现会引发 desync 的代码（FkLua 的做法）。

当前项目选择零依赖的三层测试；如果后续要给 AI / 港口写断言式集成测试，最省事的方式是给模组加一个 `remote.add_interface`，再配一个独立的测试 mod。

测试全部在 `.harness/` 里进行（独立 config.ini、mods 目录、一次性存档），
不会写你的 `%APPDATA%\Factorio`，也不会改你真实存档的模组列表。

## 许可

MIT。原始模组 Copyright (c) 2020 Wannie；修改部分 Copyright (c) 2026 TDC。
见 [LICENSE](LICENSE)。
