return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server
    end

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
