-- Jobs: what a player is on the server (citizen, police officer, medic...), their salary, what they spawn with.
--
-- An addon (or a gamemode) declares its jobs in code; the server owner changes them without touching that code:
--   OGP.Jobs.Register("medic", {
--       name = "Medic", description = "Heals people.", color = { r = 47, g = 79, b = 79 },
--       models = { "models/player/group03m/male_02.mdl" }, weapons = { "weapon_medkit" },
--       salary = 45, max = 3, category = "Citizens", requires = nil, default = false, order = 10,
--       extensions = { my_addon = { vote = false } },
--   })
-- What the code gives are the defaults. What the server owner changes (in game with OGP.Jobs.Set, or by hand in
-- garrysmod/data/ogp/jobs/<id>.json while the server is off) is kept apart, in that file, and wins: an update of the addon
-- never erases it, and OGP.Jobs.Reset(id) brings the defaults back. A file that cannot be read is reported and ignored.
-- The server owner also makes jobs of their own, without code: a file garrysmod/data/ogp/jobs/<id>.json that no addon registers is a
-- whole job (OGP.Jobs.Create writes one, OGP.Jobs.Delete removes it).
--
-- Fields of the core:
--   name (text, required)  description  color {r,g,b}  models {paths}  weapons {classes}  salary (whole, >= 0)
--   max (0: no limit; a whole number of players)  category  requires (the job a player must have to take this one)
--   default (the job new players get)  order (place in menus)
-- Fields of addons live in `extensions.<addon>`; an addon declares them to have them checked and given a default:
--   OGP.Jobs.RegisterField("my_addon.vote", { type = "boolean", default = false, description = "Elected by a vote" })
-- A block of an addon that is not installed is kept as it is.
--
-- Every connected player has the section `player.job`:
--   player.job.Get()  GetDefinition()  Become(id) -> true | false, why   Set(id, reason)  WhyNot(id)  SetModel(path)
-- Hooks: OGP.JobCanBecome(player, id) -> false, "why"   OGP.JobChanging(player, old, new, reason) -> false to refuse
--        OGP.JobChanged(player, old, new, reason)   OGP.JobPayday(player, amount) -> false (no pay) or a number (that amount)
--
-- Jobs are off while the server runs DarkRP (it has its own): OGP.Jobs.IsEnabled() says so.

local Jobs = OGP.Jobs
local Files = OGP.Files
local Objects = OGP.Objects
local Players = OGP.Players

local FORMAT = 1
local ID_PATTERN = "^[a-z][a-z0-9_]*$"
local FIELD_PATTERN = "^([a-z][a-z0-9_]*)%.([a-z][a-z0-9_]*)$"
local FOLDER = "ogp/jobs/"
local DEFAULT_MODEL = "models/player/group01/male_01.mdl"

util.AddNetworkString("ogp_jobs")

local Config = OGP.Config.File("ogp_core", {
    description = "Settings of OGP Core.\nEdit a value and save the file: the server reads it again by itself.",
})
Config.Add("salary_interval", 300, "Seconds between two paydays (every player gets the salary of their job)",
    { category = "jobs", min = 10, max = 86400, integer = true, recommendedMin = 60, recommendedMax = 1800 })
Config.Add("job_change_delay", 10, "Seconds a player waits before changing job again",
    { category = "jobs", min = 0, max = 3600, integer = true })
Jobs.Config = Config

Jobs._defaults = Jobs._defaults or {}  -- id -> the definition the code gave
Jobs._overrides = Jobs._overrides or {} -- id -> what the server owner changed (as in the file)
Jobs._fields = Jobs._fields or {}       -- "addon.field" -> declaration
-- Teams of the game: OGP numbers its jobs from 501. Below that, an addon may ask for a team of its own when it registers a job
-- (an addon that stands in for another gamemode needs the same numbers on both sides, from the first line of a shared file).
Jobs.FIRST_TEAM = 501
Jobs._nextTeam = Jobs._nextTeam or Jobs.FIRST_TEAM
local teams = Jobs._teams or {}         -- id -> team index, stable while the server runs
Jobs._teams = teams

function Jobs.IsEnabled()
    return not (OGP.DarkRP and OGP.DarkRP.IsRunning())
end

-- Values -------------------------------------------------------------------------------------------------------------

local function deepCopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = deepCopy(v) end
    return out
end

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function isList(value, itemType)
    if type(value) ~= "table" then return false end
    local n = 0
    for _ in pairs(value) do n = n + 1 end
    if n ~= #value then return false end
    for _, item in ipairs(value) do if type(item) ~= itemType then return false end end
    return true
end

local function isWhole(value) return type(value) == "number" and value >= 0 and value % 1 == 0 end

-- The fields of the core: how each is checked, and its default.
local CORE = {
    name = { check = function(v) return type(v) == "string" and v ~= "" end, what = "a text" },
    description = { check = function(v) return type(v) == "string" end, what = "a text", default = "" },
    color = {
        check = function(v)
            return type(v) == "table" and isWhole(v.r) and isWhole(v.g) and isWhole(v.b) and v.r <= 255 and v.g <= 255 and v.b <= 255
        end,
        what = "a color { r, g, b } (0 to 255)", default = { r = 255, g = 255, b = 255 },
    },
    models = { check = function(v) return isList(v, "string") end, what = "a list of model paths", default = { DEFAULT_MODEL } },
    weapons = { check = function(v) return isList(v, "string") end, what = "a list of weapon classes", default = {} },
    salary = { check = isWhole, what = "a whole number, 0 or more", default = 0 },
    max = { check = isWhole, what = "a whole number, 0 or more (0: no limit)", default = 0 },
    category = { check = function(v) return type(v) == "string" and v ~= "" end, what = "a text", default = "Other" },
    requires = { check = function(v) return type(v) == "string" and string.match(v, ID_PATTERN) ~= nil end, what = "a job id", optional = true },
    default = { check = function(v) return type(v) == "boolean" end, what = "true or false", default = false },
    order = { check = function(v) return type(v) == "number" end, what = "a number", default = 0 },
}

local FIELD_TYPES = {
    boolean = function(v) return type(v) == "boolean" end,
    number = function(v) return type(v) == "number" end,
    string = function(v) return type(v) == "string" end,
    list = function(v) return isList(v, "string") end,
}

-- Declares a field an addon adds to jobs: "addon.field" with { type, default, description, min, max, integer }.
function Jobs.RegisterField(key, spec)
    if type(key) ~= "string" or not string.match(key, FIELD_PATTERN) then
        error("a job field is named '<addon>.<field>' (lowercase), got '" .. tostring(key) .. "'", 2)
    end
    if type(spec) ~= "table" or not FIELD_TYPES[spec.type] then
        error("job field '" .. key .. "': type must be boolean, number, string or list", 2)
    end
    if spec.default ~= nil and not FIELD_TYPES[spec.type](spec.default) then
        error("job field '" .. key .. "': the default is not a " .. spec.type, 2)
    end
    Jobs._fields[key] = deepCopy(spec)
    Jobs._Rebuild()
end

function Jobs.GetFields()
    local out = {}
    for key, spec in pairs(Jobs._fields) do out[key] = deepCopy(spec) end
    return out
end

local function checkField(key, spec, value)
    if not FIELD_TYPES[spec.type](value) then return "must be a " .. spec.type end
    if spec.type == "number" then
        if spec.integer and value % 1 ~= 0 then return "must be a whole number" end
        if spec.min and value < spec.min then return "must be at least " .. spec.min end
        if spec.max and value > spec.max then return "must be at most " .. spec.max end
    end
    return nil
end

-- Checks a whole definition and fills the defaults. Returns the definition, or nil and why.
local function validate(id, def)
    if type(def) ~= "table" then return nil, "a job is a table of fields" end
    local out = { id = id }
    for key, value in pairs(def) do
        if key ~= "extensions" and key ~= "id" and key ~= "format" and not CORE[key] then
            return nil, "unknown field '" .. tostring(key) .. "' (an addon's field goes in extensions.<addon>)"
        end
    end
    for key, spec in pairs(CORE) do
        local value = def[key]
        if value == nil then
            if spec.default == nil and not spec.optional then return nil, "'" .. key .. "' is required" end
            value = deepCopy(spec.default)
        elseif not spec.check(value) then
            return nil, "'" .. key .. "' must be " .. spec.what
        end
        out[key] = deepCopy(value)
    end
    if #out.models == 0 then out.models = { DEFAULT_MODEL } end

    out.extensions = {}
    if def.extensions ~= nil then
        if type(def.extensions) ~= "table" then return nil, "'extensions' must be a table" end
        for addon, block in pairs(def.extensions) do
            if type(block) ~= "table" then return nil, "extensions." .. tostring(addon) .. " must be a table" end
            out.extensions[addon] = deepCopy(block)
        end
    end
    for key, spec in pairs(Jobs._fields) do
        local addon, field = string.match(key, FIELD_PATTERN)
        local block = out.extensions[addon] or {}
        if block[field] == nil then
            block[field] = deepCopy(spec.default)
        else
            local why = checkField(key, spec, block[field])
            if why then return nil, "'" .. key .. "' " .. why end
        end
        if next(block) ~= nil then out.extensions[addon] = block end
    end
    return out
end

-- The defaults with the server owner's changes on top (fields, and each field of each block of extensions).
local function merged(id)
    local base = deepCopy(Jobs._defaults[id])
    local over = Jobs._overrides[id]
    if not over then return base end
    for key, value in pairs(over) do
        if key == "extensions" and type(value) == "table" then
            base.extensions = base.extensions or {}
            for addon, block in pairs(value) do
                if type(block) == "table" then
                    base.extensions[addon] = base.extensions[addon] or {}
                    for field, v in pairs(block) do base.extensions[addon][field] = deepCopy(v) end
                end
            end
        elseif key ~= "format" and key ~= "id" then
            base[key] = deepCopy(value)
        end
    end
    return base
end

-- Clients ----------------------------------------------------------------------------------------------------------------

local function payload()
    return util.TableToJSON({ order = Jobs._order, list = Jobs._list })
end

local function send(ply)
    net.Start("ogp_jobs")
    net.WriteString(payload())
    if ply then net.Send(ply) else net.Broadcast() end
end

local sendPending = false
local function sendSoon()
    if sendPending then return end
    sendPending = true
    timer.Simple(0, function()
        sendPending = false
        send()
    end)
end

OGP.Net.OnReady("ogp_core.jobs", function(ply) send(ply) end)

-- Building the list ------------------------------------------------------------------------------------------------------

-- Works out every job again from its defaults and the server owner's changes.
function Jobs._Rebuild()
    local list, order = {}, {}
    for id in pairs(Jobs._defaults) do
        local def, why = validate(id, merged(id))
        if not def and Jobs._overrides[id] then
            OGP.Log.Error("job '%s': the changes in %s%s.json are refused (%s); using the defaults", id, FOLDER, id, why)
            def, why = validate(id, deepCopy(Jobs._defaults[id]))
        end
        if def then
            def.team = teams[id]
            list[id] = def
            order[#order + 1] = id
        else
            OGP.Log.Error("job '%s' is refused: %s", id, tostring(why))
        end
    end
    for id, def in pairs(list) do
        if def.requires and not list[def.requires] then
            OGP.Log.Warn("job '%s' requires the job '%s', which does not exist", id, def.requires)
        end
    end
    Jobs._list, Jobs._order = list, order
    Jobs._Sort()
    Jobs._SetUpTeams()
    sendSoon()
end

local function fileOf(id) return FOLDER .. id .. ".json" end

Jobs._dataOnly = Jobs._dataOnly or {}

local function giveTeam(id, wanted)
    if wanted then
        for other, index in pairs(teams) do
            if index == wanted and other ~= id then error("the team " .. wanted .. " is already the one of the job '" .. other .. "'", 3) end
        end
        teams[id] = wanted
        return
    end
    if not teams[id] then
        teams[id] = Jobs._nextTeam
        Jobs._nextTeam = Jobs._nextTeam + 1
    end
end

local function readOverrides(id)
    local path = fileOf(id)
    if not file.Exists(path, "DATA") then return nil end
    local data = Files.ReadJSON(path, FORMAT)
    if not data then
        OGP.Log.Error("job '%s': %s cannot be read (it must be JSON with \"format\": %d); it is ignored", id, path, FORMAT)
        return nil
    end
    return data
end

-- Declares a job (the defaults; see the top of the file). Registering it again replaces the defaults.
-- opts.team: the team of the game the job is, from 1 to FIRST_TEAM - 1 (otherwise OGP chooses one).
function Jobs.Register(id, def, opts)
    if type(id) ~= "string" or not string.match(id, ID_PATTERN) then
        error("a job id is lowercase letters, digits and underscores, got '" .. tostring(id) .. "'", 2)
    end
    local checked, why = validate(id, def)
    if not checked then error("job '" .. id .. "': " .. why, 2) end
    local wanted = opts and opts.team
    if wanted ~= nil and not (type(wanted) == "number" and wanted % 1 == 0 and wanted >= 1 and wanted < Jobs.FIRST_TEAM) then
        error("job '" .. id .. "': the team must be a whole number from 1 to " .. (Jobs.FIRST_TEAM - 1), 2)
    end
    giveTeam(id, wanted)
    Jobs._defaults[id] = deepCopy(def)
    Jobs._dataOnly[id] = nil
    Jobs._overrides[id] = readOverrides(id)
    Jobs._Rebuild()
    return true
end

-- Jobs made by the server owner alone: a file in garrysmod/data/ogp/jobs/ that no code registers is a whole job of its own (it needs at
-- least a name). Their defaults are nothing but their id as name, so the file holds everything.
local function dataDefaults(id) return { name = id } end

function Jobs.IsFromData(id) return Jobs._dataOnly[id] == true end

-- Reads the jobs the server owner made in files (called at start and by Reload).
function Jobs.LoadFiles()
    for _, name in ipairs((file.Find(FOLDER .. "*.json", "DATA"))) do
        local id = string.match(name, "^(.-)%.json$")
        if id and string.match(id, ID_PATTERN) and (not Jobs._defaults[id] or Jobs._dataOnly[id]) then
            local data = readOverrides(id) -- a file that cannot be read is reported there, and makes no job
            if data then
                Jobs._defaults[id] = dataDefaults(id)
                Jobs._dataOnly[id] = true
                giveTeam(id)
                Jobs._overrides[id] = data
            end
        end
    end
    for id in pairs(Jobs._dataOnly) do
        if not file.Exists(fileOf(id), "DATA") then
            Jobs._defaults[id], Jobs._overrides[id], Jobs._dataOnly[id] = nil, nil, nil
        end
    end
end

-- Makes a job of the server owner's (written to its file). Returns true, or false and why.
function Jobs.Create(id, def)
    if type(id) ~= "string" or not string.match(id, ID_PATTERN) then return false, "a job id is lowercase letters, digits and underscores" end
    if Jobs._defaults[id] then return false, "the job '" .. id .. "' already exists" end
    local ok, why = validate(id, def)
    if not ok then return false, why end
    Jobs._defaults[id] = dataDefaults(id)
    Jobs._dataOnly[id] = true
    giveTeam(id)
    local written = deepCopy(def)
    written.format, written.id = FORMAT, id
    Jobs._overrides[id] = written
    Files.WriteJSON(fileOf(id), written)
    Jobs._Rebuild()
    hook.Run("OGP.JobEdited", id)
    return true
end

-- Deletes a job of the server owner's (a job of an addon cannot be deleted: Reset gives its defaults back).
function Jobs.Delete(id)
    if not Jobs._defaults[id] then return false, "no job '" .. tostring(id) .. "'" end
    if not Jobs._dataOnly[id] then return false, "the job '" .. id .. "' comes from an addon: reset it instead" end
    file.Delete(fileOf(id))
    Jobs._dataOnly[id] = nil
    Jobs.Unregister(id)
    hook.Run("OGP.JobEdited", id)
    return true
end

function Jobs.Unregister(id)
    if not Jobs._defaults[id] then return false end
    Jobs._defaults[id], Jobs._overrides[id] = nil, nil
    Jobs._Rebuild()
    for _, player in ipairs(Players.GetAll()) do
        if player.job.Get() == id then player.job.Set(Jobs.GetDefault(), "job removed") end
    end
    return true
end

-- The job new players get: the first one marked default, else the first of the menu.
function Jobs.GetDefault()
    for _, id in ipairs(Jobs._order) do
        if Jobs._list[id].default then return id end
    end
    return Jobs._order[1]
end

-- Changes a job for the server (the server owner's change, written to its file). `changes` holds core fields and/or
-- "addon.field" keys and/or an `extensions` table. Returns true, or false and why (nothing is changed then).
function Jobs.Set(id, changes)
    if not Jobs._defaults[id] then return false, "no job '" .. tostring(id) .. "'" end
    if type(changes) ~= "table" then error("Jobs.Set needs a table of changes", 2) end
    local over = deepCopy(Jobs._overrides[id] or {})
    over.extensions = over.extensions or {}
    for key, value in pairs(changes) do
        local addon, field = string.match(tostring(key), FIELD_PATTERN)
        if key == "extensions" then
            for a, block in pairs(value) do
                over.extensions[a] = over.extensions[a] or {}
                for f, v in pairs(block) do over.extensions[a][f] = deepCopy(v) end
            end
        elseif addon then
            over.extensions[addon] = over.extensions[addon] or {}
            over.extensions[addon][field] = deepCopy(value)
        else
            over[key] = deepCopy(value)
        end
    end
    local previous = Jobs._overrides[id]
    Jobs._overrides[id] = over
    local ok, why = validate(id, merged(id))
    if not ok then
        Jobs._overrides[id] = previous
        return false, why
    end

    -- only what differs from the defaults is written
    local defaults = Jobs._defaults[id]
    local written = { format = FORMAT, id = id }
    for key, value in pairs(over) do
        if key ~= "extensions" and key ~= "format" and key ~= "id" and not same(value, defaults[key]) then written[key] = value end
    end
    for addon, block in pairs(over.extensions) do
        local base = defaults.extensions and defaults.extensions[addon] or {}
        for field, value in pairs(block) do
            if not same(value, base[field]) then
                written.extensions = written.extensions or {}
                written.extensions[addon] = written.extensions[addon] or {}
                written.extensions[addon][field] = value
            end
        end
    end
    local onlyIds = true
    for key in pairs(written) do if key ~= "format" and key ~= "id" then onlyIds = false end end
    if onlyIds then
        Jobs._overrides[id] = nil
        file.Delete(fileOf(id))
    else
        Jobs._overrides[id] = written
        Files.WriteJSON(fileOf(id), written)
    end
    Jobs._Rebuild()
    hook.Run("OGP.JobEdited", id)
    return true
end

-- Forgets the server owner's changes to a job: the code's defaults again (a job of the server owner's is deleted instead).
function Jobs.Reset(id)
    if not Jobs._defaults[id] then return false, "no job '" .. tostring(id) .. "'" end
    if Jobs._dataOnly[id] then return false, "the job '" .. id .. "' is the server owner's: delete it instead" end
    Jobs._overrides[id] = nil
    file.Delete(fileOf(id))
    Jobs._Rebuild()
    hook.Run("OGP.JobEdited", id)
    return true
end

-- Reads the files of every job again (after an edit by hand).
function Jobs.Reload()
    for id in pairs(Jobs._defaults) do Jobs._overrides[id] = readOverrides(id) end
    Jobs.LoadFiles()
    Jobs._Rebuild()
end

-- Players ------------------------------------------------------------------------------------------------------------------

local lastChange = setmetatable({}, { __mode = "k" }) -- player entity -> time of their last change
local chosenModel = setmetatable({}, { __mode = "k" }) -- player entity -> model they picked among their job's

local function modelFor(ply, def)
    local chosen = chosenModel[ply]
    for _, model in ipairs(def.models) do
        if model == chosen then return model end
    end
    return def.models[1]
end

local function applyModel(ply, def)
    if def and ply.SetModel then ply:SetModel(modelFor(ply, def)) end
end

-- Puts the player in the job: team, model, weapons of the old job taken, weapons of the new one given.
local function apply(player, id, reason)
    local ply = player:GetEntity()
    local old = Jobs.Of(ply)
    local oldDef = old and Jobs._list[old]
    local def = Jobs._list[id]
    ply:SetNW2String(Jobs.NETWORK_KEY, id)
    if def then
        ply:SetTeam(def.team)
        if oldDef and ply.StripWeapon then
            for _, class in ipairs(oldDef.weapons) do ply:StripWeapon(class) end
        end
        applyModel(ply, def)
        if reason ~= "spawn" and ply:Alive() then
            OGP.Loadout.Give(player, { reason = "job", job = id, weapons = deepCopy(def.weapons) })
        end
    end
end

-- Why `player` cannot take job `id` now, or nil.
function Jobs.WhyNot(player, id)
    local def = Jobs._list[id]
    if not def then return "there is no such job" end
    local ply = player:GetEntity()
    local current = Jobs.Of(ply)
    if current == id then return "you already are " .. def.name end
    local wait = Config.job_change_delay - (CurTime() - (lastChange[ply] or -math.huge))
    if wait > 0 then return string.format("wait %d seconds before changing job again", math.ceil(wait)) end
    if def.requires and current ~= def.requires then
        local need = Jobs._list[def.requires]
        return "you must be " .. (need and need.name or def.requires) .. " first"
    end
    if def.max > 0 and Jobs.Count(id) >= def.max then return "there are already as many " .. def.name .. " as allowed" end
    local allowed, why = hook.Run("OGP.JobCanBecome", player, id)
    if allowed == false then return why or "you cannot take that job" end
    return nil
end

local function change(player, id, reason)
    local ply = player:GetEntity()
    local old = Jobs.Of(ply)
    if hook.Run("OGP.JobChanging", player, old, id, reason) == false then return false, "refused by an addon" end
    apply(player, id, reason)
    lastChange[ply] = CurTime()
    hook.Run("OGP.JobChanged", player, old, id, reason)
    return true
end

Objects.RegisterFacet(OGP.Player, "job", function(player)
    local section = {}

    function section.Get() return Jobs.Of(player:GetEntity()) end

    function section.GetDefinition()
        local id = section.Get()
        return id and Jobs._list[id] or nil
    end

    function section.WhyNot(id) return Jobs.WhyNot(player, id) end

    -- Takes the job if the rules allow it. Returns true, or false and why.
    function section.Become(id)
        if not Jobs.IsEnabled() then return false, "jobs are handled by the gamemode" end
        local why = Jobs.WhyNot(player, id)
        if why then return false, why end
        return change(player, id, "chosen")
    end

    -- Puts the player in a job whatever the rules (a demotion, an admin). Returns true, or false and why.
    function section.Set(id, reason)
        if not Jobs._list[id] then return false, "there is no such job" end
        return change(player, id, reason or "set")
    end

    -- Picks the model among the job's models (kept while connected, used at each spawn).
    function section.SetModel(model)
        local def = section.GetDefinition()
        if not def then return false, "no job" end
        for _, m in ipairs(def.models) do
            if m == model then
                chosenModel[player:GetEntity()] = model
                applyModel(player:GetEntity(), def)
                return true
            end
        end
        return false, "that model is not one of the job's"
    end

    return section
end)

-- The life of a player ------------------------------------------------------------------------------------------------------

local function active() return Jobs.IsEnabled() and #Jobs._order > 0 end

hook.Add("PlayerInitialSpawn", "OGP.Jobs", function(ply)
    if not active() then return end
    local player = Players.GetByEntity(ply)
    local id = Jobs.GetDefault()
    if player and id then apply(player, id, "spawn") end
end)

hook.Add("PlayerSetModel", "OGP.Jobs", function(ply)
    if not active() then return end
    local def = Jobs._list[Jobs.Of(ply) or ""]
    if not def then return end
    applyModel(ply, def)
    return true
end)

hook.Add("PlayerLoadout", "OGP.Jobs", function(ply)
    if not active() then return end
    local player = Players.GetByEntity(ply)
    if not player then return end
    local id = Jobs.Of(ply)
    local def = id and Jobs._list[id]
    OGP.Loadout.Give(player, { reason = "spawn", job = id, weapons = def and deepCopy(def.weapons) or {} })
    return true -- the gamemode's own loadout is replaced by the chain
end)

hook.Add("PlayerDisconnected", "OGP.Jobs", function(ply)
    lastChange[ply], chosenModel[ply] = nil, nil
end)

-- Paydays ----------------------------------------------------------------------------------------------------------------------

local nextPayday

-- Pays every connected player the salary of their job (what OGP.JobPayday allows). Called every salary_interval seconds.
function Jobs.Payday()
    for _, player in ipairs(Players.GetAll()) do
        local def = player.job.GetDefinition()
        local amount = def and def.salary or 0
        local decided = hook.Run("OGP.JobPayday", player, amount)
        if decided == false then
            amount = 0
        elseif type(decided) == "number" then
            amount = math.max(0, math.floor(decided))
        end
        if amount > 0 then
            local ok = player.money.Add(amount, "salary")
            if ok and player.Notice then player:Notice("Payday! You received " .. OGP.Money.Format(amount) .. ".", "hint") end
        end
    end
end

hook.Add("Think", "OGP.JobsPayday", function()
    if not active() then return end
    local now = CurTime()
    if not nextPayday then nextPayday = now + Config.salary_interval return end
    if now < nextPayday then return end
    nextPayday = now + Config.salary_interval
    Jobs.Payday()
end)

-- Start -----------------------------------------------------------------------------------------------------------------------

OGP.Permissions.Register("ogp_core.jobs", { description = "Create, change and delete jobs" })
Jobs.LoadFiles()
Jobs._Rebuild()
