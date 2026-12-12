--[[
  隐藏贴纸：按机型缩放蜘蛛机甲的移动速度。

  为什么用 sticker（2.1 实测结论）：
    - spider-vehicle 原型没有速度字段；spider-leg 的 initial_movement_speed /
      movement_acceleration 只影响落脚动画，机体速度是引擎硬编码的动量模型
      （推力 0.007/tick、阻尼 0.97/tick，上限 ≈0.233 格/tick），改腿速实测无效。
    - 装备的 movement_bonus 也能缩放推力，但装备网格会被复制进蓝图：蓝图施工
      会等待这些隐藏装备物品，等于让无人机蓝图失效。
    - sticker 的 vehicle_speed_modifier 直接缩放载具速度（实测 0.5 -> 约 0.5x、
      1.5 -> 约 1.5x），而 sticker 是运行时实体、不进蓝图、不需要电，最合适。

  做法：
    - 每机型一个隐藏 sticker，vehicle_speed_modifier 来自 balance.speed_modifier；
    - 运行时由 scripts/speed.lua 在生成/换装/维护时保证每架恰好一个本机型贴纸
      （贴纸有 2^31-1 tick 的时长，维护时发现缺失会补）。
]]

local Models = require("config/models")
local B = require("config/balance")

local EMPTY = { filename = "__core__/graphics/empty.png", width = 1, height = 1, frame_count = 1 }

local prototypes = {}
for _, model in ipairs(Models.MODELS) do
  prototypes[#prototypes + 1] = {
    type = "sticker",
    name = Models.speed_sticker(model),
    duration_in_ticks = 2147483647,
    animation = { layers = { EMPTY } },
    vehicle_speed_modifier = B.speed_modifier[model],
  }
end

data:extend(prototypes)
