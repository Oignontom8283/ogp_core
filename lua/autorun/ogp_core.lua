-- OGP Core loader.
--
-- The core is a set of modules, one folder each under lua/ogp_core/. A module's module.lua lists its
-- files in load order; the prefix of a file name says where it runs:
--   sh_  server and client      sv_  server only      cl_  client only
-- Clients download the files the server sends, so the addon only has to be installed on the server.

if SERVER then AddCSLuaFile() end

OGP = OGP or {}
OGP.Version = "0.23.0"

local FOLDER = "ogp_core/"

-- Load order: a module can use the ones above it.
local MODULES = {
    "log",
    "net",
    "files",
    "objects",
    "addon",
    "commands",
    "keys",
    "config",
    "modules",
    "db",
    "players",
    "permissions",
    "actions",
    "entities",
    "ownership",
    "props",
    "npcs",
    "world",
    "darkrp",
    "money",
    "loadout",
    "jobs",
    "perf",
    "logs",
    "cmd",
    "rules",
    "mod",
    "tickets",
    "spam",
}

local function loadFile(path)
    local prefix = string.sub(string.match(path, "[^/]+$"), 1, 3)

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

-- A module that the server owner switched off is not run on the server (clients still receive its files: without the server's part they do nothing).
for _, module in ipairs(MODULES) do
    local folder = FOLDER .. module .. "/"
    if SERVER then AddCSLuaFile(folder .. "module.lua") end
    local on = not (SERVER and OGP.Modules) or OGP.Modules.Enabled("ogp_core", module)

    for _, name in ipairs(include(folder .. "module.lua")) do
        if on then
            loadFile(folder .. name)
        elseif SERVER then
            local prefix = string.sub(string.match(name, "[^/]+$"), 1, 3)
            if prefix ~= "sv_" then AddCSLuaFile(folder .. name) end
        end
    end
end

-- Addons whose autorun file comes before this one (the game runs them in the order of their names: ogp_admin before ogp_core) wait
-- for this event:
--   if OGP and OGP.CoreLoaded then start() else hook.Add("OGP.CoreLoaded", "my_addon", start) end
OGP.CoreLoaded = true
hook.Run("OGP.CoreLoaded")
