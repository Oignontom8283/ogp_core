-- A fake Garry's Mod environment: one Lua environment per realm (server, clients),
-- connected by an in-memory network. It only implements what OGP Core uses.

local Mock = {}

-- JSON (just enough for the data files OGP writes) ------------------------------------------

local function jsonEncode(value)
    local kind = type(value)
    if kind == "string" then
        return '"' .. value:gsub('[\\"]', "\\%0") .. '"'
    elseif kind == "number" or kind == "boolean" then
        return tostring(value)
    elseif kind == "table" then
        if next(value) == nil then return "[]" end
        local parts = {}
        if value[1] ~= nil then
            for _, item in ipairs(value) do parts[#parts + 1] = jsonEncode(item) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k in pairs(value) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do parts[#parts + 1] = jsonEncode(tostring(k)) .. ":" .. jsonEncode(value[k]) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("cannot encode " .. kind)
end

local function jsonDecode(text)
    local pos = 1
    local function skip() pos = text:find("%S", pos) or #text + 1 end
    local value

    local function parseString()
        local out = {}
        pos = pos + 1
        while true do
            local c = text:sub(pos, pos)
            if c == "" then error("unterminated string") end
            if c == '"' then pos = pos + 1; return table.concat(out) end
            if c == "\\" then pos = pos + 1; c = text:sub(pos, pos) end
            out[#out + 1] = c
            pos = pos + 1
        end
    end

    function value()
        skip()
        local c = text:sub(pos, pos)
        if c == "{" then
            local obj = {}
            pos = pos + 1
            skip()
            if text:sub(pos, pos) == "}" then pos = pos + 1; return obj end
            while true do
                skip()
                local k = parseString()
                skip()
                assert(text:sub(pos, pos) == ":", "expected ':'")
                pos = pos + 1
                obj[k] = value()
                skip()
                local d = text:sub(pos, pos)
                pos = pos + 1
                if d == "}" then return obj end
                assert(d == ",", "expected ','")
            end
        elseif c == "[" then
            local arr = {}
            pos = pos + 1
            skip()
            if text:sub(pos, pos) == "]" then pos = pos + 1; return arr end
            while true do
                arr[#arr + 1] = value()
                skip()
                local d = text:sub(pos, pos)
                pos = pos + 1
                if d == "]" then return arr end
                assert(d == ",", "expected ','")
            end
        elseif c == '"' then
            return parseString()
        end
        local literal = text:match("^-?%d+%.?%d*", pos) or text:match("^true", pos) or text:match("^false", pos)
        if not literal then error("unexpected character at " .. pos) end
        pos = pos + #literal
        if literal == "true" then return true elseif literal == "false" then return false end
        return tonumber(literal)
    end

    local result = value()
    skip()
    if pos <= #text then error("trailing characters") end
    return result
end

-- Realms ------------------------------------------------------------------------------------

local KEY_NAMES = { none = 0, f1 = 92, f2 = 93 }
do
    for i = 0, 25 do KEY_NAMES[string.char(97 + i)] = 11 + i end
    for i = 0, 9 do KEY_NAMES[tostring(i)] = 1 + i end
end

local function newPlayer(name)
    local p = { name = name, valid = true, typing = false }
    function p:IsValid() return self.valid end
    function p:IsTyping() return self.typing end
    function p:Nick() return self.name end
    function p:PrintMessage(_, msg)
        if self.realm then table.insert(self.realm.output, (msg:gsub("\n$", ""))) end
    end
    function p:IsAdmin() return self.admin == true or self.superadmin == true end
    function p:IsSuperAdmin() return self.superadmin == true end
    return p
end

local function newRealm(world, isServer, name)
    local r = {
        world = world, name = name, isServer = isServer,
        hooks = {}, netStrings = {}, receivers = {}, commands = {}, autocomplete = {},
        files = {}, dirs = {}, output = {}, sentToClient = {},
        state = { firstTime = true, gameUI = false, console = false, keyboardFocus = nil },
        ip = "127.0.0.1:27015",
    }
    local env = setmetatable({}, { __index = _G })
    r.env = env
    env._G = env
    env.SERVER = isServer
    env.CLIENT = not isServer
    env.BUTTON_CODE_LAST = 159
    env.KEY_NONE = 0
    env.HUD_PRINTCONSOLE, env.HUD_PRINTTALK = 2, 3
    for key, code in pairs(KEY_NAMES) do
        if #key == 1 and key:match("%a") then env["KEY_" .. key:upper()] = code end
    end
    env.KEY_F1, env.KEY_F2 = 92, 93

    function env.Color(red, green, blue, alpha) return { r = red, g = green, b = blue, a = alpha or 255 } end
    function env.MsgC(...)
        local parts = {}
        for _, v in ipairs({ ... }) do
            if type(v) == "string" then parts[#parts + 1] = v end
        end
        r.output[#r.output + 1] = table.concat(parts)
    end
    function env.ErrorNoHalt(...) r.output[#r.output + 1] = table.concat({ ... }) end
    function env.IsValid(o) return type(o) == "table" and o.IsValid ~= nil and o:IsValid() end
    function env.SysTime() return world.time end
    function env.IsFirstTimePredicted() return r.state.firstTime end
    function env.AddCSLuaFile(path) r.sentToClient[path or "<self>"] = true end
    function env.LocalPlayer() return r.localPlayer end

    function env.include(path)
        local chunk = assert(loadfile(world.root .. "/lua/" .. path))
        setfenv(chunk, env)
        return chunk()
    end

    env.hook = {}
    function env.hook.Add(event, id, fn)
        r.hooks[event] = r.hooks[event] or {}
        r.hooks[event][id] = fn
    end
    function env.hook.Remove(event, id)
        if r.hooks[event] then r.hooks[event][id] = nil end
    end
    function env.hook.Run(event, ...)
        local list = r.hooks[event]
        if not list then return end
        local ids = {}
        for id in pairs(list) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local result = list[id](...)
            if result ~= nil then return result end
        end
    end

    env.util = {}
    function env.util.AddNetworkString(netName) r.netStrings[netName] = true end
    function env.util.TableToJSON(t) return jsonEncode(t) end
    function env.util.JSONToTable(text)
        local ok, result = pcall(jsonDecode, text)
        if ok then return result end
    end

    env.file = {}
    function env.file.CreateDir(dir) r.dirs[dir] = true end
    function env.file.Exists(path) return r.files[path] ~= nil end
    function env.file.Read(path) return r.files[path] end
    function env.file.Write(path, content)
        local dir = path:match("^(.*)/[^/]+$")
        if dir and not r.dirs[dir] then return end
        r.files[path] = content
    end

    env.game = { GetIPAddress = function() return r.ip end }
    env.player = { GetAll = function() return world.players end }

    env.gui = {
        IsGameUIVisible = function() return r.state.gameUI end,
        IsConsoleVisible = function() return r.state.console end,
    }
    env.vgui = { GetKeyboardFocus = function() return r.state.keyboardFocus end }
    env.input = {
        GetKeyCode = function(keyName) return KEY_NAMES[string.lower(keyName)] or 0 end,
        GetKeyName = function(code)
            for key, value in pairs(KEY_NAMES) do
                if value == code and #key == 1 then return key end
            end
            for key, value in pairs(KEY_NAMES) do
                if value == code then return key end
            end
        end,
    }
    env.concommand = {
        Add = function(cmd, fn, complete)
            r.commands[cmd] = fn
            r.autocomplete[cmd] = complete
        end,
    }

    -- Network: writes are recorded, delivery happens in world:Flush().
    local current, reading
    env.net = {}
    function env.net.Start(netName)
        if isServer and not r.netStrings[netName] then
            error("net message '" .. netName .. "' was not registered with util.AddNetworkString")
        end
        current = { name = netName, data = {} }
    end
    local function write(kind, value) current.data[#current.data + 1] = { kind = kind, value = value } end
    function env.net.WriteString(s) assert(type(s) == "string"); write("string", s) end
    function env.net.WriteBool(b) assert(type(b) == "boolean"); write("bool", b) end
    function env.net.WriteUInt(n, bits)
        assert(n >= 0 and n < 2 ^ bits and n % 1 == 0, "WriteUInt out of range for " .. bits .. " bits: " .. tostring(n))
        write("uint" .. bits, n)
    end
    local function send(target)
        world.queue[#world.queue + 1] = { from = r, to = target, name = current.name, data = current.data }
        current = nil
    end
    function env.net.Send(target) send(target) end
    function env.net.Broadcast() send("all") end
    function env.net.SendToServer() send("server") end
    function env.net.Receive(netName, fn) r.receivers[netName] = fn end
    local function read(kind)
        local item = reading.data[reading.pos]
        assert(item, "read past the end of the message")
        assert(item.kind == kind, "expected " .. kind .. " but the message holds " .. item.kind)
        reading.pos = reading.pos + 1
        return item.value
    end
    function env.net.ReadString() return read("string") end
    function env.net.ReadBool() return read("bool") end
    function env.net.ReadUInt(bits) return read("uint" .. bits) end
    function r.beginReading(data) reading = { data = data, pos = 1 } end

    -- Test helpers
    function r:Load()
        local chunk = assert(loadfile(world.root .. "/lua/autorun/ogp_core.lua"))
        setfenv(chunk, env)
        chunk()
    end
    function r:Run(event, ...) return env.hook.Run(event, ...) end
    function r:Boot()
        self:Load()
        self:Run("InitPostEntity")
        world:Flush()
    end
    -- Runs a command as the server console would.
    function r:Command(cmd, ...)
        self.commands[cmd](nil, cmd, { ... })
    end
    function r:Text() return table.concat(self.output, "\n") end
    function r:ClearOutput() self.output = {} end

    return r
end

function Mock.NewWorld(root)
    local world = { root = root, players = {}, queue = {}, time = 0 }

    function world:NewServer()
        self.server = newRealm(self, true, "server")
        return self.server
    end

    -- A client with a connected player. Call :Boot() on it to run its autorun and InitPostEntity.
    function world:NewClient(name)
        local client = newRealm(self, false, name or "client")
        local ply = newPlayer(name or "player")
        ply.realm = client
        client.localPlayer = ply
        self.players[#self.players + 1] = ply

        function client:Press(code)
            self.env.hook.Run("PlayerButtonDown", self.localPlayer, code)
            world:Flush()
        end
        function client:Release(code)
            self.env.hook.Run("PlayerButtonUp", self.localPlayer, code)
            world:Flush()
        end
        -- A command the client does not know is sent to the server, as the engine does.
        function client:Command(cmd, ...)
            if self.commands[cmd] then
                self.commands[cmd](self.localPlayer, cmd, { ... })
            else
                local fn = assert(world.server.commands[cmd], "unknown console command " .. cmd)
                fn(self.localPlayer, cmd, { ... })
            end
        end
        return client
    end

    function world:Disconnect(client)
        local ply = client.localPlayer
        self.server:Run("PlayerDisconnected", ply)
        ply.valid = false
        for i, p in ipairs(self.players) do
            if p == ply then table.remove(self.players, i) break end
        end
    end

    local function deliver(msg, receiverRealm, ply)
        local fn = receiverRealm.receivers[msg.name]
        if not fn then return end
        receiverRealm.beginReading(msg.data)
        if receiverRealm.isServer then fn(#msg.data, ply) else fn(#msg.data) end
    end

    function world:Flush()
        local guard = 0
        while #self.queue > 0 do
            guard = guard + 1
            assert(guard < 1000, "network loop")
            local msg = table.remove(self.queue, 1)
            if msg.to == "server" then
                deliver(msg, self.server, msg.from.localPlayer)
            else
                local targets = msg.to
                if targets == "all" then targets = self.players
                elseif targets.realm then targets = { targets } end
                for _, ply in ipairs(targets) do
                    if ply.valid then deliver(msg, ply.realm, ply) end
                end
            end
        end
    end

    return world
end

return Mock
