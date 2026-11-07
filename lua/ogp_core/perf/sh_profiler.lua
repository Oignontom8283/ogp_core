-- A profiler for the whole platform, on the server and on the client (OGP.Profiler). It measures; it changes nothing until it is asked to.
--
--   frames    the time between two frames (or ticks): average, median, 95th and 99th percentile, worst, hitches, and the memory Lua
--             allocates per second and how often its garbage collector ran
--   probes    any function, by its path ("OGP.UI.Components.GroundOf"): calls, total and worst time, memory allocated per call
--   hooks     every hook added with a name: the time each one takes, so the cost of an addon shows up as a whole
--   net       every net message sent: how many, how many bytes, per second
--   sections  Begin/End or Measure around any piece of code
--   bench     a function run many times, warmed up, with the median of several runs, in ms and in KB per call
--   memory    the memory of Lua, and a census of what a table holds (to find what grows)
--
-- A session ties them together: Start { seconds = 10, hooks = true, net = true, probes = { "..." } }, then Stop() gives a report,
-- Format(report) writes it as lines, Save(report) keeps it in the data folder. The commands ogp_prof (server) and ogp_cprof (client)
-- drive all of it from the console.

OGP.Profiler = OGP.Profiler or {}
local P = OGP.Profiler

local clock = SysTime
local memory = function() return collectgarbage("count") end

local FRAME_SAMPLES = 20000 -- the frames kept at most (a ring: the newest ones)
local HITCH = 0.05 -- a frame longer than this is a hitch (50 ms)

-- Numbers ---------------------------------------------------------------------------------------------------------------------------

-- The value at a rank (0..1) in a sorted list, as the nearest value.
local function percentile(sorted, rank)
    local n = #sorted
    if n == 0 then return 0 end
    return sorted[math.min(n, math.max(1, math.ceil(rank * n)))]
end

local function newStat() return { calls = 0, total = 0, worst = 0, alloc = 0 } end

local function record(stat, elapsed, allocated)
    stat.calls = stat.calls + 1
    stat.total = stat.total + elapsed
    if elapsed > stat.worst then stat.worst = elapsed end
    if allocated > 0 then stat.alloc = stat.alloc + allocated end
end

local function copyStats(stats)
    local list = {}
    for label, s in pairs(stats) do
        list[#list + 1] = {
            label = label, calls = s.calls, totalMs = s.total * 1000, worstMs = s.worst * 1000,
            avgMs = s.calls > 0 and s.total / s.calls * 1000 or 0,
            allocKB = s.alloc, allocKBPerCall = s.calls > 0 and s.alloc / s.calls or 0,
        }
    end
    table.sort(list, function(a, b) if a.totalMs ~= b.totalMs then return a.totalMs > b.totalMs end return a.label < b.label end)
    return list
end

-- Frames -----------------------------------------------------------------------------------------------------------------------------

local frames -- nil when not recording

local function frameTick()
    local now, kb = clock(), memory()
    local f = frames
    if f.last then
        local dt = now - f.last
        f.n = f.n + 1
        f.samples[(f.n - 1) % FRAME_SAMPLES + 1] = dt
        local delta = kb - f.lastKB
        if delta >= 0 then f.allocated = f.allocated + delta else f.collections = f.collections + 1 end
    end
    f.last, f.lastKB = now, kb
end

function P.StartFrames()
    if frames then return end
    frames = { samples = {}, n = 0, started = clock(), allocated = 0, collections = 0 }
    hook.Add("Think", "OGP.Profiler.Frames", frameTick)
end

-- The figures of the frames recorded since StartFrames. `allocatedKBPerSecond` is what Lua allocated between frames (a drop of the
-- memory is a collection by the garbage collector, not counted as freed).
function P.FrameReport()
    local f = frames
    if not f or f.n == 0 then return { count = 0 } end
    local count = math.min(f.n, FRAME_SAMPLES)
    local sorted, sum = {}, 0
    for i = 1, count do sorted[i] = f.samples[i]; sum = sum + f.samples[i] end
    table.sort(sorted)
    local median = percentile(sorted, 0.5)
    local hitches, spikes = 0, 0
    for i = 1, count do
        if sorted[i] > HITCH then hitches = hitches + 1 end
        if median > 0 and sorted[i] > 2 * median then spikes = spikes + 1 end
    end
    local seconds = math.max(clock() - f.started, 1e-9)
    local avg = sum / count
    return {
        count = f.n, seconds = seconds, fps = avg > 0 and 1 / avg or 0,
        avgMs = avg * 1000, medianMs = median * 1000,
        p95Ms = percentile(sorted, 0.95) * 1000, p99Ms = percentile(sorted, 0.99) * 1000, worstMs = sorted[count] * 1000,
        hitches = hitches, spikes = spikes,
        allocatedKBPerSecond = f.allocated / seconds, collections = f.collections,
    }
end

function P.StopFrames()
    if not frames then return end
    hook.Remove("Think", "OGP.Profiler.Frames")
    local report = P.FrameReport()
    frames = nil
    return report
end

function P.IsRecordingFrames() return frames ~= nil end

-- Probes: a function timed --------------------------------------------------------------------------------------------------------

local probes = {} -- label -> { owner, key, original, stat }

-- Wraps owner[key] so each call is timed and its allocations counted. A call inside a call of the same probe (recursion) is counted
-- once, with the outer one. Returns the label. The error of a function that fails passes through untouched.
function P.Probe(owner, key, label)
    label = label or tostring(key)
    assert(type(owner) == "table" and type(owner[key]) == "function", "OGP.Profiler.Probe: " .. label .. " is not a function")
    if probes[label] then return label end
    local original, stat, depth = owner[key], newStat(), 0
    -- pcall keeps the depth right when the function fails; the error is raised again as it was
    local function finish(start, kb, ok, ...)
        depth = depth - 1
        if not ok then error((...), 0) end
        if depth == 0 then record(stat, clock() - start, memory() - kb) end
        return ...
    end
    owner[key] = function(...)
        if depth > 0 then return original(...) end -- inside a call of the same function: counted by the outer one
        depth = 1
        local kb, start = memory(), clock()
        return finish(start, kb, pcall(original, ...))
    end
    probes[label] = { owner = owner, key = key, original = original, wrapper = owner[key], stat = stat }
    return label
end

-- A dotted path from the globals: "OGP.UI.Components.GroundOf" is the table OGP.UI.Components and the key GroundOf.
local function resolve(path)
    local owner, key = _G, nil
    for part in string.gmatch(path, "[^%.]+") do
        if key then
            owner = owner[key]
            if type(owner) ~= "table" then return nil end
        end
        key = part
    end
    return key and owner or nil, key
end

function P.ProbePath(path)
    local owner, key = resolve(path)
    if not owner or type(owner[key]) ~= "function" then return nil, "no function at " .. path end
    return P.Probe(owner, key, path)
end

function P.Unprobe(label)
    local p = probes[label]
    if not p then return false end
    if p.owner[p.key] == p.wrapper then p.owner[p.key] = p.original end
    probes[label] = nil
    return true
end

function P.UnprobeAll()
    for label in pairs(probes) do P.Unprobe(label) end
end

function P.ProbeReport()
    local stats = {}
    for label, p in pairs(probes) do stats[label] = p.stat end
    return copyStats(stats)
end

function P.ProbeLabels()
    local list = {}
    for label in pairs(probes) do list[#list + 1] = label end
    table.sort(list)
    return list
end

function P.ResetProbes()
    for _, p in pairs(probes) do p.stat = newStat() end
    -- the wrappers close over the old stat: rebuild them so they count in the new one
    local rebuild = {}
    for label, p in pairs(probes) do rebuild[#rebuild + 1] = { label = label, owner = p.owner, key = p.key } end
    for _, r in ipairs(rebuild) do P.Unprobe(r.label); P.Probe(r.owner, r.key, r.label) end
end

-- Hooks: what each one costs ---------------------------------------------------------------------------------------------------

local hooked = {} -- "event/id" -> { event, id, original, wrapper, stat }
local hooksOn = false

local function wrapHook(event, id, fn)
    local label = event .. "/" .. id
    if hooked[label] or string.sub(id, 1, 13) == "OGP.Profiler." then return end
    local stat = newStat()
    local function finish(start, kb, ...)
        record(stat, clock() - start, memory() - kb)
        return ...
    end
    local wrapper = function(...)
        local kb, start = memory(), clock()
        return finish(start, kb, fn(...))
    end
    hooked[label] = { event = event, id = id, original = fn, wrapper = wrapper, stat = stat }
    hook.Add(event, id, wrapper)
end

-- Wraps every hook that has a name (a string) now. Hooks added later are not measured: call it again to include them.
function P.ProfileHooks()
    hooksOn = true
    local snapshot = {}
    for event, ids in pairs(hook.GetTable()) do
        for id, fn in pairs(ids) do
            if type(id) == "string" and type(fn) == "function" then snapshot[#snapshot + 1] = { event, id, fn } end
        end
    end
    for _, h in ipairs(snapshot) do wrapHook(h[1], h[2], h[3]) end
end

function P.StopHooks()
    hooksOn = false
    for label, h in pairs(hooked) do
        local current = hook.GetTable()[h.event] and hook.GetTable()[h.event][h.id]
        if current == h.wrapper then hook.Add(h.event, h.id, h.original) end
        hooked[label] = nil
    end
end

function P.HookReport()
    local stats = {}
    for label, h in pairs(hooked) do stats[label] = h.stat end
    return copyStats(stats)
end

function P.IsProfilingHooks() return hooksOn end

-- Net: what is sent ------------------------------------------------------------------------------------------------------------------

local netStats, netStarted, netCurrent
local netOriginal

local SEND = { "Send", "SendOmit", "SendPAS", "SendPVS", "Broadcast", "SendToServer" }

function P.StartNet()
    if netOriginal then return end
    netStats, netStarted, netOriginal = {}, clock(), { Start = net.Start }
    net.Start = function(name, ...)
        netCurrent = name
        return netOriginal.Start(name, ...)
    end
    for _, fn in ipairs(SEND) do
        local original = net[fn]
        if original then
            netOriginal[fn] = original
            net[fn] = function(...)
                local name = netCurrent or "?"
                local s = netStats[name]
                if not s then s = { messages = 0, bytes = 0 }; netStats[name] = s end
                s.messages = s.messages + 1
                if net.BytesWritten then
                    local ok, bytes = pcall(net.BytesWritten)
                    if ok and bytes then s.bytes = s.bytes + bytes end
                end
                netCurrent = nil
                return original(...)
            end
        end
    end
end

function P.NetReport()
    local seconds = netStarted and math.max(clock() - netStarted, 1e-9) or 0
    local list, totalBytes, totalMessages = {}, 0, 0
    for name, s in pairs(netStats or {}) do
        list[#list + 1] = { name = name, messages = s.messages, bytes = s.bytes, bytesPerSecond = s.bytes / seconds, perSecond = s.messages / seconds }
        totalBytes, totalMessages = totalBytes + s.bytes, totalMessages + s.messages
    end
    table.sort(list, function(a, b) if a.bytes ~= b.bytes then return a.bytes > b.bytes end return a.name < b.name end)
    return { seconds = seconds, messages = totalMessages, bytes = totalBytes, bytesPerSecond = totalBytes / math.max(seconds, 1e-9), list = list }
end

function P.StopNet()
    if not netOriginal then return end
    for fn, original in pairs(netOriginal) do net[fn] = original end
    netOriginal = nil
end

function P.IsRecordingNet() return netOriginal ~= nil end

-- Sections ------------------------------------------------------------------------------------------------------------------------

local sections, open = {}, {}

function P.Begin(label)
    open[label] = { clock(), memory() }
end

function P.End(label)
    local o = open[label]
    if not o then return end
    open[label] = nil
    local stat = sections[label]
    if not stat then stat = newStat(); sections[label] = stat end
    record(stat, clock() - o[1], memory() - o[2])
end

-- Runs fn(...) as a section and returns what it returns.
function P.Measure(label, fn, ...)
    P.Begin(label)
    local function done(...) P.End(label) return ... end
    return done(fn(...))
end

function P.SectionReport() return copyStats(sections) end
function P.ResetSections() sections, open = {}, {} end

-- Bench -----------------------------------------------------------------------------------------------------------------------------

-- Runs fn many times and gives the time and memory of one call. Options: iterations (calls per run, 1000), runs (7), warmup (calls
-- before measuring, 200), args (a list passed to every call). Each run starts from a collected heap with the collector stopped, so the
-- memory per call is what the function itself allocates; the median of the runs is the result, the best and worst show the spread.
function P.Bench(fn, options)
    options = options or {}
    local iterations, runs, warmup = options.iterations or 1000, options.runs or 7, options.warmup or 200
    local args = options.args or {}
    local unpackArgs = unpack or table.unpack

    for _ = 1, warmup do fn(unpackArgs(args)) end
    local times, allocs = {}, {}
    for r = 1, runs do
        collectgarbage("collect")
        collectgarbage("stop")
        local kb, start = memory(), clock()
        for _ = 1, iterations do fn(unpackArgs(args)) end
        times[r] = (clock() - start) / iterations
        allocs[r] = (memory() - kb) / iterations
        collectgarbage("restart")
    end
    table.sort(times)
    table.sort(allocs)
    return {
        iterations = iterations, runs = runs,
        msPerCall = times[math.ceil(runs / 2)] * 1000, bestMs = times[1] * 1000, worstMs = times[runs] * 1000,
        kbPerCall = allocs[math.ceil(runs / 2)],
    }
end

function P.BenchPath(path, options)
    local owner, key = resolve(path)
    if not owner or type(owner[key]) ~= "function" then return nil, "no function at " .. path end
    return P.Bench(owner[key], options)
end

-- Memory ----------------------------------------------------------------------------------------------------------------------------

function P.Memory()
    return { luaKB = memory() }
end

-- What a table holds, to find what grows: the tables, functions, strings and other values reachable from it (each counted once), to
-- a depth. Call it twice some time apart, and compare.
function P.Census(root, depth)
    depth = depth or 8
    local seen, counts = {}, { tables = 0, functions = 0, strings = 0, numbers = 0, other = 0, entries = 0 }
    local function walk(value, level)
        local kind = type(value)
        if kind == "table" then
            if seen[value] then return end
            seen[value] = true
            counts.tables = counts.tables + 1
            if level >= depth then return end
            for k, v in pairs(value) do
                counts.entries = counts.entries + 1
                walk(k, level + 1)
                walk(v, level + 1)
            end
        elseif kind == "function" then
            if not seen[value] then seen[value] = true; counts.functions = counts.functions + 1 end
        elseif kind == "string" then counts.strings = counts.strings + 1
        elseif kind == "number" then counts.numbers = counts.numbers + 1
        else counts.other = counts.other + 1 end
    end
    walk(root, 0)
    return counts
end

-- A session ---------------------------------------------------------------------------------------------------------------------------

local session

-- Starts measuring. Options: seconds (stops by itself after that long), frames (true), hooks, net, probes (a list of paths).
function P.Start(options)
    options = options or {}
    if session then P.Stop() end
    session = { started = clock(), options = options, probed = {}, problems = {} }
    if options.frames ~= false then P.StartFrames() end
    if options.hooks then P.ProfileHooks() end
    if options.net then P.StartNet() end
    for _, path in ipairs(options.probes or {}) do
        local label, problem = P.ProbePath(path)
        if label then session.probed[#session.probed + 1] = label else session.problems[#session.problems + 1] = problem end
    end
    if options.seconds and timer and timer.Simple then
        local mine = session
        timer.Simple(options.seconds, function()
            if session == mine then
                local report = P.Stop()
                if options.onFinish then options.onFinish(report) end
            end
        end)
    end
    return session
end

function P.IsRunning() return session ~= nil end

-- Stops everything the session started and returns the report.
function P.Stop()
    local report = P.Report()
    if not session then return report end
    P.StopFrames()
    P.StopHooks()
    P.StopNet()
    for _, label in ipairs(session.probed) do P.Unprobe(label) end
    session = nil
    return report
end

-- Everything measured so far (the session goes on).
function P.Report()
    local report = {
        realm = SERVER and "server" or "client",
        seconds = session and clock() - session.started or 0,
        running = session ~= nil,
        frames = P.FrameReport(),
        probes = P.ProbeReport(),
        hooks = P.HookReport(),
        sections = P.SectionReport(),
        memory = P.Memory(),
        problems = session and session.problems or {},
    }
    if netOriginal or netStats then report.net = P.NetReport() end
    return report
end

-- Text -------------------------------------------------------------------------------------------------------------------------------

local function statLines(title, list, top, key)
    local lines = {}
    if #list == 0 then return lines end
    lines[#lines + 1] = title
    lines[#lines + 1] = string.format("  %-44s %9s %10s %9s %9s %10s", key, "calls", "total ms", "avg ms", "worst ms", "KB/call")
    for i = 1, math.min(top, #list) do
        local s = list[i]
        lines[#lines + 1] = string.format("  %-44s %9d %10.3f %9.4f %9.3f %10.3f", string.sub(s.label, 1, 44), s.calls, s.totalMs, s.avgMs, s.worstMs, s.allocKBPerCall)
    end
    if #list > top then lines[#lines + 1] = string.format("  ... %d more", #list - top) end
    return lines
end

function P.Format(report, top)
    top = top or 15
    local lines = { string.format("Profile of the %s, %.1f s%s", report.realm, report.seconds, report.running and " (running)" or "") }
    local f = report.frames
    if f and f.count and f.count > 0 then
        lines[#lines + 1] = string.format("Frames: %d, %.1f per second; average %.2f ms, median %.2f ms, 95%% %.2f ms, 99%% %.2f ms, worst %.2f ms",
            f.count, f.fps, f.avgMs, f.medianMs, f.p95Ms, f.p99Ms, f.worstMs)
        lines[#lines + 1] = string.format("  %d hitches (over %d ms), %d frames over twice the median; Lua allocates %.0f KB/s, collected %d times",
            f.hitches, HITCH * 1000, f.spikes, f.allocatedKBPerSecond, f.collections)
    end
    lines[#lines + 1] = string.format("Lua memory: %.2f MB", report.memory.luaKB / 1024)
    for _, l in ipairs(statLines("Probes", report.probes or {}, top, "function")) do lines[#lines + 1] = l end
    for _, l in ipairs(statLines("Hooks (slowest first)", report.hooks or {}, top, "event/identifier")) do lines[#lines + 1] = l end
    for _, l in ipairs(statLines("Sections", report.sections or {}, top, "section")) do lines[#lines + 1] = l end
    if report.net then
        local n = report.net
        lines[#lines + 1] = string.format("Net: %d messages, %d bytes (%.0f B/s) in %.1f s", n.messages, n.bytes, n.bytesPerSecond, n.seconds)
        for i = 1, math.min(top, #n.list) do
            local m = n.list[i]
            lines[#lines + 1] = string.format("  %-44s %6d msg %9d B %8.1f B/s", string.sub(m.name, 1, 44), m.messages, m.bytes, m.bytesPerSecond)
        end
    end
    for _, problem in ipairs(report.problems or {}) do lines[#lines + 1] = "Problem: " .. problem end
    return lines
end

local FOLDER = "ogp/perf"

-- Keeps a report as a text file in the data folder (data/ogp/perf/<realm>_<name>.txt). Returns the path.
function P.Save(report, name)
    name = string.gsub(name or os.date("%Y%m%d_%H%M%S"), "[^%w_%-]", "_")
    file.CreateDir("ogp")
    file.CreateDir(FOLDER)
    local path = string.format("%s/%s_%s.txt", FOLDER, report.realm, name)
    file.Write(path, table.concat(P.Format(report, 200), "\n") .. "\n")
    return path
end
