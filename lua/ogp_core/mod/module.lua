-- Moderation: kicks, bans, warnings, mutes and gags, in the database, checked when a player connects. The commands (/kick, /ban...) are
-- in sv_mod_commands.lua; OGP Admin and other interfaces use the same functions (OGP.Mod).
return {
    "sv_mod.lua",
    "sv_mod_commands.lua",
}
