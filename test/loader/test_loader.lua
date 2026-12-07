return function(T, Mock, root)
    T.test("every shared and client file of every module is sent to clients", function()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Load()

        local modules = { "log", "net", "files", "objects", "addon", "commands", "keys", "players", "permissions", "actions", "entities", "props", "npcs", "world", "darkrp", "money", "config", "perf" }
        local sent = 0
        for _, module in ipairs(modules) do
            T.truthy(server.sentToClient["ogp_core/" .. module .. "/module.lua"], module .. "/module.lua")
            local files = dofile(root .. "/lua/ogp_core/" .. module .. "/module.lua")
            T.truthy(#files > 0, module .. " lists no files")
            for _, name in ipairs(files) do
                local prefix = string.sub(name, 1, 3)
                T.truthy(prefix == "sh_" or prefix == "sv_" or prefix == "cl_", name .. " has no realm prefix")
                if prefix ~= "sv_" then
                    T.truthy(server.sentToClient["ogp_core/" .. module .. "/" .. name], name .. " is not sent")
                    sent = sent + 1
                else
                    T.falsy(server.sentToClient["ogp_core/" .. module .. "/" .. name], name .. " must stay on the server")
                end
            end
        end
        T.truthy(sent > 0)
    end)

    T.test("the client loads only shared and client files", function()
        local world = Mock.NewWorld(root)
        local client = world:NewClient("alice")
        client:Load()
        local OGP = client.env.OGP
        T.truthy(OGP.Keys and OGP.Commands and OGP.Addon, "shared modules")
        T.eq(OGP.Players, nil)
        T.eq(OGP.Entities, nil)
        T.eq(OGP.World, nil)
    end)

    T.test("an addon loaded before the core waits for OGP.CoreLoaded, which comes once everything is loaded", function()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        local seen
        server.env.hook.Add("OGP.CoreLoaded", "test", function() seen = server.env.OGP.Jobs ~= nil and server.env.OGP.CoreLoaded end)
        server:Boot()
        T.eq(seen, true)
    end)
end
