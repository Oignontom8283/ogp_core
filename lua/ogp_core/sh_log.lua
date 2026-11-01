OGP.Log = OGP.Log or {}
local Log = OGP.Log

local PREFIX = SERVER and "[OGP:SV] " or "[OGP:CL] "

local function format(msg, ...)
    if select("#", ...) == 0 then return tostring(msg) end
    return string.format(msg, ...)
end

local function emit(color, msg)
    MsgC(color, PREFIX, msg, "\n")
end

function Log.Info(msg, ...) emit(Color(120, 200, 255), format(msg, ...)) end
function Log.Warn(msg, ...) emit(Color(255, 200, 60), format(msg, ...)) end
function Log.Error(msg, ...) emit(Color(255, 80, 80), format(msg, ...)) end

-- A loud multi-line error block, for problems the server owner must not miss.
function Log.Banner(title, lines)
    local bar = string.rep("=", 64)
    Log.Error(bar)
    Log.Error(title)
    for _, line in ipairs(lines or {}) do
        Log.Error("  " .. line)
    end
    Log.Error(bar)
end
