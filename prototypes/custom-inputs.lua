--[[
  指令器默认快捷键：Shift+Alt+A。
  和快捷栏按钮一样，只在研究 defender 后由 on_lua_shortcut 发放到光标。
  不设为 spawn-item：那样会绕过科技门槛，也无法复用发放逻辑。
]]

data:extend({
  {
    type = "custom-input",
    name = "give-crot-drone-commander",
    key_sequence = "SHIFT + ALT + A",
    block_modifiers = true,
    consuming = "game-only",
    action = "lua",
  },
})
