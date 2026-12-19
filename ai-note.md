# AI 开发笔记

> 面向 AI 智能体 / 自动化开发者的踩坑记录。玩家文档见 [docs/](docs/README.md)，这里只记录
> "在这个仓库里怎么干活不会被环境误导"。
>
> 只按"坑"逐条追加，不记录每次会话流水：每条写清 **现象 → 规则**；重复条目合并，
> 过时了就标注"已过时"，不要直接删掉，避免下一个智能体重复踩坑。

## 1. 截图与 UI 验证

### 1.1 `game.take_screenshot` 在本 harness 里不显示 GUI

**现象**：`tools/test-visual.ps1` 用 `--benchmark-graphics` 跑
`game.take_screenshot({ showgui = true })`，生成 `visual-port.png` / `visual-commander.png` /
`visual-patrol.png` 三张图。结果 port 与 commander 两张 **哈希完全相同**，三张都只有地图，
**没有港口面板/指令器面板**。

**原因（现象级结论）**：本 harness 的 benchmark graphics 截图不能可靠包含 GUI；
不清楚是 benchmark 模式、截图时机还是 `showgui` 与 screen GUI 的交互问题。不要把它
当 UI 验收依据。

**规则**：

- 只验证地图/世界渲染（建筑外观、航线、标记）可以继续用 `game.take_screenshot`。
- 验证 GUI（面板存在、结构、位置、按钮状态）优先用 `tools/test-command.ps1` 的
  `remote.call("crot", ...)` 断言；`commander_state()` 会返回 `panel/location/screen_width/screen_height`。
- 必须肉眼确认 UI 时，用**操作系统级截图**（见 1.2），并保证游戏窗口可见、未最小化。
- `game.take_screenshot` 的文件落在 `.harness/write/script-output/`；`test-visual.ps1`
  会再复制到 `.harness/art-preview/`，别去仓库根目录找。
- `tools/test-visual.ps1` 目前的三张截图对 UI 不可信，属于已知限制；真要修，应该改成
  "command 场景 + OS 截图"或研究 benchmark 的 GUI 渲染，而不是继续加 `take_screenshot`。

### 1.2 OS 截图与 DPI / 缩放

Factorio 里有两套坐标，混用会导致面板"贴边贴到屏幕中间"或截图位置错：

| 名称 | 单位 | 说明 |
|---|---|---|
| `player.display_resolution` | 物理像素 | 实际渲染分辨率 |
| `player.display_scale` | 倍数 | GUI 缩放（100% / 150% / 200% …） |
| `frame.location` | 物理像素 | 窗口左上角在屏幕上的位置 |
| `frame.style.width` | GUI 单位 | 面板宽度，不含 GUI 缩放 |

- 右侧贴边：`x = display_resolution.width - panel_width_gui * display_scale`。
- 纵向按比例（如 30%）：直接用物理高度乘比例即可，因为 `frame.location` 也是物理像素。
- OS 截图拿到的是屏幕物理像素；若截图进程没有声明 DPI aware，Windows 会在 150%/200%
  缩放下做坐标虚拟化，截到的区域/尺寸会错。先调用 `SetProcessDPIAware`（或
  `SetProcessDpiAwarenessContext`），或用 `PrintWindow` + `PW_RENDERFULLCONTENT`
  按窗口原生尺寸抓。
- 多显示器：`CopyFromScreen` 默认主屏；游戏在副屏时先用 `GetWindowRect` 找到窗口矩形，
  再按对应 `Screen` 的坐标抓。
- 游戏失焦可能自动暂停，但暂停不影响 UI 渲染；截图进程不需要抢焦点，窗口只要可见即可。

一个最小 PowerShell 例子（主屏）：

```powershell
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System.Runtime.InteropServices;
public class Dpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
"@
[Dpi]::SetProcessDPIAware() | Out-Null

$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
$bmp.Save("shot.png", [System.Drawing.Imaging.ImageFormat]::Png)
```

### 1.3 用 remote 接口断言 UI 时的单位坑

- `commander_state().location` 是**物理像素**。
- `commander_state().screen_width` 被除以 `display_scale`，是 **GUI 单位**（为旧的贴边断言服务）。
- `commander_state().screen_height` 是**物理像素**，专门给"面板纵向位置"断言用。
- 单位混用会写出"在 1080p 通过、4K 200% 失败"的测试；新断言先看单位。

## 2. PowerShell / 环境

### 2.1 含中文的 `.ps1` 必须带 UTF-8 BOM

**现象**：新写的 `tools/test-space-age.ps1` 没有 BOM，内容有中文注释。
Windows PowerShell 5.1 运行时报 `Test-Path : Cannot bind argument to parameter 'Path'
because it is null`，行号与实际文件行号对不上。`Get-Content` 里看到：

```
# 3) 生成一次性存档：data 阶段或 on_init 报错都会以非 0 退出$savePath = Join-Path ...
```

也就是**注释把下一行赋值吞掉了**，`$savePath` 从未定义。

**原因**：PowerShell 5.1 对无 BOM 脚本按 ANSI/GBK 解码；UTF-8 中文的最后一个字节可能
被当成 GBK 双字节的首字节，把行尾 `0x0A` 当作尾字节吃掉，于是下一行拼进注释。

**规则**：

- 含中文的 `.ps1` 一律存成 UTF-8 with BOM；仓库现有脚本多数已有 BOM。
- 新脚本可以用 .NET 补 BOM：

  ```powershell
  $p = (Resolve-Path tools\xxx.ps1).Path
  $text = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
  [IO.File]::WriteAllText($p, $text, [Text.UTF8Encoding]::new($true))
  ```

- 排查技巧：报错行号对不上、`Get-Content` 里两行粘在一起、明明有赋值却报 null，先查 BOM。

### 2.2 运行方式

- 本机不一定有 `pwsh` 在 PATH；统一用 `powershell -NoProfile -ExecutionPolicy Bypass -File tools\xxx.ps1`。
- 脚本未签名，不能用 `& .\tools\xxx.ps1` 直接跑（会报 PSSecurityException）。
- PowerShell 没有 bash 的 `python - <<'PY'` heredoc；写临时 `.py` 文件，或 `python -c "..."`。
- 控制台里中文可能显示成乱码（代码页问题），文件本身是 UTF-8；以 read 工具/编辑器为准。

### 2.3 绝对路径与沙箱

- 曾出现过把 `D:\Projects\FactorioMods\...` 误写成 `D:\ProjectFactorioMods\...`，
  `write`/`edit` 直接报 `[sandbox: file access denied]`。**沙箱报错不一定是权限问题**，
  先核对绝对路径拼写；能用相对路径就用相对路径。
- Factorio 可执行文件在仓库外（`D:\lihao\Downloads\...`），启动它需要 full-access；
  测试脚本会写仓库内 `.harness/`。
- 每个 `pwsh` 调用都是新进程；不要假设上一条命令的 `cd` 或变量还在。

## 3. 测试 harness

### 3.1 实际加载哪些 mod 由 `mod-list.json` 决定

- 每个测试脚本都会重写 `.harness/mods/mod-list.json`。`tools/test.ps1` 只启用
  `base + combat-robot-legion`。
- 所以"测试环境始终加载 Space Age"是**错的**（旧 `docs/README.md` 曾这么写，已修正）。
  SA 兼容必须单独跑 `tools/test-space-age.ps1`。
- Space Age / Quality / Elevated Rails / Recycler 是安装目录 `data/` 里的内置 mod，
  不需要下载；只要在 `mod-list.json` 里 enabled。
- 测试脚本会删 `mod-settings.dat`，所以每次跑都是设置默认值；不要在测试里依赖
  "上一次改过的设置"。

### 3.2 各层能测到什么

| 层 | 能测 | 不能测 |
|---|---|---|
| `test.ps1`（`--create`，约 3s） | data 阶段、原型、`on_init` | 部署/AI/UI/运行时 |
| `test-integration.ps1`（benchmark 1200 tick） | 攻击/防御/移动/巡逻/弹药/港口 6 格容器/召回 | 真实 GUI 外观 |
| `test-stuck.ps1`（benchmark 1800 tick） | 80 架防御者挤成一堆后下达移动：几何侧移脱困必须全部离开，速度贴纸仍恰好一个 | 单机以外的堆叠形状 |
| `test-combat.ps1`（benchmark 3050 tick） | solo/cluster/edge 的交战最小间距、射程带、圈内约束、圈内航点变更次数、清敌返回；flying 场景从石墙圈外飞入圈内守卫点并停稳 | 真实GUI、移动目标弹道、超大规模性能 |
| `test-command.ps1`（`--benchmark-graphics`） | 面板结构/按钮/位置、遥控器选择集、各模式 | 真实屏幕截图（它只做 GUI 断言） |
| `test-visual.ps1` | 世界渲染截图 | 不可靠的 UI 截图 |
| `tools/unittest.ps1`（LuaJIT） | 纯数学、数值合成、UI mock 契约 | Factorio API/真实渲染 |

- 改数值必须同步 `tests/unit/run.lua` 的期望值，否则单测立刻失败。
- `tests/unit/ui_contract.lua` 用最小 GUI/storage mock；新增面板逻辑读取新的全局字段时，
  要么在 mock 里补字段，要么让读取函数容忍 nil（`Capacity.count` 已加
  `storage.crot.count and ...` 兜底），否则契约测试会先崩。
- `data-final-fixes.lua` 的原型自检只检查"原型存在"，不检查数值。
- 需要最终数值表时开 startup `crot-debug-print-balance=true`；测试脚本默认不打印。

## 4. 数值与文档

- **唯一数值源**：`prototypes/config/balance.lua`；面向人的表：`docs/数值对照.md`。
- 改伤害/冷却后，DPS 是派生值，必须重算：
  - `docs/数值对照.md` 1.2 单武器 DPS、单机总 DPS；
  - 6.1 武器位/整机对比、6.2 结论；
  - `locale` 的 MK2/MK3 科技描述（生命/伤害倍数）；
  - `tests/unit/run.lua` 的数值断言。
- **具体案例**：文档把单发伤害/冷却改成 4/6/10（20 tick）、8/12/20（30 tick）、
  12/18/30（40 tick）后，旧 DPS 表仍然是 24/36/54…，按公式实际是 12/18/30、16/24/40、
  18/27/45。**不要直接沿用旧 DPS 表**，否则文档会自相矛盾。
- 部署上限同理：`B.deploy`、文档 1.4 与 2.1 两处表、`tests/unit/run.lua` 的
  `balance/capacity` 要一起改。
- `crot-attack-delay` 默认是 **30 秒**（文档曾写 10）。
- 抗性是原生 percent，`data-final-fixes` 会遍历所有伤害类型；改抗性表要跑单测和集成。

## 5. 设置审计

**方法**：从 `prototypes/config/settings.lua` 提取 `name = "crot-..."`，逐一在
`scripts/`、`prototypes/`、`control.lua`、`data-*.lua` 里搜读取点；再查 locale 和 docs。

- 已确认并删除的死设置：
  - `crot-defence-exclude-list`：从未被读取；防御扫描只查 `force = "enemy"`，排除己方实体无意义。
  - `crot-defender-distance`：从未被读取；AI 用固定 3~6 格跟随编队。
  - `crot-show-mode-icons`：没有模式图标渲染。
  - `crot-dormant-timeout`：没有休眠实现。
  - `crot-global-deploy-budget`：从未被读取。
  - `crot-port-cap-limit-switch`：把全局上限按港口数量均分，语义差、只在面板分母里间接出现；
    换成 `crot-port-deploy-cap`（0 = 不限，面板显示"本港上限"）。
- **不要只看名字/注释判断"有用"**：`grep` 到实际读取点才算；注释里出现名字不算。
- 删除设置要同步：`settings.lua`、`locale/en`、`locale/zh-CN`、docs、
  `/crot-dump-config` 的 `global_names`、`scripts/config.lua` 的旧兜底常量。
- 删除 runtime 设置对旧存档是安全的（旧的 `mod-settings.dat` 条目会被忽略）；
  删除 startup 设置会让读档回到默认值，涉及原型的还要重启。
- locale 里多出来的旧键无害（不会显示），缺键会回落到英文；但 `de`/`ru` 长期不维护，
  不要以它们为准。
- 新增设置要同步：`settings.lua`、locale name/description、`scripts/config.lua` 兜底、
  读取点、docs；需要 UI 显示的还要加面板元素和 UI 契约测试。

## 6. 美术 / 图标

- 港口物品/实体图标 = `graphics/entity/drone-port/drone-port.png` 的 alpha bbox 裁剪，
  居中放到 256×256 **透明画布**（8px 边距），**不要**再套圆角底板。
- 生成逻辑在 `tools/gen-art.py` 的 `port_icon()`；`gen-art.py` 会重写
  `graphics/generated-manifest.txt`。
- **行尾坑**：`Path.write_text()` 在 Windows 默认使用 `os.linesep`，会把 manifest 写成
  CRLF，而仓库里是 LF，导致整文件 diff。用 `open(..., newline="\n")` 固定 LF。
- 验证透明：用 Pillow 检查四角 alpha=0、alpha bbox、非透明像素比例；用 `read_image`
  直接看 PNG。不要只相信"看起来透明"。
- 旧的圆角底板港口图标是历史产物，已替换；如果重新生成后**港口图标**又带底板，说明跑错脚本/用了旧 PNG。
- MK2/MK3 升级科技图标 `crot-drone-upgrade-{2,3}.png` 是**透明、无背景、无方框**的 256px 合成图：
  `gen-art.py` 的 `load_vanilla_drone_icons()` 从本机 Factorio 读取
  `data/base/graphics/icons/{defender,distractor,destroyer}.png`，各裁左侧 64×64 主图层
  （原版图是 120×64 mip 图集，不要拿仓内 `<model>-icon.png` 小地图图标或直接裁 120 全宽）。
  `drone_upgrade_icon()` 把 defender 放顶端、sentry 左下、destroyer 右下排成三角，再在右上角
  叠一个圆形金色向上箭头角标；角标内 2 / 3 个 pips 区分等级。读取路径可用 `FACTORIO_BASE_ICON_DIR` /
  `FACTORIO_EXE` / `FACTORIO_ROOT` 覆盖；找不到源文件会抛错。不要改回底板、方框、居中大箭头或三图横排。
- 最大无人机部署数量的**科技效果图标** `crot-deploy-capacity-effect.png` 由 `deploy_capacity_effect_icon()` 生成：
  原版 `defender.png` 主图层（64px）+ 右下角金色圆圈下标（黑边、金环、深色圆心）。原版 `maximum-following-robots-count`
  的效果图标是 defender + 三个点；替换时必须保留这个“原版防御无人机”底图，只把角标改成单个圆圈。

## 7. 原型 / 兼容

- 原版 `maximum-following-robots-count` 的科技 effects 行固定只显示“最大跟随机器人数”。
  要让本模组的额外部署容量也出现在效果列表，给 `defender` 与 `follower-robot-count-1..5` 的 `effects` 追加
  `{ type = "nothing", icon = ".../crot-deploy-capacity-effect.png", icon_size = 64, effect_description = { key, tostring(amount), tostring(before), tostring(after) } }`
  （key 为 `modifier-description.crot-drone-deploy-capacity` / `...-infinite`）。
  **`effect_description` 的 LocalisedString 参数在原型阶段必须是 string，传 number 会报
  `Value must be a string ... effect_description`**。这条只负责显示，实际值仍必须由
  `scripts/capacity.lua` 计算：`defender.researched` 给基础 +15，`follower-robot-count-1..4.researched` 给
  25 / 30 / 50 / 80，`follower-robot-count-5` 的 completed level = `level - 5` 再 × 100。
- **`LuaTechnology.level` 对 `follower-robot-count-5` 初始就是 5（名字后缀），不是 0**；
  第一次完成无限研究后才是 6。之前直接用 `level * step` 导致未研究就白送 5 级（新地图 deploy limit=500）。
  要算已完成等级必须 `math.max(0, level - 5)`；`researched` 对未研究的 1..4 级是 false，但 `.level` 也是 1..4。
- **科技名以 `-<数字>` 结尾时，Factorio 的本地化查找会自动忽略数字后缀**：
  `crot-drone-upgrade-2/3` 需要的是 `technology-name.crot-drone-upgrade` 与 `technology-description.crot-drone-upgrade`，
  写 `...-2=` 会显示 `Unknown key`。locale 里不能写 `--` 注释，会直接报 `Missing value` 导致 data 阶段失败。
- `nothing.effect_description` 是原型阶段的静态 LocalisedString，没有按 force 当前 `level` 自动算递增区间的占位符；
  所以无限档的 `+100 [+200 → +300]` 只能表示首级累计，别声称它会随已研究等级动态刷新。
- `LuaTechnologyPrototype.icons` 在 runtime 不可读（会报 `doesn't contain key icons`）；
  图标路径由 data 阶段与 `tools/check-assets.ps1` 验证，不要把图标路径断言写进集成测试。

- `surface_conditions = { { property = "gravity", min = 1 } }` 是 base 的通用属性；
  `gravity` surface-property 在 base 就存在，**不引入 Space Age 依赖**，无 DLC 也能加载。
- `LuaSurface.platform` 在无 SA 时是 `nil`，可以在运行时安全判断。
- 港口禁止建在太空平台；手抛胶囊/蓝图落在 platform 上由 `Deploy.reject_on_platform`
  销毁无人机并把胶囊退回投掷者。
- `create_entity` 在 Nauvis 的正常重力下能通过 gravity 条件（集成测试已验证）。
- 新增敌方类型时同步 `scripts/targeting.lua` 的 `COMBAT_ENEMY_TYPES`：
  SA 的 `segmented-unit`（拆毁者）/ `spider-unit`（五足虫）已包含。
- SA 的 `electric-weapons-damage-*` 主要加成 `beam`/`tesla`；本模组电弧用 `electric`
  类别，只有 `laser-weapons-damage-6/7` 与 SA `electric-weapons-damage-3+` 会覆盖。
  这是类别设计，不要为了早期吃科技把电弧改成 `beam`（会同时吃原版 beam 加成）。

## 8. 改名 / 命名空间

- Factorio 的 **mod 文件夹名必须与 `info.json` 的 `name` 一致**；资源路径必须用
  `__<name>__/`，否则 data 阶段报找不到文件。
- 本地仓库目录名不必等于 mod id：DSH 工作区根目录会被运行中的进程占用，`Rename-Item`
  会报 Access denied（子目录可以正常改名）。保持旧仓库目录即可；发布/放进 Factorio
  `mods/` 的文件夹必须用新 id。
- 改 `name` 会让旧存档读不到这个 mod（存档按 mod id 记录）；同时旧蓝图里的实体名如果
  也跟着改会一起失效。只改 `title` 则存档安全，但文件夹/id/资源路径仍是旧名。
- 完整改名的同步清单：`info.json`、顶层文件夹、`prototypes/config/models.lua` 的
  `ICON_ROOT`/港口贴图、`tools/check-assets.ps1` 的 `$prefix`、所有 `tools/test-*.ps1`
  的 `$modName` 与 `mod-list.json`、`tests/*/info.json` 的 `dependencies`、README/docs
  里的路径和标题、LICENSE 的修改声明。
- **不要批量替换内部 `crot-` 前缀**：它已经进入原型名、设置键、locale 键、storage 和
  蓝图；这些是历史命名空间，对玩家不可见。改名只动对外 `name`/`title`/资源命名空间。
- 改 `name` 属于破坏性变更，版本号应至少跨到 `1.0.0`，changelog 写清"旧存档不兼容"。

## 9. 港口库存 / 召回 / 换装

- **`frame[name]` 只查直接子元素**：港口面板的库存格、本港统计、自动按钮都在 flow/table 里，
  刷新时必须用递归 `find_element`；否则面板打开期间 Z 键/机械臂输入、部署/召回后数字永远不变。
- **原生库存过滤器是"每槽一个单一物品"**：没有物品分类/多物品过滤器。6 格任意混放三种胶囊
  只能做动态单槽过滤器（`inventory_type = "with_filters_and_bar"` + 有物品的槽锁定、空槽轮转、
  玩家光标/附近机械臂手持物优先）。普通容器只能"接收后清出"，不要再用。
- **召回不要复用部署投掷物**：部署投掷物落地会 `create-entity` 出无人机，靠
  `on_trigger_created_entity` 的 `event.source` 身份去销毁不可靠，会留下复制无人机。
  用专用投掷物 + `script` 触发效果（`on_script_trigger_effect`），落地只投递胶囊；
  超时/失效时先销毁投掷物再补发。
- **共享巡逻航线的标记必须用点击中心**：`patrol_view.lua` 的圆/序号/连线读 `route.waypoints`；
  不要直接读队长的 `record.waypoints`——那是 `formation_grid_point` 阵列槽位，多选时会偏到左上/右下。
  每架无人机自己的 `record.waypoints` 仍然保存槽位，标记与到达点解耦。
- **换装会改 `unit_number`**：`port.deployed`、`sortie.users`、巡逻航线都要 rekey；
  否则港口统计归零、召回找不到无人机。`record.port_unit_number` 是长期归属，不要在
  `prepare_mode` 里清掉；读档时 `scan_all_ports` 应能按记录反向补齐旧存档的部署表。

## 10. 移动速度 / 蜘蛛机甲

**现象**：1.0.1 三机型共用 `drone-leg`（`initial_movement_speed = 100`、
`movement_acceleration = 100`），README 写“0.06 格/tick”，但实测三机型同为
0.2269 格/tick（≈13.6 格/秒、49 km/h）。

**原因（2.1 实测）**：
- `spider-vehicle` 原型没有 `movement_speed` / `acceleration`；`braking_force` /
  `friction_force` / `weight` 不影响蜘蛛巡航速度。
- `spider-leg` 的 `initial_movement_speed` / `movement_acceleration` 只影响落脚动画；
  **但 `stretch_force_scalar` 会改变起步推力，也会小幅抬高巡航速度**
  （实测 0.01 → 0.2 时 defender 稳态 0.1588 → 0.1660，+4.5%）。旧笔记说它“只影响动画”是错的。
- 0.06 / 0.03 是原版 `create_spidertron` 写进腿的参数，**不是机体速度**。

**规则（1.0.6 现状）**：
- **三机型统一 1.00，不再按机型降速**：`balance.speed_modifier = {1.00,1.00,1.00}`。
  1.0.6 实测三机型稳态同为 0.2268 格/tick（13.61 格/秒），原速冻结；
  用户已明确不再改速度来治卡位，卡住改用几何脱困/走位处理。
- 分档机制仍保留为**隐藏贴纸的 `vehicle_speed_modifier`**（直接缩放载具速度，实测线性）：
  `prototypes/stickers.lua` 每机型一个 sticker，`scripts/speed.lua` 在生成/维护/换装时
  保证每架恰好一个本机型贴纸（只动 `crot-drone-speed-` 前缀的贴纸，不碰其它 mod）。
  保留三种贴纸名以兼容旧存档；它们当前数值相同。
- **不要用装备网格 + `movement_bonus`**：装备会随蓝图复制（blueprint 实体内含
  `grid` / `items`），蓝图施工会等待隐藏装备物品，等于让无人机蓝图失效。
  贴纸是运行时实体，不进蓝图、不耗电、玩家看不到。
- 引擎推力有下限：`vehicle_speed_modifier` ≈0.60 及以下时部分短距离目标完全推不动
  （实测 0.60 在 17 格巡逻目标上速度恒为 0、0.70 正常；0.55 连远目标都不动）。
  【已过时：旧的 70/85/100% 分档方案】历史上曾据此设最慢档 0.70，但下一段的现场反馈证明仍会卡；
  1.0.6 已统一为 1.00，不要再恢复这些档位。
- **【历史诊断，1.0.6 已改方案】0.70 在密集堆叠时会卡死**（2.1 实测）：80 架防御者挤在同一
  防御锚点后下达 move，只有 11 架能走、69 架恒不动；哨兵0.85全走。原因是引擎起步推力不足。
  旧兜底是摘贴纸，1.0.6 已删除 `Speed.strip`：摘 1.00 贴纸没有任何效果。
- **1.0.6 现行兜底是几何脱困**：`maybe_unstick` 连续90 tick无位移后向目的地法向侧移约4格
  （`unstick_escape_ticks=60`，期间忽略原目标），连续失败轮换 ±90°/180°/±45° 并翻倍冷却。
  **无人机是飞行单位，只与同类互撞，不受建筑/围墙阻挡**；不要加建筑碰撞层或“被挡住就驻停”的逻辑。
  回归：`tools/test-stuck.ps1`（拥挤侧移）与 `tools/test-combat.ps1`（flying：从石墙圈外飞入圈内守卫点）。
  教训：曾把石墙圈内机体到达时的正常滑行误判为“被墙挡住”并加过 `defend_rest`；已删除，不要恢复。
- 测速用 `tools/test-speed.ps1`（`-Baseline` 只看数字）：独立测试 mod 逐 tick 读
  `LuaEntity.speed`（只读、格/tick），汇总 max / steady（后 40% 均值）/ t50 / t90；
  目标写在 `tests/speed/zz_crot_speed/control.lua` 的 `TARGETS`（±8%），
  `--benchmark-ticks N` 只跑 tick 0..N-1，所以汇总点 840 必须小于 N=900。
  1.0.6 起 TARGETS 三机型都为 0.2268，断言最大/最小稳态比 ≤1.03，而不是速度递增。
- 改速度要同步：`balance.speed_modifier`、测速 TARGETS、`docs/数值对照` §1.4、README、
  changelog；`tools/test-all.ps1` 已包含测速层（在冒烟之后）。
- 旧存档/蓝图：贴纸原型名不能随便删（旧存档里已挂的贴纸会变未知原型）；
  `Speed.ensure` 会在登记/维护/换装后补/换贴纸，`Deploy.tick` 会兜底旧存档。
- 改完必须跑 `tools/test-command.ps1`：它覆盖 17 格巡逻与 12 格盘旋，
  是“推力下限”最先暴露的场景（integration 的 35 格移动反而能过）。

## 11. 跟随模式与引擎 follow_target

**现象**：follow 模式的无人机完全不动，停在原地；`drone_state().mode == "follow"`，
但距离玩家一直不变。

**原因（2.1 实测）**：`LuaEntity.follow_target` 与脚本的 `autopilot_destination` 互斥。
给 `autopilot_destination` 赋值（**包括写 `nil`**）会立刻清掉 `follow_target`。
旧 `resume_follow` 在挂上 target/offset 后写了 `entity.autopilot_destination = nil`，
把刚挂上的跟随目标清空，于是每轮 AI 都在“挂上 → 清掉”循环，引擎跟随永远不动。

**规则**：

- 引擎跟随期间（follow 模式和平时期）**不要写 `autopilot_destination`**，移动完全交给
  `follow_target`；交战时脚本写 `autopilot_destination` 会自然清掉 `follow_target`
  （这正是想要的），脱战后 `resume_follow` 再挂上。
- 写 `follow_target` 时引擎会重新随机化 `follow_offset`，所以恢复跟随必须
  **先写 target、再写 offset**；offset 写 `{x=,y=}` 有效（半径用
  `Runtime.follow_formation_min/max`，默认 3~6 格）。读取回来的表示可能是
  `[1]/[2]` 而不是 `.x/.y`，测试只断言非 nil。
- 目标被外部清掉/换人（角色重生等）时，`update_follow` 的
  `entity.follow_target ~= player.character` 会在下一轮重新挂上，不要去掉这个兜底判断。
- **测试坑**：`--benchmark`（无头）没有玩家对象；`--benchmark-graphics` 有玩家但没角色，
  `player.create_character()` 会报 "Can't set character for non player with non god controller"。
  先 `player.set_controller({ type = defines.controllers.god })` 再 `create_character()`。
  跟随回归在 `tools/test-command.ps1`（real character + `player_index=1` 的自有无人机，
  断言 `entity.follow_target` 非 nil、玩家移动后重新靠近、超距转防御）；
  没有角色时旧测试会静默跳过整段跟随场景，所以必须显式 `check(player.character)`。
- **远程/地图视角的坑（2.1 实测）**：按 M 后 `player.position` 会变成镜头中心（可被
  `set_controller{type=remote, position=...}` 移到几百格外），`player.physical_position`
  和 `player.character.position` 才是角色真实位置。`player.physical_surface_index`
  同样不随镜头跨地表改变。跟随距离、编队点、敌缓存中心都必须读物理位置；否则只是
  平移地图就会把跟随机误转防御。`test-command.ps1` 已覆盖“镜头 350 格仍跟随”和
  “角色真实瞬移 250 格仍转防御”两段。

## 12. 索敌 / 环境伤害 / 地图红点

### 12.1 `fire` 是不可攻击的效果实体，别把"受伤"当成"进入交战"

**现象**：玩家反馈无人机一直"攻击" Rampant 的酸液/火焰，巡逻也不走了。

**原因（2.1 实测，Rampant, fixed 2.03.08）**：

- 酸液/火焰都是 `type = "fire"`：`LuaEntity.health = nil`、`max_health = 0`、
  `flags` 含 `not-on-map`。引擎规则是"health 为 0 的实体不可攻击"，所以无人机
  **并没有对火堆开火**，火堆也进不了引擎的自动索敌目标。
- 但火的 `on_damage_tick_effect` 会持续伤害无人机，`on_entity_damaged` 的 `event.cause`
  是**空/无效**；喷吐弹丸的伤害则被引擎归到射手单位上（cause = unit）。
  `LuaEntity.shooting_target` 对 `spider-vehicle` **不可读**（pcall 失败），不能用它调试索敌。
- 旧 `AI.on_entity_damaged` 无条件 `engaged_until = now + disengage_ticks`：站在酸火里
  每 10 tick 被刷新一次 → 永远"交战中"，巡逻暂停并绕 `combat_origin` 盘旋，看起来像在攻击火。

**规则**：

- 目标统一过 `Targeting.is_valid_target`（类型集合 + `force = "enemy"` + `health > 0` +
  `not entity.has_flag("not-on-map")`）；`is_combat_source(cause)` 用于"被打了算不算交战"。
- **不要**把 `on_entity_damaged` 当成"进入交战"的信号；受伤只用于强制一次局部扫描
  （有节流），交战计时只由 `threat_of` 找到真实敌人后刷新。
- 验证工具：`tools/test-probe.ps1` + `tests/probe/zz_crot_probe`（需要本机
  `%APPDATA%\Factorio\mods\RampantFixed_*.zip` / `WaterTurret-revived_*.zip`，缺失时跳过对应场景）。
  它打印 `vehicle_automatic_targeting_parameters`、`on_entity_damaged` 的 cause、
  各类效果实体的 health/flags、WaterTurret 代理实体，并在 `.harness/write/script-output/` 出截图。
- 集成回归：`tests/integration` 的 "environmental fire must not count as combat engagement"
  （原版 `fire-flame` 会烧到无人机但 `engaged` 必须为 false）。

### 12.2 低缩放下无人机旁边的红色 1×1 方块：两个来源

**现象**：无人机在空旷处移动时，小地图/地图上每架旁边出现 1×1 红方块；放大后原地什么都没有。

**来源 A（引擎行为，不是 mod 的 bug）：隐藏蜘蛛腿的 chart 方块**

- `spider-leg` 是隐藏实体、没有可用的势力关系；图表不认它的 `friendly_map_color` /
  `enemy_map_color`，用 chart 默认色 `data/core/prototypes/utility-constants.lua` 的
  `chart.default_enemy_color = {1, 0.1, 0.1}` → 渲染 `(255, 25, 25)`。
- 位置 = 腿的落点（`base_position_selection_distance = 6`，距机体 2~6 格），
  每架一条腿 → 方块数 ≈ 无人机数（落在机体图标下面的看不到）。
- 排查：对截图里的方块坐标和无人机图标中心做最近距离统计（实测全部 1.9~5.1 格），
  再对颜色。**不要只看"红色 + 会动"就判断成敌人。**
- 修复：`drone-leg` 同时设 `"not-on-map"` + 透明 `map_color` + 0 尺寸 `selection_box`
  （`friendly_map_color` / `enemy_map_color` 单独设透明不够）。集成测试有断言。

**来源 B：WaterTurret 的火焰代理实体（会让无人机"攻击酸液/火焰"）**

- `WaterTurret-revived` 给每个 `fire` 原型挂 `created_effect`，在火焰/酸液位置生成
  `WT-fire-dummy` / `WT-acid-dummy`（**type = combat-robot**，复制自原版 defender），
  并把 `WT-fire-dummy` 势力设为玩家势力的**敌人**（`set_cease_fire(false)`）。
- 我们的无人机 gun 是引擎自动索敌：会把敌人势力的 combat-robot 当目标 →
  对着火堆持续开火；代理对非水/灭火伤害 100% 免疫 → 打不掉。代理还会在地图上
  画成 1×1 方块（`not_on_map=true` 对 combat-robot 的 chart 绘制无效）。
- 修复（`data-final-fixes.lua`）：`WT-fire-dummy` / `WT-acid-dummy` 设
  `is_military_target = false`（单位/载具的自动索敌会跳过）+ 透明地图颜色。
  WaterTurret 自己的水/灭火炮塔靠 `attack_target_mask` 索敌，不受影响。
- 验证：`tools/test-probe.ps1` 会加载 WaterTurret 并打印 `WT-*-dummy` 的 force/health；
  打补丁前 `on_entity_damaged` 里有大量 `cause=defender-unit(spider-vehicle)`，
  打补丁后为 0。

### 12.3 `game.take_screenshot` 拍不到 chart 渲染

- `take_screenshot`（含 `player` / `remote` controller / `zoom`）只渲染世界，不渲染地图视图
  （地图图标、1×1 方块）。benchmark 的相机也不吃 `player.set_controller(remote)` + `player.zoom`。
- 要看 chart 渲染只能用**真实窗口截图**：`PrintWindow(PW_RENDERFULLCONTENT)` 能抓到游戏窗口
  （包括 GUI），但 `--benchmark-graphics` 需要窗口处于前台才持续渲染；正常启动会被
  "User login" 对话框和主菜单挡住，点击注入在这套环境里不可靠。
- 结论：这类"最小地图标"问题优先用玩家截图做几何/颜色反推，或者让玩家验证修复。

### 12.4 胶囊投掷的 `on_trigger_created_entity.source` 是 character，不是投掷物

**现象**：设置"新机：默认模式 = 防御"，手抛胶囊出来的无人机仍然是跟随（且没有机主）。

**原因（2.1 实测）**：`event.entity`（新无人机）没有 `last_user`；`event.source` 是
**投掷者的 character**（`type = "character"`），它也没有 `last_user`。旧代码只查
`entity.last_user` → `source.last_user`，结果 `user = nil`，`apply_spawn_mode` /
`M.apply_mode` / 机主登记全部跳过。

**规则**：

- 解析顺序：`entity.last_user` → `source.last_user` → `source.type == "character" and source.player`。
- `on_built_entity` 路径补 `event.player_index` 兜底（手动建造/部分蓝图）。
- 测试钩子：`remote.call("crot", "debug_set_default_mode", "defend")`——per-user 设置
  只能由定义它的模组修改，测试 mod 直接写 `player.mod_settings` 会报
  "Settings can only be changed by the owning player or the mod that made the setting."
- 回归：`tools/test-command.ps1` 用真实 `player.use_from_cursor(capsule)` 投掷，
  随后断言新机 `mode == "defend"`。

### 12.5 外来蜘蛛遥控器：清选择集不够，事件当刻还要撤销引擎移动

**现象**：`allow_remote_driving = false` 且每 tick 清 `player.spidertron_remote_selection`
之后，玩家手持原版（或其它 mod 的）`spidertron-remote` 仍能在右键时把本模组无人机
派出。实测发现：光标可以真的持有原版 `spidertron-remote`（`cursor_stack.set_stack`
在 `--benchmark-graphics` 有效），此时 `spidertron_remote_selection` 仍可被读取和清空；
但引擎在派发 `on_player_used_spidertron_remote` **之前**就已把 `autopilot_destination`
写到点击点，等下一个 `on_tick` guard 已经晚了一拍（其它 mod 的 handler 也可能已读选择集）。

**规则**：

- 保持 9 个实体 `allow_remote_driving = false`，但把它只当第一道闸。
- `on_player_used_spidertron_remote` 必须只注册**一个** dispatcher（同一 mod 对同一事件
  再 `script.on_event` 会覆盖前一个）：本模组指令器交给 `Commander`；其它来源交给
  `CompatSP.on_player_used_spidertron_remote` 立即撤销引擎刚写的临时移动。
- 撤销时：跟随模式先 `autopilot_destination = nil` 再重挂真机主的 `follow_target`；
  其它模式把 `autopilot_destination` 还原为 `record.last_destination`（没有则 nil），
  不要打断到等待下一次 AI 分桶。
- 每 tick `guard_remote_selection` 仍然要做，而且剔除时也撤销这些机体的临时引擎命令。
- **测试坑**：`on_player_used_spidertron_remote` 不能被 `script.raise_event` 触发
  （2.1 报 `can't be raised through script`）。`control.lua` 暴露
  `remote.call("crot", "debug_use_spidertron_remote", x, y)`，它调用与 `script.on_event`
  完全相同的 dispatcher；测试先给实体写一个模拟引擎目标，再调它并断言目标被还原。
- Rampant Fixed 的内部 mod id 是 **`RampantFixed`**（`mods` 表键名/文件名前缀），不是
  `rampant-fixed`。设置默认值在 `prototypes/config/difficulty.lua` 里做纯函数并用
  `tests/unit/difficulty.lua` 覆盖；真实启用 zip 跑 `--create` 后读
  `settings.startup["crot-difficulty-tier"].value` 应为 `"3"`。
