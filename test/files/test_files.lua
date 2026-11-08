return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return server, server.env.OGP.Files, server.env
    end

    T.test("a written file is read back and its folders are created", function()
        local server, Files, env = setup()
        T.truthy(Files.WriteJSON("ogp/deep/er/data.json", { format = 1, value = 7 }))
        T.truthy(server.dirs["ogp"] and server.dirs["ogp/deep"] and server.dirs["ogp/deep/er"])
        T.eq(Files.ReadJSON("ogp/deep/er/data.json", 1).value, 7)
    end)

    T.test("a missing file reads as nil without any report", function()
        local server, Files = setup()
        T.eq(Files.ReadJSON("ogp/none.json", 1), nil)
        T.falsy(string.find(server:Text(), "damaged", 1, true))
    end)

    T.test("a file of another format is not used", function()
        local _, Files = setup()
        Files.WriteJSON("ogp/data.json", { format = 2, value = 1 })
        T.eq(Files.ReadJSON("ogp/data.json", 1), nil)
    end)

    T.test("a damaged file falls back to the previous good version", function()
        local server, Files = setup()
        Files.WriteJSON("ogp/data.json", { format = 1, value = 1 })
        Files.WriteJSON("ogp/data.json", { format = 1, value = 2 })
        server.files["ogp/data.json"] = "not json at all"
        T.eq(Files.ReadJSON("ogp/data.json", 1).value, 1)
        T.contains(server:Text(), "ogp/data.json is damaged, trying the backup")
    end)

    T.test("a damaged file is never copied over the backup", function()
        local server, Files = setup()
        Files.WriteJSON("ogp/data.json", { format = 1, value = 1 })
        Files.WriteJSON("ogp/data.json", { format = 1, value = 2 })
        server.files["ogp/data.json"] = "broken"
        Files.WriteJSON("ogp/data.json", { format = 1, value = 3 })
        T.eq(Files.ReadJSON("ogp/data.json", 1).value, 3)
        T.eq(server.env.util.JSONToTable(server.files["ogp/data_backup.json"]).value, 1)
    end)
end
