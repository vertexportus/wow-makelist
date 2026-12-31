-- Makelist: the floating tracker. A flat, see-through panel rather than a window: no border or
-- title bar, and its few controls (options, hide, resize) only show while the mouse is over it.
local _, ns = ...

local PAD = 8
local TITLE_H = 26         -- the header line: the list's name
local HEADER_CONTROLS_W = 46 -- room at the header's right for the options and hide buttons
local FOOTER_H = 20
local SCROLLBAR_W = 6
local WHEEL_STEP = 40
local MIN_W, MIN_H, MAX_W, MAX_H = 240, 150, 640, 1000
local DEFAULT_W, DEFAULT_H = 320, 380
local ROW_H = { header = 20, recipe = 20, material = 20, location = 14 }
local GUTTER = 16    -- room left of the icon for a material's expand button
local INDENT = 14    -- how far each level of the crafting tree steps in
local MAX_DEPTH = 8  -- levels of the crafting tree the window will draw
local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"

local COLOR = {
    missing = "ffff5555",
    fetch = "ffffd100",
    craft = "ff66bbff",
    ready = "ff55ff55",
    dim = "ff9d9d9d",
}

-- Material sections, in the order they are shown.
local SECTIONS = {
    { status = "missing", title = "To buy or collect" },
    { status = "fetch", title = "To fetch from bank, mail or alts" },
    { status = "craft", title = "To craft" },
    { status = "ready" }, -- titled by whose bags they are in
}

-- How dark the panel is behind the text. The options menu offers these, in this order.
ns.BACKGROUNDS = {
    { value = "clear", label = "None", alpha = 0 },
    { value = "light", label = "Light", alpha = 0.25 },
    { value = "medium", label = "Medium", alpha = 0.45 },
    { value = "dark", label = "Dark", alpha = 0.7 },
}
local FALLBACK_BACKGROUND = 0.45

local frame, scroll, child, thumb
local rows = {}
local contentHeight = 0

-- The name of the character the list is shown for, while that isn't the one being played: the
-- panel then says that name where it would say "you". Set by each refresh.
local seenAs

-- "your bags", or whose they are.
local function TheirBags()
    return seenAs and (seenAs .. "'s bags") or "your bags"
end

local function BackgroundAlpha()
    for _, choice in ipairs(ns.BACKGROUNDS) do
        if choice.value == ns.db.settings.background then
            return choice.alpha
        end
    end
    return FALLBACK_BACKGROUND
end

local function Colored(code, text)
    return "|c" .. code .. text .. "|r"
end

local function Clamp(value, low, high)
    if value < low then
        return low
    elseif value > high then
        return high
    end
    return value
end

local function HideTooltip()
    GameTooltip:Hide()
end

local function InsertLink(link)
    if type(link) ~= "string" then
        return
    end
    if ChatFrameUtil and ChatFrameUtil.InsertLink then
        ns.Try(ChatFrameUtil.InsertLink, link)
    else
        ns.Try(ChatEdit_InsertLink, link)
    end
end

------------------------------------------------------------
-- Moving and resizing
------------------------------------------------------------
local function SavePlacement()
    local window = ns.db.window
    local point, _, relativePoint, x, y = frame:GetPoint(1)
    if point then
        window.point, window.relativePoint, window.x, window.y = point, relativePoint, x, y
    end
    window.width, window.height = frame:GetWidth(), frame:GetHeight()
end

local function PlaceDefault()
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
end

local function StartDrag()
    if not ns.db.settings.locked then
        frame:StartMoving()
    end
end

local function StopDrag()
    frame:StopMovingOrSizing()
    SavePlacement()
end

-- The rows and the list picker cover most of the panel, so they drag it too.
local function DragsWindow(widget)
    widget:RegisterForDrag("LeftButton")
    widget:SetScript("OnDragStart", StartDrag)
    widget:SetScript("OnDragStop", StopDrag)
end

------------------------------------------------------------
-- Controls that only show while the mouse is over the panel
------------------------------------------------------------
local HOVER_CHECK = 0.1 -- seconds between looks at where the mouse is
local hoverControls = {}
local hovered          -- nil until first checked
local sinceHoverCheck = 0

local function ShowControls(show)
    hovered = show
    for _, control in ipairs(hoverControls) do
        control:SetAlpha(show and 1 or 0)
    end
end

-- The panel's OnUpdate. Entering one of its rows counts as leaving the panel itself,
-- so the mouse position is checked instead of relying on enter and leave.
local function CheckHover(_, elapsed)
    sinceHoverCheck = sinceHoverCheck + elapsed
    if sinceHoverCheck < HOVER_CHECK then
        return
    end
    sinceHoverCheck = 0
    local over = frame:IsMouseOver() and true or false
    if over ~= hovered then
        ShowControls(over)
    end
end

------------------------------------------------------------
-- Scrolling
------------------------------------------------------------
-- Size of the area the rows scroll in.
local function ViewSize()
    return frame:GetWidth() - 2 * PAD - SCROLLBAR_W, frame:GetHeight() - TITLE_H - FOOTER_H
end

local function SetScroll(offset)
    local _, viewHeight = ViewSize()
    local maxOffset = math.max(0, contentHeight - viewHeight)
    offset = Clamp(offset, 0, maxOffset)
    scroll:SetVerticalScroll(offset)

    if maxOffset > 0 then
        local thumbHeight = math.max(16, viewHeight * viewHeight / contentHeight)
        thumb:SetHeight(thumbHeight)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD + 2,
            -TITLE_H - (viewHeight - thumbHeight) * offset / maxOffset)
        thumb:Show()
    else
        thumb:Hide()
    end
end

------------------------------------------------------------
-- What the rows say
------------------------------------------------------------
local function Places(bags, bank, mail)
    local parts = {}
    if bags > 0 then
        parts[#parts + 1] = ("%d in bags"):format(bags)
    end
    if bank > 0 then
        parts[#parts + 1] = ("%d in bank"):format(bank)
    end
    if mail > 0 then
        parts[#parts + 1] = ("%d in mail"):format(mail)
    end
    return table.concat(parts, ", ")
end

local function ClassColored(name, className)
    local colors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
    local color = className and colors and colors[className]
    if color and color.colorStr then
        return "|c" .. color.colorStr .. name .. "|r"
    end
    return name
end
ns.ClassColored = ClassColored

-- The lines under a material: how many are still needed and where the rest are.
local function LocationLines(material)
    local settings, loc, lines = ns.db.settings, material.loc, {}
    local notCounted = " " .. Colored(COLOR.dim, "(not counted)")

    if material.missing > 0 then
        lines[#lines + 1] = Colored(COLOR.missing, ("Still need %d"):format(material.missing))
    end

    local mine = Places(loc.bags, loc.bank, loc.mail)
    if mine ~= "" then
        lines[#lines + 1] = (seenAs or "You") .. ": " .. mine
    end

    for _, alt in ipairs(loc.alts) do
        local where = Places(alt.bags, alt.bank, alt.mail)
        if where ~= "" then
            lines[#lines + 1] = ClassColored(alt.label, alt.className) .. ": " .. where
                .. (settings.countAlts and "" or notCounted)
        end
    end

    if loc.warband > 0 then
        lines[#lines + 1] = ("Warband bank: %d"):format(loc.warband)
    end

    for _, guild in ipairs(loc.guilds) do
        if guild.count > 0 then
            lines[#lines + 1] = ("Guild bank <%s>: %d"):format(guild.label, guild.count)
                .. (settings.countGuild and "" or notCounted)
        end
    end

    if material.planned > 0 then
        lines[#lines + 1] = Colored(COLOR.craft, ("%d made by recipes on this list"):format(material.planned))
    end

    if loc.auctions > 0 then
        lines[#lines + 1] = Colored(COLOR.dim, ("%d listed on the auction house"):format(loc.auctions))
    end
    return lines
end

-- Adds a material's row, the lines saying where it is, and, when it is being crafted,
-- the materials that takes, one level further in.
-- open: the materials above this one in the tree, so a circle in saved data can't recurse forever.
local function AddMaterial(display, material, depth, open)
    display[#display + 1] = { kind = "material", material = material, depth = depth }

    -- An opened material always says what opening it led to, even when that is nothing.
    if material.expanded then
        local text
        if material.toCraft == 0 then
            text = Colored(COLOR.dim, "Nothing to craft: " .. (seenAs and (seenAs .. " has") or "you have") .. " enough")
        else
            text = ("To craft: %d"):format(material.toCraft)
            if material.crafts ~= material.toCraft then
                text = text .. (material.crafts == 1 and " (1 craft)" or (" (%d crafts)"):format(material.crafts))
            end
            text = Colored(COLOR.craft, text)
        end
        display[#display + 1] = { kind = "location", material = material, depth = depth, text = text }
    end

    if ns.db.settings.showLocations and material.status ~= "ready" then
        for _, line in ipairs(LocationLines(material)) do
            display[#display + 1] = { kind = "location", material = material, depth = depth, text = line }
        end
    end

    if material.children and not open[material.key] and depth < MAX_DEPTH then
        open[material.key] = true
        for _, child in ipairs(material.children) do
            AddMaterial(display, child.material, depth + 1, open)
        end
        open[material.key] = nil
    end
end

-- The rows to show, top to bottom.
local function BuildDisplay(model)
    local settings = ns.db.settings
    local collapsed = ns.db.window.collapsed
    local display = {}
    if #model.recipes == 0 then
        return display
    end

    display[#display + 1] = {
        kind = "header",
        section = "recipes",
        text = "Recipes",
        right = ("%d to craft"):format(model.totalCrafts),
    }
    if not collapsed.recipes then
        for _, recipe in ipairs(model.recipes) do
            display[#display + 1] = { kind = "recipe", recipe = recipe }
        end
    end

    for _, section in ipairs(SECTIONS) do
        local status = section.status
        if model.sections[status] > 0 and not (status == "ready" and settings.hideReady) then
            display[#display + 1] = {
                kind = "header",
                section = status,
                text = section.title or ("Ready in " .. TheirBags()),
                right = Colored(COLOR[status], tostring(model.sections[status])),
            }
            if not collapsed[status] then
                for _, material in ipairs(model.materials) do
                    if material.status == status then
                        AddMaterial(display, material, 0, {})
                    end
                end
            end
        end
    end
    return display
end

local function FooterText(model)
    if not ns.InventoryReady() then
        return Colored(COLOR.dim, "Waiting for Syndicator...")
    end
    local counts = model.counts
    local total = counts.missing + counts.fetch + counts.craft + counts.ready
    if total == 0 then
        return ""
    end
    if counts.ready == total then
        return Colored(COLOR.ready, "Everything is in " .. TheirBags())
    end
    local parts = {}
    if counts.missing > 0 then
        parts[#parts + 1] = Colored(COLOR.missing, ("%d to get"):format(counts.missing))
    end
    if counts.fetch > 0 then
        parts[#parts + 1] = Colored(COLOR.fetch, ("%d to fetch"):format(counts.fetch))
    end
    if counts.craft > 0 then
        parts[#parts + 1] = Colored(COLOR.craft, ("%d to craft"):format(counts.craft))
    end
    if counts.ready > 0 then
        parts[#parts + 1] = Colored(COLOR.ready, ("%d ready"):format(counts.ready))
    end
    return table.concat(parts, "   ")
end

-- The header: the list's name and, for a list attached to a character, who that is.
local function HeaderText(list)
    if not list.character then
        return list.name
    end
    local label, className = ns.CharacterLabel(list.character)
    return list.name .. Colored(COLOR.dim, " for ") .. ClassColored(label, className)
end

local function EmptyText()
    local ways = {}
    local modifier = ns.ModifierLabel()
    if modifier then
        ways[#ways + 1] = modifier .. "-click a recipe in its list"
    end
    if ns.db.settings.professionButton then
        ways[#ways + 1] = "pick a recipe and press \"Add to Makelist\""
    end
    ways[#ways + 1] = "pick a recipe and type /mk add"
    return "This list is empty.\n\nOpen a profession, then " .. table.concat(ways, ", or ") .. "."
end

------------------------------------------------------------
-- Rows
------------------------------------------------------------
-- Who can craft a material, from the recipe known to make it.
local function CrafterText(source)
    if source.learned then
        return (seenAs and (seenAs .. " knows") or "You know") .. " the recipe for it"
    end
    if #source.crafters == 0 then
        return "None of your characters has been seen to know the recipe"
    end
    local names = {}
    for _, character in ipairs(source.crafters) do
        names[#names + 1] = character:match("^[^-]+") or character
    end
    return "Recipe known by " .. table.concat(names, ", ")
end

-- The + or - button left of a material that a known recipe makes.
local function ToggleOnEnter(self)
    local data = self:GetParent().data
    local material = data and data.kind == "material" and data.material
    if not (material and material.source) then
        return
    end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if material.expanded then
        GameTooltip:SetText("Crafting these", 1, 1, 1)
        GameTooltip:AddLine("Click to count them as something to buy or collect instead.", 1, 0.82, 0, true)
    else
        GameTooltip:SetText("Craft these instead", 1, 1, 1)
        GameTooltip:AddLine("Click to show, and track, the materials for crafting what you are short of.",
            1, 0.82, 0, true)
    end
    GameTooltip:AddLine(CrafterText(material.source), 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

local function RowOnEnter(self)
    local data = self.data
    if not data then
        return
    end

    if data.kind == "material" or data.kind == "location" then
        local material = data.material
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetItemByID then
            GameTooltip:SetItemByID(material.key)
        else
            GameTooltip:SetHyperlink("item:" .. material.key)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(("Makelist: need %d, have %d"):format(material.need, material.owned), 0.4, 0.8, 1)
        if #material.usedBy > 0 then
            if material.direct > 0 then
                GameTooltip:AddLine(("%d for the recipes on the list"):format(material.direct), 0.8, 0.8, 0.8)
            end
            for _, use in ipairs(material.usedBy) do
                GameTooltip:AddLine(("%d to craft %s"):format(use.amount, use.material.name), 0.8, 0.8, 0.8)
            end
        end
        if material.source then
            GameTooltip:AddLine(CrafterText(material.source), 0.6, 0.6, 0.6, true)
        end
        GameTooltip:AddLine("Shift-click to link it in chat", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    elseif data.kind == "recipe" then
        local entry = data.recipe.entry
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(entry.name, 1, 1, 1)
        GameTooltip:AddLine(("To craft: %d   Possible from %s now: %d"):format(entry.count, TheirBags(),
            data.recipe.canMake), 1, 0.82, 0)
        for _, reagent in ipairs(entry.reagents) do
            local itemID = reagent.items[1]
            GameTooltip:AddDoubleLine(ns.ItemInfo(itemID) or ("Item " .. itemID),
                ("%d"):format(reagent.qty * entry.count), 0.9, 0.9, 0.9, 0.9, 0.9, 0.9)
        end
        if entry.addedBy then
            GameTooltip:AddLine("Added by " .. entry.addedBy, 0.6, 0.6, 0.6)
        end
        GameTooltip:AddLine("Click to open it in the profession window", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    elseif data.kind == "header" then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Click to fold or unfold", 1, 1, 1)
        GameTooltip:Show()
    end
end

local function RowOnClick(self)
    local data = self.data
    if not data then
        return
    end

    if data.kind == "header" then
        local collapsed = ns.db.window.collapsed
        collapsed[data.section] = not collapsed[data.section] or nil
        ns.Refresh()
    elseif data.kind == "recipe" then
        local id = data.recipe.entry.id
        if IsShiftKeyDown() then
            InsertLink(C_TradeSkillUI and ns.Try(C_TradeSkillUI.GetRecipeLink, id))
        elseif C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then
            ns.Try(C_TradeSkillUI.OpenRecipe, id)
        end
    elseif IsShiftKeyDown() then
        local _, link = ns.ItemInfo(data.material.key)
        InsertLink(link)
    end
end

-- A small button that is just one dim character, with a box only while the mouse is on it.
local function TextButton(parent, size, label)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(size, size)

    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 1, 1, 0.25)

    button.label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.label:SetText(label)
    button.label:SetTextColor(0.75, 0.75, 0.75)
    return button
end

-- One of the buttons at the end of a recipe row. onClick gets the row's recipe entry.
local function SmallButton(parent, label, tooltip, onClick)
    local button = TextButton(parent, 16, label)

    button:SetScript("OnClick", function(self)
        local data = self:GetParent().data
        if data and data.kind == "recipe" then
            onClick(data.recipe.entry)
        end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(tooltip, 1, 1, 1)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", HideTooltip)
    return button
end

local function CreateRow()
    local row = CreateFrame("Button", nil, child)
    row:RegisterForClicks("LeftButtonUp")

    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 1, 1, 0.08)

    -- material rows a known recipe can make start with a button that opens their own materials
    row.toggle = TextButton(row, 14, "+")
    row.toggle:SetScript("OnClick", function(self)
        local data = self:GetParent().data
        if data and data.kind == "material" then
            ns.ToggleCraft(data.material.key)
        end
    end)
    row.toggle:SetScript("OnEnter", ToggleOnEnter)
    row.toggle:SetScript("OnLeave", HideTooltip)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)

    row.right = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.right:SetJustifyH("RIGHT")

    -- recipe rows end with: [-] amount [+] [x]
    row.remove = SmallButton(row, "x", "Remove from the list", function(entry)
        ns.RemoveRecipe(entry.id)
    end)
    row.remove:SetPoint("RIGHT", row, "RIGHT", -2, 0)

    row.plus = SmallButton(row, "+", "Craft one more (Shift: five more)", function(entry)
        ns.ChangeCount(entry.id, IsShiftKeyDown() and 5 or 1)
    end)
    row.plus:SetPoint("RIGHT", row.remove, "LEFT", -6, 0)

    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.count:SetWidth(28)
    row.count:SetJustifyH("CENTER")
    row.count:SetPoint("RIGHT", row.plus, "LEFT", -1, 0)

    row.minus = SmallButton(row, "-", "Craft one fewer (Shift: five fewer)", function(entry)
        ns.ChangeCount(entry.id, IsShiftKeyDown() and -5 or -1)
    end)
    row.minus:SetPoint("RIGHT", row.count, "LEFT", -1, 0)

    row:SetScript("OnClick", RowOnClick)
    row:SetScript("OnEnter", RowOnEnter)
    row:SetScript("OnLeave", HideTooltip)
    DragsWindow(row)
    return row
end

local function SetupRow(row, data)
    local kind = data.kind
    row.data = data
    row:SetHeight(ROW_H[kind])

    row.icon:SetShown(kind == "recipe" or kind == "material")
    row.right:SetShown(kind == "header" or kind == "material")
    row.count:SetShown(kind == "recipe")
    row.minus:SetShown(kind == "recipe")
    row.plus:SetShown(kind == "recipe")
    row.remove:SetShown(kind == "recipe")
    row.toggle:SetShown(kind == "material" and data.material.source ~= nil)

    row.text:ClearAllPoints()
    row.right:ClearAllPoints()

    -- Icons sit right of the arrow's gutter; each level of the crafting tree steps further in.
    local left = 2 + (data.depth or 0) * INDENT
    row.toggle:ClearAllPoints()
    row.toggle:SetPoint("LEFT", row, "LEFT", left, 0)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", left + GUTTER, 0)

    if kind == "header" then
        row.right:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        row.text:SetPoint("LEFT", row, "LEFT", 4, 0)
        row.text:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
        row.text:SetText((ns.db.window.collapsed[data.section] and "+ " or "- ") .. data.text)
        row.text:SetTextColor(1, 0.82, 0)
        row.right:SetText(data.right)
        row.right:SetTextColor(1, 0.82, 0)
    elseif kind == "recipe" then
        local entry = data.recipe.entry
        row.icon:SetTexture(ns.RecipeIcon(entry) or QUESTION_MARK)
        row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
        row.text:SetPoint("RIGHT", row.minus, "LEFT", -4, 0)
        row.text:SetText(entry.name)
        row.text:SetTextColor(1, 1, 1)
        row.count:SetText(("%d"):format(entry.count))
        if data.recipe.canMake >= entry.count then
            row.count:SetTextColor(0.33, 1, 0.33)
        else
            row.count:SetTextColor(1, 1, 1)
        end
    elseif kind == "material" then
        local material = data.material
        row.toggle.label:SetText(material.expanded and "-" or "+")
        row.icon:SetTexture(material.icon or QUESTION_MARK)
        row.right:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
        row.text:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
        row.text:SetText(material.name)
        row.text:SetTextColor(1, 1, 1)
        row.right:SetText(Colored(COLOR[material.status], ("%d/%d"):format(material.owned, material.need)))
        row.right:SetTextColor(1, 1, 1)
    else
        -- lines about a material start under its name
        row.text:SetPoint("LEFT", row, "LEFT", left + GUTTER + 20, 0)
        row.text:SetPoint("RIGHT", row, "RIGHT", -4, 0)
        row.text:SetText(data.text)
        row.text:SetTextColor(0.8, 0.8, 0.8)
    end
end

------------------------------------------------------------
-- Refresh
------------------------------------------------------------
function ns.Refresh()
    if not frame or not frame:IsShown() then
        return
    end

    local model = ns.BuildModel()
    seenAs = model.away and (ns.CharacterLabel(model.character)) or nil
    local display = BuildDisplay(model)

    local y = 0
    for i, data in ipairs(display) do
        local row = rows[i]
        if not row then
            row = CreateRow()
            rows[i] = row
        end
        SetupRow(row, data)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        row:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -y)
        row:Show()
        y = y + ROW_H[data.kind]
    end
    for i = #display + 1, #rows do
        rows[i].data = nil
        rows[i]:Hide()
    end

    contentHeight = y
    child:SetHeight(math.max(1, y))
    SetScroll(scroll:GetVerticalScroll())

    frame.background:SetColorTexture(0, 0, 0, BackgroundAlpha())
    frame.listButton.text:SetText(HeaderText(model.list))
    frame.footer:SetText(FooterText(model))
    frame.empty:SetText(EmptyText())
    frame.empty:SetShown(#display == 0)
    frame.grip:SetShown(not ns.db.settings.locked)
end

------------------------------------------------------------
-- The panel
------------------------------------------------------------
function ns.CreateWindow()
    if frame then
        return
    end
    local window = ns.db.window

    frame = CreateFrame("Frame", "MakelistFrame", UIParent)
    ns.frame = frame
    frame:SetSize(Clamp(tonumber(window.width) or DEFAULT_W, MIN_W, MAX_W),
        Clamp(tonumber(window.height) or DEFAULT_H, MIN_H, MAX_H))
    frame:SetFrameStrata("LOW") -- with the rest of the screen's overlays, under real windows
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif frame.SetMinResize then
        frame:SetMinResize(MIN_W, MIN_H)
        frame:SetMaxResize(MAX_W, MAX_H)
    end
    if frame.SetDontSavePosition then
        frame:SetDontSavePosition(true) -- the position is kept in MakelistDB instead
    end
    frame:EnableMouse(true)
    DragsWindow(frame)

    -- one flat, see-through shade behind the text; no border
    frame.background = frame:CreateTexture(nil, "BACKGROUND")
    frame.background:SetAllPoints()
    frame.background:SetColorTexture(0, 0, 0, BackgroundAlpha())

    local placed = false
    if type(window.point) == "string" then
        placed = pcall(frame.SetPoint, frame, window.point, UIParent, window.relativePoint or window.point,
            tonumber(window.x) or 0, tonumber(window.y) or 0)
    end
    if not placed then
        PlaceDefault()
    end

    -- header: the list's name, which opens the list menu. Options and hide show on mouse-over.
    local close = TextButton(frame, 16, "x")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -5)
    close:SetScript("OnClick", function()
        GameTooltip:Hide()
        ns.ShowWindow(false)
    end)
    close:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Hide", 1, 1, 1)
        GameTooltip:AddLine("/mk shows it again", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    close:SetScript("OnLeave", HideTooltip)
    hoverControls[#hoverControls + 1] = close

    local options = CreateFrame("Button", nil, frame)
    options:SetSize(14, 14)
    options:SetPoint("RIGHT", close, "LEFT", -4, 0)
    hoverControls[#hoverControls + 1] = options
    options:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
    options:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton", "ADD")
    options:SetScript("OnClick", function(self)
        GameTooltip:Hide()
        ns.ShowSettingsMenu(self)
    end)
    options:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Options", 1, 1, 1)
        GameTooltip:Show()
    end)
    options:SetScript("OnLeave", HideTooltip)

    local listButton = CreateFrame("Button", nil, frame)
    listButton:SetHeight(18)
    listButton:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD - 2, -4)
    listButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -HEADER_CONTROLS_W, -4)
    local listHighlight = listButton:CreateTexture(nil, "HIGHLIGHT")
    listHighlight:SetAllPoints()
    listHighlight:SetColorTexture(1, 1, 1, 0.12)
    listButton.text = listButton:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    listButton.text:SetPoint("LEFT", listButton, "LEFT", 4, 0)
    listButton.text:SetPoint("RIGHT", listButton, "RIGHT", -4, 0)
    listButton.text:SetJustifyH("LEFT")
    listButton.text:SetWordWrap(false)
    listButton:SetScript("OnClick", function(self)
        GameTooltip:Hide()
        ns.ShowListMenu(self)
    end)
    listButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Makelist", 1, 1, 1)
        GameTooltip:AddLine("Click to switch, add or manage lists", 1, 0.82, 0)
        local attachedTo = ns.ActiveList().character
        if attachedTo then
            GameTooltip:AddLine(("Attached to %s: always shown as that character sees it, whoever you are playing")
                :format((ns.CharacterLabel(attachedTo))), 0.6, 0.6, 0.6, true)
        end
        GameTooltip:Show()
    end)
    listButton:SetScript("OnLeave", HideTooltip)
    DragsWindow(listButton)
    frame.listButton = listButton

    -- the scrolling rows
    scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -TITLE_H)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD - SCROLLBAR_W, FOOTER_H)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        SetScroll(self:GetVerticalScroll() - delta * WHEEL_STEP)
    end)

    child = CreateFrame("Frame", nil, scroll)
    child:SetSize(ViewSize(), 1)
    scroll:SetScrollChild(child)

    thumb = frame:CreateTexture(nil, "OVERLAY")
    thumb:SetWidth(3)
    thumb:SetColorTexture(1, 1, 1, 0.3)
    thumb:Hide()

    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 4, -TITLE_H - 6)
    frame.empty:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD - 4, -TITLE_H - 6)
    frame.empty:SetJustifyH("LEFT")

    -- footer: totals, and the corner that resizes the panel (shown on mouse-over, unless locked)
    local grip = CreateFrame("Button", nil, frame)
    hoverControls[#hoverControls + 1] = grip
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function()
        frame:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        SavePlacement()
    end)
    frame.grip = grip

    frame.footer = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD + 2, 6)
    frame.footer:SetPoint("RIGHT", grip, "LEFT", -4, 0)
    frame.footer:SetJustifyH("LEFT")
    frame.footer:SetWordWrap(false)

    frame:SetScript("OnSizeChanged", function()
        child:SetWidth((ViewSize()))
        SetScroll(scroll:GetVerticalScroll())
    end)
    frame:SetScript("OnShow", function()
        hovered = nil -- look again at where the mouse is
        ns.Refresh()
    end)
    frame:SetScript("OnUpdate", CheckHover)
    ShowControls(false)

    frame:SetShown(window.shown ~= false)
end

function ns.ShowWindow(show)
    ns.db.window.shown = show and true or false
    if frame then
        frame:SetShown(show)
        ns.Refresh()
    end
end

function ns.ToggleWindow()
    ns.ShowWindow(ns.db.window.shown == false)
end

function ns.ResetWindow()
    local window = ns.db.window
    window.point, window.relativePoint, window.x, window.y = nil, nil, nil, nil
    window.width, window.height = nil, nil
    if frame then
        frame:SetSize(DEFAULT_W, DEFAULT_H)
        PlaceDefault()
    end
    ns.ShowWindow(true)
end
