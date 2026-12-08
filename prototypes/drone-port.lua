--[[
  无人机港（阶段 4）：2×2 容器建筑。

  为什么用 container 而不是 assembling-machine（与 v1 方案的差异）：
    assembling-machine 必须有 fixed_recipe 才能定义输入槽位，会让玩家看到一个
    虚假的配方界面；而 2.1 的原版箱子（wooden/iron/steel-chest）已经支持
    circuit_connector，容器完全够用。代价是不耗电，换来的是干净的交互。

  电路网络：容器自带"读内容物"，所以能直接把三种胶囊库存输出到信号网络；
  "已部署数量"没有原生信号通道（容器不支持自定义信号），改为在 GUI 里显示。
]]

local Models = require("config/models")

local hit_effects = require("__base__/prototypes/entity/hit-effects")

local port = {
  type = "container",
  name = Models.DRONE_PORT,
  icons = { { icon = Models.PORT_ICON, icon_size = 256 } },
  flags = { "placeable-neutral", "player-creation" },
  minable = { mining_time = 0.5, result = Models.DRONE_PORT },
  max_health = 500,
  corpse = "steel-chest-remnants",
  dying_explosion = "steel-chest-explosion",
  collision_box = { { -0.9, -0.9 }, { 0.9, 0.9 } },
  selection_box = { { -1, -1 }, { 1, 1 } },
  damaged_trigger_effect = hit_effects.entity(),
  -- 无人机靠腿行走，不能在太空平台/零重力表面部署；港口本身也不允许建在那里。
  -- gravity 是 base 的 surface-property（无 Space Age 也存在），不会引入 DLC 依赖。
  surface_conditions = { { property = "gravity", min = 1 } },
  open_sound = { filename = "__base__/sound/open-close/roboport-open.ogg", volume = 0.5 },
  close_sound = { filename = "__base__/sound/open-close/roboport-close.ogg", volume = 0.4 },
  impact_category = "metal",
  -- 6 格 = 2 排 × 3 个；每格一种胶囊（可带品质），最多堆叠 100。
  inventory_size = 6,
  inventory_type = "normal",
  -- 注意：layers 模式下每个 layer 自己带 scale/shift；不要只在 picture 上写 scale。
  picture = {
    layers = {
      {
        filename = Models.PORT_PICTURE.filename,
        width = Models.PORT_PICTURE.width,
        height = Models.PORT_PICTURE.height,
        scale = Models.PORT_PICTURE.scale,
        shift = Models.PORT_PICTURE.shift,
      },
      {
        filename = Models.PORT_PICTURE_SHADOW.filename,
        width = Models.PORT_PICTURE_SHADOW.width,
        height = Models.PORT_PICTURE_SHADOW.height,
        scale = Models.PORT_PICTURE_SHADOW.scale,
        shift = Models.PORT_PICTURE_SHADOW.shift,
        draw_as_shadow = true,
      },
    },
  },
  circuit_wire_max_distance = 9,
}

-- 舱门开合动画原型（rendering.draw_animation 只能引用 animation 原型）。
local hatch = {
  type = "animation",
  name = Models.PORT_HATCH_ANIMATION,
  filename = Models.PORT_HATCH_PICTURE,
  width = Models.PORT_HATCH_FRAME_WIDTH,
  height = Models.PORT_HATCH_FRAME_HEIGHT,
  frame_count = Models.PORT_HATCH_FRAME_COUNT,
  line_length = Models.PORT_HATCH_FRAME_COUNT,
  scale = Models.PORT_HATCH_SCALE,
  shift = Models.PORT_HATCH_SHIFT,
  animation_speed = 1,
  run_mode = "forward-then-backward",
  flags = { "no-crop" },
}

if circuit_connector_definitions and circuit_connector_definitions["chest"] then
  port.circuit_connector = circuit_connector_definitions["chest"]
end

local item = {
  type = "item",
  name = Models.DRONE_PORT,
  icons = { { icon = Models.PORT_ICON, icon_size = 256 } },
  subgroup = "crot-drone",
  order = "c-port",
  place_result = Models.DRONE_PORT,
  stack_size = 20,
}

data:extend({ port, item, hatch })
