-- A fake client user interface for the tests: panels with the methods of Garry's Mod panels that OGP addons use,
-- classes registered with vgui.Register, the screen, the mouse, fonts and drawing. It draws nothing: it keeps the
-- state a test needs to look at (positions, sizes, parents, who is visible, what was drawn).
-- It does NOT prove that something looks right or that the real engine accepts a call; it catches logic mistakes.
--
-- Where the game's own behaviour matters (the context menu, the way a text field keeps it open, the icons of the list
-- "DesktopWindows"), the fake is a port of the game's Lua, with the file and the lines it comes from written next to it.

local Fake = {}

local function copyTable(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local out = {}
    seen[value] = out
    for k, v in pairs(value) do out[copyTable(k, seen)] = copyTable(v, seen) end
    return out
end

function Fake.install(env, r, world)
    world.screen = world.screen or { w = 1920, h = 1080 }
    r.mouse = { x = 0, y = 0, down = {} }
    r.drawn = {}
    r.sounds = {}
    r.fonts = {}
    r.state.clicker = false

    local classes = {}
    local created = {}   -- every panel, to flush layouts
    local front = 0

    local Base = {}
    local function newClass(base) return { _base = base } end
    classes.Panel = newClass(nil)
    classes.EditablePanel = newClass(classes.Panel)
    for _, name in ipairs({ "DPanel", "DLabel", "DButton", "DImage", "DIconLayout", "DCategoryList", "DFrame" }) do
        classes[name] = newClass(classes.Panel)
    end
    classes.DFrame._base = classes.EditablePanel -- the game's DFrame is an EditablePanel (vgui/dframe.lua)

    env.FILL, env.LEFT, env.RIGHT, env.TOP, env.BOTTOM = 5, 3, 4, 2, 1

    -- Methods every panel has -----------------------------------------------------------------------
    function Base:IsValid() return self.__valid == true end
    function Base:SetSize(w, h) self.__w, self.__h = w, h; self:InvalidateLayout() end
    function Base:GetSize() return self.__w, self.__h end
    function Base:SetWide(w) self.__w = w; self:InvalidateLayout() end
    function Base:SetTall(h) self.__h = h; self:InvalidateLayout() end
    function Base:GetWide() return self.__w end
    function Base:GetTall() return self.__h end
    function Base:SetPos(x, y) self.__x, self.__y = x, y end
    function Base:GetPos() return self.__x, self.__y end
    function Base:SetVisible(v) self.__visible = v == true end
    function Base:SetTooltip(text) self.__tooltip = text end
    function Base:GetTooltip() return self.__tooltip end

    -- Drag and drop: a port of lua/includes/extensions/client/panel/dragdrop.lua (the panels, the receivers, the watch of
    -- the mouse, the receiver function called while hovering and when dropping). Without the selection, the menu of a
    -- right-click drop and the drawing of the dragged panel.
    local dragndrop = {}
    env.dragndrop = dragndrop
    function dragndrop.Clear()
        dragndrop.m_Receiver, dragndrop.m_ReceiverSlot, dragndrop.m_DragWatch = nil, nil, nil
        dragndrop.m_MouseCode, dragndrop.m_MouseX, dragndrop.m_MouseY = 0, 0, 0
        dragndrop.m_DraggingMain, dragndrop.m_Dragging = nil, nil
    end
    dragndrop.Clear()
    function dragndrop.IsDragging() return dragndrop.m_Dragging ~= nil end
    function dragndrop.StartDragging()
        dragndrop.m_Dragging = { dragndrop.m_DragWatch }
        for _, v in pairs(dragndrop.m_Dragging) do if v:IsValid() then v:OnStartDragging() end end
        dragndrop.m_DraggingMain = dragndrop.m_DragWatch
        dragndrop.m_DraggingMain:MouseCapture(true)
        dragndrop.m_DragWatch = nil
    end
    function dragndrop.StopDragging()
        if dragndrop.m_Receiver and dragndrop.m_Receiver:IsValid() then
            dragndrop.m_Receiver:DragHoverEnd()
            dragndrop.m_Receiver = nil
        end
        for _, v in pairs(dragndrop.m_Dragging or {}) do if v:IsValid() then v:OnStopDragging() end end
        dragndrop.Clear()
    end
    function dragndrop.GetDroppable(name)
        if not name then return dragndrop.m_Dragging end
        if not dragndrop.m_Dragging then return end
        local t = {}
        for _, pnl in pairs(dragndrop.m_Dragging) do
            if pnl.m_DragSlot and pnl.m_DragSlot[name] then t[#t + 1] = pnl end
        end
        return t
    end
    function dragndrop.CallReceiverFunction(doDrop)
        if not dragndrop.m_ReceiverSlot or not (dragndrop.m_Receiver and dragndrop.m_Receiver:IsValid()) then return end
        if dragndrop.m_ReceiverSlot.Func then
            local droppable = dragndrop.GetDroppable(dragndrop.m_ReceiverSlot.Name)
            dragndrop.m_ReceiverSlot.Func(dragndrop.m_Receiver, droppable, doDrop, nil, 0, 0)
        end
    end
    function dragndrop.Drop()
        dragndrop.CallReceiverFunction(true)
        dragndrop.StopDragging()
    end
    function dragndrop.UpdateReceiver()
        local hovered = env.vgui.GetHoveredPanel()
        local receiver, slot
        if hovered and hovered:IsValid() then receiver, slot = hovered:GetValidReceiverSlot() end
        if dragndrop.m_Receiver and dragndrop.m_Receiver:IsValid() then
            if receiver == dragndrop.m_Receiver then return end
            dragndrop.m_Receiver:DragHoverEnd()
        end
        if not (receiver and receiver:IsValid()) then receiver, slot = nil, nil end
        dragndrop.m_Receiver, dragndrop.m_ReceiverSlot = receiver, slot
    end
    function dragndrop.Think()
        if dragndrop.m_DragWatch and dragndrop.m_DragWatch:IsValid() then
            local dist = math.abs(dragndrop.m_MouseX - env.gui.MouseX()) + math.abs(dragndrop.m_MouseY - env.gui.MouseY())
            if dist > 20 then dragndrop.StartDragging() return end
        end
        if dragndrop.m_Dragging ~= nil then
            dragndrop.UpdateReceiver()
            if dragndrop.m_Receiver and dragndrop.m_Receiver:IsValid() then dragndrop.CallReceiverFunction(false) end
        end
    end
    -- (the game runs this from the Think hook; the fake runs it in r:Frame, whatever the hook library is)

    function Base:Droppable(name)
        self.m_DragSlot = self.m_DragSlot or {}
        self.m_DragSlot[name] = {}
        return self.m_DragSlot[name]
    end
    function Base:Receiver(name, func, menu)
        self.m_ReceiverSlot = self.m_ReceiverSlot or {}
        self.m_ReceiverSlot[name] = { Name = name, Func = func, Menu = menu }
    end
    function Base:SetDragParent(parent) self.m_pDragParent = parent end
    function Base:GetValidReceiverSlot()
        if self.m_ReceiverSlot then
            for k, v in pairs(self.m_ReceiverSlot) do
                if dragndrop.m_DraggingMain and dragndrop.m_DraggingMain.m_DragSlot and dragndrop.m_DraggingMain.m_DragSlot[k] then
                    return self, v
                end
            end
        end
        local parent = self:GetParent()
        if not parent or not parent:IsValid() then return false end
        return parent:GetValidReceiverSlot()
    end
    function Base:IsDraggable() return self.m_DragSlot ~= nil end
    function Base:IsDragging() return self.m_DragSlot ~= nil and self.Dragging == true end
    function Base:OnStartDragging() self.Dragging = true; self:InvalidateLayout() end
    function Base:OnStopDragging() self.Dragging = false end
    function Base:DragMousePress(mcode)
        if dragndrop.IsDragging() then dragndrop.StopDragging() return end
        if self.m_pDragParent and self.m_pDragParent:IsValid() and self.m_pDragParent ~= self then
            return self.m_pDragParent:DragMousePress(mcode)
        end
        if not self.m_DragSlot then return end
        dragndrop.Clear()
        dragndrop.m_MouseCode = mcode
        dragndrop.m_DragWatch = self
        dragndrop.m_MouseX, dragndrop.m_MouseY = env.gui.MouseX(), env.gui.MouseY()
    end
    function Base:DragMouseRelease(mcode)
        if dragndrop.IsDragging() and dragndrop.m_MouseCode ~= mcode then
            self:MouseCapture(true)
            return true
        end
        if not dragndrop.IsDragging() then
            dragndrop.Clear()
            return false
        end
        dragndrop.Drop()
        self:MouseCapture(false)
        return true
    end
    function Base:DragHoverEnd() end
    function Base:DragHover() end

    -- Drawing a panel in the world (3D2D): the game paints a panel set as painted manually only where the code says.
    function Base:SetPaintedManually(b) self.__manual = b == true end
    function Base:IsPaintedManually() return self.__manual == true end
    function Base:ParentToHUD() self:SetParent(world.hudPanel) end
    -- Panel:PaintManual paints a panel that was set as painted manually, where the drawing is now (here: inside cam.Start3D2D)
    function Base:PaintManual()
        if not self.__manual then error("PaintManual on a panel that is not painted manually", 2) end
        if env.cam.__in2d then
            r.drawn[#r.drawn + 1] = { "paint2d", self, r.renderTarget }
            return
        end
        if not env.cam.__in3d2d then error("PaintManual outside cam.Start3D2D / cam.End3D2D or cam.Start2D / cam.End2D", 2) end
        r.drawn[#r.drawn + 1] = { "paint3d2d", self, env.cam.__in3d2d }
    end
    -- A panel's own flag; the game hides what is inside a hidden panel without changing their flags.
    function Base:IsVisible() return self.__visible end
    function Base:__shown()
        local p = self
        while p do
            if not p.__visible then return false end
            p = p.__parent
        end
        return true
    end
    function Base:SetAlpha(a) self.__alpha = a end
    function Base:SetZPos(z) self.__z = z end
    function Base:SetCursor(c) self.__cursor = c end
    function Base:SetTooltip(t) self.__tooltip = t end
    function Base:SetMouseInputEnabled(b) self.__mouse = b == true end
    function Base:IsMouseInputEnabled() return self.__mouse end
    function Base:SetKeyboardInputEnabled(b) self.__keyboard = b == true end
    function Base:IsKeyboardInputEnabled() return self.__keyboard end
    -- A popup takes the mouse and the keyboard; whether it is shown is not touched.
    function Base:MakePopup() self.__popup = true; self.__mouse = true; self.__keyboard = true; front = front + 1; self.__front = front end
    function Base:IsPopup() return self.__popup == true end
    function Base:MoveToFront() front = front + 1; self.__front = front end
    function Base:MouseCapture(b) world.captured = b and self or nil end
    function Base:RequestFocus() r.state.keyboardFocus = self end
    function Base:HasFocus() return r.state.keyboardFocus == self end
    function Base:HasHierarchicalFocus() return r.state.keyboardFocus ~= nil and (r.state.keyboardFocus == self or r.state.keyboardFocus:HasParent(self)) end
    function Base:IsHovered() return self:__contains(r.mouse.x, r.mouse.y) end
    function Base:GetParent() return self.__parent end
    function Base:GetChildren() local copy = {}; for i, c in ipairs(self.__children) do copy[i] = c end; return copy end
    function Base:HasParent(p) local c = self.__parent; while c do if c == p then return true end; c = c.__parent end; return false end
    function Base:InvalidateLayout(now) self.__invalid = true; if now then self:__layout() end end
    function Base:Clear() for _, c in ipairs(self:GetChildren()) do c:Remove() end end
    function Base:__layout()
        self.__invalid = false
        local f = self.PerformLayout
        if f then f(self, self.__w, self.__h) end
    end
    function Base:LocalToScreen(x, y)
        local ax, ay = x, y
        local p = self
        while p and p ~= world.worldPanel do ax, ay = ax + p.__x, ay + p.__y; p = p.__parent end
        return ax, ay
    end
    function Base:ScreenToLocal(x, y)
        local ox, oy = self:LocalToScreen(0, 0)
        return x - ox, y - oy
    end
    function Base:LocalCursorPos() return self:ScreenToLocal(r.mouse.x, r.mouse.y) end
    function Base:CursorPos() return self:LocalCursorPos() end
    function Base:__contains(x, y)
        if not self.__valid or not self:__shown() then return false end
        local lx, ly = self:ScreenToLocal(x, y)
        return lx >= 0 and ly >= 0 and lx < self.__w and ly < self.__h
    end
    function Base:SetParent(p)
        if self.__parent then
            for i, c in ipairs(self.__parent.__children) do if c == self then table.remove(self.__parent.__children, i) break end end
        end
        self.__parent = p
        if p then p.__children[#p.__children + 1] = self; p:InvalidateLayout() end
    end
    function Base:Remove()
        if not self.__valid then return end
        for _, c in ipairs(self:GetChildren()) do c:Remove() end
        local onRemove = self.OnRemove
        if onRemove then onRemove(self) end
        self.__valid = false
        self.__visible = false
        self:SetParent(nil)
        if world.captured == self then world.captured = nil end
        if r.state.keyboardFocus == self then r.state.keyboardFocus = nil end
    end

    -- What the game's context menu and its windows use (placement and look are not simulated beyond what a test reads)
    function Base:Add(className) return env.vgui.Create(className, self) end
    function Base:SetWorldClicker(b) self.__worldClicker = b == true end
    function Base:IsWorldClicker() return self.__worldClicker == true end
    function Base:Dock(mode)
        self.__dock = mode
        if mode == env.FILL and self.__parent then
            self.__x, self.__y = 0, 0
            self.__w, self.__h = self.__parent.__w, self.__parent.__h
        end
    end
    function Base:DockMargin() end
    function Base:DockPadding() end
    function Base:Center()
        local p = self.__parent
        if p then self.__x, self.__y = (p.__w - self.__w) / 2, (p.__h - self.__h) / 2 end
    end
    function Base:SetFocusTopLevel() end
    -- The engine's name for the panel: a Lua panel built on an EditablePanel is a "LuaEditablePanel" (the game looks for
    -- those to clear the keyboard focus of a text field), the others are named after their class.
    function Base:GetClassName()
        if self.__isEditable and self:__isEditable() then return "LuaEditablePanel" end
        return self.ClassName
    end
    function Base:IsOurChild(p) return p == self or (p ~= nil and p:HasParent(self)) end
    -- Takes the keyboard away from whatever is inside this panel.
    function Base:KillFocus()
        local focus = r.state.keyboardFocus
        if focus and (focus == self or focus:HasParent(self)) then
            r.state.keyboardFocus = nil
            local lost = focus.OnLoseFocus
            if lost then lost(focus) end
        end
    end

    -- Classes of the game that the context menu is built with ------------------------------------------
    function classes.DLabel:SetText(t) self.__text = t end
    function classes.DLabel:GetText() return self.__text or "" end
    function classes.DLabel:SetContentAlignment() end
    function classes.DLabel:SetTextColor() end
    function classes.DLabel:SetExpensiveShadow() end
    function classes.DImage:SetImage(path) self.__image = path end
    function classes.DIconLayout:SetBorder() end
    function classes.DIconLayout:SetSpaceX() end
    function classes.DIconLayout:SetSpaceY() end
    function classes.DIconLayout:SetLayoutDir() end
    function classes.DIconLayout:SetStretchWidth() end
    function classes.DIconLayout:SetStretchHeight() end
    function classes.DFrame:SetTitle(t) self.__title = t end
    function classes.DFrame:GetTitle() return self.__title end
    function classes.DCategoryList:AddItem() end
    function classes.DCategoryList:Rebuild() end

    -- A button (vgui/dbutton.lua): pressing it holds the mouse, releasing it over the button clicks it
    function classes.DButton:SetText(t) self.__text = t end
    function classes.DButton:DoClick() end
    function classes.DButton:OnMousePressed(code)
        if code ~= env.MOUSE_LEFT then return end
        self.Depressed = true
        self:MouseCapture(true)
    end
    function classes.DButton:OnMouseReleased(code)
        if code ~= env.MOUSE_LEFT or not self.Depressed then return end
        self.Depressed = false
        self:MouseCapture(false)
        if self:IsHovered() then self:DoClick() end
    end

    -- A text entry (vgui/dtextentry.lua): taking the focus and losing it are told to the game through hooks, which is how
    -- the context menu learns that a field needs the keyboard (lines 345-365)
    -- DModelPanel (lua/vgui/dmodelpanel.lua): a model drawn in a panel. The fake keeps the model, the camera and what the panel
    -- was asked to draw; a model is 20 x 20 x 60 units big.
    -- SpawnIcon: the icon of a model that the game draws once and keeps (vgui/spawnicon.lua)
    classes.SpawnIcon = newClass(classes.Panel)
    -- The game's icon is given a model name; with none it prints a trace and does nothing, with something that is not a text it
    -- fails, and with an empty text it shows the error model. None of those is ever what an addon means: the fake refuses them,
    -- and counts the models it was given (an icon that is given the same model again is loading it for nothing).
    function classes.SpawnIcon:SetModel(name)
        if type(name) ~= "string" or name == "" then
            error("SpawnIcon:SetModel was given " .. (name == nil and "no model name" or type(name) == "string" and "an empty model name" or ("a " .. type(name))), 2)
        end
        self.__modelName = name
        self.__modelSets = (self.__modelSets or 0) + 1
    end
    function classes.SpawnIcon:GetModelName() return self.__modelName end

    -- ModelImage: the engine's control that draws the icon the game made for a model (what SpawnIcon holds inside, without its frame
    -- and tooltip). Same rules for the model name. (GetModelName is for the tests: the real control does not have it.)
    classes.ModelImage = newClass(classes.Panel)
    function classes.ModelImage:SetModel(name)
        if type(name) ~= "string" or name == "" then
            error("ModelImage:SetModel was given " .. (name == nil and "no model name" or type(name) == "string" and "an empty model name" or ("a " .. type(name))), 2)
        end
        self.__modelName = name
        self.__modelSets = (self.__modelSets or 0) + 1
    end
    function classes.ModelImage:GetModelName() return self.__modelName end

    classes.DModelPanel = newClass(classes.Panel)
    function classes.DModelPanel:Init()
        self.vCamPos, self.vLookatPos, self.fFOV = env.Vector(50, 50, 50), env.Vector(0, 0, 40), 70
        self.bAnimated = false
    end
    function classes.DModelPanel:SetModel(name)
        local entity = { model = name, angles = env.Angle() }
        function entity:IsValid() return true end
        function entity:GetModel() return self.model end
        function entity:SetAngles(a) self.angles = a end
        function entity:GetRenderBounds() return env.Vector(-10, -10, 0), env.Vector(10, 10, 60) end
        function entity:Remove() self.removed = true end
        self.Entity = entity
    end
    function classes.DModelPanel:GetModel() return self.Entity and self.Entity:GetModel() end
    function classes.DModelPanel:GetEntity() return self.Entity end
    function classes.DModelPanel:SetCamPos(v) self.vCamPos = v end
    function classes.DModelPanel:GetCamPos() return self.vCamPos end
    function classes.DModelPanel:SetLookAt(v) self.vLookatPos = v end
    function classes.DModelPanel:GetLookAt() return self.vLookatPos end
    function classes.DModelPanel:SetFOV(f) self.fFOV = f end
    function classes.DModelPanel:GetFOV() return self.fFOV end
    function classes.DModelPanel:SetAnimated(b) self.bAnimated = b == true end
    function classes.DModelPanel:SetAmbientLight(c) self.colAmbientLight = c end
    function classes.DModelPanel:SetDirectionalLight(i, c) self.DirectionalLight = self.DirectionalLight or {}; self.DirectionalLight[i] = c end
    function classes.DModelPanel:LayoutEntity(entity) entity:SetAngles(env.Angle(0, 0, 0)) end
    function classes.DModelPanel:Paint(w, h)
        if not self.Entity then return end
        self:LayoutEntity(self.Entity)
        r.drawn[#r.drawn + 1] = { "model", self.Entity.model }
    end
    function classes.DModelPanel:OnRemove() if self.Entity then self.Entity:Remove() end end

    classes.DTextEntry = newClass(classes.EditablePanel)
    function classes.DTextEntry:Init() self.m_bLoseFocusOnClickAway = true end
    function classes.DTextEntry:SetValue(v) self.__value = tostring(v); local f = self.OnValueChange; if f then f(self, self.__value) end end
    function classes.DTextEntry:GetValue() return self.__value or "" end
    -- As dtextentry.lua: the engine calls OnTextChanged() with the panel only, which calls OnChange().
    function classes.DTextEntry:OnTextChanged() self:OnChange() end
    function classes.DTextEntry:OnChange() end
    function classes.DTextEntry:OnEnter() end
    function classes.DTextEntry:SetMultiline(b) self.__multiline = b == true end
    function classes.DTextEntry:IsMultiline() return self.__multiline == true end
    -- What the engine does when the player types: the text changes, then OnTextChanged() is called.
    function classes.DTextEntry:Type(text) self.__value = tostring(text); self:OnTextChanged() end
    function classes.DTextEntry:GetText() return self.__value or "" end
    function classes.DTextEntry:SetFont(f) self.__font = f end
    function classes.DTextEntry:SetPaintBackground(b) self.m_bBackground = b end -- AccessorFunc "m_bBackground" in the game
    function classes.DTextEntry:DrawTextEntryText() r.drawn[#r.drawn + 1] = { "entrytext" } end
    function classes.DTextEntry:IsEditing() return r.state.keyboardFocus == self end
    function classes.DTextEntry:OnGetFocus() env.hook.Run("OnTextEntryGetFocus", self) end
    function classes.DTextEntry:OnLoseFocus() env.hook.Call("OnTextEntryLoseFocus", nil, self) end
    -- The engine tells the entry it has the focus when it is given it, and that it lost it when another panel takes it
    function classes.DTextEntry:RequestFocus()
        local old = r.state.keyboardFocus
        if old == self then return end
        r.state.keyboardFocus = self
        if old and old.OnLoseFocus then old:OnLoseFocus() end
        local got = self.OnGetFocus
        if got then got(self) end
    end

    -- Is this panel an EditablePanel (or built on one)? The game looks for one to clear the focus of a text field.
    local function isEditable(panel)
        local class = classes[panel.ClassName]
        while class do
            if class == classes.EditablePanel then return true end
            class = class._base
        end
        return false
    end
    function Base:__isEditable() return isEditable(self) end

    -- vgui --------------------------------------------------------------------------------------------
    local function instanceLookup(class)
        return function(_, key)
            local c = class
            while c do
                local v = rawget(c, key)
                if v ~= nil then return v end
                c = c._base
            end
            return Base[key]
        end
    end

    local function newPanel(class, name)
        local p = setmetatable({
            __valid = true, __visible = true, __children = {}, __x = 0, __y = 0, __w = 64, __h = 24, __mouse = true,
            __keyboard = false, __alpha = 255, __front = 0, ClassName = name,
        }, { __index = instanceLookup(class) })
        created[#created + 1] = p
        return p
    end

    -- The game's lists (lua/includes/modules/list.lua): Get gives a copy, and list.Set("DesktopWindows", ...) puts an icon
    -- in the context menu the next time the game builds it
    local lists = {}
    r.lists = lists
    local function listForEdit(name)
        if lists[name] == nil then lists[name] = {} end
        return lists[name]
    end
    env.list = {
        Get = function(name) return copyTable(listForEdit(name)) end,
        GetForEdit = listForEdit,
        Set = function(name, key, value) listForEdit(name)[key] = value end,
        Add = function(name, value) table.insert(listForEdit(name), value) end,
        RemoveEntry = function(name, key) listForEdit(name)[key] = nil end,
        HasEntry = function(name, key) return lists[name] ~= nil and lists[name][key] ~= nil end,
        GetEntry = function(name, key) return copyTable(listForEdit(name)[key]) end,
    }

    env.vgui = env.vgui or {}
    function env.vgui.Register(name, tbl, baseName)
        if baseName and not classes[baseName] then error("vgui.Register: unknown base panel '" .. baseName .. "'") end
        tbl._base = baseName and classes[baseName] or nil
        tbl.ClassName = name
        classes[name] = tbl
        return tbl
    end
    function env.vgui.GetControlTable(name) return classes[name] end
    function env.vgui.Create(name, parent)
        local class = classes[name]
        if not class then return nil end
        local p = newPanel(class, name)
        p:SetParent(parent or world.worldPanel)
        local init = p.Init
        if init then init(p) end
        return p
    end
    function env.vgui.GetWorldPanel() return world.worldPanel end
    function env.GetHUDPanel() return world.hudPanel end
    -- The panel under the cursor: of the panels that contain it (shown ones only: a panel that is hidden, or inside a hidden
    -- one, is never under the cursor), the one on the window that is in front, and inside that window the deepest.
    function env.vgui.GetHoveredPanel()
        local best, bestFront, bestDepth
        for _, p in ipairs(created) do
            if p.__valid and p:__shown() and p:__contains(r.mouse.x, r.mouse.y) then
                local front, depth, c = p.__front or 0, 0, p.__parent
                while c do
                    front = math.max(front, c.__front or 0)
                    depth = depth + 1
                    c = c.__parent
                end
                if not best or front > bestFront or (front == bestFront and depth >= bestDepth) then
                    best, bestFront, bestDepth = p, front, depth
                end
            end
        end
        return best
    end

    world.worldPanel = newPanel(newClass(nil), "WorldPanel")
    world.worldPanel.__w, world.worldPanel.__h = world.screen.w, world.screen.h
    world.hudPanel = newPanel(newClass(nil), "HUDPanel")
    world.hudPanel.__w, world.hudPanel.__h = world.screen.w, world.screen.h

    -- Runs every layout that was asked for, until nothing is left.
    function env._vguiFlush()
        for _ = 1, 20 do
            local any = false
            for _, p in ipairs(created) do
                if p.__valid and p.__invalid then any = true; p:__layout() end
            end
            if not any then return end
        end
    end

    -- Screen, mouse, drawing ---------------------------------------------------------------------------
    env.ScrW = function() return world.screen.w end
    env.ScrH = function() return world.screen.h end
    env.FrameTime = function() return 0.016 end
    env.MOUSE_LEFT, env.MOUSE_RIGHT, env.MOUSE_MIDDLE = 107, 108, 109
    env.TEXT_ALIGN_LEFT, env.TEXT_ALIGN_CENTER, env.TEXT_ALIGN_RIGHT, env.TEXT_ALIGN_TOP, env.TEXT_ALIGN_BOTTOM = 0, 1, 2, 3, 4

    env.gui.MouseX = function() return r.mouse.x end
    env.gui.MouseY = function() return r.mouse.y end
    env.gui.EnableScreenClicker = function(b) r.state.clicker = b == true end
    env.gui.ScreenToVector = function() return env.Vector(0, 0, 0) end
    env.input.IsMouseDown = function(code) return r.mouse.down[code] == true end
    -- the keys held down (a test sets r.keysDown[code] = true); nothing is held by default
    r.keysDown = {}
    -- input.SelectWeapon(weapon): the player takes that weapon in hand (a test reads r.selectedWeapon)
    env.input.SelectWeapon = function(weapon) r.selectedWeapon = weapon end
    env.input.IsKeyDown = function(code) return r.keysDown[code] == true end
    env.input.GetCursorPos = function() return r.mouse.x, r.mouse.y end

    -- Things the game's menus call that have nothing to show here
    env.RestoreCursorPosition = function() end
    env.RememberCursorPosition = function() end
    -- The bar at the top of the context menu (lua/includes/modules/menubar.lua, vgui/dmenubar.lua, dmenu.lua, dmenuoption.lua): its menus
    -- hold options that can be checked (a click toggles the check and calls OnChecked, as DMenuOption does).
    -- The game closes its menus as lua/derma/derma_menus.lua does: every menu that was made or opened since the last time is deleted if it
    -- deletes itself (a sub menu does, unless SetDeleteSelf(false) was called) and only hidden if not; the list is then empty.
    local registered = {}
    function env.CloseDermaMenus()
        for _, menu in ipairs(registered) do
            if menu.valid then
                if menu.deleteSelf then menu.valid = false; menu.options = {} else menu.visible = false end
            end
        end
        registered = {}
    end
    local function newMenu()
        local menu = { options = {}, valid = true, visible = false, deleteSelf = true }
        registered[#registered + 1] = menu
        function menu:IsValid() return self.valid end
        function menu:IsVisible() return self.visible end
        function menu:SetDeleteSelf(b) self.deleteSelf = b == true end
        function menu:Open() self.visible = true; registered[#registered + 1] = self end
        function menu:Hide() self.visible = false end
        function menu:Clear() self.options = {} end
        function menu:AddSpacer() self.options[#self.options + 1] = { spacer = true } end
        function menu:AddOption(text, func)
            local option = { text = text, func = func, checked = false, checkable = false }
            function option:SetIsCheckable(b) self.checkable = b end
            function option:GetChecked() return self.checked end
            function option:SetChecked(b)
                if self.checked ~= b and self.OnChecked then self:OnChecked(b) end
                self.checked = b
            end
            option.enabled = true
            function option:SetEnabled(b) self.enabled = b == true end
            function option:Click()
                if not self.enabled then return end
                if self.checkable then self:SetChecked(not self.checked) end
                if self.func then self.func() end
                env.CloseDermaMenus() -- the game closes the menus after an option is chosen
            end
            -- the mouse comes on the option: its sub menu opens, if it still exists
            function option:Hover()
                local sub = self.submenu
                if sub and sub.valid then sub.visible = true; registered[#registered + 1] = sub return sub end
            end
            self.options[#self.options + 1] = option
            return option
        end
        -- DMenu:AddSubMenu(text, func): returns the menu that opens from the option, and the option
        function menu:AddSubMenu(text, func)
            local sub = newMenu()
            local option = self:AddOption(text, func)
            option.submenu = sub
            return sub, option
        end
        return menu
    end
    -- The windows that ask something (lua/derma/derma_utils.lua): Derma_StringRequest asks for a text, Derma_Query asks to choose
    -- between buttons. A test answers by calling the callback of the last one: r.dialogs[#r.dialogs].enter("text"), .choose(1)...
    r.dialogs = {}
    function env.Derma_StringRequest(title, text, default, onEnter, onCancel, enterText, cancelText)
        r.dialogs[#r.dialogs + 1] = { kind = "string", title = title, text = text, default = default, enter = onEnter, cancel = onCancel }
    end
    function env.Derma_Query(text, title, ...)
        local buttons, choices = { ... }, {}
        for i = 1, #buttons, 2 do choices[#choices + 1] = { label = buttons[i], fn = buttons[i + 1] } end
        local dialog = { kind = "query", title = title, text = text, choices = choices }
        function dialog.choose(index) if choices[index] and choices[index].fn then choices[index].fn() end end
        r.dialogs[#r.dialogs + 1] = dialog
    end
    function env.Derma_Message(text, title, button) r.dialogs[#r.dialogs + 1] = { kind = "message", title = title, text = text } end
    -- notification.AddLegacy(text, type, seconds): the small messages at the bottom right
    r.notifications = {}
    env.NOTIFY_GENERIC, env.NOTIFY_ERROR, env.NOTIFY_UNDO, env.NOTIFY_HINT, env.NOTIFY_CLEANUP = 0, 1, 2, 3, 4
    env.notification = { AddLegacy = function(text, kind, seconds) r.notifications[#r.notifications + 1] = { text = text, kind = kind, seconds = seconds } end }
    -- DermaMenu(): a menu that opens where the mouse is (derma/derma_menus.lua)
    function env.DermaMenu()
        local menu = newMenu()
        function menu:Open() self.visible = true; registered[#registered + 1] = self; r.lastMenu = self end
        return menu
    end
    env.menubar = { ParentTo = function() end, Control = { Menus = {}, valid = true } }
    function env.menubar.Control:IsValid() return self.valid end
    function env.menubar.Control:AddOrGetMenu(label)
        if not self.Menus[label] then
            local m = newMenu()
            m:SetDeleteSelf(false) -- as DMenuBar:AddMenu does
            m:Hide()
            self.Menus[label] = m
        end
        return self.Menus[label]
    end
    -- the player clicks the button of a menu of the bar (DMenuBar:AddMenu: the menu opens under it)
    function env.menubar.Control:OpenMenu(label) self.Menus[label]:Open() end
    env.spawnmenu = { ActiveControlPanel = function() return nil end }
    env.color_white = { r = 255, g = 255, b = 255, a = 255 }

    -- A translation pushed with cam.PushModelMatrix moves everything drawn after it, as in the game
    local offsets = { { 0, 0 } }
    env.Matrix = function()
        local m = { x = 0, y = 0 }
        function m:Identity() self.x, self.y = 0, 0 end
        function m:Translate(v) self.x, self.y = v.x or 0, v.y or 0 end
        return m
    end
    env.cam = {
        -- 3D2D: the game's cam.Start3D2D(pos, angles, scale) ... cam.End3D2D() (what DarkRP's own entities use)
        Start3D2D = function(pos, ang, scale) env.cam.__in3d2d = { pos = pos, ang = ang, scale = scale } end,
        End3D2D = function() env.cam.__in3d2d = nil end,
        Start2D = function() env.cam.__in2d = true end,
        End2D = function() env.cam.__in2d = nil end,
        PushModelMatrix = function(m) local top = offsets[#offsets]; offsets[#offsets + 1] = { top[1] + m.x, top[2] + m.y } end,
        PopModelMatrix = function() offsets[#offsets] = nil end,
    }
    function r:DrawOffset() local top = offsets[#offsets]; return top[1], top[2] end

    -- What the engine's drawing functions refuse: a number that is not one (nil, NaN, a text), a color that is not a table of numbers.
    local function number(fname, position, value)
        if type(value) ~= "number" or value ~= value then
            error("bad argument #" .. position .. " to '" .. fname .. "' (number expected, got " .. (value ~= value and type(value) == "number" and "nan" or type(value)) .. ")", 3)
        end
    end
    local function colorOf(fname, position, color)
        if type(color) ~= "table" or type(color.r) ~= "number" or type(color.g) ~= "number" or type(color.b) ~= "number" then
            error("bad argument #" .. position .. " to '" .. fname .. "' (Color expected, got " .. type(color) .. ")", 3)
        end
    end
    local function rectangle(fname, x, y, w, h)
        number(fname, 1, x); number(fname, 2, y); number(fname, 3, w); number(fname, 4, h)
    end

    env.surface = {
        CreateFont = function(name, data) r.fonts[name] = data end,
        SetFont = function(name) r.font = name end,
        -- a font made with surface.CreateFont is as big as it was asked (8 pixels wide and 14 high per 14 of size); the game's own are 8 x 14
        GetTextSize = function(text)
            local font = r.fonts[r.font]
            local scale = font and font.size and font.size / 14 or 1
            return math.floor(#tostring(text) * 8 * scale), math.floor(14 * scale)
        end,
        SetDrawColor = function(a, b, c, d)
            if type(a) == "table" then
                colorOf("SetDrawColor", 1, a)
                r.drawColor = { r = a.r, g = a.g, b = a.b, a = a.a or 255 }
            else
                number("SetDrawColor", 1, a); number("SetDrawColor", 2, b); number("SetDrawColor", 3, c)
                r.drawColor = { r = a, g = b, b = c, a = d or 255 }
            end
        end,
        SetTextColor = function() end, SetTextPos = function() end,
        DrawRect = function(x, y, w, h) rectangle("DrawRect", x, y, w, h); local ox, oy = r:DrawOffset(); r.drawn[#r.drawn + 1] = { "rect", x + ox, y + oy, w, h, r.drawColor } end,
        DrawOutlinedRect = function(x, y, w, h) rectangle("DrawOutlinedRect", x, y, w, h); local ox, oy = r:DrawOffset(); r.drawn[#r.drawn + 1] = { "outline", x + ox, y + oy, w, h, r.drawColor } end,
        DrawLine = function() end, DrawText = function() end,
        DrawPoly = function(points) local ox, oy = r:DrawOffset(); local list = {}; for i, p in ipairs(points) do list[i] = { x = p.x + ox, y = p.y + oy } end; r.drawn[#r.drawn + 1] = { "poly", #points, r.drawColor, list } end,
        SetMaterial = function(material) r.material = material end,
        -- the sounds of the interface, in the order they were played
        PlaySound = function(path) r.sounds[#r.sounds + 1] = path end,
        DrawTexturedRect = function(x, y, w, h) local ox, oy = r:DrawOffset(); r.drawn[#r.drawn + 1] = { "texture", x + ox, y + oy, w, h, r.material, r.drawColor } end,
    }
    -- A material keeps the textures it was given ($basetexture...), a render target is a name and a size; render.* keeps which is current
    env.Material = function(path)
        local material = { path = path, textures = {} }
        function material:SetTexture(key, texture) self.textures[key] = texture end
        return material
    end
    env.GetRenderTarget = function(name, w, h) return { name = name, w = w, h = h } end
    env.render = {
        PushRenderTarget = function(target) r.renderTargets = r.renderTargets or {}; table.insert(r.renderTargets, target); r.renderTarget = target end,
        PopRenderTarget = function() table.remove(r.renderTargets); r.renderTarget = r.renderTargets[#r.renderTargets] end,
        Clear = function() r.drawn[#r.drawn + 1] = { "clear", r.renderTarget } end,
    }
    env.FrameNumber = function() return r.frame or 0 end
    env.draw = {
        NoTexture = function() end,
        RoundedBoxEx = function(radius, x, y, w, h, color, tl, tr, bl, br) number("RoundedBoxEx", 1, radius); rectangle("RoundedBoxEx", x, y, w, h); colorOf("RoundedBoxEx", 6, color); local ox, oy = r:DrawOffset(); r.drawn[#r.drawn + 1] = { "box", x + ox, y + oy, w, h, color, radius, { tl, tr, bl, br } } end,
        RoundedBox = function(radius, x, y, w, h, color) number("RoundedBox", 1, radius); rectangle("RoundedBox", x, y, w, h); colorOf("RoundedBox", 6, color); local ox, oy = r:DrawOffset(); r.drawn[#r.drawn + 1] = { "box", x + ox, y + oy, w, h, color, radius } end,
        -- like the game's: the text is placed by its alignment (the point is its left, center or right; its top, center or bottom), and its
        -- size is that of the font. The alignments are recorded (7 and 8) so a test can work out where the text really lies.
        SimpleText = function(text, font, x, y, color, xAlign, yAlign)
            number("SimpleText", 3, x); number("SimpleText", 4, y)
            if color ~= nil then colorOf("SimpleText", 5, color) end
            local ox, oy = r:DrawOffset()
            local f = r.fonts[font]
            local scale = f and f.size and f.size / 14 or 1
            local w, h = math.floor(#tostring(text) * 8 * scale), math.floor(14 * scale)
            r.drawn[#r.drawn + 1] = { "text", tostring(text), font, x + ox, y + oy, color, xAlign or 0, yAlign or 3, w, h }
            return w, h
        end,
    }

    -- Test helpers on the realm ----------------------------------------------------------------------------
    function r:MoveMouse(x, y) r.mouse.x, r.mouse.y = x, y end
    -- Like the engine, a release goes to the panel that captured the mouse.
    function r:MouseDown(code, on)
        r.mouse.down[code] = on ~= false
        local captured = world.captured
        if on == false and captured and captured.OnMouseReleased then captured:OnMouseReleased(code) end
    end

    -- A click as the engine delivers it: the panel under the cursor that takes the mouse (what only passes it through,
    -- a label, hands it to its parent) is named to the hook VGUIMousePressed first, then it gets OnMousePressed; the
    -- release goes to the panel that holds the mouse, else to the panel that was pressed.
    local function mouseTarget(panel)
        while panel and not panel.__mouse do panel = panel.__parent end
        return panel
    end
    function r:MousePress(panel, code)
        code = code or env.MOUSE_LEFT
        if panel then
            local cx, cy = panel:LocalToScreen(panel:GetWide() / 2, panel:GetTall() / 2)
            r.mouse.x, r.mouse.y = cx, cy
        end
        local target = world.captured or mouseTarget(panel) or env.vgui.GetHoveredPanel()
        r.mouse.down[code] = true
        r.pressed = target
        env.hook.Run("VGUIMousePressed", target, code)
        local pressed = target and target.OnMousePressed
        if pressed then pressed(target, code) end
        return target
    end
    function r:MouseRelease(code)
        code = code or env.MOUSE_LEFT
        r.mouse.down[code] = false
        local target = world.captured or r.pressed
        r.pressed = nil
        if target and target.IsValid and target:IsValid() and target.OnMouseReleased then target:OnMouseReleased(code) end
    end
    function r:ClickOn(panel, code)
        r:MousePress(panel, code)
        r:MouseRelease(code)
    end

    -- One frame of the game: the Think hook, then the Think of every panel that can be seen (a hidden panel does not think)
    function r:Frame(count)
        for _ = 1, count or 1 do
            env.hook.Run("Think")
            dragndrop.Think()
            local all = {}
            for i, p in ipairs(created) do all[i] = p end
            for _, p in ipairs(all) do
                if p.__valid and p:__shown() and p.Think then p:Think() end
            end
            world:Flush()
        end
    end

    -- A text field takes the keyboard, as when the player clicks into it
    function r:FocusTextEntry(entry)
        r:MousePress(entry)
        r:MouseRelease()
        entry:RequestFocus()
    end

    -- The context key, as the console commands of the game run it (lua/includes/... gamemodes/base cl_spawnmenu.lua:29-36)
    function r:PressContextKey() env.hook.Run("OnContextMenuOpen") end
    function r:ReleaseContextKey() env.hook.Run("OnContextMenuClose") end
    r.CloseContextKey = r.ReleaseContextKey

    -- The game's own context menu (g_ContextMenu), made the way the sandbox gamemode does, with the hooks around it.
    -- Port of gamemodes/sandbox/gamemode/spawnmenu/contextmenu.lua and the hooks of spawnmenu.lua (lines 272-299) and
    -- cl_spawnmenu.lua (lines 38-59).
    function r:CreateContextMenu()
        local GM = env.GM
        local lastOpen = 0
        local function toggleMode() return env.GetConVar("spawnmenu_toggle"):GetBool() end

        local ContextMenu = {}
        function ContextMenu:Init()
            self:SetWorldClicker(true)
            self.Canvas = env.vgui.Create("DCategoryList", self)
            self:SetHangOpen(false)
            self:Dock(env.FILL)
        end
        function ContextMenu:SetHangOpen(b) self.m_bHangOpen = b end
        function ContextMenu:GetHangOpen() return self.m_bHangOpen end
        function ContextMenu:Open()
            self:SetHangOpen(false)
            if self:IsVisible() then return end
            env.CloseDermaMenus()
            self:MakePopup()
            self:SetVisible(true)
            self:SetKeyboardInputEnabled(false)
            self:SetMouseInputEnabled(true)
            env.RestoreCursorPosition()
        end
        function ContextMenu:Close()
            if self:GetHangOpen() then
                self:SetHangOpen(false)
                return
            end
            env.RememberCursorPosition()
            env.CloseDermaMenus()
            self:SetKeyboardInputEnabled(false)
            self:SetMouseInputEnabled(false)
            self:SetAlpha(255)
            self:SetVisible(false)
        end
        function ContextMenu:StartKeyFocus()
            self:SetKeyboardInputEnabled(true)
            self:SetHangOpen(true)
        end
        function ContextMenu:EndKeyFocus()
            self:SetKeyboardInputEnabled(false)
        end
        env.vgui.Register("ContextMenu", ContextMenu, "EditablePanel")

        function GM:ContextMenuEnabled() return true end
        function GM:ContextMenuOpen() return true end
        function GM:ContextMenuOpened() end
        function GM:ContextMenuClosed() end
        function GM:ContextMenuCreated() end

        function GM:OnContextMenuOpen()
            if toggleMode() and env.g_ContextMenu and env.g_ContextMenu:IsVisible() then return end
            lastOpen = env.SysTime()
            if not env.hook.Call("ContextMenuOpen", self) then return end
            if env.IsValid(env.g_ContextMenu) and not env.g_ContextMenu:IsVisible() then
                env.g_ContextMenu:Open()
                env.menubar.ParentTo(env.g_ContextMenu)
            end
            env.hook.Call("ContextMenuOpened", self)
        end
        function GM:OnContextMenuClose()
            if toggleMode() and env.SysTime() - lastOpen < 0.180 then return end
            if env.IsValid(env.g_ContextMenu) then env.g_ContextMenu:Close() end
            env.hook.Call("ContextMenuClosed", self)
        end

        env.hook.Add("OnTextEntryGetFocus", "SpawnMenuKeyboardFocusOn", function(pnl)
            if env.IsValid(env.g_ContextMenu) and env.IsValid(pnl) and pnl:HasParent(env.g_ContextMenu) then
                env.g_ContextMenu:StartKeyFocus(pnl)
            end
        end)
        env.hook.Add("OnTextEntryLoseFocus", "SpawnMenuKeyboardFocusOff", function(pnl)
            if env.IsValid(env.g_ContextMenu) and env.IsValid(pnl) and pnl:HasParent(env.g_ContextMenu) then
                env.g_ContextMenu:EndKeyFocus(pnl)
            end
        end)
        -- the game clears the keyboard focus of a text field when another panel of its window is clicked (vgui/dtextentry.lua:419-439)
        env.hook.Add("VGUIMousePressed", "TextEntryLoseFocus", function(panel)
            local field = r.state.keyboardFocus
            if not field or field == panel or not field.m_bLoseFocusOnClickAway then return end
            local owner = panel
            while env.IsValid(owner) do
                if isEditable(owner) then owner:KillFocus() return end
                owner = owner:GetParent()
            end
        end)

        function env.CreateContextMenu()
            if not env.hook.Run("ContextMenuEnabled") then return end
            if env.IsValid(env.g_ContextMenu) then
                env.g_ContextMenu:Remove()
                env.g_ContextMenu = nil
            end
            local menu = env.vgui.Create("ContextMenu")
            env.g_ContextMenu = menu
            if not env.IsValid(menu) then return end
            menu:SetVisible(false)
            menu.OnMousePressed = function(_, code) env.hook.Run("GUIMousePressed", code, env.gui.ScreenToVector(env.input.GetCursorPos())) end
            menu.OnMouseReleased = function(_, code) env.hook.Run("GUIMouseReleased", code, env.gui.ScreenToVector(env.input.GetCursorPos())) end
            env.hook.Run("ContextMenuCreated", menu)

            local layout = menu:Add("DIconLayout")
            layout:SetBorder(8)
            layout:SetSpaceX(8)
            layout:SetSpaceY(8)
            layout:SetLayoutDir(env.LEFT)
            layout:SetWorldClicker(true)
            layout:SetStretchWidth(true)
            layout:SetStretchHeight(false)
            layout:Dock(env.LEFT)
            menu.DesktopWidgets = layout
            layout.OnMousePressed = function(s, ...) s:GetParent():OnMousePressed(...) end

            for k, wdgt in pairs(env.list.Get("DesktopWindows")) do
                local icon = layout:Add("DButton")
                icon:SetText("")
                icon:SetSize(80, 82)
                icon.WidgetClass = k

                local image = icon:Add("DImage")
                image:SetImage(wdgt.icon)
                image:SetSize(64, 64)
                image:SetMouseInputEnabled(false)
                local label = icon:Add("DLabel")
                label:SetText(wdgt.title)
                label:SetMouseInputEnabled(false)

                icon.DoClick = function()
                    -- Changing parents causes loss of input and I don't have time to figure out why
                    if env.IsValid(icon.Window) and icon.Window:GetParent() ~= env.g_ContextMenu then
                        icon.Window:Remove()
                    end
                    -- wdgt might have changed using autorefresh, so grab it again
                    local newWdgt = env.list.GetEntry("DesktopWindows", k)
                    if newWdgt.onewindow and env.IsValid(icon.Window) then
                        icon.Window:Center()
                        return
                    end
                    icon.Window = env.g_ContextMenu:Add("DFrame")
                    icon.Window:SetSize(newWdgt.width, newWdgt.height)
                    icon.Window:SetTitle(newWdgt.title)
                    icon.Window:Center()
                    newWdgt.init(icon, icon.Window)
                end
            end
        end

        env.CreateContextMenu()
        return env.g_ContextMenu
    end

    -- The icon the game made in the context menu for an entry of "DesktopWindows" (nil if there is none)
    function r:ContextIcon(key)
        local menu = env.g_ContextMenu
        if not (menu and menu.DesktopWidgets) then return nil end
        for _, icon in ipairs(menu.DesktopWidgets:GetChildren()) do
            if icon.WidgetClass == key then return icon end
        end
        return nil
    end

    function r:Panels() return created end
    function r:ClearDrawn() r.drawn = {} end
    -- the size a font was made with (nil for the game's own fonts)
    function r:FontSize(name) local f = r.fonts[name] return f and f.size end
    -- Where each text drawn really lies: { text, x1, y1, x2, y2 } from its point, its alignment and its size.
    function r:TextBoxes()
        local boxes = {}
        for _, d in ipairs(r.drawn) do
            if d[1] == "text" and d[9] then
                local x, y, w, h = d[4], d[5], d[9], d[10]
                local x1 = d[7] == 1 and x - w / 2 or (d[7] == 2 and x - w or x)
                local y1 = d[8] == 1 and y - h / 2 or (d[8] == 4 and y - h or y)
                boxes[#boxes + 1] = { text = d[2], x1 = x1, y1 = y1, x2 = x1 + w, y2 = y1 + h }
            end
        end
        return boxes
    end
    function r:DrawnText()
        local out = {}
        for _, d in ipairs(r.drawn) do if d[1] == "text" then out[#out + 1] = d[2] end end
        return out
    end
end

return Fake
