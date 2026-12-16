--[[
  与 SpidertronPatrols (SP) / 所有蜘蛛遥控器的隔离层 —— 第三道闸。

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

  遥控器选择兼容（独立于 SP）：
  player.spidertron_remote_selection 是引擎级属性，原版 spidertron-remote、
  SP 巡逻遥控器、其它 mod 的蜘蛛遥控器共用。这里不按物品名判断，每 tick
  无条件把本模组无人机从该选择集剔除，避免任何非本模组遥控器选中/驱动它们。
]]

local Models = require("prototypes/config/models")

local M = {}

-- 载入时构建一次
local DRONE_SET = {}
for _, name in ipairs(Models.all_entity_names()) do
  DRONE_SET[name] = true
end

--- 把我方无人机从 SP 的白名单里摘掉（幂等，可重复调用）。
--- 实体上的 allow_remote_driving = false 是主闸；这里是第三道保险。
function M.exclude_from_spidertron_patrols()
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
  local prototype = prototypes.entity["sp-spidertron-dock"]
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

--- 撤销引擎遥控器刚刚写入的临时自动移动，恢复本模组 AI 原来的目标。
---
--- 原版 spidertron-remote 的右键命令在事件派发之前就会把选中蜘蛛的
--- autopilot_destination 改成点击点。仅清空选择集不够：同一 tick 或其它 mod
--- 直接读选择集的遥控器仍可能已经下达了临时命令。这里把命令撤回到
--- record.last_destination（AI 上一轮算出的合法目标）；跟随模式则立即重新挂上
--- follow_target，避免无人机趁 AI 分桶的间隔被遥控器带走。
local function cancel_foreign_command(vehicle)
  local record = vehicle and storage.crot.drone[vehicle.unit_number]
  if not record then return end

  if record.mode == "follow" then
    -- 写 autopilot_destination（包括 nil）会清掉 follow_target，所以顺序必须是
    -- 先撤掉临时自动移动，再重新挂真实机主的角色。
    vehicle.autopilot_destination = nil
    local owner = (record.player_index or 0) > 0 and game.get_player(record.player_index) or nil
    if owner and owner.valid and owner.character and owner.character.valid then
      if vehicle.follow_target ~= owner.character then
        vehicle.follow_target = owner.character
      end
      record.follow_cleared = false
      record.follow_offset_pending = true
    end
    record.last_destination = nil
  else
    local last = record.last_destination
    if last then
      -- 直接还原上一轮 AI 目标，不等下一次 20 tick 分桶，避免短暂被拖走。
      vehicle.autopilot_destination = { x = last.x, y = last.y }
    else
      vehicle.autopilot_destination = nil
    end
  end
end

--- 从 player.spidertron_remote_selection 中剔除本模组无人机。
---
--- 不检查玩家手持的遥控器名字。这个属性是引擎级的“当前蜘蛛遥控器选择集”：
--- 原版 spidertron-remote、SpidertronPatrols 的巡逻遥控器、以及其它任何 mod 的
--- 蜘蛛遥控器都会写这里。allow_remote_driving=false 不能阻止“点选/下令”，
--- 所以必须在每 tick 无条件清理，并撤销被选中无人机收到的临时引擎命令。
---
--- @param player LuaPlayer
--- @param cancel_commands boolean|nil 是否同时撤销引擎刚写入的自动移动（默认 true）
--- @return integer 剔除数量
function M.strip_remote_selection(player, cancel_commands)
  if not (player and player.valid) then return 0 end

  -- 本模组指令器自己就是 spidertron-remote；它的选择集必须保留，
  -- 否则右键命令拿不到已选无人机。其它任何遥控器仍然无条件剔除。
  local cursor = player.cursor_stack
  if cursor and cursor.valid_for_read and cursor.name == Models.COMMANDER then
    return 0
  end

  local selection = player.spidertron_remote_selection
  if not selection or #selection == 0 then return 0 end

  local kept = {}
  local removed = 0
  for _, vehicle in ipairs(selection) do
    if vehicle and vehicle.valid and not storage.crot.drone[vehicle.unit_number] then
      kept[#kept + 1] = vehicle
    else
      -- 本模组无人机，或已经失效的实体：都不要再留在选择集里。
      removed = removed + 1
      if cancel_commands ~= false and vehicle and vehicle.valid
        and storage.crot.drone[vehicle.unit_number] then
        cancel_foreign_command(vehicle)
      end
    end
  end

  if removed > 0 then
    player.spidertron_remote_selection = kept
  end
  return removed
end

--- 每 tick 清理所有玩家的蜘蛛遥控器选择集（原版 / SP / 其它遥控器）。
--- @return integer 本轮总共剔除的数量
function M.guard_remote_selection()
  local removed = 0
  for _, player in pairs(game.players) do
    removed = removed + M.strip_remote_selection(player)
  end
  return removed
end

--- 原版 / 其它 mod 的 spidertron-remote 被使用时调用（本模组指令器除外）。
--- 必须先于/独立于每 tick guard：右键命令与 on_player_used_spidertron_remote
--- 在同一个事件里生效，等不到下一个 on_tick 的清理。
--- @return integer 被拦截的无人机数量
function M.on_player_used_spidertron_remote(event)
  local player = event and game.get_player(event.player_index)
  if not (player and player.valid) then return 0 end

  -- 本模组指令器自己的右键由 Commander.on_player_used_spidertron_remote 处理。
  local cursor = player.cursor_stack
  if cursor and cursor.valid_for_read and cursor.name == Models.COMMANDER then return 0 end

  return M.strip_remote_selection(player, true)
end

return M
