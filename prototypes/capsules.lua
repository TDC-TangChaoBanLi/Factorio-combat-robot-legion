local sounds = require("__base__/prototypes/entity/sounds")
local item_sounds = require("__base__/prototypes/item_sounds")
local Models = require("config/models")

-- 图标：原版胶囊图标 + 无人机角标（画风与原版一致）
local CAPSULE_ICON = {
  defender  = "__base__/graphics/icons/defender-capsule.png",
  sentry    = "__base__/graphics/icons/distractor-capsule.png",
  destroyer = "__base__/graphics/icons/destroyer-capsule.png",
}

data:extend({
    {
        type = "capsule",
        name = "defender-unit-capsule",
        icons = Models.item_icons(CAPSULE_ICON.defender, Models.BADGE.drone),
        place_result = "defender-unit",
        capsule_action =
        {
            type = "throw",
            attack_parameters = 
            {
                type = "projectile",
                activation_type = "throw",
                ammo_category = "capsule",
                projectile_creation_distance = 0.6,
                cooldown = 30,
                range = 25,
                ammo_type = 
                {
                    category = "capsule",
                    target_type = "position",
                    action = 
                    {
                        {                                
                            type = "direct",
                            action_delivery = 
                            {
                                type = "projectile",
                                projectile = "defender-unit-capsule",
                                starting_speed = 0.3
                            }
                        },
                        {
                            type = "direct",
                            action_delivery = 
                            {
                                type = "instant",
                                target_effects = 
                                {
                                    type = "play-sound",
                                    sound = sounds.throw_projectile,
                                }
                            }
                        }
                    }
                }
            }
        },
        subgroup = "capsule",
        -- order = "d[defender-unit-capsule]",
        order = "d-a",
        inventory_move_sound = item_sounds.grenade_inventory_move,
        pick_sound = item_sounds.grenade_inventory_pickup,
        drop_sound = item_sounds.grenade_inventory_move,
        stack_size = 100,
        weight = 10*kg
    },
    {
        type = "capsule",
        name = "sentry-unit-capsule",
        icons = Models.item_icons(CAPSULE_ICON.sentry, Models.BADGE.drone),
        -- hidden_in_factoriopedia = true,
        place_result = "sentry-unit",
        capsule_action = 
        {
            type = "throw",
            attack_parameters = 
            {
                type = "projectile",
                activation_type = "throw",
                ammo_category = "capsule",
                projectile_creation_distance = 0.6,
                cooldown = 30,
                range = 25,
                ammo_type = 
                {
                    category = "capsule",
                    target_type = "position",
                    action = 
                    
                    {
                        {
                            type = "direct",
                            action_delivery = 
                            {
                                -- type = "instant",
                                -- target_effects = 
                                -- {
                                --     type = "damage",
                                --     damage = {type = "physical", amount = 0}
                                -- },
                                type = "projectile",
                                projectile = "sentry-unit-capsule",
                                starting_speed = 0.3
                            }
                        },
                        {
                            type = "direct",
                            action_delivery = 
                            {
                                type = "instant",
                                target_effects = 
                                {
                                    {
                                        type = "play-sound",
                                        sound = sounds.throw_projectile,
                                    }
                                }
                            }
                        },
                        -- {
                        --     type = "direct",
                        --     action_delivery = 
                        --     {
                        --         type = "instant",
                        --         target_effects = 
                        --         {
                        --             {
                        --                 type = "create-entity",
                        --                 entity_name = "sentry-unit",
                        --                 show_in_tooltip = true,
                        --             }
                        --         }
                        --     }
                        -- }
                    }
                }
            }
        },
        subgroup = "capsule",
        order = "e[sentry-unit-capsule]",
        inventory_move_sound = item_sounds.robotic_inventory_move,
        pick_sound = item_sounds.robotic_inventory_pickup,
        drop_sound = item_sounds.robotic_inventory_move,
        stack_size = 100,
        weight = 20*kg
    },
    {
        type = "capsule",
        name = "destroyer-unit-capsule",
        icons = Models.item_icons(CAPSULE_ICON.destroyer, Models.BADGE.drone),
        -- hidden_in_factoriopedia = true,
        place_result = "destroyer-unit",
        capsule_action = 
        {
            type = "throw",
            attack_parameters = 
            {
                type = "projectile",
                activation_type = "throw",
                ammo_category = "capsule",
                cooldown = 30,
                projectile_creation_distance = 0.6,
                range = 20,
                ammo_type = 
                {
                    category = "capsule",
                    target_type = "position",
                    action = 
                    {
                        {                                
                            type = "direct",
                            action_delivery = 
                            {
                                -- type = "instant",
                                -- target_effects = 
                                -- {
                                --     type = "damage",
                                --     damage = {type = "physical", amount = 0}
                                -- }
                                type = "projectile",
                                projectile = "destroyer-unit-capsule",
                                starting_speed = 0.3
                            }
                        },
                        {
                            type = "direct",
                            action_delivery = 
                            {
                                type = "instant",
                                target_effects = 
                                {
                                    {
                                        type = "play-sound",
                                        sound = sounds.throw_projectile,
                                    }
                                }
                            }
                        }
                    }
                }
            }
        },
        subgroup = "capsule",
        order = "f[destroyer-capsule]",
        inventory_move_sound = item_sounds.robotic_inventory_move,
        pick_sound = item_sounds.robotic_inventory_pickup,
        drop_sound = item_sounds.robotic_inventory_move,
        stack_size = 100,
        weight = 40*kg
    }
})