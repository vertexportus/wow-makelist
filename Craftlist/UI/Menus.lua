-- Craftlist: the list picker, the options menu and their confirmation popups.
local _, ns = ...

local function MenusAvailable()
    if MenuUtil and type(MenuUtil.CreateContextMenu) == "function" then
        return true
    end
    ns.Print("This client has no dropdown menus for addons. Use the /cl commands instead (/cl help).")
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

NamePopup("CRAFTLIST_NEW_LIST", "Name for the new list:", function()
    return ""
end, function(name)
    ns.NewList(name)
end)

NamePopup("CRAFTLIST_RENAME_LIST", "New name for this list:", function()
    local list = popupList and ns.db.lists[popupList]
    return list and list.name or ""
end, function(name)
    if popupList then
        ns.RenameList(popupList, name)
    end
end)

ConfirmPopup("CRAFTLIST_CLEAR_LIST", "Remove every recipe from \"%s\"?", function(index)
    ns.ClearList(index)
end)

ConfirmPopup("CRAFTLIST_DELETE_LIST", "Delete the list \"%s\"?", function(index)
    ns.DeleteList(index)
end)

local function ShowPopup(key)
    popupList = ns.db.active
    StaticPopup_Show(key, ns.ActiveList().name)
end

------------------------------------------------------------
-- List picker
------------------------------------------------------------
function ns.ShowListMenu(owner)
    if not MenusAvailable() then
        return
    end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Recipe lists")
        for index, list in ipairs(ns.db.lists) do
            root:CreateRadio(("%s (%d)"):format(list.name, #list.recipes), function()
                return ns.db.active == index
            end, function()
                ns.SetActiveList(index)
            end)
        end

        root:CreateDivider()
        root:CreateButton("New list...", function()
            ShowPopup("CRAFTLIST_NEW_LIST")
        end)
        root:CreateButton("Rename this list...", function()
            ShowPopup("CRAFTLIST_RENAME_LIST")
        end)
        root:CreateButton("Remove all its recipes", function()
            ShowPopup("CRAFTLIST_CLEAR_LIST")
        end)
        root:CreateButton("Delete this list", function()
            ShowPopup("CRAFTLIST_DELETE_LIST")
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
        AddToggle(root, "\"Add to Craftlist\" button on the profession window", "professionButton",
            ns.UpdateProfessionButton)
    end)
end
