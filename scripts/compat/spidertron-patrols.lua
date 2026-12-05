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

-- ============================================================
-- Spidertron Docks：不允许本模组的无人机停靠
-- ============================================================
-- SP 的 dock 会连接附近任意 type="spider-vehicle" 的实体，没有名字白名单。
-- 无法在 data 阶段排除，因此这里在运行期"发现即强制离站"：
--   SP 在 spidertron.autopilot_destination 非空时会自动解除停靠。
-- 只处理 SP 的 dock 实体，不影响原版蜘蛛机甲。

local function dock_table()
  storage.crot.sp_dock = storage.crot.sp_dock or {}
  return storage.crot.sp_dock
end

function M.register_dock(entity)
  if entity and entity.valid and entity.name == "sp-spidertron-dock" then
    dock_table()[entity.unit_number] = entity
  end
end

function M.unregister_dock(unit_number)
  if storage.crot.sp_dock then storage.crot.sp_dock[unit_number] = nil end
end

--- 扫描已存在的 dock（读档/加模组后用）
function M.scan_docks()
  if not (script.active_mods and script.active_mods["SpidertronPatrols"]) then return end
  local prototype = game.entity_prototypes["sp-spidertron-dock"]
  if not prototype then return end

  for _, surface in pairs(game.surfaces) do
    for _, dock in ipairs(surface.find_entities_filtered({ name = "sp-spidertron-dock" })) do
      M.register_dock(dock)
    end
  end
end

--- 每 20 tick 检查一次：如果停靠的是我方无人机，让它离开
function M.guard_docks()
  if not (script.active_mods and script.active_mods["SpidertronPatrols"]) then return end

  for unit_number, dock in pairs(dock_table()) do
    if not (dock and dock.valid) then
      storage.crot.sp_dock[unit_number] = nil
    else
      local target = dock.proxy_target_entity
      if target and target.valid and storage.crot.drone[target.unit_number] then
        -- 非空 autopilot_destination 会让 SP 下一 tick 解除停靠
        target.autopilot_destination = {
          x = target.position.x + 3,
          y = target.position.y,
        }
        dock.proxy_target_entity = nil
      end
    end
  end
end

--- 玩家手持 SP 巡逻遥控器时，把它选中的我方无人机从 remote selection 里剔除。
--- SP 的 on_player_used_spidertron_remote 依赖 player.spidertron_remote_selection，
--- 这个属性可写；剔除后 SP 不会再给这些无人机创建航点。
local function is_sp_remote(name)
  return name == "sp-spidertron-patrol-remote"
    or name == "sp-spidertron-remote"
    or (type(name) == "string" and name:find("^sp%-spidertron%-") ~= nil)
end

function M.guard_remote_selection()
  if not (script.active_mods and script.active_mods["SpidertronPatrols"]) then return end

  for _, player in pairs(game.players) do
    local cursor = player.cursor_stack
    if cursor and cursor.valid_for_read and is_sp_remote(cursor.name) then
      local selection = player.spidertron_remote_selection
      if selection and #selection > 0 then
        local kept = {}
        for _, vehicle in ipairs(selection) do
          if not (vehicle and vehicle.valid and storage.crot.drone[vehicle.unit_number]) then
            kept[#kept + 1] = vehicle
          end
        end
        if #kept ~= #selection then
          player.spidertron_remote_selection = kept
        end
      end
    end
  end
end

return M
