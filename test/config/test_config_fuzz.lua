-- The configuration files under absurd input: hostile files for real settings, absurd values given to settings, and a file that
-- is edited many times. A configuration must never load a value its setting does not allow, never raise, and never lose what a
-- person wrote in the file (comments, spacing, lines OGP does not know).

return function(T, Mock, root)
    local F = require("fuzz")
    local PATH = "fuzz/config.txt"

    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        server.dirs["fuzz"] = true
        return world, server, server.env
    end

    -- One setting of every kind, with limits.
    local function declare(env)
        local Config = env.OGP.Config.File("fuzz")
        Config.Add("count", 5, "A whole number", { category = "numbers", min = 1, max = 100, integer = true })
        Config.Add("ratio", 0.5, "A decimal", { category = "numbers", min = -10, max = 10, recommendedMax = 5 })
        Config.Add("loose", 3, "A number with no limit", { category = "numbers" })
        Config.Add("name", "hello", "A text", { category = "texts", maxLength = 50 })
        Config.Add("note", "free", "A text with no limit but the general one", { category = "texts" })
        Config.Add("open", true, "A switch")
        Config.Add("mode", "normal", "An enum", { category = "texts", enum = { "easy", "normal", "hard" } })
        Config.Add("level", 2, "An enum of numbers", { category = "texts", enum = { 1, 2, 3 } })
        Config.Add("menu", env.OGP.Key.F6, "A key", { type = "key", category = "keys" })
        return Config
    end

    local Toml_ -- the reader of the server of the test (set by each test)

    local function finite(n) return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge end

    -- Every setting holds a value its field allows.
    local function checkSettings(env, Config, label)
        T.truthy(finite(Config.count) and Config.count % 1 == 0 and Config.count >= 1 and Config.count <= 100, label .. ": count")
        T.truthy(finite(Config.ratio) and Config.ratio >= -10 and Config.ratio <= 10, label .. ": ratio")
        T.truthy(finite(Config.loose), label .. ": loose")
        T.truthy(type(Config.name) == "string" and #Config.name <= 50 and env.OGP.Toml.IsUtf8(Config.name), label .. ": name")
        T.truthy(type(Config.note) == "string" and #Config.note <= 4096 and env.OGP.Toml.IsUtf8(Config.note) and not string.find(Config.note, "\0", 1, true), label .. ": note")
        T.truthy(type(Config.open) == "boolean", label .. ": open")
        T.truthy(Config.mode == "easy" or Config.mode == "normal" or Config.mode == "hard", label .. ": mode")
        T.truthy(Config.level == 1 or Config.level == 2 or Config.level == 3, label .. ": level")
        T.truthy(env.OGP.Keys.IsValidCode(Config.menu), label .. ": menu")
    end

    -- The lines a person wrote are all still there, in the same order (new lines may be added between them).
    local function keepsLines(before, after)
        local want = {}
        for line in string.gmatch(string.gsub(before, "\r\n", "\n"), "([^\n]*)\n?") do want[#want + 1] = line end
        local got, at = {}, 1
        for line in string.gmatch(string.gsub(after, "\r\n", "\n"), "([^\n]*)\n?") do got[#got + 1] = line end
        for _, line in ipairs(want) do
            if line ~= "" then
                while got[at] ~= nil and got[at] ~= line do at = at + 1 end
                if got[at] == nil then return false, line end
                at = at + 1
            end
        end
        return true
    end

    local KEYS = { "count", "ratio", "loose", "name", "note", "open", "mode", "level", "menu", "unknown", "x" }
    local SECTIONS = { "numbers", "texts", "keys", "", "other", "numbers.deep" }

    -- A file for the settings above, made of everything a person or a program could put in one.
    local function hostileFile(r)
        local lines = {}
        for i = 1, r.range(1, 25) do
            local pick = r.int(8)
            if pick == 0 then lines[#lines + 1] = "[" .. r.pick(SECTIONS) .. "]"
            elseif pick == 1 then lines[#lines + 1] = r.pick(KEYS) .. " = " .. (function() local ok, t = pcall(function() return Toml_.FormatValue(F.randomValue(r, 0)) end) return ok and t or "1" end)()
            elseif pick == 2 then lines[#lines + 1] = r.pick(KEYS) .. " = " .. F.randomString(r):gsub("[\r\n]", " ")
            elseif pick == 3 then lines[#lines + 1] = r.pick(KEYS) .. " = " .. tostring(F.randomNumber(r))
            elseif pick == 4 then lines[#lines + 1] = "# " .. F.randomString(r):gsub("[\r\n]", " ")
            elseif pick == 5 then lines[#lines + 1] = F.randomBytes(r):gsub("[\r\n]", "")
            elseif pick == 6 then lines[#lines + 1] = r.pick(KEYS) .. " = " .. r.pick({ "inf", "-inf", "nan", "1e999", "0x", "\"\"", "[]", "[1,2]", "{}", "true", "\"nan\"", "99999999999999999999", "-0", "\"\\u0000\"" })
            else lines[#lines + 1] = "" end
        end
        return table.concat(lines, r.pick({ "\n", "\r\n" })) .. (r.chance(80) and "\n" or "")
    end

    T.test("fuzz: a hostile file never gives a setting a value it does not allow, never raises, and keeps every line", function()
        local r = F.newRandom(8675309)
        for case = 1, 160 do
            local world, server, env = setup()
            Toml_ = env.OGP.Toml
            local text = hostileFile(r)
            server:EditFile(PATH, text)
            local label = "case " .. case .. " " .. F.show(text)

            local ok, Config = pcall(declare, env)
            T.truthy(ok, label .. ": declaring raised " .. tostring(Config))
            if ok then
                checkSettings(env, Config, label)
                local ok2, err = pcall(function() world:Flush() Config.Reload() world:Flush() end)
                T.truthy(ok2, label .. ": raised " .. tostring(err))
                checkSettings(env, Config, label .. " after the file was written")
                local after = server.files[PATH]
                local kept, missing = keepsLines(text, after)
                T.truthy(kept, label .. ": a line of the file was lost: " .. F.show(missing) .. "\n--- after:\n" .. F.show(after))
                -- what was written reads back to the same values, and writing again changes nothing
                local snapshot = {}
                for _, s in ipairs(Config.List()) do snapshot[s.key] = Config[s.key] end
                local stamp = server.mtimes[PATH]
                Config.Reload()
                world:Flush()
                for key, value in pairs(snapshot) do T.truthy(F.same(Config[key], value), label .. ": '" .. key .. "' changed when the file was read again") end
                T.eq(server.mtimes[PATH], stamp, label .. ": the file was written again for nothing")
            end
        end
    end)

    T.test("fuzz: any value given to a setting is accepted exactly as it is, or refused with a message", function()
        local r = F.newRandom(1234567)
        local Fields
        do
            local _, _, env = setup()
            Fields = env.OGP.Config.Fields
        end
        local kinds = {
            { Fields.Define("n", 5, "", { min = 1, max = 100, integer = true }), "n" },
            { Fields.Define("f", 0.5, "", { min = -10, max = 10 }), "f" },
            { Fields.Define("u", 3, ""), "u" },
            { Fields.Define("t", "x", "", { maxLength = 50 }), "t" },
            { Fields.Define("t2", "x", ""), "t2" },
            { Fields.Define("b", true, ""), "b" },
            { Fields.Define("e", "a", "", { enum = { "a", "b" } }), "e" },
            { Fields.Define("e2", 1, "", { enum = { 1, 2 } }), "e2" },
        }
        local garbage = { function() end, {}, { 1 }, { a = 1 }, 0 / 0, math.huge, -math.huge, 1e308, -1e308, "", " ", "\0", "nan", "inf", "0x10", "1e999", "true", "false",
            string.rep("a", 5000), string.rep("é", 3000), "\255", "\237\160\128", "a\0b", true, false, 2 ^ 53, -(2 ^ 53), 1.5, -0.0 }
        for case = 1, 6000 do
            local entry = r.pick(kinds)
            local field = entry[1]
            local value = r.chance(40) and r.pick(garbage) or F.randomValue(r, 1)
            local ok, accepted, result = pcall(Fields.Normalize, field, value)
            T.truthy(ok, "case " .. case .. " raised: " .. tostring(accepted) .. " for " .. F.show(value))
            if ok and accepted then
                -- what it accepted is what it keeps, and it satisfies the field
                if field.type == "number" then
                    T.truthy(finite(result), "case " .. case .. ": a number that is not finite was accepted")
                    if field.integer then T.eq(result % 1, 0) end
                    if field.min then T.truthy(result >= field.min) end
                    if field.max then T.truthy(result <= field.max) end
                elseif field.type == "text" then
                    T.truthy(type(result) == "string" and #result <= 4096 and not string.find(result, "\0", 1, true) and Toml_ and Toml_.IsUtf8(result),
                        "case " .. case .. ": text that a setting must refuse was accepted: " .. F.show(value))
                end
            elseif ok then
                T.truthy(type(result) == "string" and result ~= "", "case " .. case .. ": a refusal comes with its message")
            end
            -- typed in the console, always text
            local text = type(value) == "string" and value or tostring(value)
            local ok3, a2 = pcall(Fields.FromText, field, text)
            T.truthy(ok3, "case " .. case .. ": FromText raised " .. tostring(a2) .. " for " .. F.show(text))
        end
    end)

    T.test("fuzz: any value that is accepted is written, and read back exactly, by another server", function()
        local r = F.newRandom(55555)
        for case = 1, 120 do
            local world, server, env = setup()
            Toml_ = env.OGP.Toml
            local Config = declare(env)
            world:Flush()
            local expected = {}
            for i = 1, 8 do
                local key = r.pick({ "count", "ratio", "loose", "name", "note", "open", "mode", "level" })
                local value
                if key == "count" then value = r.chance(80) and r.range(1, 100) or F.randomNumber(r)
                elseif key == "ratio" then value = r.chance(80) and (r.int(2000001) - 1000000) / 100000 or F.randomNumber(r)
                elseif key == "loose" then value = F.randomNumber(r)
                elseif key == "name" or key == "note" then value = F.randomString(r)
                elseif key == "open" then value = r.chance(50)
                elseif key == "mode" then value = r.pick({ "easy", "normal", "hard" })
                else value = r.range(1, 3) end
                local ok, why = Config.Set(key, value)
                if ok then expected[key] = Config[key] end
                if r.chance(30) then world:Flush() end
            end
            world:Flush()
            local text = server.files[PATH]

            -- another server starts with that file
            local world2 = Mock.NewWorld(root)
            local server2 = world2:NewServer()
            server2.files, server2.dirs, server2.mtimes = server.files, server.dirs, server.mtimes
            server2:Boot()
            local Config2 = declare(server2.env)
            for key, value in pairs(expected) do
                T.truthy(F.same(Config2[key], value), "case " .. case .. ": '" .. key .. "' came back as " .. F.show(Config2[key]) .. " instead of " .. F.show(value) .. "\n" .. F.show(text))
            end
            T.falsy(string.find(server2:Text(), "line %d+:"), "case " .. case .. ": the file written was read with a problem: " .. server2:Text():sub(1, 300))
        end
    end)

    T.test("fuzz: a file edited many times keeps every comment and note a person wrote", function()
        local r = F.newRandom(2718)
        local world, server, env = setup()
        Toml_ = env.OGP.Toml
        local Config = declare(env)
        world:Flush()
        local notes = {}
        local text = server.files[PATH]
        text = "# my own notes at the top\n# second line\n\n" .. text:gsub("count = 5", "count = 5   # keep this note") .. "\n# my last words\nzzz = \"mine\"  # unknown to OGP\n"
        server:EditFile(PATH, text)
        Config.Reload()
        local mine = { "# my own notes at the top", "# second line", "# keep this note", "# my last words", 'zzz = "mine"  # unknown to OGP' }
        for step = 1, 300 do
            local key = r.pick({ "count", "ratio", "loose", "name", "note", "open", "mode", "level" })
            local value
            if key == "count" then value = r.range(1, 100)
            elseif key == "ratio" then value = r.int(1000) / 100
            elseif key == "loose" then value = F.randomNumber(r)
            elseif key == "name" or key == "note" then value = F.randomString(r)
            elseif key == "open" then value = r.chance(50)
            elseif key == "mode" then value = r.pick({ "easy", "normal", "hard" })
            else value = r.range(1, 3) end
            Config.Set(key, value)
            world:Flush()
            local file = server.files[PATH]
            for _, line in ipairs(mine) do
                T.truthy(string.find(file, line, 1, true), "step " .. step .. ": '" .. line .. "' was lost after setting " .. key .. " to " .. F.show(value))
            end
            T.truthy(string.find(file, "count = " .. tostring(Config.count) .. "   # keep this note", 1, true), "step " .. step .. ": the note after a value moved")
            if step % 50 == 0 then
                local before = file
                Config.Reload()
                world:Flush()
                T.eq(server.files[PATH], before, "step " .. step .. ": reading the file again rewrote it")
            end
        end
    end)

    T.test("a file that is far too big is left alone, and the settings keep their defaults", function()
        local world, server, env = setup()
        local big = string.rep("# a line of nothing in particular\n", 40000) .. "count = 99\n"
        T.truthy(#big > 1048576)
        server:EditFile(PATH, big)
        local Config = declare(env)
        world:Flush()
        T.eq(Config.count, 5, "it was not read")
        T.eq(server.files[PATH], big, "it was not written over")
        T.contains(server:Text(), "too big to be a configuration file")
        Config.count = 7
        world:Flush()
        T.eq(server.files[PATH], big, "not even by a change in game")
        T.eq(Config.count, 7, "the change holds in memory")
        -- once the person has shortened it, it is used again
        server:EditFile(PATH, "[numbers]\ncount = 9\n")
        Config.Reload()
        T.eq(Config.count, 9)
    end)

    T.test("text that is not valid UTF-8, or that holds control characters, is refused where it is typed, and says why", function()
        local world, server, env = setup()
        local Config = declare(env)
        server:EditFile(PATH, '[texts]\nname = "caf\233"\nnote = "a\nb"\n')
        Config.Reload()
        T.eq(Config.name, "hello", "a Latin-1 e is not UTF-8")
        T.contains(server:Text(), "fuzz/config.txt line 2: text must be valid UTF-8")
        server:EditFile(PATH, 'open = "yes"\n[texts]\nname = "a\tb"\nnote = "\\u0000"\nlevel = 4\n[numbers]\ncount = "7"\nratio = inf\nloose = nan\n[keys]\nmenu = 9999\n')
        server:ClearOutput()
        Config.Reload()
        T.eq(Config.name, "a\tb", "a tab is fine")
        T.eq(Config.note, "free", "a NUL is not")
        T.eq(Config.open, true)
        T.eq(Config.count, 5, "a number written as text is not a number")
        T.eq(Config.ratio, 0.5, "inf is not a setting")
        T.eq(Config.loose, 3, "nan is not a setting")
        T.eq(Config.level, 2)
        T.eq(Config.menu, env.OGP.Key.F6)
        T.contains(server:Text(), "must not hold a NUL")
    end)
end
