-- Makelist: which recipe makes which item, so a material can be broken down into its own materials.
--
-- The game has no "what makes this item" lookup, so the addon remembers every recipe it sees:
-- all recipes of a profession when its window opens, and each recipe added to a list.
--
-- MakelistDB.crafts[itemID][recipeID] = {
--   n  = items made per craft,
--   r  = { itemID, quantity, itemID, quantity, ... }   the reagents,
--   by = { ["Name-Realm"] = true, ... }                characters seen to know the recipe,
-- }                                                    named as ns.CharacterKey names them
local _, ns = ...

local SCAN_DELAY = 1     -- seconds after the profession window opens
local SCAN_RETRIES = 4   -- the recipe list can take a moment to arrive

local function ValidRecord(record)
    return type(record) == "table" and type(record.r) == "table" and #record.r >= 2 and #record.r % 2 == 0
        and type(record.n) == "number" and record.n >= 1 and type(record.by) == "table"
end

-- Earlier versions named characters themselves, which on some clients left out the realm or part
-- of the name. This renames what the character being played is recorded to know to the name
-- Syndicator uses, once Syndicator has one for it.
function ns.AdoptCharacterKey()
    local key, former = ns.CharacterKey(), ns.FormerCharacterKey()
    if key == former then
        return
    end
    for _, byRecipe in pairs(ns.db.crafts) do
        if type(byRecipe) == "table" then
            for _, record in pairs(byRecipe) do
                if type(record) == "table" and type(record.by) == "table" and record.by[former] then
                    record.by[former] = nil
                    record.by[key] = true
                end
            end
        end
    end
end

-- Remembers a recipe read with ns.ReadRecipe.
-- learned: true or false when it is known whether this character has it, nil when it isn't.
function ns.RememberRecipe(entry, learned)
    if not entry.output or #entry.reagents == 0 then
        return
    end
    local crafts = ns.db.crafts
    if type(crafts[entry.output]) ~= "table" then
        crafts[entry.output] = {}
    end
    local record = crafts[entry.output][entry.id]
    if not ValidRecord(record) then
        record = { by = {} }
        crafts[entry.output][entry.id] = record
    end

    record.n = entry.perCraft
    record.r = {}
    for _, reagent in ipairs(entry.reagents) do
        record.r[#record.r + 1] = reagent.items[1]
        record.r[#record.r + 1] = reagent.qty
    end
    if learned ~= nil then
        record.by[ns.FormerCharacterKey()] = nil -- the name an earlier version used for this character
        record.by[ns.CharacterKey()] = learned and true or nil
    end
end

-- The recipe to use for making an item, or nil when none has been seen. character is the
-- "Name-Realm" it is chosen for: the character being played when left out.
-- A recipe that character knows wins, then one another character knows, then the lowest ID.
--   id, perCraft, reagents = { { item = itemID, qty = n }, ... }
--   learned   that character knows it
--   crafters  { "Name-Realm", ... } every character seen to know it
function ns.CraftSource(itemID, character)
    local byRecipe = ns.db.crafts[itemID]
    if type(byRecipe) ~= "table" then
        return nil
    end

    local me = character or ns.CharacterKey()
    local best, bestRank
    for recipeID, record in pairs(byRecipe) do
        if type(recipeID) == "number" and ValidRecord(record) then
            local rank = record.by[me] and 1 or (next(record.by) and 2 or 3)
            if not best or rank < bestRank or (rank == bestRank and recipeID < best) then
                best, bestRank = recipeID, rank
            end
        end
    end
    if not best then
        return nil
    end

    local record = byRecipe[best]
    local source = { id = best, perCraft = record.n, reagents = {}, learned = record.by[me] == true, crafters = {} }
    for i = 1, #record.r, 2 do
        source.reagents[#source.reagents + 1] = { item = record.r[i], qty = record.r[i + 1] }
    end
    for character in pairs(record.by) do
        source.crafters[#source.crafters + 1] = character
    end
    table.sort(source.crafters)
    return source
end

------------------------------------------------------------
-- Reading the open profession
------------------------------------------------------------
-- Remembers every recipe of the profession window that is open.
-- Returns how many it remembered, or nil when the recipe list isn't available (yet).
local function ScanProfession()
    local api = C_TradeSkillUI
    if not (api and api.GetAllRecipeIDs and api.GetRecipeInfo) then
        return nil
    end
    local ids = ns.Try(api.GetAllRecipeIDs)
    if type(ids) ~= "table" or #ids == 0 then
        return nil
    end

    -- Someone else's linked profession shows what they know, not what this character knows.
    local own = not ns.Try(api.IsTradeSkillLinked) and not ns.Try(api.IsTradeSkillGuild)

    local remembered = 0
    for _, recipeID in ipairs(ids) do
        local entry = ns.ReadRecipe(recipeID)
        if entry and entry.output and #entry.reagents > 0 then
            local learned
            if own then
                local info = ns.Try(api.GetRecipeInfo, recipeID)
                learned = type(info) == "table" and info.learned == true
            end
            ns.RememberRecipe(entry, learned)
            remembered = remembered + 1
        end
    end
    return remembered
end

local scanQueued = false

-- Scans shortly after the profession window opens or changes, trying again while it is still loading.
function ns.QueueScan()
    if scanQueued then
        return
    end
    scanQueued = true

    local function Attempt(triesLeft)
        C_Timer.After(SCAN_DELAY, function()
            local remembered = ScanProfession()
            if remembered == nil and triesLeft > 1 then
                Attempt(triesLeft - 1)
                return
            end
            scanQueued = false
            if remembered and remembered > 0 then
                ns.Refresh() -- materials that can now be broken down get their arrow
            end
        end)
    end
    Attempt(SCAN_RETRIES)
end
