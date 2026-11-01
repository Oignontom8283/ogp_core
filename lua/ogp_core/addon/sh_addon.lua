OGP.Addon = OGP.Addon or {}
local Addon = OGP.Addon

Addon._list = Addon._list or {}
Addon._ready = Addon._ready or false
Addon.Problems = Addon.Problems or {}

local ID_PATTERN = "^[a-z][a-z0-9_]*$"

-- Versions ----------------------------------------------------------------------------------

local function parseVersion(str)
    if type(str) ~= "string" then return nil end
    local major, minor, patch = string.match(str, "^(%d+)%.(%d+)%.(%d+)$")
    if not major then
        major, minor = string.match(str, "^(%d+)%.(%d+)$")
        patch = "0"
    end
    if not major then return nil end
    return { tonumber(major), tonumber(minor), tonumber(patch) }
end

local function compare(a, b)
    for i = 1, 3 do
        if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
    end
    return 0
end

local OPERATORS = {
    [">="] = function(c) return c >= 0 end,
    [">"] = function(c) return c > 0 end,
    ["<="] = function(c) return c <= 0 end,
    ["<"] = function(c) return c < 0 end,
    ["="] = function(c) return c == 0 end,
    [""] = function(c) return c == 0 end,
}

-- Does `version` satisfy `range`? A range is "*" or space-separated comparisons that must all
-- hold, e.g. ">=0.2 <0.4". Returns nil and a message when version or range is malformed.
function Addon.Satisfies(version, range)
    local v = parseVersion(version)
    if not v then return nil, "invalid version '" .. tostring(version) .. "'" end
    if type(range) ~= "string" then return nil, "invalid range '" .. tostring(range) .. "'" end
    if range == "*" then return true end

    for token in string.gmatch(range, "%S+") do
        local op, target = string.match(token, "^([<>=]*)(.+)$")
        local test, t = OPERATORS[op], parseVersion(target)
        if not test or not t then return nil, "invalid range '" .. range .. "'" end
        if not test(compare(v, t)) then return false end
    end
    return true
end

-- Declaration -------------------------------------------------------------------------------

local function checkDependencies(addonId, deps, field)
    if deps == nil then return {} end
    if type(deps) ~= "table" then
        error(string.format("OGP.Addon.Declare('%s'): '%s' must be a table of id -> version range", addonId, field), 3)
    end
    local copy = {}
    for depId, range in pairs(deps) do
        if type(depId) ~= "string" or not string.match(depId, ID_PATTERN) then
            error(string.format("OGP.Addon.Declare('%s'): invalid addon id '%s' in '%s'", addonId, tostring(depId), field), 3)
        end
        local ok, message = Addon.Satisfies("0.0.0", range)
        if ok == nil then
            error(string.format("OGP.Addon.Declare('%s'): %s for '%s' in '%s'", addonId, message, depId, field), 3)
        end
        copy[depId] = range
    end
    return copy
end

-- Declares an addon to the core: its id, version and dependencies.
--   OGP.Addon.Declare({
--       id = "my_addon", version = "1.0.0", name = "My Addon", description = "What it does.",
--       requires = { ogp_core = ">=0.1" },   -- must be present
--       optional = { ogp_ui = "*" },         -- used when present
--   })
-- Declaring never prevents an addon from loading; problems are reported loudly instead.
function Addon.Declare(def)
    if type(def) ~= "table" then error("OGP.Addon.Declare: expected a table", 2) end
    local id = def.id
    if type(id) ~= "string" or not string.match(id, ID_PATTERN) then
        error("OGP.Addon.Declare: invalid id '" .. tostring(id) .. "' (lowercase letters, digits and underscores)", 2)
    end
    if not parseVersion(def.version) then
        error("OGP.Addon.Declare('" .. id .. "'): invalid version '" .. tostring(def.version) .. "' (expected 1.2.3)", 2)
    end

    local record = {
        id = id,
        name = type(def.name) == "string" and def.name or id,
        description = type(def.description) == "string" and def.description or nil,
        version = def.version,
        requires = checkDependencies(id, def.requires, "requires"),
        optional = checkDependencies(id, def.optional, "optional"),
        ok = true,
        problems = {},
    }
    Addon._list[id] = record

    if Addon._ready then Addon.Check() end
    return record
end

function Addon.Get(id)
    return Addon._list[id]
end

-- Is the addon declared and free of dependency problems? Optionally within a version range.
function Addon.Has(id, range)
    local record = Addon._list[id]
    if not record or not record.ok then return false end
    if range then return Addon.Satisfies(record.version, range) == true end
    return true
end

local function sortedIds(list)
    local ids = {}
    for id in pairs(list) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

function Addon.List()
    local out = {}
    for _, id in ipairs(sortedIds(Addon._list)) do out[#out + 1] = Addon._list[id] end
    return out
end

-- Dependency check ---------------------------------------------------------------------------

local function findCycles(list)
    local cycles, state, stack = {}, {}, {}

    local function visit(id)
        state[id] = 1
        stack[#stack + 1] = id

        local deps = {}
        for dep in pairs(list[id].requires) do
            if list[dep] then deps[#deps + 1] = dep end
        end
        table.sort(deps)

        for _, dep in ipairs(deps) do
            if state[dep] == 1 then
                local path, started = {}, false
                for _, entry in ipairs(stack) do
                    if entry == dep then started = true end
                    if started then path[#path + 1] = entry end
                end
                path[#path + 1] = dep
                cycles[#cycles + 1] = path
            elseif not state[dep] then
                visit(dep)
            end
        end

        stack[#stack] = nil
        state[id] = 2
    end

    for _, id in ipairs(sortedIds(list)) do
        if not state[id] then visit(id) end
    end
    return cycles
end

-- Checks every declared addon against the others and reports problems loudly. Returns the list
-- of problems: { addon = id, kind = "missing"|"version"|"cycle"|"optional-version", message = ... }.
function Addon.Check()
    local list, problems = Addon._list, {}

    local function add(record, kind, message, hard)
        problems[#problems + 1] = { addon = record.id, kind = kind, message = message }
        record.problems[#record.problems + 1] = message
        if hard then record.ok = false end
    end

    for _, record in pairs(list) do
        record.ok, record.problems = true, {}
    end

    for _, id in ipairs(sortedIds(list)) do
        local record = list[id]

        local required = sortedIds(record.requires)
        for _, depId in ipairs(required) do
            local range, dep = record.requires[depId], list[depId]
            if not dep then
                add(record, "missing", string.format("'%s' requires '%s' (%s), which is not installed", id, depId, range), true)
            elseif not Addon.Satisfies(dep.version, range) then
                add(record, "version", string.format("'%s' requires '%s' %s, but %s is installed", id, depId, range, dep.version), true)
            end
        end

        for _, depId in ipairs(sortedIds(record.optional)) do
            local range, dep = record.optional[depId], list[depId]
            if dep and not Addon.Satisfies(dep.version, range) then
                add(record, "optional-version", string.format("'%s' can use '%s' %s, but %s is installed: that feature is disabled", id, depId, range, dep.version), false)
            end
        end
    end

    for _, path in ipairs(findCycles(list)) do
        local message = "dependency cycle: " .. table.concat(path, " -> ")
        for i = 1, #path - 1 do add(list[path[i]], "cycle", message, true) end
    end

    local hard, soft = {}, {}
    for _, problem in ipairs(problems) do
        if problem.kind == "optional-version" then soft[#soft + 1] = problem.message
        else hard[#hard + 1] = problem.message end
    end
    if #hard > 0 then OGP.Log.Banner("OGP: ADDON DEPENDENCY PROBLEMS", hard) end
    for _, message in ipairs(soft) do OGP.Log.Warn(message) end

    Addon.Problems = problems
    return problems
end

hook.Add("InitPostEntity", "OGP.Addon.Ready", function()
    Addon._ready = true
    Addon.Check()
    hook.Run("OGP.Ready")
end)

Addon.Declare({ id = "ogp_core", name = "OGP Core", version = OGP.Version })
