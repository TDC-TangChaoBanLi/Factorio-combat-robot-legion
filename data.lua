--[[
  data 阶段入口
  顺序说明：
    1. 先声明无人机专用碰撞层（entities.lua 的 collision_mask 引用它）
    2. items / guns / beams 只定义原型，彼此只靠"名字字符串"引用，顺序无所谓
    3. entities 引用枪名（字符串），也不依赖原型已创建
    4. recipes / technology 引用物品名（字符串）
  真正的数值合成在 prototypes/config/apply.lua，抗性补全在 data-final-fixes.lua。
]]

-- 无人机只和同层互撞：不撞建筑/单位/水/墙，但仍保留机体之间的碰撞体积。
data:extend({
  { type = "collision-layer", name = "crot_drone" },
})

require("prototypes/items")
require("prototypes/custom-inputs")
require("prototypes/beams")
require("prototypes/guns")
require("prototypes/shortcuts")
require("prototypes/ui-sprites")
require("prototypes/stickers")

require("prototypes/entities")
require("prototypes/projectiles")
require("prototypes/capsules")

require("prototypes/recipes")
require("prototypes/technology")
require("prototypes/drone-port")
