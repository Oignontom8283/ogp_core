-- A small class system for the objects OGP hands out (players, entities, props, NPCs, the world).
--
-- Every class can be extended by any addon, without touching OGP:
--   * a *section* (facet): a named object of your own, created on first use and kept per instance;
--   * a *property*: a named value stored on an instance.
-- Sections registered on a class are also available on its subclasses.

OGP.Objects = OGP.Objects or {}
local Objects = OGP.Objects

local FACET_PATTERN = "^[a-z][a-z0-9_]*$"
local PROPERTY_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"

-- Class-level helpers: Class:RegisterFacet(...), Class:New(...), Class:IsSubclassOf(...).
local ClassMethods = {}
local ClassMT = { __index = ClassMethods }

local function chain(class)
    return function(_, current)
        if current == nil then return class end
        return current._parent
    end
end

-- The method `key` of the class or of a parent, or nil.
local function findMethod(class, key)
    for c in chain(class), nil, nil do
        local value = rawget(c, key)
        if value ~= nil then return value end
    end
end

local function findFacet(class, key)
    for c in chain(class), nil, nil do
        local facet = c._facets[key]
        if facet then return facet end
    end
end

local function findMissing(class)
    for c in chain(class), nil, nil do
        if c._missing then return c._missing end
    end
end

-- Creates a class, optionally extending `parent`. Methods are plain functions on the class table
-- (`function MyClass:DoThing() end`); instances are made with MyClass:New(fields).
function Objects.NewClass(name, parent)
    local class = setmetatable({ _name = name, _parent = parent, _facets = {} }, ClassMT)

    class._mt = {
        __index = function(self, key)
            local value = findMethod(class, key)
            if value ~= nil then return value end

            local facet = findFacet(class, key)
            if facet then
                local cache = rawget(self, "_facetCache")
                if cache[key] == nil then cache[key] = facet.factory(self) end
                return cache[key]
            end

            local missing = findMissing(class)
            if missing then return missing(self, key) end
        end,
        __tostring = function(self)
            return name .. "(" .. tostring(rawget(self, "id") or "?") .. ")"
        end,
    }
    return class
end

function Objects.HasFacet(class, key)
    return findFacet(class, key) ~= nil
end

function Objects.HasMethod(class, key)
    return findMethod(class, key) ~= nil
end

-- Does this class equal `other` or extend it?
function Objects.IsSubclass(class, other)
    for c in chain(class), nil, nil do
        if c == other then return true end
    end
    return false
end

function ClassMethods.IsSubclassOf(class, other) return Objects.IsSubclass(class, other) end

function ClassMethods.New(class, fields)
    local instance = fields or {}
    instance._class = class
    instance._facetCache = {}
    instance._props = {}
    return setmetatable(instance, class._mt)
end

-- Adds a section to the class and its subclasses: Class:RegisterFacet("inventory", function(object) return {...} end)
-- then object.inventory:... The factory runs once per object, the first time the section is used.
-- Names are lowercase, so they never clash with methods, which start with a capital.
function Objects.RegisterFacet(class, name, factory)
    if type(name) ~= "string" or not string.match(name, FACET_PATTERN) then
        error("RegisterFacet: invalid section name '" .. tostring(name) .. "' (lowercase letters, digits, underscores)", 3)
    end
    if name == "id" or findMethod(class, name) ~= nil then
        error("RegisterFacet: '" .. name .. "' is already used by " .. class._name, 3)
    end
    if type(factory) ~= "function" then
        error("RegisterFacet: expected a factory function", 3)
    end
    class._facets[name] = { factory = factory }
end

function ClassMethods.RegisterFacet(class, name, factory)
    return Objects.RegisterFacet(class, name, factory)
end

-- The root class ----------------------------------------------------------------------------------

local Object = OGP.Object or Objects.NewClass("Object")
OGP.Object = Object

-- Is this object an instance of the class, or of a class that extends it?
function Object:IsA(class)
    return Objects.IsSubclass(rawget(self, "_class"), class)
end

-- Properties: named values kept on an object while it exists. Names look like "<addon>.<name>".
function Object:GetProperty(name)
    return self._props[name]
end

function Object:HasProperty(name)
    return self._props[name] ~= nil
end

-- Sets a property; nil removes it. Fires the hook "OGP.PropertyChanged"(object, name, new, old).
function Object:SetProperty(name, value)
    if type(name) ~= "string" or not string.match(name, PROPERTY_PATTERN) then
        error("property names look like '<addon>.<name>', got '" .. tostring(name) .. "'", 2)
    end
    local old = self._props[name]
    self._props[name] = value
    if old ~= value then hook.Run("OGP.PropertyChanged", self, name, value, old) end
end

function Object:GetProperties()
    local copy = {}
    for name, value in pairs(self._props) do copy[name] = value end
    return copy
end

-- "x y z" with whole numbers, for messages.
function Objects.FormatVector(v)
    return string.format("%.0f %.0f %.0f", v.x, v.y, v.z)
end
