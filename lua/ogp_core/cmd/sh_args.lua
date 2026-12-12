-- The arguments of a command, and the parser that reads them. A command only says what it wants:
--
--   OGP.Commands.Register("ogp_ban", {
--       help = "Ban a player", permission = "ogp_core.mod.ban",
--       args = { { "target", "player" }, { "length", "duration", unit = "m" }, { "reason", "text", optional = true } },
--       run = function(ctx, a) a.target, a.length:Days(), a.reason end,
--   })
--
-- and receives values already read and checked: players, durations, amounts, ranks, jobs... never raw text. A wrong argument is
-- explained to whoever typed it ("'7x' is not a duration (try 30m, 1h30, 7d or perm)") and the command does not run.
--
-- An argument is { name, type, optional = true, default = value or function, ...options of the type } (or the same with name= and type=).
-- The last argument of type text takes the rest of the line. A type is added with OGP.Args.Register (an addon can add its own):
--
--   OGP.Args.Register("item", {
--       parse = function(text, ctx, spec) return value or nil, "what is wrong" end,   -- ctx.ply: who typed it (nil: the console)
--       complete = function(text, ctx, spec) return { "choice", "choice" } end,       -- what can come here (optional)
--       hint = function(spec) return "<item>" end,                                    -- how the usage shows it (optional)
--       rest = false,                                                                 -- true: takes the rest of the line
--       realm = "server",                                                             -- where it can be parsed ("shared" by default)
--   })

OGP.Args = OGP.Args or {}
local Args = OGP.Args
local V = OGP.Values

Args._types = Args._types or {}

function Args.Register(id, def)
    if type(id) ~= "string" or not string.match(id, "^[a-z][a-z0-9_]*$") then error("OGP.Args.Register: invalid type name '" .. tostring(id) .. "'", 2) end
    if type(def) ~= "table" or type(def.parse) ~= "function" then error("OGP.Args.Register('" .. id .. "'): 'parse' is required", 2) end
    def.id = id
    Args._types[id] = def
end
function Args.Get(id) return Args._types[id] end

-- Splitting -----------------------------------------------------------------------------------------------------------------------

-- A line of chat or console into words: "double quotes" keep spaces inside a word, and so do [brackets] (@a[rank=admin, limit=3]).
function Args.Split(line)
    local words, current, quote, depth, started = {}, {}, false, 0, false
    local function push()
        if started then words[#words + 1] = table.concat(current) end
        current, started = {}, false
    end
    for i = 1, #line do
        local c = string.sub(line, i, i)
        if c == '"' then
            quote, started = not quote, true
        elseif quote then
            current[#current + 1] = c
        elseif c == "[" then
            depth, started = depth + 1, true
            current[#current + 1] = c
        elseif c == "]" and depth > 0 then
            depth = depth - 1
            current[#current + 1] = c
        elseif (c == " " or c == "\t") and depth == 0 then
            push()
        else
            current[#current + 1] = c
            started = true
        end
    end
    push()
    return words
end

-- Specs -----------------------------------------------------------------------------------------------------------------------------

-- { "name", "type", opt = ... } or { name = ..., type = ... } into { name, type, ... }.
local function normalize(arg)
    if arg._normal then return arg end
    local out = { _normal = true }
    for k, v in pairs(arg) do if type(k) == "string" then out[k] = v end end
    out.name = out.name or arg[1]
    out.type = out.type or arg[2]
    if type(out.name) ~= "string" or type(out.type) ~= "string" then error("an argument is { name, type }", 3) end
    return out
end
Args.Normalize = normalize

function Args.Check(list)
    local out = {}
    for i, arg in ipairs(list or {}) do
        local spec = normalize(arg)
        if not Args._types[spec.type] then error("unknown argument type '" .. spec.type .. "' for '" .. spec.name .. "'", 3) end
        out[i] = spec
    end
    return out
end

function Args.Hint(spec)
    spec = normalize(spec)
    local t = Args._types[spec.type]
    local text = t and t.hint and t.hint(spec) or ("<" .. spec.name .. ">")
    if spec.optional then text = "[" .. string.gsub(string.gsub(text, "^<", ""), ">$", "") .. "]" end
    return text
end

-- "<target> <length> [reason]"
function Args.Usage(list)
    local parts = {}
    for _, spec in ipairs(list or {}) do parts[#parts + 1] = Args.Hint(normalize(spec)) end
    return table.concat(parts, " ")
end

-- Parsing -------------------------------------------------------------------------------------------------------------------------

-- Reads the words against a list of specs. Returns { named values, [1], [2]... }, or nil, why, and the index of the argument at fault.
-- `flags` ({ s = true }): words like -s are taken out first and set values.flags.s.
function Args.Parse(list, words, ctx, flags)
    local values = { flags = {} }
    local rest = {}
    for _, word in ipairs(words) do
        local letter = flags and string.match(word, "^%-(%a)$")
        if letter and flags[letter] then values.flags[letter] = true else rest[#rest + 1] = word end
    end
    local pos = 1
    for i, spec in ipairs(list) do
        spec = normalize(spec)
        local t = Args._types[spec.type]
        if not t then return nil, "the argument '" .. spec.name .. "' has an unknown type", i end
        local text
        if t.rest or spec.rest then
            if rest[pos] ~= nil then text = table.concat(rest, " ", pos) end
            pos = #rest + 1
        else
            text = rest[pos]
            pos = pos + 1
        end
        local value
        if text == nil or text == "" then
            if not spec.optional then return nil, "missing " .. Args.Hint(spec), i end
            local default = spec.default
            if type(default) == "function" then default = default(ctx) end
            value = default
        else
            local err
            value, err = t.parse(text, ctx, spec)
            if value == nil then return nil, string.format("%s: %s", spec.name, err or "not valid"), i end
        end
        values[spec.name] = value
        values[i] = value
    end
    if rest[pos] ~= nil then return nil, "too many arguments (the last one is '" .. rest[pos] .. "')", #list + 1 end
    return values
end

-- What can come at the argument being typed: the words typed so far (the last one may be partial). Returns a list of strings.
function Args.Complete(list, words, ctx)
    local index = math.max(#words, 1)
    local spec = list[index] and normalize(list[index])
    if not spec then
        local last = list[#list] and normalize(list[#list])
        if last and (Args._types[last.type].rest or last.rest) then spec = last else return {} end
    end
    local t = Args._types[spec.type]
    if not t or not t.complete then return {} end
    local ok, out = pcall(t.complete, words[index] or "", ctx, spec)
    return ok and out or {}
end

-- Basic types -----------------------------------------------------------------------------------------------------------------------

Args.Register("text", {
    rest = true,
    parse = function(text, _, spec)
        if spec.max and #text > spec.max then return nil, "too long (" .. spec.max .. " characters at most)" end
        return text
    end,
})

Args.Register("word", {
    parse = function(text, _, spec)
        if spec.pattern and not string.match(text, spec.pattern) then return nil, spec.patternHelp or "not valid" end
        return text
    end,
})

Args.Register("number", {
    parse = function(text, _, spec)
        local n = tonumber(text)
        if not n then return nil, "'" .. text .. "' is not a number" end
        if spec.integer and n ~= math.floor(n) then return nil, "a whole number is needed" end
        if spec.min and n < spec.min then return nil, "at least " .. spec.min end
        if spec.max and n > spec.max then return nil, "at most " .. spec.max end
        return n
    end,
})
Args.Register("int", {
    parse = function(text, ctx, spec)
        local copy = {}
        for k, v in pairs(spec) do copy[k] = v end
        copy.integer = true
        return Args._types.number.parse(text, ctx, copy)
    end,
})

local TRUE = { yes = true, ["true"] = true, on = true, ["1"] = true, enable = true, enabled = true, y = true }
local FALSE = { no = true, ["false"] = true, off = true, ["0"] = true, disable = true, disabled = true, n = true }
Args.Register("bool", {
    hint = function(spec) return "<" .. spec.name .. ": on|off>" end,
    parse = function(text)
        text = string.lower(text)
        if TRUE[text] then return true end
        if FALSE[text] then return false end
        return nil, "'" .. text .. "' is not on or off"
    end,
    complete = function() return { "on", "off" } end,
})

-- spec.options: a list of texts (or { value = text } pairs). A start of one is enough when it is the only one.
local function optionsOf(spec)
    local list = type(spec.options) == "function" and spec.options() or spec.options or {}
    local out = {}
    for _, o in ipairs(list) do out[#out + 1] = tostring(o) end
    return out
end
Args.Register("choice", {
    hint = function(spec) return "<" .. table.concat(optionsOf(spec), "|") .. ">" end,
    parse = function(text, _, spec)
        local options, lower, found = optionsOf(spec), string.lower(text), {}
        for _, o in ipairs(options) do
            if string.lower(o) == lower then return o end
            if string.sub(string.lower(o), 1, #lower) == lower then found[#found + 1] = o end
        end
        if #found == 1 then return found[1] end
        return nil, "'" .. text .. "' is not one of " .. table.concat(options, ", ")
    end,
    complete = function(text, _, spec)
        local out = {}
        for _, o in ipairs(optionsOf(spec)) do
            if OGP.Fuzzy and OGP.Fuzzy.Match(text, o) then out[#out + 1] = o end
        end
        return out
    end,
})

Args.Register("duration", {
    parse = function(text, _, spec)
        local d, err = V.Duration.Parse(text, spec)
        if not d then return nil, err end
        if d:IsPermanent() and spec.permanent == false then return nil, "a permanent duration is not allowed here" end
        if spec.min and not d:IsPermanent() and d:Seconds() < spec.min then return nil, "at least " .. tostring(V.Duration.New(spec.min)) end
        if spec.max and (d:IsPermanent() or d:Seconds() > spec.max) then return nil, "at most " .. tostring(V.Duration.New(spec.max)) end
        return d
    end,
    complete = function(text) return text == "" and { "30m", "1h", "1d", "7d", "perm" } or {} end,
})

Args.Register("distance", {
    parse = function(text, _, spec)
        local d, err = V.Distance.Parse(text)
        if not d then return nil, err end
        if spec.max and d:Units() > spec.max then return nil, "at most " .. spec.max .. " units" end
        return d
    end,
})

Args.Register("amount", {
    parse = function(text, _, spec)
        local a, err = V.Amount.Parse(text, spec)
        if not a then return nil, err end
        if spec.relative == false and a:IsRelative() then return nil, "give an amount without + or -" end
        if spec.positive and a:Value() <= 0 and not a:IsRelative() then return nil, "give an amount above zero" end
        return a
    end,
})

Args.Register("moment", {
    parse = function(text) return V.Moment.Parse(text) end,
})

local COLORS = {
    red = { 255, 0, 0 }, green = { 0, 200, 0 }, blue = { 0, 0, 255 }, yellow = { 255, 255, 0 }, orange = { 255, 140, 0 }, purple = { 150, 0, 200 },
    pink = { 255, 105, 180 }, white = { 255, 255, 255 }, black = { 0, 0, 0 }, gray = { 128, 128, 128 }, grey = { 128, 128, 128 }, cyan = { 0, 255, 255 },
}
local function makeColor(r, g, b) return Color and Color(r, g, b) or { r = r, g = g, b = b, a = 255 } end
Args.Register("color", {
    parse = function(text)
        local c = COLORS[string.lower(text)]
        if c then return makeColor(c[1], c[2], c[3]) end
        local hex = string.match(text, "^#(%x%x%x%x%x%x)$")
        if hex then return makeColor(tonumber(string.sub(hex, 1, 2), 16), tonumber(string.sub(hex, 3, 4), 16), tonumber(string.sub(hex, 5, 6), 16)) end
        local r, g, b = string.match(text, "^(%d+)[, ]+(%d+)[, ]+(%d+)$")
        if r and tonumber(r) < 256 and tonumber(g) < 256 and tonumber(b) < 256 then return makeColor(tonumber(r), tonumber(g), tonumber(b)) end
        return nil, "'" .. text .. "' is not a color (try red, #ff8800 or 255,136,0)"
    end,
    complete = function(text)
        local out = {}
        for name in pairs(COLORS) do if OGP.Fuzzy.Match(text, name) then out[#out + 1] = name end end
        table.sort(out)
        return out
    end,
})
