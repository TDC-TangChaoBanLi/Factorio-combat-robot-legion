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

data:extend(sprites)
