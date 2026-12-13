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

local KEY_NAMES = { none = 0 }
do
    for i = 1, 12 do KEY_NAMES["f" .. i] = 91 + i end -- KEY_F1 = 92 ... KEY_F12 = 103
    for i = 0, 25 do KEY_NAMES[string.char(97 + i)] = 11 + i end
    for i = 0, 9 do KEY_NAMES[tostring(i)] = 1 + i end
end

local VecMT = {}
VecMT.__index = VecMT
local function Vector(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VecMT) end
VecMT.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
VecMT.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
VecMT.__mul = function(a, b) return Vector(a.x * b, a.y * b, a.z * b) end
VecMT.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
VecMT.__tostring = function(a) return string.format("%g %g %g", a.x, a.y, a.z) end
function VecMT:Distance(o) local d = self - o return math.sqrt(d.x ^ 2 + d.y ^ 2 + d.z ^ 2) end
function VecMT:Dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
function VecMT:Length() return math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2) end
function VecMT:LengthSqr() return self.x ^ 2 + self.y ^ 2 + self.z ^ 2 end
-- Where a point of the world is on the screen: the fake's camera looks along +x from the origin, the middle of a 1920x1080 screen, a unit a
-- pixel (a test that needs another place sets VecMT.ToScreen).
function VecMT:ToScreen() return { x = 960 - self.y, y = 540 - self.z, visible = self.x > 0 } end

local AngMT = {}
AngMT.__index = AngMT
local function Angle(p, y, r) return setmetatable({ p = p or 0, y = y or 0, r = r or 0 }, AngMT) end
AngMT.__tostring = function(a) return string.format("%g %g %g", a.p, a.y, a.r) end

-- The three directions of an angle and its rotation around an axis, as the game does them (Source's AngleVectors).
local function directions(a)
    local rad = math.pi / 180
    local sp, cp = math.sin(a.p * rad), math.cos(a.p * rad)
    local sy, cy = math.sin(a.y * rad), math.cos(a.y * rad)
    local sr, cr = math.sin(a.r * rad), math.cos(a.r * rad)
    return Vector(cp * cy, cp * sy, -sp),
        Vector(-sr * sp * cy + cr * sy, -sr * sp * sy - cr * cy, -sr * cp),
        Vector(cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp)
end
function AngMT:Forward() return (directions(self)) end
function AngMT:Right() local _, r = directions(self); return r end
function AngMT:Up() local _, _, u = directions(self); return u end

local function rotateVector(v, axis, degrees)
    local rad = degrees * math.pi / 180
    local c, s = math.cos(rad), math.sin(rad)
    local dot = v.x * axis.x + v.y * axis.y + v.z * axis.z
    local cross = Vector(axis.y * v.z - axis.z * v.y, axis.z * v.x - axis.x * v.z, axis.x * v.y - axis.y * v.x)
    return Vector(v.x * c + cross.x * s + axis.x * dot * (1 - c), v.y * c + cross.y * s + axis.y * dot * (1 - c),
        v.z * c + cross.z * s + axis.z * dot * (1 - c))
end

function AngMT:RotateAroundAxis(axis, degrees)
    local f, r = directions(self)
    f, r = rotateVector(f, axis, degrees), rotateVector(r, axis, degrees)
    local deg = 180 / math.pi
    local pitch = math.asin(math.max(-1, math.min(1, -f.z)))
    local yaw = math.atan2(f.y, f.x)
    local sp, cp, sy, cy = math.sin(pitch), math.cos(pitch), math.sin(yaw), math.cos(yaw)
    local right0 = { sy, -cy, 0 }
    local up0 = { sp * cy, sp * sy, cp }
    local roll = math.atan2(-(r.x * up0[1] + r.y * up0[2] + r.z * up0[3]), r.x * right0[1] + r.y * right0[2] + r.z * right0[3])
    local function clean(x) return math.floor(x * deg * 1e6 + 0.5) / 1e6 end
    self.p, self.y, self.r = clean(pitch), clean(yaw), clean(roll)
end

local function newEntity(world, class)
    local e = { class = class, valid = true, pos = Vector(), ang = Angle(), model = "", health = 100, maxHealth = 100, weapons = {} }
    world.nextIndex = world.nextIndex + 1
    e.index = world.nextIndex
    setmetatable(e, { __index = world.meta.Entity })
    function e:IsValid() return self.valid end
    function e:IsPlayer() return false end
    function e:IsNPC() return string.sub(self.class, 1, 4) == "npc_" end
    function e:IsWorld() return false end
    function e:GetClass() return self.class end
    function e:EntIndex() return self.index end
    function e:SetPos(v) self.pos = v end
    function e:GetPos() return self.pos end
    function e:SetAngles(a) self.ang = a end
    function e:GetAngles() return self.ang end
    function e:SetModel(m) self.model = m end
    function e:GetModel() return self.model end
    function e:Health() return self.health end
    function e:SetHealth(h) self.health = h end
    function e:GetMaxHealth() return self.maxHealth end
    function e:SetMaxHealth(h) self.maxHealth = h end
    function e:Give(weapon) self.weapons[#self.weapons + 1] = weapon end
    function e:Activate() self.activated = true end
    function e:Spawn() self.spawned = true; world.entities[#world.entities + 1] = self end
    function e:IsMarkedForDeletion() return self.killme == true end
    -- Like the engine, removal can be deferred to the end of the tick (world:EndTick()).
    function e:Remove()
        if world.deferRemoval then
            self.killme = true
            world.pendingRemovals[#world.pendingRemovals + 1] = self
            return
        end
        self.valid = false
        for i, other in ipairs(world.entities) do
            if other == self then table.remove(world.entities, i) break end
        end
    end
    local phys = { motion = true, valid = true }
    function phys:IsValid() return self.valid end
    function phys:EnableMotion(b) self.motion = b end
    function phys:IsMotionEnabled() return self.motion end
    function phys:Wake() self.awake = true end
    function e:GetPhysicsObject() return phys end
    -- the box of the model (a test sets e.mins / e.maxs), and the values the server shares with everyone (the entity is the same object on
    -- both sides of the fake: what the server sets, the client reads)
    function e:OBBMins() return self.mins or Vector(-16, -16, 0) end
    function e:OBBMaxs() return self.maxs or Vector(16, 16, 32) end
    function e:OBBCenter() local a, b = self:OBBMins(), self:OBBMaxs() return Vector((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2) end
    -- places in the space of the entity (the fake has no rotation: only the position)
    function e:WorldToLocal(v) return v - self.pos end
    function e:LocalToWorld(v) return v + self.pos end
    function e:BoundingRadius() return (self:OBBMaxs() - self:OBBMins()):Length() / 2 end
    e.nw2 = {}
    local function nw2(kind, check)
        e["SetNW2" .. kind] = function(self, key, value)
            if type(key) ~= "string" then error("SetNW2" .. kind .. ": the key is a " .. type(key), 2) end
            if not check(value) then error("SetNW2" .. kind .. "(" .. key .. "): not a " .. kind .. ": " .. tostring(value), 2) end
            self.nw2[key] = value
        end
        e["GetNW2" .. kind] = function(self, key, fallback)
            local value = self.nw2[key]
            if value == nil then return fallback end
            return value
        end
    end
    -- sounds, animations and bones (a test sets e.sequences = { Open = 3 } and e.bones = { lid = 1 }): what was asked is kept to be looked at
    e.sounds, e.boneAngles = {}, {}
    function e:EmitSound(name) self.sounds[#self.sounds + 1] = name end
    function e:StopSound(name) self.stopped = name end
    function e:WorldSpaceCenter() return self.pos + self:OBBCenter() end
    function e:LookupSequence(name) return self.sequences and self.sequences[name] or -1 end
    function e:ResetSequence(index) self.sequence = index end
    function e:SetCycle(c) self.cycle = c end
    function e:SetPlaybackRate(r) self.rate = r end
    function e:LookupBone(name) return self.bones and self.bones[name] or -1 end
    function e:ManipulateBoneAngles(bone, ang) self.boneAngles[bone] = ang end
    nw2("Entity", function(v) return v == nil or type(v) == "table" end)
    nw2("String", function(v) return type(v) == "string" end)
    nw2("Int", function(v) return type(v) == "number" and v % 1 == 0 end)
    nw2("Bool", function(v) return type(v) == "boolean" end)
    return e
end

local function newPlayer(name)
    local p = { name = name, valid = true, typing = false }
    function p:IsValid() return self.valid end
    function p:IsTyping() return self.typing end
    function p:Nick() return self.name end
    function p:UserID() return self.index or 1 end
    -- where the player looks from, and the direction of their aim (a test sets p.eyePos and p.aim)
    function p:EyePos() return self.eyePos or (self.pos + Vector(0, 0, 64)) end
    function p:GetFOV() return self.fov or 90 end
    function p:KeyDown(key) return (self.keys or {})[key] == true end
    function p:PickupObject(ent) self.carrying = ent end
    function p:GetAimVector() return self.aim or Vector(1, 0, 0) end
    function p:GetModel() return self.model or "models/player/kleiner.mdl" end
    function p:Ping() return self.ping or 25 end
    -- the weapon in the hand (a test sets p.weapon = { clip = 12, ammoType = 3 } and p.ammo = { [3] = 90 }); the game gives NULL without one
    function p:GetActiveWeapon()
        local w = self.weapon
        if not w then return { IsValid = function() return false end } end
        return {
            IsValid = function() return true end,
            Clip1 = function() return w.clip or 0 end,
            GetPrimaryAmmoType = function() return w.ammoType or -1 end,
        }
    end
    function p:GetAmmoCount(kind) return (self.ammo or {})[kind] or 0 end
    function p:Team() return self.team or 1 end
    function p:SetTeam(index) self.team = index end
    function p:SetModel(model) self.model = model end
    function p:StripWeapon(class)
        for i = #self.weapons, 1, -1 do
            if self.weapons[i]:GetClass() == class then table.remove(self.weapons, i) end
        end
    end
    function p:HasWeapon(class)
        for _, w in ipairs(self.weapons) do if w:GetClass() == class then return true end end
        return false
    end
    -- networked values: the player is the same object on both sides of the fake, so what the server sets the client reads
    p.nw2 = {}
    for _, kind in ipairs({ "String", "Int", "Bool", "Float", "Entity" }) do
        p["SetNW2" .. kind] = function(self, key, value) self.nw2[key] = value end
        p["GetNW2" .. kind] = function(self, key, fallback)
            local value = self.nw2[key]
            if value == nil then return fallback end
            return value
        end
    end
    p.health, p.maxHealth, p.armor, p.alive, p.frozen, p.weapons = 100, 100, 0, true, false, {}
    p.pos, p.ang, p.eyeHit = Vector(0, 0, 0), Angle(), Vector(100, 0, 0)
    p.steamid64 = "76561198" .. string.format("%09d", #name * 1111 + string.byte(name, 1))
    function p:IsPlayer() return true end
    function p:IsListenServerHost() return self.host == true end
    -- the groups of the game (a test sets p.group = "admin" or "superadmin")
    function p:IsAdmin() return self.group == "admin" or self.group == "superadmin" end
    function p:IsSuperAdmin() return self.group == "superadmin" end
    function p:IsMarkedForDeletion() return false end
    function p:IsNPC() return false end
    function p:IsWorld() return false end
    function p:IsBot() return self.bot == true end
    function p:SteamID64() return self.steamid64 end
    function p:EntIndex() return self.index or 1 end
    function p:GetClass() return "player" end
    function p:Alive() return self.alive end
    function p:Health() return self.health end
    function p:SetHealth(h) self.health = h end
    function p:GetMaxHealth() return self.maxHealth end
    function p:Ping() return self.ping or 12 end
    function p:Armor() return self.armor end
    function p:SetArmor(a) self.armor = a end
    function p:GetPos() return self.pos end
    function p:SetPos(v) self.pos = v end
    function p:Kill() self.alive, self.health = false, 0 end
    function p:Spawn() self.alive, self.health = true, self.maxHealth end
    function p:Freeze(b) self.frozen = b end
    function p:GodEnable() self.god = true end
    function p:GodDisable() self.god = false end
    function p:HasGodMode() return self.god == true end
    function p:SetMoveType(t) self.moveType = t end
    function p:GetMoveType() return self.moveType or 2 end
    function p:SteamID() return "STEAM_0:0:" .. tostring(math.floor((tonumber(string.sub(self.steamid64, 9)) or 0) / 2)) end
    function p:Kick(reason) self.kicked = reason or "" self.valid = false end
    function p:IPAddress() return "127.0.0." .. tostring(self.index or 1) .. ":27005" end
    function p:IsFrozen() return self.frozen end
    function p:Give(weapon) -- the game gives nothing new for a weapon the player already holds
        for _, w in ipairs(self.weapons) do if w:GetClass() == weapon then return w end end
        local w = { GetClass = function() return weapon end }
        self.weapons[#self.weapons + 1] = w
        return w
    end
    function p:StripWeapons() self.weapons = {} end
    function p:GetWeapons() return self.weapons end
    function p:GetEyeTrace() return { Hit = true, HitPos = self.eyeHit } end
    function p:ChatPrint(msg) if self.realm then table.insert(self.realm.output, "[chat] " .. msg) end end
    function p:PrintMessage(_, msg)
        if self.realm then table.insert(self.realm.output, (msg:gsub("\n$", ""))) end
    end
    return p
end

local function newRealm(world, isServer, name)
    local r = {
        world = world, name = name, isServer = isServer,
        hooks = {}, netStrings = {}, receivers = {}, commands = {}, autocomplete = {},
        files = {}, dirs = {}, mtimes = {}, output = {}, sentToClient = {},
        state = { firstTime = true, gameUI = false, console = false, keyboardFocus = nil },
        ip = "127.0.0.1:27015",
    }
    local env = setmetatable({}, { __index = _G })
    r.env = env
    env._G = env
    -- the game adds Explode and Split to string
    env.string = setmetatable({
        Explode = function(sep, str)
            local out, from = {}, 1
            while true do
                local i, j = string.find(str, sep, from, true)
                if not i then out[#out + 1] = string.sub(str, from) break end
                out[#out + 1] = string.sub(str, from, i - 1)
                from = j + 1
            end
            return out
        end,
        Trim = function(str) return (string.gsub(str, "^%s*(.-)%s*$", "%1")) end,
    }, { __index = string })
    env.SERVER = isServer
    env.MOVETYPE_NOCLIP, env.MOVETYPE_WALK = 8, 2
    env.CLIENT = not isServer
    env.BUTTON_CODE_LAST = 159
    env.KEY_NONE = 0
    env.HUD_PRINTCONSOLE, env.HUD_PRINTTALK = 2, 3
    for key, code in pairs(KEY_NAMES) do
        if #key == 1 and key:match("%a") then env["KEY_" .. key:upper()] = code end
    end
    for i = 1, 12 do env["KEY_F" .. i] = 91 + i end
    for i = 0, 9 do env["KEY_PAD_" .. i] = 37 + i end
    env.KEY_PAD_PLUS, env.KEY_PAD_DECIMAL = 50, 52
    env.KEY_PAD_MINUS, env.KEY_PAD_MULTIPLY, env.KEY_PAD_DIVIDE, env.KEY_PAD_ENTER = 51, 49, 48, 53
    env.KEY_ESCAPE, env.KEY_BACKSPACE = 70, 66
    env.KEY_INSERT, env.KEY_DELETE, env.KEY_HOME, env.KEY_END, env.KEY_PAGEUP, env.KEY_PAGEDOWN = 73, 74, 75, 76, 77, 78
    env.KEY_LSHIFT, env.KEY_RSHIFT, env.KEY_LALT, env.KEY_RALT, env.KEY_LCONTROL, env.KEY_RCONTROL = 79, 80, 81, 82, 83, 84
    env.chat = { AddText = function(...)
        local parts = {}
        for _, v in ipairs({ ... }) do
            if type(v) == "string" then parts[#parts + 1] = v end
        end
        r.output[#r.output + 1] = "[chat] " .. table.concat(parts)
    end }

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
    -- the game's additions to math (the rest is Lua's)
    env.math = setmetatable({ Clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end, Round = function(x, places) local k = 10 ^ (places or 0) return math.floor(x * k + 0.5) / k end }, { __index = math })
    function env.SysTime() return world.time end
    function env.CurTime() return world.time end
    function env.IsFirstTimePredicted() return r.state.firstTime end
    function env.AddCSLuaFile(path) r.sentToClient[path or "<self>"] = true end
    function env.LocalPlayer() return r.localPlayer end
    -- what the player sees (the fake looks along its eye angles from its eyes)
    function env.EyePos() return r.localPlayer:EyePos() end
    function env.EyeAngles() return r.localPlayer.ang end

    local function find(path)
        for _, root in ipairs(world.roots) do
            local full = root .. "/lua/" .. path
            local handle = io.open(full, "r")
            if handle then
                handle:close()
                return full
            end
        end
        error("file not found in any addon: " .. path)
    end

    function env.include(path)
        local chunk = assert(loadfile(find(path)))
        setfenv(chunk, env)
        return chunk()
    end

    -- Hooks, as the game runs them: every hook of the event runs, a hook that returns something ends the run and its value
    -- wins, and only then does the gamemode's own function of that name run (hook.Call in lua/includes/modules/hook.lua).
    -- The game does not say in which order the hooks of one event run, so the tests must not depend on it: the order is
    -- alphabetical, or the other way round when the environment variable OGP_HOOK_ORDER is "reverse".
    env.GM = {}
    env.gmod = { GetGamemode = function() return env.GM end }
    env.hook = {}
    function env.hook.Add(event, id, fn)
        r.hooks[event] = r.hooks[event] or {}
        r.hooks[event][id] = fn
    end
    function env.hook.Remove(event, id)
        if r.hooks[event] then r.hooks[event][id] = nil end
    end
    function env.hook.GetTable() return r.hooks end
    local reverseHooks = os.getenv("OGP_HOOK_ORDER") == "reverse"
    function env.hook.Call(event, gm, ...)
        local list = r.hooks[event]
        if list then
            local ids = {}
            for id in pairs(list) do ids[#ids + 1] = id end
            table.sort(ids)
            if reverseHooks then
                for i = 1, math.floor(#ids / 2) do ids[i], ids[#ids + 1 - i] = ids[#ids + 1 - i], ids[i] end
            end
            for _, id in ipairs(ids) do
                local fn = list[id]
                if fn then
                    -- like the game: the first hook that returns something ends the run, and up to six values are returned
                    local a, b, c, d, e, f = fn(...)
                    if a ~= nil then return a, b, c, d, e, f end
                end
            end
        end
        local gamemodeFunction = gm and gm[event]
        if gamemodeFunction then return gamemodeFunction(gm, ...) end
    end
    function env.hook.Run(event, ...) return env.hook.Call(event, env.GM, ...) end

    env.util = {}
    function env.util.AddNetworkString(netName) r.netStrings[netName] = true end
    -- util.IntersectRayWithPlane: where a ray from rayStart along rayDir meets the plane (nil if it is parallel or behind)
    function env.util.IntersectRayWithPlane(rayStart, rayDir, planePos, planeNormal)
        local denominator = rayDir:Dot(planeNormal)
        if math.abs(denominator) < 1e-9 then return nil end
        local t = (planePos - rayStart):Dot(planeNormal) / denominator
        if t < 0 then return nil end
        return rayStart + rayDir * t
    end
    env.IN_ATTACK, env.IN_USE = 1, 32
    function env.util.TableToJSON(t) return jsonEncode(t) end
    function env.util.JSONToTable(text)
        local ok, result = pcall(jsonDecode, text)
        if ok then return result end
    end

    -- sql: the game's SQLite (sv.db), on the server. A real SQLite in memory (local/scripts/fake_sqlite.py), one per world, so that
    -- it outlives a new server as sv.db does; the helpers are those of lua/includes/util/sql.lua.
    if isServer and OGP_SQLITE_OPEN then
        world.sqlite = world.sqlite or OGP_SQLITE_OPEN()
        local sql = {}
        env.sql = sql
        r.queries = {}
        function sql.Query(text)
            r.queries[#r.queries + 1] = text
            local result, err = world.sqlite(text)
            if result == false then sql.m_strError = err return false end
            return result
        end
        function sql.SQLStr(value, noQuotes)
            local text = string.gsub(tostring(value), "'", "''")
            local zero = string.find(text, "\0", 1, true)
            if zero then text = string.sub(text, 1, zero - 1) end
            if noQuotes then return text end
            return "'" .. text .. "'"
        end
        env.SQLStr = sql.SQLStr
        function sql.TableExists(name)
            return sql.Query("SELECT name FROM sqlite_master WHERE name=" .. sql.SQLStr(name) .. " AND type='table'") and true or false
        end
        function sql.QueryRow(text, row)
            local result = sql.Query(text)
            if result then return result[row or 1] end
            return result
        end
        function sql.QueryValue(text)
            local result = sql.QueryRow(text)
            if result then local _, v = next(result) return v end
            return result
        end
        function sql.Begin() sql.Query("BEGIN;") end
        function sql.Commit() sql.Query("COMMIT;") end
        function sql.LastError() return sql.m_strError end

        -- What the database holds for a player's key (players/sv_storage.lua), decoded; nil when there is no row.
        function r:Stored(id, key)
            local rows = world.sqlite("SELECT value FROM ogp_player_data WHERE player = " .. sql.SQLStr(id) .. " AND name = " .. sql.SQLStr(key))
            if not rows then return nil end
            return jsonDecode(rows[1].value)[1]
        end
        -- How many queries so far started with `prefix` ("REPLACE", "SELECT"...).
        function r:CountQueries(prefix)
            local n = 0
            for _, text in ipairs(r.queries) do if string.sub(text, 1, #prefix) == prefix then n = n + 1 end end
            return n
        end
    end

    env.file = {}
    function env.file.CreateDir(dir) r.dirs[dir] = true end
    function env.file.Exists(path) return r.files[path] ~= nil end
    function env.file.Read(path) return r.files[path] end
    function env.file.Write(path, content)
        local dir = path:match("^(.*)/[^/]+$")
        if dir and not r.dirs[dir] then return end
        r.files[path] = content
        r.mtimes[path] = (r.mtimes[path] or 0) + 1
    end
    function env.file.Time(path) return r.mtimes[path] or 0 end
    function env.file.Size(path) return r.files[path] and #r.files[path] or 0 end
    function env.file.Delete(path) r.files[path] = nil; r.mtimes[path] = nil end
    -- file.Find("folder/*.json", "DATA"): the names of the files of a folder that match ("*" is any text), sorted, and no folders
    function env.file.Find(pattern)
        local folder, mask = string.match(pattern, "^(.-)([^/]*)$")
        local lua = "^" .. string.gsub(string.gsub(mask, "%.", "%%."), "%*", ".*") .. "$"
        local list = {}
        for path in pairs(r.files) do
            if string.sub(path, 1, #folder) == folder then
                local name = string.sub(path, #folder + 1)
                if not string.find(name, "/", 1, true) and string.match(name, lua) then list[#list + 1] = name end
            end
        end
        table.sort(list)
        return list, {}
    end

    -- the teams of the game: two by default, team.SetUp adds or replaces one
    local teams = { [1] = { name = "Citizen", color = env.Color(255, 255, 100) }, [2] = { name = "Police", color = env.Color(25, 25, 170) } }
    r.teams = teams
    env.team = {
        GetName = function(index) return teams[index] and teams[index].name or "Unknown" end,
        GetColor = function(index) return teams[index] and teams[index].color or env.Color(255, 255, 100) end,
        SetUp = function(index, name, color) teams[index] = { name = name, color = color } end,
        Valid = function(index) return teams[index] ~= nil end,
    }
    env.game = { GetIPAddress = function() return r.ip end }
    env.player = { GetAll = function() return world.players end }
    function env.player.GetBySteamID64(id)
        for _, p in ipairs(world.players) do
            if p.SteamID64 and p:SteamID64() == id then return p end
        end
        return false
    end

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

    env.Vector, env.Angle = Vector, Angle
    function env.isvector(v) return getmetatable(v) == VecMT end
    function env.isangle(v) return getmetatable(v) == AngMT end
    env.NULL = { IsValid = function() return false end }
    -- the metatables of the game, shared by both sides as the entities are: what an addon adds to them every entity (or player) has
    function env.FindMetaTable(name) return world.meta[name] end
    function env.IsEntity(o) return type(o) == "table" and o.EntIndex ~= nil end

    env.ents = {}
    function env.ents.Create(class)
        if not world.validClasses[class] then return env.NULL end
        return newEntity(world, class)
    end
    function env.ents.GetAll()
        local all = {}
        for _, e in ipairs(world.entities) do all[#all + 1] = e end
        for _, p in ipairs(world.players) do all[#all + 1] = p end
        return all
    end
    function env.ents.FindByClass(class)
        local found, prefix = {}, string.match(class, "^(.-)%*$")
        for _, e in ipairs(env.ents.GetAll()) do
            if e.class == class or (prefix and string.sub(e.class, 1, #prefix) == prefix) then found[#found + 1] = e end
        end
        return found
    end
    function env.Entity(index)
        for _, e in ipairs(env.ents.GetAll()) do
            if e.index == index then return e end
        end
        return env.NULL
    end

    function env.util.IsValidModel(model) return not string.find(model, "invalid", 1, true) end
    function env.util.PrecacheModel() end

    env.timer = {}
    function env.timer.Simple(delay, fn) world.timers[#world.timers + 1] = { delay = delay, fn = fn } end
    -- named timers do not tick by themselves: a test runs one with world:FireTimer(name)
    world.named = world.named or {}
    function env.timer.Create(name, delay, reps, fn) world.named[name] = { delay = delay, reps = reps, fn = fn } end
    function env.timer.Remove(name) world.named[name] = nil end
    function env.timer.Exists(name) return world.named[name] ~= nil end
    function env.timer.Adjust(name, delay, reps) local t = world.named[name] if t then t.delay, t.reps = delay, reps or t.reps end return t ~= nil end

    r.convars = { sv_gravity = "600", spawnmenu_toggle = "0" }
    function env.RunConsoleCommand(name, value) r.convars[name] = tostring(value) end
    function env.GetConVar(name)
        local value = r.convars[name]
        if value == nil then return nil end
        -- read again at each call, as the game's convar objects are
        return {
            GetFloat = function() return tonumber(r.convars[name]) end,
            GetString = function() return r.convars[name] end,
            GetBool = function() return r.convars[name] ~= nil and r.convars[name] ~= "0" and r.convars[name] ~= "" end,
        }
    end
    function env.PrintMessage(_, msg)
        for _, p in ipairs(world.players) do table.insert(p.realm.output, "[chat] " .. msg) end
    end
    env.game.GetMap = function() return "gm_test" end
    env.game.MaxPlayers = function() return 16 end
    env.game.CleanUpMap = function()
        world.cleanups = world.cleanups + 1
        for i = #world.entities, 1, -1 do world.entities[i].valid = false; world.entities[i] = nil end
    end
    env.engine = { ActiveGamemode = function() return "ogp_test_mode" end, TickInterval = function() return 0.015 end }
    function env.ents.GetCount() return #world.entities end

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
    -- the game calls net.Incoming for each message that comes in; the mock reads the name it keeps for the message being delivered
    function env.net.Incoming(len, ply)
        local fn = r.receivers[r.incomingName]
        if fn then fn(len, ply) end
    end
    -- net.BytesWritten: the size of the message being written, in bytes and in bits (an error when none is started, as in the game)
    function env.net.BytesWritten()
        if not current then error("net.BytesWritten: no message started") end
        local bits = 0
        for _, item in ipairs(current.data) do
            if item.kind == "string" then bits = bits + 8 * (#item.value + 1)
            elseif item.kind == "bool" then bits = bits + 1
            else bits = bits + tonumber(string.match(item.kind, "%d+")) end
        end
        return math.ceil(bits / 8), bits
    end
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
    -- Clients get a fake user interface (panels, screen, mouse, drawing); see fake_vgui.lua.
    if not isServer then require("fake_vgui").install(env, r, world) end

    -- Runs lua/autorun/<name>.lua from whichever addon has it.
    function r:LoadAutorun(name)
        local chunk = assert(loadfile(find("autorun/" .. name .. ".lua")))
        setfenv(chunk, env)
        chunk()
    end
    -- Loads the core, then the other addons added with world:AddAddon, in that order.
    function r:Load()
        self:LoadAutorun("ogp_core")
        for _, name in ipairs(world.addons) do self:LoadAutorun(name) end
    end
    function r:Run(event, ...) return env.hook.Run(event, ...) end
    function r:Boot()
        self:Load()
        self:Run("InitPostEntity")
        world:Flush()
    end
    -- Changes a file as someone editing it by hand would.
    function r:EditFile(path, text)
        self.files[path] = text
        self.mtimes[path] = (self.mtimes[path] or 0) + 1
    end
    -- Runs a command as the server console would.
    function r:Command(cmd, ...)
        self.commands[cmd](nil, cmd, { ... })
    end
    -- Runs a command through the registry as the server console would, even when it is suspended
    -- and therefore not a console command.
    function r:Dispatch(cmd, ...)
        env.OGP.Commands.Dispatch(cmd, nil, { ... })
    end
    function r:Text() return table.concat(self.output, "\n") end
    function r:ClearOutput() self.output = {} end

    return r
end

-- opts.darkrp = true: the server runs a fake DarkRP (test/support/fake_darkrp.lua) and players have its methods.
function Mock.NewWorld(root, opts)
    opts = opts or {}
    local world = {
        fakeDarkRP = opts.darkrp == true, notices = {},
        meta = { Entity = {}, Player = {} },
        root = root, roots = { root }, addons = {}, players = {}, pendingRemovals = {}, queue = {}, time = 0, entities = {}, timers = {}, nextIndex = 100, cleanups = 0,
        validClasses = {
            prop_physics = true, npc_citizen = true, npc_zombie = true, item_healthkit = true,
        },
    }

    setmetatable(world.meta.Player, { __index = world.meta.Entity })

    -- Makes another addon available: its lua/ folder is searched by include, and its autorun file runs
    -- after the core's.
    function world:AddAddon(addonRoot, autorunName)
        self.roots[#self.roots + 1] = addonRoot
        self.addons[#self.addons + 1] = autorunName
    end

    function world:NewServer()
        self.server = newRealm(self, true, "server")
        if self.fakeDarkRP then require("fake_darkrp").env(self.server.env, self) end
        return self.server
    end

    -- A client with a connected player. Call :Boot() on it to run its autorun and InitPostEntity.
    function world:NewClient(name)
        local client = newRealm(self, false, name or "client")
        local ply = newPlayer(name or "player")
        setmetatable(ply, { __index = world.meta.Player })
        if self.fakeDarkRP then require("fake_darkrp").player(ply, self, function() return world.server.env end) end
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
        -- Runs a server command for this player through the registry (also works when it is suspended).
        function client:ServerDispatch(cmd, ...)
            world.server.env.OGP.Commands.Dispatch(cmd, self.localPlayer, { ... })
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
        if receiverRealm.isServer then
            receiverRealm.incomingName = msg.name
            receiverRealm.env.net.Incoming(#msg.data, ply)
        else fn(#msg.data) end
    end

    -- The end of a server tick: entities removed during it really go.
    function world:EndTick()
        local pending = self.pendingRemovals
        self.pendingRemovals = {}
        for _, e in ipairs(pending) do
            e.valid = false
            for i, other in ipairs(self.entities) do
                if other == e then table.remove(self.entities, i) break end
            end
        end
    end

    function world:FireTimer(name)
        local t = self.named[name]
        if t then t.fn() end
        return t ~= nil
    end

    function world:RunTimers()
        local pending = self.timers
        self.timers = {}
        for _, timer in ipairs(pending) do timer.fn() end
        return #pending
    end

    function world:Flush()
        local guard = 0
        while #self.queue > 0 or #self.timers > 0 do
            guard = guard + 1
            assert(guard < 1000, "network loop")
            if #self.timers > 0 then self:RunTimers() end

            local msg = table.remove(self.queue, 1)
            if msg and msg.to == "server" then
                deliver(msg, self.server, msg.from.localPlayer)
            elseif msg then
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
