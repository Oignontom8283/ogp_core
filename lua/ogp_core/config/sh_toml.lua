-- A reader and editor for the part of TOML that configuration files need.
--
-- Supported: [tables] and [dotted.tables], key = value, # comments, strings ("..." with escapes and '...'),
-- numbers (integers, floats, hex, inf, nan), true / false, and one-line arrays of those.
-- Not supported, and reported with the line number: multi-line strings and arrays, inline tables,
-- dotted or quoted keys, arrays of tables and dates.
--
-- A parsed document keeps every line as it was, so a value can be changed in place and the comments,
-- the spacing and everything OGP does not know about are kept.
--
-- A file is not trusted. Whatever it holds, reading it does not raise; a line that cannot be read is reported and left as it is; and
-- what is read is always text (valid UTF-8, no control characters), a finite number (or inf / nan written as such), a boolean, or a
-- list of those. What is written reads back exactly the same, bit for bit.

OGP.Toml = OGP.Toml or {}
local Toml = OGP.Toml

local BARE_KEY = "^[A-Za-z0-9_%-]+$"

local MAX_LINE = 32768 -- the longest line (that is not a comment) that is read
local MAX_DEPTH = 8    -- how deep lists can be nested

-- Text ------------------------------------------------------------------------------------------

local function isSpaceByte(b) return b == 32 or (b >= 9 and b <= 13) end

-- The index of the last character that is not a space (0 if there is none), in one pass: a pattern with ".-" is slow on a line of spaces.
local function lastNonSpace(s)
    local last = #s
    while last > 0 and isSpaceByte(string.byte(s, last)) do last = last - 1 end
    return last
end

local function trim(s)
    local first = string.find(s, "%S")
    if not first then return "" end
    return string.sub(s, first, lastNonSpace(s))
end

-- Is this text valid UTF-8: no surrogate, nothing overlong, nothing above U+10FFFF?
local function validUtf8(s)
    if not string.find(s, "[\128-\255]") then return true end
    local i, n = 1, #s
    while i <= n do
        local c = string.byte(s, i)
        if c < 0x80 then
            i = i + 1
        else
            local len, min, code
            if c >= 0xC2 and c <= 0xDF then len, min, code = 2, 0x80, c - 0xC0
            elseif c >= 0xE0 and c <= 0xEF then len, min, code = 3, 0x800, c - 0xE0
            elseif c >= 0xF0 and c <= 0xF4 then len, min, code = 4, 0x10000, c - 0xF0
            else return false end
            for k = 1, len - 1 do
                local cc = string.byte(s, i + k)
                if not cc or cc < 0x80 or cc > 0xBF then return false end
                code = code * 64 + (cc - 0x80)
            end
            if code < min or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return false end
            i = i + len
        end
    end
    return true
end

Toml.IsUtf8 = validUtf8

-- A piece of text from a file, made fit for a log line or a message: cut short, and no control character or broken byte.
function Toml.Printable(s, max)
    s = tostring(s)
    max = max or 40
    local cut = #s > max
    if cut then s = string.sub(s, 1, max) end
    s = string.gsub(s, "[%z\1-\31\127-\255]", "?")
    return cut and (s .. "...") or s
end

-- Is this text valid UTF-8, with no control character but the tab? (What can be typed in a file as it is.)
function Toml.IsValidText(s)
    return type(s) == "string" and not string.find(s, "[%z\1-\8\10-\31\127]") and validUtf8(s)
end

-- UTF-8 -----------------------------------------------------------------------------------------

-- The caller has checked that the code is a character (not a surrogate, not above U+10FFFF).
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

local parseValue

-- Can this text be written without quotes and read back as the same text? Only if the reader would not take it for something
-- else (a number, true or false, a quoted text, a list, a date), and it holds no comment mark, control character, or space at its ends.
function Toml.CanBeBare(text)
    if type(text) ~= "string" or text == "" or string.find(text, "[#\"'%c]") then return false end
    if string.match(text, "^%s") or string.match(text, "%s$") or string.match(text, "^[%[{]") then return false end
    if not Toml.IsValidText(text) then return false end
    if string.match(text, "^[%+%-]?inf$") or string.match(text, "^[%+%-]?nan$") or text == "true" or text == "false" then return false end
    if string.match(text, "^[%+%-]?[%.%d]") or string.match(text, "^0x") then return false end
    -- whatever the reader makes of it must be nothing: then it is read as text
    return parseValue(text, 1, 0) == nil
end

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }

local function parseString(s, i)
    if string.sub(s, i, i + 2) == '"""' then return nil, "multi-line strings are not supported" end
    local out, j = {}, i + 1
    while true do
        local c = string.sub(s, j, j)
        if c == "" then return nil, "unterminated string" end
        if c == '"' then
            local text = table.concat(out)
            if not validUtf8(text) then return nil, "text must be valid UTF-8" end
            return text, j + 1
        end
        if c == "\\" then
            local e = string.sub(s, j + 1, j + 1)
            if ESCAPES[e] then
                out[#out + 1] = ESCAPES[e]
                j = j + 2
            elseif e == "u" or e == "U" then
                local width = e == "u" and 4 or 8
                local hex = string.sub(s, j + 2, j + 1 + width)
                if #hex ~= width or not string.match(hex, "^%x+$") then return nil, "invalid unicode escape" end
                local code = tonumber(hex, 16)
                if code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return nil, "invalid unicode escape (not a character)" end
                out[#out + 1] = utf8char(code)
                j = j + 2 + width
            else
                return nil, "unknown escape '\\" .. Toml.Printable(e, 1) .. "'"
            end
        else
            local b = string.byte(c)
            if (b < 32 and b ~= 9) or b == 127 then return nil, "a control character in the text (write it as a \\u escape)" end
            out[#out + 1] = c
            j = j + 1
        end
    end
end

local function parseArray(s, i, depth)
    if depth > MAX_DEPTH then return nil, "lists are nested too deeply" end
    local items, j = {}, i + 1
    while true do
        j = string.find(s, "%S", j) or #s + 1
        local c = string.sub(s, j, j)
        if c == "" then return nil, "multi-line arrays are not supported (close the ']' on the same line)" end
        if c == "]" then return items, j + 1 end

        local value, nextIndex = parseValue(s, j, depth)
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

-- A number written with underscores must have a digit on each side of every one.
local function underscoresOk(token)
    return not (string.find(token, "^_") or string.find(token, "_$") or string.find(token, "__", 1, true)
        or string.find(token, "_[^%d]") or string.find(token, "[^%d]_"))
end

-- Reads a value starting at `i`. Returns value, index just after it; or nil and a message. Nothing is ever raised.
function parseValue(s, i, depth)
    depth = depth or 0
    local c = string.sub(s, i, i)
    if c == '"' then return parseString(s, i) end
    if c == "'" then
        if string.sub(s, i, i + 2) == "'''" then return nil, "multi-line strings are not supported" end
        local close = string.find(s, "'", i + 1, true)
        if not close then return nil, "unterminated string" end
        local text = string.sub(s, i + 1, close - 1)
        if not Toml.IsValidText(text) then return nil, "text must be valid UTF-8 without control characters" end
        return text, close + 1
    end
    if c == "[" then return parseArray(s, i, depth + 1) end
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

    if not underscoresOk(token) then return nil, "invalid value '" .. token .. "'" end
    local clean = string.gsub(token, "_", "")
    local number
    if string.match(clean, "^0x%x+$") then
        if #clean > 15 then return nil, "number out of range '" .. token .. "'" end -- more than 13 digits: a double cannot hold it exactly
        number = tonumber(string.sub(clean, 3), 16)
    elseif string.match(clean, "^[%+%-]?%d+%.?%d*[eE]?[%+%-]?%d*$") or string.match(clean, "^[%+%-]?%.%d+$") then
        number = tonumber(clean)
    end
    if number == nil then return nil, "invalid value '" .. token .. "'" end
    if number ~= number or number == math.huge or number == -math.huge then return nil, "number out of range '" .. token .. "'" end
    return number, after
end

local function escapeString(s)
    return (string.gsub(s, '[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == "\\" then return "\\\\"
        elseif c == "\n" then return "\\n" elseif c == "\t" then return "\\t" elseif c == "\r" then return "\\r" end
        return string.format("\\u%04X", string.byte(c))
    end))
end

-- The shortest text that reads back as exactly this number.
local function formatNumber(value)
    if value ~= value then return "nan" end
    if value == math.huge then return "inf" end
    if value == -math.huge then return "-inf" end
    if value == 0 then return 1 / value < 0 and "-0.0" or "0" end
    -- "%.0f" and not "%d": the game's Lua loses the integers above 32 bits with "%d"
    if value % 1 == 0 and math.abs(value) < 2 ^ 53 then return string.format("%.0f", value) end
    for digits = 15, 17 do
        local text = string.format("%." .. digits .. "g", value)
        if tonumber(text) == value then return text end
    end
    return string.format("%.17g", value)
end

-- Writes a value the way a person would: 5, 0.15, true, "text", [1, 2].
-- Raises "cannot write ..." for what a file cannot hold: a function, a table that is not a plain list, lists nested too deeply, or text
-- that is not valid UTF-8.
function Toml.FormatValue(value, depth)
    if getmetatable(value) == BareMT then return value.text end
    depth = depth or 0
    local kind = type(value)
    if kind == "string" then
        if validUtf8(value) then
            return '"' .. escapeString(value) .. '"'
        end
        error("cannot write text that is not valid UTF-8 in a configuration file", 2)
    end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then return formatNumber(value) end
    if kind == "table" then
        if depth >= MAX_DEPTH then error("cannot write lists nested more than " .. MAX_DEPTH .. " deep in a configuration file", 2) end
        local count = 0
        for _ in pairs(value) do count = count + 1 end
        if count ~= #value then error("cannot write a table that is not a plain list in a configuration file", 2) end
        local parts = {}
        for i = 1, #value do parts[i] = Toml.FormatValue(value[i], depth + 1) end
        return "[" .. table.concat(parts, ", ") .. "]"
    end
    error("cannot write a " .. kind .. " in a configuration file", 2)
end

-- Documents ------------------------------------------------------------------------------------------

-- Reads text into a document:
--   doc.entries   { { section, key, value, line, vstart, vend, raw }, ... } in file order
--   doc.sections  { [name] = { line, last } }   line of the header, last line that belongs to the section
--   doc.errors    { { line, message }, ... }    lines that could not be read (they are skipped, and kept as they were)
--   doc.lines     the lines, unchanged
function Toml.Parse(text)
    if type(text) ~= "string" then text = "" end
    local bom = false
    if string.sub(text, 1, 3) == "\239\187\191" then text, bom = string.sub(text, 4), true end
    local newline = string.find(text, "\r\n", 1, true) and "\r\n" or "\n"
    local lines = {}
    for line in string.gmatch(string.gsub(text, "\r\n", "\n") .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    if lines[#lines] == "" then lines[#lines] = nil end
    -- a last line without a line break that ends with a lone CR: the CR is its line break
    if lines[#lines] and string.sub(lines[#lines], -1) == "\r" then lines[#lines] = string.sub(lines[#lines], 1, -2) end

    local doc = { lines = lines, newline = newline, bom = bom, entries = {}, sections = {}, errors = {} }
    local section, seen = "", {}

    local function fail(n, message) doc.errors[#doc.errors + 1] = { line = n, message = message } end

    for n, line in ipairs(lines) do
        local first = string.find(line, "%S")
        if first and string.sub(line, first, first) ~= "#" then
            if #line > MAX_LINE then
                fail(n, "the line is too long (more than " .. MAX_LINE .. " characters)")
            else
                local trimmed = trim(line)
                if string.sub(trimmed, 1, 2) == "[[" then
                    fail(n, "arrays of tables are not supported")
                elseif string.sub(trimmed, 1, 1) == "[" then
                    local close = string.find(trimmed, "]", 2, true)
                    local name = close and trim(string.sub(trimmed, 2, close - 1))
                    local rest = close and trim(string.sub(trimmed, close + 1))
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
                        fail(n, "invalid key '" .. Toml.Printable(key, 40) .. "' (letters, digits, _ and - only; dotted and quoted keys are not supported)")
                    else
                        seen[section] = seen[section] or {}
                        local value, after = parseValue(line, valueStart, 0)
                        local bare = false
                        if value == nil then
                            -- Not a number, a boolean, a quoted text or an array: text without quotes, up to a comment or the end.
                            local firstChar = string.sub(line, valueStart, valueStart)
                            if firstChar ~= "" and not string.find(firstChar, "[\"'%[{#]") then
                                local rest = string.sub(line, valueStart)
                                local hash = string.find(rest, "#", 1, true)
                                local chunk = hash and string.sub(rest, 1, hash - 1) or rest
                                local last = lastNonSpace(chunk)
                                if last > 0 then
                                    local text = string.sub(chunk, 1, last)
                                    if Toml.IsValidText(text) then
                                        value, after, bare = text, valueStart + last, true
                                    else
                                        after = "text must be valid UTF-8 without control characters"
                                    end
                                end
                            end
                        end
                        if value == nil and after then
                            fail(n, after)
                        elseif value == nil then
                            fail(n, "expected a value")
                        else
                            local rest = trim(string.sub(line, after))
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

-- The lines of a comment: a text with line breaks is several comment lines, never a line that is not a comment.
-- `bareEmpty`: an empty line becomes "#" alone (the header does that) and not "# ".
local function commentLines(comments, bareEmpty)
    local out = {}
    for _, comment in ipairs(comments or {}) do
        local text = string.gsub(string.gsub(tostring(comment), "\r\n", "\n"), "\r", "\n")
        for part in string.gmatch(text .. "\n", "([^\n]*)\n") do
            out[#out + 1] = (part == "" and bareEmpty) and "#" or ("# " .. part)
        end
    end
    return out
end

-- Replaces the value of an entry on its own line; whatever follows it (a comment) stays.
function Toml.SetValue(doc, entry, value)
    local text = Toml.FormatValue(value)
    local line = doc.lines[entry.line]
    doc.lines[entry.line] = string.sub(line, 1, entry.vstart - 1) .. text .. string.sub(line, entry.vend + 1)
    entry.vend = entry.vstart + #text - 1
    entry.raw = text
    entry.value = value
    entry.bare = nil
end

local function validSection(section)
    if type(section) ~= "string" then return false end
    if section == "" then return true end
    for part in string.gmatch(section .. ".", "([^.]*)%.") do
        if not string.match(part, BARE_KEY) then return false end
    end
    return true
end

-- Adds an entry with the comment lines above it, in its table: after the table's last entry, or in a new
-- table at the end. Entries outside any table go before the first table.
function Toml.AddEntry(doc, section, key, value, comments)
    if type(key) ~= "string" or not string.match(key, BARE_KEY) then error("cannot write the key '" .. tostring(key) .. "'", 2) end
    if not validSection(section) then error("cannot write in the table '" .. tostring(section) .. "'", 2) end
    local text = Toml.FormatValue(value)

    local lines = doc.lines
    local entryLines = commentLines(comments, false)
    entryLines[#entryLines + 1] = key .. " = " .. text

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

    for _, line in ipairs(entryLines) do block[#block + 1] = line end
    local keyOffset = #block
    if section == "" and doc.sections and next(doc.sections) ~= nil then block[#block + 1] = "" end

    shiftLines(doc, at, #block)
    for i, line in ipairs(block) do table.insert(lines, at + i - 1, line) end

    local keyLine = at + keyOffset - 1
    if info then
        info.last = keyLine
    elseif section ~= "" then
        doc.sections[section] = { line = at + headerOffset - 1, last = keyLine }
    end

    local vstart = #key + 4
    doc.entries[#doc.entries + 1] = {
        section = section, key = key, value = value, line = keyLine, vstart = vstart, vend = vstart + #text - 1, raw = text,
    }
end

-- Makes sure the top of the document is this block of comment lines (given without the "# "). If the document
-- already starts with a comment block that is the previous version of this one, it is replaced; otherwise the
-- lines are put above whatever is there, followed by a blank line. `isOurs(line)` says whether the first line of
-- the block at the top is one of ours (by default: the same as the new first line). Returns true if anything changed.
function Toml.SetHeader(doc, comments, isOurs)
    local desired = commentLines(comments, true)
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

-- The text of the document, with the byte order mark and the line endings it was read with.
function Toml.Render(doc)
    local bom = doc.bom and "\239\187\191" or ""
    if #doc.lines == 0 then return bom end
    return bom .. table.concat(doc.lines, doc.newline) .. doc.newline
end
