--[[
  作用：本 mod 的原型名 / 机型 / mk 的唯一命名来源
  生效阶段：data 与 runtime 都可 require（本文件只有纯 Lua 表，不碰 data.raw）
  关联设置：无
  修改说明：改名会破坏旧存档，除非同时补 migration；其它文件禁止再写这些字符串
]]

local M = {}

-- 三种机型（三个强度档）
M.MODELS = { "defender", "sentry", "destroyer" }

-- 三种升级等级
M.MKS = { "mk1", "mk2", "mk3" }

-- mk 的数字形式（用于本地化与数值查表）
M.MK_LEVEL = { mk1 = 1, mk2 = 2, mk3 = 3 }

-- 实体原型名：mk1 沿用 CRO 旧名，保证旧存档 / 旧蓝图 / 旧胶囊仍然可用
function M.entity_name(model, mk)
  if mk == "mk1" then
    return model .. "-unit"
  end
  return model .. "-unit-" .. mk
end

-- 隐藏占位物品名（item-with-entity-data，让蓝图能记住机型与 mk）
function M.hidden_item_name(model, mk)
  return M.entity_name(model, mk)
end

-- 胶囊物品名（不随 mk 变化；胶囊只是"投掷载体"）
M.capsule = {
  defender  = "defender-unit-capsule",
  sentry    = "sentry-unit-capsule",
  destroyer = "destroyer-unit-capsule",
}

-- 武器名（配置里的 key）与原型名
M.WEAPONS = { "mg", "laser", "arc" }

function M.gun_name(weapon, mk)
  return "drone-gun-" .. weapon .. "-" .. mk
end

function M.beam_name(weapon, mk)
  return "drone-" .. weapon .. "-beam-" .. mk
end

-- 共享的不可见腿
M.LEG = "drone-leg"

-- 弹药物品（按 ammo_category 配对，见 balance.guns）
M.ammo = {
  bullet = "piercing-rounds-magazine",  -- 原版物品
  laser  = "drone-ammo-laser",          -- 本 mod 隐藏弹药
  electric = "drone-ammo-electric",     -- 本 mod 隐藏弹药（原版 electric 类别）
}

-- 建筑与物品
M.DRONE_PORT = "crot-drone-port"
M.COMMANDER  = "crot-drone-commander"

-- ============================================================
-- 美术资源路径（全部由 tools/gen-art.py 生成）
-- 原型与 GUI 都从这里取，禁止在其它文件手写 PNG 路径。
-- ============================================================
M.ICON_ROOT = "__combat-robot-overhaul-tdc__/graphics/icons/"

function M.icon(name)
  return M.ICON_ROOT .. name
end

-- GUI 模式图标（32×32 sprite-button）
function M.mode_icon(mode)
  return M.icon("crot-mode-" .. mode .. ".png")
end

-- 机型图标（64×64）：实体 / 隐藏物品共用
function M.drone_icon(model)
  return M.icon("crot-drone-" .. model .. ".png")
end

-- 胶囊物品图标（64×64）
function M.capsule_icon(model)
  return M.icon("crot-capsule-" .. model .. ".png")
end

-- 小地图表示（64×64）
function M.minimap_icon(model)
  return M.icon(model .. "-icon.png")
end

M.PORT_PICTURE = {
  filename = "__combat-robot-overhaul-tdc__/graphics/entity/drone-port/drone-port.png",
  width = 128,
  height = 128,
  scale = 0.5,
  shift = { 0, 0 },
}
M.PORT_PICTURE_SHADOW = {
  filename = "__combat-robot-overhaul-tdc__/graphics/entity/drone-port/drone-port-shadow.png",
  width = 160,
  height = 80,
  scale = 0.5,
  shift = { 0.25, 0.35 },
  draw_as_shadow = true,
}

-- 新增科技
M.TECH = {
  port     = "crot-drone-port",
  upgrade2 = "crot-drone-upgrade-2",
  upgrade3 = "crot-drone-upgrade-3",
}

-- 兼容层需要的全部无人机原型名（顺序稳定，便于日志阅读）
function M.all_entity_names()
  local out = {}
  for _, model in ipairs(M.MODELS) do
    for _, mk in ipairs(M.MKS) do
      out[#out + 1] = M.entity_name(model, mk)
    end
  end
  return out
end

-- name -> {model=, mk=} 反查表，运行时高频使用
function M.entity_index()
  local idx = {}
  for _, model in ipairs(M.MODELS) do
    for _, mk in ipairs(M.MKS) do
      idx[M.entity_name(model, mk)] = { model = model, mk = mk }
    end
  end
  return idx
end

return M
