-- Fuzzy search: finds a command, a rank, a player... from a few letters that follow each other, not necessarily a start.
--
--   local score, positions = OGP.Fuzzy.Match("rnkst", "rank set")   -- nil when the letters are not all there, in order
--   local found = OGP.Fuzzy.Rank("bn", { "ban", "unban", "kick" })  -- { { item = "ban", score = 800, positions = {1, 3} }, ... }, best first
--
-- Better matches come first: the same text, then a prefix, then a start of a word, then the letters that touch, then the rest.

OGP.Fuzzy = OGP.Fuzzy or {}
local Fuzzy = OGP.Fuzzy

local function boundary(text, i)
    if i == 1 then return true end
    local before = string.sub(text, i - 1, i - 1)
    return before == " " or before == "_" or before == "." or before == "-" or before == "/" or before == ":"
end

-- Returns a score (bigger is better) and the positions of the letters of the text that matched, or nil.
function Fuzzy.Match(pattern, text)
    pattern, text = string.lower(tostring(pattern or "")), string.lower(tostring(text or ""))
    if pattern == "" then return 1, {} end
    local function range(first, last)
        local list = {}
        for i = first, last do list[#list + 1] = i end
        return list
    end
    if text == pattern then return 1000, range(1, #text) end
    local at = string.find(text, pattern, 1, true)
    if at then
        local base = at == 1 and 800 or (boundary(text, at) and 700 or 600)
        return base - math.min(#text - #pattern, 99) - math.min(at, 50) * 0.1, range(at, at + #pattern - 1)
    end
    local positions, score, last, from = {}, 0, 0, 1
    for i = 1, #pattern do
        local c = string.sub(pattern, i, i)
        local idx = string.find(text, c, from, true)
        if not idx then return nil end
        -- a later start of a word beats an earlier letter inside a word, when it is close
        if not boundary(text, idx) then
            local better = idx
            while true do
                better = string.find(text, c, better + 1, true)
                if not better or better > idx + 3 then break end
                if boundary(text, better) then idx = better break end
            end
        end
        positions[#positions + 1] = idx
        score = score + 10 + (idx == last + 1 and 15 or 0) + (boundary(text, idx) and 20 or 0) - math.min(idx - last - 1, 10)
        last, from = idx, idx + 1
    end
    return math.min(score, 399), positions
end

-- Ranks the items (texts, or anything with `key(item)` giving the text) by how well they match. Best first; ties by shorter text.
function Fuzzy.Rank(pattern, items, key, limit)
    local out = {}
    for _, item in ipairs(items) do
        local text = key and key(item) or item
        local score, positions = Fuzzy.Match(pattern, text)
        if score then out[#out + 1] = { item = item, score = score, positions = positions, text = text } end
    end
    table.sort(out, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if #a.text ~= #b.text then return #a.text < #b.text end
        return a.text < b.text
    end)
    if limit and #out > limit then for i = #out, limit + 1, -1 do out[i] = nil end end
    return out
end
