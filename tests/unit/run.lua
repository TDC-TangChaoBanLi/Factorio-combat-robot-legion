--[[
  纯数学单元测试：只测 prototypes/config 里的数值合成，不碰游戏 API。
  用 LuaJIT 跑（<0.2s），在真正的 Factorio 测试之前先把"数值算错"这类问题挡住。

  运行：pwsh -File tools/unittest.ps1
]]

local Spec = require("tests.unit.spec")

local ROOT = arg[1] or "."
package.path = ROOT .. "/prototypes/config/?.lua;" .. ROOT .. "/scripts/?.lua;" .. package.path

-- apply.lua 在 require 时读取 settings.startup，这里按场景重建一个桩
local function with_settings(overrides, fn)
  local defaults = {
    ["crot-difficulty-tier"] = 1,
    ["crot-hp-multiplier"] = 1.0,
    ["crot-damage-multiplier"] = 1.0,
    ["crot-resistance-offset"] = 0,
    ["crot-resistance-cap"] = 95,
    ["crot-capacity-multiplier"] = 1.0,
  }
  for k, v in pairs(overrides or {}) do defaults[k] = v end

  local stub = { startup = {} }
  for name, value in pairs(defaults) do
    stub.startup[name] = { value = value }
  end

  local previous = settings
  settings = stub
  for _, module in ipairs({ "apply", "models", "balance" }) do
    package.loaded[module] = nil
  end

  local ok, err = pcall(fn)
  settings = previous
  for _, module in ipairs({ "apply", "models", "balance" }) do
    package.loaded[module] = nil
  end
  if not ok then error(err) end
end

local total_failed = 0

-- ============================================================
-- 1. 默认设置下的生命 / 伤害矩阵
-- ============================================================
with_settings({}, function()
  local A = require("apply")
  local T = Spec.new("balance/health-damage")

  local health = {
    defender  = { mk1 = 80,   mk2 = 160, mk3 = 320 },
    sentry    = { mk1 = 180,  mk2 = 360, mk3 = 720 },
    destroyer = { mk1 = 300,  mk2 = 600, mk3 = 1200 },
  }
  for model, by_mk in pairs(health) do
    for mk, expected in pairs(by_mk) do
      T:eq(A.health(model, mk), expected, "health " .. model .. " " .. mk)
    end
  end

  local damage = {
    mg    = { mk1 = 8,  mk2 = 12, mk3 = 18 },
    laser = { mk1 = 12, mk2 = 18, mk3 = 27 },
    arc   = { mk1 = 30, mk2 = 45, mk3 = 68 },
  }
  for weapon, by_mk in pairs(damage) do
    for mk, expected in pairs(by_mk) do
      T:eq(A.gun_damage(weapon, mk), expected, "damage " .. weapon .. " " .. mk)
    end
  end

  T:eq(A.resistance_percent("fire", "mk1"), 80, "resist fire mk1")
  T:eq(A.resistance_percent("physical", "mk3"), 45, "resist physical mk3")
  T:eq(A.resistance_percent("poison", "mk2"), 40, "resist poison mk2")
  T:eq(A.resistance_percent("electric", "mk3"), 70, "resist electric mk3")

  T:eq(A.recipe_amount(3), 3, "recipe amount default")

  total_failed = total_failed + T:report()
end)

-- ============================================================
-- 2. 难度档 3 + 玩家倍率叠加
-- ============================================================
with_settings({
  ["crot-difficulty-tier"] = 3,
  ["crot-hp-multiplier"] = 2.0,
  ["crot-damage-multiplier"] = 0.5,
}, function()
  local A = require("apply")
  local T = Spec.new("balance/tier3-multipliers")

  -- 300 × 2.5(档) × 2.0(玩家) = 1500
  T:eq(A.health("destroyer", "mk1"), 1500, "tier3 destroyer mk1 health")
  -- 1200 × 2.5 × 2.0 = 6000
  T:eq(A.health("destroyer", "mk3"), 6000, "tier3 destroyer mk3 health")
  -- 8 × 1.0(mk1) × 3.5(档) × 0.5(玩家) = 14
  T:eq(A.gun_damage("mg", "mk1"), 14, "tier3 mg with 0.5 player multiplier")
  -- 抗性不随难度档缩放
  T:eq(A.resistance_percent("fire", "mk1"), 80, "resist not scaled by tier")

  total_failed = total_failed + T:report()
end)

-- ============================================================
-- 3. 抗性偏移 / 上限夹取
-- ============================================================
with_settings({
  ["crot-resistance-offset"] = 10,
  ["crot-resistance-cap"] = 95,
}, function()
  local A = require("apply")
  local T = Spec.new("balance/resistance-clamp")

  T:eq(A.resistance_percent("fire", "mk1"), 90, "fire 80 + 10")
  T:eq(A.resistance_percent("fire", "mk3"), 95, "fire 90 + 10 capped at 95")
  T:eq(A.resistance_percent("acid", "mk3"), 95, "acid 85 + 10 capped at 95")
  T:eq(A.resistance_percent("physical", "mk1"), 35, "physical 25 + 10")

  total_failed = total_failed + T:report()
end)

with_settings({ ["crot-resistance-offset"] = -50 }, function()
  local A = require("apply")
  local T = Spec.new("balance/resistance-floor")
  T:eq(A.resistance_percent("physical", "mk1"), 0, "negative offset floors at 0")
  T:eq(A.resistance_percent("fire", "mk1"), 30, "fire 80 - 50")
  total_failed = total_failed + T:report()
end)

-- ============================================================
-- 4. 配方加价（向上取整，最小 1）
-- ============================================================
-- ============================================================
-- 5. 最大部署数量映射（原版 follower 科技）
-- ============================================================
local B = require("balance")
local T = Spec.new("balance/capacity")
T:eq(B.deploy.base, 20, "deploy limit base")
T:eq(B.deploy.follower[1], 55, "follower tech 1 bonus")
T:eq(B.deploy.follower[4], 500, "follower tech 4 bonus")
T:eq(B.deploy.follower_infinite_step, 1000, "follower infinite step")

local Capacity = require("capacity")
local force = { technologies = {
  ["follower-robot-count-1"] = { researched = true },
  ["follower-robot-count-4"] = { researched = true },
  ["follower-robot-count-5"] = { level = 2 },
} }
T:eq(Capacity.tech_value(force), 2575, "20 + 55 + 500 + 2×1000")

local old_storage = storage
storage = { crot = { drone = {
  [1] = { player_index = 1, mode = "follow" },
  [2] = { player_index = 1, mode = "follow" },
  [3] = { player_index = 1, mode = "defend" },
  [4] = { player_index = 2, mode = "follow" },
} } }
T:eq(Capacity.follow_count(1), 2, "follow count per player")
T:eq(Capacity.follow_count(1, 1), 1, "follow count excludes switching unit")
T:eq(Capacity.follow_count(2), 1, "follow count other player")
storage = old_storage

total_failed = total_failed + T:report()

-- ============================================================
-- 6. AI 纯数学 + 弹药命名
-- ============================================================
total_failed = total_failed + require("tests.unit.ai_math").run()
total_failed = total_failed + require("tests.unit.ammo").run()

-- ============================================================
-- 7. UI 渲染契约（LuaJIT + GUI mock；无头环境没有玩家，只能测到渲染层）
-- ============================================================
local UIContract = require("tests.unit.ui_contract")
total_failed = total_failed + UIContract.run()

-- ============================================================
-- 8. 覆盖层可见性设置
-- ============================================================
total_failed = total_failed + require("tests.unit.overlays").run()

print(string.format("=== unit tests: %s ===", total_failed == 0 and "ALL PASS" or (total_failed .. " FAILED")))
os.exit(total_failed == 0 and 0 or 1)
