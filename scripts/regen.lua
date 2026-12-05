--[[
  阶段 3：被动回血。

  为什么不用 on_entity_damaged 或每 tick 遍历：
    1000 架无人机如果每 tick 都读一次 health，就是 1000 次属性访问/tick；
    这里把无人机按 unit_number % 60 分桶，每 tick 只处理 1 个桶
    （≈17 次 health 读写/tick），每架事实上"每秒结算一次"。

  回血量 = 最大生命 × 机型基础百分比/秒 × crot-regeneration-multiplier。
  由于按百分比结算，mk 升级后生命变大，回血量自动跟着变大。
]]

local B = require("prototypes/config/balance")
local Runtime = require("scripts/config")

local M = {}

local function regen_multiplier()
  local setting = settings.global["crot-regeneration-multiplier"]
  if setting and type(setting.value) == "number" then return setting.value end
  return 1.0
end

function M.tick()
  local multiplier = regen_multiplier()
  if multiplier <= 0 then return end

  local buckets = Runtime.regen_buckets
  local bucket = game.tick % buckets

  for unit_number, record in pairs(storage.crot.drone) do
    if (unit_number % buckets) == bucket then
      local group = storage.crot.group[record.group_key]
      local entity = group and group.member[unit_number]
      if entity and entity.valid then
        local max_health = entity.max_health
        local health = entity.health
        if health < max_health then
          local percent = B.regen_percent_per_second[record.model] or 0
          local amount = max_health * (percent / 100) * multiplier
          if amount > 0 then
            entity.health = math.min(max_health, health + amount)
          end
        end
      end
    end
  end
end

return M
