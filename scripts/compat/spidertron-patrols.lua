--[[
  与 SpidertronPatrols (SP) 的隔离层 —— 第三道闸。

  SP 在 control.lua 里把所有 spider-vehicle 原型名写进两个"全局表"：
      is_allowed_spidertron_name[name] = true
      allowed_spidertron_names_array[]
  然后 patrol-remote / patrol-gui 都用它们做准入判断。

  因为 info.json 里把 SpidertronPatrols 声明为可选依赖，
  本 mod 的 control.lua 一定在 SP 之后执行，所以在这里摘名是安全的；
  同时 on_load 再执行一次，覆盖"读档时 SP 重建全局表"的情况。

  注意：这是"借 SP 的全局变量"，属于弱耦合。
  若 SP 未来改成 storage 或改名，本模块会自动降级 —— 第二道闸
  （实体上的 allow_remote_driving = false）仍然有效。
]]

local Models = require("prototypes/config/models")

local M = {}

-- 载入时构建一次
local DRONE_SET = {}
for _, name in ipairs(Models.all_entity_names()) do
  DRONE_SET[name] = true
end

local function integration_enabled()
  local setting = settings.startup["crot-sp-patrol-integration"]
  return setting ~= nil and setting.value == true
end

--- 把我方无人机从 SP 的白名单里摘掉（幂等，可重复调用）
function M.exclude_from_spidertron_patrols()
  if integration_enabled() then return end

  -- 情况 A：SP 的按名字查表
  if type(is_allowed_spidertron_name) == "table" then
    for name in pairs(DRONE_SET) do
      is_allowed_spidertron_name[name] = nil
    end
  end

  -- 情况 B：SP 给 GUI 下拉框用的数组（从后往前删，避免索引错位）
  if type(allowed_spidertron_names_array) == "table" then
    for i = #allowed_spidertron_names_array, 1, -1 do
      if DRONE_SET[allowed_spidertron_names_array[i]] then
        table.remove(allowed_spidertron_names_array, i)
      end
    end
  end
end

--- 诊断用：返回 SP 是否在场、以及第 3 闸是否还有我方名字残留
function M.diagnose()
  local in_sp = false
  if type(is_allowed_spidertron_name) == "table" then
    for name in pairs(DRONE_SET) do
      if is_allowed_spidertron_name[name] then in_sp = true end
    end
  end
  return {
    sp_loaded = type(is_allowed_spidertron_name) == "table",
    still_allowed_by_sp = in_sp,
    integration = integration_enabled(),
  }
end

return M
