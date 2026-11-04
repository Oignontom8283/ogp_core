-- A reader and editor for the part of TOML that configuration files need.
--
-- Supported: [tables] and [dotted.tables], key = value, # comments, strings ("..." with escapes and '...'),
-- numbers (integers, floats, hex, inf, nan), true / false, and one-line arrays of those.
-- Not supported, and reported with the line number: multi-line strings and arrays, inline tables,
-- dotted or quoted keys, arrays of tables and dates.
--
-- A parsed document keeps every line as it was, so a value can be changed in place and the comments,
-- the spacing and everything OGP does not know about are kept.

OGP.Toml = OGP.Toml or {}
local Toml = OGP.Toml

local BARE_KEY = "^[A-Za-z0-9_%-]+$"

-- UTF-8 -----------------------------------------------------------------------------------------

local function utf8char(code)
    if code < 0x80 then return string.char(code) end
    if code < 0x800 then return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40) end
    if code < 0x10000 then
        return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
    end
    return string.char(0xF0 + math.floor(code / 0x40000), 0x80 + math.floor(code / 0x1000) % 0x40,
        0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
end

-- Values -----------------------------------------------------------------------------------------

-- A value written as it is, without quotes: Toml.FormatValue(Toml.Bare("hard")) --> hard
local BareMT = {}
function Toml.Bare(text) return setmetatable({ text = text }, BareMT) end

-- Can this text be written without quotes and read back as the same text? Not if it looks like a number, true or
-- false, starts with a quote or a bracket, holds a comment mark, or has spaces at its ends.
function Toml.CanBeBare(text)
    if type(text) ~= "string" or text == "" or string.find(text, "[#\"'%c]") then return false end
    if string.match(text, "^%s") or string.match(text, "%s$") or string.match(text, "^[%[{]") then return false end
    if text == "true" or text == "false" or text == "inf" or text == "nan" or string.match(text, "^[%+%-]?inf$") then return false end
    return not string.match(text, "^[%+%-]?[%.%d]") and not string.match(text, "^0x")
end

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }

-- Reads a value starting at `i`. Returns value, index just after it; or nil and a message.
local parseValue

local function parseString(s, i)
    if string.sub(s, i, i + 2) == '"""' then return nil, "multi-line strings are not supported" end
    local out, j = {}, i + 1
    while true do
        local c = string.sub(s, j, j)
        if c == "" then return nil, "unterminated string" end
        if c == '"' then return table.concat(out), j + 1 end
        if c == "\\" then
            local e = string.sub(s, j + 1, j + 1)
            if ESCAPES[e] then
                out[#out + 1] = ESCAPES[e]
                j = j + 2
            elseif e == "u" or e == "U" then
                local width = e == "u" and 4 or 8
                local hex = string.sub(s, j + 2, j + 1 + width)
                if #hex ~= width or not string.match(hex, "^%x+$") then return nil, "invalid unicode escape" end
                out[#out + 1] = utf8char(tonumber(hex, 16))
                j = j + 2 + width
            else
                return nil, "unknown escape '\\" .. e .. "'"
            end
        else
            out[#out + 1] = c
            j = j + 1
        end
    end
end

local function parseArray(s, i)
    local items, j = {}, i + 1
    while true do
        j = string.find(s, "%S", j) or #s + 1
        local c = string.sub(s, j, j)
        if c == "" then return nil, "multi-line arrays are not supported (close the ']' on the same line)" end
        if c == "]" then return items, j + 1 end

        local value, nextIndex = parseValue(s, j)
        if value == nil and nextIndex then return nil, nextIndex end
        items[#items + 1] = value
        j = string.find(s, "%S", nextIndex) or #s + 1
        c = string.sub(s, j, j)
        if c == "," then
            j = j + 1
        elseif c ~= "]" then
            return nil, c == "" and "multi-line arrays are not supported (close the ']' on the same line)" or "expected ',' or ']' in the array"
        end
    end
end

function parseValue(s, i)
    local c = string.sub(s, i, i)
    if c == '"' then return parseString(s, i) end
    if c == "'" then
        if string.sub(s, i, i + 2) == "'''" then return nil, "multi-line strings are not supported" end
        local close = string.find(s, "'", i + 1, true)
        if not close then return nil, "unterminated string" end
        return string.sub(s, i + 1, close - 1), close + 1
    end
    if c == "[" then return parseArray(s, i) end
    if c == "{" then return nil, "inline tables are not supported" end

    local token = string.match(s, "^[%w%.%+%-_:]+", i)
    if not token then return nil, "expected a value" end
    local after = i + #token

    if token == "true" then return true, after end
    if token == "false" then return false, after end
    if token == "inf" or token == "+inf" then return math.huge, after end
    if token == "-inf" then return -math.huge, after end
    if token == "nan" or token == "+nan" or token == "-nan" then return 0 / 0, after end
    if string.match(token, "^%d%d%d%d%-%d%d%-%d%d") or string.match(token, "^%d%d:%d%d") then
        return nil, "dates and times are not supported"
    end

    local clean = string.gsub(token, "_", "")
    local number
    if string.match(clean, "^0x%x+$") then number = tonumber(string.sub(clean, 3), 16)
    elseif string.match(clean, "^[%+%-]?%d+%.?%d*[eE]?[%+%-]?%d*$") or string.match(clean, "^[%+%-]?%.%d+$") then number = tonumber(clean) end
    if number == nil then return nil, "invalid value '" .. token .. "'" end
    return number, after
end

local function escapeString(s)
    return (string.gsub(s, '[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == "\\" then return "\\\\"
        elseif c == "\n" then return "\\n" elseif c == "\t" then return "\\t" elseif c == "\r" then return "\\r" end
        return string.format("\\u%04X", string.byte(c))
    end))
end

-- Writes a value the way a person would: 5, 0.15, true, "text", [1, 2].
function Toml.FormatValue(value)
    if getmetatable(value) == BareMT then return value.text end
    local kind = type(value)
    if kind == "string" then return '"' .. escapeString(value) .. '"' end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then
        if value ~= value then return "nan" end
        if value == math.huge then return "inf" end
        if value == -math.huge then return "-inf" end
        if value % 1 == 0 and math.abs(value) < 2 ^ 53 then return string.format("%d", value) end
        return string.format("%.15g", value)
    end
    if kind == "table" then
        local parts = {}
        for _, item in ipairs(value) do parts[#parts + 1] = Toml.FormatValue(item) end
        return "[" .. table.concat(parts, ", ") .. "]"
    end
    error("cannot write a " .. kind .. " in a configuration file", 2)
end

-- Documents ------------------------------------------------------------------------------------------

-- Reads text into a document:
--   doc.entries   { { section, key, value, line, vstart, vend }, ... } in file order
--   doc.sections  { [name] = { line, last } }   line of the header, last line that belongs to the section
--   doc.errors    { { line, message }, ... }    lines that could not be read (they are skipped)
--   doc.lines     the lines, unchanged
function Toml.Parse(text)
    text = text or ""
    if string.sub(text, 1, 3) == "\239\187\191" then text = string.sub(text, 4) end
    local newline = string.find(text, "\r\n", 1, true) and "\r\n" or "\n"
    local lines = {}
    for line in string.gmatch(string.gsub(text, "\r\n", "\n") .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    if lines[#lines] == "" then lines[#lines] = nil end

    local doc = { lines = lines, newline = newline, entries = {}, sections = {}, errors = {} }
    local section, seen = "", {}

    local function fail(n, message) doc.errors[#doc.errors + 1] = { line = n, message = message } end

    for n, line in ipairs(lines) do
        local trimmed = string.match(line, "^%s*(.-)%s*$")
        if trimmed ~= "" and string.sub(trimmed, 1, 1) ~= "#" then
            if string.sub(trimmed, 1, 2) == "[[" then
                fail(n, "arrays of tables are not supported")
            elseif string.sub(trimmed, 1, 1) == "[" then
                local name, rest = string.match(trimmed, "^%[%s*([^%]]-)%s*%]%s*(.*)$")
                local valid = name ~= nil and (rest == "" or string.sub(rest, 1, 1) == "#")
                if valid then
                    for part in string.gmatch(name .. ".", "([^.]*)%.") do
                        if not string.match(part, BARE_KEY) then valid = false end
                    end
                end
                if not valid then
                    fail(n, "invalid table header")
                elseif doc.sections[name] then
                    fail(n, "table '" .. name .. "' is defined twice")
                else
                    section = name
                    doc.sections[name] = { line = n, last = n }
                    seen[name] = {}
                end
            else
                local key, valueStart = string.match(line, "^%s*([^=%s]+)%s*=%s*()")
                if not key then
                    fail(n, "expected 'key = value'")
                elseif not string.match(key, BARE_KEY) then
                    fail(n, "invalid key '" .. key .. "' (letters, digits, _ and - only; dotted and quoted keys are not supported)")
                else
                    seen[section] = seen[section] or {}
                    local value, after = parseValue(line, valueStart)
                    local bare = false
                    if value == nil then
                        -- Not a number, a boolean, a quoted text or an array: text without quotes, up to a comment or the end.
                        local first = string.sub(line, valueStart, valueStart)
                        if first ~= "" and not string.find(first, "[\"'%[{#]") then
                            local text = string.match(string.sub(line, valueStart), "^(.-)%s*#") or string.match(string.sub(line, valueStart), "^(.-)%s*$")
                            if text and text ~= "" then
                                value, after, bare = text, valueStart + #text, true
                            end
                        end
                    end
                    if value == nil and after then
                        fail(n, after)
                    elseif value == nil then
                        fail(n, "expected a value")
                    else
                        local rest = string.match(line, "^%s*(.-)%s*$", after) or ""
                        if rest ~= "" and string.sub(rest, 1, 1) ~= "#" then
                            fail(n, "unexpected text after the value")
                        elseif seen[section][key] then
                            fail(n, "'" .. key .. "' is set twice")
                        else
                            seen[section][key] = true
                            doc.entries[#doc.entries + 1] = {
                                section = section, key = key, value = value, line = n, vstart = valueStart, vend = after - 1,
                                raw = string.sub(line, valueStart, after - 1), bare = bare,
                            }
                            if doc.sections[section] then doc.sections[section].last = n end
                        end
                    end
                end
            end
        end
    end
    return doc
end

-- The entry for a key in a section ("" is the part before any table), or nil.
function Toml.Find(doc, section, key)
    for _, entry in ipairs(doc.entries) do
        if entry.section == section and entry.key == key then return entry end
    end
end

local function shiftLines(doc, from, count)
    for _, entry in ipairs(doc.entries) do
        if entry.line >= from then entry.line = entry.line + count end
    end
    for _, info in pairs(doc.sections) do
        if info.line >= from then info.line = info.line + count end
        if info.last >= from then info.last = info.last + count end
    end
end

-- Replaces the value of an entry on its own line; whatever follows it (a comment) stays.
function Toml.SetValue(doc, entry, value)
    local text = Toml.FormatValue(value)
    local line = doc.lines[entry.line]
    doc.lines[entry.line] = string.sub(line, 1, entry.vstart - 1) .. text .. string.sub(line, entry.vend + 1)
    entry.vend = entry.vstart + #text - 1
    entry.value = value
end

-- Adds an entry with the comment lines above it, in its table: after the table's last entry, or in a new
-- table at the end. Entries outside any table go before the first table.
function Toml.AddEntry(doc, section, key, value, comments)
    local lines = doc.lines
    local entryLines = {}
    for _, comment in ipairs(comments or {}) do entryLines[#entryLines + 1] = "# " .. comment end
    entryLines[#entryLines + 1] = key .. " = " .. Toml.FormatValue(value)

    local info = doc.sections[section]
    local at, block, headerOffset = nil, {}, nil

    if section == "" then
        local first
        for _, s in pairs(doc.sections) do
            if not first or s.line < first then first = s.line end
        end
        at = first or (#lines + 1)
        if at > 1 and lines[at - 1] ~= "" then block[#block + 1] = "" end
    elseif info then
        at = info.last + 1
        block[#block + 1] = ""
    else
        at = #lines + 1
        if #lines > 0 and lines[#lines] ~= "" then block[#block + 1] = "" end
        block[#block + 1] = "[" .. section .. "]"
        headerOffset = #block
    end

    for _, text in ipairs(entryLines) do block[#block + 1] = text end
    local keyOffset = #block
    if section == "" and doc.sections and next(doc.sections) ~= nil then block[#block + 1] = "" end

    shiftLines(doc, at, #block)
    for i, text in ipairs(block) do table.insert(lines, at + i - 1, text) end

    local keyLine = at + keyOffset - 1
    if info then
        info.last = keyLine
    elseif section ~= "" then
        doc.sections[section] = { line = at + headerOffset - 1, last = keyLine }
    end

    local vstart = #key + 4
    doc.entries[#doc.entries + 1] = {
        section = section, key = key, value = value, line = keyLine, vstart = vstart, vend = vstart + #Toml.FormatValue(value) - 1,
    }
end

-- Makes sure the top of the document is this block of comment lines (given without the "# "). If the document
-- already starts with a comment block that is the previous version of this one, it is replaced; otherwise the
-- lines are put above whatever is there, followed by a blank line. `isOurs(line)` says whether the first line of
-- the block at the top is one of ours (by default: the same as the new first line). Returns true if anything changed.
function Toml.SetHeader(doc, comments, isOurs)
    local desired = {}
    for _, comment in ipairs(comments) do desired[#desired + 1] = comment == "" and "#" or ("# " .. comment) end
    if #desired == 0 then return false end

    local lines = doc.lines
    local top = 0
    while lines[top + 1] and string.sub(lines[top + 1], 1, 1) == "#" do top = top + 1 end

    if top > 0 and (isOurs and isOurs(lines[1]) or lines[1] == desired[1]) then
        local same = top == #desired
        if same then
            for i = 1, top do
                if lines[i] ~= desired[i] then same = false break end
            end
        end
        if same then return false end

        for _ = 1, top do table.remove(lines, 1) end
        for i, text in ipairs(desired) do table.insert(lines, i, text) end
        shiftLines(doc, top + 1, #desired - top)
        return true
    end

    desired[#desired + 1] = ""
    for i, text in ipairs(desired) do table.insert(lines, i, text) end
    shiftLines(doc, 1, #desired)
    return true
end

-- The text of the document, with the line endings it was read with.
function Toml.Render(doc)
    if #doc.lines == 0 then return "" end
    return table.concat(doc.lines, doc.newline) .. doc.newline
end
