--[[
  移动速度档：给每架无人机挂一个隐藏贴纸（vehicle_speed_modifier）。

  为什么用贴纸（2.1 实测结论）：
    - 机体速度由引擎硬编码的蜘蛛动量模型决定，spider-leg 的腿速参数对巡航速度无效；
    - 装备的 movement_bonus 能缩放推力，但装备网格会被蓝图复制，蓝图施工会等待
      隐藏装备物品，等于让无人机蓝图失效；
    - sticker 的 vehicle_speed_modifier 直接缩放载具速度（实测 0.5 -> 约 0.5x），
      且贴纸是运行时实体、不进蓝图、不需要电。

  规则：每架恰好一个本机型贴纸（同机型的旧贴纸保留；别的机型的本模组贴纸删掉；
  其它 mod 的贴纸不动）。贴纸有时长，维护时发现缺失会补。

  改数值：prototypes/config/balance.lua 的 B.speed_modifier（需重启游戏）。
]]

local Models = require("prototypes/config/models")

local Speed = {}

local PREFIX = "crot-drone-speed-"

local function is_our_sticker(name)
  return name ~= nil and name:sub(1, #PREFIX) == PREFIX
end

--- 让这架无人机恰好挂一个本机型的速度贴纸。幂等，可在登记/维护/换装时反复调用。
function Speed.ensure(entity, model)
  if not (entity and entity.valid) then return end

  local wanted = Models.speed_sticker(model)
  local found = false
  local stale = nil

  for _, sticker in pairs(entity.stickers or {}) do
    if sticker and sticker.valid and is_our_sticker(sticker.name) then
      if sticker.name == wanted and not found then
        found = true
      else
        stale = stale or {}
        stale[#stale + 1] = sticker
      end
    end
  end

  if stale then
    for _, sticker in ipairs(stale) do sticker.destroy() end
  end

  if not found then
    local created = entity.surface.create_entity({
      name = wanted,
      position = entity.position,
      target = entity,
    })
    if not created then
      log("[crot] failed to apply speed sticker " .. wanted .. " to " .. tostring(entity.unit_number))
    end
  end
end

--- 临时摘掉本模组的全部速度贴纸（脱困用）。
--- 下一轮维护里的 Speed.ensure 会自动补回本机型贴纸，因此只会快 1 秒左右。
--- @return integer 摘掉的贴纸数量
function Speed.strip(entity)
  if not (entity and entity.valid) then return 0 end

  local removed = 0
  for _, sticker in pairs(entity.stickers or {}) do
    if sticker and sticker.valid and is_our_sticker(sticker.name) then
      sticker.destroy()
      removed = removed + 1
    end
  end
  return removed
end

return Speed
