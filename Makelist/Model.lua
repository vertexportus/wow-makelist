-- Makelist: turns the current list into what the window shows.
local _, ns = ...

local STATUS_ORDER = { missing = 1, fetch = 2, craft = 3, ready = 4 }

-- A material set to be crafted adds its own materials to what is needed, which can change how
-- many of another crafted material are short, and so on down the tree. The needs are worked out
-- again until they stop changing; this bounds that, in case saved data describes a circle.
local MAX_PASSES = 12

-- Works out, for the current list, every material needed and where it stands. All of it is from
-- the side of the list's character: the one the list is attached to, else the one being played.
--
-- model.character   that character's "Name-Realm"
-- model.away        true when that isn't the character being played
-- model.recipes     { { entry = recipe entry, canMake = crafts possible from that character's bags }, ... }
-- model.materials   the materials the list's recipes use directly, sorted by status, then name
-- model.sections    how many of those are in each status
-- model.counts      every material needed, anywhere in the tree, per status (crafted ones under "craft")
-- model.totalCrafts crafts on the list
--
-- A material has
--   key       item ID that names it
--   items     interchangeable item IDs counted together
--   direct    how many the list's recipes need
--   need      how many are needed in all, including for materials being crafted
--   usedBy    { { material = parent, amount = n }, ... } the crafted materials it is needed for
--   loc       where it is (see ns.GetLocations)
--   owned     how many count as owned, following the settings
--   planned   how many the recipes on the list will make
--   source    the recipe that makes it, when one is known (see ns.CraftSource)
--   expanded  the player chose to craft it rather than obtain it
--   toCraft   how many are to be crafted (0 unless expanded and short)
--   crafts    how many crafts that takes
--   children  { { material = child, amount = n }, ... } what those crafts need; nil when nothing is crafted
--   missing   how many are left to buy or collect (0 for a crafted material: its children carry that)
--   status    "ready"    enough in the list's character's bags
--             "fetch"    owned, but some of it is in the bank, the mail, on other characters or in a guild bank
--             "craft"    the shortfall is crafted, and nothing under it is missing or away
--             "missing"  some of it, or of what it is crafted from, must be bought or collected
function ns.BuildModel()
    local list = ns.ActiveList()
    local settings = ns.db.settings
    local expanded = list.expanded
    local character, away = ns.ListCharacter(list)
    local model = {
        list = list,
        character = character,
        away = away,
        recipes = {},
        materials = {},
        sections = { missing = 0, fetch = 0, craft = 0, ready = 0 },
        counts = { missing = 0, fetch = 0, craft = 0, ready = 0 },
        totalCrafts = 0,
    }

    local byKey = {}  -- naming item ID -> material
    local all = {}    -- every material, in the order it was first needed
    local planned = {} -- item ID -> how many the list's recipes will make

    local function Material(key)
        local material = byKey[key]
        if not material then
            material = { key = key, items = { key }, known = { [key] = true }, direct = 0, need = 0 }
            byKey[key] = material
            all[#all + 1] = material
        end
        return material
    end

    -- What the recipes on the list need and make.
    for _, entry in ipairs(list.recipes) do
        model.totalCrafts = model.totalCrafts + entry.count
        if entry.output then
            planned[entry.output] = (planned[entry.output] or 0) + entry.count * (entry.perCraft or 1)
        end
        for _, reagent in ipairs(entry.reagents) do
            local material = Material(reagent.items[1])
            for _, itemID in ipairs(reagent.items) do
                if not material.known[itemID] then
                    material.known[itemID] = true
                    material.items[#material.items + 1] = itemID
                end
            end
            material.direct = material.direct + reagent.qty * entry.count
        end
    end

    -- Where a material is and whether it can be crafted. Looked up once, when first needed.
    local function Stock(material)
        if material.loc then
            return
        end
        local loc = ns.GetLocations(material.items, character)
        material.loc = loc
        material.owned = loc.bags + loc.bank + loc.mail + loc.warband
            + (settings.countAlts and loc.altsTotal or 0)
            + (settings.countGuild and loc.guildTotal or 0)
        material.planned = 0
        for _, itemID in ipairs(material.items) do
            material.planned = material.planned + (planned[itemID] or 0)
        end
        material.source = ns.CraftSource(material.key, character)
        material.expanded = material.source ~= nil and expanded[material.key] == true
    end

    -- Needs, including what crafted materials need in turn.
    local need = {}
    for _, material in ipairs(all) do
        need[material.key] = material.direct
    end
    for _ = 1, MAX_PASSES do
        local nextNeed = {}
        for _, material in ipairs(all) do
            nextNeed[material.key] = material.direct
            material.toCraft, material.crafts, material.children, material.usedBy = 0, 0, nil, {}
        end

        local index = 1
        while index <= #all do -- crafted materials add their own materials to the end as they go
            local material = all[index]
            Stock(material)
            if material.expanded then
                local short = math.max(0, (need[material.key] or 0) - material.owned - material.planned)
                if short > 0 then
                    local crafts = math.ceil(short / material.source.perCraft)
                    material.toCraft, material.crafts, material.children = short, crafts, {}
                    for _, reagent in ipairs(material.source.reagents) do
                        local child = Material(reagent.item)
                        if not child.usedBy then
                            child.toCraft, child.crafts, child.usedBy = 0, 0, {}
                        end
                        local amount = reagent.qty * crafts
                        nextNeed[child.key] = (nextNeed[child.key] or child.direct) + amount
                        material.children[#material.children + 1] = { material = child, amount = amount }
                        child.usedBy[#child.usedBy + 1] = { material = material, amount = amount }
                    end
                end
            end
            index = index + 1
        end

        local changed = false
        for _, material in ipairs(all) do
            if nextNeed[material.key] ~= need[material.key] then
                changed = true
            end
        end
        need = nextNeed
        if not changed then
            break
        end
    end

    -- A crafted material is as far along as the least ready thing under it.
    local resolving = {}
    local function Resolve(material)
        if material.status then
            return material.status
        end
        local loc = material.loc
        local status

        if material.children and not resolving[material.key] then
            resolving[material.key] = true
            local worst = "ready"
            for _, child in ipairs(material.children) do
                local childStatus = Resolve(child.material)
                if STATUS_ORDER[childStatus] < STATUS_ORDER[worst] then
                    worst = childStatus
                end
            end
            resolving[material.key] = nil

            material.missing = 0
            local fromStock = math.min(material.need, material.owned)
            if worst == "missing" then
                status = "missing"
            elseif worst == "fetch" or loc.bags < fromStock then
                status = "fetch"
            else
                status = "craft"
            end
        else
            material.missing = math.max(0, material.need - material.owned - material.planned)
            if loc.bags >= material.need then
                status = "ready"
            elseif material.missing > 0 then
                status = "missing"
            elseif material.owned >= material.need then
                status = "fetch"
            else
                status = "craft"
            end
        end

        material.status = status
        return status
    end

    for _, material in ipairs(all) do
        material.need = need[material.key] or 0
    end
    for _, material in ipairs(all) do
        if material.need > 0 then
            material.name = ns.ItemInfo(material.key) or ("Item " .. material.key)
            material.icon = ns.ItemIcon(material.key)
            Resolve(material)

            local counted = material.children and "craft" or material.status
            model.counts[counted] = model.counts[counted] + 1
            if material.direct > 0 then
                model.materials[#model.materials + 1] = material
                model.sections[material.status] = model.sections[material.status] + 1
            end
        end
    end

    table.sort(model.materials, function(a, b)
        if a.status ~= b.status then
            return STATUS_ORDER[a.status] < STATUS_ORDER[b.status]
        end
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.key < b.key
    end)

    for _, entry in ipairs(list.recipes) do
        local canMake
        for _, reagent in ipairs(entry.reagents) do
            local material = byKey[reagent.items[1]]
            local crafts = math.floor(material.loc.bags / reagent.qty)
            if not canMake or crafts < canMake then
                canMake = crafts
            end
        end
        model.recipes[#model.recipes + 1] = { entry = entry, canMake = canMake or 0 }
    end

    return model
end
