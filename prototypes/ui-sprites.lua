--[[
  GUI 用的 sprite 原型。

  为什么必须要有：
    GUI 元素的 `sprite` 只接受 SpritePath —— 要么是 data 阶段声明过的 sprite 原型名，
    要么是 "file/..." 形式。直接写 `__mod__/graphics/...png` 会报 "Unknown sprite"
    （本轮港口面板崩溃的原因）。

  这些图标只给 GUI 按钮用，不参与任何原型图标，所以单独声明 sprite 原型最省。
]]

local Models = require("config/models")

local MODE_NAMES = { "follow", "defend", "attack", "patrol", "recall" }

local sprites = {}
for _, mode in ipairs(MODE_NAMES) do
  sprites[#sprites + 1] = {
    type = "sprite",
    name = Models.mode_sprite(mode),
    filename = Models.mode_icon(mode),
    width = 32,
    height = 32,
    priority = "extra-high",
    flags = { "gui-icon" },
  }
end

-- 指令器鼠标光标：十字准星。手持物品本身显示原版蜘蛛遥控器图标，
-- 两者组合成"十字 + 遥控器图标"，与原版蜘蛛机甲遥控器一致。
-- 不要用 system_cursor：它在本机表现为系统箭头，必须用图像光标。
sprites[#sprites + 1] = {
  type = "mouse-cursor",
  name = "crot-commander-cursor",
  filename = "__core__/graphics/cross-select-x32.png",
  hot_pixel_x = 16,
  hot_pixel_y = 16,
}

-- 原版 question-mark 信号图标（120×64 的 mip 条带，第一格 64×64）。
-- GUI 里缩到 25.6px，作为 help sprite 而不是带背景的大按钮。
sprites[#sprites + 1] = {
  type = "sprite",
  name = Models.HELP_SPRITE,
  filename = "__base__/graphics/icons/signal/signal-question-mark.png",
  width = 64,
  height = 64,
  mipmap_count = 1,
  scale = 0.4,
  priority = "extra-high",
  flags = { "gui-icon" },
}

data:extend(sprites)
