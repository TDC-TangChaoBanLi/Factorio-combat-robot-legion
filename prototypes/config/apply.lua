--[[
  作用：把 config 里的数字按"难度档 × 玩家倍率 × 取整规则"合成为最终原型数值
  生效阶段：data（只在 data 阶段被 require）
  关联设置：crot-difficulty-tier / crot-hp-multiplier / crot-damage-multiplier /
            crot-resistance-offset / crot-resistance-cap / crot-recipe-cost-multiplier /
            crot-capacity-multiplier
  修改说明：公式本身是"设计"，正常调参请改 balance.lua 或游戏内设置；
            确实要改规则（如改成向下取整）才动本文件。
]]

local Models = require("models")
local B = require("balance")

local A = {}

-- ---------- 小工具 ----------

local function startup_value(name)
  local s = settings.startup[name]
  return s and s.value
end

function A.number(name, default)
  local v = startup_value(name)
  if type(v) ~= "number" then return default end
  return v
end

function A.flag(name, default)
  local v = startup_value(name)
  if type(v) ~= "boolean" then return default end
  return v
end

function A.round(v)
  return math.floor(v + 0.5)
end

function A.clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- ---------- 全局倍率（只在 data 阶段读一次） ----------

local tier_index = A.number("crot-difficulty-tier", 1)
local tier = B.difficulty[tier_index] or B.difficulty[1]
local hp_mult = A.number("crot-hp-multiplier", 1.0)
local dmg_mult = A.number("crot-damage-multiplier", 1.0)
local res_offset = A.number("crot-resistance-offset", 0)
local res_cap = A.number("crot-resistance-cap", 95)
local recipe_mult = A.number("crot-recipe-cost-multiplier", 1.0)
local capacity_mult = A.number("crot-capacity-multiplier", 1.0)

A.tier_index = tier_index
A.tier = tier

-- ---------- 数值合成 ----------

-- 最终生命
function A.health(model, mk)
  return math.max(1, A.round(B.health[model][mk] * tier.hp * hp_mult))
end

-- 最终枪械伤害（每个 mk 一份）
function A.gun_damage(weapon, mk)
  return math.max(1, A.round(B.guns[weapon].damage * B.mk_damage_multiplier[mk] * tier.dmg * dmg_mult))
end

-- 单个伤害类型的最终抗性百分比
function A.resistance_percent(damage_type, mk)
  local base = B.resistances[mk]
  local value = (base and base[damage_type]) or B.unlisted_damage_resistance
  return A.clamp(A.round(value + res_offset), 0, res_cap)
end

-- 某个 mk 的完整抗性数组（覆盖传入的伤害类型集合）
function A.resistance_array(mk, damage_type_names)
  local out = {}
  for _, name in ipairs(damage_type_names) do
    out[#out + 1] = { type = name, percent = A.resistance_percent(name, mk) }
  end
  return out
end

-- 配方材料数量
function A.recipe_amount(base_amount)
  return math.max(1, math.ceil(base_amount * recipe_mult))
end

-- 数量池第 i 档
function A.capacity(i)
  return math.max(1, math.floor(B.capacity[i] * capacity_mult))
end

function A.capacity_infinite_step()
  return math.max(1, math.floor(B.capacity_infinite_step * capacity_mult))
end

-- ---------- 调试：把所有合成结果打到日志 ----------

function A.print_balance()
  if not A.flag("crot-debug-print-balance", false) then return end
  log("================ CRO-TDC balance ================")
  log(string.format("difficulty-tier=%d  hp=%.2f dmg=%.2f res_offset=%d res_cap=%d",
    tier_index, tier.hp, tier.dmg, res_offset, res_cap))
  for _, model in ipairs(Models.MODELS) do
    for _, mk in ipairs(Models.MKS) do
      local guns = {}
      for _, weapon in ipairs(B.model_guns[model]) do
        guns[#guns + 1] = string.format("%s=%d", weapon, A.gun_damage(weapon, mk))
      end
      log(string.format("%-26s hp=%-6d regen=%.2f%%/s  %s",
        Models.entity_name(model, mk),
        A.health(model, mk),
        B.regen_percent_per_second[model],
        table.concat(guns, " ")))
    end
  end
  for _, mk in ipairs(Models.MKS) do
    local parts = {}
    for _, damage_type in ipairs({ "physical", "impact", "explosion", "fire", "acid", "laser", "electric", "poison" }) do
      parts[#parts + 1] = string.format("%s=%d%%", damage_type, A.resistance_percent(damage_type, mk))
    end
    log(string.format("resistances %s: %s", mk, table.concat(parts, " ")))
  end
  log("================================================")
end

return A
