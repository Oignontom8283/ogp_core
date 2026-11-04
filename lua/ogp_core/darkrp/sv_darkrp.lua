-- The link with DarkRP. OGP does not call DarkRP from addons: they use OGP, and this is the only file that knows
-- DarkRP's names. What is linked: notifications. Money is in the money module. Jobs, and the police
-- (wanted, arrest, gun license), are not linked on purpose: OGP will have its own.
--
-- DarkRP is loaded after OGP, so nothing here looks at it before it is used.

OGP.DarkRP = OGP.DarkRP or {}
local DarkRP_ = OGP.DarkRP
local Player = OGP.Player

local KINDS = { generic = 0, error = 1, undo = 2, hint = 3, cleanup = 4 }

-- Is the server running DarkRP?
function DarkRP_.IsRunning()
    return type(DarkRP) == "table" and type(DarkRP.notify) == "function"
end

-- Notices ------------------------------------------------------------------------------------------------------------

-- Shows a message the way DarkRP does (the notification in the corner of the screen); in chat without DarkRP.
--   player:Notice("Saved.")  player:Notice("Not enough money", "error", 6)
-- kind: "generic" (default), "error", "undo", "hint" or "cleanup". seconds: how long, 4 by default.
function Player:Notice(text, kind, seconds)
    kind = kind or "generic"
    seconds = seconds or 4
    if type(text) ~= "string" or text == "" then error("a notice needs a text", 2) end
    if KINDS[kind] == nil then error("unknown kind of notice '" .. tostring(kind) .. "' (generic, error, undo, hint or cleanup)", 2) end
    if type(seconds) ~= "number" or seconds <= 0 then error("the duration of a notice is a number of seconds above zero", 2) end

    if DarkRP_.IsRunning() then
        DarkRP.notify(self:GetEntity(), KINDS[kind], seconds, text)
    else
        self:GetEntity():ChatPrint(text)
    end
end
