return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server
    end

    T.test("ready listeners run once per client when it has loaded", function()
        local world, server = setup()
        local seen = {}
        server.env.OGP.Net.OnReady("test", function(ply) seen[#seen + 1] = ply:Nick() end)
        local alice = world:NewClient("alice")
        T.eq(#seen, 0)
        alice:Boot()
        T.eq(table.concat(seen, ","), "alice")
        T.truthy(server.env.OGP.Net.IsReady(alice.localPlayer))
        alice:Run("InitPostEntity")
        world:Flush()
        T.eq(#seen, 1, "a second ready message is ignored")
    end)

    T.test("a listener added late is run for clients that are already ready", function()
        local world, server = setup()
        local alice = world:NewClient("alice")
        alice:Boot()
        local seen = 0
        server.env.OGP.Net.OnReady("late", function() seen = seen + 1 end)
        T.eq(seen, 1)
    end)

    T.test("a failing ready listener is reported and does not stop the others", function()
        local world, server = setup()
        local ok = false
        server.env.OGP.Net.OnReady("a_bad", function() error("boom") end)
        server.env.OGP.Net.OnReady("b_good", function() ok = true end)
        world:NewClient("alice"):Boot()
        T.truthy(ok)
        T.contains(server:Text(), "ready listener 'a_bad' failed")
    end)

    T.test("a disconnected player is no longer ready", function()
        local world, server = setup()
        local alice = world:NewClient("alice")
        alice:Boot()
        world:Disconnect(alice)
        T.falsy(server.env.OGP.Net.IsReady(alice.localPlayer))
    end)

    T.test("permissions follow the declared default level", function()
        local world, server = setup()
        local P = server.env.OGP.Permissions
        P.Register("test.user", { default = "user" })
        P.Register("test.admin", { default = "admin" })
        P.Register("test.super", { default = "superadmin" })
        local user = world:NewClient("user").localPlayer
        local admin = world:NewClient("admin").localPlayer
        admin.admin = true
        local super = world:NewClient("super").localPlayer
        super.admin, super.superadmin = true, true

        T.truthy(P.Has(user, "test.user"))
        T.falsy(P.Has(user, "test.admin"))
        T.truthy(P.Has(admin, "test.admin"))
        T.falsy(P.Has(admin, "test.super"))
        T.truthy(P.Has(super, "test.super"))
    end)

    T.test("the server console has every permission, unknown ones need superadmin", function()
        local world, server = setup()
        local P = server.env.OGP.Permissions
        T.truthy(P.Has(nil, "anything.at_all"))
        local admin = world:NewClient("admin").localPlayer
        admin.admin = true
        T.falsy(P.Has(admin, "test.unknown"))
    end)

    T.test("a hook can override a permission", function()
        local world, server = setup()
        local P = server.env.OGP.Permissions
        P.Register("test.admin", { default = "admin" })
        local user = world:NewClient("user").localPlayer
        server.env.hook.Add("OGP.PermissionCheck", "test", function(_, name) return name == "test.admin" end)
        T.truthy(P.Has(user, "test.admin"))
        server.env.hook.Add("OGP.PermissionCheck", "test", function() return false end)
        local super = world:NewClient("super").localPlayer
        super.superadmin = true
        T.falsy(P.Has(super, "test.admin"))
    end)

    T.test("permission registration validates its input", function()
        local _, server = setup()
        local P = server.env.OGP.Permissions
        T.raises(function() P.Register("nodot", {}) end, "invalid name")
        T.raises(function() P.Register("a.b", { default = "god" }) end, "default must be")
        P.Register("a.b", { description = "desc", default = "admin" })
        T.eq(P.Get("a.b").description, "desc")
        T.eq(P.List()[1].name, "a.b")
    end)
end
