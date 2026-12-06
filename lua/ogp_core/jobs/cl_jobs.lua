-- Jobs on the client: the copy the server sends (read only). OGP.JobsUpdated runs after each new copy.

local Jobs = OGP.Jobs

net.Receive("ogp_jobs", function()
    local data = util.JSONToTable(net.ReadString() or "")
    if type(data) ~= "table" or type(data.list) ~= "table" then return end
    local list, order = {}, {}
    for _, id in ipairs(data.order or {}) do
        local def = data.list[id]
        if type(def) == "table" then
            list[id] = def
            order[#order + 1] = id
        end
    end
    Jobs._list, Jobs._order = list, order
    Jobs._SetUpTeams()
    hook.Run("OGP.JobsUpdated")
end)
