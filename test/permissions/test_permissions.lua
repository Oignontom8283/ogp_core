return function(T, Mock, root)
    -- source = "cami": an admin mod decides through CAMI (else the groups of the game), as permissions_source = "cami" says
    local function setup(source)
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        if source then server.env.OGP.Permissions.Config.permissions_source = source end
        return world, server, server.env.OGP.Permissions
    end

    local function answer(Permissions, ply, id)
        local result
        Permissions.Check(ply, id, function(allowed, reason) result = { allowed, reason } end)
        return result
    end

    T.test("the console and the owner of the game always have the right", function()
        local world, server, P = setup()
        P.Register("demo.edit", { description = "Edit things" })
        T.eq(answer(P, nil, "demo.edit")[1], true)
        local owner = world:NewClient("owner")
        owner:Boot()
        owner.localPlayer.host = true
        T.eq(answer(P, owner.localPlayer, "demo.edit")[1], true)
        T.eq(answer(P, owner.localPlayer, "demo.edit")[2], "owner of the game")
    end)

    T.test("with permissions_source = cami and no admin mod the groups decide: super admins by default, admins or everyone if the right says so", function()
        local world, _, P = setup("cami")
        P.Register("demo.super", {})
        P.Register("demo.admin", { min = "admin" })
        P.Register("demo.user", { min = "user" })
        local alice = world:NewClient("alice")
        alice:Boot()
        local ply = alice.localPlayer
        T.eq(P.Has(ply, "demo.super"), false)
        T.eq(P.Has(ply, "demo.admin"), false)
        T.eq(P.Has(ply, "demo.user"), true)
        ply.group = "admin"
        T.eq(P.Has(ply, "demo.super"), false)
        T.eq(P.Has(ply, "demo.admin"), true)
        ply.group = "superadmin"
        T.eq(P.Has(ply, "demo.super"), true)
    end)

    T.test("with CAMI (the layer of DarkRP) the admin mod decides, and the right is declared to it", function()
        local world, server, P = setup("cami")
        local env = server.env
        local registered, asked = {}, {}
        env.CAMI = {
            RegisterPrivilege = function(p) registered[#registered + 1] = p end,
            PlayerHasAccess = function(ply, name, callback)
                asked[#asked + 1] = name
                callback(ply.granted == true, "the admin mod")
            end,
        }
        P.Register("ogp_ui.hud_layout", { description = "Save the HUD for everyone", min = "admin" })
        local hud
        for _, r in ipairs(registered) do if r.Name == "OGP_ogp_ui_hud_layout" then hud = r end end
        T.truthy(hud, "declared to CAMI")
        T.eq(hud.MinAccess, "admin")
        T.eq(hud.Description, "Save the HUD for everyone")

        local alice = world:NewClient("alice")
        alice:Boot()
        alice.localPlayer.group = "superadmin" -- the group counts for nothing when an admin mod answers
        T.eq(P.Has(alice.localPlayer, "ogp_ui.hud_layout"), false)
        alice.localPlayer.granted = true
        T.eq(P.Has(alice.localPlayer, "ogp_ui.hud_layout"), true)
        T.eq(asked[#asked], "OGP_ogp_ui_hud_layout")
        T.eq(answer(P, alice.localPlayer, "ogp_ui.hud_layout")[2], "the admin mod")
    end)

    T.test("an answer that comes later is waited for by Check, and counts as no for Has", function()
        local world, server, P = setup("cami")
        local env = server.env
        local pending
        env.CAMI = { RegisterPrivilege = function() end, PlayerHasAccess = function(_, _, callback) pending = callback end }
        P.Register("demo.late", {})
        local alice = world:NewClient("alice")
        alice:Boot()
        local result
        P.Check(alice.localPlayer, "demo.late", function(allowed) result = allowed end)
        T.eq(result, nil, "not yet")
        pending(true)
        T.eq(result, true)
        pending(false)
        T.eq(result, true, "an answer counts once")
        T.eq(P.Has(alice.localPlayer, "demo.late"), false)
    end)

    T.test("a right that was not declared, or declared wrongly, is an error", function()
        local _, _, P = setup()
        T.raises(function() P.Check(nil, "demo.unknown", function() end) end, "was not registered")
        T.raises(function() P.Register("Bad Id", {}) end, "invalid id")
        T.raises(function() P.Register("demo.x", { min = "king" }) end, "min is")
        T.raises(function() P.Register("demo.y", {}); P.Check(nil, "demo.y") end, "give a function")
    end)

    T.test("the rights are listed", function()
        local _, _, P = setup()
        P.Register("b.second", { description = "Second" })
        P.Register("a.first", { min = "admin" })
        local list = P.List()
        T.eq(list[1].id, "a.first")
        T.eq(list[1].min, "admin")
        T.eq(list[2].description, "Second")
    end)

    T.test("a right declared before CAMI exists (the addons load before the gamemode) is declared to it when the game starts", function()
        local world, server, P = setup()
        P.Register("demo.early", { description = "Early", min = "admin" })
        local seen = {}
        server.env.CAMI = {
            RegisterPrivilege = function(p) if p.Name == "OGP_demo_early" then seen[#seen + 1] = p end end, -- the core declares rights of its own
            PlayerHasAccess = function(_, _, callback) callback(false) end,
        }
        T.eq(#seen, 0, "CAMI was not there when the right was declared")
        server:Run("Initialize")
        T.eq(#seen, 1)
        T.eq(seen[1].Name, "OGP_demo_early")
        T.eq(seen[1].MinAccess, "admin")
        server:Run("InitPostEntity")
        T.eq(#seen, 1, "declared once")
    end)

    T.test("a right is declared to CAMI when somebody asks, if nothing else did, and CAMI gets the fallback for a right it does not know", function()
        local world, server, P = setup("cami")
        P.Register("demo.lazy", { min = "admin" })
        local seen, extra = {}, nil
        server.env.CAMI = {
            RegisterPrivilege = function(p) seen[#seen + 1] = p.Name end,
            PlayerHasAccess = function(_, _, callback, _, info) extra = info; callback(true) end,
        }
        local alice = world:NewClient("alice")
        alice:Boot()
        T.eq(P.Has(alice.localPlayer, "demo.lazy"), true)
        local declared = 0
        for _, name in ipairs(seen) do if name == "OGP_demo_lazy" then declared = declared + 1 end end
        T.eq(declared, 1, "declared at the first question")
        T.eq(extra.Fallback, "admin", "and the group that has it is given as the fallback")
        local before = #seen
        P.Has(alice.localPlayer, "demo.lazy")
        T.eq(#seen, before, "and only once")
    end)
end
