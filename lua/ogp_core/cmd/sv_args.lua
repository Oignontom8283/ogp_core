-- The argument types that need the server: players (with selectors like Minecraft's), ranks, permissions, log categories...
--
-- A player is written as:
--   a name (a part of it), a SteamID (STEAM_0:1:23 or the 64-bit one), #<number shown by status>, or a selector:
--     @s @me   the one who typed        @a @all     everybody          @o @others   everybody else
--     @p       the nearest other player @r          one at random      @t @aim      the player being looked at
--   followed by filters between brackets, separated by commas:  @a[rank=moderator,distance=..500,limit=3,sort=nearest]
--     rank=a|b   rank=!a        job=... (with OGP RP)      alive=true      health=..50   armor=..10   money=1k.. (with OGP RP)   distance=..500
--     name=part  steamid=...    limit=3        sort=nearest|furthest|random|name|money|health
--   (a value is one or several choices with |, and ! turns it round; a number can be a range: 5, ..5, 5.., 5..9)
--
-- "player" gives one OGP.Player, "players" gives a list of them (list.ignored: how many the immunity of the caller kept out). Options:
-- immunity = false (do not filter by immunity), self = false (not the caller), online = false ("offline": see below).

local Args = OGP.Args
local V = OGP.Values
local Fuzzy = OGP.Fuzzy

local function entities()
    local out = {}
    for _, ply in ipairs(player.GetAll()) do if IsValid(ply) then out[#out + 1] = ply end end
    return out
end

local function playerOf(ent) return OGP.Players.GetByEntity(ent) end

local function rankOf(ent) return OGP.Permissions.GetRank(ent) end

-- What an addon knows about players, for the filters job=... and money=... (and sort=money): the core has no jobs and no money
-- (ogp_rp has). Without a provider the filter is unknown.
--   OGP.Args.Provide("job", function(ent) return the id of the player's job or nil end)
--   OGP.Args.Provide("money", function(ent) return the player's balance end)
local providers = {}

function Args.Provide(name, fn)
    if name ~= "job" and name ~= "money" then error("OGP.Args.Provide: only 'job' and 'money' can be provided, got '" .. tostring(name) .. "'", 2) end
    if fn ~= nil and type(fn) ~= "function" then error("OGP.Args.Provide: the provider must be a function", 2) end
    providers[name] = fn
end

local function jobOf(ent)
    return providers.job and providers.job(ent) or nil
end

local function moneyOf(ent)
    return providers.money and providers.money(ent) or 0
end

local function describe(list)
    local names = {}
    for i, ent in ipairs(list) do
        if i > 6 then names[#names + 1] = "..." break end
        names[#names + 1] = ent:Nick()
    end
    return table.concat(names, ", ")
end

-- Filters -----------------------------------------------------------------------------------------------------------------------

local function splitFilters(text)
    local filters = {}
    for piece in string.gmatch(text, "[^,]+") do
        local key, value = string.match(piece, "^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if not key then return nil, "a filter is key=value, not '" .. piece .. "'" end
        filters[#filters + 1] = { key = string.lower(key), value = value }
    end
    return filters
end

-- value "a|b" or "!a|b" against a text: true if it matches (inverted when negated).
local function matchesChoice(value, actual)
    local negate = string.sub(value, 1, 1) == "!"
    if negate then value = string.sub(value, 2) end
    local hit = false
    for option in string.gmatch(string.lower(value), "[^|]+") do
        if string.lower(tostring(actual or "")) == option then hit = true break end
    end
    return hit ~= negate
end

local SUFFIX = { k = 1e3, m = 1e6, b = 1e9 }
local function amountOf(text)
    local number, suffix = string.match(string.lower(text), "^(%-?%d*%.?%d+)([kmb]?)$")
    if not number then return nil end
    return tonumber(number) * (SUFFIX[suffix] or 1)
end

local SORTS = { nearest = true, furthest = true, random = true, name = true, money = true, health = true }

-- Applies the filters to a list of entities. Returns the list, or nil and why.
local function applyFilters(list, filters, ctx)
    local origin = ctx.ply and IsValid(ctx.ply) and ctx.ply:GetPos() or nil
    local limit, sort
    for _, f in ipairs(filters) do
        local key, value = f.key, f.value
        local kept = {}
        if key == "limit" then
            limit = tonumber(value)
            if not limit or limit < 1 then return nil, "limit must be a number above 0" end
        elseif key == "sort" then
            sort = string.lower(value)
            if not SORTS[sort] or (sort == "money" and not providers.money) then
                return nil, "sort is nearest, furthest, random, name, " .. (providers.money and "money or " or "") .. "health"
            end
        else
            local test
            if key == "rank" then test = function(e) return matchesChoice(value, rankOf(e)) end
            elseif key == "job" and providers.job then test = function(e) return matchesChoice(value, jobOf(e)) end
            elseif key == "name" then
                local needle = string.lower(value)
                test = function(e) return string.find(string.lower(e:Nick()), needle, 1, true) ~= nil end
            elseif key == "steamid" then test = function(e) return matchesChoice(value, e:SteamID64()) or matchesChoice(value, e:SteamID()) end
            elseif key == "alive" or key == "noclip" or key == "frozen" or key == "staff" then
                local want = ({ ["true"] = true, yes = true, on = true, ["1"] = true })[string.lower(value)] == true
                local getter = ({
                    alive = function(e) return e:Alive() end,
                    noclip = function(e) return e:GetMoveType() == MOVETYPE_NOCLIP end,
                    frozen = function(e) return e:IsFrozen() end,
                    staff = function(e) return OGP.Permissions.Has(e, "ogp_admin.open") end,
                })[key]
                test = function(e) return getter(e) == want end
            elseif key == "health" or key == "armor" or (key == "money" and providers.money) or key == "distance" then
                local parse = key == "distance" and function(t)
                    local d = V.Distance.Parse(t)
                    return d and d:Units()
                end or amountOf
                local range, err = V.ParseRange(value, parse)
                if not range then return nil, key .. ": " .. err end
                if key == "distance" and not origin then return nil, "distance needs a player to measure from" end
                local read = ({
                    health = function(e) return e:Health() end,
                    armor = function(e) return e:Armor() end,
                    money = moneyOf,
                    distance = function(e) return e:GetPos():Distance(origin) end,
                })[key]
                test = function(e) return V.InRange(range, read(e)) end
            else
                local known = { "rank" }
                if providers.job then known[#known + 1] = "job" end
                for _, name in ipairs({ "name", "steamid", "alive", "health", "armor" }) do known[#known + 1] = name end
                if providers.money then known[#known + 1] = "money" end
                for _, name in ipairs({ "distance", "limit", "sort" }) do known[#known + 1] = name end
                return nil, "unknown filter '" .. key .. "' (" .. table.concat(known, ", ") .. ")"
            end
            for _, e in ipairs(list) do if test(e) then kept[#kept + 1] = e end end
            list = kept
        end
    end
    if sort then
        local keyOf = ({
            nearest = function(e) return origin and e:GetPos():Distance(origin) or 0 end,
            furthest = function(e) return origin and -e:GetPos():Distance(origin) or 0 end,
            name = function(e) return string.lower(e:Nick()) end,
            money = function(e) return -moneyOf(e) end,
            health = function(e) return e:Health() end,
        })[sort]
        if sort == "random" then
            for i = #list, 2, -1 do
                local j = math.random(i)
                list[i], list[j] = list[j], list[i]
            end
        else
            table.sort(list, function(a, b) return keyOf(a) < keyOf(b) end)
        end
    end
    if limit and #list > limit then for i = #list, limit + 1, -1 do list[i] = nil end end
    return list
end

-- Resolving ---------------------------------------------------------------------------------------------------------------------

local function nearestOther(ctx)
    if not (ctx.ply and IsValid(ctx.ply)) then return nil, "@p needs a player to measure from" end
    local best, bestD
    for _, e in ipairs(entities()) do
        if e ~= ctx.ply then
            local d = e:GetPos():Distance(ctx.ply:GetPos())
            if not bestD or d < bestD then best, bestD = e, d end
        end
    end
    return best and { best } or {}
end

local function looked(ctx)
    if not (ctx.ply and IsValid(ctx.ply) and ctx.ply.GetEyeTrace) then return nil, "@t needs a player who looks at someone" end
    local tr = ctx.ply:GetEyeTrace()
    local ent = tr and tr.Entity
    if IsValid(ent) and ent:IsPlayer() then return { ent } end
    return {}
end

-- Entities (not yet filtered by immunity) for the text, or nil and why.
local function resolve(text, ctx)
    local base, filterText = string.match(text, "^([^%[]*)%[(.*)%]$")
    if not base then base = text end
    local filters
    if filterText then
        local err
        filters, err = splitFilters(filterText)
        if not filters then return nil, err end
    end
    local lower = string.lower(base)
    local list, err
    if lower == "@s" or lower == "@me" or lower == "^" then
        list = ctx.ply and IsValid(ctx.ply) and { ctx.ply } or nil
        if not list then return nil, "the console is not a player: name one" end
    elseif lower == "@a" or lower == "@all" then
        list = entities()
    elseif lower == "@o" or lower == "@others" then
        list = {}
        for _, e in ipairs(entities()) do if e ~= ctx.ply then list[#list + 1] = e end end
    elseif lower == "@p" or lower == "@nearest" then
        list, err = nearestOther(ctx)
        if not list then return nil, err end
    elseif lower == "@r" or lower == "@random" then
        local all = entities()
        list = #all > 0 and { all[math.random(#all)] } or {}
    elseif lower == "@t" or lower == "@aim" then
        list, err = looked(ctx)
        if not list then return nil, err end
    elseif string.sub(lower, 1, 1) == "@" then
        return nil, "unknown selector '" .. base .. "' (@s @a @o @p @r @t)"
    elseif string.match(base, "^#%d+$") then
        local ent = Player and Player(tonumber(string.sub(base, 2)))
        list = IsValid(ent) and { ent } or {}
    elseif string.match(base, "^%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d$") then
        local ent = player.GetBySteamID64(base)
        list = IsValid(ent) and { ent } or {}
    elseif string.match(base, "^STEAM_%d:%d:%d+$") then
        local ent = player.GetBySteamID and player.GetBySteamID(base)
        list = IsValid(ent) and { ent } or {}
    else
        local exact, partial = {}, {}
        for _, e in ipairs(entities()) do
            local nick = string.lower(e:Nick())
            if nick == lower then exact[#exact + 1] = e
            elseif string.find(nick, lower, 1, true) then partial[#partial + 1] = e end
        end
        list = #exact > 0 and exact or partial
        if filters then list = (#exact > 0 or #partial > 0) and list or {} end
    end
    if filters then
        list, err = applyFilters(list, filters, ctx)
        if not list then return nil, err end
    end
    return list
end

local function suggestion(text)
    local names = {}
    for _, e in ipairs(entities()) do names[#names + 1] = e:Nick() end
    local ranked = Fuzzy.Rank(text, names, nil, 1)
    return ranked[1] and (" (did you mean " .. ranked[1].item .. "?)") or ""
end

-- The players of the text, filtered by the immunity of the caller. Returns a list of OGP.Player (list.ignored), or nil and why.
local function players(text, ctx, spec, one)
    local list, err = resolve(text, ctx)
    if not list then return nil, err end
    if #list == 0 then return nil, "no connected player matches '" .. text .. "'" .. suggestion(text) end
    if spec.self == false and ctx.ply then
        local others = {}
        for _, e in ipairs(list) do if e ~= ctx.ply then others[#others + 1] = e end end
        if #others == 0 then return nil, "not on yourself" end
        list = others
    end
    local out, ignored = {}, 0
    for _, e in ipairs(list) do
        if spec.immunity == false or not ctx.ply or OGP.Permissions.CanTarget(ctx.ply, e) then out[#out + 1] = e else ignored = ignored + 1 end
    end
    if #out == 0 then return nil, "their immunity is above yours" end
    if one and #out > 1 then return nil, "'" .. text .. "' matches " .. #out .. " players (" .. describe(out) .. "), be more precise" end
    local result = { ignored = ignored }
    for i, e in ipairs(out) do result[i] = playerOf(e) end
    if one then return result[1] end
    if spec.max and #result > spec.max then return nil, "at most " .. spec.max .. " players, '" .. text .. "' matches " .. #result end
    return setmetatable(result, { __tostring = function() return describe(out) end })
end

local function completePlayers(text)
    local out = {}
    local names = {}
    for _, e in ipairs(entities()) do names[#names + 1] = e:Nick() end
    if string.sub(text, 1, 1) == "@" then return { "@s", "@a", "@o", "@p", "@r", "@t" } end
    for _, hit in ipairs(Fuzzy.Rank(text, names, nil, 12)) do out[#out + 1] = hit.item end
    return out
end

Args.Register("player", {
    realm = "server",
    hint = function(spec) return "<" .. spec.name .. ">" end,
    parse = function(text, ctx, spec) return players(text, ctx, spec, true) end,
    complete = completePlayers,
})

Args.Register("players", {
    realm = "server",
    hint = function(spec) return "<" .. spec.name .. ">" end,
    parse = function(text, ctx, spec) return players(text, ctx, spec, false) end,
    complete = completePlayers,
})

-- Someone who may be away: a SteamID, a name of a connected player, or a name seen before (the record, with their data).
Args.Register("offline", {
    realm = "server",
    parse = function(text, ctx)
        local id
        if string.match(text, "^%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d$") then id = text
        elseif string.match(text, "^STEAM_%d:%d:%d+$") then id = util.SteamIDTo64(text)
        else
            local list = resolve(text, ctx)
            if list and #list == 1 then id = list[1]:SteamID64()
            elseif list and #list > 1 then return nil, "'" .. text .. "' matches " .. #list .. " players (" .. describe(list) .. "), be more precise" end
            if not id and OGP.Players.Seen then
                local found, err = OGP.Players.Seen.Find(text)
                if not found then return nil, err end
                id = found
            end
        end
        if not id or id == "0" then return nil, "no player matches '" .. text .. "' (give a SteamID to be sure)" end
        return OGP.Players.GetRecord(id)
    end,
    complete = function(text)
        local out = completePlayers(text)
        if OGP.Players.Seen and #text >= 2 then
            for _, name in ipairs(OGP.Players.Seen.Names(text, 8)) do out[#out + 1] = name end
        end
        return out
    end,
})

Args.Register("steamid", {
    realm = "server",
    parse = function(text)
        if string.match(text, "^%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d%d$") then return text end
        if string.match(text, "^STEAM_%d:%d:%d+$") then
            local id = util.SteamIDTo64(text)
            if id and id ~= "0" then return id end
        end
        return nil, "'" .. text .. "' is not a SteamID (STEAM_0:1:23 or the 64-bit number)"
    end,
})

-- A place: here (where the caller is), @t (where they look), x,y,z, or a player.
Args.Register("position", {
    realm = "server",
    parse = function(text, ctx, spec)
        local lower = string.lower(text)
        if lower == "here" then
            if not (ctx.ply and IsValid(ctx.ply)) then return nil, "the console is nowhere: give x,y,z or a player" end
            return ctx.ply:GetPos()
        elseif lower == "aim" or lower == "there" then
            if not (ctx.ply and IsValid(ctx.ply) and ctx.ply.GetEyeTrace) then return nil, "the console does not look anywhere" end
            return ctx.ply:GetEyeTrace().HitPos
        end
        local x, y, z = string.match(text, "^(%-?%d*%.?%d+)[, ]+(%-?%d*%.?%d+)[, ]+(%-?%d*%.?%d+)$")
        if x then return Vector(tonumber(x), tonumber(y), tonumber(z)) end
        local one, err = players(text, ctx, { immunity = false, self = spec.self }, true)
        if not one then return nil, err .. " (a position is here, aim, x,y,z or a player)" end
        return one:GetEntity():GetPos()
    end,
    complete = function(text) return { "here", "aim" } end,
})

-- Things of the server, found by name ------------------------------------------------------------------------------------------

-- Registers a type that picks one of a list: entries() gives { { id =, name = }, ... }; the value is what `value(entry)` gives (the entry).
local function listType(id, entries, opts)
    opts = opts or {}
    Args.Register(id, {
        realm = "server",
        parse = function(text)
            local all = entries()
            local lower = string.lower(text)
            for _, e in ipairs(all) do
                if string.lower(e.id) == lower or (e.name and string.lower(e.name) == lower) then return opts.value and opts.value(e) or e end
            end
            local prefixed = {}
            for _, e in ipairs(all) do
                if string.sub(string.lower(e.id), 1, #lower) == lower then prefixed[#prefixed + 1] = e end
            end
            if #prefixed == 1 then return opts.value and opts.value(prefixed[1]) or prefixed[1] end
            local hits = Fuzzy.Rank(text, all, function(e) return e.id end, 3)
            local names = {}
            for _, h in ipairs(hits) do names[#names + 1] = h.item.id end
            return nil, "no " .. (opts.label or id) .. " '" .. text .. "'" .. (#names > 0 and (" (did you mean " .. table.concat(names, ", ") .. "?)") or "")
        end,
        complete = function(text)
            local out = {}
            for _, h in ipairs(Fuzzy.Rank(text, entries(), function(e) return e.id end, 12)) do out[#out + 1] = h.item.id end
            return out
        end,
    })
end

Args.ListType = listType -- an addon adds a type of its own: OGP.Args.ListType("job", function() return { { id =, name = } } end, { label = "job" })

listType("rank", function()
    local out = {}
    for _, r in ipairs(OGP.Ranks.GetAll()) do out[#out + 1] = r end
    return out
end, { label = "rank" })

listType("permission", function()
    local out = {}
    for _, p in ipairs(OGP.Permissions.List()) do out[#out + 1] = { id = p.id, name = p.description } end
    return out
end, { label = "permission", value = function(e) return e.id end })

listType("category", function()
    local out = {}
    for _, c in ipairs(OGP.Log.Categories and OGP.Log.Categories() or {}) do out[#out + 1] = { id = c.id, name = c.description } end
    return out
end, { label = "log category", value = function(e) return e.id end })

listType("addon", function()
    local out = {}
    for _, a in ipairs(OGP.Addon.List()) do out[#out + 1] = { id = a.id, name = a.name } end
    return out
end, { label = "addon", value = function(e) return e.id end })

listType("map", function()
    local out = {}
    for _, f in ipairs(file.Find("maps/*.bsp", "GAME") or {}) do out[#out + 1] = { id = string.sub(f, 1, -5) } end
    return out
end, { label = "map", value = function(e) return e.id end })

local function weaponClasses()
    local out, seen = {}, {}
    local registered = list and list.Get and list.Get("Weapon") or {}
    for class in pairs(registered) do if not seen[class] then seen[class] = true out[#out + 1] = { id = class } end end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

-- A weapon class: one the game lists (the spawn menu), or any class that looks like one (weapon_...).
Args.Register("weapon", {
    realm = "server",
    parse = function(text)
        local lower = string.lower(text)
        for _, e in ipairs(weaponClasses()) do if string.lower(e.id) == lower then return e.id end end
        if string.match(lower, "^weapon_[a-z0-9_]+$") then return lower end
        local hits = Fuzzy.Rank(text, weaponClasses(), function(e) return e.id end, 3)
        local names = {}
        for _, h in ipairs(hits) do names[#names + 1] = h.item.id end
        return nil, "no weapon '" .. text .. "'" .. (#names > 0 and (" (did you mean " .. table.concat(names, ", ") .. "?)") or "")
    end,
    complete = function(text)
        local out = {}
        for _, h in ipairs(Fuzzy.Rank(text, weaponClasses(), function(e) return e.id end, 12)) do out[#out + 1] = h.item.id end
        return out
    end,
})
