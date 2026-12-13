-- Configuration files: an addon declares its settings in one line each; OGP creates a commented file that
-- people can edit by hand, keeps it in step with the game, and reloads it when it changes.
--
--   local Config = OGP.Config.File("my_addon")              -- garrysmod/data/my_addon/config.txt
--   -- or, with the text under the header's first line ("<id> - <name>") written by the addon:
--   local Config = OGP.Config.File("my_addon", { description = "Settings of my addon.\nEdit and save: it reloads." })
--   Config.Add("barrel_limit", 5, "Barrels a player can have", { category = "spawning/props", min = 1, max = 100, recommendedMax = 20 })
--   Config.Add("difficulty", "normal", "How hard NPCs are", { enum = { "easy", "normal", "hard" } })
--   Config.Add("menu_key", OGP.Key.F6, "Key that opens the menu", { type = "key" })
--
--   Config.barrel_limit          -- read it like a variable
--   Config.barrel_limit = 8      -- change it: checked, kept, and written to the file
--
-- The file is TOML written in a .txt file (the game only writes some extensions). A change made by hand is
-- picked up within a few seconds; a change made in game only touches the value's own line, so comments and
-- anything else in the file stay.

local Fields = OGP.Config.Fields
local Toml = OGP.Toml
local Config = OGP.Config

Config._files = Config._files or {}

local LEGACY_FOLDER = "ogp/config/" -- where the files were kept before they moved to the addon's own folder
local NAME_PATTERN = "^[a-z][a-z0-9_]*$"
local POLL_INTERVAL = 5
local MAX_FILE = 1048576 -- a configuration file is never this big: past it, the file is left alone

local function stampOf(path)
    if not file.Exists(path, "DATA") then return "" end
    return tostring(file.Time(path, "DATA")) .. ":" .. tostring(file.Size(path, "DATA"))
end

-- A file ------------------------------------------------------------------------------------------------------

local function sameValue(a, b)
    return a == b
end

local function schedule(state)
    if state.scheduled then return end
    state.scheduled = true
    timer.Simple(0, function() state.flush() end)
end

-- Gives an entry a new value in memory and tells whoever listens. Does not touch the file.
local function assign(state, entry, value)
    local old = entry.value
    if sameValue(old, value) then return false end
    entry.value = value
    local warning = Fields.Warning(entry.field, value)
    if warning then
        OGP.Log.Warn("%s: %s = %s %s", state.name, entry.key, Fields.Show(entry.field, value), warning)
    end
    for _, listener in ipairs(state.listeners[entry.key] or {}) do
        local ok, err = pcall(listener, value, old)
        if not ok then OGP.Log.Error("config listener for %s.%s failed: %s", state.name, entry.key, tostring(err)) end
    end
    hook.Run("OGP.ConfigChanged", state.name, entry.key, value, old)
    return true
end

-- Takes the value from the file for one entry. Returns "missing", "invalid", "ok".
local function readEntry(state, entry)
    local parsed = Toml.Find(state.doc, entry.field.section, entry.key)
    if not parsed then return "missing" end
    local ok, value = Fields.FromToml(entry.field, parsed.value, parsed.raw)
    if not ok then
        OGP.Log.Error("%s line %d: '%s' %s (the value stays %s)", state.path, parsed.line, entry.key, value, Fields.Show(entry.field, entry.value))
        return "invalid"
    end
    assign(state, entry, value)
    return "ok"
end

local function loadDocument(state)
    local text = file.Read(state.path, "DATA")
    state.exists = text ~= nil
    -- A file that is far too big is not a configuration file (and may not be ours): it is not read, and not written over.
    state.blocked = type(text) == "string" and #text > MAX_FILE
    if state.blocked then
        OGP.Log.Error("%s is too big to be a configuration file (%d bytes, at most %d): it is not read and not changed", state.path, #text, MAX_FILE)
        text = ""
    end
    state.doc = Toml.Parse(text or "")
    state.stamp = stampOf(state.path)
    for _, e in ipairs(state.doc.errors) do
        OGP.Log.Error("%s line %d: %s", state.path, e.line, e.message)
    end
end

-- The comment lines at the top of the file: "<id> - <name>", then the description of the addon, or the one
-- the addon gave the file.
local function headerLines(state)
    local record = OGP.Addon.Get(state.addon)
    local name = record and record.name or state.addon
    local lines = { name ~= state.addon and (state.addon .. " - " .. name) or state.addon }

    local description = state.description or (record and record.description)
    if description and description ~= "" then
        for line in string.gmatch(description .. "\n", "(.-)\n") do lines[#lines + 1] = line end
    end
    return lines
end

-- A file used to be garrysmod/data/ogp/config/<name>.txt; it is moved to the addon's folder once.
local function migrate(state)
    local legacy = LEGACY_FOLDER .. state.file .. ".txt"
    if file.Exists(state.path, "DATA") or not file.Exists(legacy, "DATA") then return end
    if OGP.Files.WriteText(state.path, file.Read(legacy, "DATA") or "") then
        file.Delete(legacy)
        OGP.Log.Info("moved %s to %s", legacy, state.path)
    end
end

local function newState(name, addon, fileName)
    local state = {
        name = name, addon = addon, file = fileName, path = addon .. "/" .. (addon == fileName and "config" or fileName) .. ".txt",
        entries = {}, order = {}, pending = {}, listeners = {}, scheduled = false,
    }
    migrate(state)

    -- Writes what is waiting: new settings added to the file, changed values patched on their lines.
    function state.flush()
        state.scheduled = false
        if state.blocked and stampOf(state.path) == state.stamp then return end

        -- Edited by hand since we last looked: take its values, our own pending changes win.
        if state.exists and stampOf(state.path) ~= state.stamp then
            local mine = {}
            for key in pairs(state.pending) do mine[key] = state.entries[key].value end
            loadDocument(state)
            for _, entry in ipairs(state.order) do
                if not state.pending[entry.key] then readEntry(state, entry) end
            end
            for key, value in pairs(mine) do state.entries[key].value = value end
        end

        local id = "# " .. state.addon
        local changed = Toml.SetHeader(state.doc, headerLines(state), function(line)
            return line == id or string.sub(line, 1, #id + 3) == id .. " - "
        end)
        local touched = {} -- the settings this write adds or changes
        for _, entry in ipairs(state.order) do
            local parsed = Toml.Find(state.doc, entry.field.section, entry.key)
            if not parsed then
                Toml.AddEntry(state.doc, entry.field.section, entry.key, Fields.ToToml(entry.field, entry.value), Fields.Describe(entry.field))
                touched[#touched + 1] = entry
                changed = true
            elseif state.pending[entry.key] then
                Toml.SetValue(state.doc, parsed, Fields.ToToml(entry.field, entry.value))
                touched[#touched + 1] = entry
                changed = true
            end
        end
        state.pending = {}

        if state.blocked then return end
        if changed or not state.exists then
            local text = Toml.Render(state.doc)
            -- Never write what would not read back: every setting must come out of the new text as it is in memory.
            local problem = state.check(text, touched)
            if problem then
                OGP.Log.Error("%s was not written: %s", state.path, problem)
            elseif OGP.Files.WriteText(state.path, text) then
                state.exists = true
                state.stamp = stampOf(state.path)
            else
                OGP.Log.Error("could not write %s", state.path)
            end
        end
    end

    -- Reads `text` as the file will be, and says whether a setting that was written does not read back as it is (nil if all is well).
    function state.check(text, touched)
        local doc = Toml.Parse(text)
        for _, entry in ipairs(touched) do
            local parsed = Toml.Find(doc, entry.field.section, entry.key)
            if not parsed then return "the setting '" .. entry.key .. "' is missing from it" end
            local ok, value = Fields.FromToml(entry.field, parsed.value, parsed.raw)
            if not ok then return "the setting '" .. entry.key .. "' would read back as an error (" .. tostring(value) .. ")" end
            if value ~= entry.value then return "the setting '" .. entry.key .. "' would read back as another value" end
        end
        return nil
    end

    loadDocument(state)
    return state
end

-- Files are known by the id of their addon ("shop"), or "<addon>/<file>" for an addon's other files.
local function stateOf(fileName, addon)
    local key = addon == fileName and addon or (addon .. "/" .. fileName)
    local state = Config._files[key]
    if not state then
        state = newState(key, addon, fileName)
        Config._files[key] = state
        schedule(state) -- the header is written (or brought up to date) on the next tick
    end
    return state
end

local function entryOf(state, key)
    local entry = state.entries[key]
    if not entry then error("'" .. state.name .. "' has no setting '" .. tostring(key) .. "'", 3) end
    return entry
end

-- The configuration file `name` (lowercase letters, digits, underscores) of an addon, in the addon's own folder of
-- garrysmod/data: File("shop") is data/shop/config.txt; File("prices", { addon = "shop" }) is data/shop/prices.txt.
-- Asking again gives the same file, so an addon can ask for it from several of its own files.
function Config.File(name, opts)
    if type(name) ~= "string" or not string.match(name, NAME_PATTERN) then
        error("OGP.Config.File: invalid file name '" .. tostring(name) .. "' (lowercase letters, digits, underscores)", 2)
    end
    opts = opts or {}
    if opts.addon ~= nil and (type(opts.addon) ~= "string" or not string.match(opts.addon, NAME_PATTERN)) then
        error("OGP.Config.File: 'addon' must be the id of the addon this file belongs to", 2)
    end
    if opts.description ~= nil and type(opts.description) ~= "string" then
        error("OGP.Config.File: 'description' must be text", 2)
    end

    local state = stateOf(name, opts.addon or name)
    name = state.name
    if opts.description ~= nil then
        state.description = opts.description
        schedule(state)
    end
    if state.public then return state.public end

    local methods = {}

    -- Declares a setting: Add(key, default, description, options). See the top of this file for the options.
    function methods.Add(key, default, description, opts)
        local field, err = Fields.Define(key, default, description, opts)
        if not field then error("OGP.Config " .. name .. ": " .. err, 2) end

        local entry = state.entries[key]
        if entry then
            entry.field = field
        else
            entry = { key = key, field = field, value = field.default }
            state.entries[key] = entry
            state.order[#state.order + 1] = entry
        end
        local outcome = readEntry(state, entry)
        if outcome == "missing" or not state.exists then schedule(state) end
        return true
    end

    -- Changes a setting. Returns true, or false and a message; assigning to the setting raises the message instead.
    function methods.Set(key, value)
        local entry = entryOf(state, key)
        local ok, normalized = Fields.Normalize(entry.field, value)
        if not ok then return false, normalized end
        assign(state, entry, normalized)
        state.pending[key] = true
        schedule(state)
        return true
    end

    -- Changes a setting from text typed by a person ("0.2", "on", "F6"). Returns true, or false and a message.
    function methods.SetFromText(key, text)
        local entry = entryOf(state, key)
        local ok, value = Fields.FromText(entry.field, text)
        if not ok then return false, value end
        return methods.Set(key, value)
    end

    function methods.Get(key) return entryOf(state, key).value end
    function methods.Reset(key) return methods.Set(key, entryOf(state, key).field.default) end

    -- Reads the file again now. Returns true if it was read without a problem.
    function methods.Reload()
        loadDocument(state)
        local problems = #state.doc.errors
        local missing = false
        for _, entry in ipairs(state.order) do
            local outcome = readEntry(state, entry)
            if outcome == "invalid" then problems = problems + 1 end
            if outcome == "missing" then missing = true end
        end
        if missing or not state.exists then schedule(state) end
        return problems == 0
    end

    -- Writes anything waiting right now instead of on the next tick.
    function methods.Save() state.flush() end

    -- Calls fn(new, old) whenever the setting changes, from the game or from the file.
    function methods.OnChange(key, fn)
        entryOf(state, key)
        if type(fn) ~= "function" then error("OnChange expects a function", 2) end
        state.listeners[key] = state.listeners[key] or {}
        table.insert(state.listeners[key], fn)
    end

    -- Sets the text under the first line of the header (the first line is always "<id> - <name>"). Several lines
    -- are fine. nil goes back to the description given when the addon was declared.
    function methods.SetDescription(text)
        if text ~= nil and type(text) ~= "string" then error("SetDescription expects text", 2) end
        state.description = text
        schedule(state)
    end

    function methods.Path() return state.path end
    function methods.Name() return name end

    -- The settings in the order they were declared: key, value, default, description, category, type and limits.
    function methods.List()
        local list = {}
        for _, entry in ipairs(state.order) do
            local f = entry.field
            local value, shown = entry.value, Fields.Show(f, entry.value)
            if f.secret then -- a password: whether it is set, never what it is
                value, shown = nil, (entry.value == f.default) and "(not set)" or "(hidden)"
            end
            list[#list + 1] = {
                key = entry.key, value = value, default = f.default, description = f.description, section = f.section,
                shown = shown, defaultShown = Fields.Show(f, f.default), secret = f.secret or nil,
                type = f.type, min = f.min, max = f.max, recommendedMin = f.recommendedMin, recommendedMax = f.recommendedMax,
                enum = f.enum, integer = f.integer,
            }
        end
        return list
    end

    state.public = setmetatable({}, {
        __index = function(_, key)
            if methods[key] then return methods[key] end
            return entryOf(state, key).value
        end,
        __newindex = function(_, key, value)
            local ok, err = methods.Set(key, value)
            if not ok then error("'" .. name .. "." .. tostring(key) .. "' " .. err, 2) end
        end,
    })
    state.methods = methods
    return state.public
end

-- The file with this name if an addon created it, or nil.
function Config.Get(name)
    local state = Config._files[name]
    return state and state.public or nil
end

-- The names of the configuration files, sorted.
function Config.List()
    local names = {}
    for name in pairs(Config._files) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- A change made by hand is noticed within a few seconds.
local nextPoll = 0
hook.Add("Think", "OGP.Config.Poll", function()
    local now = SysTime()
    if now < nextPoll then return end
    nextPoll = now + POLL_INTERVAL

    for _, name in ipairs(Config.List()) do
        local state = Config._files[name]
        if not state.scheduled and stampOf(state.path) ~= state.stamp then
            OGP.Log.Info("%s changed on disk, reloading it", state.path)
            state.methods.Reload()
        end
    end
end)

-- Console ---------------------------------------------------------------------------------------------------------

-- Changing the configuration needs the permission ogp_core.config (the console and the owner of the game always have it).
local function mayChange(ctx)
    if ctx.ply and not OGP.Permissions.Has(ctx.ply, "ogp_core.config") then
        ctx.Reply("You need the permission ogp_core.config to change the configuration.")
        return false
    end
    return true
end

local function fileArg(ctx, name)
    local file = name and Config.Get(name)
    if not file then
        ctx.Reply("Unknown configuration file '%s'. Files: %s", tostring(name), table.concat(Config.List(), ", "))
        return nil
    end
    return file
end

local function settingArg(ctx, file, key)
    for _, s in ipairs(file.List()) do
        if s.key == key then return s end
    end
    ctx.Reply("'%s' has no setting '%s'.", file.Name(), tostring(key))
    return nil
end

OGP.Commands.Register("ogp_config", {
    help = "Show and change the configuration files of addons",
    subcommands = {
        list = {
            help = "List the files, or the settings of one file", usage = "[file]",
            run = function(ctx, args)
                if not args[1] then
                    for _, name in ipairs(Config.List()) do
                        local file = Config.Get(name)
                        ctx.Reply("%-24s %d settings  (%s)", name, #file.List(), file.Path())
                    end
                    return
                end
                local file = fileArg(ctx, args[1])
                if not file then return end
                for _, s in ipairs(file.List()) do
                    local name = (s.section ~= "" and (s.section .. ".") or "") .. s.key
                    ctx.Reply("%-30s %-14s %s%s", name, s.shown, s.description, s.value == s.default and "" or "  (changed)")
                end
            end,
        },
        get = {
            help = "Show one setting with its limits", usage = "<file> <key>",
            run = function(ctx, args)
                local file = fileArg(ctx, args[1])
                if not file then return end
                local s = settingArg(ctx, file, args[2])
                if not s then return end
                ctx.Reply("%s.%s = %s", args[1], s.key, s.shown)
                ctx.Reply("  %s", s.description ~= "" and s.description or "(no description)")
                local limits = {}
                if s.min then limits[#limits + 1] = "min " .. s.min end
                if s.max then limits[#limits + 1] = "max " .. s.max end
                if s.recommendedMin then limits[#limits + 1] = "recommended min " .. s.recommendedMin end
                if s.recommendedMax then limits[#limits + 1] = "recommended max " .. s.recommendedMax end
                if s.enum then limits[#limits + 1] = "one of " .. table.concat(s.enum, ", ") end
                ctx.Reply("  default %s%s", s.defaultShown, #limits > 0 and ("; " .. table.concat(limits, ", ")) or "")
            end,
        },
        set = {
            help = "Change a setting; the file is updated", usage = "<file> <key> <value>",
            run = function(ctx, args)
                if not mayChange(ctx) then return end
                local file = fileArg(ctx, args[1])
                if not file then return end
                if not args[2] or args[3] == nil then ctx.Reply("Usage: ogp_config set <file> <key> <value>") return end
                if not settingArg(ctx, file, args[2]) then return end

                local ok, err = file.SetFromText(args[2], table.concat(args, " ", 3))
                if not ok then ctx.Reply("%s.%s %s.", args[1], args[2], err) return end
                for _, s in ipairs(file.List()) do
                    if s.key == args[2] then ctx.Reply("%s.%s is now %s.", args[1], args[2], s.shown) end
                end
            end,
        },
        reload = {
            help = "Read the file again", usage = "[file]",
            run = function(ctx, args)
                if not mayChange(ctx) then return end
                local names = args[1] and { args[1] } or Config.List()
                for _, name in ipairs(names) do
                    local file = fileArg(ctx, name)
                    if file then ctx.Reply(file.Reload() and "%s reloaded." or "%s reloaded, with problems (see the log).", name) end
                end
            end,
        },
    },
})
