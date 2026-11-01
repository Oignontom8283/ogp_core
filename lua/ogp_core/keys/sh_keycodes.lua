-- Readable names for the keys: OGP.Key.Pad5, OGP.Key.F6, OGP.Key.E, OGP.Key.Space...
-- Use them wherever a key is expected, for example as the default key of an action:
--   OGP.Actions.For("my_addon").Add("open", "Open the menu", OGP.Key.F6, function(player) end)

OGP.Key = OGP.Key or {}
local Key = OGP.Key

local function add(name, constant)
    local code = _G[constant]
    if code ~= nil then Key[name] = code end
end

for i = 0, 9 do
    add("Pad" .. i, "KEY_PAD_" .. i) -- numpad digits
    add("N" .. i, "KEY_" .. i)       -- digits of the main row
end

for byte = string.byte("A"), string.byte("Z") do
    local letter = string.char(byte)
    add(letter, "KEY_" .. letter)
end

for i = 1, 12 do add("F" .. i, "KEY_F" .. i) end

local NAMED = {
    Space = "KEY_SPACE", Enter = "KEY_ENTER", Tab = "KEY_TAB", Backspace = "KEY_BACKSPACE",
    Shift = "KEY_LSHIFT", Ctrl = "KEY_LCONTROL", Alt = "KEY_LALT",
    Up = "KEY_UP", Down = "KEY_DOWN", Left = "KEY_LEFT", Right = "KEY_RIGHT",
    Insert = "KEY_INSERT", Delete = "KEY_DELETE", Home = "KEY_HOME", End = "KEY_END",
    PageUp = "KEY_PAGEUP", PageDown = "KEY_PAGEDOWN",
    PadPlus = "KEY_PAD_PLUS", PadMinus = "KEY_PAD_MINUS", PadMultiply = "KEY_PAD_MULTIPLY",
    PadDivide = "KEY_PAD_DIVIDE", PadEnter = "KEY_PAD_ENTER", PadDecimal = "KEY_PAD_DECIMAL",
}
for name, constant in pairs(NAMED) do add(name, constant) end
