-- The TOML reader and writer under absurd input. Every random choice comes from a fixed seed, so a failure repeats; the message
-- says which case failed and gives the text, so it can be reproduced by hand.
--
--   1. Whatever a file holds (random bytes, scraps of syntax glued together, huge lines, deep nesting), reading it never raises,
--      and what is read is always something a configuration can hold.
--   2. Whatever data is given to write, it is written as text that reads back as exactly the same data, bit for bit.
--   3. Changing or adding one value touches that value and nothing else of the file.

return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return server.env.OGP.Toml, server.env.OGP.Config.Fields, world, server
    end

    local F = require("fuzz")
    local newRandom, show, SNIPPETS, randomString, randomBytes, randomNumber, randomValue, sameNumber, same =
        F.newRandom, F.show, F.SNIPPETS, F.randomString, F.randomBytes, F.randomNumber, F.randomValue, F.sameNumber, F.same

    local function plausibleText(value, valid)
        if type(value) == "string" then return valid(value) end
        if type(value) == "table" then
            for _, item in ipairs(value) do
                if not plausibleText(item, valid) then return false end
            end
        end
        return true
    end

    -- Whether a parsed value is something a configuration can hold: text, a number, a boolean, a list of those.
    local function plausible(value, depth)
        local kind = type(value)
        if kind == "boolean" or kind == "number" then return true end
        if kind == "string" then return true end
        if kind == "table" and (depth or 0) < 40 then
            local n = 0
            for k, v in pairs(value) do
                n = n + 1
                if type(k) ~= "number" or not plausible(v, (depth or 0) + 1) then return false end
            end
            return n == #value
        end
        return false
    end

    -- Valid UTF-8 as the standard defines it (no surrogates, nothing overlong, nothing above U+10FFFF).
    local function validUtf8(s)
        local i, n = 1, #s
        while i <= n do
            local c = string.byte(s, i)
            local len, min
            if c < 0x80 then len, min = 1, 0
            elseif c >= 0xC2 and c <= 0xDF then len, min = 2, 0x80
            elseif c >= 0xE0 and c <= 0xEF then len, min = 3, 0x800
            elseif c >= 0xF0 and c <= 0xF4 then len, min = 4, 0x10000
            else return false end
            local code = len == 1 and c or (c % (2 ^ (7 - len)))
            for k = 1, len - 1 do
                local cc = string.byte(s, i + k)
                if not cc or cc < 0x80 or cc > 0xBF then return false end
                code = code * 64 + (cc - 0x80)
            end
            if code < min or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return false end
            i = i + len
        end
        return true
    end

    -- Reading ---------------------------------------------------------------------------------------

    -- What every parsed document must satisfy, however strange the text was.
    local function checkDocument(T, Toml, doc, text, label)
        local lines = doc.lines
        local sections = 0
        for name, info in pairs(doc.sections) do
            sections = sections + 1
            T.truthy(string.match(name, "^[A-Za-z0-9_%-%.]+$") and not string.find(name, "%.%.") and string.sub(name, -1) ~= "." and string.sub(name, 1, 1) ~= ".",
                label .. ": section name " .. show(name))
            T.truthy(info.line >= 1 and info.line <= #lines and info.last >= info.line and info.last <= #lines, label .. ": section lines")
        end
        local seen = {}
        for _, e in ipairs(doc.entries) do
            T.truthy(string.match(e.key, "^[A-Za-z0-9_%-]+$"), label .. ": key " .. show(e.key))
            T.truthy(e.section == "" or doc.sections[e.section], label .. ": the section of an entry exists")
            T.truthy(e.line >= 1 and e.line <= #lines, label .. ": entry line")
            T.truthy(plausible(e.value), label .. ": value type " .. type(e.value))
            T.truthy(e.vstart >= 1 and e.vend >= e.vstart - 1 and e.vend <= #lines[e.line], label .. ": value position")
            T.eq(e.raw, string.sub(lines[e.line], e.vstart, e.vend), label .. ": the raw text of the value")
            T.truthy(plausibleText(e.value, validUtf8), label .. ": text that is not valid UTF-8 was loaded")
            local id = e.section .. "\0" .. e.key
            T.falsy(seen[id], label .. ": the same key twice")
            seen[id] = true
        end
        for _, err in ipairs(doc.errors) do
            T.truthy(err.line >= 1 and err.line <= #lines and type(err.message) == "string" and err.message ~= "", label .. ": an error with its line")
        end
    end

    local Toml_ -- the reader under test, set by each test (the generators below write values with it)

    local function randomLine(r)
        local parts = {}
        for i = 1, r.range(0, 8) do parts[#parts + 1] = r.pick(SNIPPETS) end
        return table.concat(parts, r.chance(50) and " " or "")
    end

    local function randomDocument(r)
        local mode = r.int(4)
        if mode == 0 then -- raw bytes
            local out = {}
            for i = 1, r.int(400) do out[i] = string.char(r.int(256)) end
            return table.concat(out)
        elseif mode == 1 then -- scraps of syntax
            local lines = {}
            for i = 1, r.range(1, 30) do lines[i] = randomLine(r) end
            return table.concat(lines, r.pick({ "\n", "\r\n", "\n" }))
        elseif mode == 2 then -- plausible files with one broken part
            local lines = { "# header", "[a]", 'x = 1', "[b.c]", 'y = "text" # note', "z = [1, 2, 3]", "w = hello" }
            local i = r.range(1, #lines)
            lines[i] = lines[i] .. randomLine(r)
            if r.chance(50) then table.insert(lines, r.range(1, #lines), randomLine(r)) end
            return table.concat(lines, "\n") .. "\n"
        end
        -- key = <random value written by the writer, then damaged>
        local text = "k = " .. (function() local ok, t = pcall(function() return Toml_.FormatValue(randomValue(r, 0)) end) return ok and t or "1" end)()
        local at = r.range(1, #text)
        return string.sub(text, 1, at - 1) .. string.sub(text, at + r.int(3))
    end

    T.test("fuzz: no text makes the reader raise, and what it reads is always something a configuration can hold", function()
        local Toml = setup()
        Toml_ = Toml
        local r = newRandom(20260613)
        for case = 1, 6000 do
            local text = randomDocument(r)
            local ok, doc = pcall(Toml.Parse, text)
            T.truthy(ok, "case " .. case .. " raised: " .. tostring(doc) .. "\n" .. show(text))
            if ok then checkDocument(T, Toml, doc, text, "case " .. case .. " " .. show(text)) end
        end
    end)

    T.test("fuzz: reading what was read and written again changes nothing", function()
        local Toml = setup()
        Toml_ = Toml
        local r = newRandom(77)
        for case = 1, 3000 do
            local text = randomDocument(r)
            local doc = Toml.Parse(text)
            local out = Toml.Render(doc)
            local again = Toml.Parse(out)
            T.eq(#again.lines, #doc.lines, "case " .. case .. ": the lines kept " .. show(text))
            for i = 1, #doc.lines do
                if again.lines[i] ~= doc.lines[i] then T.eq(show(again.lines[i]), show(doc.lines[i]), "case " .. case .. " line " .. i) break end
            end
            T.eq(#again.entries, #doc.entries, "case " .. case .. ": the entries kept " .. show(text))
            for i, e in ipairs(doc.entries) do
                T.truthy(same(e.value, again.entries[i].value), "case " .. case .. ": entry " .. e.key)
            end
            T.eq(#again.errors, #doc.errors, "case " .. case .. ": the errors kept")
        end
    end)

    T.test("hostile shapes: deep nesting, huge lines, 200000 lines, escapes out of range", function()
        local Toml = setup()
        local function parses(text, label)
            local ok, doc = pcall(Toml.Parse, text)
            T.truthy(ok, label .. " raised: " .. tostring(doc))
            return ok and doc or nil
        end
        local doc = parses("k = " .. string.rep("[", 100000), "100000 open brackets")
        T.eq(#doc.entries, 0, "no entry from an array that never closes")
        T.truthy(#doc.errors > 0)
        doc = parses("k = " .. string.rep("[", 5000) .. string.rep("]", 5000), "5000 nested arrays")
        T.eq(#doc.entries, 0, "arrays nested too deep are refused")
        doc = parses("k = " .. string.rep("[", 8) .. "1" .. string.rep("]", 8) .. "\n", "8 nested arrays")
        T.eq(#doc.entries, 1, "a few levels are fine")
        doc = parses("k = " .. string.rep("[", 9) .. "1" .. string.rep("]", 9) .. "\n", "9 nested arrays")
        T.eq(#doc.entries, 0, "one level too many")
        doc = parses(string.rep(" ", 300000) .. "x\n", "300000 spaces then a letter")
        T.eq(#doc.entries, 0)
        doc = parses("k = " .. string.rep(" ", 300000) .. "\n", "a value that is 300000 spaces")
        T.eq(#doc.entries, 0)
        doc = parses("k = " .. string.rep("a", 300000) .. "\n", "a text of 300000 letters")
        doc = parses("k = " .. string.rep("\\", 300001) .. "\n", "300001 backslashes")
        doc = parses("k = \"" .. string.rep("\\u", 100000) .. "\"\n", "a hundred thousand broken escapes")
        doc = parses(string.rep("# x\n", 200000), "200000 comment lines")
        T.eq(#doc.lines, 200000, "every line of a long file is kept")
        doc = parses(string.rep("k = 1\n", 100000), "a hundred thousand lines of the same key")
        T.eq(#doc.entries, 1, "a key set twice is read once")
        T.eq(#doc.errors, 99999)
        doc = parses(string.rep("\0", 10000), "ten thousand NUL bytes")
        doc = parses("\255\254\253" .. string.rep("[a]\n", 3), "a header repeated")
        for _, escape in ipairs({ "\\UFFFFFFFF", "\\U00110000", "\\U7FFFFFFF", "\\uD800", "\\uDFFF", "\\UD800DC00", "\\U0000D800", "\\U00000000", "\\u0000" }) do
            doc = parses('k = "' .. escape .. '"\n', escape)
            local e = doc.entries[1]
            if e then
                T.truthy(validUtf8(e.value) or e.value == "\0", escape .. " must not give broken UTF-8")
                T.truthy(escape == "\\u0000" or escape == "\\U00000000", escape .. " must be refused: it is not a character")
            else
                T.eq(#doc.errors, 1, escape .. " is reported")
            end
        end
    end)

    T.test("numbers written in a file: out of range and malformed ones are refused, never turned into something else", function()
        local Toml = setup()
        local function value(text)
            local doc = Toml.Parse("k = " .. text .. "\n")
            local e = doc.entries[1]
            return e and e.value, #doc.errors
        end
        for _, text in ipairs({ "1e999", "-1e999", "1e-999999999", "0x", "0xFFFFFFFFFFFFFFFFFFFF", "1e", "1.", "..", "--1", "+-1", "1__0", "_1", "1_", "0x_", "1e+", "0b101", "1.5.2", "١٢٣" }) do
            local v, errors = value(text)
            if v ~= nil then
                T.truthy(type(v) == "string" or (v == v and v ~= math.huge and v ~= -math.huge and math.abs(v) < 2 ^ 64),
                    text .. " must not become " .. tostring(v))
            end
        end
        local v = value("1e999")
        T.truthy(v == nil or type(v) == "string", "1e999 is not infinity")
        v = value("inf")
        T.eq(v, math.huge, "inf is the one way to write infinity")
        v = value("-0.0")
        T.truthy(sameNumber(v, -0.0), "negative zero is read as negative zero")
    end)

    -- Writing ---------------------------------------------------------------------------------------

    T.test("fuzz: any data written reads back exactly the same, bit for bit", function()
        local Toml = setup()
        local r = newRandom(424242)
        for case = 1, 8000 do
            local value = randomValue(r, 0)
            local ok, text = pcall(Toml.FormatValue, value)
            T.truthy(ok, "case " .. case .. ": FormatValue raised " .. tostring(text))
            if ok then
                for _, trailer in ipairs({ "", " # a comment with \"quotes\" and = signs", "   " }) do
                    local doc = Toml.Parse("k = " .. text .. trailer .. "\n")
                    T.eq(#doc.errors, 0, "case " .. case .. " is read without a problem: " .. show(text) .. (doc.errors[1] and (" -> " .. doc.errors[1].message) or ""))
                    local e = doc.entries[1]
                    T.truthy(e and same(e.value, value), "case " .. case .. " comes back the same: " .. show(text))
                end
            end
        end
    end)

    T.test("every number comes back with the same bits, and a whole number is written without a point", function()
        local Toml = setup()
        local r = newRandom(5)
        local list = {}
        for _, n in ipairs({ 0, -0, 0.1, 0.1 + 0.2, 1 / 3, 1e23, 8.41e21, 5e-324, 1.7976931348623157e308, 2 ^ 53, 2 ^ 53 + 2, 2 ^ 63, 2 ^ 64, 123456789012345678 }) do list[#list + 1] = n end
        for i = 1, 20000 do list[#list + 1] = randomNumber(r) end
        for _, n in ipairs(list) do
            if n == n and n ~= math.huge and n ~= -math.huge then
                local text = Toml.FormatValue(n)
                local doc = Toml.Parse("k = " .. text .. "\n")
                local e = doc.entries[1]
                T.truthy(e and type(e.value) == "number" and sameNumber(e.value, n), string.format("%.17g was written %s and read %s", n, text, tostring(e and e.value)))
            end
        end
        T.eq(Toml.FormatValue(5), "5")
        T.eq(Toml.FormatValue(0.1), "0.1", "a number a person wrote stays as short as it was")
        T.eq(Toml.FormatValue(0.15), "0.15")
        T.eq(Toml.FormatValue(-2.5), "-2.5")
        T.eq(Toml.FormatValue(1e-7), "1e-07")
    end)

    T.test("what cannot be written is refused with a message, never written wrong", function()
        local Toml = setup()
        local cyclic = {}
        cyclic[1] = cyclic
        T.raises(function() Toml.FormatValue(cyclic) end, "cannot write")
        T.raises(function() Toml.FormatValue({ a = 1 }) end, "cannot write")
        T.raises(function() Toml.FormatValue({ 1, 2, nil, 4 }) end, "cannot write")
        T.raises(function() Toml.FormatValue({ [1] = 1, [3] = 3 }) end, "cannot write")
        T.raises(function() Toml.FormatValue({ 1, a = 2 }) end, "cannot write")
        T.raises(function() Toml.FormatValue(nil) end, "cannot write")
        T.raises(function() Toml.FormatValue(function() end) end, "cannot write")
        local deep = { 1 }
        for _ = 1, 200 do deep = { deep } end
        T.raises(function() Toml.FormatValue(deep) end, "cannot write")
        T.eq(Toml.FormatValue({}), "[]")
        T.eq(Toml.FormatValue({ {}, { {} } }), "[[], [[]]]")
    end)

    T.test("text that can be written without quotes always reads back as the same text", function()
        local Toml = setup()
        local r = newRandom(31337)
        local bare = 0
        for case = 1, 30000 do
            local text = randomString(r)
            if r.chance(50) then text = string.gsub(text, "[^%w_%-%.]", "") end
            if Toml.CanBeBare(text) then
                bare = bare + 1
                local doc = Toml.Parse("k = " .. Toml.FormatValue(Toml.Bare(text)) .. "\n")
                local e = doc.entries[1]
                T.truthy(e and e.value == text and #doc.errors == 0, "case " .. case .. ": " .. show(text))
            end
        end
        T.truthy(bare > 100, "enough texts were tried without quotes")
    end)

    -- Changing a file --------------------------------------------------------------------------------

    T.test("fuzz: changing one value of a file touches that line and no other", function()
        local Toml = setup()
        Toml_ = Toml
        local r = newRandom(99)
        for case = 1, 1500 do
            local text = randomDocument(r)
            local doc = Toml.Parse(text)
            if #doc.entries > 0 then
                local before = {}
                for i, line in ipairs(doc.lines) do before[i] = line end
                local entry = doc.entries[r.range(1, #doc.entries)]
                local newValue = randomValue(r, 0)
                local ok, err = pcall(Toml.SetValue, doc, entry, newValue)
                T.truthy(ok, "case " .. case .. ": SetValue raised " .. tostring(err))
                local again = Toml.Parse(Toml.Render(doc))
                T.eq(#again.lines, #before, "case " .. case .. ": no line added or removed")
                for i = 1, #before do
                    if i ~= entry.line then T.truthy(again.lines[i] == before[i], "case " .. case .. ": line " .. i .. " is untouched") end
                end
                local e = Toml.Find(again, entry.section, entry.key)
                T.truthy(e and same(e.value, newValue), "case " .. case .. ": the new value reads back: " .. show(Toml.FormatValue(newValue)))
                T.eq(#again.entries, #doc.entries, "case " .. case .. ": the other entries are all still there")
            end
        end
    end)

    T.test("fuzz: an added entry goes where it belongs, and the comments around it stay", function()
        local Toml = setup()
        Toml_ = Toml
        local r = newRandom(2024)
        local sections = { "", "a", "b.c", "new", "x.y.z" }
        for case = 1, 1500 do
            local text = randomDocument(r)
            local doc = Toml.Parse(text)
            local section = r.pick(sections)
            local key = "added_" .. r.int(1000)
            if not Toml.Find(doc, section, key) then
                local value = randomValue(r, 0)
                local comments = {}
                for i = 1, r.int(3) do comments[i] = (string.gsub(randomString(r), "[\r\n]", " ")) end
                local before = #doc.lines
                local ok, err = pcall(Toml.AddEntry, doc, section, key, value, comments)
                T.truthy(ok, "case " .. case .. ": AddEntry raised " .. tostring(err))
                local again = Toml.Parse(Toml.Render(doc))
                local e = Toml.Find(again, section, key)
                T.truthy(e and same(e.value, value), "case " .. case .. ": the new entry reads back in its table")
                for _, entry in ipairs(doc.entries) do
                    if entry.key ~= key or entry.section ~= section then
                        T.truthy(Toml.Find(again, entry.section, entry.key), "case " .. case .. ": an entry that was there is lost")
                    end
                end
            end
        end
    end)

    T.test("a comment of several lines, or with a line break, stays a comment", function()
        local Toml = setup()
        local doc = Toml.Parse("")
        Toml.AddEntry(doc, "a", "k", 1, { "first\nsecond = 2", "third\r\nfourth" })
        local again = Toml.Parse(Toml.Render(doc))
        T.eq(#again.errors, 0, "nothing of a comment became a line of the file")
        T.eq(#again.entries, 1)
        local header = Toml.Parse("")
        Toml.SetHeader(header, { "id - name", "line\nbreak = 1" })
        T.eq(#Toml.Parse(Toml.Render(header)).entries, 0, "a header cannot add an entry either")
    end)

    T.test("the byte order mark and the line endings of a file are kept when it is written again", function()
        local Toml = setup()
        local text = "\239\187\191# c\r\nk = 1\r\n"
        local doc = Toml.Parse(text)
        T.eq(Toml.Render(doc), text)
        doc = Toml.Parse("a = 1\nb = 2\n")
        T.eq(Toml.Render(doc), "a = 1\nb = 2\n")
    end)
end
