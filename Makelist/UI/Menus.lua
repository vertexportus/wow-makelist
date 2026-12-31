-- Makelist: the list picker, the options menu and their confirmation popups.
local _, ns = ...

local function MenusAvailable()
    if MenuUtil and type(MenuUtil.CreateContextMenu) == "function" then
        return true
    end
    ns.Print("This client has no dropdown menus for addons. Use the /mk commands instead (/mk help).")
    return false
end

------------------------------------------------------------
-- Popups
------------------------------------------------------------
local popupList -- index of the list a popup is about

local function PopupEditBox(dialog)
    return dialog.EditBox or dialog.editBox or (dialog.GetEditBox and dialog:GetEditBox())
end

-- A popup asking for a list name. initial() gives the text it starts with.
local function NamePopup(key, prompt, initial, onName)
    local function Accept(text)
        local name = ns.Trim(text)
        if name ~= "" then
            onName(name)
        end
    end

    StaticPopupDialogs[key] = {
        text = prompt,
        button1 = ACCEPT or "Accept",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        maxLetters = 40,
        OnShow = function(self)
            local box = PopupEditBox(self)
            if box then
                box:SetText(initial())
                box:HighlightText()
                box:SetFocus()
            end
        end,
        OnAccept = function(self)
            local box = PopupEditBox(self)
            if box then
                Accept(box:GetText())
            end
        end,
        EditBoxOnEnterPressed = function(self)
            Accept(self:GetText())
            StaticPopup_Hide(key)
        end,
        EditBoxOnEscapePressed = function()
            StaticPopup_Hide(key)
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local function ConfirmPopup(key, prompt, onYes)
    StaticPopupDialogs[key] = {
        text = prompt,
        button1 = YES or "Yes",
        button2 = NO or "No",
        OnAccept = function()
            if popupList and ns.db.lists[popupList] then
                onYes(popupList)
            end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

NamePopup("MAKELIST_NEW_LIST", "Name for the new list:", function()
    return ""
end, function(name)
    ns.NewList(name)
end)

NamePopup("MAKELIST_RENAME_LIST", "New name for this list:", function()
    local list = popupList and ns.db.lists[popupList]
    return list and list.name or ""
end, function(name)
    if popupList then
        ns.RenameList(popupList, name)
    end
end)

ConfirmPopup("MAKELIST_CLEAR_LIST", "Remove every recipe from \"%s\"?", function(index)
    ns.ClearList(index)
end)

ConfirmPopup("MAKELIST_DELETE_LIST", "Delete the list \"%s\"?", function(index)
    ns.DeleteList(index)
end)

local function ShowPopup(key)
    popupList = ns.db.active
    StaticPopup_Show(key, ns.ActiveList().name)
end

------------------------------------------------------------
-- List picker
------------------------------------------------------------
-- The characters a list can be attached to: those Syndicator reports items for and, so that the
-- menu always shows the current choice, the one the list is attached to now.
local function AttachChoices(list)
    local choices = ns.KnownCharacters()
    if list.character then
        for _, character in ipairs(choices) do
            if character.key == list.character then
                return choices
            end
        end
        choices[#choices + 1] = ns.CharacterInfo(list.character)
    end
    return choices
end

function ns.ShowListMenu(owner)
    if not MenusAvailable() then
        return
    end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Recipe lists")
        for index, list in ipairs(ns.db.lists) do
            local label = ("%s (%d)"):format(list.name, #list.recipes)
            if list.character then
                label = label .. " - " .. ns.CharacterLabel(list.character)
            end
            root:CreateRadio(label, function()
                return ns.db.active == index
            end, function()
                ns.SetActiveList(index)
            end)
        end

        root:CreateDivider()
        root:CreateButton("New list...", function()
            ShowPopup("MAKELIST_NEW_LIST")
        end)
        root:CreateButton("Rename this list...", function()
            ShowPopup("MAKELIST_RENAME_LIST")
        end)
        -- an attached list is always shown as its character sees it
        local attach = root:CreateButton("Attach this list to")
        attach:CreateRadio("Whoever I am playing", function()
            return ns.ActiveList().character == nil
        end, function()
            ns.AttachList(ns.db.active, nil)
        end)
        for _, character in ipairs(AttachChoices(ns.ActiveList())) do
            local label, className = ns.CharacterLabel(character.key)
            attach:CreateRadio(ns.ClassColored(label, className), function()
                return ns.ActiveList().character == character.key
            end, function()
                ns.AttachList(ns.db.active, character.key)
            end)
        end
        root:CreateButton("Remove all its recipes", function()
            ShowPopup("MAKELIST_CLEAR_LIST")
        end)
        root:CreateButton("Delete this list", function()
            ShowPopup("MAKELIST_DELETE_LIST")
        end)
    end)
end

------------------------------------------------------------
-- Options
------------------------------------------------------------
local CLICK_MODIFIERS = {
    { value = "ALT", label = "Alt-click" },
    { value = "CTRL", label = "Ctrl-click" },
    { value = "NONE", label = "Off" },
}

-- Returned by a menu entry's click so the menu stays open and shows the new state.
local function KeepMenuOpen()
    return MenuResponse and MenuResponse.Refresh or nil
end

-- changed: optional, called after the setting flips.
local function AddToggle(menu, label, setting, changed)
    menu:CreateCheckbox(label, function()
        return ns.db.settings[setting]
    end, function()
        ns.db.settings[setting] = not ns.db.settings[setting]
        if changed then
            changed()
        end
        ns.Refresh()
        return KeepMenuOpen()
    end)
end

function ns.ShowSettingsMenu(owner)
    if not MenusAvailable() then
        return
    end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Count as owned")
        AddToggle(root, "Items on my other characters", "countAlts")
        AddToggle(root, "Items in guild banks", "countGuild")
        AddToggle(root, "Only characters on this realm", "thisRealmOnly")
        AddToggle(root, "Only characters of my faction", "sameFactionOnly")

        root:CreateDivider()
        root:CreateTitle("Panel")
        AddToggle(root, "Show where each material is", "showLocations")
        AddToggle(root, "Hide materials already in my bags", "hideReady")
        local backgrounds = root:CreateButton("Background")
        for _, background in ipairs(ns.BACKGROUNDS) do
            backgrounds:CreateRadio(background.label, function()
                return ns.db.settings.background == background.value
            end, function()
                ns.db.settings.background = background.value
                ns.Refresh()
                return KeepMenuOpen()
            end)
        end
        AddToggle(root, "Lock position and size", "locked")
        root:CreateButton("Reset position and size", function()
            ns.ResetWindow()
        end)

        root:CreateDivider()
        root:CreateTitle("Recipes")
        AddToggle(root, "Crafting a recipe lowers its amount", "autoDecrement")
        local modifiers = root:CreateButton("Add from the profession list with")
        for _, modifier in ipairs(CLICK_MODIFIERS) do
            modifiers:CreateRadio(modifier.label, function()
                return ns.db.settings.clickModifier == modifier.value
            end, function()
                ns.db.settings.clickModifier = modifier.value
                ns.Refresh()
                return KeepMenuOpen()
            end)
        end
        AddToggle(root, "\"Add to Makelist\" button on the profession window", "professionButton",
            ns.UpdateProfessionButton)
    end)
end
