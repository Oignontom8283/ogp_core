return function(T, Mock, root)
    local CITIZEN = { name = "Citizen", color = { r = 20, g = 150, b = 20 }, salary = 45, default = true, category = "Citizens",
        models = { "models/player/group01/male_02.mdl", "models/player/group01/female_01.mdl" } }
    local POLICE = { name = "Police officer", color = { r = 25, g = 25, b = 170 }, salary = 65, max = 1, category = "Civil protection",
        weapons = { "weapon_stunstick" }, models = { "models/player/police.mdl" }, order = 5 }
    local CHIEF = { name = "Police chief", salary = 80, max = 1, requires = "police", weapons = { "weapon_pistol" }, order = 6 }

    -- Jobs are registered before any player joins (as a gamemode does while loading).
    local function setup(opts)
        opts = opts or {}
        local world = Mock.NewWorld(root, { darkrp = opts.darkrp })
        local server = world:NewServer()
        if opts.files then for path, text in pairs(opts.files) do server.files[path] = text end end
        server:Load()
        local Jobs = server.env.OGP.Jobs
        if not opts.noJobs then
            Jobs.Register("citizen", CITIZEN)
            Jobs.Register("police", POLICE)
            Jobs.Register("chief", CHIEF)
        end
        server:Run("InitPostEntity")
        world:Flush()
        return world, server, Jobs
    end

    local function join(world, server, name)
        local client = world:NewClient(name)
        server:Run("PlayerInitialSpawn", client.localPlayer)
        client:Boot()
        world:Flush()
        return client, server.env.OGP.Players.GetByEntity(client.localPlayer)
    end

    local function classes(ply)
        local out = {}
        for _, w in ipairs(ply.weapons) do out[#out + 1] = w:GetClass() end
        return table.concat(out, ",")
    end

    T.test("definitions get their defaults and come in menu order", function()
        local _, _, Jobs = setup()
        local chief = Jobs.Get("chief")
        T.eq(chief.category, "Other")
        T.eq(chief.description, "")
        T.eq(chief.models[1], "models/player/group01/male_01.mdl")
        T.eq(chief.color.r, 255)
        local names = {}
        for _, def in ipairs(Jobs.GetAll()) do names[#names + 1] = def.id end
        T.eq(table.concat(names, ","), "citizen,police,chief")
        T.eq(Jobs.GetDefault(), "citizen")
    end)

    T.test("a wrong definition is refused with the reason", function()
        local _, _, Jobs = setup()
        local ok, err = pcall(Jobs.Register, "bad", { name = "Bad", salary = -3 })
        T.falsy(ok)
        T.contains(err, "'salary' must be a whole number")
        T.falsy(pcall(Jobs.Register, "bad", { salary = 3 }), "the name is required")
        T.falsy(pcall(Jobs.Register, "bad", { name = "Bad", vote = true }), "an unknown field")
        T.falsy(pcall(Jobs.Register, "Bad Id", { name = "Bad" }))
        T.eq(Jobs.Get("bad"), nil)
    end)

    T.test("each job has its own team, named and colored like it", function()
        local _, server, Jobs = setup()
        local team = Jobs.Get("police").team
        T.eq(server.env.team.GetName(team), "Police officer")
        T.eq(server.env.team.GetColor(team).b, 170)
        T.truthy(Jobs.Get("citizen").team ~= team)
    end)

    T.test("OGP numbers its jobs from 501; an addon may ask for a team below that, once", function()
        local _, server, Jobs = setup()
        T.truthy(Jobs.Get("citizen").team >= Jobs.FIRST_TEAM)
        Jobs.Register("cook", { name = "Cook" }, { team = 1 })
        T.eq(Jobs.Get("cook").team, 1)
        T.eq(server.env.team.GetName(1), "Cook")
        Jobs.Register("cook", { name = "Chef" }, { team = 1 })
        T.eq(Jobs.Get("cook").name, "Chef", "registering again with its own team is fine")
        T.falsy(pcall(Jobs.Register, "baker", { name = "Baker" }, { team = 1 }), "the team is taken")
        T.eq(Jobs.Get("baker"), nil)
        T.falsy(pcall(Jobs.Register, "baker", { name = "Baker" }, { team = Jobs.FIRST_TEAM }))
        T.falsy(pcall(Jobs.Register, "baker", { name = "Baker" }, { team = 0 }))
    end)

    T.test("a new player gets the default job, its team and its model", function()
        local world, server, Jobs = setup()
        local client, player = join(world, server, "alice")
        T.eq(player.job.Get(), "citizen")
        T.eq(Jobs.Of(client.localPlayer), "citizen")
        T.eq(client.localPlayer:Team(), Jobs.Get("citizen").team)
        T.eq(server:Run("PlayerSetModel", client.localPlayer), true)
        T.eq(client.localPlayer.model, "models/player/group01/male_02.mdl")
    end)

    T.test("becoming a job changes team and weapons, and the old job's weapons go", function()
        local world, server, Jobs = setup()
        local client, player = join(world, server, "alice")
        server.env.OGP.Jobs.Config.job_change_delay = 0
        T.truthy(player.job.Become("police"))
        T.eq(player.job.Get(), "police")
        T.eq(client.localPlayer:Team(), Jobs.Get("police").team)
        T.eq(classes(client.localPlayer), "weapon_stunstick")
        T.eq(client.localPlayer.model, "models/player/police.mdl")
        T.truthy(player.job.Become("chief"))
        T.eq(classes(client.localPlayer), "weapon_pistol", "the stunstick of the police officer is taken")
    end)

    T.test("the rules: same job, delay, required job, limit, and the veto of an addon", function()
        local world, server = setup()
        local _, alice = join(world, server, "alice")
        local _, bob = join(world, server, "bob")
        T.eq(select(2, alice.job.Become("citizen")), "you already are Citizen")
        T.eq(select(2, alice.job.Become("chief")), "you must be Police officer first")
        world.time = 100
        T.truthy(alice.job.Become("police"))
        T.contains(select(2, alice.job.Become("citizen")), "wait 10 seconds")
        world.time = 200
        T.eq(select(2, bob.job.Become("police")), "there are already as many Police officer as allowed")
        server.env.hook.Add("OGP.JobCanBecome", "test", function(p, id) if id == "police" then return false, "no license" end end)
        T.truthy(alice.job.Become("citizen"))
        T.eq(select(2, bob.job.Become("police")), "no license")
        T.eq(select(2, bob.job.Become("nothing")), "there is no such job")
    end)

    T.test("OGP.JobChanging can refuse, OGP.JobChanged tells the change; Set ignores the rules", function()
        local world, server = setup()
        local _, alice = join(world, server, "alice")
        local changes = {}
        server.env.hook.Add("OGP.JobChanged", "test", function(p, old, new, reason) changes[#changes + 1] = old .. ">" .. new .. ":" .. reason end)
        server.env.hook.Add("OGP.JobChanging", "test", function(p, old, new) if new == "police" then return false end end)
        world.time = 100
        T.falsy(alice.job.Become("police"))
        T.eq(alice.job.Get(), "citizen")
        server.env.hook.Remove("OGP.JobChanging", "test")
        T.truthy(alice.job.Set("chief", "promoted"))
        T.eq(alice.job.Get(), "chief")
        T.eq(table.concat(changes, ";"), "citizen>chief:promoted")
    end)

    T.test("paydays pay the salary of the job; OGP.JobPayday can change or stop it", function()
        local world, server = setup()
        local _, alice = join(world, server, "alice")
        local _, bob = join(world, server, "bob")
        alice.job.Set("police")
        server.env.hook.Add("OGP.JobPayday", "test", function(p, amount)
            if p == bob then return false end
        end)
        world.time = 1
        server:Run("Think")
        world.time = 1 + 299
        server:Run("Think")
        T.eq(alice.money.Get(), 0, "not yet")
        world.time = 1 + 300
        server:Run("Think")
        T.eq(alice.money.Get(), 65)
        T.eq(bob.money.Get(), 0)
        server.env.hook.Add("OGP.JobPayday", "test", function() return 7 end)
        server.env.OGP.Jobs.Payday()
        T.eq(alice.money.Get(), 72)
    end)

    T.test("the spawn loadout gives the job's weapons through the chain", function()
        local world, server = setup()
        local client, alice = join(world, server, "alice")
        alice.job.Set("police")
        client.localPlayer:StripWeapons()
        T.eq(server:Run("PlayerLoadout", client.localPlayer), true)
        T.eq(classes(client.localPlayer), "weapon_stunstick")
    end)

    T.test("a player picks a model among the job's", function()
        local world, server = setup()
        local client, alice = join(world, server, "alice")
        T.truthy(alice.job.SetModel("models/player/group01/female_01.mdl"))
        T.eq(client.localPlayer.model, "models/player/group01/female_01.mdl")
        server:Run("PlayerSetModel", client.localPlayer)
        T.eq(client.localPlayer.model, "models/player/group01/female_01.mdl", "kept at the next spawn")
        T.falsy(alice.job.SetModel("models/player/police.mdl"))
    end)

    T.test("the server owner's changes are written apart and win over the code", function()
        local _, server, Jobs = setup()
        T.truthy(Jobs.Set("police", { salary = 90, max = 4 }))
        T.eq(Jobs.Get("police").salary, 90)
        local text = server.files["ogp/jobs/police.json"]
        T.contains(text, "\"salary\":90")
        T.contains(text, "\"format\":1")
        T.falsy(string.find(text, "Police officer", 1, true), "only what differs is written")
        Jobs.Register("police", POLICE) -- an update of the addon registers the defaults again
        T.eq(Jobs.Get("police").salary, 90)
        local ok, why = Jobs.Set("police", { salary = "a lot" })
        T.falsy(ok)
        T.contains(why, "salary")
        T.eq(Jobs.Get("police").salary, 90, "a refused change changes nothing")
        T.truthy(Jobs.Reset("police"))
        T.eq(Jobs.Get("police").salary, 65)
        T.eq(server.files["ogp/jobs/police.json"], nil)
    end)

    T.test("a file edited by hand is read; a broken one is reported and ignored", function()
        local _, server, Jobs = setup({ files = {
            ["ogp/jobs/police.json"] = '{"format":1,"salary":120}',
            ["ogp/jobs/citizen.json"] = '{not json',
        } })
        T.eq(Jobs.Get("police").salary, 120)
        T.eq(Jobs.Get("citizen").salary, 45)
        T.contains(server:Text(), "citizen")
        server:EditFile("ogp/jobs/police.json", '{"format":1,"salary":"x"}')
        Jobs.Reload()
        T.eq(Jobs.Get("police").salary, 65, "refused changes fall back to the defaults")
        T.contains(server:Text(), "are refused")
    end)

    T.test("addons declare their fields; blocks of other addons are kept", function()
        local _, server, Jobs = setup()
        Jobs.RegisterField("ogp_rp.vote", { type = "boolean", default = false, description = "Elected" })
        T.eq(Jobs.GetField("police", "ogp_rp.vote"), false)
        T.eq(Jobs.GetField("police", "salary"), 65)
        Jobs.Register("mayor", { name = "Mayor", extensions = { ogp_rp = { vote = true }, other_addon = { badge = "gold" } } })
        T.eq(Jobs.GetField("mayor", "ogp_rp.vote"), true)
        T.eq(Jobs.GetField("mayor", "other_addon.badge"), "gold")
        T.truthy(Jobs.Set("police", { ["ogp_rp.vote"] = true }))
        T.eq(Jobs.GetField("police", "ogp_rp.vote"), true)
        T.contains(server.files["ogp/jobs/police.json"], "ogp_rp")
        T.falsy(Jobs.Set("police", { ["ogp_rp.vote"] = "yes" }))
        T.falsy(pcall(Jobs.RegisterField, "novote", { type = "boolean" }))
        T.falsy(pcall(Jobs.RegisterField, "x.y", { type = "color" }))
    end)

    T.test("clients get the definitions and the teams", function()
        local world, server = setup()
        local client = join(world, server, "alice")
        local CJobs = client.env.OGP.Jobs
        T.eq(CJobs.Get("police").name, "Police officer")
        T.eq(CJobs.GetAll()[1].id, "citizen")
        T.eq(client.env.team.GetName(CJobs.Get("chief").team), "Police chief")
        T.eq(CJobs.Of(client.localPlayer), "citizen")
        server.env.OGP.Jobs.Set("police", { name = "Officer" })
        world:Flush()
        T.eq(CJobs.Get("police").name, "Officer", "changes are sent again")
    end)

    T.test("a removed job sends its players back to the default job", function()
        local world, server, Jobs = setup()
        local _, alice = join(world, server, "alice")
        alice.job.Set("police")
        T.truthy(Jobs.Unregister("police"))
        T.eq(alice.job.Get(), "citizen")
    end)

    T.test("under DarkRP the jobs of the core stay off", function()
        local world, server, Jobs = setup({ darkrp = true })
        T.falsy(Jobs.IsEnabled())
        local client, alice = join(world, server, "alice")
        T.eq(Jobs.Of(client.localPlayer), nil, "no job is given")
        T.eq(server:Run("PlayerLoadout", client.localPlayer), nil, "DarkRP's loadout is left alone")
        T.falsy(alice.job.Become("police"))
    end)

    T.test("without any job registered nothing changes for the gamemode", function()
        local world, server = setup({ noJobs = true })
        local client = join(world, server, "alice")
        T.eq(server:Run("PlayerLoadout", client.localPlayer), nil)
        T.eq(server:Run("PlayerSetModel", client.localPlayer), nil)
    end)

    T.test("a file no addon registers is a job of the server owner's, read at start", function()
        local world, server, Jobs = setup({ noJobs = true, files = {
            ["ogp/jobs/baker.json"] = '{"format":1,"name":"Baker","salary":30,"default":true}',
            ["ogp/jobs/nameless.json"] = '{"format":1,"salary":3}',
            ["ogp/jobs/broken.json"] = '{nope',
        } })
        T.eq(Jobs.Get("baker").salary, 30)
        T.truthy(Jobs.IsFromData("baker"))
        T.eq(Jobs.Get("nameless").name, "nameless", "the id is the name when there is none")
        local _, alice = join(world, server, "alice")
        T.eq(alice.job.Get(), "baker")
        T.eq(Jobs.Get("broken"), nil)
    end)

    T.test("the server owner creates, changes and deletes jobs of their own; the jobs of addons are reset, not deleted", function()
        local _, server, Jobs = setup()
        T.truthy(Jobs.Create("baker", { name = "Baker", salary = 30 }))
        T.contains(server.files["ogp/jobs/baker.json"], "Baker")
        T.falsy(Jobs.Create("baker", { name = "Again" }))
        T.falsy(Jobs.Create("bad", { salary = -1 }))
        T.truthy(Jobs.Set("baker", { salary = 35 }))
        Jobs.Reload()
        T.eq(Jobs.Get("baker").salary, 35)
        T.eq(Jobs.Get("baker").name, "Baker", "kept through a reload")
        T.falsy(Jobs.Reset("baker"))
        T.falsy(Jobs.Delete("police"))
        T.truthy(Jobs.Delete("baker"))
        T.eq(Jobs.Get("baker"), nil)
        T.eq(server.files["ogp/jobs/baker.json"], nil)
    end)

    T.test("an addon that registers a job made in a file takes it over: the file becomes its changes", function()
        local _, _, Jobs = setup({ noJobs = true, files = { ["ogp/jobs/baker.json"] = '{"format":1,"name":"Baker","salary":30}' } })
        Jobs.Register("baker", { name = "Baker", salary = 10, max = 2 })
        T.falsy(Jobs.IsFromData("baker"))
        T.eq(Jobs.Get("baker").salary, 30)
        T.eq(Jobs.Get("baker").max, 2)
    end)
end
