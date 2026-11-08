return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local env = server.env
        return env, env.OGP.Objects, env.OGP.Object
    end

    T.test("a class has methods, inherits them, and makes instances", function()
        local _, Objects, Object = setup()
        local Animal = Objects.NewClass("Animal", Object)
        function Animal:Name() return "animal " .. self.id end
        function Animal:Sound() return "..." end
        local Dog = Objects.NewClass("Dog", Animal)
        function Dog:Sound() return "woof" end

        local rex = Dog:New({ id = 7 })
        T.eq(rex:Name(), "animal 7")
        T.eq(rex:Sound(), "woof")
        T.eq(Animal:New({ id = 1 }):Sound(), "...")
        T.eq(tostring(rex), "Dog(7)")
    end)

    T.test("IsA follows the inheritance chain", function()
        local _, Objects, Object = setup()
        local Animal = Objects.NewClass("Animal", Object)
        local Dog = Objects.NewClass("Dog", Animal)
        local Cat = Objects.NewClass("Cat", Animal)
        local rex = Dog:New({ id = 1 })
        T.truthy(rex:IsA(Dog))
        T.truthy(rex:IsA(Animal))
        T.truthy(rex:IsA(Object))
        T.falsy(rex:IsA(Cat))
        T.truthy(Dog:IsSubclassOf(Animal))
        T.falsy(Animal:IsSubclassOf(Dog))
    end)

    T.test("instances do not see class helpers as methods", function()
        local _, Objects, Object = setup()
        local Thing = Objects.NewClass("Thing", Object)
        local t = Thing:New({ id = 1 })
        T.eq(t.RegisterFacet, nil)
        T.eq(t.New, nil)
    end)

    T.test("a section is created on first use, once per object", function()
        local _, Objects, Object = setup()
        local Thing = Objects.NewClass("Thing", Object)
        local made = 0
        Thing:RegisterFacet("shop", function(object)
            made = made + 1
            return { owner = object.id }
        end)
        local a, b = Thing:New({ id = "a" }), Thing:New({ id = "b" })
        T.eq(made, 0)
        T.eq(a.shop.owner, "a")
        T.eq(a.shop, a.shop)
        T.eq(b.shop.owner, "b")
        T.eq(made, 2)
    end)

    T.test("a section registered on a class also exists on its subclasses, not the other way round", function()
        local _, Objects, Object = setup()
        local Parent = Objects.NewClass("Parent", Object)
        local Child = Objects.NewClass("Child", Parent)
        Parent:RegisterFacet("everyone", function() return "p" end)
        Child:RegisterFacet("children", function() return "c" end)
        T.eq(Child:New({ id = 1 }).everyone, "p")
        T.eq(Child:New({ id = 1 }).children, "c")
        T.eq(Parent:New({ id = 1 }).children, nil)
    end)

    T.test("section names are validated and can not take a method's name", function()
        local _, Objects, Object = setup()
        local Thing = Objects.NewClass("Thing", Object)
        function Thing:Open() end
        T.raises(function() Thing:RegisterFacet("Open", function() end) end, "invalid section name")
        T.raises(function() Thing:RegisterFacet("id", function() end) end, "already used")
        T.raises(function() Thing:RegisterFacet("shop", "no") end, "factory function")
        function Thing:shop() end
        T.raises(function() Thing:RegisterFacet("shop", function() end) end, "already used")
    end)

    T.test("a class can answer for members it does not have", function()
        local _, Objects, Object = setup()
        local Thing = Objects.NewClass("Thing", Object)
        Thing._missing = function(_, key) return "missing " .. key end
        T.eq(Thing:New({ id = 1 }).whatever, "missing whatever")
    end)

    T.test("properties are kept per object, validated, and announced", function()
        local env, Objects, Object = setup()
        local Thing = Objects.NewClass("Thing", Object)
        local a, b = Thing:New({ id = 1 }), Thing:New({ id = 2 })
        local seen = {}
        env.hook.Add("OGP.PropertyChanged", "test", function(obj, name, new, old)
            seen[#seen + 1] = obj.id .. ":" .. name .. ":" .. tostring(old) .. ">" .. tostring(new)
        end)

        a:SetProperty("shop.price", 10)
        a:SetProperty("shop.price", 10)
        a:SetProperty("shop.price", 12)
        T.eq(a:GetProperty("shop.price"), 12)
        T.eq(b:GetProperty("shop.price"), nil)
        T.truthy(a:HasProperty("shop.price"))
        T.eq(a:GetProperties()["shop.price"], 12)
        a:SetProperty("shop.price", nil)
        T.falsy(a:HasProperty("shop.price"))
        T.eq(table.concat(seen, " "), "1:shop.price:nil>10 1:shop.price:10>12 1:shop.price:12>nil")
        T.raises(function() a:SetProperty("price", 1) end, "look like '<addon>.<name>'")
    end)

    T.test("getting the properties returns a copy", function()
        local _, Objects, Object = setup()
        local o = Objects.NewClass("Thing", Object):New({ id = 1 })
        o:SetProperty("a.b", 1)
        o:GetProperties()["a.b"] = 99
        T.eq(o:GetProperty("a.b"), 1)
    end)
end
