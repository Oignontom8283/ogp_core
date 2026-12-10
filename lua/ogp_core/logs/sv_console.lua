-- The console command of the logs (suspended for now, like every new command: OGP.Log and OGP Admin are the way in).
--
--   ogp_logs categories                       every category, on or off
--   ogp_logs on|off <category>                records a category or stops
--   ogp_logs find [key=value ...]             the last events: category=combat.* player=<id> text=<word> minutes=<n> limit=<n>
--   ogp_logs count [key=value ...]            how many, with the same filters
--
-- The permission ogp_core.logs is declared with the core's others (permissions/sv_permissions.lua).

local Log = OGP.Log

local function allowed(ctx)
    if ctx.ply and not OGP.Permissions.Has(ctx.ply, "ogp_core.logs") then
        ctx.Reply("You need the permission ogp_core.logs.")
        return false
    end
    return true
end

-- key=value words -> a filter of Find.
local function filterOf(args)
    local filter = {}
    for _, word in ipairs(args) do
        local key, value = string.match(word, "^(%w+)=(.+)$")
        if key == "category" or key == "player" or key == "actor" or key == "target" or key == "text" or key == "map" then
            filter[key] = value
        elseif key == "minutes" then
            filter.from = Log.Now() - (tonumber(value) or 60) * 60000
        elseif key == "limit" then
            filter.limit = tonumber(value)
        end
    end
    return filter
end

local function line(e)
    local when = os.date("%Y-%m-%d %H:%M:%S", math.floor(e.time / 1000))
    local who = (e.actor or "-") .. (e.target and (" -> " .. e.target) or "")
    local data = e.data and util.TableToJSON(e.data) or ""
    return string.format("%s  %-16s %-40s %s", when, e.category, who, string.sub(data, 1, 120))
end

OGP.Commands.Register("ogp_logs", {
    help = "Search the logs and choose what is recorded",
    suspended = true,
    subcommands = {
        categories = {
            help = "Every category, on or off",
            run = function(ctx)
                if not allowed(ctx) then return end
                for _, c in ipairs(Log.Categories()) do ctx.Reply("%-3s %-22s %s", c.enabled and "on" or "off", c.id, c.description) end
            end,
        },
        on = {
            help = "Record a category", usage = "<category>",
            run = function(ctx, args)
                if not allowed(ctx) then return end
                local ok, why = Log.SetEnabled(args[1], true)
                ctx.Reply(ok and ("Recording " .. args[1] .. ".") or tostring(why))
            end,
        },
        off = {
            help = "Stop recording a category", usage = "<category>",
            run = function(ctx, args)
                if not allowed(ctx) then return end
                local ok, why = Log.SetEnabled(args[1], false)
                ctx.Reply(ok and ("Not recording " .. args[1] .. " any more.") or tostring(why))
            end,
        },
        find = {
            help = "The last events (category=combat.* player=<id> text=<word> minutes=<n> limit=<n>)", usage = "[key=value ...]",
            run = function(ctx, args)
                if not allowed(ctx) then return end
                Log.Flush()
                local filter = filterOf(args)
                filter.limit = filter.limit or 20
                Log.Find(filter, function(events, err)
                    if not events then ctx.Reply("The search failed: %s", tostring(err)) return end
                    if #events == 0 then ctx.Reply("No event.") return end
                    for i = #events, 1, -1 do ctx.Reply("%s", line(events[i])) end
                end)
            end,
        },
        count = {
            help = "How many events (same filters as find)", usage = "[key=value ...]",
            run = function(ctx, args)
                if not allowed(ctx) then return end
                Log.Flush()
                Log.Count(filterOf(args), function(n, err) ctx.Reply(n and ("%d events.") or "The count failed: %s", n or tostring(err)) end)
            end,
        },
    },
})
