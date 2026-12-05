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

local chest = data.raw["container"]["steel-chest"]

-- 借用钢箱贴图并按 2×2 放大
local picture = util.table.deepcopy(chest.picture)
do
  local layers = picture.layers or { picture }
  for _, layer in ipairs(layers) do
    layer.scale = (layer.scale or 1) * 2
    if layer.shift then
      layer.shift = { layer.shift[1] * 2, layer.shift[2] * 2 }
    end
  end
end

local port = {
  type = "container",
  name = Models.DRONE_PORT,
  icon = "__combat-robot-overhaul-tdc__/graphics/icons/crot-drone-port.png",
  icon_size = 64,
  flags = { "placeable-neutral", "player-creation" },
  minable = { mining_time = 0.5, result = Models.DRONE_PORT },
  max_health = 500,
  corpse = "steel-chest-remnants",
  dying_explosion = "steel-chest-explosion",
  collision_box = { { -0.9, -0.9 }, { 0.9, 0.9 } },
  selection_box = { { -1, -1 }, { 1, 1 } },
  damaged_trigger_effect = hit_effects.entity(),
  open_sound = chest.open_sound,
  close_sound = chest.close_sound,
  impact_category = "metal",
  inventory_size = 12,
  picture = picture,
  circuit_wire_max_distance = 9,
}

if circuit_connector_definitions and circuit_connector_definitions["chest"] then
  port.circuit_connector = circuit_connector_definitions["chest"]
end

local item = {
  type = "item",
  name = Models.DRONE_PORT,
  icon = "__combat-robot-overhaul-tdc__/graphics/icons/crot-drone-port.png",
  icon_size = 64,
  subgroup = "crot-drone",
  order = "c-port",
  place_result = Models.DRONE_PORT,
  stack_size = 20,
}

data:extend({ port, item })
