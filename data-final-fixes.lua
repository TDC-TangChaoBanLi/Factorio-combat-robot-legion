--[[
  data-final-fixes：所有 mod 的原型都已创建，这里做"最后一遍"修补。

  本文件做四件事：
    1. 把"所有伤害类型"（含其它模组新增的）补进 9 个无人机的原生抗性
    2. 按设置隐藏原版胶囊 / 原版战斗机器人 / 原版配方，并把原版科技的解锁效果换成我们的
    3. 兼容补丁（UnminableBots）
    4. 可选：打印最终数值表（startup crot-debug-print-balance）

  关于"回滚 CRO 的私改"：CRO 曾把 follower-robot-count-4 的前置改成 {defender}、
  把 electric-weapons-damage-1 的前置改成 {defender}。本 mod 不施加这些修改，
  所以原版科技树天然就是正确的前置，无需反向修复。
]]


local Models = require("prototypes/config/models")
local A = require("prototypes/config/apply")
local B = require("prototypes/config/balance")

-- ============================================================
-- 1. 原生抗性：遍历所有伤害类型，生成完整数组
-- ============================================================
local damage_type_names = {}
for name in pairs(data.raw["damage-type"]) do
  damage_type_names[#damage_type_names + 1] = name
end
table.sort(damage_type_names)

for _, model in ipairs(Models.MODELS) do
  for _, mk in ipairs(Models.MKS) do
    local prototype = data.raw["spider-vehicle"][Models.entity_name(model, mk)]
    if prototype then
      prototype.resistances = A.resistance_array(mk, damage_type_names)
      -- 最后一道保险：SpidertronEnhancements 等模组可能在 data-updates/final-fixes 里给蜘蛛载具加回残骸
      prototype.corpse = nil
      prototype.create_ghost_on_death = false
      prototype.loot = nil
    else
      log("[crot] WARNING: missing entity prototype " .. Models.entity_name(model, mk))
    end
  end
end

-- ============================================================
-- 2. 原版战斗机器人的去留
-- ============================================================
-- 设置已移除：本模组始终隐藏原版战斗机器人/胶囊/配方
local keep_vanilla = false

local VANILLA_CAPSULES = { "defender-capsule", "distractor-capsule", "destroyer-capsule" }
local VANILLA_ROBOTS = { "defender", "distractor", "destroyer" }

-- 原版胶囊 -> 我们的成品配方
local TECH_UNLOCK = {
  defender   = "defender-unit",
  distractor = "sentry-unit",
  destroyer  = "destroyer-unit",
}

if not keep_vanilla then
  for _, name in ipairs(VANILLA_CAPSULES) do
    local capsule = data.raw["capsule"][name]
    if capsule then
      capsule.hidden = true
      capsule.hidden_in_factoriopedia = true
    end
    local recipe = data.raw["recipe"][name]
    if recipe then
      recipe.enabled = false
      recipe.hidden = true
      recipe.hidden_in_factoriopedia = true
    end
  end

  for _, name in ipairs(VANILLA_ROBOTS) do
    local robot = data.raw["combat-robot"][name]
    if robot then
      robot.hidden = true
      robot.hidden_in_factoriopedia = true
    end
  end

  -- 把原版科技的"解锁原版胶囊"换成"解锁我们的无人机"
  for tech_name, our_recipe in pairs(TECH_UNLOCK) do
    local tech = data.raw["technology"][tech_name]
    if tech then
      local kept = {}
      for _, effect in ipairs(tech.effects or {}) do
        local is_vanilla_unlock = effect.type == "unlock-recipe"
          and (effect.recipe == "defender-capsule"
            or effect.recipe == "distractor-capsule"
            or effect.recipe == "destroyer-capsule")
        if not is_vanilla_unlock then kept[#kept + 1] = effect end
      end
      kept[#kept + 1] = { type = "unlock-recipe", recipe = our_recipe }
      tech.effects = kept
    end
  end
end

-- 指令器：随 defender 科技解锁（与"是否启用原版机器人"无关）
-- 指令器原型在阶段 2 实现；在此之前配方不存在，跳过即可

-- 恢复启用 distractor / destroyer 科技（CRO 曾把它们 disabled）
for _, name in ipairs({ "distractor", "destroyer" }) do
  local tech = data.raw["technology"][name]
  if tech then
    tech.enabled = true
    tech.visible_when_disabled = true
  end
end

-- 原版 defender 科技提供基础部署数量；follower-robot-count-1..5 科技提供额外
-- 部署数量。具体数值由 scripts/capacity.lua 读取 researched / level 计算。
-- 原版的 maximum-following-robots-count 效果项只负责跟随名额及其显示，
-- 所以在这些科技的 effects 里各追加一条仅用于显示的 nothing 效果：
--   图标 = 原版防御无人机图标 + 右下角圆圈下标；
--   文字 = 本级加成 + [研究前累计 → 研究后累计]，模仿原版跟随数量的升级显示。
-- 无限档的 nothing 描述在 data 阶段无法随 force 的当前 level 动态计算，
-- 这里显示首级（研究前 +200 → 研究后 +300）；后续等级每级实际仍只加 step。
local DEPLOY_CAPACITY_FINITE = "modifier-description.crot-drone-deploy-capacity"
local DEPLOY_CAPACITY_INFINITE = "modifier-description.crot-drone-deploy-capacity-infinite"
local DEPLOY_CAPACITY_ICON = Models.icon("crot-deploy-capacity-effect.png")

local function add_deploy_capacity_effect(tech, description_key, amount, before, after)
  if not tech then return end
  local effects = tech.effects or {}
  tech.effects = effects
  -- 本模组自己的显示效果先清掉再挂，避免被其它 mod 二次处理或旧测试重复堆积。
  for i = #effects, 1, -1 do
    local effect = effects[i]
    local description = effect.effect_description
    if effect.type == "nothing" and type(description) == "table"
      and (description[1] == DEPLOY_CAPACITY_FINITE or description[1] == DEPLOY_CAPACITY_INFINITE) then
      table.remove(effects, i)
    end
  end
  effects[#effects + 1] = {
    type = "nothing",
    icon = DEPLOY_CAPACITY_ICON,
    icon_size = 64,
    effect_description = {
      description_key,
      tostring(amount),
      tostring(before),
      tostring(after),
    },
  }
end

-- 部署上限的累计值只从实际存在且已计入的科技加成推导，文字与结算同源。
local deploy_capacity_total = 0
local defender_tech = data.raw["technology"]["defender"]
if defender_tech then
  local base = B.deploy.base or 0
  add_deploy_capacity_effect(defender_tech, DEPLOY_CAPACITY_FINITE, base, deploy_capacity_total, deploy_capacity_total + base)
  deploy_capacity_total = deploy_capacity_total + base
end

for level = 1, 4 do
  local tech = data.raw["technology"]["follower-robot-count-" .. level]
  if tech then
    tech.localised_description = { "technology-description.crot-follower-pool" }
    local amount = B.deploy.follower[level] or 0
    add_deploy_capacity_effect(tech, DEPLOY_CAPACITY_FINITE, amount, deploy_capacity_total, deploy_capacity_total + amount)
    deploy_capacity_total = deploy_capacity_total + amount
  end
end

local infinite_tech = data.raw["technology"]["follower-robot-count-5"]
if infinite_tech then
  infinite_tech.localised_description = { "technology-description.crot-follower-pool" }
  local step = B.deploy.follower_infinite_step or 0
  add_deploy_capacity_effect(infinite_tech, DEPLOY_CAPACITY_INFINITE, step, deploy_capacity_total, deploy_capacity_total + step)
end

-- ============================================================
-- 3. 兼容补丁
-- ============================================================
if mods["UnminableBots"] then
  -- CRO 原补丁用 data.raw["unit"]["sentry-unit"]，但该原型实际是 spider-unit，
  -- 会直接 nil 崩溃；这里改为按原型名逐个安全处理。
  for _, name in ipairs(Models.all_entity_names()) do
    local entity = data.raw["spider-vehicle"][name]
    if entity then entity.minable = nil end
  end
end

-- WaterTurret（WaterTurret-revived）的火焰代理实体兼容：
-- 它给每个 fire 原型挂 created_effect，在火焰/酸液位置生成一个 combat-robot
-- "dummy"（WT-fire-dummy / WT-acid-dummy），并把 dummy 势力设成玩家势力的敌人。
-- 问题：无人机的 gun 是引擎自动索敌，会把"敌人势力的 combat-robot"当目标；
-- dummy 只对水/灭火伤害有效（其余 100% 免疫），于是无人机对着火堆一直开火、
-- 打不掉；dummy 还会在地图上按单位画成 1×1 方块，玩家会误以为是敌人。
-- WaterTurret 自己的炮塔走 attack_target_mask / trigger_target_mask 索敌；
-- 关掉 is_military_target 只影响"单位/载具的自动索敌"（WaterTurret 依赖的炮塔掩码不变）。
-- 如果 WaterTurret 的灭火炮塔因此失效，优先回退这一处。
if data.raw["combat-robot"] then
  for _, name in ipairs({ "WT-fire-dummy", "WT-acid-dummy" }) do
    local dummy = data.raw["combat-robot"][name]
    if dummy then
      dummy.is_military_target = false
      dummy.map_color = { 0, 0, 0, 0 }
      dummy.friendly_map_color = { 0, 0, 0, 0 }
      dummy.enemy_map_color = { 0, 0, 0, 0 }
    end
  end
end

-- ============================================================
-- 4. 调试输出
-- ============================================================
A.print_balance()

if A.flag("crot-debug-print-balance", false) then
  local missing = {}
  local function check(proto_type, name)
    if not (data.raw[proto_type] and data.raw[proto_type][name]) then
      missing[#missing + 1] = proto_type .. ":" .. name
    end
  end

  -- 9 个实体
  for _, model in ipairs(Models.MODELS) do
    for _, mk in ipairs(Models.MKS) do
      check("spider-vehicle", Models.entity_name(model, mk))
    end
  end
  check("spider-leg", Models.LEG)
  for _, model in ipairs(Models.MODELS) do
    check("sticker", Models.speed_sticker(model))
  end
  check("collision-layer", "crot_drone")
  check("animation", Models.PORT_HATCH_ANIMATION)

  -- 3 把 gun + 9 个隐藏弹药 + 6 条 beam
  for _, weapon in ipairs(Models.WEAPONS) do
    check("gun", Models.gun_name(weapon))
    for _, mk in ipairs(Models.MKS) do
      check("ammo", Models.ammo_name(weapon, mk))
      if weapon ~= "mg" then
        check("beam", Models.beam_name(weapon, mk))
      end
    end
  end

  -- 3 张无人机配方 + 3 项新科技
  for _, model in ipairs(Models.MODELS) do
    check("recipe", model .. "-unit")
  end
  check("technology", Models.TECH.port)
  check("technology", Models.TECH.upgrade2)
  check("technology", Models.TECH.upgrade3)
  check("shortcut", "give-crot-drone-commander")
  check("custom-input", "give-crot-drone-commander")
  check("mouse-cursor", "crot-commander-cursor")

  -- 6 个召回专用投掷物（3 机型 × port/player），不能再用部署投掷物召回。
  for _, model in ipairs(Models.MODELS) do
    for _, kind in ipairs(Models.RECALL_TARGET_KINDS) do
      check("projectile", Models.recall_projectile(model, kind))
    end
  end

  if #missing == 0 then
    log("[crot] prototype self-check: OK (9 drones, 1 leg, 3 speed stickers, 3 guns, 9 ammo, 6 beams, 3 recipes, 3 techs, port hatch, drone layer, 6 recall projectiles, commander cursor + shortcut)")
  else
    log("[crot] prototype self-check: MISSING -> " .. table.concat(missing, ", "))
  end
end
