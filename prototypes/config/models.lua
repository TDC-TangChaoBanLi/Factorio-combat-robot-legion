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

-- 武器名（配置里的 key）与光束原型名（伤害改由 scripts/weapons.lua 结算）
M.WEAPONS = { "mg", "laser", "arc" }

function M.beam_name(weapon, mk)
  return "drone-" .. weapon .. "-beam-" .. mk
end

-- 武器的显示名（没有 gun 原型了，GUI 用这组 locale key）
function M.weapon_locale(weapon)
  return "crot.weapon-" .. weapon
end

-- 共享的不可见腿
M.LEG = "drone-leg"

-- 建筑与物品
M.DRONE_PORT = "crot-drone-port"
M.COMMANDER  = "crot-drone-commander"

-- ============================================================
-- 美术资源（原版优先）
--
-- 图标 = 原版基础图标 + 我们的小角标（IconData 图层叠加）。
-- 这样物品/科技图标与原版画风一致，本仓库也不必复制任何原版素材。
-- 角标/模式图标/港口贴图由 tools/gen-art.py 生成。
-- ============================================================
M.ICON_ROOT = "__combat-robot-overhaul-tdc__/graphics/icons/"

function M.icon(name)
  return M.ICON_ROOT .. name
end

-- 角标文件名（供 item_badge / tech_badge 使用）
M.BADGE = {
  drone = "crot-badge-drone.png",  -- 普通物品角标（32px 源）
  mk2   = "crot-badge-mk2.png",
  mk3   = "crot-badge-mk3.png",
  tech  = "crot-badge-big.png",    -- 科技图标角标（64px 源）
}

-- GUI 模式图标（32×32 sprite-button）
-- 注意：GUI 的 sprite 只能填 sprite 原型名（见 prototypes/ui-sprites.lua），
-- 不能直接填 PNG 路径，否则运行时报 "Unknown sprite"。
function M.mode_sprite(mode)
  return "crot-mode-" .. mode
end

-- 同一图标的文件路径（供养 sprite 原型 / 其它 data 阶段用途）
function M.mode_icon(mode)
  return M.icon("crot-mode-" .. mode .. ".png")
end

-- 小地图表示（64×64）
function M.minimap_icon(model)
  return M.icon(model .. "-icon.png")
end

--[[ 机型涂装：
     机体贴图是原版灰白图，用 BODY_TINT 乘出对应颜色；
     发光/面罩层仍用 apply_runtime_tint，运行时由 entity.color（COLOR）上色。
     顺序与图标一致：防御者天蓝 / 哨兵苹果绿 / 歼灭者红。 ]]
M.COLOR = {
  defender  = { r = 0.24, g = 0.58, b = 1.00, a = 1.0 },
  sentry    = { r = 0.40, g = 0.86, b = 0.32, a = 1.0 },
  destroyer = { r = 0.92, g = 0.26, b = 0.22, a = 1.0 },
}

M.BODY_TINT = {
  defender  = { r = 0.60, g = 0.78, b = 1.00, a = 1.0 },
  sentry    = { r = 0.62, g = 0.92, b = 0.56, a = 1.0 },
  destroyer = { r = 1.00, g = 0.60, b = 0.56, a = 1.0 },
}

--- 物品图标上的角标层。
--- 文档：expected_icon_size / 2 = 32 单位是整体图标的宽高，半宽 16；
--- scale 0.35 → 角标显示 32*0.35 = 11.2 单位，shift {10,10} 落在右下角。
function M.item_badge(badge_name)
  return {
    icon = M.icon(badge_name),
    icon_size = 32,
    scale = 0.35,
    shift = { 10, 10 },
  }
end

--- 科技图标上的角标层（expected_icon_size = 256，坐标空间 ±128）。
function M.tech_badge()
  return {
    icon = M.icon(M.BADGE.tech),
    icon_size = 64,
    scale = 0.40,
    shift = { 42, 42 },
  }
end

--- 物品/实体图标：原版基础图标（120×64 mip 图集，icon_size = 64）+ 可选角标
function M.item_icons(base_icon, badge_name)
  local icons = { { icon = base_icon, icon_size = 64 } }
  if badge_name then icons[#icons + 1] = M.item_badge(badge_name) end
  return icons
end

--- 科技图标：原版科技图标（480×256 mip 图集，icon_size = 256）+ 角标
function M.tech_icons(base_icon)
  return {
    { icon = base_icon, icon_size = 256 },
    M.tech_badge(),
  }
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
