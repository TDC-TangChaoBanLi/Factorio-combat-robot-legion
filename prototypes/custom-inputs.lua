--[[
  指令器默认快捷键：Shift+Alt+A。
  只在研究 defender 后发放到光标。action="lua" 会触发同名 CustomInputEvent，
  由 control.lua 的 script.on_event("give-crot-drone-commander") 处理。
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
