--[[
  地面标记（rendering）：
    - 防御范围圆：按 anchor + 半径去重，多架共享一个圆，引用计数归零时销毁。
    - 攻击目标标记：每个 sortie 的初始标记建筑一个圆；当前目标另画一个高亮圆。
    - 加载/配置变化后渲染对象会失效，采用"用到时懒重建 + 每 600 tick gc"。

  性能：
    - 不按 tick 更新；只在命令/目标变化时创建/销毁。
    - zone 圆上限 max_zone_markers，目标标记上限 marker_target_limit；
      超出只跳过渲染，不影响 AI 逻辑。
]]

local Runtime = require("scripts/config")
local Math = require("scripts/ai_math")
local Overlays = require("scripts/overlays")

local M = {}

local ZONE_COLORS = {
  defend = { 0.25, 0.80, 1.00, 0.55 },
  attack = { 1.00, 0.62, 0.20, 0.45 },
}

local TARGET_COLOR = { 1.00, 0.65, 0.20, 0.90 }
local CURRENT_COLOR = { 1.00, 0.22, 0.15, 1.00 }
local ZONE_WIDTH = 2
local TARGET_WIDTH = 2

-- ============================================================
-- 小工具
-- ============================================================

--- 给 handle 写入当前可见玩家；没有可见玩家时必须 visible=false（空 players = 所有人可见）。
local function apply_visibility(handle, player_index, force_name, kind)
  local players, visible = Overlays.players_for(player_index, force_name, kind)
  Overlays.apply(handle, players, visible)
end

local function destroy_handle(handle)
  if handle and handle.valid then handle.destroy() end
end

local function counts()
  storage.crot.marker_counts = storage.crot.marker_counts or { zone = 0, target = 0 }
  return storage.crot.marker_counts
end

local function zone_table()
  storage.crot.zone = storage.crot.zone or {}
  return storage.crot.zone
end

-- ============================================================
-- 防御范围圆
-- ============================================================

local function draw_zone(key, zone)
  if zone.render and zone.render.valid then return end
  local surface = game.get_surface(zone.surface_index)
  if not surface then return end

  local players, visible = Overlays.players_for(zone.player_index, zone.force_name, Overlays.DEFENSE)
  zone.render = rendering.draw_circle({
    surface = surface,
    target = zone.center,
    radius = zone.radius,
    color = ZONE_COLORS[zone.kind] or ZONE_COLORS.defend,
    width = ZONE_WIDTH,
    filled = false,
    players = players,
  })
  zone.render.visible = visible
end

--- 给 record 绑定一个防御/攻击范围圆。
--- group_key 非空时按"语义组"合并：一个港口/一次批量防御只画一个圆，
--- 即使每架无人机仍各自按自己的 anchor 行动。group 圆的圆心取第一个成员，
--- 后续成员只增加引用计数。
function M.assign_zone(record, center, radius, kind, group_key)
  if not record or not center or not radius or radius <= 0 then return end

  local key
  if group_key then
    key = string.format("g:%d:%s:%.0f",
      record.surface_index or 0, group_key, radius)
  else
    key = Math.zone_key(record.surface_index, center, radius, 8)
  end

  if record.zone_key == key then
    local zone = zone_table()[key]
    if zone then
      draw_zone(key, zone)
      return
    end
    -- 缓存条目被 gc/异常路径删掉了：清掉 key，走下面的重建流程
    record.zone_key = nil
  end

  M.release_zone(record)

  local zones = zone_table()
  local zone = zones[key]
  if not zone then
    if counts().zone >= Runtime.max_zone_markers then
      record.zone_key = nil
      return
    end
    zone = {
      refs = 0,
      center = { x = center.x, y = center.y },
      radius = radius,
      surface_index = record.surface_index,
      player_index = record.player_index or 0,
      force_name = record.force_name,
      kind = kind or "defend",
      group = group_key or nil,
      render = nil,
    }
    zones[key] = zone
    counts().zone = counts().zone + 1
  end

  zone.refs = zone.refs + 1
  record.zone_key = key
  draw_zone(key, zone)
end

--- 释放 record 当前绑定的范围圆。
function M.release_zone(record)
  if not record or not record.zone_key then return end

  local zones = zone_table()
  local key = record.zone_key
  local zone = zones[key]
  record.zone_key = nil
  if not zone then return end

  zone.refs = zone.refs - 1
  if zone.refs <= 0 then
    destroy_handle(zone.render)
    zones[key] = nil
    local marker_counts = counts()
    marker_counts.zone = math.max(0, marker_counts.zone - 1)
  end
end

-- ============================================================
-- 攻击目标标记（每个 sortie 一组）
-- ============================================================

local function target_marker_count(sortie)
  return sortie.marker_count or 0
end

local function bind_one_target(sortie, target, markers)
  if not (target and target.valid) then return end
  if counts().target >= Runtime.marker_target_limit then return end

  local players, visible = Overlays.players_for(
    sortie.player_index, sortie.force_name, Overlays.ATTACK)
  local handle = rendering.draw_circle({
    surface = target.surface,
    target = target,
    radius = Runtime.marker_target_radius,
    color = TARGET_COLOR,
    width = TARGET_WIDTH,
    filled = false,
    players = players,
  })
  handle.visible = visible
  markers[target.unit_number] = handle
  sortie.marker_count = target_marker_count(sortie) + 1
end

--- 创建 sortie 的初始建筑标记（无目标时只建空表）。
function M.bind_sortie(sortie)
  if not sortie or sortie.markers then return end

  local markers = {}
  sortie.markers = markers
  sortie.marker_count = 0

  for _, target in ipairs(sortie.targets or {}) do
    bind_one_target(sortie, target, markers)
  end

  counts().target = counts().target + target_marker_count(sortie)
end

--- 加载/配置变化后按需补建。
function M.ensure_sortie(sortie)
  if not sortie then return end
  if not sortie.markers then
    M.bind_sortie(sortie)
  end
end

--- 当前目标高亮；传 nil 只清除旧高亮。
function M.set_current(sortie, target)
  if not sortie then return end

  local old = sortie.current_marker
  if old and old.valid then
    old.destroy()
    local marker_counts = counts()
    marker_counts.target = math.max(0, marker_counts.target - 1)
  end
  sortie.current_marker = nil

  if not (target and target.valid) then return end
  if counts().target >= Runtime.marker_target_limit then return end

  local players, visible = Overlays.players_for(
    sortie.player_index, sortie.force_name, Overlays.ATTACK)
  sortie.current_marker = rendering.draw_circle({
    surface = target.surface,
    target = target,
    radius = Runtime.marker_target_radius + 0.7,
    color = CURRENT_COLOR,
    width = TARGET_WIDTH + 1,
    filled = false,
    players = players,
  })
  sortie.current_marker.visible = visible
  counts().target = counts().target + 1
end

function M.clear_current(sortie)
  M.set_current(sortie, nil)
end

function M.release_sortie(sortie)
  if not sortie then return end

  if sortie.markers then
    for _, handle in pairs(sortie.markers) do
      destroy_handle(handle)
    end
    sortie.markers = nil
  end

  local marker_counts = counts()
  marker_counts.target = math.max(0, marker_counts.target - target_marker_count(sortie))
  sortie.marker_count = 0

  M.clear_current(sortie)
end

-- ============================================================
-- 可见性 / 配置变化 / GC
-- ============================================================

--- 显示设置或指令器光标变化后，重算每个标记的可见玩家。
function M.refresh_visibility()
  for _, zone in pairs(zone_table()) do
    if zone.render and zone.render.valid then
      apply_visibility(zone.render, zone.player_index, zone.force_name, Overlays.DEFENSE)
    end
  end

  for _, sortie in pairs(storage.crot.sortie or {}) do
    local players, visible = Overlays.players_for(
      sortie.player_index, sortie.force_name, Overlays.ATTACK)
    if sortie.markers then
      for _, handle in pairs(sortie.markers) do
        Overlays.apply(handle, players, visible)
      end
    end
    Overlays.apply(sortie.current_marker, players, visible)
  end
end

--- 配置变化时调用：销毁本模组所有标记，保留引用计数/数据结构，后续懒重建。
function M.clear_all()
  for _, zone in pairs(zone_table()) do
    destroy_handle(zone.render)
    zone.render = nil
  end

  for _, sortie in pairs(storage.crot.sortie or {}) do
    if sortie.markers then
      for _, handle in pairs(sortie.markers) do
        destroy_handle(handle)
      end
      sortie.markers = nil
    end
    destroy_handle(sortie.current_marker)
    sortie.current_marker = nil
    sortie.marker_count = 0
  end

  storage.crot.marker_counts = { zone = 0, target = 0 }
end

--- 定期清理：无效 handle、无引用 zone、无用户 sortie；并重算计数。
function M.gc(now)
  local marker_counts = counts()

  local zones = zone_table()
  for key, zone in pairs(zones) do
    if zone.render and not zone.render.valid then zone.render = nil end
    if (not zone.refs) or zone.refs <= 0 then
      destroy_handle(zone.render)
      zones[key] = nil
    end
  end

  local sorties = storage.crot.sortie or {}
  for id, sortie in pairs(sorties) do
    if not next(sortie.users or {}) then
      M.release_sortie(sortie)
      sortie.released = true
      sorties[id] = nil
    end
  end

  -- 重算计数（防止异常路径漏减；无效 handle 不计入）
  local zone_count = 0
  for _ in pairs(zones) do zone_count = zone_count + 1 end

  local target_count = 0
  for _, sortie in pairs(sorties) do
    local valid_count = 0
    if sortie.markers then
      for unit_number, handle in pairs(sortie.markers) do
        if handle and handle.valid then
          valid_count = valid_count + 1
        else
          sortie.markers[unit_number] = nil
        end
      end
    end
    sortie.marker_count = valid_count
    target_count = target_count + valid_count

    if sortie.current_marker and sortie.current_marker.valid then
      target_count = target_count + 1
    else
      sortie.current_marker = nil
    end
  end
  marker_counts.zone = zone_count
  marker_counts.target = target_count
end

return M
