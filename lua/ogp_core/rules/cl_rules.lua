-- The checkboxes of the spawn menu ("Disable AI", "Ignore players"...) change a console variable that only exists on the server, so on a
-- dedicated server they did nothing. For whoever has the permission ogp_core.rules the server sends the rules; here each one becomes a
-- variable of this client (when the game has none of that name), the checkbox changes it, and the server is told, which checks the
-- permission and applies it. What the server answers puts the checkbox in the state of the rule.

local Rules = {}
OGP.RulesClient = Rules

Rules.list = Rules.list or {}
local applying = false

local function textOf(rule, value)
    return value
end

net.Receive("ogp_rules", function()
    local n = net.ReadUInt(8)
    local list = {}
    for i = 1, n do
        local id, cvar, kind, value = net.ReadString(), net.ReadString(), net.ReadString(), net.ReadString()
        list[id] = { id = id, cvar = cvar, type = kind, value = value }
    end
    Rules.list = list
    if not (CreateClientConVar and GetConVar and cvars) then return end
    for id, r in pairs(list) do
        local cv = GetConVar(r.cvar)
        if not cv then
            cv = CreateClientConVar(r.cvar, "0", false, false)
            if cv then
                cvars.AddChangeCallback(r.cvar, function(_, old, new)
                    if applying then return end
                    net.Start("ogp_rules_set")
                    net.WriteString(id)
                    net.WriteString(new)
                    net.SendToServer()
                end, "OGP.Rules")
            end
        end
        local shown = r.value == "default" and "0" or r.value
        if cv and cv:GetString() ~= shown then
            applying = true
            RunConsoleCommand(r.cvar, shown)
            timer.Simple(0.1, function() applying = false end)
        end
    end
end)
