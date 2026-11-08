return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env.OGP.Keys
    end

    local function join(world, name)
        local client = world:NewClient(name)
        client:Boot()
        return client, client.env.OGP.Keys
    end

    T.test("a key registered before a player joins reaches the player", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", category = "Shop", default = server.env.KEY_I, OnPress = function() end })
        local client, cKeys = join(world, "alice")
        local key = cKeys.Get("shop.open")
        T.eq(key.name, "Open shop")
        T.eq(key.category, "Shop")
        T.eq(key.binding, client.env.KEY_I)
        T.eq(key.serverHandled, true)
        T.eq(key.remote, true)
    end)

    T.test("a key registered while players are connected reaches them at once", function()
        local world, server, sKeys = setup()
        local _, cKeys = join(world, "alice")
        T.eq(cKeys.Get("bank.open"), nil)
        sKeys.Register("bank.open", { name = "Open bank", default = server.env.KEY_O })
        world:Flush()
        T.eq(cKeys.Get("bank.open").name, "Open bank")
    end)

    T.test("more keys than one message holds are all delivered", function()
        local world, _, sKeys = setup()
        for i = 1, 70 do sKeys.Register("many.key" .. i, { name = "Key " .. i }) end
        local _, cKeys = join(world, "alice")
        T.eq(#cKeys.List(), 70)
    end)

    T.test("pressing a key runs the server handler with the player", function()
        local world, server, sKeys = setup()
        local presses, releases = {}, {}
        sKeys.Register("shop.open", {
            name = "Open shop", default = server.env.KEY_I,
            OnPress = function(ply) presses[#presses + 1] = ply end,
            OnRelease = function(ply) releases[#releases + 1] = ply end,
        })
        local client = join(world, "alice")
        client:Press(client.env.KEY_I)
        T.eq(#presses, 1)
        T.eq(presses[1], client.localPlayer)
        T.eq(#releases, 0)
        client:Release(client.env.KEY_I)
        T.eq(#releases, 1)
    end)

    T.test("a key registered on the client runs locally and sends nothing", function()
        local world, server, _ = setup()
        local client, cKeys = join(world, "alice")
        local pressed = 0
        cKeys.Register("hud.toggle", { name = "Toggle HUD", default = client.env.KEY_H, OnPress = function() pressed = pressed + 1 end })
        client:Press(client.env.KEY_H)
        T.eq(pressed, 1)
        T.eq(#world.queue, 0)
        T.eq(server.env.OGP.Keys.Get("hud.toggle"), nil)
    end)

    T.test("a key with no handler on the server sends nothing", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local client = join(world, "alice")
        local sent = false
        client.env.net.SendToServer = function() sent = true end
        client:Press(client.env.KEY_I)
        T.falsy(sent)
    end)

    T.test("the same action registered on both sides runs on both sides", function()
        local world, server, sKeys = setup()
        local onServer = 0
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I, OnPress = function() onServer = onServer + 1 end })
        local client, cKeys = join(world, "alice")
        local onClient = 0
        cKeys.Register("shop.open", { name = "Open shop", default = client.env.KEY_I, OnPress = function() onClient = onClient + 1 end })
        client:Press(client.env.KEY_I)
        T.eq(onServer, 1)
        T.eq(onClient, 1)
        T.eq(#cKeys.List(), 1)
    end)

    T.test("CanUse can refuse a player", function()
        local world, server, sKeys = setup()
        local presses = 0
        local allowed = false
        sKeys.Register("shop.open", {
            name = "Open shop", default = server.env.KEY_I,
            CanUse = function() return allowed end,
            OnPress = function() presses = presses + 1 end,
        })
        local client = join(world, "alice")
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        T.eq(presses, 0)
        allowed = true
        client:Press(client.env.KEY_I)
        T.eq(presses, 1)
    end)

    T.test("a failing handler is reported and does not stop the server", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I, OnPress = function() error("boom") end })
        local client = join(world, "alice")
        client:Press(client.env.KEY_I)
        T.contains(server:Text(), "key 'shop.open' handler failed")
        T.contains(server:Text(), "boom")
    end)

    T.test("the server ignores unknown keys, repeated presses and stray releases", function()
        local world, server, sKeys = setup()
        local presses, releases = 0, 0
        sKeys.Register("shop.open", {
            name = "Open shop", default = server.env.KEY_I,
            OnPress = function() presses = presses + 1 end,
            OnRelease = function() releases = releases + 1 end,
        })
        local client = join(world, "alice")
        local function raw(netId, down)
            client.env.net.Start("ogp_key")
            client.env.net.WriteUInt(netId, 16)
            client.env.net.WriteBool(down)
            client.env.net.SendToServer()
            world:Flush()
        end
        local netId = sKeys._defs["shop.open"].netId
        raw(9999, true)
        raw(netId, false)
        T.eq(releases, 0)
        raw(netId, true)
        raw(netId, true)
        T.eq(presses, 1)
        raw(netId, false)
        raw(netId, false)
        T.eq(releases, 1)
    end)

    T.test("the server limits how fast a player can send key events", function()
        local world, server, sKeys = setup()
        local presses = 0
        sKeys.Register("shop.open", {
            name = "Open shop", default = server.env.KEY_I,
            OnPress = function() presses = presses + 1 end,
        })
        local client = join(world, "alice")
        for _ = 1, 200 do
            client:Press(client.env.KEY_I)
            client:Release(client.env.KEY_I)
        end
        T.truthy(presses > 0 and presses < 100, "presses: " .. presses)
        world.time = world.time + 10
        local before = presses
        client:Press(client.env.KEY_I)
        T.eq(presses, before + 1)
    end)

    T.test("a player who disconnects while holding a key releases it", function()
        local world, server, sKeys = setup()
        local released = 0
        sKeys.Register("shop.open", {
            name = "Open shop", default = server.env.KEY_I,
            OnPress = function() end,
            OnRelease = function() released = released + 1 end,
        })
        local client = join(world, "alice")
        client:Press(client.env.KEY_I)
        world:Disconnect(client)
        T.eq(released, 1)
        T.eq(sKeys._held[client.localPlayer], nil)
    end)

    T.test("keys are ignored while the player is typing or a menu is open", function()
        local world, server, sKeys = setup()
        local presses = 0
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I, OnPress = function() presses = presses + 1 end })
        local client = join(world, "alice")

        client.localPlayer.typing = true
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        client.localPlayer.typing = false
        client.state.gameUI = true
        client:Press(client.env.KEY_I)
        client.state.gameUI = false
        client.state.keyboardFocus = {}
        client:Press(client.env.KEY_I)
        client.state.keyboardFocus = nil
        T.eq(presses, 0)

        client:Press(client.env.KEY_I)
        T.eq(presses, 1)
    end)

    T.test("a key held while a menu opens is still released", function()
        local world, server, sKeys = setup()
        local released = 0
        sKeys.Register("voice.talk", {
            name = "Talk", default = server.env.KEY_G,
            OnPress = function() end, OnRelease = function() released = released + 1 end,
        })
        local client = join(world, "alice")
        client:Press(client.env.KEY_G)
        client.state.gameUI = true
        client:Release(client.env.KEY_G)
        T.eq(released, 1)
    end)

    T.test("holding a key does not press it twice", function()
        local world, server, sKeys = setup()
        local presses = 0
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I, OnPress = function() presses = presses + 1 end })
        local client = join(world, "alice")
        client:Press(client.env.KEY_I)
        client:Press(client.env.KEY_I)
        T.eq(presses, 1)
    end)

    T.test("two players are handled independently", function()
        local world, server, sKeys = setup()
        local who = {}
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I, OnPress = function(ply) who[#who + 1] = ply:Nick() end })
        local alice = join(world, "alice")
        local bob = join(world, "bob")
        bob:Press(bob.env.KEY_I)
        alice:Press(alice.env.KEY_I)
        T.eq(table.concat(who, ","), "bob,alice")
    end)

    T.test("code can trigger the server side of a key for a player, as a bot or a test would", function()
        local world, server, sKeys = setup()
        local presses, releases = 0, 0
        sKeys.Register("shop.open", {
            name = "Open shop",
            OnPress = function() presses = presses + 1 end,
            OnRelease = function() releases = releases + 1 end,
        })
        local alice = join(world, "alice")
        T.truthy(sKeys.Trigger(alice.localPlayer, "shop.open", true))
        T.falsy(sKeys.Trigger(alice.localPlayer, "shop.open", true), "already held")
        T.truthy(sKeys.Trigger(alice.localPlayer, "shop.open", false))
        T.falsy(sKeys.Trigger(alice.localPlayer, "shop.open", false), "not held")
        T.eq(presses, 1)
        T.eq(releases, 1)
        T.falsy(sKeys.Trigger(alice.localPlayer, "nothing.here", true))
        T.falsy(sKeys.Trigger(nil, "shop.open", true))
    end)

    T.test("triggering a key honours CanUse and keys without a server handler", function()
        local world, _, sKeys = setup()
        local allowed = false
        sKeys.Register("shop.open", { name = "Open shop", CanUse = function() return allowed end, OnPress = function() end })
        sKeys.Register("hud.toggle", { name = "Toggle HUD" })
        local alice = join(world, "alice")
        T.falsy(sKeys.Trigger(alice.localPlayer, "shop.open", true))
        allowed = true
        T.truthy(sKeys.Trigger(alice.localPlayer, "shop.open", true))
        T.falsy(sKeys.Trigger(alice.localPlayer, "hud.toggle", true))
    end)

    T.test("keys do nothing while something has suspended them, and work again after", function()
        local world, server, sKeys = setup()
        local presses = 0
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I, OnPress = function() presses = presses + 1 end })
        local client = join(world, "alice")
        local Keys = client.env.OGP.Keys
        Keys.Suspend("menu")
        Keys.Suspend("other")
        T.truthy(Keys.IsSuspended())
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        T.eq(presses, 0)
        Keys.Resume("menu")
        T.truthy(Keys.IsSuspended(), "the other one still holds them")
        Keys.Resume("other")
        T.falsy(Keys.IsSuspended())
        client:Press(client.env.KEY_I)
        T.eq(presses, 1)
    end)
end
