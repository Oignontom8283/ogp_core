-- The kinds of setting a configuration file can hold, and the checks that go with them.
--
--   number    a number; options min, max (refused outside), recommendedMin, recommendedMax (a warning outside),
--             integer = true for whole numbers only
--   text      a string; option maxLength
--   boolean   true or false
--   enum      one of a list of values: option enum = { "easy", "normal", "hard" }
--   key       a keyboard key: type = "key"; the default is an OGP.Key code, the file shows its name ("F6")
--
-- Any kind takes secret = true (a password): the value is in the file, but never shown in a list or sent anywhere.
--
-- Every check returns ok, value-or-message, so that false and nil values are never mistaken for errors.

OGP.Config = OGP.Config or {}
OGP.Config.Fields = OGP.Config.Fields or {}
local Fields = OGP.Config.Fields

local NAME_PATTERN = "^[a-z][a-z0-9_]*$"
local MAX_DEPTH = 3
local MAX_TEXT = 4096 -- the longest text a setting can hold: written with escapes it still fits on a line the reader accepts

-- Keys ---------------------------------------------------------------------------------------------

local keyNames, keyCodes

-- code -> a name (the first alphabetically when several names share a code), and lowercase name -> code
local function loadKeyNames()
    if keyNames then return end
    keyNames, keyCodes = {}, {}
    local names = {}
    for name, code in pairs(OGP.Key) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local code = OGP.Key[name]
        if keyNames[code] == nil then keyNames[code] = name end
        keyCodes[string.lower(name)] = code
    end
end

local function keyName(code)
    loadKeyNames()
    if code == 0 then return "none" end
    return keyNames[code] or tostring(code)
end

local function keyCode(value)
    loadKeyNames()
    if type(value) == "number" then
        if OGP.Keys.IsValidCode(value) then return value end
        return nil, "not a valid key code"
    end
    if type(value) ~= "string" then return nil, "expected a key name" end
    local lower = string.lower(value)
    if lower == "none" or lower == "" then return 0 end
    if keyCodes[lower] then return keyCodes[lower] end
    return nil, "unknown key '" .. OGP.Toml.Printable(value, 40) .. "' (use a name such as F6, Pad5 or E, or none)"
end

-- Definition ---------------------------------------------------------------------------------------------

-- A number a setting can hold: not nan, not infinite.
local function isNumber(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

-- Builds a field from a declaration. Returns the field, or nil and a message.
function Fields.Define(key, default, description, opts)
    opts = opts or {}
    if type(key) ~= "string" or not string.match(key, NAME_PATTERN) then
        return nil, "invalid setting name '" .. tostring(key) .. "' (lowercase letters, digits, underscores)"
    end
    if description ~= nil and type(description) ~= "string" then return nil, "'" .. key .. "': the description must be text" end

    local category = {}
    if opts.category ~= nil and opts.category ~= "" then
        if type(opts.category) ~= "string" then return nil, "'" .. key .. "': the category must be text such as \"spawning/props\"" end
        for part in string.gmatch(opts.category, "[^/]+") do
            if not string.match(part, NAME_PATTERN) then
                return nil, "'" .. key .. "': invalid category '" .. part .. "' (lowercase letters, digits, underscores)"
            end
            category[#category + 1] = part
        end
        if #category > MAX_DEPTH then return nil, "'" .. key .. "': a category has at most " .. MAX_DEPTH .. " levels" end
    end

    local kind
    if opts.type == "key" then kind = "key"
    elseif opts.enum ~= nil then kind = "enum"
    elseif type(default) == "boolean" then kind = "boolean"
    elseif type(default) == "number" then kind = "number"
    elseif type(default) == "string" then kind = "text"
    else return nil, "'" .. key .. "': the default must be a number, text, true/false or a key" end

    local field = {
        key = key, description = description or "", category = category, section = table.concat(category, "."), type = kind,
        min = opts.min, max = opts.max, recommendedMin = opts.recommendedMin, recommendedMax = opts.recommendedMax,
        integer = opts.integer == true, maxLength = opts.maxLength, enum = opts.enum, secret = opts.secret == true,
    }

    if kind == "number" then
        for _, name in ipairs({ "min", "max", "recommendedMin", "recommendedMax" }) do
            if field[name] ~= nil and not isNumber(field[name]) then return nil, "'" .. key .. "': " .. name .. " must be a number" end
        end
        if field.min and field.max and field.min > field.max then return nil, "'" .. key .. "': min is above max" end
        if field.recommendedMin and field.recommendedMax and field.recommendedMin > field.recommendedMax then
            return nil, "'" .. key .. "': recommendedMin is above recommendedMax"
        end
    elseif kind == "enum" then
        if type(opts.enum) ~= "table" or #opts.enum == 0 then return nil, "'" .. key .. "': enum must be a list of values" end
        for _, v in ipairs(opts.enum) do
            if type(v) ~= "string" and type(v) ~= "number" then return nil, "'" .. key .. "': enum values are text or numbers" end
        end
    end

    local ok, value = Fields.Normalize(field, default)
    if not ok then return nil, "'" .. key .. "': the default is not valid: " .. value end
    field.default = value
    return field
end

-- Checks ----------------------------------------------------------------------------------------------------

-- Is the value acceptable for the field? Returns true and the value to keep, or false and a message.
-- A key accepts a code or a name; an enum of text ignores the case.
function Fields.Normalize(field, value)
    local kind = field.type
    if kind == "boolean" then
        if type(value) ~= "boolean" then return false, "expected true or false" end
        return true, value
    elseif kind == "number" then
        if not isNumber(value) then return false, "expected a number" end
        if field.integer and value % 1 ~= 0 then return false, "expected a whole number" end
        if field.min and value < field.min then return false, "must be at least " .. Fields.Show(field, field.min) end
        if field.max and value > field.max then return false, "must be at most " .. Fields.Show(field, field.max) end
        return true, value
    elseif kind == "text" then
        if type(value) ~= "string" then return false, "expected text" end
        if field.maxLength and #value > field.maxLength then return false, "must be at most " .. field.maxLength .. " characters" end
        if #value > MAX_TEXT then return false, "must be at most " .. MAX_TEXT .. " characters" end
        if not OGP.Toml.IsUtf8(value) then return false, "must be valid UTF-8 text" end
        if string.find(value, "\0", 1, true) then return false, "must not hold a NUL character" end
        return true, value
    elseif kind == "enum" then
        for _, allowed in ipairs(field.enum) do
            if value == allowed then return true, allowed end
            if type(value) == "string" and type(allowed) == "string" and string.lower(value) == string.lower(allowed) then
                return true, allowed
            end
        end
        local list = {}
        for _, allowed in ipairs(field.enum) do list[#list + 1] = tostring(allowed) end
        return false, "must be one of " .. table.concat(list, ", ")
    elseif kind == "key" then
        local code, err = keyCode(value)
        if code == nil then return false, err end
        return true, code
    end
    return false, "unknown kind of setting"
end

-- A value read from a file: the value from the TOML reader, and its text as written. Text, enums and keys may be
-- written with or without quotes: `mode = hard` and `mode = "hard"` are the same, and so are `name = 123` and `name = "123"`.
function Fields.FromToml(field, parsed, raw)
    local ok, value = Fields.Normalize(field, parsed)
    if ok or raw == nil then return ok, value end
    if field.type == "text" or field.type == "enum" or field.type == "key" then
        if type(parsed) ~= "string" then return Fields.Normalize(field, raw) end
    end
    return ok, value
end

-- A value typed in the console (always text).
function Fields.FromText(field, text)
    if type(text) ~= "string" then return false, "expected text" end
    if field.type == "number" then
        local n = tonumber(text)
        if n == nil then return false, "expected a number" end
        return Fields.Normalize(field, n)
    elseif field.type == "boolean" then
        local lower = string.lower(text)
        if lower == "true" or lower == "on" or lower == "yes" or lower == "1" then return true, true end
        if lower == "false" or lower == "off" or lower == "no" or lower == "0" then return true, false end
        return false, "expected true or false"
    elseif field.type == "enum" and type(field.enum[1]) == "number" then
        local n = tonumber(text)
        if n == nil then return Fields.Normalize(field, text) end
        return Fields.Normalize(field, n)
    end
    return Fields.Normalize(field, text)
end

-- The value as it is written in the file: a key becomes its name. Enums and keys are written without quotes (when
-- the text allows it); other text keeps its quotes.
function Fields.ToToml(field, value)
    if field.type == "key" then value = keyName(value) end
    if (field.type == "key" or field.type == "enum") and type(value) == "string" and OGP.Toml.CanBeBare(value) then
        return OGP.Toml.Bare(value)
    end
    return value
end

-- The value as it is shown to a person.
function Fields.Show(field, value)
    if field.type == "key" then return keyName(value) end
    if type(value) == "string" then return value end
    if type(value) == "number" then return OGP.Toml.FormatValue(value) end
    return tostring(value)
end

-- A message when the value is allowed but outside the recommended range, or nil.
function Fields.Warning(field, value)
    if field.type ~= "number" then return nil end
    if field.recommendedMax and value > field.recommendedMax then
        return "is above the recommended maximum of " .. Fields.Show(field, field.recommendedMax)
    end
    if field.recommendedMin and value < field.recommendedMin then
        return "is below the recommended minimum of " .. Fields.Show(field, field.recommendedMin)
    end
    return nil
end

-- The comment lines written above the setting in a new file.
function Fields.Describe(field)
    local lines = {}
    if field.description ~= "" then
        for line in string.gmatch(field.description .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    end

    local facts = { "Default: " .. (field.type == "text" and ('"' .. field.default .. '"') or Fields.Show(field, field.default)) }
    if field.type == "number" then
        if field.min and field.max then facts[#facts + 1] = "Allowed: " .. Fields.Show(field, field.min) .. " to " .. Fields.Show(field, field.max)
        elseif field.min then facts[#facts + 1] = "Minimum: " .. Fields.Show(field, field.min)
        elseif field.max then facts[#facts + 1] = "Maximum: " .. Fields.Show(field, field.max) end
        if field.recommendedMin and field.recommendedMax then
            facts[#facts + 1] = "Recommended: " .. Fields.Show(field, field.recommendedMin) .. " to " .. Fields.Show(field, field.recommendedMax)
        elseif field.recommendedMin then facts[#facts + 1] = "Recommended minimum: " .. Fields.Show(field, field.recommendedMin)
        elseif field.recommendedMax then facts[#facts + 1] = "Recommended maximum: " .. Fields.Show(field, field.recommendedMax) end
    elseif field.type == "enum" then
        local list = {}
        for _, allowed in ipairs(field.enum) do list[#list + 1] = tostring(allowed) end
        facts[#facts + 1] = "Allowed: " .. table.concat(list, ", ")
    elseif field.type == "key" then
        facts[#facts + 1] = 'a keyboard key name such as F6, Pad5 or E, or none'
    elseif field.type == "text" and field.maxLength then
        facts[#facts + 1] = "Up to " .. field.maxLength .. " characters"
    end
    lines[#lines + 1] = table.concat(facts, "   ")
    return lines
end
