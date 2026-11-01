local Permissions = OGP.Permissions

local FORMAT = 1
local FILE = "ogp/permissions.json"
local GRANT_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"
local WILDCARD_PATTERN = "^[a-z][a-z0-9_.]*%.%*$"

local grants -- player id -> { [permission or pattern] = true }, loaded on first use

local function load()
    if grants then return grants end
    grants = {}
    local data = OGP.Files.ReadJSON(FILE, FORMAT)
    if data and type(data.players) == "table" then
        for id, list in pairs(data.players) do
            if type(id) == "string" and type(list) == "table" then
                grants[id] = {}
                for _, name in ipairs(list) do
                    if type(name) == "string" then grants[id][name] = true end
                end
            end
        end
    end
    return grants
end

local function sortedGrants(set)
    local list = {}
    for name in pairs(set or {}) do list[#list + 1] = name end
    table.sort(list)
    return list
end

local function save()
    local players = {}
    for id, set in pairs(grants) do
        if next(set) ~= nil then players[id] = sortedGrants(set) end
    end
    return OGP.Files.WriteJSON(FILE, { format = FORMAT, players = players })
end

local function isValidGrant(name)
    return type(name) == "string" and (name == "*" or string.match(name, GRANT_PATTERN) ~= nil or string.match(name, WILDCARD_PATTERN) ~= nil)
end

local function matches(grant, name)
    if grant == "*" or grant == name then return true end
    if string.sub(grant, -2) == ".*" then
        return string.sub(name, 1, #grant - 1) == string.sub(grant, 1, -2)
    end
    return false
end

-- Grants a permission to the player with this id: a name ("ogp.player.kill"), a wildcard
-- ("ogp.player.*") or everything ("*"). Returns true, or false and a message.
function Permissions.Grant(id, name)
    if type(id) ~= "string" or id == "" then return false, "expected a player id" end
    if not isValidGrant(name) then return false, "invalid permission '" .. tostring(name) .. "'" end
    local all = load()
    all[id] = all[id] or {}
    all[id][name] = true
    local saved = save()
    return saved, (not saved) and "could not save the permissions" or nil
end

-- Takes back something that was granted. The owner of the game can not lose anything.
function Permissions.Revoke(id, name)
    if type(id) ~= "string" or id == "" then return false, "expected a player id" end
    local all = load()
    if not (all[id] and all[id][name]) then return false, "'" .. tostring(name) .. "' was not granted" end
    all[id][name] = nil
    local saved = save()
    return saved, (not saved) and "could not save the permissions" or nil
end

-- The names and wildcards granted to a player id, sorted.
function Permissions.GetGrants(id)
    return sortedGrants(load()[id])
end

Permissions._Granted = function(ply, name)
    local set = load()[OGP.Players.IdOf(ply)]
    if not set then return false end
    for grant in pairs(set) do
        if matches(grant, name) then return true end
    end
    return false
end

-- Console ---------------------------------------------------------------------------------------

Permissions.Register("ogp.permissions.manage", { description = "Grant and revoke permissions" })

-- A player from what an operator types: a connected player's name, or the id of anyone.
local function resolve(ctx, query)
    if not query then ctx.Reply("Give a player: a name, an id or @me.") return nil end

    local found = OGP.Players.Find(query, ctx.ply)
    if #found == 1 then return found[1].id, found[1]:GetName(), found[1]:GetEntity() end
    if #found > 1 then ctx.Reply("'%s' matches %d players, be more precise.", query, #found) return nil end
    if string.match(query, "^%d+$") or string.match(query, "^bot_") then return query, query end

    ctx.Reply("No connected player matches '%s'. For someone who is not connected, give their id.", query)
    return nil
end

OGP.Commands.Register("ogp_perm", {
    help = "Grant and inspect permissions",
    subcommands = {
        list = {
            help = "List the permissions that addons declare", usage = "[prefix]", perm = "ogp.permissions.manage",
            run = function(ctx, args)
                local count = 0
                for _, def in ipairs(Permissions.List()) do
                    if not args[1] or string.sub(def.name, 1, #args[1]) == args[1] then
                        ctx.Reply("%-28s %s", def.name, def.description)
                        count = count + 1
                    end
                end
                ctx.Reply("%d permissions.", count)
            end,
        },
        show = {
            help = "Show what a player was granted", usage = "<player>", perm = "ogp.permissions.manage",
            run = function(ctx, args)
                local id, label, ent = resolve(ctx, args[1])
                if not id then return end
                if Permissions.IsOwner(ent) then ctx.Reply("%s is the owner of the game: every permission, always.", label) return end
                local list = Permissions.GetGrants(id)
                ctx.Reply("%s (%s): %s", label, id, #list > 0 and table.concat(list, ", ") or "nothing granted")
            end,
        },
        grant = {
            help = "Grant a permission, a wildcard like ogp.player.* , or *", usage = "<player> <permission>", perm = "ogp.permissions.manage",
            run = function(ctx, args)
                local id, label, ent = resolve(ctx, args[1])
                if not id then return end
                if Permissions.IsOwner(ent) then ctx.Reply("%s is the owner of the game and already has every permission.", label) return end
                local ok, err = Permissions.Grant(id, args[2])
                ctx.Reply(ok and "Granted %s to %s." or "%s", ok and args[2] or err, label)
            end,
        },
        revoke = {
            help = "Take back a granted permission", usage = "<player> <permission>", perm = "ogp.permissions.manage",
            run = function(ctx, args)
                local id, label, ent = resolve(ctx, args[1])
                if not id then return end
                if Permissions.IsOwner(ent) then ctx.Reply("The owner of the game can not lose permissions.") return end
                local ok, err = Permissions.Revoke(id, args[2])
                ctx.Reply(ok and "Revoked %s from %s." or "%s", ok and args[2] or err, label)
            end,
        },
    },
})
