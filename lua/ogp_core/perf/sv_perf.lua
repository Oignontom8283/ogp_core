OGP.Perf = OGP.Perf or {}
local Perf = OGP.Perf

local WINDOW = 10 -- seconds of history the measures cover

-- The time between two server ticks is measured on every tick and kept in one-second buckets.
local buckets = {}
local current = { start = SysTime(), sum = 0, count = 0, worst = 0 }
local last = SysTime()

hook.Add("Think", "OGP.Perf", function()
    local now = SysTime()
    local frame = now - last
    last = now

    current.sum = current.sum + frame
    current.count = current.count + 1
    if frame > current.worst then current.worst = frame end

    if now - current.start >= 1 then
        buckets[#buckets + 1] = current
        if #buckets > WINDOW then table.remove(buckets, 1) end
        current = { start = now, sum = 0, count = 0, worst = 0 }
    end
end)

-- Performance of the server, measured over the last few seconds:
--   mapTime         seconds since the map started
--   tickRate        ticks per second the server is set to run at
--   measuredRate    ticks per second it really ran at recently
--   frameAvgMs      average time between two ticks, in milliseconds
--   frameWorstMs    the longest time between two ticks
--   luaMemoryKB     memory used by Lua
--   entities, players, maxPlayers, map
-- A server that keeps up has a measured rate equal to its tick rate; a lower one means it is struggling.
function Perf.GetStats()
    local sum, count, worst, seconds = current.sum, current.count, current.worst, math.max(0, SysTime() - current.start)
    for _, bucket in ipairs(buckets) do
        sum, count, seconds = sum + bucket.sum, count + bucket.count, seconds + 1
        if bucket.worst > worst then worst = bucket.worst end
    end

    local interval = engine.TickInterval()
    return {
        mapTime = CurTime(),
        tickRate = interval > 0 and 1 / interval or 0,
        measuredRate = seconds > 0 and count / seconds or 0,
        frameAvgMs = count > 0 and sum / count * 1000 or 0,
        frameWorstMs = worst * 1000,
        luaMemoryKB = collectgarbage("count"),
        entities = ents.GetCount(),
        players = #player.GetAll(),
        maxPlayers = game.MaxPlayers(),
        map = game.GetMap(),
    }
end

function Perf.FormatDuration(seconds)
    seconds = math.floor(seconds)
    return string.format("%02d:%02d:%02d", math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
end

-- Console ---------------------------------------------------------------------------------------

OGP.Commands.Register("ogp_perf", {
    help = "Show how the server is performing",
    run = function(ctx)
        local s = Perf.GetStats()
        ctx.Reply("Map %s, running for %s", s.map, Perf.FormatDuration(s.mapTime))
        ctx.Reply("Tick rate %.1f/s, measured %.1f/s (last %d s)", s.tickRate, s.measuredRate, WINDOW)
        ctx.Reply("Time between ticks: average %.1f ms, worst %.1f ms", s.frameAvgMs, s.frameWorstMs)
        ctx.Reply("Lua memory %.1f MB, %d entities, %d/%d players", s.luaMemoryKB / 1024, s.entities, s.players, s.maxPlayers)
    end,
})
