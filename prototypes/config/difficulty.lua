--[[
  难度档的纯逻辑（settings 阶段可调用；不访问 data/settings 全局，方便单测）。

  启用 Rampant 系列时默认采用困难档 3。注意 Rampant, fixed 的内部 mod id 是
  RampantFixed（没有连字符、F 大写），不是它在 mod portal 上的标题或旧猜测的
  "rampant-fixed"。同时保留对旧 id 的兼容，避免已有分支/测试桩失配。
]]

local M = {}

M.RAMPANT_MOD_IDS = {
  "rampant",
  "Rampant",
  "rampant-fixed",
  "RampantFixed",
}

--- @param active_mods table|nil settings 阶段的全局 mods（mod id -> version）
--- @return string "3" 或 "1"
function M.default_tier(active_mods)
  if type(active_mods) ~= "table" then return "1" end
  for _, id in ipairs(M.RAMPANT_MOD_IDS) do
    if active_mods[id] then return "3" end
  end
  return "1"
end

return M
