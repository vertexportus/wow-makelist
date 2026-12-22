-- Craftlist: the profession window. Adding recipes from it, and noticing crafts.
local _, ns = ...

local lastSelected -- recipe ID last selected in the profession window

------------------------------------------------------------
-- The recipe selected in the profession window
------------------------------------------------------------
local function SelectedRecipeID()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local form = page and page.SchematicForm
    if form then
        local info = ns.Try(form.GetRecipeInfo, form) or form.currentRecipeInfo
        if type(info) == "table" and type(info.recipeID) == "number" then
            return info.recipeID
        end
    end
    return lastSelected
end
ns.SelectedRecipeID = SelectedRecipeID

------------------------------------------------------------
-- "Add to Craftlist" button under the profession window (off unless turned on in the options)
------------------------------------------------------------
-- Shows, creates or hides the button to match the setting.
local function UpdateButton()
    if not ns.db.settings.professionButton then
        if ns.professionButton then
            ns.professionButton:Hide()
        end
        return
    end
    if ns.professionButton then
        ns.professionButton:Show()
        return
    end
    if not ProfessionsFrame then
        return -- the profession window loads the first time it is opened
    end

    local button = CreateFrame("Button", "CraftlistAddButton", ProfessionsFrame, "UIPanelButtonTemplate")
    ns.professionButton = button
    button:SetSize(140, 22)
    button:SetPoint("TOPRIGHT", ProfessionsFrame, "BOTTOMRIGHT", -4, -2)
    button:SetText("Add to Craftlist")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            ns.ToggleWindow()
            return
        end
        local recipeID = SelectedRecipeID()
        if recipeID then
            ns.AddRecipe(recipeID, IsShiftKeyDown() and 5 or 1)
        else
            ns.Print("Select a recipe first.")
        end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Craftlist", 1, 1, 1)
        GameTooltip:AddLine(("Adds the selected recipe to \"%s\"."):format(ns.ActiveList().name), 1, 0.82, 0, true)
        GameTooltip:AddLine("Shift-click: add five", 0.6, 0.6, 0.6)
        GameTooltip:AddLine("Right-click: show or hide the Craftlist window", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end
ns.UpdateProfessionButton = UpdateButton

------------------------------------------------------------
-- Modifier-click a recipe in the profession window's list
------------------------------------------------------------
local function ModifierDown()
    local modifier = ns.db.settings.clickModifier
    if modifier == "ALT" then
        return IsAltKeyDown() and not IsControlKeyDown() and not IsShiftKeyDown()
    elseif modifier == "CTRL" then
        return IsControlKeyDown() and not IsAltKeyDown() and not IsShiftKeyDown()
    end
    return false
end

local function FrameUnderMouse()
    if GetMouseFoci then
        local foci = ns.Try(GetMouseFoci)
        return type(foci) == "table" and foci[1] or nil
    end
    return (ns.Try(GetMouseFocus))
end

-- The recipe of the list row under the mouse. Recipe rows keep their data on the row
-- or one of its parents, so this doesn't depend on how the window names its frames.
local function RecipeUnderMouse()
    local focus = FrameUnderMouse()
    for _ = 1, 5 do
        if type(focus) ~= "table" then
            return nil
        end
        if type(focus.GetElementData) == "function" then
            local node = ns.Try(focus.GetElementData, focus)
            local data = node
            if type(node) == "table" and type(node.GetData) == "function" then
                data = ns.Try(node.GetData, node)
            end
            if type(data) == "table" and type(data.recipeInfo) == "table"
                and type(data.recipeInfo.recipeID) == "number" then
                return data.recipeInfo.recipeID
            end
        end
        focus = type(focus.GetParent) == "function" and ns.Try(focus.GetParent, focus) or nil
    end
    return nil
end

local function OnGlobalMouseDown(mouseButton)
    if mouseButton ~= "LeftButton" and mouseButton ~= "RightButton" then
        return
    end
    if not ModifierDown() then
        return
    end
    local recipeID = RecipeUnderMouse()
    if not recipeID then
        return
    end

    if mouseButton == "LeftButton" then
        ns.AddRecipe(recipeID, 1)
    else
        local entry, removed = ns.ChangeCount(recipeID, -1)
        if entry then
            ns.Print(removed and ("Removed %s."):format(entry.name)
                or ("%s is now x%d."):format(entry.name, entry.count))
        end
    end
end

------------------------------------------------------------
-- Crafting a recipe on the list lowers its amount
------------------------------------------------------------
local function OnSpellcastSucceeded(unit, _, spellID)
    if not ns.db.settings.autoDecrement then
        return
    end
    -- some clients hide these values from addons during combat
    if issecretvalue and (issecretvalue(unit) or issecretvalue(spellID)) then
        return
    end
    if unit ~= "player" or type(spellID) ~= "number" then
        return
    end
    local entry, removed = ns.ChangeCount(spellID, -1)
    if entry and removed then
        ns.Print(("Finished %s."):format(entry.name))
    end
end

------------------------------------------------------------
-- Setup, at login
------------------------------------------------------------
function ns.SetupProfessions()
    -- The profession window loads the first time it is opened.
    UpdateButton()
    ns.On("ADDON_LOADED", function(name)
        if name == "Blizzard_Professions" then
            UpdateButton()
        end
    end)
    ns.On("TRADE_SKILL_SHOW", UpdateButton)

    -- Remember what each recipe of the open profession makes, for the crafting tree.
    ns.On("TRADE_SKILL_SHOW", function()
        ns.QueueScan()
    end)
    ns.On("TRADE_SKILL_DATA_SOURCE_CHANGED", function() -- another profession opened in the same window
        ns.QueueScan()
    end)
    ns.On("NEW_RECIPE_LEARNED", function()
        ns.QueueScan()
    end)

    if EventRegistry and EventRegistry.RegisterCallback then
        pcall(EventRegistry.RegisterCallback, EventRegistry, "ProfessionsRecipeListMixin.Event.OnRecipeSelected",
            function(_, recipeInfo)
                if type(recipeInfo) == "table" and type(recipeInfo.recipeID) == "number" then
                    lastSelected = recipeInfo.recipeID
                end
            end, ns)
    end

    ns.On("GLOBAL_MOUSE_DOWN", OnGlobalMouseDown)
    ns.On("UNIT_SPELLCAST_SUCCEEDED", OnSpellcastSucceeded, "player")
end
