-- The commands offered above the chat when the message starts with the prefix (/): the commands the player may use, found with a fuzzy
-- search (the letters can be scattered: /bn finds /ban), then the arguments of the one being typed, with the value expected now and what
-- can come. Tab completes. Like the chat commands of FAdmin, but only what the player may run.

local Suggest = {}
OGP.Suggest = Suggest

Suggest.list = Suggest.list or {}
Suggest.prefix = Suggest.prefix or "/"
local cache, nextId, waiting = {}, 0, {}

net.Receive("ogp_cmd_list", function()
    Suggest.prefix = net.ReadString()
    local n = net.ReadUInt(12)
    local list = {}
    for i = 1, n do list[i] = util.JSONToTable(net.ReadString()) end
    Suggest.list = list
    cache = {}
    -- ogp_help on this client knows the server's commands from the same list
    local remote = {}
    for _, e in ipairs(list) do
        local function usageOf(args, fallback)
            if fallback and fallback ~= "" then return fallback end
            local parts = {}
            for _, a in ipairs(args or {}) do parts[#parts + 1] = a.h end
            return table.concat(parts, " ")
        end
        local info = { name = "ogp_" .. e.n, help = e.h, usage = usageOf(e.args), subs = {}, aliases = e.a }
        for _, s in ipairs(e.subs or {}) do info.subs[#info.subs + 1] = { name = s.n, help = s.h, usage = usageOf(s.args, s.u) } end
        remote["ogp_" .. e.n] = info
    end
    OGP.Commands._remote = remote
end)

net.Receive("ogp_cmd_complete", function()
    local id = net.ReadUInt(16)
    local wanted = waiting[id]
    waiting[id] = nil
    if wanted then cache[wanted] = { time = CurTime(), list = util.JSONToTable(net.ReadString()) or {} } end
end)

-- The names a command is found by: its name, its aliases, and for a subcommand "rank set".
local function names(entry)
    local out = { entry.n }
    for _, a in ipairs(entry.a or {}) do out[#out + 1] = a end
    return out
end

local function find(word)
    word = string.lower(word)
    for _, entry in ipairs(Suggest.list) do
        if not entry.x then
            for _, n in ipairs(names(entry)) do if n == word then return entry end end
        end
    end
end

-- The commands that match what is typed, best first: { { entry, sub, text (what is shown), positions } }.
function Suggest.Commands(typed, limit)
    local candidates = {}
    for _, entry in ipairs(Suggest.list) do
        if not entry.x then
            candidates[#candidates + 1] = { entry = entry, text = entry.n }
            for _, alias in ipairs(entry.a or {}) do candidates[#candidates + 1] = { entry = entry, text = alias, alias = true } end
            for _, sub in ipairs(entry.subs or {}) do
                if not sub.x then candidates[#candidates + 1] = { entry = entry, sub = sub, text = entry.n .. " " .. sub.n } end
            end
        end
    end
    local found = OGP.Fuzzy.Rank(typed, candidates, function(c) return c.text end, nil)
    -- the description counts when the letters are not in a name, with a lower rank
    if #found < (limit or 8) and #typed >= 3 then
        local seen = {}
        for _, f in ipairs(found) do seen[f.item] = true end
        for _, c in ipairs(candidates) do
            local help = c.sub and c.sub.h or c.entry.h
            if not seen[c] and not c.alias and help and string.find(string.lower(help), string.lower(typed), 1, true) then
                found[#found + 1] = { item = c, score = 0, positions = {}, text = c.text }
            end
        end
    end
    if limit and #found > limit then for i = #found, limit + 1, -1 do found[i] = nil end end
    return found
end

-- What can come at an argument: from the arguments themselves, the players here, or the server (asked once, kept for a few seconds).
local function completions(entry, sub, index, text)
    local spec = (sub and sub.args or entry.args or {})[index]
    if not spec then return {} end
    if spec.t == "bool" then return { "on", "off" } end
    if spec.t == "duration" then return { "30m", "1h", "1d", "7d", "perm" } end
    if spec.t == "choice" and spec.opt then
        local out = {}
        for _, hit in ipairs(OGP.Fuzzy.Rank(text, spec.opt, nil, 12)) do out[#out + 1] = hit.item end
        return out
    end
    if spec.t == "player" or spec.t == "players" or spec.t == "offline" or spec.t == "position" then
        local out = {}
        if string.sub(text, 1, 1) == "@" or (text == "" and spec.t ~= "offline") then
            for _, s in ipairs({ "@s", "@a", "@o", "@p", "@r", "@t" }) do if OGP.Fuzzy.Match(text, s) then out[#out + 1] = s end end
        end
        local nicks = {}
        for _, ply in ipairs(player.GetAll()) do nicks[#nicks + 1] = ply:Nick() end
        for _, hit in ipairs(OGP.Fuzzy.Rank(text, nicks, nil, 8)) do out[#out + 1] = hit.item end
        if spec.t == "position" then table.insert(out, 1, "here") end
        return out
    end
    if spec.s then
        local key = entry.n .. "|" .. (sub and sub.n or "") .. "|" .. index .. "|" .. text
        local hit = cache[key]
        if hit and CurTime() - hit.time < 5 then return hit.list end
        if not hit or CurTime() - hit.time >= 5 then
            if not Suggest._asked or CurTime() - Suggest._asked > 0.2 then
                Suggest._asked = CurTime()
                nextId = (nextId + 1) % 65535
                waiting[nextId] = key
                net.Start("ogp_cmd_complete")
                net.WriteUInt(nextId, 16)
                net.WriteString(entry.n)
                net.WriteString(sub and sub.n or "")
                net.WriteUInt(index, 6)
                net.WriteString(string.sub(text, 1, 64))
                net.SendToServer()
            end
        end
        return hit and hit.list or {}
    end
    return {}
end

-- What to show for the text of the chat box: nil when it is not a command, else
--   { mode = "commands", rows = { { text, positions, help, entry } } }                           (the name is being typed)
--   { mode = "arguments", entry, sub, usage = { { text, current } ... }, values = { ... }, help }  (an argument is being typed)
function Suggest.Compute(text)
    local prefix = Suggest.prefix
    if string.sub(text, 1, #prefix) ~= prefix or #Suggest.list == 0 then return nil end
    local body = string.sub(text, #prefix + 1)
    if string.find(body, "^%s") then return nil end
    local words = string.Explode(" ", body)
    if #words == 1 then
        local rows = {}
        for _, hit in ipairs(Suggest.Commands(words[1], 8)) do
            local c = hit.item
            rows[#rows + 1] = { text = c.text, positions = hit.positions, help = c.sub and c.sub.h or c.entry.h, entry = c.entry, sub = c.sub,
                args = c.sub and c.sub.args or c.entry.args }
        end
        return { mode = "commands", rows = rows, typed = words[1] }
    end
    local entry = find(words[1])
    if not entry then return { mode = "commands", rows = {}, typed = words[1] } end
    local sub, first = nil, 2
    if entry.subs and #entry.subs > 0 then
        for _, s in ipairs(entry.subs) do if s.n == string.lower(words[2] or "") then sub = s end end
        if not sub then
            local rows = {}
            for _, hit in ipairs(OGP.Fuzzy.Rank(words[2] or "", entry.subs, function(s) return s.n end, 8)) do
                rows[#rows + 1] = { text = entry.n .. " " .. hit.item.n, positions = {}, help = hit.item.h, entry = entry, sub = hit.item, args = hit.item.args }
            end
            return { mode = "commands", rows = rows, typed = words[2] or "", sub = true }
        end
        first = 3
    end
    local args = sub and sub.args or entry.args or {}
    local index = #words - first + 1
    local current = math.min(math.max(index, 1), math.max(#args, 1))
    local usage = {}
    for i, spec in ipairs(args) do usage[i] = { text = spec.h, current = i == current } end
    local partial = words[#words] or ""
    return { mode = "arguments", entry = entry, sub = sub, usage = usage, help = sub and sub.h or entry.h, index = current,
        values = index >= 1 and index <= #args and completions(entry, sub, index, partial) or {}, partial = partial, first = first }
end

-- What Tab puts in the box: the best command, or the next value for the argument. nil: nothing to complete.
local cycle = { text = nil, n = 0 }
function Suggest.Tab(text)
    local state = Suggest.Compute(text)
    if not state then return nil end
    local prefix = Suggest.prefix
    if state.mode == "commands" then
        local row = state.rows[1]
        return row and (prefix .. row.text .. " ") or nil
    end
    local values = state.values
    if #values == 0 then return nil end
    local words = string.Explode(" ", text)
    if cycle.text == text then cycle.n = cycle.n % #values + 1 else cycle.n = 1 end
    local pick = values[cycle.n]
    if string.find(pick, " ", 1, true) then pick = '"' .. pick .. '"' end
    words[#words] = pick
    local out = table.concat(words, " ")
    cycle.text = out
    return out
end

-- Drawing -----------------------------------------------------------------------------------------------------------------------

if not surface or not hook then return end

surface.CreateFont("OGPSuggest", { font = "Tahoma", size = 17, weight = 600 })
surface.CreateFont("OGPSuggestSmall", { font = "Tahoma", size = 14, weight = 400 })

local state
local WHITE, GREY, GOLD, BACK, HIGH = Color(255, 255, 255), Color(170, 170, 170), Color(255, 200, 80), Color(0, 0, 0, 200), Color(255, 125, 0, 200)

local function text(font, str, x, y, color)
    surface.SetFont(font)
    surface.SetTextColor(color.r, color.g, color.b, color.a or 255)
    surface.SetTextPos(x, y)
    surface.DrawText(str)
    return (surface.GetTextSize(str))
end

local function paint()
    if not state then return end
    local x, y = chat.GetChatBoxPos()
    local w = chat.GetChatBoxSize()
    x = x + w + 6
    local rowH = 24
    local function box(width) return width + 12 end
    if state.mode == "commands" then
        for i, row in ipairs(state.rows) do
            local label = Suggest.prefix .. row.text
            local usage = {}
            for _, a in ipairs(row.args or {}) do usage[#usage + 1] = a.h end
            local usageText = table.concat(usage, " ")
            surface.SetFont("OGPSuggest")
            local lw = surface.GetTextSize(label)
            local uw = surface.GetTextSize(usageText) + 10
            surface.SetFont("OGPSuggestSmall")
            local hw = surface.GetTextSize(row.help or "") + 10
            local top = y + (i - 1) * rowH
            draw.RoundedBox(4, x, top, box(lw + uw + hw), rowH - 2, i == 1 and HIGH or BACK)
            -- the letters that matched are highlighted
            local cx = x + 6
            surface.SetFont("OGPSuggest")
            local marked = {}
            for _, p in ipairs(row.positions or {}) do marked[p] = true end
            for ci = 1, #row.text do
                local c = string.sub(row.text, ci, ci)
                local drawn = text("OGPSuggest", c, cx + (ci == 1 and surface.GetTextSize(Suggest.prefix) or 0) + 0, top + 3, marked[ci] and GOLD or WHITE)
                cx = cx + drawn
            end
            local px = x + 6 + lw
            text("OGPSuggest", " " .. usageText, px, top + 3, GREY)
            text("OGPSuggestSmall", row.help or "", px + uw, top + 5, GREY)
        end
        if #state.rows == 0 then
            draw.RoundedBox(4, x, y, 220, rowH - 2, BACK)
            text("OGPSuggestSmall", "No command matches (or you may not use it)", x + 6, y + 5, GREY)
        end
        return
    end
    -- arguments: the usage with the current one lit, then the values
    local label = Suggest.prefix .. state.entry.n .. (state.sub and (" " .. state.sub.n) or "")
    surface.SetFont("OGPSuggest")
    local total = surface.GetTextSize(label)
    for _, u in ipairs(state.usage) do total = total + surface.GetTextSize(" " .. u.text) end
    draw.RoundedBox(4, x, y, box(total), rowH - 2, BACK)
    local cx = x + 6
    cx = cx + text("OGPSuggest", label, cx, y + 3, WHITE)
    for _, u in ipairs(state.usage) do cx = cx + text("OGPSuggest", " " .. u.text, cx, y + 3, u.current and GOLD or GREY) end
    text("OGPSuggestSmall", state.help or "", x + 6, y + rowH + 2, GREY)
    for i, value in ipairs(state.values) do
        local top = y + rowH + 20 + (i - 1) * 20
        surface.SetFont("OGPSuggestSmall")
        draw.RoundedBox(3, x, top, surface.GetTextSize(value) + 14, 18, i == 1 and HIGH or BACK)
        text("OGPSuggestSmall", value, x + 7, top + 2, WHITE)
    end
end

hook.Add("ChatTextChanged", "OGP.Suggest", function(typed)
    state = Suggest.Compute(typed or "")
    Suggest.typed = typed
    if state then hook.Add("HUDPaint", "OGP.Suggest", paint) else hook.Remove("HUDPaint", "OGP.Suggest") end
end)

hook.Add("OnChatTab", "OGP.Suggest", function(typed)
    local out = Suggest.Tab(typed)
    if out then return out end
end)

hook.Add("FinishChat", "OGP.Suggest", function()
    state = nil
    hook.Remove("HUDPaint", "OGP.Suggest")
end)
