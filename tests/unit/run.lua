--[[
  纯数学单元测试：只测 prototypes/config 里的数值合成，不碰游戏 API。
  用 LuaJIT 跑（<0.2s），在真正的 Factorio 测试之前先把"数值算错"这类问题挡住。

  运行：pwsh -File tools/unittest.ps1
]]

local Spec = require("tests.unit.spec")

local ROOT = arg[1] or "."
-- ROOT/?.lua 让 "scripts/targeting" 这类模块路径也能解析（targeting → markers → overlays）。
package.path = ROOT .. "/?.lua;" .. ROOT .. "/prototypes/config/?.lua;" .. ROOT .. "/scripts/?.lua;" .. package.path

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
    defender  = { mk1 = 40,  mk2 = 60,  mk3 = 100 },
    sentry    = { mk1 = 80,  mk2 = 120, mk3 = 200 },
    destroyer = { mk1 = 120, mk2 = 180, mk3 = 300 },
  }
  for model, by_mk in pairs(health) do
    for mk, expected in pairs(by_mk) do
      T:eq(A.health(model, mk), expected, "health " .. model .. " " .. mk)
    end
  end

  local damage = {
    mg    = { mk1 = 4,  mk2 = 6,  mk3 = 10 },
    laser = { mk1 = 8,  mk2 = 12, mk3 = 20 },
    arc   = { mk1 = 12, mk2 = 18, mk3 = 30 },
  }
  for weapon, by_mk in pairs(damage) do
    for mk, expected in pairs(by_mk) do
      T:eq(A.gun_damage(weapon, mk), expected, "damage " .. weapon .. " " .. mk)
    end
  end

  T:eq(A.resistance_percent("fire", "mk1"), 45, "resist fire mk1")
  T:eq(A.resistance_percent("physical", "mk3"), 50, "resist physical mk3")
  T:eq(A.resistance_percent("poison", "mk2"), 85, "resist poison mk2")
  T:eq(A.resistance_percent("electric", "mk3"), 80, "resist electric mk3")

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

  -- 120 × 2.0(档) × 2.0(玩家) = 480
  T:eq(A.health("destroyer", "mk1"), 480, "tier3 destroyer mk1 health")
  -- 300 × 2.0 × 2.0 = 1200
  T:eq(A.health("destroyer", "mk3"), 1200, "tier3 destroyer mk3 health")
  -- 4 × 1.0(mk1) × 2.0(档) × 0.5(玩家) = 4
  T:eq(A.gun_damage("mg", "mk1"), 4, "tier3 mg with 0.5 player multiplier")
  -- 抗性不随难度档缩放
  T:eq(A.resistance_percent("fire", "mk1"), 45, "resist not scaled by tier")

  total_failed = total_failed + T:report()
end)

-- ============================================================
-- 3. 抗性偏移 / 上限夹取
-- ============================================================
with_settings({
  ["crot-resistance-offset"] = 50,
  ["crot-resistance-cap"] = 95,
}, function()
  local A = require("apply")
  local T = Spec.new("balance/resistance-clamp")

  T:eq(A.resistance_percent("fire", "mk1"), 95, "fire 45 + 50 capped at 95")
  T:eq(A.resistance_percent("fire", "mk3"), 95, "fire 70 + 50 capped at 95")
  T:eq(A.resistance_percent("acid", "mk3"), 95, "acid 60 + 50 capped at 95")
  T:eq(A.resistance_percent("physical", "mk1"), 75, "physical 25 + 50")

  total_failed = total_failed + T:report()
end)

with_settings({ ["crot-resistance-offset"] = -50 }, function()
  local A = require("apply")
  local T = Spec.new("balance/resistance-floor")
  T:eq(A.resistance_percent("physical", "mk1"), 0, "negative offset floors at 0")
  T:eq(A.resistance_percent("poison", "mk3"), 40, "poison 90 - 50")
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
T:eq(B.deploy.base, 15, "defender tech base deploy bonus")
T:eq(B.deploy.follower[1], 25, "follower tech 1 bonus")
T:eq(B.deploy.follower[2], 30, "follower tech 2 bonus")
T:eq(B.deploy.follower[3], 50, "follower tech 3 bonus")
T:eq(B.deploy.follower[4], 80, "follower tech 4 bonus")
T:eq(B.deploy.follower_infinite_step, 100, "follower infinite step")

local Capacity = require("capacity")
local no_defender = { technologies = {
  ["follower-robot-count-1"] = { researched = true },
  ["follower-robot-count-4"] = { researched = true },
} }
T:eq(Capacity.tech_value({ technologies = {} }), 0, "no researched technologies means no deploy capacity")
T:eq(Capacity.tech_value(no_defender), 105, "without defender no +15 base: only 25 + 80 follower bonuses")

local only_untouched_infinite = { technologies = {
  ["follower-robot-count-5"] = { researched = false, level = 5 },
} }
T:eq(Capacity.tech_value(only_untouched_infinite), 0, "unresearched infinite at level 5 contributes nothing")

local force = { technologies = {
  ["defender"] = { researched = true },
  ["follower-robot-count-1"] = { researched = true },
  ["follower-robot-count-4"] = { researched = true },
  ["follower-robot-count-5"] = { level = 6 }, -- one completed infinite research beyond level 5
} }
T:eq(Capacity.tech_value(force), 220, "15 + 25 + 80 + 1×100")

local all_finite = { technologies = {
  ["defender"] = { researched = true },
  ["follower-robot-count-1"] = { researched = true },
  ["follower-robot-count-2"] = { researched = true },
  ["follower-robot-count-3"] = { researched = true },
  ["follower-robot-count-4"] = { researched = true },
  ["follower-robot-count-5"] = { level = 6 }, -- first completed infinite level
} }
T:eq(Capacity.tech_value(all_finite), 300, "15 + 25 + 30 + 50 + 80 + 100")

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
-- 5b. 移动速度档位 / 隐藏速度贴纸
-- ============================================================
do
  local Models = require("models")
  local T = Spec.new("balance/movement")
  local modifier = B.speed_modifier

  T:eq(modifier.destroyer, 1.0, "move: destroyer keeps the 1.0.1 speed (1.0 modifier)")
  T:eq(modifier.defender, modifier.destroyer, "move: defender uses the destroyer speed")
  T:eq(modifier.sentry, modifier.destroyer, "move: sentry uses the destroyer speed")
  T:truthy(modifier.defender > 0, "move: defender modifier is positive")

  local seen = {}
  for _, model in ipairs(Models.MODELS) do
    local name = Models.speed_sticker(model)
    T:truthy(seen[name] == nil, "move: sticker name is unique for " .. model)
    seen[name] = true
  end

  total_failed = total_failed + T:report()
end

-- ============================================================
-- 6. AI 纯数学 + 弹药命名
-- ============================================================
total_failed = total_failed + require("tests.unit.ai_math").run()
total_failed = total_failed + require("tests.unit.combat_steering").run()
total_failed = total_failed + require("tests.unit.difficulty").run()
total_failed = total_failed + require("tests.unit.ammo").run()
total_failed = total_failed + require("tests.unit.port_filters").run()
total_failed = total_failed + require("tests.unit.targeting").run()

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
