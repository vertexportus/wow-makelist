-- Craftlist: where items are, according to Syndicator.
local _, ns = ...

local function API()
    return Syndicator and Syndicator.API
end

-- Syndicator loads its data a little after login; until then every count is zero.
function ns.InventoryReady()
    local api = API()
    return api ~= nil and ns.Try(api.IsReady) == true
end

-- "Name-Realm" of this character as Syndicator stores it, and the realm part alone.
local function CurrentCharacter()
    local api = API()
    local full = api and ns.Try(api.GetCurrentCharacter)
    if type(full) ~= "string" then
        full = (UnitName("player") or "") .. "-" .. (ns.Try(GetNormalizedRealmName) or "")
    end
    return full, full:match("^[^-]*%-(.*)$")
end

-- Where the given items are. itemIDs are interchangeable items, counted together.
--   bags, bank, mail     on this character
--   alts                 { { label, className, bags, bank, mail, total }, ... } most first
--   altsTotal            everything on other characters (bags, bank and mail)
--   guilds               { { label, count }, ... }
--   guildTotal           everything in guild banks
--   warband              in the account-wide bank, where the client has one
--   auctions             listed for sale by any character; never counted as owned
function ns.GetLocations(itemIDs)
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

    local me, myRealm = CurrentCharacter()
    local altsByName, guildsByName = {}, {}

    for _, itemID in ipairs(itemIDs) do
        local info = ns.Try(api.GetInventoryInfoByItemID, itemID, settings.thisRealmOnly, settings.sameFactionOnly)
        if type(info) == "table" then
            for _, character in ipairs(info.characters or {}) do
                local name = tostring(character.character)
                local realm = character.realmNormalized or ""
                local full = name .. "-" .. realm
                local bags, bank, mail = character.bags or 0, character.bank or 0, character.mail or 0
                loc.auctions = loc.auctions + (character.auctions or 0)

                if full == me then
                    loc.bags = loc.bags + bags
                    loc.bank = loc.bank + bank
                    loc.mail = loc.mail + mail
                else
                    local alt = altsByName[full]
                    if not alt then
                        alt = {
                            label = (realm == "" or realm == myRealm) and name or full,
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
                local count = guild.bank or 0
                local entry = guildsByName[full]
                if not entry then
                    entry = { label = (realm == "" or realm == myRealm) and name or full, count = 0 }
                    guildsByName[full] = entry
                    loc.guilds[#loc.guilds + 1] = entry
                end
                entry.count = entry.count + count
                loc.guildTotal = loc.guildTotal + count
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
