--[[
  共享 UI 构件（2.1 relative GUI）。

  设计（docs 10.4）：
    - 港口/无人机面板挂在原版窗口右侧：player.gui.relative + GuiAnchor
        * 港口：defines.relative_gui_type.container_gui + name = "crot-drone-port"
        * 无人机：defines.relative_gui_type.spider_vehicle_gui + names = 9 个原型名
      relative 元素不能 force_auto_center，关闭时要在 on_gui_closed 里自己销毁。
    - 指令器/自检面板才用 player.gui.screen。
    - 元素名必须带模块前缀（crot-port- / crot-droneui- / crot-mode- / crot-ui-），
      on_gui_click 靠前缀分派（见交接文档 4.10）。

  只做"画"和"找"，业务状态留在各模块里。
]]

local Models = require("prototypes/config/models")

local UI = {}

-- 四种可切换模式（顺序与指令器面板一致）
UI.MODES = { "follow", "defend", "attack", "patrol" }

-- 文字颜色（LabelStyle.font_color 可写）
UI.COLOR = {
  normal = { r = 0.92, g = 0.94, b = 0.97 },
  muted = { r = 0.64, g = 0.68, b = 0.74 },
  accent = { r = 0.35, g = 0.78, b = 0.90 },
  good = { r = 0.45, g = 0.85, b = 0.50 },
  warn = { r = 0.95, g = 0.80, b = 0.35 },
  bad = { r = 0.95, g = 0.42, b = 0.38 },
}

-- ============================================================
-- 基础构件
-- ============================================================

function UI.label(parent, name, caption, color)
  local element = parent.add({ type = "label", name = name, caption = caption })
  if color then element.style.font_color = color end
  return element
end

function UI.flow(parent, direction)
  return parent.add({ type = "flow", direction = direction or "horizontal" })
end

function UI.separator(parent)
  return parent.add({ type = "line" })
end

function UI.progress(parent, name, value)
  local bar = parent.add({ type = "progressbar", name = name })
  bar.value = math.max(0, math.min(1, value or 0))
  return bar
end

function UI.health_color(ratio)
  if ratio >= 0.66 then return UI.COLOR.good end
  if ratio >= 0.33 then return UI.COLOR.warn end
  return UI.COLOR.bad
end

--- GuiAnchor：name 与 names 二选一
function UI.anchor(gui_type, position, name, names)
  local anchor = { gui = gui_type, position = position }
  if name then anchor.name = name end
  if names then anchor.names = names end
  return anchor
end

--- 自绘窗口标题栏（与原版观感一致）：标题 + 可选帮助/关闭按钮 + 可拖动留白。
--- 用 caption 的原生 frame 无法放按钮，所以窗口本身不要设 caption，改用这里。
--- @param opts table { help = { sprite=, tooltip=, name= }, close = { name= } }
function UI.titlebar(frame, caption, opts)
  opts = opts or {}
  local bar = frame.add({ type = "flow" })
  bar.drag_target = frame
  bar.add({
    type = "label",
    style = "frame_title",
    caption = caption,
    ignored_by_interaction = true,
  })

  if opts.help then
    bar.add({
      type = "sprite",
      name = opts.help.name,
      sprite = opts.help.sprite,
      tooltip = opts.help.tooltip,
    })
  end

  local filler = bar.add({
    type = "empty-widget",
    style = "draggable_space",
    ignored_by_interaction = true,
  })
  filler.style.height = 24
  filler.style.horizontally_stretchable = true

  if opts.close then
    bar.add({
      type = "sprite-button",
      name = opts.close.name,
      style = "frame_action_button",
      sprite = "utility/close",
      tooltip = { "gui.close-instruction" },
    })
  end

  return bar
end

--- 在相对原生窗口的位置建面板；先清掉同名的旧元素
function UI.relative_frame(player, name, caption, anchor)
  UI.close(player, name)
  return player.gui.relative.add({
    type = "frame",
    name = name,
    caption = caption,
    direction = "vertical",
    anchor = anchor,
  })
end

--- 销毁某个玩家身上的面板（relative / screen / left / top 都查，兼容旧版残留）
function UI.close(player, name)
  local roots = { player.gui.relative, player.gui.screen, player.gui.left, player.gui.top }
  for _, root in ipairs(roots) do
    local element = root[name]
    if element then element.destroy() end
  end
end

--- 模式图标按钮组；元素名为 prefix .. mode（on_gui_click 靠它分派）
--- current_mode 的按钮灰显；enabled == false 表示该玩家无权操作
--- modes 可只显示子集；per_row > 1 时用 table 排成多列。
function UI.mode_buttons(parent, prefix, current_mode, enabled, modes, per_row)
  local list = modes or UI.MODES
  local row
  if per_row and per_row > 1 then
    row = parent.add({
      type = "table",
      name = prefix .. "row",
      column_count = per_row,
    })
  else
    row = parent.add({ type = "flow", name = prefix .. "row", direction = "horizontal" })
  end

  for _, mode in ipairs(list) do
    row.add({
      type = "sprite-button",
      name = prefix .. mode,
      sprite = Models.mode_sprite(mode),
      tooltip = { "crot.mode-" .. mode },
      enabled = enabled ~= false and mode ~= current_mode,
    })
  end

  return row
end

--- 一个 "- [值] +" 的步进行；值标签由 value_name 指定，方便刷新
function UI.stepper(parent, value_name, dec_name, inc_name, caption)
  local row = parent.add({ type = "flow", direction = "horizontal" })
  row.add({ type = "button", name = dec_name, caption = "-" })
  row.add({ type = "label", name = value_name, caption = caption })
  row.add({ type = "button", name = inc_name, caption = "+" })
  return row
end

-- ============================================================
-- 自检面板（/crot-ui-selftest）
-- 无头环境没有玩家，GUI 无法自动测试；这个命令让你进游戏一键验证
-- 图标路径、样式与构件会不会在运行时炸掉。
-- ============================================================

function UI.selftest(player)
  local ok, err = pcall(function()
    UI.close(player, "crot-ui-selftest")

    local frame = player.gui.screen.add({
      type = "frame",
      name = "crot-ui-selftest",
      caption = "Combat Robot Legion UI selftest",
      direction = "vertical",
    })
    frame.force_auto_center()

    UI.label(frame, "crot-ui-selftest-hint", { "crot.ui-selftest-hint" }, UI.COLOR.muted)

    local icons = UI.flow(frame)
    for _, mode in ipairs(UI.MODES) do
      icons.add({
        type = "sprite-button",
        name = "crot-ui-selftest-" .. mode,
        sprite = Models.mode_sprite(mode),
        tooltip = { "crot.mode-" .. mode },
      })
    end
    icons.add({
      type = "sprite-button",
      name = "crot-ui-selftest-recall",
      sprite = Models.mode_sprite("recall"),
      tooltip = { "crot.mode-recall" },
    })

    UI.progress(frame, "crot-ui-selftest-bar", 0.66)
    UI.label(frame, "crot-ui-selftest-health", { "crot.drone-health", 66, 100 }, UI.COLOR.bad)

    frame.add({ type = "button", name = "crot-ui-selftest-close", caption = { "crot.ui-close" } })
  end)

  return ok, err
end

function UI.on_gui_click(event)
  local element = event.element
  if not (element and element.valid) then return false end
  if element.name ~= "crot-ui-selftest-close" then return false end

  local player = game.get_player(event.player_index)
  if player and player.valid then UI.close(player, "crot-ui-selftest") end
  return true
end

return UI
