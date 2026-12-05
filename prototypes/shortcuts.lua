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
    action = "spawn-item",
    localised_name = { "shortcut.crot-drone-commander" },
    technology_to_unlock = "defender",
    unavailable_until_unlocked = true,
    item_to_spawn = Models.COMMANDER,
    icon = "__base__/graphics/icons/shortcut-toolbar/mip/artillery-targeting-remote-x56.png",
    icon_size = 56,
    small_icon = "__base__/graphics/icons/shortcut-toolbar/mip/artillery-targeting-remote-x24.png",
    small_icon_size = 24,
  },
})
