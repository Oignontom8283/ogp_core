-- Random data for the tests that throw absurd things at the configuration code. Every random choice comes from a fixed seed, so a
-- failure repeats: the message of a failing case says which one it was and shows the data.

local F = {}

-- A random source that does not depend on the machine: Park-Miller, small enough to stay exact in a double.
local function newRandom(seed)
    local state = seed
    local r = {}
    function r.next()
        state = (state * 16807) % 2147483647
        return state
    end
    function r.int(n) return r.next() % n end -- 0 .. n-1
    function r.range(a, b) return a + r.int(b - a + 1) end
    function r.pick(list) return list[r.int(#list) + 1] end
    function r.chance(percent) return r.int(100) < percent end
    return r
end

local function show(text)
    text = tostring(text)
    if #text > 300 then text = string.sub(text, 1, 300) .. "...(" .. #text .. " bytes)" end
    return (string.gsub(text, "[%c\128-\255\\]", function(c) return string.format("\\x%02X", string.byte(c)) end))
end

-- Data ------------------------------------------------------------------------------------------

local SNIPPETS = {
    '"', "'", "\\", "#", "[", "]", "{", "}", "=", ",", ".", " ", "\t", "\n", "\r", "\r\n", "\0", "\127", "\27",
    '"""', "'''", "\\n", "\\u0041", "\\U0001F600", "\\uD800", "\\UFFFFFFFF", "\\x41", "# comment", "key = ", "[a]", "[[a]]",
    "caf\195\169", "\240\159\152\128", "\255\254", "\237\160\128", "\192\128", "\239\187\191", "\226\128\174", "inf", "nan", "true",
    "0x", "1e999", "-0", "1_000", "9999999999999999999999",
}

-- UTF-8 of a character, to build text that is valid.
local function utf8(code)
    if code < 0x80 then return string.char(code) end
    if code < 0x800 then return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40) end
    if code < 0x10000 then return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40) end
    return string.char(0xF0 + math.floor(code / 0x40000), 0x80 + math.floor(code / 0x1000) % 0x40, 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
end

local TEXT_SNIPPETS = {
    '"', "'", "\\", "#", "[", "]", "{", "}", "=", ",", ".", " ", "\t", "\n", "\r", "\r\n", "\0", "\127", "\27", '"""', "'''", "\\n", "\\u0041",
    "\\U0001F600", "\\uD800", "# comment", "key = ", "[a]", "[[a]]", "caf\195\169", "\240\159\152\128", "\239\187\191", "\226\128\174",
    "\239\191\190", "\244\143\191\191", "inf", "nan", "true", "0x", "1e999", "-0", "1_000", "9999999999999999999999",
}

-- Text of any kind that is valid UTF-8: every control character, quotes, backslashes, comment marks, characters from every plane.
local function randomString(r)
    local out = {}
    local length = r.chance(3) and r.range(1000, 5000) or r.int(40)
    for i = 1, length do
        local pick = r.int(10)
        if pick < 3 then out[i] = string.char(r.int(128))
        elseif pick < 6 then out[i] = r.pick(TEXT_SNIPPETS)
        else
            local code = r.pick({ r.int(0x800), r.range(0x800, 0xFFFF), r.range(0x10000, 0x10FFFF) })
            if code >= 0xD800 and code <= 0xDFFF then code = 0xFFFD end
            out[i] = utf8(code)
        end
    end
    return table.concat(out)
end

local function randomBytes(r)
    local out = {}
    local length = r.chance(3) and r.range(1000, 5000) or r.int(40)
    for i = 1, length do
        if r.chance(50) then out[i] = string.char(r.int(256)) else out[i] = r.pick(SNIPPETS) end
    end
    return table.concat(out)
end

local NUMBERS = {
    0, -0, 1, -1, 0.5, 0.1, 0.1 + 0.2, 1 / 3, 2 / 3, 100, 2 ^ 31, 2 ^ 32 - 1, 2 ^ 53, 2 ^ 53 + 2, 2 ^ 53 - 1, -(2 ^ 53), 2 ^ 63, -(2 ^ 63),
    2 ^ 64, 1e15, 1e16, 1e17, 123456789012345678, 5e-324, 2.2250738585072014e-308, 1.7976931348623157e308, -1.7976931348623157e308,
    1e-7, 1e21, 1e22, 123456.789e-300, math.huge, -math.huge, 0 / 0, 4.9406564584124654e-324, 0.30000000000000004, 1e23, 8.41e21,
}

local function randomNumber(r)
    local pick = r.int(4)
    if pick == 0 then return r.pick(NUMBERS) end
    if pick == 1 then return r.range(-1000000, 1000000) end
    if pick == 2 then return (r.next() / 2147483647 - 0.5) * 2 ^ r.range(-1000, 1000) end -- every size of float
    return r.range(-2 ^ 31, 2 ^ 31) * r.range(1, 2 ^ 20) + r.next() / 2147483647
end

local function randomValue(r, depth)
    local pick = r.int(depth >= 3 and 3 or 4)
    if pick == 0 then return randomString(r) end
    if pick == 1 then return randomNumber(r) end
    if pick == 2 then return r.chance(50) end
    local list = {}
    for i = 1, r.int(5) do list[i] = randomValue(r, depth + 1) end
    return list
end

local function sameNumber(a, b)
    if a ~= a then return b ~= b end
    if a == 0 and b == 0 then return 1 / a == 1 / b end -- the sign of zero too
    return a == b
end

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) == "number" then return sameNumber(a, b) end
    if type(a) ~= "table" then return a == b end
    if #a ~= #b then return false end
    for i = 1, #a do
        if not same(a[i], b[i]) then return false end
    end
    return true
end

F.newRandom, F.show, F.SNIPPETS, F.utf8 = newRandom, show, SNIPPETS, utf8
F.randomString, F.randomBytes, F.randomNumber, F.randomValue = randomString, randomBytes, randomNumber, randomValue
F.sameNumber, F.same = sameNumber, same
return F
