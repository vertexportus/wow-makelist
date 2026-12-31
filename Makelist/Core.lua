-- Makelist: shared helpers, saved data, events and slash commands.
local ADDON, ns = ...

-- A release has its tag written in here when it is packaged. A copy taken straight from the
-- repository still holds the placeholder, and calls itself "dev".
local version = "@project-version@"
if version:sub(1, 1) == "@" then
    version = "dev"
end
ns.VERSION = version

local PREFIX = "|cff66ccffMakelist|r: "

function ns.Print(msg)
    print(PREFIX .. tostring(msg))
end

-- Calls fn and returns what it returns, or nothing when fn is missing or errors.
-- Used for game APIs that are not the same on every client.
function ns.Try(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then
        return a, b, c, d, e
    end
    return nil
end

function ns.Trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

------------------------------------------------------------
-- Items
------------------------------------------------------------
-- Items whose name the client had not loaded yet when the window last asked.
-- GET_ITEM_INFO_RECEIVED refreshes the window once one of them arrives.
ns.pendingItems = {}

-- Name and link of an item, or nil while the client is still loading it.
function ns.ItemInfo(itemID)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name, link = ns.Try(getInfo, itemID)
    if type(name) == "string" and name ~= "" then
        ns.pendingItems[itemID] = nil
        return name, link
    end
    ns.pendingItems[itemID] = true
    return nil, nil
end

function ns.ItemIcon(itemID)
    local byID = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local icon = ns.Try(byID, itemID)
    if icon then
        return icon
    end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, _, instantIcon = ns.Try(instant, itemID)
    return instantIcon
end

------------------------------------------------------------
-- Saved data
------------------------------------------------------------
local DEFAULT_SETTINGS = {
    countAlts = true,        -- items on other characters count as owned
    countGuild = false,      -- guild bank items count as owned
    thisRealmOnly = false,   -- ignore characters on other realms
    sameFactionOnly = false, -- ignore characters of the other faction
    showLocations = true,    -- list where each material is
    hideReady = false,       -- hide materials already in this character's bags
    autoDecrement = true,    -- crafting a recipe lowers its amount on the list
    clickModifier = "ALT",   -- ALT, CTRL or NONE: modifier-click a recipe to add it
    professionButton = false, -- an "Add to Makelist" button under the profession window
    locked = false,          -- the panel can't be moved or resized
    background = "medium",   -- how dark the panel is behind the text: clear, light, medium or dark
}

-- A new list. expanded holds the materials the player chose to craft instead of obtain.
-- It is attached to no character: it follows whoever is being played.
function ns.EmptyList(name)
    return { name = name, recipes = {}, expanded = {} }
end

local function CleanReagents(reagents)
    for i = #reagents, 1, -1 do
        local reagent = reagents[i]
        if type(reagent) ~= "table" or type(reagent.items) ~= "table" or type(reagent.items[1]) ~= "number"
            or type(reagent.qty) ~= "number" or reagent.qty <= 0 then
            table.remove(reagents, i)
        end
    end
end

local function CleanList(list, index)
    if type(list.name) ~= "string" or list.name == "" then
        list.name = "List " .. index
    end
    if type(list.recipes) ~= "table" then
        list.recipes = {}
    end
    if type(list.expanded) ~= "table" then
        list.expanded = {}
    end
    if type(list.character) ~= "string" or list.character == "" then
        list.character = nil
    end
    for i = #list.recipes, 1, -1 do
        local entry = list.recipes[i]
        if type(entry) ~= "table" or type(entry.id) ~= "number" or type(entry.reagents) ~= "table" then
            table.remove(list.recipes, i)
        else
            entry.count = math.max(1, math.floor(tonumber(entry.count) or 1))
            if type(entry.name) ~= "string" then
                entry.name = "Recipe " .. entry.id
            end
            CleanReagents(entry.reagents)
        end
    end
end

-- Makes sure MakelistDB has every field the addon reads, whatever was saved before.
local function InitDB()
    if type(MakelistDB) ~= "table" then
        MakelistDB = {}
    end
    local db = MakelistDB
    db.version = 1

    if type(db.settings) ~= "table" then
        db.settings = {}
    end
    for key, value in pairs(DEFAULT_SETTINGS) do
        if db.settings[key] == nil then
            db.settings[key] = value
        end
    end

    if type(db.window) ~= "table" then
        db.window = {}
    end
    if type(db.window.collapsed) ~= "table" then
        db.window.collapsed = {}
    end

    if type(db.crafts) ~= "table" then
        db.crafts = {}
    end

    if type(db.lists) ~= "table" then
        db.lists = {}
    end
    for i = #db.lists, 1, -1 do
        if type(db.lists[i]) ~= "table" then
            table.remove(db.lists, i)
        end
    end
    for i, list in ipairs(db.lists) do
        CleanList(list, i)
    end
    if #db.lists == 0 then
        db.lists[1] = ns.EmptyList("My list")
    end
    if type(db.active) ~= "number" or not db.lists[db.active] then
        db.active = 1
    end

    ns.db = db
end

-- "Alt" or "Ctrl": the key held while clicking a recipe to add it. Nil when that is off.
function ns.ModifierLabel()
    local modifier = ns.db.settings.clickModifier
    if modifier == "ALT" then
        return "Alt"
    elseif modifier == "CTRL" then
        return "Ctrl"
    end
    return nil
end

------------------------------------------------------------
-- Refreshing
------------------------------------------------------------
-- Inventory events come in bursts, so they ask for one refresh a moment later.
local refreshQueued = false

function ns.RequestRefresh()
    if refreshQueued then
        return
    end
    refreshQueued = true
    C_Timer.After(0.1, function()
        refreshQueued = false
        ns.Refresh()
    end)
end

------------------------------------------------------------
-- Events
------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

-- Runs fn(...) with the event's arguments. With a unit, only that unit's events arrive.
function ns.On(event, fn, unit)
    if not handlers[event] then
        handlers[event] = {}
        if unit then
            pcall(eventFrame.RegisterUnitEvent, eventFrame, event, unit)
        else
            -- pcall: an event this client doesn't have must not stop the addon loading
            pcall(eventFrame.RegisterEvent, eventFrame, event)
        end
    end
    table.insert(handlers[event], fn)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if list then
        for i = 1, #list do
            list[i](...)
        end
    end
end)

ns.On("ADDON_LOADED", function(name)
    if name == ADDON then
        InitDB()
    end
end)

ns.On("PLAYER_LOGIN", function()
    if not ns.db then
        InitDB()
    end
    ns.CreateWindow()
    ns.WatchInventory()
    ns.SetupProfessions()
    ns.AdoptCharacterKey()
    ns.Refresh()
    -- Syndicator finishes loading its data around login; look again once it has
    C_Timer.After(3, function()
        ns.AdoptCharacterKey()
        ns.RequestRefresh()
    end)
end)

ns.On("GET_ITEM_INFO_RECEIVED", function(itemID)
    if itemID and ns.pendingItems[itemID] then
        ns.RequestRefresh()
    end
end)

------------------------------------------------------------
-- Slash commands
------------------------------------------------------------
local function Help()
    ns.Print("version " .. ns.VERSION .. ". Commands (/makelist or /mk):")
    print("  /mk - show or hide the window")
    print("  /mk add - add the recipe selected in the profession window")
    print("  /mk add <recipe link or ID> [amount] - add a recipe to the current list")
    print("  /mk lists - show your lists")
    print("  /mk new <name> - start a new list")
    print("  /mk use <name or number> - switch to another list")
    print("  /mk rename <name> - rename the current list")
    print("  /mk attach [character] - attach the current list to a character (no name: the one you are playing)")
    print("  /mk detach - let the current list follow whoever you are playing again")
    print("  /mk clear - remove every recipe from the current list")
    print("  /mk delete - delete the current list")
    print("  /mk reset - put the window back in the middle of the screen")
end

local function HandleSlash(msg)
    if not ns.db then
        return
    end
    local cmd, rest = ns.Trim(msg):match("^(%S*)%s*(.*)$")
    cmd = (cmd or ""):lower()
    rest = rest or ""

    if cmd == "" or cmd == "toggle" then
        ns.ToggleWindow()
    elseif cmd == "show" then
        ns.ShowWindow(true)
    elseif cmd == "hide" then
        ns.ShowWindow(false)
    elseif cmd == "add" then
        local id = tonumber(rest:match("enchant:(%d+)")) or tonumber(rest:match("spell:(%d+)"))
            or tonumber(rest:match("^(%d+)"))
        if not id and rest == "" then
            id = ns.SelectedRecipeID() -- no recipe named: the one selected in the profession window
        end
        if not id then
            ns.Print("Usage: /mk add <recipe link or ID> [amount], or select a recipe in the profession window and type /mk add")
            return
        end
        local amount = tonumber(rest:match("|r%s*(%d+)$")) or tonumber(rest:match("^%d+%s+(%d+)$")) or 1
        ns.AddRecipe(id, amount)
    elseif cmd == "lists" or cmd == "list" then
        ns.Print("your lists:")
        for i, list in ipairs(ns.db.lists) do
            print(("  %d. %s (%d recipes%s)%s"):format(i, list.name, #list.recipes,
                list.character and (", for " .. ns.CharacterLabel(list.character)) or "",
                i == ns.db.active and " - current" or ""))
        end
    elseif cmd == "new" then
        if rest == "" then
            ns.Print("Usage: /mk new <name>")
        else
            ns.NewList(rest)
        end
    elseif cmd == "use" then
        local index = ns.FindList(rest)
        if index then
            ns.SetActiveList(index)
            ns.Print(("Now using \"%s\"."):format(ns.ActiveList().name))
        else
            ns.Print(("No list matches \"%s\". See /mk lists."):format(rest))
        end
    elseif cmd == "rename" then
        if rest == "" then
            ns.Print("Usage: /mk rename <name>")
        else
            ns.RenameList(ns.db.active, rest)
            ns.Print(("This list is now called \"%s\"."):format(ns.ActiveList().name))
        end
    elseif cmd == "attach" then
        local character, message
        if rest == "" then
            character = ns.CharacterKey() -- no name: the character being played
        else
            character, message = ns.FindCharacter(rest)
        end
        if not character then
            ns.Print(message)
            return
        end
        ns.AttachList(ns.db.active, character)
        ns.Print(("\"%s\" is now attached to %s: it is always shown as that character sees it."):format(
            ns.ActiveList().name, (ns.CharacterLabel(character))))
    elseif cmd == "detach" then
        ns.AttachList(ns.db.active, nil)
        ns.Print(("\"%s\" now follows whoever you are playing."):format(ns.ActiveList().name))
    elseif cmd == "clear" then
        ns.ClearList(ns.db.active)
        ns.Print(("Removed every recipe from \"%s\"."):format(ns.ActiveList().name))
    elseif cmd == "delete" then
        local name = ns.ActiveList().name
        ns.DeleteList(ns.db.active)
        ns.Print(("Deleted \"%s\". Now using \"%s\"."):format(name, ns.ActiveList().name))
    elseif cmd == "reset" then
        ns.ResetWindow()
    else
        Help()
    end
end

SLASH_MAKELIST1 = "/makelist"
SLASH_MAKELIST2 = "/mk"
SlashCmdList["MAKELIST"] = HandleSlash

-- Clicked from the addon menu on the minimap, on clients that have one.
function Makelist_OnAddonCompartmentClick()
    if ns.db then
        ns.ToggleWindow()
    end
end
