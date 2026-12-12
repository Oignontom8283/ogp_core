return function(T, Mock, root)
    local PATH = "demo/config.txt"

    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env
    end

    -- The three settings most tests start from.
    local function declare(env)
        local Config = env.OGP.Config.File("demo")
        Config.Add("language", "en", "Language of the messages")
        Config.Add("limit", 5, "How many", { category = "spawning/props", min = 1, max = 100, recommendedMin = 3, recommendedMax = 20 })
        Config.Add("mode", "normal", "How hard", { category = "spawning", enum = { "easy", "normal", "hard" } })
        return Config
    end

    T.test("a new file is created with a comment for every setting, grouped by category", function()
        local world, server, env = setup()
        declare(env)
        T.falsy(server.files[PATH], "written on the next tick")
        world:Flush()
        T.eq(server.files[PATH], [[
# demo

# Language of the messages
# Default: "en"
language = "en"

[spawning.props]
# How many
# Default: 5   Allowed: 1 to 100   Recommended: 3 to 20
limit = 5

[spawning]
# How hard
# Default: normal   Allowed: easy, normal, hard
mode = normal
]])
        T.truthy(server.dirs["demo"])
    end)

    T.test("the generated file reads back without a single problem", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        server:ClearOutput()
        T.truthy(Config.Reload())
        T.eq(server:Text(), "")
    end)

    T.test("settings are read and written like variables", function()
        local world, _, env = setup()
        local Config = declare(env)
        T.eq(Config.language, "en")
        T.eq(Config.limit, 5)
        Config.limit = Config.limit + 3
        T.eq(Config.limit, 8)
        T.eq(Config.Get("limit"), 8)
        T.raises(function() return Config.nothing end, "has no setting 'nothing'")
        T.raises(function() Config.nothing = 1 end, "has no setting 'nothing'")
    end)

    T.test("a value is checked when assigned, and the setting keeps its value", function()
        local _, _, env = setup()
        local Config = declare(env)
        T.raises(function() Config.limit = 500 end, "must be at most 100")
        T.raises(function() Config.limit = "many" end, "expected a number")
        T.raises(function() Config.mode = "nightmare" end, "must be one of")
        T.eq(Config.limit, 5)
        local ok, err = Config.Set("limit", 0)
        T.falsy(ok)
        T.contains(err, "must be at least 1")
        T.truthy(Config.Set("mode", "HARD"))
        T.eq(Config.mode, "hard")
    end)

    T.test("a change in game rewrites only the value on its own line, keeping every comment", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        local text = server.files[PATH]:gsub("limit = 5", "limit = 5   # my own note")
        server:EditFile(PATH, "# my file\n" .. text)
        Config.Reload()

        Config.limit = 12
        T.contains(server.files[PATH], "limit = 5   # my own note", "the file follows on the next tick")
        world:Flush()
        local after = server.files[PATH]
        T.contains(after, "limit = 12   # my own note")
        T.contains(after, "# my file\n")
        T.contains(after, "# How many\n")
        T.contains(after, 'mode = normal')
    end)

    T.test("several changes in one tick make one write", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        local before = server.mtimes[PATH]
        Config.limit = 6
        Config.limit = 7
        Config.mode = "easy"
        world:Flush()
        T.eq(server.mtimes[PATH], before + 1)
        T.contains(server.files[PATH], "limit = 7")
        T.contains(server.files[PATH], 'mode = easy')
    end)

    T.test("listeners and the hook hear every change, from the game or from the file", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        local heard, hooked = {}, {}
        Config.OnChange("limit", function(new, old) heard[#heard + 1] = old .. ">" .. new end)
        env.hook.Add("OGP.ConfigChanged", "test", function(file, key, new, old) hooked[#hooked + 1] = file .. "." .. key .. ":" .. tostring(new) end)

        Config.limit = 9
        Config.limit = 9
        world:Flush()
        server:EditFile(PATH, (server.files[PATH]:gsub("limit = 9", "limit = 11")))
        Config.Reload()
        T.eq(table.concat(heard, ","), "5>9,9>11")
        T.eq(table.concat(hooked, ","), "demo.limit:9,demo.limit:11")
    end)

    T.test("a file that already has the settings is not touched", function()
        local world, server, env = setup()
        server.dirs["demo"], server.dirs["shop"] = true, true
        server:EditFile(PATH, '# mine\nlanguage = "fr"\n\n[spawning.props]\nlimit = 7  # hand written\n\n[spawning]\nmode = easy\n')
        local before = server.files[PATH]
        local Config = declare(env)
        T.eq(Config.language, "fr")
        T.eq(Config.limit, 7)
        T.eq(Config.mode, "easy")
        world:Flush()
        T.eq(server.files[PATH], "# demo\n\n" .. before, "the header is added on top, nothing else changes")
        T.eq(server.mtimes[PATH], 2)
        Config.Reload()
        world:Flush()
        T.eq(server.mtimes[PATH], 2, "and once it is there the file is left alone")
    end)

    T.test("a setting missing from an existing file is added in its table, the rest left alone", function()
        local world, server, env = setup()
        server.dirs["demo"], server.dirs["shop"] = true, true
        server:EditFile(PATH, '# mine\n[spawning.props]\nlimit = 7  # hand written\n\n[other]\nthing = 1\n')
        declare(env)
        world:Flush()
        T.eq(server.files[PATH], [[
# demo

# mine

# Language of the messages
# Default: "en"
language = "en"

[spawning.props]
limit = 7  # hand written

[other]
thing = 1

[spawning]
# How hard
# Default: normal   Allowed: easy, normal, hard
mode = normal
]])
    end)

    T.test("settings this addon does not know are kept in the file", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        server:EditFile(PATH, server.files[PATH] .. '\n[old.addon]\nremoved = "keep me"\n')
        Config.Reload()
        Config.limit = 6
        world:Flush()
        T.contains(server.files[PATH], '[old.addon]\nremoved = "keep me"')
    end)

    T.test("a change made by hand is picked up within a few seconds", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        server:Run("Think")
        server:EditFile(PATH, (server.files[PATH]:gsub("limit = 5", "limit = 15")))

        server:ClearOutput()
        world.time = world.time + 1
        server:Run("Think")
        T.eq(Config.limit, 5, "not yet: it only looks every few seconds")
        world.time = world.time + 6
        server:Run("Think")
        T.eq(Config.limit, 15)
        T.contains(server:Text(), "demo/config.txt changed on disk, reloading it")
        world:Flush()
        T.eq(server.mtimes[PATH], 2, "reloading does not rewrite the file")
    end)

    T.test("a bad value in the file is reported with its line and the setting keeps its value", function()
        local world, server, env = setup()
        server.dirs["demo"], server.dirs["shop"] = true, true
        server:EditFile(PATH, 'language = "fr"\n\n[spawning.props]\nlimit = 500\n\n[spawning]\nmode = "nightmare"\n')
        local Config = declare(env)
        T.eq(Config.language, "fr", "the good lines are used")
        T.eq(Config.limit, 5)
        T.eq(Config.mode, "normal")
        T.contains(server:Text(), "demo/config.txt line 4: 'limit' must be at most 100 (the value stays 5)")
        T.contains(server:Text(), "demo/config.txt line 7: 'mode' must be one of")
    end)

    T.test("a syntax mistake in the file is reported with its line", function()
        local world, server, env = setup()
        server.dirs["demo"], server.dirs["shop"] = true, true
        server:EditFile(PATH, 'language = "fr"\nthis is not valid\n')
        local Config = declare(env)
        T.eq(Config.language, "fr")
        T.contains(server:Text(), "demo/config.txt line 2: expected 'key = value'")
        T.falsy(Config.Reload())
    end)

    T.test("settings outside the recommended range are accepted with a warning", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        server:ClearOutput()
        Config.limit = 50
        T.eq(Config.limit, 50)
        T.contains(server:Text(), "demo: limit = 50 is above the recommended maximum of 20")
        server:ClearOutput()
        Config.limit = 10
        T.eq(server:Text(), "")
    end)

    T.test("a change in game and a hand edit at once: both survive", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        Config.limit = 33
        server:EditFile(PATH, (server.files[PATH]:gsub('mode = normal', 'mode = hard')))
        world:Flush()
        T.eq(Config.limit, 33)
        T.eq(Config.mode, "hard")
        T.contains(server.files[PATH], "limit = 33")
        T.contains(server.files[PATH], 'mode = hard')
    end)

    T.test("a deleted file is written again", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        Config.limit = 40
        world:Flush()
        server.files[PATH] = nil
        server.mtimes[PATH] = nil
        world.time = world.time + 6
        server:Run("Think")
        world:Flush()
        T.truthy(server.files[PATH])
        T.contains(server.files[PATH], "limit = 40")
    end)

    T.test("reset puts the default back", function()
        local world, server, env = setup()
        local Config = declare(env)
        Config.limit = 40
        T.truthy(Config.Reset("limit"))
        T.eq(Config.limit, 5)
    end)

    T.test("text, keys and numbers of every kind are written and read back", function()
        local world, server, env = setup()
        local Config = env.OGP.Config.File("kinds")
        Config.Add("greeting", 'Say "hi"', "A text")
        Config.Add("open", true, "A switch")
        Config.Add("menu", env.OGP.Key.F1, "A key", { type = "key", category = "keys" })
        Config.Add("ratio", 0.25, "A decimal", { max = 1 })
        world:Flush()
        T.contains(server.files["kinds/config.txt"], 'greeting = "Say \\"hi\\""')
        T.contains(server.files["kinds/config.txt"], 'menu = F1')

        Config.menu = env.KEY_PAD_5
        Config.open = false
        world:Flush()
        T.contains(server.files["kinds/config.txt"], 'menu = Pad5')
        T.contains(server.files["kinds/config.txt"], "open = false")

        server:EditFile("kinds/config.txt", (server.files["kinds/config.txt"]:gsub('menu = Pad5', 'menu = e')))
        Config.Reload()
        T.eq(Config.menu, env.KEY_E, "a key name in any case")
        server:EditFile("kinds/config.txt", (server.files["kinds/config.txt"]:gsub("menu = e", 'menu = "f2"')))
        Config.Reload()
        T.eq(Config.menu, env.KEY_F2, "with quotes too")
        T.eq(Config.open, false)
        T.eq(Config.greeting, 'Say "hi"')
    end)

    T.test("asking for the same file twice gives the same file", function()
        local _, _, env = setup()
        local first = env.OGP.Config.File("demo")
        first.Add("a", 1, "")
        T.eq(env.OGP.Config.File("demo"), first)
        T.eq(env.OGP.Config.Get("demo"), first)
        T.eq(env.OGP.Config.Get("nothing"), nil)
        T.eq(table.concat(env.OGP.Config.List(), ","), "demo,ogp_core,ogp_core/database,ogp_core/logs,ogp_core/moderation,ogp_core/rules,ogp_core/spam,ogp_core/tickets", "the core has its own files")
        T.eq(first.Path(), "demo/config.txt")
    end)

    T.test("declaring a setting again after a Lua refresh keeps its value", function()
        local world, server, env = setup()
        local Config = declare(env)
        Config.limit = 44
        world:Flush()
        declare(env)
        T.eq(env.OGP.Config.File("demo").limit, 44)
    end)

    T.test("names are validated", function()
        local _, _, env = setup()
        T.raises(function() env.OGP.Config.File("Bad Name") end, "invalid file name")
        local Config = env.OGP.Config.File("demo")
        T.raises(function() Config.Add("Bad", 1, "") end, "invalid setting name")
        T.raises(function() Config.OnChange("nothing", function() end) end, "has no setting")
        T.raises(function() declare(env).OnChange("limit", "no") end, "expects a function")
    end)

    T.test("windows line endings in a file are kept", function()
        local world, server, env = setup()
        server.dirs["demo"], server.dirs["shop"] = true, true
        server:EditFile(PATH, 'language = "fr"\r\n')
        local Config = declare(env)
        Config.language = "de"
        world:Flush()
        T.contains(server.files[PATH], 'language = "de"\r\n')
        T.falsy(string.find(server.files[PATH]:gsub("\r\n", ""), "\n", 1, true), "no bare line feed was added")
    end)

    -- Console ---------------------------------------------------------------------------------------

    T.test("the console lists the files and the settings", function()
        local world, server, env = setup()
        declare(env)
        server:Command("ogp_config", "list")
        T.contains(server:Text(), "demo")
        T.contains(server:Text(), "3 settings")
        server:ClearOutput()
        server:Command("ogp_config", "list", "demo")
        T.contains(server:Text(), "spawning.props.limit")
        T.contains(server:Text(), "How many")
        server:ClearOutput()
        server:Command("ogp_config", "list", "nothing")
        T.contains(server:Text(), "Unknown configuration file 'nothing'")
    end)

    T.test("the console shows one setting with its limits", function()
        local _, server, env = setup()
        declare(env)
        server:Command("ogp_config", "get", "demo", "limit")
        T.contains(server:Text(), "demo.limit = 5")
        T.contains(server:Text(), "min 1, max 100, recommended min 3, recommended max 20")
        server:ClearOutput()
        server:Command("ogp_config", "get", "demo", "mode")
        T.contains(server:Text(), "one of easy, normal, hard")
    end)

    T.test("the server console changes a setting and the file follows", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        server:Command("ogp_config", "set", "demo", "limit", "12")
        T.contains(server:Text(), "demo.limit is now 12.")
        T.eq(Config.limit, 12)
        world:Flush()
        T.contains(server.files[PATH], "limit = 12")
        server:ClearOutput()
        server:Command("ogp_config", "set", "demo", "limit", "500")
        T.contains(server:Text(), "demo.limit must be at most 100.")
        server:Command("ogp_config", "set", "demo", "limit", "lots")
        T.contains(server:Text(), "expected a number")
        server:Command("ogp_config", "set", "demo", "mode", "hard")
        T.eq(Config.mode, "hard")
        server:Command("ogp_config", "set", "demo", "nothing", "1")
        T.contains(server:Text(), "has no setting 'nothing'")
        server:Command("ogp_config", "set", "demo", "limit")
        T.contains(server:Text(), "Usage: ogp_config set")
    end)

    T.test("changing or reloading needs the permission ogp_core.config (the console and the owner of the game have it)", function()
        local world, server, env = setup()
        local Config = declare(env)
        local guest = world:NewClient("guest")
        guest:Boot()
        guest:Command("ogp_config", "set", "demo", "limit", "9")
        T.contains(guest:Text(), "You need the permission ogp_core.config")
        T.eq(Config.limit, 5)
        guest:Command("ogp_config", "reload")
        T.contains(guest:Text(), "You need the permission ogp_core.config")
        guest:Command("ogp_config", "get", "demo", "limit")
        T.contains(guest:Text(), "demo.limit = 5", "reading is open")

        local owner = world:NewClient("owner")
        owner:Boot()
        owner.localPlayer.host = true
        owner:Command("ogp_config", "set", "demo", "limit", "9")
        T.eq(Config.limit, 9)
        env.OGP.Permissions.Grant(guest.localPlayer, "ogp_core.config")
        guest:Command("ogp_config", "set", "demo", "limit", "7")
        T.eq(Config.limit, 7, "given the permission")
    end)

    T.test("the console reloads the files", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        server:EditFile(PATH, (server.files[PATH]:gsub("limit = 5", "limit = 21")))
        server:Command("ogp_config", "reload", "demo")
        T.contains(server:Text(), "demo reloaded.")
        T.eq(Config.limit, 21)
        server:Command("ogp_config", "reload", "nothing")
        T.contains(server:Text(), "Unknown configuration file")
    end)

    T.test("enums and keys are written without quotes, text with quotes", function()
        local world, server, env = setup()
        local Config = declare(env)
        world:Flush()
        local text = server.files[PATH]
        T.contains(text, 'language = "en"')
        T.contains(text, "mode = normal\n")
        Config.mode = "hard"
        world:Flush()
        T.contains(server.files[PATH], "mode = hard\n")
        T.falsy(string.find(server.files[PATH], 'mode = "', 1, true))
    end)

    T.test("quotes are optional when reading: enums, keys and text", function()
        local world, server, env = setup()
        server.dirs["demo"] = true
        server:EditFile(PATH, 'language = Bonjour tout le monde   # no quotes\n\n[spawning]\nmode = HARD\n')
        local Config = declare(env)
        T.eq(Config.language, "Bonjour tout le monde")
        T.eq(Config.mode, "hard", "an enum without quotes, in any case")
        server:EditFile(PATH, server.files[PATH]:gsub("mode = HARD", 'mode = "easy"'))
        Config.Reload()
        T.eq(Config.mode, "easy")
        local bad = server.files[PATH]:gsub('mode = "easy"', "mode = nightmare")
        server:EditFile(PATH, bad)
        server:ClearOutput()
        Config.Reload()
        T.contains(server:Text(), "must be one of easy, normal, hard")
        T.eq(Config.mode, "easy")
    end)

    T.test("a number written where text is expected is kept as text", function()
        local world, server, env = setup()
        server.dirs["demo"] = true
        server:EditFile(PATH, "language = 123\n")
        local Config = declare(env)
        T.eq(Config.language, "123")
    end)

    T.test("the file lives in the addon's own folder, named config.txt", function()
        local world, server, env = setup()
        local Config = env.OGP.Config.File("shop")
        Config.Add("a", 1, "")
        world:Flush()
        T.truthy(server.files["shop/config.txt"])
        T.eq(Config.Path(), "shop/config.txt")
        local other = env.OGP.Config.File("prices", { addon = "shop" })
        other.Add("b", 2, "")
        world:Flush()
        T.truthy(server.files["shop/prices.txt"])
        T.eq(env.OGP.Config.Get("shop/prices"), other)
        T.eq(table.concat(env.OGP.Config.List(), ","), "ogp_core,ogp_core/database,ogp_core/logs,ogp_core/moderation,ogp_core/rules,ogp_core/spam,ogp_core/tickets,shop,shop/prices")
    end)

    T.test("a file kept in the old ogp/config folder is moved to the addon's folder once, intact", function()
        local world, server, env = setup()
        server.dirs["ogp"], server.dirs["ogp/config"] = true, true
        server:EditFile("ogp/config/demo.txt", '# demo\n\n# mine\nlanguage = "fr"\n')
        local Config = declare(env)
        T.eq(Config.language, "fr")
        T.eq(server.files["ogp/config/demo.txt"], nil, "the old file is gone")
        T.contains(server.files[PATH], "# mine\nlanguage = \"fr\"")
        T.contains(server:Text(), "moved ogp/config/demo.txt to demo/config.txt")
        world:Flush()
        T.contains(server.files[PATH], "limit = 5")
    end)

    T.test("a file already in the addon's folder wins over an old one", function()
        local world, server, env = setup()
        server.dirs["ogp"], server.dirs["ogp/config"], server.dirs["demo"] = true, true, true
        server:EditFile("ogp/config/demo.txt", 'language = "old"\n')
        server:EditFile(PATH, 'language = "new"\n')
        T.eq(declare(env).language, "new")
        T.truthy(server.files["ogp/config/demo.txt"], "the old one is left alone")
    end)
end
