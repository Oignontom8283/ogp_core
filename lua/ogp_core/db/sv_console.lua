-- The console command of the database (suspended for now, like every new command: OGP.DB.Switch and OGP Admin are the way in).
--
--   ogp_db status            which database the server uses, and what it holds
--   ogp_db switch <driver>   copies everything to sqlite or mysql and uses it from now on

local DB = OGP.DB

-- The permission ogp_core.database is declared with the core's others (permissions/sv_permissions.lua): this module loads first.

-- What the database holds: one line per table of OGP and of the addons.
function DB.Status()
    local lines = {}
    local owners = {}
    for owner in pairs(DB._migrations) do owners[#owners + 1] = owner end
    table.sort(owners)
    for _, owner in ipairs(owners) do
        local names = {}
        for name in pairs(DB._migrations[owner].tables) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
            local rows = DB.QueryNow("SELECT COUNT(*) AS n FROM " .. name)
            lines[#lines + 1] = { owner = owner, table = name, rows = rows and rows[1] and tonumber(rows[1].n) or 0 }
        end
    end
    return { driver = DB.Driver(), tables = lines }
end

local function allowed(ctx)
    if ctx.ply and not OGP.Permissions.Has(ctx.ply, "ogp_core.database") then
        ctx.Reply("You need the permission ogp_core.database.")
        return false
    end
    return true
end

OGP.Commands.Register("ogp_db", {
    help = "Show the database and move the data to another one",
    subcommands = {
        status = {
            help = "Which database the server uses, and how many rows each table holds",
            run = function(ctx)
                if not allowed(ctx) then return end
                local status = DB.Status()
                ctx.Reply("Database: %s", status.driver)
                for _, line in ipairs(status.tables) do ctx.Reply("  %-28s %8d rows  (%s)", line.table, line.rows, line.owner) end
            end,
        },
        switch = {
            help = "Copy everything to the other database and use it from now on (the other side is never emptied)",
            consoleOnly = true,
            args = { { "target", "choice", options = { "sqlite", "mysql" } } },
            confirm = function(ctx, a)
                return "Everything will be copied to " .. a.target .. ", then the server uses it. Nothing is emptied on either side."
            end,
            run = function(ctx, a)
                if not allowed(ctx) then return end
                local ok, result = DB.Switch(a.target)
                if not ok then ctx.Reply("Not switched: %s", tostring(result)) return end
                ctx.Reply("Now using %s: %d tables, %d rows copied.", DB.Driver(), result.tables, result.rows)
            end,
        },
    },
})
