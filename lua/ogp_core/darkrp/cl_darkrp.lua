-- Notices sent by the server when DarkRP does not run: the game's notification at the bottom right, with the sound that goes with it.

local SOUNDS = { [1] = "buttons/button10.wav", [2] = "buttons/button15.wav" }

net.Receive("ogp_notice", function()
    local text = net.ReadString()
    local kind = net.ReadUInt(3)
    local seconds = net.ReadUInt(8)
    notification.AddLegacy(text, kind, seconds)
    surface.PlaySound(SOUNDS[kind] or "ambient/water/drip" .. math.random(1, 4) .. ".wav")
end)
