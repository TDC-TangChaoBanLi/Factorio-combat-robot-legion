--[[
  UI 渲染契约测试（LuaJIT + 手写 GUI mock）。

  为什么需要它：无头 Factorio 没有玩家，on_gui_opened / relative GUI 这些路径
  在真机测试里跑不到；但"渲染函数里写错变量名 / 少了 nil 判断"是最常见的失误。
  这里用 dot-call 风格的 mock 元素执行 UI / 无人机面板 / 港口面板的 render，
  至少保证：元素名、按钮语义（当前模式灰显、非机主禁用）、图标路径与面板结构。

  它不能替代进游戏检查（relative 锚点、样式、实际观感仍要人工验证）。

  用法：由 tests/unit/run.lua 调用，返回失败数。
]]

local Spec = require("tests.unit.spec")

local M = {}

-- ---------------------------------------------------------------- GUI mock
local function new_element(name)
  local element = {
    name = name or "",
    valid = true,
    style = {},
    value = 0,
    children = {},
  }

  function element.add(spec)
    if not spec then error("add() called without a spec") end
    local child = new_element(spec.name)
    child.spec = spec
    element.children[#element.children + 1] = child
    if spec.name and spec.name ~= "" then element[spec.name] = child end
    return child
  end

  function element.clear()
    for _, child in ipairs(element.children) do
      for key, value in pairs(element) do
        if value == child then element[key] = nil end
      end
    end
    element.children = {}
  end

  function element.destroy() end
  function element.force_auto_center() end

  return element
end

local function find(element, name)
  if element[name] then return element[name] end
  for _, child in ipairs(element.children) do
    local found = find(child, name)
    if found then return found end
  end
  return nil
end

local function make_player(index, force_name)
  return {
    valid = true,
    index = index,
    connected = true,
    force = { name = force_name or "player" },
    gui = { relative = new_element("relative"), screen = new_element("screen") },
    mod_settings = {},
    print = function() end,
  }
end

-- ---------------------------------------------------------------- run
function M.run()
  local T = Spec.new("ui/contract")

  local player = make_player(1)
  local other_player = make_player(2)

  local entity = {
    valid = true,
    name = "defender-unit",
    unit_number = 10,
    health = 160,
    max_health = 240,
    position = { x = 0, y = 0 },
    localised_name = "Defender Unit",
  }

  local record = {
    unit_number = 10,
    group_key = "0|1",
    model = "defender",
    mk = "mk1",
    mode = "attack",
    attack_gather = nil,
    attack_committed = false,
    waypoints = {},
    patrol_active = false,
    player_index = 0,       -- 港口/无人主编组：同势力即可操作
    force_name = "player",
  }

  local force = {
    name = "player",
    technologies = {},
    maximum_following_robot_count = 0,
  }

  -- 港口 6 格可过滤容器（2 排 × 3 格）
  local inventory = {}
  for i = 1, 6 do inventory[i] = { valid_for_read = false } end
  inventory.supports_filters = function() return false end
  inventory.get_filter = function() return nil end
  inventory.insert = function() return 0 end
  inventory.remove = function() return 0 end

  local port = {
    unit_number = 99,
    entity = {
      valid = true,
      force = force,
      unit_number = 99,
      name = "crot-drone-port",
      position = { x = 0, y = 0 },
      surface = { index = 1 },
      get_inventory = function() return inventory end,
    },
    mode = "defend",
    attack_gather = 7,
    auto_deploy = true,
    deployed = {},
    next_tick = 0,
    stock_sig = nil,
  }

  -- 保存并替换全局环境（模块在函数体内通过全局名访问它们）
  local previous = {
    settings = settings,
    storage = storage,
    game = game,
    defines = defines,
  }

  settings = { global = {}, startup = {} }
  storage = { crot = { drone = { [10] = record }, group = {}, ui = {}, port = { [99] = port } } }
  game = { players = { [1] = player, [2] = other_player }, get_player = function() return player end, tick = 0 }
  defines = {
    inventory = { chest = 1, spider_ammo = 2 },
    relative_gui_type = { container_gui = 1, spider_vehicle_gui = 2 },
    relative_gui_position = { left = 1, right = 2, top = 3, bottom = 4 },
  }

  local ok, err = pcall(function()
    local UI = require("scripts/ui")
    local DronePanel = require("scripts/drone_panel")
    local DronePort = require("scripts/drone_port")

    -- anchor 结构
    local anchor = UI.anchor(defines.relative_gui_type.container_gui,
      defines.relative_gui_position.right, "crot-drone-port", nil)
    T:eq(anchor.gui, 1, "port anchor gui type")
    T:eq(anchor.position, 2, "port anchor position")
    T:eq(anchor.name, "crot-drone-port", "port anchor name")

    local drone_anchor = UI.anchor(2, 2, nil, { "a-unit", "b-unit" })
    T:eq(drone_anchor.names[1], "a-unit", "drone anchor names")
    T:eq(drone_anchor.name, nil, "drone anchor uses names only")

    -- 无人机面板
    local frame = new_element("frame")
    DronePanel.render(frame, player, record, entity)
    T:truthy(find(frame, "crot-droneui-mode"), "drone mode label")
    T:truthy(find(frame, "crot-droneui-health"), "drone health label")
    T:truthy(find(frame, "crot-droneui-bar"), "drone health bar")
    T:truthy(find(frame, "crot-droneui-weapons-heading"), "drone weapons heading")
    T:truthy(find(frame, "crot-droneui-weapon-mg"), "drone weapon row")
    T:truthy(find(frame, "crot-droneui-gather"), "drone gather label (attack mode)")
    T:truthy(find(frame, "crot-droneui-ammo-note"), "drone read-only note")
    T:truthy(find(frame, "crot-droneui-close"), "drone close button")
    T:eq(find(frame, "crot-droneui-mode-attack").spec.enabled, false, "current mode disabled")
    T:eq(find(frame, "crot-droneui-mode-follow").spec.enabled, true, "other mode enabled")
    T:truthy(find(frame, "crot-droneui-mode-follow").spec.sprite:find("crot%-mode%-follow"),
      "mode sprite path")

    -- 非机主：按钮禁用
    record.player_index = 5
    local frame2 = new_element("frame")
    DronePanel.render(frame2, other_player, record, entity)
    T:truthy(find(frame2, "crot-droneui-owner"), "non-owner warning")
    T:eq(find(frame2, "crot-droneui-mode-follow").spec.enabled, false, "non-owner buttons disabled")
    record.player_index = 0

    -- 攻击目标计数 / 防御半径 / 移动模式标签
    record.sortie = { targets = { 1, 2, 3 } }
    record.attack_done = false
    local frame_attack = new_element("frame")
    DronePanel.render(frame_attack, player, record, entity)
    T:truthy(find(frame_attack, "crot-droneui-attack-remaining"), "attack remaining label")
    record.attack_done = true
    local frame_done = new_element("frame")
    DronePanel.render(frame_done, player, record, entity)
    T:truthy(find(frame_done, "crot-droneui-attack-done"), "attack done label")
    record.attack_done = false
    record.sortie = nil

    record.mode = "defend"
    local frame_defend = new_element("frame")
    DronePanel.render(frame_defend, player, record, entity)
    T:truthy(find(frame_defend, "crot-droneui-defend-radius"), "defend radius label")

    record.mode = "move"
    local frame_move = new_element("frame")
    DronePanel.render(frame_move, player, record, entity)
    T:truthy(find(frame_move, "crot-droneui-move"), "move mode label")
    record.mode = "attack"

    -- 港口面板：6 格容器、部署统计、两种模式、集结输入、标题栏关闭
    local port_frame = new_element("frame")
    DronePort.render(port_frame, player, port)
    T:truthy(find(port_frame, "crot-port-deployed"), "port deployed label")
    T:truthy(find(port_frame, "crot-port-bar"), "port progress bar")
    T:truthy(find(port_frame, "crot-port-stock"), "port stock grid")
    for i = 1, 6 do
      T:truthy(find(port_frame, "crot-port-slot-" .. i), "port slot " .. i)
    end
    T:eq(#find(port_frame, "crot-port-stock").children, 6, "port has exactly 6 stock slots")
    T:truthy(find(port_frame, "crot-port-stats"), "port deployed stats")
    T:truthy(find(port_frame, "crot-port-stats-cap"), "port deploy cap label")
    T:truthy(find(port_frame, "crot-port-stat-defender"), "port defender stat")
    T:truthy(find(port_frame, "crot-port-stat-sentry"), "port sentry stat")
    T:truthy(find(port_frame, "crot-port-stat-destroyer"), "port destroyer stat")
    T:truthy(find(port_frame, "crot-port-stat-other"), "port other stat")
    T:truthy(find(port_frame, "crot-port-gather-heading"), "port gather heading")
    T:truthy(find(port_frame, "crot-port-gather-input"), "port gather input")
    T:truthy(find(port_frame, "crot-port-gather-confirm"), "port gather confirm")
    T:truthy(find(port_frame, "crot-port-gather-default"), "port gather default")
    T:truthy(find(port_frame, "crot-port-recall"), "port recall button")
    T:truthy(find(port_frame, "crot-port-close"), "port titlebar close button")
    T:eq(find(port_frame, "crot-port-store"), nil, "port store button removed")
    T:eq(find(port_frame, "crot-port-take"), nil, "port take button removed")
    T:eq(find(port_frame, "crot-port-radius-value"), nil, "port radius setting removed")
    T:eq(find(port_frame, "crot-port-filter-hint"), nil, "port filter hint removed")
    T:eq(find(port_frame, "crot-port-mode-follow"), nil, "port only offers defend/attack")
    T:eq(find(port_frame, "crot-port-mode-patrol"), nil, "port has no patrol mode")
    T:eq(find(port_frame, "crot-port-mode-defend").spec.enabled, false, "port current mode disabled")
    T:eq(find(port_frame, "crot-port-mode-attack").spec.enabled, true, "port attack mode enabled")

    -- 动态刷新回归：update_dynamic 必须递归查找嵌套控件（frame[name] 只查直接子元素）。
    -- 否则面板打开期间 Z 键/机械臂放入胶囊、部署/召回后数字都不会变。
    port_frame.name = "crot-port-ui"
    player.gui.screen["crot-port-ui"] = port_frame
    storage.crot.ui[1] = { kind = "port", unit_number = 99 }
    storage.crot.drone[42] = { unit_number = 42, model = "defender" }
    port.deployed[42] = { valid = true }
    inventory[1] = {
      valid_for_read = true,
      name = "defender-unit-capsule",
      count = 3,
      quality = { name = "normal" },
    }
    DronePort.refresh_ui()
    T:eq(find(port_frame, "crot-port-slot-1").spec.number, 3, "port slot count refreshes")
    T:eq(find(port_frame, "crot-port-stock-heading").caption[2], 1,
      "port used slot count refreshes")
    T:eq(find(port_frame, "crot-port-stat-defender").caption[3], "1",
      "port defender stat refreshes")
    T:eq(find(port_frame, "crot-port-stat-total").caption[2], 1,
      "port total deployed count refreshes")
    storage.crot.ui[1] = nil

    -- 港口面板必须注册为 player.opened：E/Esc 和"打开其它容器"都会先关掉它，
    -- 否则原版会把玩家背包一并弹出来，面板只能用 × 关闭。
    DronePort.open(other_player, port)
    T:eq(other_player.opened, other_player.gui.screen["crot-port-ui"],
      "port panel must register itself as player.opened")
    DronePort.close(other_player)
    T:eq(other_player.opened, nil, "port close must clear player.opened")

    -- /crot-ui-selftest 构件
    T:truthy(UI.selftest(player), "UI selftest runs")
    T:truthy(player.gui.screen["crot-ui-selftest"], "selftest frame created")
  end)

  if not ok then
    T:eq("error: " .. tostring(err), "no error", "UI render contract")
  end

  -- 还原全局
  settings = previous.settings
  storage = previous.storage
  game = previous.game
  defines = previous.defines

  -- 让后续测试拿到干净的模块缓存（这些模块持有对旧全局的引用没关系，
  -- 但避免不同测试之间复用 mock 过的状态）
  package.loaded["scripts/ui"] = nil
  package.loaded["scripts/drone_panel"] = nil
  package.loaded["scripts/drone_port"] = nil

  return T:report()
end

return M
