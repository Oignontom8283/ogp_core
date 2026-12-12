-- The commands of the tickets. A player opens one (/ticket <what you need>), follows it (/tickets, /ticketshow), answers
-- (/ticketreply) and closes it (/ticketclose). The staff, with ogp_core.tickets, sees all of them and takes them (/ticketclaim).

local Commands, Tickets = OGP.Commands, OGP.Tickets
local Duration = OGP.Values.Duration

local function ago(t) return t and tostring(Duration.New(math.max(0, os.time() - t))) .. " ago" or "-" end
local function isStaff(ctx) return not ctx.ply or Tickets.IsStaff(ctx.ply) end
local function wrap(ctx, ok, why, text) ctx.Reply(ok and (text or "Done.") or "%s", why) end

Commands.Register("ogp_ticket", {
    help = "Ask the staff for help: /ticket <what you need>", cooldown = 5,
    args = { { "text", "text" } },
    run = function(ctx, a)
        if not ctx.ply then ctx.Reply("Only a player opens a ticket.") return end
        local id, why = Tickets.Open(ctx.ply, a.text)
        if not id then ctx.Reply("Not sent: %s.", why) return end
        ctx.Reply("Ticket #%d sent. The staff will answer here; see it with /ticketshow %d.", id, id)
    end,
})

Commands.Register("ogp_tickets", {
    help = "Your tickets (the staff: all the tickets that are not closed)",
    args = { { "page", "int", optional = true, default = 1, min = 1 } },
    flags = { c = true, m = true }, -- -c the closed ones, -m only those you took (the staff)
    run = function(ctx, a)
        local filter = { limit = 10, offset = (a.page - 1) * 10, status = a.flags.c and "closed" or "active" }
        if isStaff(ctx) then
            if a.flags.m and ctx.ply then filter.claimed_by = ctx.ply end
        else
            filter.player = ctx.ply
        end
        Tickets.Find(filter, function(rows, total)
            if not rows then ctx.Reply("Could not read the tickets.") return end
            if #rows == 0 then ctx.Reply(a.flags.c and "No closed ticket." or "No ticket waits.") return end
            ctx.Reply("%d ticket(s), page %d/%d:", total, a.page, math.max(1, math.ceil(total / 10)))
            for _, t in ipairs(rows) do
                ctx.Reply("  #%d %s%s  %s  %s%s  %s", t.id, t.status, t.unread and " (new answer)" or "", ago(t.updated),
                    isStaff(ctx) and ((t.name or t.player) .. ": ") or "", t.subject or "", t.claimed_name and ("[" .. t.claimed_name .. "]") or "")
            end
        end)
    end,
})

Commands.Register("ogp_ticketshow", {
    help = "Read a ticket and its answers",
    args = { { "ticket", "int", min = 1 } },
    run = function(ctx, a)
        local t = Tickets.Get(a.ticket)
        if not t or not Tickets.CanSee(ctx.ply, t) then ctx.Reply("No such ticket.") return end
        Tickets.Messages(t.id, function(list)
            ctx.Reply("Ticket #%d (%s) of %s, opened %s%s:", t.id, t.status, t.name or t.player, ago(t.created), t.claimed_name and (", taken by " .. t.claimed_name) or "")
            for _, m in ipairs(list or {}) do ctx.Reply("  [%s] %s%s: %s", ago(m.created), m.author_name or "?", m.staff and " (staff)" or "", m.text) end
            if t.close_reason then ctx.Reply("  Closed: %s", t.close_reason) end
            if t.unread and ctx.ply and t.player == ctx.ply:SteamID64() then Tickets.MarkRead(t.id) end
        end)
    end,
})

Commands.Register("ogp_ticketreply", {
    help = "Add a message to a ticket", cooldown = 1,
    args = { { "ticket", "int", min = 1 }, { "text", "text" } },
    run = function(ctx, a)
        local ok, why = Tickets.Reply(a.ticket, ctx.ply, a.text)
        wrap(ctx, ok, why, "Sent.")
    end,
})

Commands.Register("ogp_ticketclose", {
    help = "Close a ticket (yours, or any if you are the staff)",
    args = { { "ticket", "int", min = 1 }, { "reason", "text", optional = true } },
    run = function(ctx, a) wrap(ctx, Tickets.Close(a.ticket, ctx.ply, a.reason)) end,
})

Commands.Register("ogp_ticketreopen", {
    help = "Open a closed ticket again", args = { { "ticket", "int", min = 1 } },
    run = function(ctx, a) wrap(ctx, Tickets.Reopen(a.ticket, ctx.ply)) end,
})

Commands.Register("ogp_ticketclaim", {
    help = "Take a ticket", permission = "ogp_core.tickets", args = { { "ticket", "int", min = 1 } },
    run = function(ctx, a) wrap(ctx, Tickets.Claim(a.ticket, ctx.ply)) end,
})

Commands.Register("ogp_ticketrelease", {
    help = "Let go of a ticket you took", permission = "ogp_core.tickets", args = { { "ticket", "int", min = 1 } },
    run = function(ctx, a) wrap(ctx, Tickets.Release(a.ticket, ctx.ply)) end,
})
