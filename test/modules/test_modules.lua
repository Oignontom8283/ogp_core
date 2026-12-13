return function(T, Mock, root)
    local CONFIG = "ogp_core/config.txt"

    -- A server whose configuration file of the core says `text` when it starts.
    local function boot(text)
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server.dirs["ogp_core"] = true
        if text then server.files[CONFIG] = text end
        server:Boot()
        return world, server, server.env
    end

    T.test("a module is on by default, and the setting is in the [modules] table of the file of the addon", function()
        local world, server, env = boot()
        env.OGP.Modules.Declare("shop", "doors", { description = "Doors to buy" })
        T.truthy(env.OGP.Modules.Enabled("shop", "doors"))
        world:Flush()
        T.contains(server.files["shop/config.txt"], "[modules]")
        T.contains(server.files["shop/config.txt"], "# Doors to buy")
        T.contains(server.files["shop/config.txt"], "doors = true")
    end)

    T.test("a module that is off in the file is not loaded, and a change waits for a restart and says so", function()
        local world, server, env = boot()
        server.dirs["shop"] = true
        server:EditFile("shop/config.txt", "[modules]\ndoors = false\n")
        env.OGP.Modules.Declare("shop", "doors")
        env.OGP.Modules.Declare("shop", "chat")
        T.falsy(env.OGP.Modules.Enabled("shop", "doors"))
        T.truthy(env.OGP.Modules.Enabled("shop", "chat"))

        env.OGP.Config.File("shop").doors = true
        env.OGP.Config.File("shop").chat = false
        T.falsy(env.OGP.Modules.Enabled("shop", "doors"), "what is loaded does not change while the server runs")
        T.truthy(env.OGP.Modules.Enabled("shop", "chat"))
        T.contains(server:Text(), "the module 'doors' is now on in the configuration; restart the server")
        local byId = {}
        for _, m in ipairs(env.OGP.Modules.List()) do byId[m.id] = m end
        T.truthy(byId.doors.restart)
        T.eq(byId.doors.loaded, false)
        T.eq(byId.doors.setting, true)
        T.truthy(byId.chat.restart)
    end)

    T.test("a module whose requirement is off is off too, and the log says why", function()
        local world, server, env = boot()
        server.dirs["shop"] = true
        server:EditFile("shop/config.txt", "[modules]\nmoney = false\n")
        local M = env.OGP.Modules
        M.Declare("shop", "money")
        M.Declare("shop", "doors", { requires = { "money" } })
        M.Declare("shop", "payday", { requires = { "doors" } })
        M.Declare("shop", "chat")
        T.falsy(M.Enabled("shop", "doors"))
        T.falsy(M.Enabled("shop", "payday"), "down the line")
        T.truthy(M.Enabled("shop", "chat"))
        T.contains(server:Text(), "the module 'doors' needs 'shop/money', which is off")
    end)

    T.test("a requirement can name a module of another addon, and an addon that is not installed", function()
        local world, server, env = boot()
        local M = env.OGP.Modules
        M.Declare("shop", "a", { requires = { "ogp_core/ownership" } })
        M.Declare("shop", "b", { requires = { "nothere/thing" } })
        T.truthy(M.Enabled("shop", "a"))
        T.falsy(M.Enabled("shop", "b"))
        T.contains(server:Text(), "which is not installed")

        local world2, server2, env2 = boot("[modules]\nownership = false\n")
        env2.OGP.Modules.Declare("shop", "a", { requires = { "ogp_core/ownership" } })
        T.falsy(env2.OGP.Modules.Enabled("shop", "a"))
    end)

    T.test("modules that need each other are off, not an endless loop", function()
        local world, server, env = boot()
        local M = env.OGP.Modules
        M.Declare("shop", "x", { requires = { "y" } })
        M.Declare("shop", "y", { requires = { "x" } })
        T.falsy(M.Enabled("shop", "x"))
        T.falsy(M.Enabled("shop", "y"))
    end)

    T.test("names are checked", function()
        local world, server, env = boot()
        T.raises(function() env.OGP.Modules.Declare("Shop", "x") end, "invalid addon id")
        T.raises(function() env.OGP.Modules.Declare("shop", "X y") end, "invalid module name")
        T.raises(function() env.OGP.Modules.Declare("shop", "x", { requires = "money" }) end, "must be a list")
        T.raises(function() env.OGP.Modules.Declare("shop", "x", { requires = { "A/b" } }) end, "invalid requirement")
        T.truthy(env.OGP.Modules.Enabled("shop", "never_declared"), "what nobody declared is on")
    end)

    T.test("a module that is off in the file defaults to off when the addon says so", function()
        local world, server, env = boot()
        env.OGP.Modules.Declare("shop", "extra", { default = false })
        T.falsy(env.OGP.Modules.Enabled("shop", "extra"))
        world:Flush()
        T.contains(server.files["shop/config.txt"], "extra = false")
    end)

    T.test("the core's ownership can be switched off: the rest of the core still runs", function()
        local world, server, env = boot("[modules]\nownership = false\n")
        T.eq(env.OGP.Ownership, nil)
        T.truthy(env.OGP.Commands and env.OGP.Players and env.OGP.Permissions)
        local _, _, env2 = boot()
        T.truthy(env2.OGP.Ownership)
    end)

    T.test("the list of addons tells which modules are on", function()
        local world, server, env = boot("[modules]\nownership = false\n")
        server:Dispatch("ogp_addons")
        T.contains(server:Text(), "ownership")
        T.contains(server:Text(), "off")
    end)
end
