-- OGP Core bootstrap: loads the core files in the right realm.

-- Clients download this file and the ones listed below from the server: the addon only has to be
-- installed on the server, not on the Workshop.
if SERVER then AddCSLuaFile() end

OGP = OGP or {}
OGP.Version = "0.1.0"

local FOLDER = "ogp_core/"

-- Order matters. sh_ = both realms, sv_ = server only, cl_ = client only.
local FILES = {
    "sh_log.lua",
    "sh_files.lua",
    "sh_net.lua",
    "sh_addon.lua",
    "sh_permissions.lua",
    "sh_commands.lua",
    "sv_commands.lua",
    "cl_commands.lua",
    "sh_keys.lua",
    "sv_keys.lua",
    "cl_keys.lua",
    "sv_players.lua",
    "sv_entities.lua",
    "sv_world.lua",
}

for _, name in ipairs(FILES) do
    local path = FOLDER .. name
    local prefix = string.sub(name, 1, 3)

    if prefix == "sv_" then
        if SERVER then include(path) end
    elseif prefix == "cl_" then
        if SERVER then AddCSLuaFile(path) end
        if CLIENT then include(path) end
    else
        if SERVER then AddCSLuaFile(path) end
        include(path)
    end
end
