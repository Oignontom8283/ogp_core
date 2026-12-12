-- The rules of the game (NPC thinking, god mode, noclip, gravity, spawn limits...): server settings of the game itself that a client
-- cannot change on a dedicated server. OGP changes them for whoever has the permission ogp_core.rules, keeps them in a file and
-- applies them again at each start.
return {
    "sv_rules.lua",
    "cl_rules.lua",
}
