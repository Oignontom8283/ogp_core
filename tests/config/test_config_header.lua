return function(T, Mock, root)
    local PATH = "ogp/config/demo.txt"

    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env
    end

    T.test("the first line of a new file is the id of the addon, when it is not declared", function()
        local world, server, env = setup()
        env.OGP.Config.File("demo").Add("a", 1, "A")
        world:Flush()
        T.eq(server.files[PATH], "# demo\n\n# A\n# Default: 1\na = 1\n")
    end)

    T.test("a declared addon gives its id, its name and its description", function()
        local world, server, env = setup()
        env.OGP.Addon.Declare({ id = "demo", name = "Demo Shop", version = "1.0.0", description = "Sells things.\nSecond line." })
        env.OGP.Config.File("demo").Add("a", 1, "A")
        world:Flush()
        T.eq(server.files[PATH], "# demo - Demo Shop\n# Sells things.\n# Second line.\n\n# A\n# Default: 1\na = 1\n")
    end)

    T.test("the addon can write its own description, on several lines, instead", function()
        local world, server, env = setup()
        env.OGP.Addon.Declare({ id = "demo", name = "Demo Shop", version = "1.0.0", description = "Not used." })
        env.OGP.Config.File("demo", { description = "First line.\n\nAfter a blank line." }).Add("a", 1, "A")
        world:Flush()
        local top = server.files[PATH]:match("^(.-)\n\n# A")
        T.eq(top, "# demo - Demo Shop\n# First line.\n#\n# After a blank line.")
    end)

    T.test("a file can belong to an addon with another id", function()
        local world, server, env = setup()
        env.OGP.Addon.Declare({ id = "shop", name = "Shop", version = "1.0.0", description = "A shop." })
        env.OGP.Config.File("shop_prices", { addon = "shop" }).Add("a", 1, "A")
        world:Flush()
        T.eq(server.files["ogp/config/shop_prices.txt"]:match("^(.-)\n\n"), "# shop - Shop\n# A shop.")
    end)

    T.test("changing the description later rewrites the header and nothing else", function()
        local world, server, env = setup()
        local Config = env.OGP.Config.File("demo", { description = "One." })
        Config.Add("a", 1, "A")
        world:Flush()
        local before = server.files[PATH]
        local writes = server.mtimes[PATH]

        Config.SetDescription("Two.\nThree.")
        world:Flush()
        T.eq(server.files[PATH], (before:gsub("# One%.", "# Two.\n# Three.")))
        T.eq(server.mtimes[PATH], writes + 1)

        Config.SetDescription("Two.\nThree.")
        world:Flush()
        T.eq(server.mtimes[PATH], writes + 1, "the same text does not rewrite the file")

        Config.SetDescription(nil)
        world:Flush()
        T.eq(server.files[PATH]:match("^(.-)\n\n"), "# demo")
    end)

    T.test("a renamed addon updates its header instead of adding another", function()
        local world, server, env = setup()
        env.OGP.Addon.Declare({ id = "demo", name = "Old Name", version = "1.0.0" })
        local Config = env.OGP.Config.File("demo")
        Config.Add("a", 1, "A")
        world:Flush()
        T.eq(server.files[PATH]:match("^(.-)\n\n"), "# demo - Old Name")

        env.OGP.Addon.Declare({ id = "demo", name = "New Name", version = "1.1.0", description = "Now documented." })
        Config.SetDescription(nil)
        world:Flush()
        T.eq(server.files[PATH]:match("^(.-)\n\n"), "# demo - New Name\n# Now documented.")
        local _, count = server.files[PATH]:gsub("# demo", "")
        T.eq(count, 1)
    end)

    T.test("a comment someone wrote at the top is kept, under the header", function()
        local world, server, env = setup()
        server.dirs["ogp"], server.dirs["ogp/config"] = true, true
        server:EditFile(PATH, "# my own words\na = 5\n")
        local Config = env.OGP.Config.File("demo")
        Config.Add("a", 1, "A")
        world:Flush()
        T.eq(server.files[PATH], "# demo\n\n# my own words\na = 5\n")
        T.eq(Config.a, 5)
    end)

    T.test("the header follows the line endings of the file", function()
        local world, server, env = setup()
        server.dirs["ogp"], server.dirs["ogp/config"] = true, true
        server:EditFile(PATH, "a = 5\r\n")
        env.OGP.Config.File("demo").Add("a", 1, "A")
        world:Flush()
        T.eq(server.files[PATH], "# demo\r\n\r\na = 5\r\n")
    end)

    T.test("the header does not disturb the settings below it", function()
        local world, server, env = setup()
        local Config = env.OGP.Config.File("demo", { description = "Header." })
        Config.Add("a", 1, "A", { category = "one" })
        Config.Add("b", 2, "B", { category = "one/two" })
        world:Flush()
        Config.a = 10
        Config.b = 20
        world:Flush()
        T.truthy(Config.Reload())
        T.eq(Config.a, 10)
        T.eq(Config.b, 20)
        T.eq(server.files[PATH]:match("^(.-)\n\n"), "# demo\n# Header.")
    end)

    T.test("the options are validated", function()
        local _, _, env = setup()
        T.raises(function() env.OGP.Config.File("demo", { description = 5 }) end, "'description' must be text")
        T.raises(function() env.OGP.Config.File("demo", { addon = "Bad Id" }) end, "'addon' must be the id")
        T.raises(function() env.OGP.Config.File("demo").SetDescription(5) end, "expects text")
    end)

    T.test("the header of a file is written once, at the top, with the first start", function()
        local world, server, env = setup()
        env.OGP.Config.File("demo", { description = "Header." })
        world:Flush()
        T.eq(server.files[PATH], "# demo\n# Header.\n\n", "even a file without settings gets its header")
    end)
end
