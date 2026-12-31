-- Loads Makelist against a mocked WoW API and exercises it.
-- The widget mock only knows real widget method names, so a misspelled method fails here.
local ADDON_DIR, ADDON_FILES = ADDON_DIR, ADDON_FILES
local realPrint = print

FAILURES = 0
local printed = {}

local function check(condition, label)
    if condition then
        realPrint("  ok    " .. label)
    else
        FAILURES = FAILURES + 1
        realPrint("  FAIL  " .. label)
    end
end

local function eq(actual, expected, label)
    if actual == expected then
        check(true, label)
    else
        check(false, label .. "  (got " .. tostring(actual) .. ", expected " .. tostring(expected) .. ")")
    end
end

local function section(name)
    realPrint("\n" .. name)
end

print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[i] = tostring((select(i, ...)))
    end
    printed[#printed + 1] = table.concat(parts, " ")
end

local function lastPrinted()
    return printed[#printed] or ""
end

------------------------------------------------------------
-- Widgets
------------------------------------------------------------
local NOOP = {}
for name in ([[
    SetFrameStrata SetClampedToScreen SetMovable SetResizable SetResizeBounds SetDontSavePosition
    EnableMouse EnableMouseWheel RegisterForDrag RegisterForClicks
    StartMoving StopMovingOrSizing StartSizing
    SetAllPoints SetTexCoord
    SetJustifyH SetWordWrap SetTextColor
    SetNormalTexture SetHighlightTexture SetPushedTexture
    SetOwner AddLine AddDoubleLine SetItemByID SetHyperlink
    HighlightText SetFocus
]]):gmatch("%S+") do
    NOOP[name] = true
end

local POINTS = {}
for name in ("TOPLEFT TOP TOPRIGHT LEFT CENTER RIGHT BOTTOMLEFT BOTTOM BOTTOMRIGHT"):gmatch("%S+") do
    POINTS[name] = true
end
local LAYERS = { BACKGROUND = true, BORDER = true, ARTWORK = true, OVERLAY = true, HIGHLIGHT = true }
local FONTS = { GameFontNormal = true, GameFontHighlightSmall = true, GameFontDisableSmall = true }
local FRAME_TYPES = { Frame = true, Button = true, ScrollFrame = true }
local TEMPLATES = { UIPanelButtonTemplate = true }

local Widget = {}
local unknownMembers = {}
local allWidgets = {}
local eventFrames = {}

local WidgetMT = {
    __index = function(_, key)
        if Widget[key] then
            return Widget[key]
        end
        if NOOP[key] then
            return function() end
        end
        unknownMembers[key] = true
        return nil
    end,
}

local function NewWidget(kind, name, parent, template)
    local widget = setmetatable({}, WidgetMT)
    rawset(widget, "_kind", kind)
    rawset(widget, "_shown", true)
    rawset(widget, "_scripts", {})
    rawset(widget, "_points", {})
    rawset(widget, "_w", 0)
    rawset(widget, "_h", 0)
    rawset(widget, "_parent", parent or false)
    rawset(widget, "_scroll", 0)
    rawset(widget, "_text", "")
    rawset(widget, "_template", template or false)
    allWidgets[#allWidgets + 1] = widget
    if name then
        rawset(_G, name, widget)
    end
    return widget
end

local function run(widget, script, ...)
    local fn = widget._scripts[script]
    if fn then
        return fn(widget, ...)
    end
end

local function sized(widget)
    run(widget, "OnSizeChanged", widget._w, widget._h)
end

function Widget:SetSize(w, h)
    assert(type(w) == "number" and type(h) == "number", "SetSize needs two numbers")
    self._w, self._h = w, h
    sized(self)
end
function Widget:SetWidth(w)
    assert(type(w) == "number", "SetWidth needs a number")
    self._w = w
    sized(self)
end
function Widget:SetHeight(h)
    assert(type(h) == "number", "SetHeight needs a number")
    self._h = h
    sized(self)
end
function Widget:GetWidth() return self._w end
function Widget:GetHeight() return self._h end
function Widget:GetSize() return self._w, self._h end

function Widget:Show()
    if not self._shown then
        self._shown = true
        run(self, "OnShow")
    end
end
function Widget:Hide()
    if self._shown then
        self._shown = false
        run(self, "OnHide")
    end
end
function Widget:SetShown(shown)
    if shown then self:Show() else self:Hide() end
end
function Widget:IsShown() return self._shown end

function Widget:SetAlpha(alpha)
    assert(type(alpha) == "number" and alpha >= 0 and alpha <= 1, "SetAlpha needs a number from 0 to 1")
    rawset(self, "_alpha", alpha)
end
function Widget:GetAlpha() return rawget(self, "_alpha") or 1 end
-- the run sets _mouseOver to put the mouse over a widget
function Widget:IsMouseOver() return rawget(self, "_mouseOver") == true end

function Widget:SetColorTexture(r, g, b, a)
    assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "SetColorTexture needs r, g, b")
    assert(a == nil or type(a) == "number", "SetColorTexture: alpha must be a number")
    rawset(self, "_color", { r, g, b, a or 1 })
end
function Widget:SetTexture(texture)
    assert(texture == nil or type(texture) == "string" or type(texture) == "number", "SetTexture needs a path or file ID")
    rawset(self, "_texture", texture)
end

function Widget:SetScript(name, fn)
    assert(type(name) == "string", "SetScript needs a script name")
    assert(fn == nil or type(fn) == "function", "SetScript " .. name .. " needs a function")
    self._scripts[name] = fn
end
function Widget:GetScript(name) return self._scripts[name] end

function Widget:SetPoint(point, relativeTo, relativePoint, x, y)
    assert(POINTS[point], "bad anchor point " .. tostring(point))
    assert(type(relativeTo) == "table", "SetPoint: relativeTo must be a widget")
    assert(POINTS[relativePoint], "bad relative point " .. tostring(relativePoint))
    assert(type(x) == "number" and type(y) == "number", "SetPoint: offsets must be numbers")
    self._points[#self._points + 1] = { point, relativeTo, relativePoint, x, y }
end
function Widget:ClearAllPoints() self._points = {} end
function Widget:GetPoint(index)
    local p = self._points[index or 1]
    if p then
        return p[1], p[2], p[3], p[4], p[5]
    end
end

function Widget:SetText(text, ...)
    assert(type(text) == "string", "SetText needs a string, got " .. type(text))
    self._text = text
end
function Widget:GetText() return self._text end
function Widget:GetParent() return self._parent or nil end

function Widget:CreateTexture(name, layer)
    assert(LAYERS[layer], "bad draw layer " .. tostring(layer))
    return NewWidget("Texture", name, self)
end
function Widget:CreateFontString(name, layer, font)
    assert(LAYERS[layer], "bad draw layer " .. tostring(layer))
    assert(FONTS[font], "unknown font " .. tostring(font))
    return NewWidget("FontString", name, self)
end

function Widget:SetVerticalScroll(offset)
    assert(type(offset) == "number", "SetVerticalScroll needs a number")
    self._scroll = offset
end
function Widget:GetVerticalScroll() return self._scroll end
function Widget:SetScrollChild(child) self._child = child end

function Widget:RegisterEvent(event)
    eventFrames[event] = eventFrames[event] or {}
    eventFrames[event][self] = true
    return true
end
function Widget:RegisterUnitEvent(event, unit)
    assert(type(unit) == "string")
    return self:RegisterEvent(event)
end

function CreateFrame(kind, name, parent, template)
    assert(FRAME_TYPES[kind], "unknown frame type " .. tostring(kind))
    assert(template == nil or TEMPLATES[template], "unknown template " .. tostring(template))
    return NewWidget(kind, name, parent, template)
end

local function Fire(event, ...)
    for frame in pairs(eventFrames[event] or {}) do
        run(frame, "OnEvent", event, ...)
    end
end

------------------------------------------------------------
-- Timers
------------------------------------------------------------
local timers = {}
C_Timer = {
    After = function(delay, fn)
        assert(type(delay) == "number" and type(fn) == "function", "C_Timer.After(seconds, function)")
        timers[#timers + 1] = fn
    end,
}

local function RunTimers()
    while #timers > 0 do
        local due = timers
        timers = {}
        for _, fn in ipairs(due) do
            fn()
        end
    end
end

------------------------------------------------------------
-- Game data
------------------------------------------------------------
local ITEMS = {
    [2840] = "Copper Bar",
    [3576] = "Tin Bar",
    [2841] = "Bronze Bar",
    [4234] = "Heavy Leather",
    [2321] = "Fine Thread",
    [2770] = "Copper Ore",
    [2771] = "Tin Ore",
    -- 2880 Weak Flux is added later, to act as an item the client hasn't loaded yet
}

C_Item = {
    GetItemInfo = function(itemID)
        local name = ITEMS[itemID]
        if name then
            return name, "|cffffffff|Hitem:" .. itemID .. "|h[" .. name .. "]|h|r"
        end
    end,
    GetItemIconByID = function(itemID) return 130000 + itemID end,
    GetItemInfoInstant = function(itemID) return itemID, "Trade Goods", "Metal", "", 130000 + itemID, 7, 7 end,
}

Enum = { CraftingReagentType = { Modifying = 0, Basic = 1, Finishing = 2, Automatic = 3 } }

local function slot(itemID, quantity)
    return { reagentType = 1, required = true, quantityRequired = quantity, reagents = { { itemID = itemID } } }
end

local RECIPES = {
    [1001] = {
        name = "Smelt Bronze", icon = 11, outputItemID = 2841, quantityMin = 2, quantityMax = 2,
        reagentSlotSchematics = {
            slot(2840, 1),
            slot(3576, 1),
            -- an optional slot: must be ignored
            { reagentType = 0, required = false, quantityRequired = 1, reagents = { { itemID = 9999 } } },
        },
    },
    [1002] = {
        name = "Bronze Framework", icon = 12, outputItemID = 4382, quantityMin = 1, quantityMax = 1,
        reagentSlotSchematics = { slot(2841, 2), slot(2880, 1), slot(4234, 1) },
    },
    [1003] = {
        name = "Heavy Armor Kit", icon = 13, outputItemID = 4265, quantityMin = 1, quantityMax = 1,
        reagentSlotSchematics = { slot(4234, 5), slot(2321, 1) },
    },
    [1004] = {
        name = "Smelt Copper", icon = 14, outputItemID = 2840, quantityMin = 1, quantityMax = 1,
        reagentSlotSchematics = { slot(2770, 1) },
    },
    [1005] = {
        name = "Smelt Tin", icon = 15, outputItemID = 3576, quantityMin = 1, quantityMax = 1,
        reagentSlotSchematics = { slot(2771, 1) },
    },
}

-- What the open profession window lists; empty while no profession is open (or it is still loading).
local professionRecipes = {}
local UNLEARNED = { [1005] = true }
local professionLinked = false

local openedRecipe
C_TradeSkillUI = {
    GetAllRecipeIDs = function() return professionRecipes end,
    IsTradeSkillLinked = function() return professionLinked end,
    IsTradeSkillGuild = function() return false end,
    GetRecipeSchematic = function(recipeID, isRecraft)
        assert(isRecraft == false, "GetRecipeSchematic needs isRecraft")
        return RECIPES[recipeID] or { recipeID = recipeID, reagentSlotSchematics = {} }
    end,
    GetRecipeInfo = function(recipeID)
        if RECIPES[recipeID] then
            return { recipeID = recipeID, name = RECIPES[recipeID].name, icon = RECIPES[recipeID].icon,
                learned = not UNLEARNED[recipeID] }
        end
    end,
    OpenRecipe = function(recipeID) openedRecipe = recipeID end,
    GetRecipeLink = function(recipeID)
        return "|cffffd000|Henchant:" .. recipeID .. "|h[" .. RECIPES[recipeID].name .. "]|h|r"
    end,
}
C_Spell = {
    GetSpellName = function() return nil end,
    GetSpellTexture = function() return nil end,
}

------------------------------------------------------------
-- Syndicator
------------------------------------------------------------
local function character(name, realm, class, bags, bank, mail, auctions)
    return {
        character = name, realmNormalized = realm, className = class, race = "Human", sex = 2,
        bags = bags, bank = bank, mail = mail, equipped = 0, void = 0, auctions = auctions or 0,
    }
end

local INVENTORY = {
    [2840] = { characters = { character("Me", "Realm", "WARRIOR", 10, 0, 0) }, guilds = {}, warband = { 0 } },
    [3576] = {
        characters = { character("Me", "Realm", "WARRIOR", 0, 3, 0), character("Bankalt", "Realm", "MAGE", 4, 0, 2) },
        guilds = {}, warband = { 0 },
    },
    [2841] = { characters = { character("Me", "Realm", "WARRIOR", 1, 0, 0) }, guilds = {}, warband = { 0 } },
    [4234] = {
        characters = { character("Bankalt", "Realm", "MAGE", 0, 20, 0), character("Far", "Other", "PRIEST", 0, 0, 0) },
        guilds = { { guild = "Crafters", realmNormalized = "Realm", bank = 15 } },
        warband = { 0 },
    },
    [2321] = {
        characters = { character("Me", "Realm", "WARRIOR", 2, 0, 0), character("Bankalt", "Realm", "MAGE", 0, 0, 0, 5) },
        guilds = {}, warband = { 0 },
    },
}

-- What Syndicator keeps about each character and guild, under its "Name-Realm".
local function details(name, realm, class, faction, shown)
    return { details = { character = name, realmNormalized = realm, className = class, faction = faction,
        show = { inventory = shown ~= false } } }
end

local CHARACTERS = {
    ["Me-Realm"] = details("Me", "Realm", "WARRIOR", "Alliance"),
    ["Bankalt-Realm"] = details("Bankalt", "Realm", "MAGE", "Alliance"),
    ["Far-Other"] = details("Far", "Other", "PRIEST", "Horde"),
    ["Farmer-Realm"] = details("Farmer", "Realm", "HUNTER", "Alliance"),
    ["Shy-Realm"] = details("Shy", "Realm", "ROGUE", "Alliance", false), -- hidden in Syndicator
}
local GUILDS = {
    ["Crafters-Realm"] = { details = { guild = "Crafters", realm = "Realm", faction = "Alliance" } },
}
local currentCharacter = "Me-Realm" -- the one being played

local syndicatorReady = true
local syndicatorCallbacks = {}
local lastInventoryFlags
Syndicator = {
    API = {
        IsReady = function() return syndicatorReady end,
        GetCurrentCharacter = function() return currentCharacter end,
        GetAllCharacters = function()
            local keys = {}
            for key in pairs(CHARACTERS) do
                keys[#keys + 1] = key
            end
            return keys
        end,
        GetByCharacterFullName = function(key) return CHARACTERS[key] end,
        GetByGuildFullName = function(key)
            if GUILDS[key] then
                return GUILDS[key], key
            end
        end,
        GetInventoryInfoByItemID = function(itemID, sameRealm, sameFaction)
            assert(type(itemID) == "number", "GetInventoryInfoByItemID needs an item ID")
            lastInventoryFlags = { sameRealm, sameFaction }
            if not syndicatorReady then
                return nil
            end
            return INVENTORY[itemID] or { characters = {}, guilds = {}, warband = { 0 } }
        end,
    },
    CallbackRegistry = {
        RegisterCallback = function(self, event, fn, owner)
            assert(type(event) == "string" and type(fn) == "function" and owner ~= nil)
            syndicatorCallbacks[event] = function(...) fn(owner, ...) end
        end,
    },
}

------------------------------------------------------------
-- Everything else the addon touches
------------------------------------------------------------
UIParent = NewWidget("Frame", "UIParent")
GameTooltip = NewWidget("GameTooltip", "GameTooltip")
BackdropTemplateMixin = {}
RAID_CLASS_COLORS = {
    WARRIOR = { colorStr = "ffc79c6e" },
    MAGE = { colorStr = "ff69ccf0" },
    PRIEST = { colorStr = "ffffffff" },
}
ACCEPT, CANCEL, YES, NO = "Accept", "Cancel", "Yes", "No"
SlashCmdList = {}
StaticPopupDialogs = {}
MenuResponse = { Refresh = 2 }

local shownPopup, hiddenPopup
function StaticPopup_Show(key, arg1)
    assert(StaticPopupDialogs[key], "unknown popup " .. tostring(key))
    shownPopup = { key = key, arg1 = arg1 }
end
function StaticPopup_Hide(key) hiddenPopup = key end

function UnitName() return "Me" end
function GetNormalizedRealmName() return "Realm" end

local keys = { alt = false, ctrl = false, shift = false }
function IsAltKeyDown() return keys.alt end
function IsControlKeyDown() return keys.ctrl end
function IsShiftKeyDown() return keys.shift end

local mouseFocus
function GetMouseFoci() return { mouseFocus } end
function issecretvalue() return false end

local insertedLink
ChatFrameUtil = { InsertLink = function(link) insertedLink = link return true end }

local registryCallbacks = {}
EventRegistry = {
    RegisterCallback = function(self, event, fn, owner)
        assert(type(event) == "string" and type(fn) == "function" and owner ~= nil)
        registryCallbacks[event] = function(...) fn(owner, ...) end
    end,
}

-- Menus: records what the addon builds, and refuses method names the real menu API lacks.
local MENU_METHODS = { CreateTitle = "title", CreateButton = "button", CreateCheckbox = "checkbox",
    CreateRadio = "radio", CreateDivider = "divider" }
local function NewMenu()
    local menu = { items = {} }
    return setmetatable(menu, {
        __index = function(_, key)
            local kind = MENU_METHODS[key]
            assert(kind, "unknown menu method " .. tostring(key))
            return function(self, text, a, b)
                local item = NewMenu()
                item.kind, item.text = kind, text
                if kind == "button" then
                    item.onClick = a
                else
                    item.isSelected, item.onClick = a, b
                end
                self.items[#self.items + 1] = item
                return item
            end
        end,
    })
end

local lastMenu
MenuUtil = {
    CreateContextMenu = function(owner, generator)
        assert(type(owner) == "table" and type(generator) == "function")
        lastMenu = NewMenu()
        generator(owner, lastMenu)
        return lastMenu
    end,
}

local function menuItem(menu, text)
    for _, item in ipairs(menu.items) do
        local label = rawget(item, "text")
        if label and label:find(text, 1, true) then
            return item
        end
    end
    error("no menu item containing '" .. text .. "'")
end

------------------------------------------------------------
-- Globals the addon reads that this file doesn't define
------------------------------------------------------------
local undefinedGlobals = {}
setmetatable(_G, {
    __index = function(_, key)
        undefinedGlobals[key] = true
        return nil
    end,
})

------------------------------------------------------------
-- Loading the addon, the way the game does
------------------------------------------------------------
local ns

local function LoadAddon()
    ns = {}
    for _, file in ipairs(ADDON_FILES) do
        local chunk, err = loadfile(ADDON_DIR .. "/" .. file)
        assert(chunk, err)
        chunk("Makelist", ns)
    end
    Fire("ADDON_LOADED", "Makelist")
    Fire("PLAYER_LOGIN")
    RunTimers()
end

-- The frame the rows live in: the scroll child of the current window's ScrollFrame.
local function ScrollChild()
    for _, widget in ipairs(allWidgets) do
        if widget._kind == "ScrollFrame" and widget._parent == MakelistFrame then
            return rawget(widget, "_child"), widget
        end
    end
end

-- Rows currently shown in the window, top to bottom.
local function Rows()
    local rows = {}
    local scrollChild = ScrollChild()
    for _, widget in ipairs(allWidgets) do
        if rawget(widget, "data") and widget._shown and widget._parent == scrollChild then
            rows[#rows + 1] = widget
        end
    end
    table.sort(rows, function(a, b) return a._points[1][5] > b._points[1][5] end)
    return rows
end

local function RowTexts()
    local texts = {}
    for _, row in ipairs(Rows()) do
        local data = rawget(row, "data")
        local text = ("  "):rep(data.depth or 0) .. data.kind .. ": " .. rawget(row, "text"):GetText()
        if data.kind == "header" or data.kind == "material" then
            text = text .. " [" .. rawget(row, "right"):GetText() .. "]"
        elseif data.kind == "recipe" then
            text = text .. " [x" .. rawget(row, "count"):GetText() .. "]"
        end
        texts[#texts + 1] = (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    return texts
end

local function FindRow(kind, text)
    for _, row in ipairs(Rows()) do
        local data = rawget(row, "data")
        local shown = rawget(row, "text"):GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if data.kind == kind and shown:find(text, 1, true) then
            return row
        end
    end
    error("no " .. kind .. " row containing '" .. text .. "'")
end

local function HasRow(kind, text)
    return (pcall(FindRow, kind, text))
end

local function material(model, itemID)
    for _, m in ipairs(model.materials) do
        if m.key == itemID then
            return m
        end
    end
    error("no material " .. itemID)
end

local function plain(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

------------------------------------------------------------
-- The run
------------------------------------------------------------
local function Main()
    section("Loading")
    LoadAddon()
    local frame = MakelistFrame
    local scrollChild, scroll = ScrollChild()
    check(type(MakelistDB) == "table" and #MakelistDB.lists == 1, "saved data created with one list")
    check(frame ~= nil and frame:IsShown(), "window created and shown")
    check(scrollChild ~= nil, "scroll child attached")
    check(type(SlashCmdList.MAKELIST) == "function" and SLASH_MAKELIST1 == "/makelist", "slash command registered")
    check(rawget(frame, "empty"):IsShown(), "empty list shows the hint")
    check(rawget(frame, "empty"):GetText():find("Alt-click", 1, true) ~= nil, "hint names the Alt-click")
    check(rawget(frame, "empty"):GetText():find("/mk add", 1, true) ~= nil, "and the /mk add command")
    check(rawget(frame, "empty"):GetText():find("Add to Makelist", 1, true) == nil, "but no button, which is off")

    section("Panel look")
    eq(rawget(frame, "_template"), false, "the tracker is a bare frame: no border or window template")
    eq(rawget(rawget(frame, "background"), "_color")[4], 0.45, "with a see-through background by default")
    local closeButton, optionsButton
    for _, widget in ipairs(allWidgets) do
        if widget._kind == "Button" and widget._parent == frame then
            if widget._w == 14 then
                optionsButton = widget
            elseif widget._w == 16 and rawget(widget, "label") then
                closeButton = widget
            end
        end
    end
    check(closeButton ~= nil and optionsButton ~= nil, "it has a hide button and an options button")
    local panelGrip = rawget(frame, "grip")
    eq(closeButton:GetAlpha(), 0, "hide button invisible while the mouse is elsewhere")
    eq(optionsButton:GetAlpha(), 0, "options button too")
    eq(panelGrip:GetAlpha(), 0, "and the resize corner")
    rawset(frame, "_mouseOver", true)
    run(frame, "OnUpdate", 0.01)
    eq(closeButton:GetAlpha(), 0, "the mouse is only looked at every so often")
    run(frame, "OnUpdate", 0.2)
    eq(closeButton:GetAlpha(), 1, "mouse over the panel: hide button appears")
    eq(optionsButton:GetAlpha(), 1, "options button appears")
    eq(panelGrip:GetAlpha(), 1, "resize corner appears")
    rawset(frame, "_mouseOver", false)
    run(frame, "OnUpdate", 0.2)
    eq(closeButton:GetAlpha(), 0, "and they go again when the mouse leaves")
    run(closeButton, "OnEnter") run(closeButton, "OnLeave")
    run(closeButton, "OnClick")
    check(not frame:IsShown() and ns.db.window.shown == false, "the hide button hides the panel")
    SlashCmdList.MAKELIST("show")
    check(frame:IsShown(), "/mk show brings it back")
    ns.db.settings.background = "nonsense"
    ns.Refresh()
    eq(rawget(rawget(frame, "background"), "_color")[4], 0.45, "an unknown background setting falls back to medium")
    ns.db.settings.background = "medium"
    for _, event in ipairs({ "Ready", "BagCacheUpdate", "MailCacheUpdate", "GuildCacheUpdate" }) do
        check(syndicatorCallbacks[event] ~= nil, "listening to Syndicator " .. event)
    end

    section("Adding recipes")
    ns.AddRecipe(1001, 3)
    ns.AddRecipe(1002, 2)
    SlashCmdList.MAKELIST("add |cffffd000|Henchant:1003|h[Heavy Armor Kit]|h|r 2")
    local list = ns.ActiveList()
    eq(#list.recipes, 3, "three recipes on the list")
    eq(list.recipes[1].name, "Smelt Bronze", "recipe name read")
    eq(#list.recipes[1].reagents, 2, "optional reagent slot ignored")
    eq(list.recipes[1].perCraft, 2, "output per craft read")
    eq(list.recipes[3].count, 2, "amount parsed from /mk add <link> 2")
    eq(list.recipes[1].addedBy, "Me", "remembers who added it")
    ns.AddRecipe(1001, 1)
    eq(list.recipes[1].count, 4, "adding again raises the amount")
    ns.ChangeCount(1001, -1)
    eq(list.recipes[1].count, 3, "amount lowered")
    SlashCmdList.MAKELIST("add 99999")
    eq(#list.recipes, 3, "unknown recipe ID rejected")
    check(lastPrinted():find("isn't a recipe", 1, true) ~= nil, "and says so: " .. lastPrinted())
    SlashCmdList.MAKELIST("add")
    check(lastPrinted():find("Usage", 1, true) ~= nil, "/mk add without a recipe prints usage")
    SlashCmdList.MAKELIST("add 1003 3")
    eq(list.recipes[3].count, 5, "/mk add <id> <amount>")
    ns.ChangeCount(1003, -3)

    section("Materials")
    -- list: Smelt Bronze x3 (makes 6 Bronze Bar), Bronze Framework x2, Heavy Armor Kit x2
    local model = ns.BuildModel()
    eq(model.totalCrafts, 7, "total crafts")
    eq(#model.materials, 6, "six different materials")
    local copper, tin, bronze = material(model, 2840), material(model, 3576), material(model, 2841)
    local flux, leather, thread = material(model, 2880), material(model, 4234), material(model, 2321)
    eq(copper.need, 3, "copper needed") eq(copper.status, "ready", "copper is in bags")
    eq(tin.need, 3, "tin needed") eq(tin.owned, 9, "tin owned counts bank and alt") eq(tin.status, "fetch", "tin must be fetched")
    eq(bronze.need, 4, "bronze needed") eq(bronze.planned, 6, "bronze made by the list")
    eq(bronze.status, "craft", "bronze is covered by crafts") eq(bronze.missing, 0, "no bronze to buy")
    eq(flux.need, 2, "flux needed") eq(flux.status, "missing", "flux must be bought") eq(flux.missing, 2, "flux missing")
    eq(flux.name, "Item 2880", "unloaded item gets a placeholder name")
    eq(leather.need, 12, "leather needed") eq(leather.owned, 20, "leather on alt counts, guild bank doesn't")
    eq(leather.status, "fetch", "leather must be fetched")
    eq(thread.need, 2, "thread needed") eq(thread.status, "ready", "thread is in bags")
    eq(thread.loc.auctions, 5, "auctions tracked")
    eq(model.counts.missing, 1, "1 missing") eq(model.counts.fetch, 2, "2 to fetch")
    eq(model.counts.craft, 1, "1 crafted") eq(model.counts.ready, 2, "2 ready")
    eq(model.materials[1].key, 2880, "missing materials sort first")
    eq(model.recipes[1].canMake, 0, "can't smelt: tin is in the bank")
    eq(model.recipes[3].canMake, 0, "can't make kits: leather is on an alt")
    eq(lastInventoryFlags[1], false, "asks Syndicator for every realm by default")

    section("Window contents")
    ns.Refresh()
    local texts = RowTexts()
    for _, text in ipairs(texts) do
        realPrint("        " .. text)
    end
    eq(texts[1], "header: - Recipes [7 to craft]", "recipes header")
    eq(texts[2], "recipe: Smelt Bronze [x3]", "first recipe row")
    check(HasRow("header", "To buy or collect"), "missing section shown")
    check(HasRow("location", "Still need 2"), "says how many are still needed")
    check(HasRow("location", "You: 3 in bank"), "shows this character's bank")
    check(HasRow("location", "Bankalt: 4 in bags, 2 in mail"), "shows the alt's bags and mail")
    check(HasRow("location", "Guild bank <Crafters>: 15 (not counted)"), "shows the guild bank as not counted")
    check(HasRow("location", "6 made by recipes on this list"), "shows planned crafts")
    check(not HasRow("location", "Far"), "alts without the item are left out")
    eq(plain(rawget(frame, "footer"):GetText()), "1 to get   2 to fetch   1 to craft   2 ready", "footer totals")
    eq(rawget(rawget(frame, "listButton"), "text"):GetText(), "My list", "list name on the picker")
    check(not rawget(frame, "empty"):IsShown(), "hint hidden once there are recipes")
    eq(scrollChild:GetHeight() > 0, true, "scroll child has a height")

    section("Settings change the result")
    ns.db.settings.countAlts = false
    model = ns.BuildModel()
    eq(material(model, 4234).status, "missing", "without alts, leather is missing")
    eq(material(model, 4234).missing, 12, "all 12 of it")
    eq(material(model, 3576).status, "fetch", "tin is still in my own bank")
    ns.db.settings.countGuild = true
    model = ns.BuildModel()
    eq(material(model, 4234).owned, 15, "guild bank now counts")
    eq(material(model, 4234).status, "fetch", "so leather can be fetched")
    ns.Refresh()
    check(HasRow("location", "Bankalt: 20 in bank (not counted)"), "alt shown as not counted")
    check(HasRow("location", "Guild bank <Crafters>: 15"), "guild bank shown")
    ns.db.settings.countAlts, ns.db.settings.countGuild = true, false
    ns.db.settings.thisRealmOnly, ns.db.settings.sameFactionOnly = true, true
    ns.BuildModel()
    check(lastInventoryFlags[1] == true and lastInventoryFlags[2] == true, "realm and faction limits reach Syndicator")
    ns.db.settings.thisRealmOnly, ns.db.settings.sameFactionOnly = false, false
    ns.db.settings.showLocations = false
    ns.Refresh()
    check(not HasRow("location", "Still need"), "locations can be hidden")
    ns.db.settings.showLocations = true
    ns.db.settings.hideReady = true
    ns.Refresh()
    check(not HasRow("header", "Ready in your bags"), "ready materials can be hidden")
    ns.db.settings.hideReady = false
    ns.Refresh()

    section("A list attached to a character")
    -- the same list, first for whoever is played, then always as Bankalt sees it:
    -- Bankalt has 4 Tin Bar in bags and 2 in the mail, and 20 Heavy Leather in the bank
    local function header()
        return plain(rawget(rawget(frame, "listButton"), "text"):GetText())
    end
    model = ns.BuildModel()
    eq(ns.ActiveList().character, nil, "a list starts attached to no one")
    eq(model.character, "Me-Realm", "so it is worked out for the character being played")
    eq(model.away, false, "who is not away")
    ns.AttachList(ns.db.active, "Bankalt-Realm")
    model = ns.BuildModel()
    eq(model.character, "Bankalt-Realm", "attached: it is worked out for that character")
    eq(model.away, true, "who isn't the one being played")
    copper, tin, bronze = material(model, 2840), material(model, 3576), material(model, 2841)
    leather, thread = material(model, 4234), material(model, 2321)
    eq(tin.loc.bags, 4, "that character's bags are the ones that count as here")
    eq(tin.status, "ready", "tin is ready: enough of it is in Bankalt's bags")
    eq(copper.loc.bags, 0, "the copper in my bags isn't in Bankalt's")
    eq(copper.status, "fetch", "so copper is something to fetch")
    eq(copper.loc.alts[1].label, "Me", "from the character being played, listed like any other")
    eq(leather.loc.bank, 20, "the leather is in Bankalt's own bank")
    eq(leather.status, "fetch", "so it is to be fetched, from there")
    eq(thread.status, "fetch", "thread, on me, is to be fetched too")
    eq(bronze.status, "craft", "bronze is still covered by the list's crafts")
    eq(model.counts.ready, 1, "1 ready") eq(model.counts.fetch, 3, "3 to fetch")

    ns.Refresh()
    texts = RowTexts()
    for _, text in ipairs(texts) do
        realPrint("        " .. text)
    end
    eq(header(), "My list for Bankalt", "the header says who the list is for")
    check(HasRow("header", "Ready in Bankalt's bags"), "the ready section is named after that character")
    check(HasRow("location", "Bankalt: 20 in bank"), "its own bank goes under its name")
    check(HasRow("location", "Me: 10 in bags"), "and what I carry under mine")
    check(not HasRow("location", "You:"), "nothing is called \"You\"")
    eq(plain(rawget(frame, "footer"):GetText()), "1 to get   3 to fetch   1 to craft   1 ready",
        "footer counts from that character's side")

    local tooltipLines = {}
    rawset(GameTooltip, "AddLine", function(_, text) tooltipLines[#tooltipLines + 1] = text end)
    run(FindRow("recipe", "Smelt Bronze"), "OnEnter")
    check(table.concat(tooltipLines, "\n"):find("Possible from Bankalt's bags now: 0", 1, true) ~= nil,
        "a recipe's tooltip counts from that character's bags")
    tooltipLines = {}
    run(rawget(frame, "listButton"), "OnEnter")
    check(table.concat(tooltipLines, "\n"):find("Attached to Bankalt", 1, true) ~= nil,
        "the header's tooltip says the list is attached")
    rawset(GameTooltip, "AddLine", nil)
    for _, shown in ipairs(Rows()) do
        run(shown, "OnEnter") run(shown, "OnLeave")
    end
    check(true, "every row of an attached list shows a tooltip without error")

    -- logging in on the attached character shows the same list, in the second person
    currentCharacter = "Bankalt-Realm"
    local asBankalt = ns.BuildModel()
    eq(asBankalt.away, false, "playing the attached character: it is no longer away")
    eq(material(asBankalt, 3576).status, "ready", "and the list reads the same: tin ready")
    eq(material(asBankalt, 2840).status, "fetch", "copper to fetch")
    eq(material(asBankalt, 4234).status, "fetch", "leather to fetch")
    ns.Refresh()
    eq(header(), "My list for Bankalt", "the header still names the character")
    check(HasRow("location", "You: 20 in bank"), "whose things are \"You\" again")
    check(HasRow("header", "Ready in your bags"), "in \"your bags\"")
    ns.AttachList(ns.db.active, nil)
    eq(ns.BuildModel().character, "Bankalt-Realm", "a list attached to no one follows whoever is played")
    currentCharacter = "Me-Realm"

    -- the realm and faction limits are applied from the attached character's side
    ns.AttachList(ns.db.active, "Bankalt-Realm")
    ns.db.settings.thisRealmOnly, ns.db.settings.sameFactionOnly = true, true
    ns.BuildModel()
    check(lastInventoryFlags[1] == true and lastInventoryFlags[2] == true,
        "a character of my realm and faction: Syndicator applies the limits")
    ns.AttachList(ns.db.active, "Far-Other")
    ns.db.settings.countGuild = true
    INVENTORY[4234].characters[2] = character("Far", "Other", "PRIEST", 3, 0, 0)
    leather = material(ns.BuildModel(), 4234)
    check(lastInventoryFlags[1] == false and lastInventoryFlags[2] == false,
        "a character of another realm and faction: everything is asked for")
    eq(leather.loc.bags, 3, "the attached character's own items always count")
    eq(leather.loc.altsTotal, 0, "characters of my realm and faction are left out, seen from there")
    eq(leather.loc.guildTotal, 0, "and so is their guild bank")
    eq(leather.owned, 3, "leaving only what that character has")
    ns.db.settings.thisRealmOnly = false
    leather = material(ns.BuildModel(), 4234)
    eq(leather.loc.altsTotal + leather.loc.guildTotal, 0, "the faction limit alone leaves them out too")
    ns.db.settings.thisRealmOnly, ns.db.settings.sameFactionOnly = true, false
    leather = material(ns.BuildModel(), 4234)
    eq(leather.loc.altsTotal + leather.loc.guildTotal, 0, "and so does the realm limit alone")
    ns.db.settings.thisRealmOnly = false
    leather = material(ns.BuildModel(), 4234)
    eq(leather.loc.altsTotal, 20, "without limits, the other realm's characters count")
    eq(leather.loc.alts[1].label, "Bankalt-Realm", "named with their realm, which isn't the attached character's")
    eq(leather.loc.guildTotal, 15, "and so does its guild bank")
    ns.db.settings.countGuild = false
    INVENTORY[4234].characters[2] = character("Far", "Other", "PRIEST", 0, 0, 0)

    ns.AttachList(ns.db.active, "Gone-Realm")
    eq(material(ns.BuildModel(), 2840).loc.bags, 0, "attached to a character Syndicator has nothing for: its bags are empty")
    ns.Refresh()
    eq(header(), "My list for Gone", "and the panel still names it")
    run(rawget(frame, "listButton"), "OnClick")
    local attach = menuItem(lastMenu, "Attach this list to")
    eq(#attach.items, 6, "the menu then offers that character too, so the choice shows")
    eq(attach.items[6].isSelected(), true, "selected")

    SlashCmdList.MAKELIST("detach")
    eq(ns.ActiveList().character, nil, "/mk detach")
    SlashCmdList.MAKELIST("attach")
    eq(ns.ActiveList().character, "Me-Realm", "/mk attach: the character being played")
    SlashCmdList.MAKELIST("attach bank")
    eq(ns.ActiveList().character, "Bankalt-Realm", "/mk attach <start of a name>")
    check(lastPrinted():find("attached to Bankalt:", 1, true) ~= nil, "and says so: " .. lastPrinted())
    SlashCmdList.MAKELIST("attach FAR")
    eq(ns.ActiveList().character, "Far-Other", "a whole name wins over a longer one starting the same way")
    check(lastPrinted():find("attached to Far-Other:", 1, true) ~= nil, "a character of another realm is named with it")
    SlashCmdList.MAKELIST("attach fa")
    eq(ns.ActiveList().character, "Far-Other", "a start that fits several characters changes nothing")
    check(lastPrinted():find("Several characters match", 1, true) ~= nil, "and says so: " .. lastPrinted())
    SlashCmdList.MAKELIST("attach bankalt-realm")
    eq(ns.ActiveList().character, "Bankalt-Realm", "/mk attach <Name-Realm>")
    SlashCmdList.MAKELIST("attach nobody")
    check(lastPrinted():find("No character matches \"nobody\"", 1, true) ~= nil, "an unknown name is refused")
    SlashCmdList.MAKELIST("attach shy")
    eq(ns.ActiveList().character, "Bankalt-Realm", "and so is a character hidden in Syndicator")
    SlashCmdList.MAKELIST("lists")
    check(lastPrinted():find("1. My list (3 recipes, for Bankalt) - current", 1, true) ~= nil, "/mk lists: " .. lastPrinted())
    SlashCmdList.MAKELIST("help")
    check(table.concat(printed, "\n", #printed - 12):find("/mk attach [character]", 1, true) ~= nil,
        "/mk help mentions attaching")

    run(rawget(frame, "listButton"), "OnClick")
    eq(menuItem(lastMenu, "My list").text, "My list (3) - Bankalt", "the menu's list entry names the character")
    attach = menuItem(lastMenu, "Attach this list to")
    eq(#attach.items, 5, "the menu offers whoever is played and the four characters Syndicator shows")
    eq(attach.items[1].text, "Whoever I am playing", "first the choice to follow whoever is played")
    eq(plain(attach.items[2].text), "Bankalt", "then the characters by name")
    eq(attach.items[2].isSelected(), true, "the attached one selected")
    eq(plain(attach.items[3].text), "Far-Other", "one of another realm with its realm")
    eq(plain(attach.items[5].text), "Me", "the character being played among them")
    attach.items[5].onClick()
    eq(ns.ActiveList().character, "Me-Realm", "picking a character attaches the list")
    eq(header(), "My list for Me", "and the panel shows it at once")
    attach.items[1].onClick()
    eq(ns.ActiveList().character, nil, "and \"Whoever I am playing\" detaches it")
    eq(attach.items[1].isSelected(), true, "which then shows as the choice")
    eq(header(), "My list", "the header is just the list's name again")

    section("Rows: clicks and tooltips")
    for _, row in ipairs(Rows()) do
        run(row, "OnEnter")
        run(row, "OnLeave")
    end
    check(true, "every row shows a tooltip without error")
    local row = FindRow("recipe", "Smelt Bronze")
    run(rawget(row, "plus"), "OnEnter") run(rawget(row, "plus"), "OnLeave")
    run(rawget(row, "plus"), "OnClick")
    eq(list.recipes[1].count, 4, "+ adds one")
    keys.shift = true
    run(rawget(FindRow("recipe", "Smelt Bronze"), "plus"), "OnClick")
    eq(list.recipes[1].count, 9, "Shift + adds five")
    run(rawget(FindRow("recipe", "Smelt Bronze"), "minus"), "OnClick")
    eq(list.recipes[1].count, 4, "Shift - removes five")
    keys.shift = false
    run(rawget(FindRow("recipe", "Smelt Bronze"), "minus"), "OnClick")
    eq(list.recipes[1].count, 3, "- removes one")
    run(FindRow("recipe", "Bronze Framework"), "OnClick")
    eq(openedRecipe, 1002, "clicking a recipe opens it in the profession window")
    keys.shift = true
    run(FindRow("recipe", "Bronze Framework"), "OnClick")
    check(insertedLink and insertedLink:find("enchant:1002", 1, true) ~= nil, "Shift-click links the recipe")
    run(FindRow("material", "Tin Bar"), "OnClick")
    check(insertedLink and insertedLink:find("item:3576", 1, true) ~= nil, "Shift-click links the material")
    keys.shift = false

    local before = #Rows()
    run(FindRow("header", "Recipes"), "OnClick")
    eq(#Rows(), before - 3, "folding the recipes hides their rows")
    check(HasRow("header", "+ Recipes"), "folded header shows +")
    run(FindRow("header", "Recipes"), "OnClick")
    eq(#Rows(), before, "unfolding brings them back")
    run(FindRow("header", "To buy or collect"), "OnClick")
    check(not HasRow("material", "Item 2880"), "folding a material section hides it")
    run(FindRow("header", "To buy or collect"), "OnClick")

    section("Item names arriving late")
    ITEMS[2880] = "Weak Flux"
    Fire("GET_ITEM_INFO_RECEIVED", 2880, true)
    RunTimers()
    check(HasRow("material", "Weak Flux"), "row renamed once the item loads")

    section("Inventory changes")
    INVENTORY[2880] = { characters = { character("Me", "Realm", "WARRIOR", 2, 0, 0) }, guilds = {}, warband = { 3 } }
    syndicatorCallbacks.BagCacheUpdate("Me-Realm", {})
    syndicatorCallbacks.BagCacheUpdate("Me-Realm", {})
    eq(#timers, 1, "a burst of updates queues one refresh")
    RunTimers()
    model = ns.BuildModel()
    eq(material(model, 2880).status, "ready", "bought flux shows as ready")
    eq(material(model, 2880).loc.warband, 3, "warband bank read")
    check(not HasRow("header", "To buy or collect"), "nothing left to buy")
    syndicatorReady = false
    ns.Refresh()
    eq(plain(rawget(frame, "footer"):GetText()), "Waiting for Syndicator...", "says when Syndicator isn't ready")
    syndicatorReady = true
    syndicatorCallbacks.Ready()
    RunTimers()

    section("Window: moving, sizing, scrolling")
    run(frame, "OnDragStart") run(frame, "OnDragStop")
    eq(ns.db.window.point, "CENTER", "position saved after a drag")
    run(Rows()[1], "OnDragStart") run(Rows()[1], "OnDragStop")
    check(true, "rows drag the window")
    local grip = rawget(frame, "grip")
    run(grip, "OnMouseDown") frame:SetSize(400, 200) run(grip, "OnMouseUp")
    eq(ns.db.window.width, 400, "size saved after resizing")
    eq(scrollChild:GetWidth(), 400 - 16 - 6, "rows follow the window width")
    run(scroll, "OnMouseWheel", -1)
    check(scroll:GetVerticalScroll() > 0, "wheel scrolls down when the list is taller than the window")
    run(scroll, "OnMouseWheel", 1) run(scroll, "OnMouseWheel", 1)
    eq(scroll:GetVerticalScroll(), 0, "and stops at the top")
    frame:SetSize(320, 1000)
    eq(scroll:GetVerticalScroll(), 0, "no scrolling when everything fits")
    ns.db.settings.locked = true
    ns.Refresh()
    check(not grip:IsShown(), "locking hides the resize corner")
    ns.db.settings.locked = false
    SlashCmdList.MAKELIST("reset")
    eq(frame:GetWidth(), 320, "reset restores the default size")
    eq(ns.db.window.width, nil, "and forgets the saved one")
    SlashCmdList.MAKELIST("hide")
    check(not frame:IsShown() and ns.db.window.shown == false, "/mk hide")
    SlashCmdList.MAKELIST("")
    check(frame:IsShown() and ns.db.window.shown == true, "/mk toggles it back")
    Makelist_OnAddonCompartmentClick()
    check(not frame:IsShown(), "addon menu entry toggles the window")
    ns.AddRecipe(1003, 1)
    check(frame:IsShown(), "adding a recipe shows the window again")
    ns.ChangeCount(1003, -1)

    section("Menus")
    run(rawget(frame, "listButton"), "OnEnter") run(rawget(frame, "listButton"), "OnLeave")
    run(rawget(frame, "listButton"), "OnClick")
    local menu = lastMenu
    eq(menuItem(menu, "My list").text, "My list (3)", "list entry shows its recipe count")
    eq(menuItem(menu, "My list").isSelected(), true, "current list is selected")

    menuItem(menu, "New list").onClick()
    eq(shownPopup.key, "MAKELIST_NEW_LIST", "new list popup")
    local dialog = { EditBox = NewWidget("EditBox") }
    StaticPopupDialogs.MAKELIST_NEW_LIST.OnShow(dialog)
    dialog.EditBox:SetText("  Leatherworking  ")
    StaticPopupDialogs.MAKELIST_NEW_LIST.OnAccept(dialog)
    eq(#ns.db.lists, 2, "list created")
    eq(ns.ActiveList().name, "Leatherworking", "name trimmed, new list is current")
    check(rawget(frame, "empty"):IsShown(), "new list is empty")

    run(rawget(frame, "listButton"), "OnClick")
    menuItem(lastMenu, "Rename").onClick()
    local oldStyleDialog = { editBox = NewWidget("EditBox") }
    StaticPopupDialogs.MAKELIST_RENAME_LIST.OnShow(oldStyleDialog)
    eq(oldStyleDialog.editBox:GetText(), "Leatherworking", "rename popup starts with the current name")
    oldStyleDialog.editBox:SetText("LW")
    StaticPopupDialogs.MAKELIST_RENAME_LIST.EditBoxOnEnterPressed(oldStyleDialog.editBox)
    eq(ns.ActiveList().name, "LW", "renamed with Enter")
    eq(hiddenPopup, "MAKELIST_RENAME_LIST", "popup closed")
    StaticPopupDialogs.MAKELIST_RENAME_LIST.EditBoxOnEscapePressed(oldStyleDialog.editBox)

    ns.AddRecipe(1003, 1)
    run(rawget(frame, "listButton"), "OnClick")
    menuItem(lastMenu, "Remove all").onClick()
    eq(shownPopup.key, "MAKELIST_CLEAR_LIST", "clear popup")
    eq(shownPopup.arg1, "LW", "names the list")
    StaticPopupDialogs.MAKELIST_CLEAR_LIST.OnAccept()
    eq(#ns.ActiveList().recipes, 0, "list cleared")

    run(rawget(frame, "listButton"), "OnClick")
    menuItem(lastMenu, "My list").onClick()
    eq(ns.db.active, 1, "switched list from the menu")
    eq(#Rows() > 0, true, "its rows are back")
    menuItem(lastMenu, "LW").onClick()
    menuItem(lastMenu, "Delete this list").onClick()
    StaticPopupDialogs.MAKELIST_DELETE_LIST.OnAccept()
    eq(#ns.db.lists, 1, "list deleted")
    eq(ns.ActiveList().name, "My list", "back on the remaining list")

    local options = optionsButton
    run(options, "OnEnter") run(options, "OnLeave")
    run(options, "OnClick")
    menu = lastMenu
    local toggles = 0
    for _, item in ipairs(menu.items) do
        if item.kind == "checkbox" then
            toggles = toggles + 1
            local was = item.isSelected()
            eq(item.onClick(), MenuResponse.Refresh, "toggle '" .. item.text .. "' keeps the menu open")
            check(item.isSelected() == not was, "  and flips")
            item.onClick()
        end
    end
    eq(toggles, 9, "nine toggles in the options menu")
    eq(ns.db.settings.professionButton, false, "the profession-window button is off by default")
    local backgrounds = menuItem(menu, "Background")
    eq(#backgrounds.items, 4, "four background choices")
    eq(backgrounds.items[3].isSelected(), true, "medium is the default")
    eq(backgrounds.items[1].onClick(), MenuResponse.Refresh, "picking one keeps the menu open")
    eq(ns.db.settings.background, "clear", "background can be turned off")
    eq(rawget(rawget(frame, "background"), "_color")[4], 0, "and the panel goes fully clear at once")
    backgrounds.items[4].onClick()
    eq(rawget(rawget(frame, "background"), "_color")[4], 0.7, "or dark")
    backgrounds.items[3].onClick()
    local modifiers = menuItem(menu, "Add from the profession list")
    eq(#modifiers.items, 3, "three click choices")
    eq(modifiers.items[1].isSelected(), true, "Alt-click is the default")
    modifiers.items[3].onClick()
    eq(ns.db.settings.clickModifier, "NONE", "click-to-add can be turned off")
    modifiers.items[2].onClick()
    eq(ns.db.settings.clickModifier, "CTRL", "or moved to Ctrl")
    menuItem(menu, "Reset position").onClick()

    section("Profession window")
    ProfessionsFrame = NewWidget("Frame", "ProfessionsFrame")
    Fire("ADDON_LOADED", "Blizzard_Professions")
    Fire("TRADE_SKILL_SHOW")
    eq(rawget(_G, "MakelistAddButton"), nil, "nothing is added to the profession window by default")

    -- the button is still there for anyone who turns it on
    run(options, "OnClick")
    local buttonToggle = menuItem(lastMenu, "button on the profession window")
    buttonToggle.onClick()
    local button = rawget(_G, "MakelistAddButton")
    check(button ~= nil and button._parent == ProfessionsFrame, "turning the option on adds the button")
    check(rawget(frame, "empty"):GetText():find("Add to Makelist", 1, true) ~= nil, "and the hint then names it")
    buttonToggle.onClick()
    check(not button:IsShown(), "turning it off hides the button")
    buttonToggle.onClick()
    check(button:IsShown(), "and on shows the same one again")
    Fire("TRADE_SKILL_SHOW")
    eq(rawget(_G, "MakelistAddButton"), button, "reopening the profession doesn't make another")

    run(button, "OnEnter") run(button, "OnLeave")
    run(button, "OnClick", "LeftButton")
    check(lastPrinted():find("Select a recipe first", 1, true) ~= nil, "asks for a selection when there is none")
    registryCallbacks["ProfessionsRecipeListMixin.Event.OnRecipeSelected"]({ recipeID = 1003 }, {})
    local kitsBefore = ns.FindRecipe(ns.ActiveList(), 1003).count
    SlashCmdList.MAKELIST("add")
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, kitsBefore + 1, "/mk add alone adds the selected recipe")
    ns.ChangeCount(1003, -1)
    run(button, "OnClick", "LeftButton")
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 3, "adds the recipe selected in the list")
    rawset(ProfessionsFrame, "CraftingPage", { SchematicForm = {
        GetRecipeInfo = function(self) return { recipeID = 1002 } end,
    } })
    keys.shift = true
    run(button, "OnClick", "LeftButton")
    keys.shift = false
    eq(ns.FindRecipe(ns.ActiveList(), 1002).count, 7, "prefers the recipe on the schematic form; Shift adds five")
    rawset(ProfessionsFrame, "CraftingPage", { SchematicForm = { currentRecipeInfo = { recipeID = 1001 } } })
    run(button, "OnClick", "LeftButton")
    eq(ns.FindRecipe(ns.ActiveList(), 1001).count, 4, "falls back to currentRecipeInfo")
    run(button, "OnClick", "RightButton")
    check(not frame:IsShown(), "right-click hides the window")
    run(button, "OnClick", "RightButton")
    ns.db.settings.professionButton = false
    ns.UpdateProfessionButton()
    check(not button:IsShown(), "button put away again")

    -- this client reports 0 for a recipe's icon: show the icon of what it makes instead
    eq(ns.RecipeIcon({ icon = 0, output = 2841 }), ns.ItemIcon(2841), "a recipe without an icon borrows its item's")
    check(ns.ItemIcon(2841) ~= nil, "which the game does have")
    eq(ns.RecipeIcon({ icon = 12 }), 12, "a recipe with an icon keeps it")
    eq(ns.RecipeIcon({ icon = 0 }), nil, "no icon and no item: left to the question mark")
    RECIPES[1002].icon = 0
    eq(ns.ReadRecipe(1002).icon, nil, "an icon of 0 is not stored as an icon")
    RECIPES[1002].icon = 12
    ns.FindRecipe(ns.ActiveList(), 1002).icon = 0
    ns.Refresh()
    eq(rawget(rawget(FindRow("recipe", "Bronze Framework"), "icon"), "_texture"), ns.ItemIcon(4382),
        "a saved recipe with icon 0 is drawn with its item's icon")

    -- a recipe row in a scrolling list: data sits on the row's parent's node
    local listRow = { GetElementData = function()
        return { GetData = function() return { recipeInfo = { recipeID = 1003 } } end }
    end }
    mouseFocus = { GetParent = function() return listRow end }
    Fire("GLOBAL_MOUSE_DOWN", "LeftButton")
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 3, "plain click on a recipe does nothing")
    keys.ctrl = true
    Fire("GLOBAL_MOUSE_DOWN", "LeftButton")
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 4, "modifier-click adds it")
    Fire("GLOBAL_MOUSE_DOWN", "RightButton")
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 3, "modifier-right-click takes one off")
    Fire("GLOBAL_MOUSE_DOWN", "MiddleButton")
    mouseFocus = nil
    Fire("GLOBAL_MOUSE_DOWN", "LeftButton")
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 3, "clicks elsewhere are ignored")
    keys.ctrl = false

    section("Crafting")
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 1003)
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 2, "crafting lowers the amount")
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 133)
    Fire("UNIT_SPELLCAST_SUCCEEDED", "target", "cast-3", 1003)
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 2, "other spells and other units are ignored")
    ns.db.settings.autoDecrement = false
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-4", 1003)
    eq(ns.FindRecipe(ns.ActiveList(), 1003).count, 2, "and nothing happens when the option is off")
    ns.db.settings.autoDecrement = true
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-5", 1003)
    Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-6", 1003)
    eq(ns.FindRecipe(ns.ActiveList(), 1003), nil, "the last craft takes the recipe off the list")
    check(lastPrinted():find("Finished Heavy Armor Kit", 1, true) ~= nil, "and says it is finished")
    run(rawget(FindRow("recipe", "Smelt Bronze"), "remove"), "OnClick")
    eq(ns.FindRecipe(ns.ActiveList(), 1001), nil, "x removes a recipe")

    section("Slash commands")
    SlashCmdList.MAKELIST("new Alchemy stuff")
    eq(ns.ActiveList().name, "Alchemy stuff", "/mk new")
    SlashCmdList.MAKELIST("lists")
    check(lastPrinted():find("2. Alchemy stuff (0 recipes) - current", 1, true) ~= nil, "/mk lists: " .. lastPrinted())
    SlashCmdList.MAKELIST("use 1")
    eq(ns.db.active, 1, "/mk use <number>")
    SlashCmdList.MAKELIST("use alch")
    eq(ns.db.active, 2, "/mk use <start of name>")
    SlashCmdList.MAKELIST("use nothing-like-this")
    eq(ns.db.active, 2, "/mk use with an unknown name changes nothing")
    SlashCmdList.MAKELIST("rename Potions")
    eq(ns.ActiveList().name, "Potions", "/mk rename")
    ns.AddRecipe(1001, 1)
    SlashCmdList.MAKELIST("clear")
    eq(#ns.ActiveList().recipes, 0, "/mk clear")
    SlashCmdList.MAKELIST("delete")
    eq(#ns.db.lists, 1, "/mk delete")
    SlashCmdList.MAKELIST("delete")
    check(#ns.db.lists == 1 and #ns.ActiveList().recipes == 0, "deleting the only list leaves an empty one")
    SlashCmdList.MAKELIST("show")
    SlashCmdList.MAKELIST("help")
    check(lastPrinted():find("/mk reset", 1, true) ~= nil, "/mk help lists the commands")
    eq(ns.VERSION, "dev", "a copy that was not packaged calls itself version dev")
    SlashCmdList.MAKELIST("new") SlashCmdList.MAKELIST("rename") SlashCmdList.MAKELIST("use")
    check(true, "commands without their argument don't error")

    section("Crafting tree: learning what makes what")
    -- state here: one empty list; Weak Flux 2 in bags + 3 in the warband bank; Bronze Bar 1 in bags;
    -- Copper Bar 10 in bags; Tin Bar 3 in my bank, 6 on Bankalt; Heavy Leather 20 on Bankalt
    check(ns.CraftSource(2841) ~= nil, "a recipe added to a list is remembered as the way to make its item")
    eq(ns.CraftSource(3576), nil, "nothing is known to make Tin Bar yet")
    Fire("TRADE_SKILL_SHOW")
    RunTimers()
    eq(ns.CraftSource(3576), nil, "an empty recipe list (profession still loading) teaches nothing")
    professionRecipes = { 1001, 1002, 1003, 1004, 1005 }
    Fire("TRADE_SKILL_SHOW")
    Fire("TRADE_SKILL_SHOW")
    eq(#timers, 1, "opening the profession queues one scan")
    RunTimers()
    local tinSource, copperSource = ns.CraftSource(3576), ns.CraftSource(2840)
    check(tinSource ~= nil and tinSource.id == 1005, "after the scan, Smelt Tin is known to make Tin Bar")
    eq(tinSource.reagents[1].item, 2771, "with its reagent") eq(tinSource.reagents[1].qty, 1, "and quantity")
    eq(tinSource.learned, false, "an unlearned recipe is not marked as mine")
    eq(#tinSource.crafters, 0, "nor as anyone's")
    eq(copperSource.learned, true, "a learned recipe is marked as mine")
    eq(copperSource.crafters[1], "Me-Realm", "under this character's name")
    eq(ns.CraftSource(2841).perCraft, 2, "items per craft remembered")
    professionLinked = true
    UNLEARNED[1004] = true
    Fire("NEW_RECIPE_LEARNED", 1004)
    RunTimers()
    eq(ns.CraftSource(2840).learned, true, "someone else's linked profession doesn't change what I know")
    professionLinked = false
    UNLEARNED[1004] = nil
    ns.RememberRecipe({ id = 999, output = 2841, perCraft = 1, reagents = { { items = { 2840 }, qty = 3 } } })
    eq(ns.CraftSource(2841).id, 1001, "of two recipes for an item, the one I know wins")
    eq(ns.CraftSource(2840, "Bankalt-Realm").learned, false, "another character isn't taken to know what I know")
    eq(ns.CraftSource(2840, "Bankalt-Realm").crafters[1], "Me-Realm", "though it is still listed as known by me")
    ns.db.crafts[2841][999].by["Bankalt-Realm"] = true
    eq(ns.CraftSource(2841, "Bankalt-Realm").id, 999, "seen as another character, the recipe that one knows wins")
    eq(ns.CraftSource(2841).id, 1001, "while for me it is still mine")
    ns.db.crafts[2841][999] = nil

    -- an earlier version named characters itself; where the client gives no realm name that was "Me-"
    local realmName = GetNormalizedRealmName
    GetNormalizedRealmName = function() return nil end
    ns.db.crafts[2840][1004].by = { ["Me-"] = true }
    eq(ns.CraftSource(2840).learned, false, "knowledge saved under the addon's old name for me isn't found")
    ns.AdoptCharacterKey()
    eq(ns.CraftSource(2840).learned, true, "until it is moved to the name Syndicator uses")
    eq(ns.db.crafts[2840][1004].by["Me-"], nil, "which replaces the old one")
    ns.db.crafts[2840][1004].by["Me-"] = true
    Fire("TRADE_SKILL_SHOW")
    RunTimers()
    eq(ns.db.crafts[2840][1004].by["Me-"], nil, "reading the profession again drops the old name too")
    eq(ns.CraftSource(2840).crafters[1], "Me-Realm", "leaving the one name")
    GetNormalizedRealmName = realmName

    section("Crafting tree: one level")
    ns.AddRecipe(1002, 4) -- Bronze Framework x4: 8 Bronze Bar, 4 Weak Flux, 4 Heavy Leather
    model = ns.BuildModel()
    bronze = material(model, 2841)
    eq(bronze.status, "missing", "collapsed: bronze is something to get")
    eq(bronze.missing, 7, "7 of it") eq(bronze.toCraft, 0, "nothing set to be crafted")
    eq(bronze.children, nil, "and no materials under it")
    row = FindRow("material", "Bronze Bar")
    check(rawget(row, "toggle"):IsShown(), "bronze has an expand arrow")
    eq(rawget(rawget(row, "toggle"), "label"):GetText(), "+", "showing + while collapsed")
    check(not rawget(FindRow("material", "Heavy Leather"), "toggle"):IsShown(), "a material nothing makes has no arrow")
    run(rawget(row, "toggle"), "OnEnter") run(rawget(row, "toggle"), "OnLeave")
    run(rawget(row, "toggle"), "OnClick")
    eq(ns.ActiveList().expanded[2841], true, "clicking the arrow marks bronze as crafted")

    model = ns.BuildModel()
    bronze = material(model, 2841)
    eq(bronze.toCraft, 7, "7 bronze to craft") eq(bronze.crafts, 4, "in 4 crafts of 2")
    eq(#bronze.children, 2, "which need two materials")
    eq(bronze.children[1].material.key, 2840, "copper bars") eq(bronze.children[1].amount, 4, "4 of them")
    eq(bronze.children[2].material.key, 3576, "tin bars") eq(bronze.children[2].amount, 4, "4 of them")
    eq(bronze.children[1].material.status, "ready", "copper is in bags")
    eq(bronze.children[2].material.status, "fetch", "tin is in the bank and on an alt")
    eq(bronze.status, "fetch", "so bronze sits with the things to fetch")
    eq(bronze.missing, 0, "and none of it is to be bought")
    eq(#model.materials, 3, "the list itself still needs three materials")
    eq(model.sections.fetch, 3, "all three in the fetch section")
    eq(model.counts.craft, 1, "footer: bronze to craft") eq(model.counts.ready, 1, "copper ready")
    eq(model.counts.fetch, 3, "tin, flux and leather to fetch") eq(model.counts.missing, 0, "nothing to get")

    ns.Refresh()
    texts = RowTexts()
    for _, text in ipairs(texts) do
        realPrint("        " .. text)
    end
    row = FindRow("material", "Bronze Bar")
    eq(rawget(rawget(row, "toggle"), "label"):GetText(), "-", "button shows - while expanded")
    check(HasRow("location", "To craft: 7 (4 crafts)"), "says how many to craft")
    eq(rawget(FindRow("material", "Copper Bar"), "data").depth, 1, "copper is one level in")
    eq(rawget(FindRow("material", "Tin Bar"), "data").depth, 1, "tin is one level in")
    check(HasRow("location", "Bankalt: 4 in bags, 2 in mail"), "a nested material still says where it is")
    eq(plain(rawget(frame, "footer"):GetText()), "3 to fetch   1 to craft   1 ready", "footer counts the whole tree")
    for _, shown in ipairs(Rows()) do
        run(shown, "OnEnter") run(shown, "OnLeave")
        run(rawget(shown, "toggle"), "OnEnter") run(rawget(shown, "toggle"), "OnLeave")
    end
    check(true, "tooltips work on every row and arrow of the tree")

    section("Crafting tree: two levels")
    ns.db.settings.countAlts = false -- now only my own 3 Tin Bar count
    run(rawget(FindRow("material", "Tin Bar"), "toggle"), "OnClick")
    eq(ns.ActiveList().expanded[3576], true, "tin marked as crafted from its nested row")
    model = ns.BuildModel()
    bronze = material(model, 2841)
    tin = bronze.children[2].material
    local ore = tin.children[1].material
    eq(tin.toCraft, 1, "one tin bar short") eq(ore.key, 2771, "needs tin ore") eq(ore.need, 1, "one of it")
    eq(ore.status, "missing", "which I don't have")
    eq(tin.status, "missing", "so tin has something missing under it")
    eq(bronze.status, "missing", "and so has bronze")
    eq(model.sections.missing, 2, "bronze and leather are in the missing section")
    eq(model.counts.missing, 2, "footer: tin ore and leather to get")
    eq(model.counts.craft, 2, "bronze and tin to craft")
    ns.Refresh()
    eq(rawget(FindRow("material", "Tin Ore"), "data").depth, 2, "tin ore is two levels in")
    check(HasRow("location", "Still need 1"), "and says how many are still needed")
    run(FindRow("material", "Tin Ore"), "OnEnter")

    INVENTORY[2771] = { characters = { character("Me", "Realm", "WARRIOR", 5, 0, 0) }, guilds = {}, warband = { 0 } }
    model = ns.BuildModel()
    eq(material(model, 2841).status, "fetch", "with the ore in bags, bronze only waits on the bank")
    eq(material(model, 2841).children[2].material.status, "fetch", "tin: its ore is in bags, its bars in the bank")
    eq(material(model, 2841).children[2].material.children[1].material.status, "ready", "the ore itself is ready")
    eq(model.counts.missing, 1, "only leather is left to get")
    INVENTORY[2771] = nil

    -- opening something there is already enough of changes nothing but says so
    run(rawget(FindRow("material", "Copper Bar"), "toggle"), "OnClick")
    eq(ns.ActiveList().expanded[2840], true, "copper can be opened too")
    model = ns.BuildModel()
    eq(material(model, 2841).children[1].material.children, nil, "with enough copper, nothing is crafted")
    check(HasRow("location", "Nothing to craft: you have enough"), "and the window says so")
    check(not HasRow("material", "Copper Ore"), "without listing its materials")
    run(rawget(FindRow("material", "Copper Bar"), "toggle"), "OnClick")
    eq(ns.ActiveList().expanded[2840], nil, "and closed again")

    section("Crafting tree: needs add up")
    ns.AddRecipe(1001, 1) -- Smelt Bronze x1: 1 Copper Bar and 1 Tin Bar directly, makes 2 Bronze Bar
    model = ns.BuildModel()
    bronze = material(model, 2841)
    copper = material(model, 2840)
    eq(bronze.planned, 2, "the list's own recipe makes 2 bronze") eq(bronze.toCraft, 5, "leaving 5 to craft")
    eq(bronze.crafts, 3, "in 3 crafts")
    eq(copper.direct, 1, "copper: 1 for the list's recipe") eq(copper.usedBy[1].amount, 3, "3 for the bronze")
    eq(copper.need, 4, "4 in all")
    eq(#model.materials, 5, "copper and tin are now direct materials too")
    ns.Refresh()
    run(FindRow("material", "Copper Bar"), "OnEnter")
    ns.RemoveRecipe(1001)

    section("Crafting tree: collapsing and circles")
    run(rawget(FindRow("material", "Bronze Bar"), "toggle"), "OnClick")
    eq(ns.ActiveList().expanded[2841], nil, "clicking again goes back to obtaining it")
    model = ns.BuildModel()
    eq(material(model, 2841).status, "missing", "bronze is something to get again")
    eq(material(model, 2841).missing, 7, "all 7")
    check(not HasRow("material", "Tin Bar"), "its materials are gone from the window")
    ns.ToggleCraft(2841)

    ns.RememberRecipe({ id = 1006, output = 2771, perCraft = 1, reagents = { { items = { 3576 }, qty = 1 } } })
    ns.ToggleCraft(2771)
    eq(ns.ActiveList().expanded[2771], nil, "a material that would need itself can't be expanded")
    check(lastPrinted():find("circle", 1, true) ~= nil, "and the addon says why")
    ns.RememberRecipe({ id = 1007, output = 2770, perCraft = 1, reagents = { { items = { 2770 }, qty = 2 } } })
    ns.ToggleCraft(2770)
    eq(ns.ActiveList().expanded[2770], nil, "nor one made directly from itself")
    ns.ToggleCraft(4234)
    eq(ns.ActiveList().expanded[4234], nil, "nor one no recipe makes")
    ns.ActiveList().expanded[2771] = true -- a circle forced into saved data: tin bar <-> tin ore
    model = ns.BuildModel()
    ns.Refresh()
    check(#Rows() > 0, "a circle in saved data still draws, without hanging")
    ns.ActiveList().expanded[2771] = nil
    ns.db.crafts[2771], ns.db.crafts[2770] = nil, nil

    ns.db.settings.showLocations = false
    ns.Refresh()
    check(HasRow("material", "Tin Ore"), "the tree shows with locations hidden")
    check(HasRow("location", "To craft: 7 (4 crafts)"), "and still says how many to craft")
    check(not HasRow("location", "You: 1 in bags"), "but not where things are")
    ns.db.settings.showLocations = true
    ns.db.settings.countAlts = true
    SlashCmdList.MAKELIST("clear")
    eq(next(ns.ActiveList().expanded), nil, "clearing a list forgets what was set to be crafted")

    section("Reloading with saved data")
    ns.AddRecipe(1002, 2)
    ns.ToggleCraft(2841)
    ns.db.window.point, ns.db.window.relativePoint, ns.db.window.x, ns.db.window.y = "TOPLEFT", "TOPLEFT", 40, -60
    ns.db.window.width, ns.db.window.height = 300, 250
    ns.db.settings.hideReady = true
    ns.AttachList(ns.db.active, "Me-Realm")
    LoadAddon()
    frame = MakelistFrame
    eq(#ns.ActiveList().recipes, 1, "recipes survive a reload")
    eq(ns.ActiveList().character, "Me-Realm", "the character a list is attached to survives a reload")
    eq(plain(rawget(rawget(frame, "listButton"), "text"):GetText()), "My list for Me", "and is on the panel again")
    eq(ns.ActiveList().expanded[2841], true, "what was set to be crafted survives a reload")
    check(ns.CraftSource(3576) ~= nil, "what makes what survives a reload")
    check(HasRow("material", "Tin Bar"), "and the tree is drawn again")
    eq(ns.db.settings.hideReady, true, "settings survive a reload")
    eq(frame:GetWidth(), 300, "window size restored")
    eq((frame:GetPoint(1)), "TOPLEFT", "window position restored")

    MakelistDB = {
        lists = { 5, { name = 3, character = 7, recipes = { "junk", { id = 1, reagents = "bad" },
            { id = 1001, count = -2, reagents = { { items = {}, qty = 1 }, { items = { 2840 }, qty = 1 }, "x" } } } } },
        active = 9, settings = "no", window = 3,
        crafts = { [2840] = { [1004] = "junk", note = 5 }, [5] = 7, [2841] = { [1001] = { n = 0, r = { 1 }, by = 3 } } },
    }
    LoadAddon()
    eq(type(ns.ActiveList().expanded), "table", "damaged saved data: list gets its craft choices table")
    eq(ns.ActiveList().character, nil, "damaged saved data: a character that isn't a name is dropped")
    eq(ns.CraftSource(2840), nil, "damaged saved data: junk recipe records are ignored")
    eq(ns.CraftSource(5), nil, "damaged saved data: junk item records are ignored")
    eq(ns.CraftSource(2841), nil, "damaged saved data: malformed recipe records are ignored")
    eq(#ns.db.lists, 1, "damaged saved data: bad lists dropped")
    eq(ns.ActiveList().name, "List 1", "damaged saved data: list renamed")
    eq(#ns.ActiveList().recipes, 1, "damaged saved data: bad recipes dropped")
    eq(ns.ActiveList().recipes[1].count, 1, "damaged saved data: amount repaired")
    eq(#ns.ActiveList().recipes[1].reagents, 1, "damaged saved data: bad reagents dropped")
    eq(ns.db.settings.countAlts, true, "damaged saved data: settings back to defaults")
    eq(#Rows() > 0, true, "and the window still draws")

    MakelistDB = nil
    Syndicator.API.GetInventoryInfoByItemID = function() error("boom") end
    LoadAddon()
    ns.AddRecipe(1003, 1)
    eq(material(ns.BuildModel(), 4234).status, "missing", "a failing Syndicator call counts as nothing owned")

    section("Review")
    local names = {}
    for name in pairs(undefinedGlobals) do names[#names + 1] = name end
    table.sort(names)
    realPrint("  globals read but not defined here: " .. table.concat(names, ", "))
    names = {}
    for name in pairs(unknownMembers) do names[#names + 1] = name end
    table.sort(names)
    realPrint("  widget members read but not mocked: " .. table.concat(names, ", "))
end

local ok, err = xpcall(Main, debug.traceback)
if not ok then
    FAILURES = FAILURES + 1
    realPrint("\nERROR: " .. tostring(err))
end
realPrint("\n" .. (FAILURES == 0 and "ALL CHECKS PASSED" or (FAILURES .. " FAILED")))
