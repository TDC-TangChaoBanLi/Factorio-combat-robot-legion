--[[
  武器效果层（替代原版 gun + 弹药）。

  为什么改成"效果"：
    原版 spider-vehicle 的枪必须往 spider_ammo 里放一个对应 ammo_category 的物品才能开火，
    而实际打出的效果由**弹药物品**的 ammo_type 决定（不是 gun 的 attack_parameters.ammo_type）。
    这导致：
      - 必须维护 3 种专用弹药占位物品；
      - mg 的打不出 balance 里配置的 mk 伤害（会退化成原版弹药的 8 点）。
    现在改成脚本结算：每个 AI 轮次按 cooldown 直接 LuaEntity.damage()（走原版抗性），
    再生成枪口/命中特效或纯视觉 beam。没有弹药、没有 gun 原型、没有 ammo_category。

  目标来源：
    1. 攻击模式：record.combat_target（组级 AI 选出的 LuaEntity）
    2. 其它模式：group.enemies（每组一次 find_entities_filtered，缓存实体）

  伤害只写一处：prototypes/config/balance.lua 的 B.guns + apply.A.gun_damage。
]]

local Models = require("prototypes/config/models")
local B = require("prototypes/config/balance")
local A = require("prototypes/config/apply")

local M = {}

-- 与 ai.lua 的扫描保持一致（原版没有抽象的 "turret" 类型）
local ENEMY_TYPES = {
  "unit",
  "ammo-turret",
  "electric-turret",
  "fluid-turret",
  "artillery-turret",
  "unit-spawner",
  "segmented-unit",
  "spider-unit",
}

local function distance2(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

--- 以无人机自身为中心扫描最近的敌人。
--- group.enemies 每轮只围绕"玩家/组焦点"扫一次；无人机被丢到远处的虫群里时
--- 缓存里没有目标，必须靠这个本地扫描才能开火（也是攻击模式找附近敌人的兜底）。
function M.find_nearby_enemy(entity, range)
  if not (entity and entity.valid) then return nil end

  local position = entity.position
  local area = {
    { position.x - range, position.y - range },
    { position.x + range, position.y + range },
  }

  local best, best2 = nil, range * range
  for _, enemy in ipairs(entity.surface.find_entities_filtered({
    area = area,
    force = "enemy",
    type = ENEMY_TYPES,
    limit = 20,
  })) do
    if enemy.valid then
      local d2 = distance2(position, enemy.position)
      if d2 < best2 then
        best, best2 = enemy, d2
      end
    end
  end

  return best
end

-- 每种机型一次齐射的冷却按最长的那把武器算（当前三把都是 20 tick）
local function volley_cooldown(model)
  local cooldown = 1
  for _, weapon in ipairs(B.model_guns[model]) do
    cooldown = math.max(cooldown, B.guns[weapon].cooldown)
  end
  return cooldown
end

-- 每种机型的最远射程（用来决定先找谁当目标）
local function max_range(model)
  local range = 0
  for _, weapon in ipairs(B.model_guns[model]) do
    range = math.max(range, B.guns[weapon].range)
  end
  return range
end

local function distance2(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

--- 最近的、在 range 内的敌人；攻击模式优先用它自己的 combat_target
local function find_target(entity, record, group, range)
  local range2 = range * range

  local target = record.combat_target
  if target and target.valid and distance2(entity.position, target.position) <= range2 then
    return target
  end

  local best, best2 = nil, range2
  for _, enemy in pairs(group.enemies) do
    if enemy.valid then
      local d2 = distance2(entity.position, enemy.position)
      if d2 < best2 then
        best, best2 = enemy, d2
      end
    end
  end

  if best then return best end

  -- 组缓存里没有（玩家/组焦点离无人机太远）时，退回无人机自身范围扫描
  return M.find_nearby_enemy(entity, range)
end

--- 一次武器命中的视觉表现（伤害已在调用处结算）
local function play_effect(entity, target, weapon, record)
  local surface = entity.surface

  if B.guns[weapon].kind == "beam" then
    surface.create_entity({
      name = Models.beam_name(weapon, record.mk),
      position = entity.position,
      source_position = entity.position,
      target = target,
      force = entity.force,
    })
  else
    -- 机枪：原版子弹也是 hitscan，这里用枪口火光 + 命中爆点
    -- explosion-gunshot 是"定向爆炸"，必须给 target 才能创建
    surface.create_entity({
      name = "explosion-gunshot",
      position = entity.position,
      target = target,
      force = entity.force,
    })
    surface.create_entity({
      name = "explosion-hit",
      position = target.position,
      force = entity.force,
    })
  end
end

--- 单机开火：一个 AI 轮次最多一轮齐射
function M.fire(entity, record, group)
  if not (entity and entity.valid and group) then return end

  local now = game.tick
  if (record.next_shot or 0) > now then return end

  local target = find_target(entity, record, group, max_range(record.model))
  if not target then return end

  -- 攻击模式：附近敌人（本地扫描发现的）直接锁成 combat_target，
  -- 下一轮 AI 会围绕它盘旋；否则只会在原地打，永远不会进入盘旋。
  if record.mode == "attack" and not record.combat_target then
    record.combat_target = target
    record.attack_committed = true
  end

  local fired = false
  for _, weapon in ipairs(B.model_guns[record.model]) do
    local spec = B.guns[weapon]
    if target.valid and distance2(entity.position, target.position) <= spec.range * spec.range then
      -- 先出特效再结算伤害：目标可能被这一发打死，beam 需要有效目标才能创建
      play_effect(entity, target, weapon, record)
      target.damage(A.gun_damage(weapon, record.mk), entity.force.name,
        spec.damage_type, entity, entity)
      fired = true
    end
  end

  if fired then
    record.next_shot = now + volley_cooldown(record.model)
  end
end

return M
