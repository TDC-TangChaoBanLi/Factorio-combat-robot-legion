--[[
  实体层：3 机型 × 3 mk = 9 个 spider-vehicle 原型 + 1 条共享的不可见腿
  （速度档由 scripts/speed.lua 给每架挂一个隐藏贴纸，见 prototypes/stickers.lua）。

  为什么必须是 spider-vehicle（见 docs 2.2）：
    只有它同时支持 autopilot_destination（脚本驾驶）、多把 gun（引擎自动索敌开火）、
    minable 回收、品质、以及被建设机器人维修。武器是隐藏 gun + 不消耗的隐藏弹药。

  与蜘蛛机甲的三重隔离：
    allow_passengers = false      -> SpidertronEnhancements 不会生成 dummy，玩家也进不去
    allow_remote_driving = false  -> 原版/巡逻遥控器选不中
    第三道闸（从 SP 白名单摘名）在 scripts/compat/spidertron-patrols.lua

  性能约束（docs 第 9 章）：
    - 每架 1 条不可见腿（1 条 vs 原版 8 条）
    - 不设 working_sound（常驻音源）
    - 腿不设 created_smoke（每步生成实体）
    - chunk_exploration_radius = 0（不替玩家开图）
]]

local Models = require("config/models")
local B = require("config/balance")
local A = require("config/apply")
local animations = require("animations")

local hit_effects = require("__base__/prototypes/entity/hit-effects")

-- 机体自碰撞（启动设置）：只和同一层互撞，不撞建筑/单位/水/墙。
local collision_setting = settings.startup["crot-drone-collision"]
local drone_collision = collision_setting and collision_setting.value or true
local DRONE_COLLISION_MASK
if drone_collision then
  DRONE_COLLISION_MASK = {
    layers = { crot_drone = true },
    not_colliding_with_itself = false,
  }
else
  DRONE_COLLISION_MASK = {
    layers = {},
    not_colliding_with_itself = true,
  }
end

-- 机型 -> animations.lua 里的 graphics_set key
local GRAPHICS_KEY = {
  defender  = "defender_unit",
  sentry    = "sentry_unit",
  destroyer = "destroyer_unit",
}

-- 图标 = 原版战斗机器人图标 + （mk2/mk3 的）角标；小地图表示来自 gen-art.py
local BASE_ICON = {
  defender  = "__base__/graphics/icons/defender.png",
  sentry    = "__base__/graphics/icons/distractor.png",
  destroyer = "__base__/graphics/icons/destroyer.png",
}

local MINIMAP = {}
for _, model in ipairs(Models.MODELS) do
  MINIMAP[model] = {
    filename = Models.minimap_icon(model),
    flags = { "icon" },
    size = { 64, 64 },
    scale = 0.2,
  }
end

local EXPLOSION = {
  defender  = "defender-robot-explosion",
  sentry    = "distractor-robot-explosion",
  destroyer = "destroyer-robot-explosion",
}

local REMNANTS = {
  defender  = "defender-remnants",
  sentry    = "distractor-remnants",
  destroyer = "destroyer-remnants",
}

-- 机型视觉尺寸：哨兵 / 歼灭者依次更大（撞击箱、选框、躯干高度与贴图同步放大）
-- 与 docs/数值对照 1.1 的“体型”一致：1.0 / 1.5 / 2.0
local MODEL_SCALE = { defender = 1.0, sentry = 1.5, destroyer = 2.0 }

-- 递归把 graphics_set 里所有层的 scale / shift 按比例放大
local function scale_graphics(value, k)
  if type(value) ~= "table" then return end
  if type(value.scale) == "number" then value.scale = value.scale * k end
  if type(value.shift) == "table" and type(value.shift[1]) == "number" then
    value.shift = { value.shift[1] * k, value.shift[2] * k }
  end
  for _, child in pairs(value) do scale_graphics(child, k) end
end

-- 给机体层上静态色（阴影与 runtime-tint 面罩层跳过）

-- 克隆一份图形表并改成"飞行单位"渲染层（与 CRO 一致）
local function graphics_set_for(model, k)
  local set = util.table.deepcopy(animations[GRAPHICS_KEY[model]])
  set.render_layer = "air-entity-info-icon"
  set.base_render_layer = "air-object"
  set.autopilot_path_visualisation_line_width = 0
  set.autopilot_path_visualisation_on_map_line_width = 0
  set.autopilot_destination_visualisation = util.empty_sprite()
  set.autopilot_destination_queue_on_map_visualisation = util.empty_sprite()
  set.autopilot_destination_on_map_visualisation = util.empty_sprite()
  scale_graphics(set, k)
  return set
end

-- ============================================================
-- 共享的不可见腿
--
-- 2.1 实测：spider-leg 的 initial_movement_speed / movement_acceleration /
-- stretch_force_scalar 只影响落脚动画与躯干跟随，机体巡航速度由引擎硬编码的
-- 动量模型决定（推力 0.007/tick、阻尼 0.97/tick），改腿速不改变机体速度。
-- 因此 9 架无人机继续共用一条腿（0.06 / 0.03 = 原版蜘蛛机甲的值）；
-- 机型速度分档改由 prototypes/stickers.lua 的隐藏贴纸实现（scripts/speed.lua 挂载）。
-- ============================================================
local leg = {
  type = "spider-leg",
  name = Models.LEG,
  icon = "__base__/graphics/icons/defender.png",
  icon_size = 64,
  hidden = true,
  localised_name = { "entity-name.spidertron-leg" },
  -- not-on-map：腿是隐藏实体，但地图/小地图仍会给它画 1×1 方块。
  -- 图形上腿是"无主"的 spider-leg，图表不认它的势力，于是用 chart 默认色
  -- （utility-constants 的 default_enemy_color = {1, 0.1, 0.1}）画成红方块，
  -- 跟着无人机移动；玩家会误以为是敌人。见 1.0.4 修复说明。
  flags = {
    "placeable-player",
    "placeable-enemy",
    "player-creation",
    "placeable-off-grid",
    "breaths-air",
    "not-blueprintable",
    "not-on-map",
  },
  selectable_in_game = false,
  collision_box = { { -0.05, -0.05 }, { 0.05, 0.05 } },
  -- 地图方块的尺寸来自 selection_box；腿不需要被选中/绘制边界，压成 0 让
  -- 即使某个版本忽略 not-on-map 也不会在地图上留下 1×1 方块。
  selection_box = { { 0, 0 }, { 0, 0 } },
  sticker_box = { { -0.1, -0.1 }, { 0.1, 0.1 } },
  collision_mask = {
    layers = {},
    not_colliding_with_itself = true,
  },
  graphics_set = nil,
  -- 让腿"不可见、不可命中、不拖慢寻位"。
  -- 注意：这里必须保留一套非退化的腿部几何。2.1 的 SpiderLegPrototype::draw
  -- 在髋/膝/脚三点重合（height=0、knee_height=0、mount=ground=0）时会算出
  -- NaN，随后 FixedPointNumber 断言直接让游戏崩溃。用一个偏离中心的单腿
  -- 目标 + 正常膝高，既看不见，也不会再产生 NaN。
  initial_movement_speed = 0.06,
  minimal_step_size = 0.5,
  movement_acceleration = 0.03,
  movement_based_position_selection_distance = 4,
  base_position_selection_distance = 6,
  knee_distance_factor = 0.4,
  knee_height = 0.8,
  ankle_height = 0,
  hip_flexibility = 0,
  stretch_force_scalar = 0.01, -- 必须 > 0；取极小值，避免单腿明显拖拽机体
  part_length = 1.5,
  target_position_randomisation_distance = 0,
  walking_sound_volume_modifier = 0,
  working_sound = nil,
  -- 注意：这里刻意不设 created_smoke（每个停机帧都会生成实体）
  is_military_target = true,
  alert_when_damaged = false,
  allow_copy_paste = false,
  -- 双保险：即使某个版本忽略 not-on-map，显式的透明 map_color 也不会画出方块。
  -- friendly/enemy_map_color 对腿不生效（实测：腿仍按 chart 默认色画），
  -- 所以不要只靠这两个字段。
  map_color = { 0, 0, 0, 0 },
  friendly_map_color = { 0, 0, 0, 0 },
  enemy_map_color = { 0, 0, 0, 0 },
}

local prototypes = { leg }

-- ============================================================
-- 9 个无人机实体
-- ============================================================

for _, model in ipairs(Models.MODELS) do
  for _, mk in ipairs(Models.MKS) do
    local visual_scale = MODEL_SCALE[model]
    local guns = {}
    for _, weapon in ipairs(B.model_guns[model]) do
      guns[#guns + 1] = Models.gun_name(weapon)
    end

    local prototype = {
      type = "spider-vehicle",
      name = Models.entity_name(model, mk),

      icons = Models.item_icons(BASE_ICON[model]),

      flags = { "placeable-neutral", "player-creation", "placeable-off-grid" },
      minable = { mining_time = 0.5, result = Models.capsule[model] },
      placeable_by = {
        { item = Models.capsule[model], count = 1 },
        { item = Models.hidden_item_name(model, mk), count = 1 },
      },

      max_health = A.health(model, mk),
      -- 0 会让单腿 IK 在 draw 阶段产生 NaN（FixedPointNumber 断言崩溃）。
      -- 0.02 格在 32px/格下不到 1px，枪口仍视觉上位于机体中心。
      height = 0.02,
      weight = 1,
      energy_per_hit_point = 1,
      energy_source = { type = "void" },
      movement_energy_consumption = "1kW",

      inventory_size = 0,
      chunk_exploration_radius = 0,

      braking_force = 1,
      friction_force = 1,

      -- 两者在 spider-vehicle 原型里是必填项
      automatic_weapon_cycling = true,
      chain_shooting_cooldown_modifier = 0.5,

      guns = guns,

      allow_passengers = false,
      allow_remote_driving = false, -- 本模组无人机只接受指令器，原版遥控器/SP 都不能驱动
      allow_copy_paste = false,
      create_ghost_on_death = false,
      alert_when_damaged = false,

      torso_rotation_speed = B.torso_rotation_speed[model],
      torso_bob_speed = B.torso_bob_speed[model],
      graphics_set = graphics_set_for(model, visual_scale),

      collision_box = { { -0.5 * visual_scale, -0.5 * visual_scale }, { 0.5 * visual_scale, 0.5 * visual_scale } },
      selection_box = { { -0.5 * visual_scale, -0.5 * visual_scale }, { 0.5 * visual_scale, 0.5 * visual_scale } },
      drawing_box = { { -0.5 * visual_scale, -0.5 * visual_scale }, { 0.5 * visual_scale, 0.5 * visual_scale } },
      hit_visualization_box = { { -0.1, -1.1 }, { 0.1, -1.0 } },
      sticker_box = { { -0.1, -0.1 }, { 0.1, 0.1 } },

      collision_mask = DRONE_COLLISION_MASK,
      trigger_target_mask = { "flying-robot" },

      damaged_trigger_effect = hit_effects.flying_robot(),
      dying_explosion = EXPLOSION[model],
      -- 不再生成蜘蛛机甲残骸（SE 下残骸可被拆除并回收弹药）
      corpse = nil,

      is_military_target = true,

      spider_engine = {
        legs = {
          {
            leg = Models.LEG,
            -- 髋/脚错开，保证即使机体贴地也有非零的水平分量；这是防 NaN 的关键。
            mount_position = { 0.35, 0 },
            ground_position = { -0.35, 0 },
            walking_group = 1,
          },
        },
      },

      -- resistances 在 data-final-fixes.lua 统一生成（需要覆盖所有模组伤害类型）
    }

    if MINIMAP[model] then
      prototype.minimap_representation = MINIMAP[model]
    end

    prototypes[#prototypes + 1] = prototype
  end
end

data:extend(prototypes)
