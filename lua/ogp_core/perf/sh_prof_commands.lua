-- The console side of the profiler: ogp_prof on the server, ogp_cprof on the client (a command of the server cannot share its name
-- with one of the client, the client's would hide it).

local P = OGP.Profiler

local function allowed(ctx)
    if CLIENT or not ctx.ply then return true end
    if OGP.Permissions.Has(ctx.ply, "ogp_core.profile") then return true end
    ctx.Reply("You need the permission ogp_core.profile to profile the server.")
    return false
end

local function guard(run)
    return function(ctx, args)
        if allowed(ctx) then return run(ctx, args) end
    end
end

local function printLines(ctx, lines)
    for _, line in ipairs(lines) do ctx.Reply("%s", line) end
end

-- Words that switch things on in `start`: hooks, net; a number is a duration in seconds; anything else is a function path to probe.
local function parseStart(args)
    local options = { probes = {} }
    for _, word in ipairs(args) do
        if word == "hooks" then options.hooks = true
        elseif word == "net" then options.net = true
        elseif word == "all" then options.hooks, options.net = true, true
        elseif tonumber(word) then options.seconds = tonumber(word)
        else options.probes[#options.probes + 1] = word end
    end
    return options
end

local function register(name, realm)
    OGP.Commands.Register(name, {
        -- Suspended for now: the code is here and works (Commands.Dispatch runs it, the tests do), but it is not a console command and is
        -- not listed, for anyone. Remove the line to turn it on.
        suspended = true,
        help = "Measure the " .. realm .. ": frames, functions, hooks, net messages, memory",
        subcommands = {
            start = {
                help = "Start measuring", usage = "[seconds] [hooks] [net] [all] [function path...]",
                run = guard(function(ctx, args)
                    local options = parseStart(args)
                    options.onFinish = function(report)
                        ctx.Reply("The profile ended by itself:")
                        printLines(ctx, P.Format(report))
                    end
                    local session = P.Start(options)
                    ctx.Reply("Measuring the %s%s. '%s report' shows it, '%s stop' ends it.", realm,
                        options.seconds and (" for " .. options.seconds .. " s") or "", name, name)
                    for _, problem in ipairs(session.problems) do ctx.Reply("%s", problem) end
                end),
            },
            stop = {
                help = "Stop measuring and show the report", usage = "[lines]",
                run = guard(function(ctx, args)
                    if not P.IsRunning() then ctx.Reply("Nothing is being measured.") return end
                    printLines(ctx, P.Format(P.Stop(), tonumber(args[1])))
                end),
            },
            report = {
                help = "Show what has been measured so far", usage = "[lines]",
                run = guard(function(ctx, args) printLines(ctx, P.Format(P.Report(), tonumber(args[1]))) end),
            },
            save = {
                help = "Keep the report in the data folder", usage = "[name]",
                run = guard(function(ctx, args)
                    ctx.Reply("Saved in data/%s", P.Save(P.Report(), args[1]))
                end),
            },
            reset = {
                help = "Forget the figures of the probes and sections",
                run = guard(function(ctx)
                    P.ResetProbes()
                    P.ResetSections()
                    ctx.Reply("Figures reset.")
                end),
            },
            probe = {
                help = "Time a function from now on", usage = "<path, e.g. OGP.UI.Components.GroundOf>",
                run = guard(function(ctx, args)
                    if not args[1] then ctx.Reply("Give the path of a function.") return end
                    local label, problem = P.ProbePath(args[1])
                    ctx.Reply("%s", label and ("Timing " .. label) or problem)
                end),
            },
            unprobe = {
                help = "Stop timing a function (all of them without a path)", usage = "[path]",
                run = guard(function(ctx, args)
                    if args[1] then ctx.Reply("%s", P.Unprobe(args[1]) and "Done." or "That one is not timed.")
                    else P.UnprobeAll(); ctx.Reply("Done.") end
                end),
            },
            bench = {
                help = "Run a function (called without arguments) many times: time and memory of one call", usage = "<path> [iterations] [runs]",
                run = guard(function(ctx, args)
                    if not args[1] then ctx.Reply("Give the path of a function.") return end
                    local r, problem = P.BenchPath(args[1], { iterations = tonumber(args[2]), runs = tonumber(args[3]) })
                    if not r then ctx.Reply("%s", problem) return end
                    ctx.Reply("%s: %.5f ms per call (best %.5f, worst %.5f), %.4f KB allocated per call; %d runs of %d",
                        args[1], r.msPerCall, r.bestMs, r.worstMs, r.kbPerCall, r.runs, r.iterations)
                end),
            },
            memory = {
                help = "Memory of Lua, and what a table holds", usage = "[table path, e.g. OGP.UI]",
                run = guard(function(ctx, args)
                    ctx.Reply("Lua memory: %.2f MB", P.Memory().luaKB / 1024)
                    if args[1] then
                        local root = _G
                        for part in string.gmatch(args[1], "[^%.]+") do root = type(root) == "table" and root[part] or nil end
                        if type(root) ~= "table" then ctx.Reply("No table at %s", args[1]) return end
                        local c = P.Census(root)
                        ctx.Reply("%s holds %d tables, %d functions, %d strings, %d numbers, %d entries", args[1], c.tables, c.functions, c.strings, c.numbers, c.entries)
                    end
                end),
            },
            status = {
                help = "What is being measured",
                run = guard(function(ctx)
                    ctx.Reply("Session: %s; frames: %s; hooks: %s; net: %s", P.IsRunning() and "running" or "none",
                        P.IsRecordingFrames() and "yes" or "no", P.IsProfilingHooks() and "yes" or "no", P.IsRecordingNet() and "yes" or "no")
                    local labels = P.ProbeLabels()
                    ctx.Reply("Functions timed: %s", #labels > 0 and table.concat(labels, ", ") or "none")
                end),
            },
        },
    })
end

if SERVER then register("ogp_prof", "server") else register("ogp_cprof", "client") end
