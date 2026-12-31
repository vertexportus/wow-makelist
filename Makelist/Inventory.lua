-- Makelist: which characters there are and where items are, according to Syndicator.
local _, ns = ...

local function API()
    return Syndicator and Syndicator.API
end

-- Syndicator loads its data a little after login; until then every count is zero.
function ns.InventoryReady()
    local api = API()
    return api ~= nil and ns.Try(api.IsReady) == true
end

------------------------------------------------------------
-- Characters
------------------------------------------------------------
-- A character goes by the name Syndicator gives it, "Name-Realm", so that a name this addon
-- saves matches what Syndicator reports for that character.

-- How this addon named the character being played before it used Syndicator's name.
function ns.FormerCharacterKey()
    return (UnitName("player") or "?") .. "-" .. (ns.Try(GetNormalizedRealmName) or "")
end

-- The character being played.
function ns.CharacterKey()
    local api = API()
    local key = api and ns.Try(api.GetCurrentCharacter)
    if type(key) == "string" and key ~= "" then
        return key
    end
    return ns.FormerCharacterKey() -- Syndicator hasn't named it yet
end

-- What Syndicator knows about a character:
--   key, name, realm    its "Name-Realm" and the two parts of that
--   className, faction  as the game names them; nil when not known
--   known               Syndicator has data for it
--   hidden              its items are hidden in Syndicator, which then reports none of them
function ns.CharacterInfo(key)
    local api = API()
    local data = api and ns.Try(api.GetByCharacterFullName, key)
    local details = type(data) == "table" and type(data.details) == "table" and data.details or {}
    local name, realm = key:match("^(.*)%-([^-]*)$")
    return {
        key = key,
        name = type(details.character) == "string" and details.character or name or key,
        realm = type(details.realmNormalized) == "string" and details.realmNormalized or realm or "",
        className = details.className,
        faction = details.faction,
        known = type(data) == "table",
        hidden = details.hidden == true or (type(details.show) == "table" and details.show.inventory == false),
    }
end

-- The name to show for a character, and its class. The realm is left out when it is the realm of
-- the character being played.
function ns.CharacterLabel(key)
    local info = ns.CharacterInfo(key)
    if info.realm == "" or info.realm == ns.CharacterInfo(ns.CharacterKey()).realm then
        return info.name, info.className
    end
    return info.name .. "-" .. info.realm, info.className
end

-- The characters Syndicator reports items for, by name: { ns.CharacterInfo, ... }.
function ns.KnownCharacters()
    local api = API()
    local keys = api and ns.Try(api.GetAllCharacters)
    local characters = {}
    if type(keys) == "table" then
        for _, key in pairs(keys) do
            if type(key) == "string" then
                local info = ns.CharacterInfo(key)
                if not info.hidden then
                    characters[#characters + 1] = info
                end
            end
        end
    end
    table.sort(characters, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.key < b.key
    end)
    return characters
end

------------------------------------------------------------
-- Items
------------------------------------------------------------
-- Where the given items are, as one character sees it: viewer, a "Name-Realm", or the character
-- being played when it is left out. itemIDs are interchangeable items, counted together.
--   bags, bank, mail     on that character
--   alts                 { { label, className, bags, bank, mail, total }, ... } most first: every
--                        other character, which includes the one being played when that is another
--   altsTotal            everything on those characters (bags, bank and mail)
--   guilds               { { label, count }, ... }
--   guildTotal           everything in guild banks
--   warband              in the account-wide bank, where the client has one
--   auctions             listed for sale by any character; never counted as owned
function ns.GetLocations(itemIDs, viewer)
    local settings = ns.db.settings
    local loc = {
        bags = 0, bank = 0, mail = 0,
        alts = {}, altsTotal = 0,
        guilds = {}, guildTotal = 0,
        warband = 0,
        auctions = 0,
    }

    local api = API()
    if not (api and api.GetInventoryInfoByItemID) then
        return loc
    end

    local me = ns.CharacterKey()
    viewer = viewer or me
    local view = ns.CharacterInfo(viewer)

    -- Syndicator applies the realm and faction limits from the side of the character being played.
    -- Where the viewer is on another realm or faction, everything is asked for and the limit is
    -- applied here instead, from the viewer's side.
    local realmOnly, factionOnly = settings.thisRealmOnly, settings.sameFactionOnly
    local keepRealm, keepFaction
    if viewer ~= me then
        local mine = ns.CharacterInfo(me)
        if realmOnly and view.realm ~= mine.realm then
            realmOnly, keepRealm = false, view.realm
        end
        if factionOnly and view.faction ~= mine.faction then
            factionOnly, keepFaction = false, view.faction
        end
    end

    -- Whether a character or guild is within the limits applied here. lookup is the Syndicator
    -- call that returns its data; one whose faction isn't known is kept.
    local function Within(full, realm, lookup)
        if keepRealm and realm ~= keepRealm then
            return false
        end
        if keepFaction then
            local data = ns.Try(lookup, full)
            local faction = type(data) == "table" and type(data.details) == "table" and data.details.faction
            if faction and faction ~= keepFaction then
                return false
            end
        end
        return true
    end

    local altsByName, guildsByName = {}, {}

    for _, itemID in ipairs(itemIDs) do
        local info = ns.Try(api.GetInventoryInfoByItemID, itemID, realmOnly, factionOnly)
        if type(info) == "table" then
            for _, character in ipairs(info.characters or {}) do
                local name = tostring(character.character)
                local realm = character.realmNormalized or ""
                local full = name .. "-" .. realm
                local bags, bank, mail = character.bags or 0, character.bank or 0, character.mail or 0
                loc.auctions = loc.auctions + (character.auctions or 0)

                if full == viewer then
                    loc.bags = loc.bags + bags
                    loc.bank = loc.bank + bank
                    loc.mail = loc.mail + mail
                elseif Within(full, realm, api.GetByCharacterFullName) then
                    local alt = altsByName[full]
                    if not alt then
                        alt = {
                            label = (realm == "" or realm == view.realm) and name or full,
                            className = character.className,
                            bags = 0, bank = 0, mail = 0, total = 0,
                        }
                        altsByName[full] = alt
                        loc.alts[#loc.alts + 1] = alt
                    end
                    alt.bags = alt.bags + bags
                    alt.bank = alt.bank + bank
                    alt.mail = alt.mail + mail
                    alt.total = alt.total + bags + bank + mail
                    loc.altsTotal = loc.altsTotal + bags + bank + mail
                end
            end

            for _, guild in ipairs(info.guilds or {}) do
                local name = tostring(guild.guild)
                local realm = guild.realmNormalized or ""
                local full = name .. "-" .. realm
                if Within(full, realm, api.GetByGuildFullName) then
                    local count = guild.bank or 0
                    local entry = guildsByName[full]
                    if not entry then
                        entry = { label = (realm == "" or realm == view.realm) and name or full, count = 0 }
                        guildsByName[full] = entry
                        loc.guilds[#loc.guilds + 1] = entry
                    end
                    entry.count = entry.count + count
                    loc.guildTotal = loc.guildTotal + count
                end
            end

            local warband = type(info.warband) == "table" and info.warband[1]
            if type(warband) == "number" then
                loc.warband = loc.warband + warband
            end
        end
    end

    table.sort(loc.alts, function(a, b)
        if a.total ~= b.total then
            return a.total > b.total
        end
        return a.label < b.label
    end)
    return loc
end

-- Refreshes the window whenever Syndicator sees items move.
function ns.WatchInventory()
    local registry = Syndicator and Syndicator.CallbackRegistry
    if not (registry and registry.RegisterCallback) then
        return
    end
    local events = {
        "Ready",
        "BagCacheUpdate",
        "MailCacheUpdate",
        "GuildCacheUpdate",
        "WarbandBankCacheUpdate",
        "AuctionsCacheUpdate",
        "CharacterDeleted",
        "GuildDeleted",
    }
    for _, event in ipairs(events) do
        -- pcall: another Syndicator version may not have every one of these
        pcall(registry.RegisterCallback, registry, event, ns.RequestRefresh, ns)
    end
end
