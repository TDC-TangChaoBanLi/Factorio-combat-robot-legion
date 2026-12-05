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

前置：本机 Factorio 2.1 安装路径写在 `tools/test.ps1` 里（默认 `e:\games\steam\...`）。

```powershell
# 0.2 秒语法预筛（需要 .harness\tools 下有 luajit.exe，没有则自动跳过）
powershell -ExecutionPolicy Bypass -File tools\check.ps1

# 用 Factorio 本体做权威验证：data 阶段 + on_init，出错即退出码非 0
powershell -ExecutionPolicy Bypass -File tools\test.ps1
powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Save debug.zip
```

测试全部在 `.harness/` 里进行（独立 config.ini、mods 目录、一次性存档），
不会写你的 `%APPDATA%\Factorio`，也不会改你真实存档的模组列表。

## 许可

MIT。原始模组 Copyright (c) 2020 Wannie；修改部分 Copyright (c) 2026 TDC。
见 [LICENSE](LICENSE)。
