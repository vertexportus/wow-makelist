-- Makelist: the recipe lists and the recipes on them.
--
-- MakelistDB.lists is an array of
--   { name = "...", recipes = { entry, ... }, expanded = { [itemID] = true }, character = "Name-Realm" }.
-- expanded marks the materials the player chose to craft instead of obtain: the window then
-- shows and tracks what those need (see Model.lua).
-- character is there only for a list attached to a character: such a list is always worked out
-- as that character sees it, whoever is being played.
-- A recipe entry is:
--   id        recipe (spell) ID
--   name      recipe name
--   icon      texture
--   count     how many times to craft it
--   output    item ID it makes (nil for enchants and the like)
--   perCraft  how many of that item one craft makes
--   reagents  { { items = { itemID, ... }, qty = n }, ... }
--             items lists the interchangeable items for that slot; the first one names it
--   addedBy   character that added it
local _, ns = ...

function ns.ActiveList()
    return ns.db.lists[ns.db.active]
end

function ns.FindRecipe(list, recipeID)
    for index, entry in ipairs(list.recipes) do
        if entry.id == recipeID then
            return entry, index
        end
    end
    return nil
end

------------------------------------------------------------
-- Reading a recipe from the game
------------------------------------------------------------
local function SpellName(spellID)
    if C_Spell and C_Spell.GetSpellName then
        return ns.Try(C_Spell.GetSpellName, spellID)
    end
    return (ns.Try(GetSpellInfo, spellID))
end

local function SpellIcon(spellID)
    if C_Spell and C_Spell.GetSpellTexture then
        return ns.Try(C_Spell.GetSpellTexture, spellID)
    end
    return (ns.Try(GetSpellTexture, spellID))
end

-- A texture the game can draw, or nil. Some clients report 0 for a recipe without its own icon.
local function ValidIcon(icon)
    if (type(icon) == "number" and icon > 0) or (type(icon) == "string" and icon ~= "") then
        return icon
    end
    return nil
end

-- The icon to show for a recipe on a list: its own, else that of the item it makes.
function ns.RecipeIcon(entry)
    return ValidIcon(entry.icon) or (entry.output and ns.ItemIcon(entry.output)) or nil
end

-- Returns a new recipe entry (without count), or nil and a message for the player.
function ns.ReadRecipe(recipeID)
    local api = C_TradeSkillUI
    if not (api and api.GetRecipeSchematic) then
        return nil, "This game client doesn't provide recipe data to addons."
    end

    local schematic = ns.Try(api.GetRecipeSchematic, recipeID, false)
    if type(schematic) ~= "table" or type(schematic.reagentSlotSchematics) ~= "table" then
        return nil, ("Couldn't read recipe %d."):format(recipeID)
    end
    local info = ns.Try(api.GetRecipeInfo, recipeID)
    if type(info) ~= "table" then
        info = {}
    end

    -- Only the required reagents count: optional and finishing slots are the crafter's choice.
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
    local reagents = {}
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        if type(slot) == "table" and slot.required ~= false
            and (basic == nil or slot.reagentType == nil or slot.reagentType == basic) then
            local qty = tonumber(slot.quantityRequired)
            local items = {}
            if type(slot.reagents) == "table" then
                for _, reagent in ipairs(slot.reagents) do
                    if type(reagent) == "table" and type(reagent.itemID) == "number" and reagent.itemID > 0 then
                        items[#items + 1] = reagent.itemID
                    end
                end
            end
            if qty and qty > 0 and #items > 0 then
                reagents[#reagents + 1] = { items = items, qty = qty }
            end
        end
    end

    local output = type(schematic.outputItemID) == "number" and schematic.outputItemID > 0
        and schematic.outputItemID or nil
    if #reagents == 0 and not output and info.recipeID == nil then
        return nil, ("%d isn't a recipe this client knows."):format(recipeID)
    end

    local name = schematic.name
    if type(name) ~= "string" or name == "" then
        name = info.name
    end
    if type(name) ~= "string" or name == "" then
        name = SpellName(recipeID)
    end
    if type(name) ~= "string" or name == "" then
        name = "Recipe " .. recipeID
    end

    local perCraft = tonumber(schematic.quantityMin)
    if not perCraft or perCraft < 1 then
        perCraft = 1
    end

    return {
        id = recipeID,
        name = name,
        icon = ValidIcon(schematic.icon) or ValidIcon(info.icon) or ValidIcon(SpellIcon(recipeID)),
        output = output,
        perCraft = perCraft,
        reagents = reagents,
    }
end

------------------------------------------------------------
-- Recipes on the current list
------------------------------------------------------------
-- Adds count crafts of a recipe to the current list. Returns the entry, or nil if it can't be read.
function ns.AddRecipe(recipeID, count)
    count = math.max(1, math.floor(tonumber(count) or 1))
    local list = ns.ActiveList()
    local entry = ns.FindRecipe(list, recipeID)
    if entry then
        entry.count = entry.count + count
    else
        local message
        entry, message = ns.ReadRecipe(recipeID)
        if not entry then
            ns.Print(message)
            return nil
        end
        entry.count = count
        entry.addedBy = UnitName("player")
        table.insert(list.recipes, entry)
        ns.RememberRecipe(entry)
    end

    ns.Print(("Added %s x%d to \"%s\" (now x%d)."):format(entry.name, count, list.name, entry.count))
    if ns.db.window.shown == false then
        ns.ShowWindow(true)
    else
        ns.Refresh()
    end
    return entry
end

-- Changes how many times a recipe is to be crafted; at zero it leaves the list.
-- Returns the entry and whether it was removed.
function ns.ChangeCount(recipeID, delta)
    local list = ns.ActiveList()
    local entry, index = ns.FindRecipe(list, recipeID)
    if not entry then
        return nil, false
    end
    entry.count = entry.count + delta
    local removed = entry.count <= 0
    if removed then
        table.remove(list.recipes, index)
    end
    ns.Refresh()
    return entry, removed
end

function ns.RemoveRecipe(recipeID)
    local list = ns.ActiveList()
    local entry, index = ns.FindRecipe(list, recipeID)
    if entry then
        table.remove(list.recipes, index)
        ns.Refresh()
    end
    return entry
end

------------------------------------------------------------
-- Materials to craft instead of obtain
------------------------------------------------------------
-- Whether crafting an item would, through the materials already set to be crafted, need that item itself.
local function LoopsBack(list, itemID)
    local visited = {}
    local character = ns.ListCharacter(list)
    local function Needs(crafted)
        local source = ns.CraftSource(crafted, character)
        if not source then
            return false
        end
        for _, reagent in ipairs(source.reagents) do
            if reagent.item == itemID then
                return true
            end
            if list.expanded[reagent.item] and not visited[reagent.item] then
                visited[reagent.item] = true
                if Needs(reagent.item) then
                    return true
                end
            end
        end
        return false
    end
    return Needs(itemID)
end

-- Switches a material of the current list between "obtain it" and "craft it".
function ns.ToggleCraft(itemID)
    local list = ns.ActiveList()
    if list.expanded[itemID] then
        list.expanded[itemID] = nil
    elseif not ns.CraftSource(itemID) then
        return
    elseif LoopsBack(list, itemID) then
        ns.Print("That would go in a circle: making it needs a material that is itself made from it.")
        return
    else
        list.expanded[itemID] = true
    end
    ns.Refresh()
end

------------------------------------------------------------
-- The character a list is for
------------------------------------------------------------
-- The character a list is worked out for: the one it is attached to, else the one being played.
-- Also returns whether that is someone other than the character being played.
function ns.ListCharacter(list)
    local me = ns.CharacterKey()
    local character = list.character or me
    return character, character ~= me
end

-- Attaches a list to a character ("Name-Realm"). Without one, the list goes back to following
-- whoever is being played.
function ns.AttachList(index, character)
    local list = ns.db.lists[index]
    if list then
        list.character = character
        ns.Refresh()
    end
end

-- The character meant by what the player typed: a whole "Name-Realm", a name, or the start of a name.
-- Returns its "Name-Realm", or nil and a message for the player when none or several match.
function ns.FindCharacter(text)
    text = ns.Trim(text)
    local wanted = text:lower()
    local characters = ns.KnownCharacters()
    local tests = {
        function(character) return character.key:lower() == wanted end,
        function(character) return character.name:lower() == wanted end,
        function(character) return character.name:lower():sub(1, #wanted) == wanted end,
    }

    local matches = {}
    for _, test in ipairs(tests) do
        for _, character in ipairs(characters) do
            if test(character) then
                matches[#matches + 1] = character
            end
        end
        if #matches > 0 then
            break
        end
    end

    if #matches == 1 then
        return matches[1].key
    elseif #matches == 0 then
        return nil, ("No character matches \"%s\"."):format(text)
    end
    local names = {}
    for _, character in ipairs(matches) do
        names[#names + 1] = character.key
    end
    return nil, ("Several characters match \"%s\": %s. Type the whole name."):format(text, table.concat(names, ", "))
end

------------------------------------------------------------
-- Lists
------------------------------------------------------------
function ns.NewList(name)
    name = ns.Trim(name)
    if name == "" then
        name = "List " .. (#ns.db.lists + 1)
    end
    table.insert(ns.db.lists, ns.EmptyList(name))
    ns.db.active = #ns.db.lists
    ns.Print(("Started the list \"%s\"."):format(name))
    ns.Refresh()
    return ns.db.active
end

function ns.SetActiveList(index)
    if ns.db.lists[index] then
        ns.db.active = index
        ns.Refresh()
    end
end

function ns.RenameList(index, name)
    name = ns.Trim(name)
    local list = ns.db.lists[index]
    if list and name ~= "" then
        list.name = name
        ns.Refresh()
    end
end

function ns.ClearList(index)
    local list = ns.db.lists[index]
    if list then
        list.recipes = {}
        list.expanded = {}
        ns.Refresh()
    end
end

-- Deletes a list. There is always one list, so deleting the last one leaves an empty "My list".
function ns.DeleteList(index)
    local lists = ns.db.lists
    if not lists[index] then
        return
    end
    table.remove(lists, index)
    if #lists == 0 then
        lists[1] = ns.EmptyList("My list")
    end

    local active = ns.db.active
    if active > index then
        active = active - 1
    end
    if active > #lists then
        active = #lists
    end
    ns.db.active = math.max(1, active)
    ns.Refresh()
end

-- Index of the list with that number, that name, or a name starting with that text.
function ns.FindList(text)
    text = ns.Trim(text):lower()
    if text == "" then
        return nil
    end
    local number = tonumber(text)
    if number and ns.db.lists[number] then
        return number
    end
    for index, list in ipairs(ns.db.lists) do
        if list.name:lower() == text then
            return index
        end
    end
    for index, list in ipairs(ns.db.lists) do
        if list.name:lower():sub(1, #text) == text then
            return index
        end
    end
    return nil
end
