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

-- 召回投掷物：不能复用部署投掷物（部署投掷物落地会 create-entity 出无人机）。
-- 召回投掷物只用 script 效果通知落地，按“机型 × 目标类型”各一个原型。
M.RECALL_TARGET_KINDS = { "port", "player" }

function M.recall_projectile(model, target_kind)
  return "crot-recall-" .. model .. "-" .. target_kind
end

function M.recall_effect_id(model, target_kind)
  return "crot-recall:" .. model .. ":" .. target_kind
end

-- 武器名（配置里的 key）、gun / 弹药原型名、光束原型名
M.WEAPONS = { "mg", "laser", "arc" }

function M.gun_name(weapon)
  return "drone-gun-" .. weapon
end

function M.ammo_name(weapon, mk)
  return "drone-ammo-" .. weapon .. "-" .. mk
end

function M.beam_name(weapon, mk)
  return "drone-" .. weapon .. "-beam-" .. mk
end

-- 武器的显示名（GUI 用这组 locale key）
function M.weapon_locale(weapon)
  return "crot.weapon-" .. weapon
end

-- 不可见腿：2.1 里腿速只影响落脚动画，不影响机体速度（见 docs/设计约束 4.4）；
-- 9 架无人机继续共用一条腿，速度分档走隐藏贴纸的 vehicle_speed_modifier。
M.LEG = "drone-leg"

-- 隐藏贴纸：按机型缩放机体移动速度（vehicle_speed_modifier），
-- 运行时由 scripts/speed.lua 保证每架恰好挂一个本机型贴纸。
function M.speed_sticker(model)
  return "crot-drone-speed-" .. model
end

-- 建筑与物品
M.DRONE_PORT = "crot-drone-port"
M.COMMANDER  = "crot-drone-commander"

-- ============================================================
-- 美术资源（原版优先）
--
-- 物品/实体图标 = 原版基础图标 + 我们的小角标（IconData 图层叠加）。
-- MK2/MK3 升级科技图标则由 gen-art.py 读取原版无人机物品图标，排成三角形并在右上角叠升级箭头角标。
-- 原版图标只在生成时从本机 Factorio 读取，不单独复制；其余角标/模式图标/港口贴图由 tools/gen-art.py 生成。
-- ============================================================
M.ICON_ROOT = "__combat-robot-legion__/graphics/icons/"

function M.icon(name)
  return M.ICON_ROOT .. name
end

-- 角标文件名（供 item_badge / 旧版 tech_badge 使用；升级科技现用完整合成图标）
M.BADGE = {
  drone = "crot-badge-drone.png",  -- 普通物品角标（32px 源）
  mk2   = "crot-badge-mk2.png",
  mk3   = "crot-badge-mk3.png",
  tech  = "crot-badge-big.png",    -- 旧版科技图标角标（64px 源；升级科技已不再使用）
}

-- GUI 模式图标（32×32 sprite-button）
-- 注意：GUI 的 sprite 只能填 sprite 原型名（见 prototypes/ui-sprites.lua），
-- 不能直接填 PNG 路径，否则运行时报 "Unknown sprite"。
function M.mode_sprite(mode)
  return "crot-mode-" .. mode
end

-- 指令器面板右上角的小帮助图标（原版 question-mark 信号图，GUI sprite）
M.HELP_SPRITE = "crot-help-icon"

-- 同一图标的文件路径（供养 sprite 原型 / 其它 data 阶段用途）
function M.mode_icon(mode)
  return M.icon("crot-mode-" .. mode .. ".png")
end

-- 小地图表示（64×64）
function M.minimap_icon(model)
  return M.icon(model .. "-icon.png")
end

--[[ 机体颜色：
     跟随玩家自己的颜色（entity.color，运行期写入）；港口/无主无人机用势力色或兜底色。
     不再按机型静态染色（图标仍按机型选择原版底图）。 ]]
M.FALLBACK_COLOR = { r = 0.85, g = 0.85, b = 0.85, a = 1.0 }

-- 品质对弹药伤害的倍率（原版品质：普通 1.0 / 优秀 +30% / 稀有 +60% / 史诗 +90% / 传说 +150%）
M.QUALITY_DAMAGE_MULTIPLIER = {
  normal = 1.0,
  uncommon = 1.3,
  rare = 1.6,
  epic = 1.9,
  legendary = 2.5,
}

function M.quality_damage_multiplier(quality_name)
  return M.QUALITY_DAMAGE_MULTIPLIER[quality_name] or 1.0
end

--- 物品图标上的角标层。
--- 图标坐标空间为 ±32（icon_size=64）；scale 0.5 → 角标 16 单位，shift {10,10} 不越界。
function M.item_badge(badge_name)
  return {
    icon = M.icon(badge_name),
    icon_size = 32,
    scale = 0.5,
    shift = { 9, 9 },
  }
end

--- 旧版科技图标上的角标层（expected_icon_size = 256）；保留供旧引用兼容。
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

--- 原版科技底图（480×256 mip 图集，icon_size = 256）；无人机港科技使用。
-- MK2/MK3 升级科技改用 gen-art.py 自产的 256px 完整合成图。
function M.tech_icons(base_icon)
  return {
    { icon = base_icon, icon_size = 256 },
  }
end

-- 2×2 港口：160×218 @ 0.5。中间的 128px 是 2×2 地面投影（宽度方向），
-- 左右各 16px 透明边给四角液压臂，顶部给舱门/尾部机械；相机 target 是地面中心，shift 0。
-- 只做正交 45° 从南向北渲染：模型和图片都不做任何拉伸。
M.PORT_ICON = "__combat-robot-legion__/graphics/icons/crot-drone-port-icon.png"

M.PORT_PICTURE = {
  filename = "__combat-robot-legion__/graphics/entity/drone-port/drone-port.png",
  width = 160,
  height = 218,
  scale = 0.5,
  shift = { 0, 0 },
}
M.PORT_PICTURE_SHADOW = {
  filename = "__combat-robot-legion__/graphics/entity/drone-port/drone-port-shadow.png",
  width = 160,
  height = 96,
  scale = 0.5,
  shift = { 0.0, 0.15 },
  draw_as_shadow = true,
}

-- 舱门开合动画：部署无人机落地时由 rendering.draw_animation 播放一次。
-- 精灵图是 16 帧横向条带，每帧是整个 2×2 建筑（第 1 帧 = 关闭，与静态图一致）。
M.PORT_HATCH_ANIMATION = "crot-port-hatch"
M.PORT_HATCH_PICTURE = "__combat-robot-legion__/graphics/entity/drone-port/drone-port-hatch.png"
M.PORT_HATCH_FRAME_WIDTH = 160
M.PORT_HATCH_FRAME_HEIGHT = 218
M.PORT_HATCH_FRAME_COUNT = 16
M.PORT_HATCH_SCALE = 0.5
M.PORT_HATCH_SHIFT = { 0, 0 }
M.PORT_HATCH_TICKS = 30
-- 16 帧、run_mode = forward-then-backward：第 16 帧舱门完全打开。
-- 港口在这之后才真正生成投掷物，避免"舱门还没开胶囊就飞出去"。
M.PORT_HATCH_OPEN_TICKS = 15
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
