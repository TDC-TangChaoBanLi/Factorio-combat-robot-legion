--[[
  快捷栏工具（仿原版蜘蛛机甲遥控器）：
  不提供配方/物品库存，研究 defender 后快捷栏出现按钮；
  点一下把 only-in-cursor 的指令器生成到光标，用来左键/框选无人机。
]]

local Models = require("config/models")

data:extend({
  {
    type = "shortcut",
    name = "give-crot-drone-commander",
    order = "e[crot-drone-commander]",
    -- 用 lua 而不是 spawn-item：避免原版给 spidertron-remote 物品自动拼接
    -- 一长串"手持时"蜘蛛机甲操作提示；按钮由 on_lua_shortcut 发放，
    -- Shift+Alt+A 由同名 custom-input 的 CustomInputEvent 发放。
    action = "lua",
    localised_name = { "shortcut.crot-drone-commander" },
    localised_description = { "shortcut-description.crot-drone-commander" },
    associated_control_input = "give-crot-drone-commander",
    technology_to_unlock = "defender",
    unavailable_until_unlocked = true,
    icon = Models.icon("crot-commander-icon.png"),
    icon_size = 64,
    small_icon = Models.icon("crot-commander-icon.png"),
    small_icon_size = 64,
  },
})
