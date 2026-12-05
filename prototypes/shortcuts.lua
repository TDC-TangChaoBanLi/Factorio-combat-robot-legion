data:extend({
    {
        type = "custom-input",
        name = "defend-player",
        key_sequence = "CONTROL + SHIFT + D",
        consuming = "game-only",
        action = "lua"
    },
    {
        type = "shortcut",
        name = "defend-player",
        action = "lua",
        order = "h[combatRobot]",
        technology_to_unlock = "defender",
        associated_control_input = "defend-player",
        toggleable = true,
        icon = "__combat-robot-overhaul-tdc__/graphics/icons/defend-player-x56.png",
        icon_size = 56,
        small_icon = "__combat-robot-overhaul-tdc__/graphics/icons/defend-player-x24.png",
        small_icon_size = 24,
        unavailable_until_unlocked = true,
    },
})