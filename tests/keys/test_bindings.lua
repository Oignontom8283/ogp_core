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

    local function counting(sKeys, id, default, counter)
        sKeys.Register(id, { name = id, default = default, OnPress = function() counter.n = counter.n + 1 end })
    end

    T.test("rebinding moves the action to the new button", function()
        local world, server, sKeys = setup()
        local presses = { n = 0 }
        counting(sKeys, "shop.open", server.env.KEY_I, presses)
        local client, cKeys = join(world, "alice")

        local ok = cKeys.Rebind("shop.open", client.env.KEY_O)
        T.truthy(ok)
        T.eq(cKeys.Get("shop.open").binding, client.env.KEY_O)
        T.eq(cKeys.Get("shop.open").default, client.env.KEY_I)

        client:Press(client.env.KEY_I)
        T.eq(presses.n, 0)
        client:Press(client.env.KEY_O)
        T.eq(presses.n, 1)
    end)

    T.test("a button used by another action is refused unless forced", function()
        local world, server, sKeys = setup()
        local presses = { n = 0 }
        counting(sKeys, "shop.open", server.env.KEY_I, presses)
        counting(sKeys, "bank.open", server.env.KEY_O, presses)
        local client, cKeys = join(world, "alice")

        local ok, others = cKeys.Rebind("bank.open", client.env.KEY_I)
        T.falsy(ok)
        T.eq(table.concat(others, ","), "shop.open")
        T.eq(cKeys.Get("bank.open").binding, client.env.KEY_O)

        ok = cKeys.Rebind("bank.open", client.env.KEY_I, true)
        T.truthy(ok)
        T.eq(table.concat(cKeys.GetConflicts()[client.env.KEY_I], ","), "bank.open,shop.open")
        client:Press(client.env.KEY_I)
        T.eq(presses.n, 2)
    end)

    T.test("unbind and reset", function()
        local world, server, sKeys = setup()
        local presses = { n = 0 }
        counting(sKeys, "shop.open", server.env.KEY_I, presses)
        local client, cKeys = join(world, "alice")

        cKeys.Unbind("shop.open")
        T.eq(cKeys.Get("shop.open").binding, 0)
        T.eq(cKeys.GetBindingName("shop.open"), "None")
        client:Press(client.env.KEY_I)
        T.eq(presses.n, 0)

        cKeys.Reset("shop.open")
        T.eq(cKeys.Get("shop.open").binding, client.env.KEY_I)
        client:Press(client.env.KEY_I)
        T.eq(presses.n, 1)
    end)

    T.test("rebind rejects unknown actions and invalid buttons", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop" })
        local client, cKeys = join(world, "alice")
        local ok, _, err = cKeys.Rebind("nothing.here", client.env.KEY_I)
        T.falsy(ok)
        T.contains(err, "unknown key")
        ok, _, err = cKeys.Rebind("shop.open", 9999)
        T.falsy(ok)
        T.contains(err, "invalid button")
    end)

    T.test("bindings are saved and restored in a later session", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local first, firstKeys = join(world, "alice")
        firstKeys.Rebind("shop.open", first.env.KEY_O)
        T.truthy(first.files["ogp/keys_127_0_0_1_27015.json"])

        local second = world:NewClient("alice-again")
        second.files = first.files
        second.dirs = first.dirs
        second:Boot()
        T.eq(second.env.OGP.Keys.Get("shop.open").binding, second.env.KEY_O)
    end)

    T.test("each server has its own saved bindings", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local client, cKeys = join(world, "alice")
        cKeys.Rebind("shop.open", client.env.KEY_O)

        local other = world:NewClient("bob")
        other.files, other.dirs = client.files, client.dirs
        other.ip = "10.0.0.2:27015"
        other:Boot()
        T.eq(other.env.OGP.Keys.Get("shop.open").binding, other.env.KEY_I)
    end)

    T.test("a damaged file falls back to the backup and is reported", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local first, firstKeys = join(world, "alice")
        firstKeys.Rebind("shop.open", first.env.KEY_O)
        firstKeys.Rebind("shop.open", first.env.KEY_G)
        local name = "ogp/keys_127_0_0_1_27015.json"
        T.truthy(first.files["ogp/keys_127_0_0_1_27015_backup.json"])
        first.files[name] = "{ this is not json"

        local second = world:NewClient("alice-again")
        second.files, second.dirs = first.files, first.dirs
        second:Boot()
        T.contains(second:Text(), "is damaged, trying the backup")
        T.eq(second.env.OGP.Keys.Get("shop.open").binding, second.env.KEY_O)
    end)

    T.test("invalid saved buttons are ignored and reported", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local client = world:NewClient("alice")
        client.dirs["ogp"] = true
        client.files["ogp/keys_127_0_0_1_27015.json"] = '{"format":1,"binds":{"shop.open":9999,"bank.open":"x"}}'
        client:Boot()
        T.contains(client:Text(), "ignored 2 invalid key binding(s)")
        T.eq(client.env.OGP.Keys.Get("shop.open").binding, client.env.KEY_I)
    end)

    T.test("a file from another format version is not used", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local client = world:NewClient("alice")
        client.dirs["ogp"] = true
        client.files["ogp/keys_127_0_0_1_27015.json"] = '{"format":99,"binds":{"shop.open":30}}'
        client:Boot()
        T.eq(client.env.OGP.Keys.Get("shop.open").binding, client.env.KEY_I)
    end)

    T.test("bindings of an absent addon are kept in the file", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local client = world:NewClient("alice")
        client.dirs["ogp"] = true
        client.files["ogp/keys_127_0_0_1_27015.json"] = '{"format":1,"binds":{"gone.action":30}}'
        client:Boot()
        client.env.OGP.Keys.Rebind("shop.open", client.env.KEY_O)
        T.contains(client.files["ogp/keys_127_0_0_1_27015.json"], "gone.action")
    end)

    T.test("console commands rebind, unbind, reset and list", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        sKeys.Register("bank.open", { name = "Open bank", default = server.env.KEY_O })
        local client, cKeys = join(world, "alice")

        client:Command("ogp_keys", "bind", "shop.open", "x")
        T.eq(cKeys.GetBindingName("shop.open"), "X")
        T.contains(client:Text(), "shop.open is now X.")

        client:ClearOutput()
        client:Command("ogp_keys", "bind", "bank.open", "x")
        T.contains(client:Text(), "already used by: shop.open")
        T.eq(cKeys.GetBindingName("bank.open"), "O")

        client:Command("ogp_keys", "bind", "bank.open", "x", "force")
        T.eq(cKeys.GetBindingName("bank.open"), "X")
        client:ClearOutput()
        client:Command("ogp_keys", "list")
        T.contains(client:Text(), "Conflict on X: bank.open, shop.open")

        client:Command("ogp_keys", "unbind", "bank.open")
        T.eq(cKeys.GetBindingName("bank.open"), "None")
        client:Command("ogp_keys", "reset", "bank.open")
        T.eq(cKeys.GetBindingName("bank.open"), "O")

        client:ClearOutput()
        client:Command("ogp_keys", "bind", "shop.open", "notakey")
        T.contains(client:Text(), "Unknown key 'notakey'")
        client:Command("ogp_keys", "bind")
        T.contains(client:Text(), "Usage: ogp_keys bind")
    end)

    T.test("the binding-changed hook fires", function()
        local world, server, sKeys = setup()
        sKeys.Register("shop.open", { name = "Open shop", default = server.env.KEY_I })
        local client, cKeys = join(world, "alice")
        local seen
        client.env.hook.Add("OGP.KeyBindingChanged", "test", function(id, code) seen = id .. ":" .. code end)
        cKeys.Rebind("shop.open", client.env.KEY_O)
        T.eq(seen, "shop.open:" .. client.env.KEY_O)
    end)
end
