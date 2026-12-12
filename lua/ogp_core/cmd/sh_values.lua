-- The values a command argument turns into. The parser makes them: the author of a command never reads text.
--
--   Duration  OGP.Values.Duration.Parse("1h30")      :Seconds() :Minutes() :Hours() :Days() :Weeks() :IsPermanent() :Until(now)  tostring
--   Distance  OGP.Values.Distance.Parse("10m")       :Units() :Meters() :Feet() :Centimeters()
--   Amount    OGP.Values.Amount.Parse("+1.5k")       :Value() :IsRelative() :Apply(current)
--   Moment    OGP.Values.Moment.Parse("-2h")         :Seconds() (epoch) :Ms() :Ago() (seconds before now)
--
-- Every Parse returns the value, or nil and a sentence saying what is wrong.

OGP.Values = OGP.Values or {}
local V = OGP.Values

local function trim(text) return (string.match(tostring(text or ""), "^%s*(.-)%s*$")) end

-- Duration -----------------------------------------------------------------------------------------------------------------------

local Duration = {}
Duration.__index = Duration
V.Duration = Duration

local UNITS = { -- seconds, and the unit a bare number after it counts in ("1h30" is 1 hour 30 minutes)
    s = { 1 }, m = { 60, "s" }, h = { 3600, "m" }, d = { 86400, "h" }, w = { 604800, "d" }, mo = { 2592000, "d" }, y = { 31536000, "mo" },
}
local ALIAS = {
    s = "s", sec = "s", secs = "s", second = "s", seconds = "s",
    m = "m", min = "m", mins = "m", minute = "m", minutes = "m",
    h = "h", hr = "h", hrs = "h", hour = "h", hours = "h",
    d = "d", day = "d", days = "d",
    w = "w", wk = "w", week = "w", weeks = "w",
    mo = "mo", month = "mo", months = "mo",
    y = "y", yr = "y", year = "y", years = "y",
}
local SMALLER = { m = "s", h = "m", d = "h", w = "d", mo = "d", y = "mo" }
local PERMANENT = { perm = true, permanent = true, forever = true, inf = true, never = true }

function Duration.New(seconds)
    return setmetatable({ seconds = seconds }, Duration) -- nil seconds: permanent
end
Duration.Permanent = function() return Duration.New(nil) end

-- spec.unit: what a bare number counts in (seconds by default).
function Duration.Parse(text, spec)
    text = string.lower(trim(text))
    if text == "" then return nil, "give a duration like 30m, 1h30, 7d or perm" end
    if PERMANENT[text] then return Duration.New(nil) end
    local default = (spec and spec.unit) or "s"
    local total, rest, previous, any = 0, text, nil, false
    while rest ~= "" do
        local number, after = string.match(rest, "^(%d*%.?%d+)(.*)$")
        if not number then return nil, "'" .. text .. "' is not a duration (try 30m, 1h30, 7d or perm)" end
        local unit, tail = string.match(after, "^([a-z]+)(.*)$")
        local id
        if unit then
            id = ALIAS[unit]
            if not id then return nil, "unknown unit '" .. unit .. "' in '" .. text .. "' (s, m, h, d, w, mo, y)" end
        else
            tail = after
            id = previous and SMALLER[previous] or default
        end
        total = total + tonumber(number) * UNITS[id][1]
        previous, rest, any = id, tail, true
        if tail ~= "" and not string.match(tail, "^%d") then return nil, "'" .. text .. "' is not a duration (try 30m, 1h30, 7d or perm)" end
    end
    if not any then return nil, "'" .. text .. "' is not a duration" end
    return Duration.New(total)
end

function Duration:IsPermanent() return self.seconds == nil end
function Duration:Seconds() return self.seconds end
function Duration:Minutes() return self.seconds and self.seconds / 60 end
function Duration:Hours() return self.seconds and self.seconds / 3600 end
function Duration:Days() return self.seconds and self.seconds / 86400 end
function Duration:Weeks() return self.seconds and self.seconds / 604800 end
function Duration:Ms() return self.seconds and self.seconds * 1000 end
-- When it ends if it starts at `now` (epoch seconds; the present by default). nil for a permanent one.
function Duration:Until(now)
    if not self.seconds then return nil end
    return (now or os.time()) + self.seconds
end
function Duration.__lt(a, b) return (a.seconds or math.huge) < (b.seconds or math.huge) end
function Duration.__le(a, b) return (a.seconds or math.huge) <= (b.seconds or math.huge) end
function Duration.__eq(a, b) return a.seconds == b.seconds end
function Duration.__add(a, b)
    if not a.seconds or not b.seconds then return Duration.New(nil) end
    return Duration.New(a.seconds + b.seconds)
end

-- "1 day 2 hours 5 minutes", "permanent".
function Duration:__tostring()
    if not self.seconds then return "permanent" end
    local left = math.floor(self.seconds + 0.5)
    if left <= 0 then return "0 seconds" end
    local parts = {}
    for _, unit in ipairs({ { "year", 31536000 }, { "month", 2592000 }, { "week", 604800 }, { "day", 86400 }, { "hour", 3600 }, { "minute", 60 }, { "second", 1 } }) do
        local n = math.floor(left / unit[2])
        if n > 0 then
            parts[#parts + 1] = n .. " " .. unit[1] .. (n > 1 and "s" or "")
            left = left - n * unit[2]
        end
        if #parts == 3 then break end
    end
    return table.concat(parts, " ")
end

-- Distance -----------------------------------------------------------------------------------------------------------------------

local Distance = {}
Distance.__index = Distance
V.Distance = Distance

local METER = 1 / 0.01905 -- Source units in a meter (1 unit = 0.75 inch)
local DISTANCE_UNITS = { u = 1, unit = 1, units = 1, m = METER, meter = METER, meters = METER, cm = METER / 100, km = METER * 1000,
    ft = 12 / 0.75, feet = 12 / 0.75, ["'"] = 12 / 0.75, ["in"] = 1 / 0.75 }

function Distance.New(units) return setmetatable({ units = units }, Distance) end

function Distance.Parse(text)
    text = string.lower(trim(text))
    local number, unit = string.match(text, "^(%-?%d*%.?%d+)%s*([a-z']*)$")
    if not number then return nil, "'" .. text .. "' is not a distance (try 500, 10m or 30ft)" end
    local factor = DISTANCE_UNITS[unit == "" and "u" or unit]
    if not factor then return nil, "unknown unit '" .. unit .. "' (u, m, cm, km, ft, in)" end
    return Distance.New(tonumber(number) * factor)
end

function Distance:Units() return self.units end
function Distance:Meters() return self.units / METER end
function Distance:Centimeters() return self.units / METER * 100 end
function Distance:Feet() return self.units / (12 / 0.75) end
function Distance.__lt(a, b) return a.units < b.units end
function Distance.__le(a, b) return a.units <= b.units end
function Distance.__eq(a, b) return a.units == b.units end
function Distance:__tostring() return string.format("%d units (%.1f m)", math.floor(self.units + 0.5), self:Meters()) end

-- Amount (money) -----------------------------------------------------------------------------------------------------------------

local Amount = {}
Amount.__index = Amount
V.Amount = Amount

local SUFFIX = { k = 1e3, m = 1e6, b = 1e9, t = 1e12 }

function Amount.New(value, relative) return setmetatable({ value = value, relative = relative == true }, Amount) end

-- "500", "5k", "1.5m", "+100" (relative), "-50" (relative, negative). spec.integer: whole amounts only.
function Amount.Parse(text, spec)
    text = string.lower(trim(text))
    local sign, number, suffix = string.match(text, "^([+-]?)(%d*[%d,]*%.?%d+)([kmbt]?)$")
    if not number then return nil, "'" .. text .. "' is not an amount (try 500, 5k, 1.5m, +100 or -50)" end
    local value = tonumber((string.gsub(number, ",", "")))
    if not value then return nil, "'" .. text .. "' is not an amount" end
    value = value * (SUFFIX[suffix] or 1)
    if sign == "-" then value = -value end
    if (not spec or spec.integer ~= false) and value ~= math.floor(value) then return nil, "an amount of money is a whole number" end
    return Amount.New(value, sign ~= "")
end

function Amount:Value() return self.value end
function Amount:IsRelative() return self.relative end
function Amount:IsNegative() return self.value < 0 end
-- What the balance becomes: current + value when relative, else the value itself.
function Amount:Apply(current) return self.relative and (current or 0) + self.value or self.value end
function Amount:__tostring() return (self.relative and self.value >= 0 and "+" or "") .. string.format("%.0f", self.value) end

-- Moment -------------------------------------------------------------------------------------------------------------------------

local Moment = {}
Moment.__index = Moment
V.Moment = Moment

function Moment.New(seconds) return setmetatable({ seconds = seconds }, Moment) end

-- "now", "-2h" or "2h ago" (before now), "+1h" (after), "14:30" (today), "2026-12-11", "2026-12-11 14:30".
function Moment.Parse(text, now)
    text = string.lower(trim(text))
    now = now or os.time()
    if text == "now" or text == "" then return Moment.New(now) end
    local ago = string.match(text, "^(.-)%s*ago$")
    if ago then
        local d, err = Duration.Parse(ago)
        if not d then return nil, err end
        return Moment.New(now - (d:Seconds() or 0))
    end
    local sign, rest = string.match(text, "^([+-])(.+)$")
    if sign then
        local d, err = Duration.Parse(rest)
        if not d then return nil, err end
        return Moment.New(now + (sign == "-" and -1 or 1) * (d:Seconds() or 0))
    end
    local year, month, day, hour, minute = string.match(text, "^(%d%d%d%d)%-(%d%d?)%-(%d%d?)[ t]+(%d%d?):(%d%d)$")
    if not year then year, month, day = string.match(text, "^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$") hour, minute = 0, 0 end
    if year then
        return Moment.New(os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = tonumber(hour), min = tonumber(minute), sec = 0 }))
    end
    hour, minute = string.match(text, "^(%d%d?):(%d%d)$")
    if hour then
        local t = os.date("*t", now)
        t.hour, t.min, t.sec = tonumber(hour), tonumber(minute), 0
        return Moment.New(os.time(t))
    end
    return nil, "'" .. text .. "' is not a moment (try now, -2h, 14:30 or 2026-12-11 14:30)"
end

function Moment:Seconds() return self.seconds end
function Moment:Ms() return self.seconds * 1000 end
function Moment:Ago(now) return (now or os.time()) - self.seconds end
function Moment.__lt(a, b) return a.seconds < b.seconds end
function Moment.__le(a, b) return a.seconds <= b.seconds end
function Moment.__eq(a, b) return a.seconds == b.seconds end
function Moment:__tostring() return os.date("%Y-%m-%d %H:%M:%S", math.floor(self.seconds)) end

-- A range written "..500", "100..", "100..500" or "50" (exactly): { min, max } with nil for an open end.
function V.ParseRange(text, parseNumber)
    parseNumber = parseNumber or tonumber
    text = trim(text)
    local a, b = string.match(text, "^(.-)%.%.(.*)$")
    if not a then
        local n = parseNumber(text)
        if n == nil then return nil, "'" .. text .. "' is not a number or a range (try 100, ..500, 100.. or 100..500)" end
        return { min = n, max = n }
    end
    local range = {}
    if a ~= "" then range.min = parseNumber(a) if range.min == nil then return nil, "'" .. a .. "' is not a number" end end
    if b ~= "" then range.max = parseNumber(b) if range.max == nil then return nil, "'" .. b .. "' is not a number" end end
    if range.min and range.max and range.min > range.max then return nil, "the range is the wrong way round" end
    return range
end
function V.InRange(range, value)
    return (range.min == nil or value >= range.min) and (range.max == nil or value <= range.max)
end
