return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return server.env.OGP.Toml
    end

    T.test("a document is read: tables, keys, comments, the values of every kind", function()
        local Toml = setup()
        local doc = Toml.Parse([=[
# the shop
title = "Corner \"Shop\""

[shop]
tax = 0.15          # inline comment
max_items = 20
open = true
tags = ["food", 'raw \n', 3]
big = 1_000
hex = 0xFF
neg = -4

[shop.limits.per_day]
sales = 5
]=])
        T.eq(#doc.errors, 0)
        T.eq(Toml.Find(doc, "", "title").value, 'Corner "Shop"')
        T.eq(Toml.Find(doc, "shop", "tax").value, 0.15)
        T.eq(Toml.Find(doc, "shop", "max_items").value, 20)
        T.eq(Toml.Find(doc, "shop", "open").value, true)
        T.eq(table.concat(Toml.Find(doc, "shop", "tags").value, "|", 1, 2), "food|raw \\n")
        T.eq(Toml.Find(doc, "shop", "tags").value[3], 3)
        T.eq(Toml.Find(doc, "shop", "big").value, 1000)
        T.eq(Toml.Find(doc, "shop", "hex").value, 255)
        T.eq(Toml.Find(doc, "shop", "neg").value, -4)
        T.eq(Toml.Find(doc, "shop.limits.per_day", "sales").value, 5)
        T.truthy(doc.sections["shop.limits.per_day"])
    end)

    T.test("string escapes and unicode", function()
        local Toml = setup()
        local doc = Toml.Parse('a = "tab\\there"\nb = "caf\\u00E9"\nc = "line\\nbreak"\nd = \'no \\ escape\'')
        T.eq(#doc.errors, 0)
        T.eq(Toml.Find(doc, "", "a").value, "tab\there")
        T.eq(Toml.Find(doc, "", "b").value, "caf\195\169")
        T.eq(Toml.Find(doc, "", "c").value, "line\nbreak")
        T.eq(Toml.Find(doc, "", "d").value, "no \\ escape")
    end)

    T.test("special numbers", function()
        local Toml = setup()
        local doc = Toml.Parse("a = inf\nb = -inf\nc = nan\nd = 1e3\ne = 2.5E-1")
        T.eq(#doc.errors, 0)
        T.eq(Toml.Find(doc, "", "a").value, math.huge)
        T.eq(Toml.Find(doc, "", "b").value, -math.huge)
        local nan = Toml.Find(doc, "", "c").value
        T.truthy(nan ~= nan)
        T.eq(Toml.Find(doc, "", "d").value, 1000)
        T.eq(Toml.Find(doc, "", "e").value, 0.25)
    end)

    T.test("windows line endings and a byte order mark are accepted and kept", function()
        local Toml = setup()
        local doc = Toml.Parse("\239\187\191[a]\r\nx = 1\r\n")
        T.eq(#doc.errors, 0)
        T.eq(Toml.Find(doc, "a", "x").value, 1)
        T.eq(Toml.Render(doc), "\239\187\191[a]\r\nx = 1\r\n")
    end)

    T.test("mistakes are reported with the line number, and the other lines are still read", function()
        local Toml = setup()
        local doc = Toml.Parse("ok = 1\nbad line\nname = \"open\n[shop\nfine = 2\n")
        local messages = {}
        for _, e in ipairs(doc.errors) do messages[e.line] = e.message end
        T.contains(messages[2], "expected 'key = value'")
        T.contains(messages[3], "unterminated string")
        T.contains(messages[4], "invalid table header")
        T.eq(Toml.Find(doc, "", "ok").value, 1)
        T.eq(Toml.Find(doc, "", "fine").value, 2)
    end)

    T.test("what is not supported says so", function()
        local Toml = setup()
        local function errorOf(text)
            local doc = Toml.Parse(text)
            return doc.errors[1] and doc.errors[1].message or "no error"
        end
        T.contains(errorOf('a = """multi"""'), "multi-line strings")
        T.contains(errorOf("a = {x = 1}"), "inline tables")
        T.contains(errorOf("a = [1,\n2]"), "multi-line arrays")
        T.contains(errorOf("[[items]]"), "arrays of tables")
        T.contains(errorOf("a.b = 1"), "invalid key")
        T.contains(errorOf('"a" = 1'), "invalid key")
    end)

    T.test("a key set twice, a table defined twice and trailing text are errors", function()
        local Toml = setup()
        T.contains(Toml.Parse("a = 1\na = 2").errors[1].message, "set twice")
        T.contains(Toml.Parse("[t]\n[t]").errors[1].message, "defined twice")
        T.contains(Toml.Parse("a = 1 2").errors[1].message, "unexpected text")
        T.eq(#Toml.Parse("[t]\na = 1\n[u]\na = 2").errors, 0, "the same key in two tables is fine")
    end)

    T.test("values are written the way a person would", function()
        local Toml = setup()
        T.eq(Toml.FormatValue(5), "5")
        T.eq(Toml.FormatValue(0.15), "0.15")
        T.eq(Toml.FormatValue(-2.5), "-2.5")
        T.eq(Toml.FormatValue(true), "true")
        T.eq(Toml.FormatValue('say "hi"\n'), '"say \\"hi\\"\\n"')
        T.eq(Toml.FormatValue({ 1, "a", false }), '[1, "a", false]')
        T.eq(Toml.FormatValue(math.huge), "inf")
        T.raises(function() Toml.FormatValue(function() end) end, "cannot write")
    end)

    T.test("written values read back the same", function()
        local Toml = setup()
        local values = { 0.1 + 0.2, 123456789, "a \"quoted\" \\ text\ttab", true, { 1, 2, 3 }, 1e-7, "caf\195\169" }
        for i, v in ipairs(values) do
            local doc = Toml.Parse("k = " .. Toml.FormatValue(v))
            T.eq(#doc.errors, 0, "value " .. i)
            local back = Toml.Find(doc, "", "k").value
            if type(v) == "table" then T.eq(table.concat(back, ","), table.concat(v, ","))
            elseif type(v) == "number" then T.truthy(math.abs(back - v) < 1e-12, "number " .. i)
            else T.eq(back, v) end
        end
    end)

    T.test("changing a value keeps the comment after it and every other line", function()
        local Toml = setup()
        local text = "# header\n[shop]\n# the tax\ntax = 0.15   # keep me\nmax = 20\n"
        local doc = Toml.Parse(text)
        Toml.SetValue(doc, Toml.Find(doc, "shop", "tax"), 0.5)
        T.eq(Toml.Render(doc), "# header\n[shop]\n# the tax\ntax = 0.5   # keep me\nmax = 20\n")
        Toml.SetValue(doc, Toml.Find(doc, "shop", "tax"), "a much longer value")
        T.eq(Toml.Render(doc), '# header\n[shop]\n# the tax\ntax = "a much longer value"   # keep me\nmax = 20\n')
        Toml.SetValue(doc, Toml.Find(doc, "shop", "max"), 3)
        T.contains(Toml.Render(doc), "max = 3\n")
    end)

    T.test("a new entry goes at the end of its table, with its comments", function()
        local Toml = setup()
        local doc = Toml.Parse("[shop]\ntax = 1\n\n[bank]\nrate = 2\n")
        Toml.AddEntry(doc, "shop", "limit", 5, { "How many", "Default: 5" })
        T.eq(Toml.Render(doc), "[shop]\ntax = 1\n\n# How many\n# Default: 5\nlimit = 5\n\n[bank]\nrate = 2\n")
        Toml.SetValue(doc, Toml.Find(doc, "shop", "limit"), 6)
        Toml.SetValue(doc, Toml.Find(doc, "bank", "rate"), 9)
        T.contains(Toml.Render(doc), "limit = 6\n")
        T.contains(Toml.Render(doc), "rate = 9\n")
    end)

    T.test("a new table is added at the end, and an entry outside any table goes before the first table", function()
        local Toml = setup()
        local doc = Toml.Parse("[shop]\ntax = 1\n")
        Toml.AddEntry(doc, "spawning.props", "limit", 5, { "How many" })
        Toml.AddEntry(doc, "", "language", "en", { "Language" })
        T.eq(Toml.Render(doc), '# Language\nlanguage = "en"\n\n[shop]\ntax = 1\n\n[spawning.props]\n# How many\nlimit = 5\n')
        local again = Toml.Parse(Toml.Render(doc))
        T.eq(#again.errors, 0)
        T.eq(Toml.Find(again, "spawning.props", "limit").value, 5)
        T.eq(Toml.Find(again, "", "language").value, "en")
    end)

    T.test("an empty document is built from nothing", function()
        local Toml = setup()
        local doc = Toml.Parse("")
        Toml.AddEntry(doc, "a.b", "x", 1, { "first" })
        Toml.AddEntry(doc, "a.b", "y", 2)
        Toml.AddEntry(doc, "c", "z", 3)
        local text = Toml.Render(doc)
        T.eq(text, "[a.b]\n# first\nx = 1\n\ny = 2\n\n[c]\nz = 3\n")
        T.eq(#Toml.Parse(text).errors, 0)
    end)

    T.test("text without quotes is read as text, up to a comment or the end of the line", function()
        local Toml = setup()
        local doc = Toml.Parse("a = hard\nb = Hello big world   # note\nc = 12abc\nd = 1979-05-27\ne = F6")
        T.eq(#doc.errors, 0)
        T.eq(Toml.Find(doc, "", "a").value, "hard")
        T.eq(Toml.Find(doc, "", "b").value, "Hello big world")
        T.eq(Toml.Find(doc, "", "c").value, "12abc")
        T.eq(Toml.Find(doc, "", "d").value, "1979-05-27")
        T.truthy(Toml.Find(doc, "", "a").bare)
        T.falsy(Toml.Find(doc, "", "a").value == nil)
        T.eq(Toml.Find(doc, "", "b").raw, "Hello big world")
        local quoted = Toml.Parse('q = "hard"')
        T.falsy(Toml.Find(quoted, "", "q").bare)
        T.eq(#Toml.Parse('x = "open').errors, 1, "an opened quote is still a mistake")
    end)

    T.test("a value can be written without quotes, and only when it reads back the same", function()
        local Toml = setup()
        T.eq(Toml.FormatValue(Toml.Bare("hard")), "hard")
        for _, ok in ipairs({ "hard", "npc_citizen", "Pad5", "a-b", "x.y" }) do T.truthy(Toml.CanBeBare(ok), ok) end
        for _, no in ipairs({ "", "true", "12", "-3", "0xFF", "inf", "two # three", 'say "x"', " pad", "[a]", "a\nb" }) do T.falsy(Toml.CanBeBare(no), no) end
        local doc = Toml.Parse("m = easy")
        Toml.SetValue(doc, Toml.Find(doc, "", "m"), Toml.Bare("hard"))
        T.eq(Toml.Render(doc), "m = hard\n")
    end)
end
