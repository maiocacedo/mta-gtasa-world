-- luacheck: globals GtasaProfileLogic
GtasaProfileLogic = GtasaProfileLogic or {}
local M = GtasaProfileLogic

M.MAX_MONEY = 99999999

M.STAT_WHITELIST = {
    21, 22, 23, 24, 225,
    69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79,
    160, 223, 229, 230,
}
M.STAT_IDS = M.STAT_WHITELIST

local SORTED_STAT_IDS = {
    21, 22, 23, 24,
    69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79,
    160, 223, 225, 229, 230,
}

local VALID_STAT_IDS = {}
for i = 1, #M.STAT_WHITELIST do
    VALID_STAT_IDS[M.STAT_WHITELIST[i]] = true
end

M.DEFAULT_PROFILE = {
    x = 2495.3,
    y = -1688.2,
    z = 13.5,
    rot = 0,
    interior = 0,
    dimension = 0,
    money = 500,
    health = 100,
    armor = 0,
    skin = 0,
    weapons = {},
    clothes = {},
    stats = {},
    deaths = 0,
    arrests = 0,
    crimes = 0,
}

M.COLUMNS = {
    "account_key",
    "last_nick",
    "x",
    "y",
    "z",
    "rot",
    "interior",
    "dimension",
    "money",
    "health",
    "armor",
    "skin",
    "weapons_json",
    "deaths",
    "arrests",
    "crimes",
    "updated_at",
    "clothes_json",
    "stats_json",
}

M.CREATE_TABLE_SQL = "CREATE TABLE IF NOT EXISTS players ("
    .. "account_key TEXT PRIMARY KEY, "
    .. "last_nick TEXT, "
    .. "x REAL, "
    .. "y REAL, "
    .. "z REAL, "
    .. "rot REAL, "
    .. "interior INTEGER, "
    .. "dimension INTEGER, "
    .. "money INTEGER, "
    .. "health REAL, "
    .. "armor REAL, "
    .. "skin INTEGER, "
    .. "weapons_json TEXT, "
    .. "deaths INTEGER, "
    .. "arrests INTEGER, "
    .. "crimes INTEGER, "
    .. "updated_at INTEGER, "
    .. "clothes_json TEXT DEFAULT '{}', "
    .. "stats_json TEXT DEFAULT '{}')"

M.UPSERT_PLAYER_SQL = "INSERT OR REPLACE INTO players ("
    .. "account_key, last_nick, x, y, z, rot, interior, dimension, "
    .. "money, health, armor, skin, weapons_json, deaths, arrests, crimes, updated_at, clothes_json, stats_json"
    .. ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"

M.SELECT_PLAYER_SQL = "SELECT * FROM players WHERE account_key = ?"

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function trim(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

function M.encodeWeaponsJson(weaponsList)
    if type(weaponsList) ~= "table" then
        return "[]"
    end
    local parts = {}
    for i = 1, #weaponsList do
        local item = weaponsList[i]
        if type(item) == "table" then
            local wId = tonumber(item.id)
            local wAmmo = tonumber(item.ammo)
            if isFiniteNumber(wId) and isFiniteNumber(wAmmo) then
                local idInt = math.floor(wId)
                local ammoInt = math.floor(wAmmo)
                if idInt > 0 and ammoInt > 0 then
                    table.insert(parts, string.format('{"id":%d,"ammo":%d}', idInt, ammoInt))
                end
            end
        end
    end
    return "[" .. table.concat(parts, ",") .. "]"
end

M.serializeWeapons = M.encodeWeaponsJson

function M.decodeWeaponsJson(jsonStr)
    if type(jsonStr) ~= "string" then
        return {}
    end
    local cleaned = trim(jsonStr)
    if cleaned == "" or cleaned == "[]" then
        return {}
    end
    if string.sub(cleaned, 1, 1) ~= "[" or string.sub(cleaned, -1) ~= "]" then
        return {}
    end

    local inner = trim(string.sub(cleaned, 2, -2))
    if inner == "" then
        return {}
    end

    -- Verify brace balance and allowed characters in weapons_json
    if string.find(inner, "[^%s%w_%{%}%[%]\"':,%-]") then
        return {}
    end

    local openBraces = 0
    for i = 1, string.len(inner) do
        local ch = string.sub(inner, i, i)
        if ch == "{" then
            openBraces = openBraces + 1
            if openBraces > 1 then
                return {}
            end
        elseif ch == "}" then
            openBraces = openBraces - 1
            if openBraces < 0 then
                return {}
            end
        end
    end
    if openBraces ~= 0 then
        return {}
    end

    local weapons = {}
    for objBody in string.gmatch(inner, "{([^{}]*)}") do
        local idStr = string.match(objBody, '"id"%s*:%s*(%-?%d+)')
        local ammoStr = string.match(objBody, '"ammo"%s*:%s*(%-?%d+)')
        if not idStr or not ammoStr then
            return {}
        end
        local wId = tonumber(idStr)
        local wAmmo = tonumber(ammoStr)
        if isFiniteNumber(wId) and isFiniteNumber(wAmmo) then
            local idInt = math.floor(wId)
            local ammoInt = math.floor(wAmmo)
            if idInt > 0 and ammoInt > 0 then
                table.insert(weapons, { id = idInt, ammo = ammoInt })
            end
        end
    end

    return weapons
end

M.deserializeWeapons = M.decodeWeaponsJson

local function isSafeClothesToken(s)
    return type(s) == "string" and s ~= "" and string.len(s) <= 64 and string.match(s, "^[%w_%-]+$") ~= nil
end

function M.encodeClothesJson(clothesMap)
    if type(clothesMap) ~= "table" then
        return "{}"
    end
    local parts = {}
    for slot = 0, 17 do
        local entry = clothesMap[slot] or clothesMap[tostring(slot)]
        if type(entry) == "table" and isSafeClothesToken(entry.tex) and isSafeClothesToken(entry.mod) then
            table.insert(parts, string.format('"%d":{"tex":"%s","mod":"%s"}', slot, entry.tex, entry.mod))
        end
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

function M.decodeClothesJson(jsonStr)
    if type(jsonStr) ~= "string" then
        return {}
    end
    local cleaned = trim(jsonStr)
    if cleaned == "" or cleaned == "{}" then
        return {}
    end
    if string.sub(cleaned, 1, 1) ~= "{" or string.sub(cleaned, -1) ~= "}" then
        return {}
    end

    local clothes = {}
    for slotStr, body in string.gmatch(cleaned, '"(%d+)"%s*:%s*{([^{}]*)}') do
        local slot = tonumber(slotStr)
        if slot and math.floor(slot) == slot and slot >= 0 and slot <= 17 then
            local tex = string.match(body, '"tex"%s*:%s*"([^"]+)"')
            local mod = string.match(body, '"mod"%s*:%s*"([^"]+)"')
            if isSafeClothesToken(tex) and isSafeClothesToken(mod) then
                clothes[slot] = { tex = tex, mod = mod }
            end
        end
    end
    return clothes
end

function M.encodeStatsJson(statsMap)
    if type(statsMap) ~= "table" then
        return "{}"
    end
    local parts = {}
    for i = 1, #SORTED_STAT_IDS do
        local statId = SORTED_STAT_IDS[i]
        local rawVal = statsMap[statId]
        if rawVal == nil then
            rawVal = statsMap[tostring(statId)]
        end
        if rawVal ~= nil then
            local num = tonumber(rawVal)
            if isFiniteNumber(num) then
                local clamped = math.max(0, math.min(1000, math.floor(num)))
                table.insert(parts, string.format('"%d":%d', statId, clamped))
            end
        end
    end
    if #parts == 0 then
        return "{}"
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

function M.decodeStatsJson(jsonStr)
    if type(jsonStr) ~= "string" then
        return {}
    end
    local cleaned = trim(jsonStr)
    if cleaned == "" or cleaned == "{}" then
        return {}
    end
    if string.sub(cleaned, 1, 1) ~= "{" or string.sub(cleaned, -1) ~= "}" then
        return {}
    end
    local inner = trim(string.sub(cleaned, 2, -2))
    if inner == "" or string.find(inner, "[{}]") then
        return {}
    end

    local stats = {}
    for statStr, valStr in string.gmatch(inner, '"(%d+)"%s*:%s*(%-?%d+%.?%d*)') do
        local statId = tonumber(statStr)
        local val = tonumber(valStr)
        if statId and VALID_STAT_IDS[statId] and isFiniteNumber(val) then
            local intVal = math.floor(val)
            if intVal == val and intVal >= 0 and intVal <= 1000 then
                stats[statId] = intVal
            end
        end
    end
    return stats
end

function M.createDefaultProfile(accountKey, lastNick)
    local d = M.DEFAULT_PROFILE
    return {
        account_key = tostring(accountKey or "guest"),
        last_nick = tostring(lastNick or "Player"),
        x = d.x,
        y = d.y,
        z = d.z,
        rot = d.rot,
        interior = d.interior,
        dimension = d.dimension,
        money = d.money,
        health = d.health,
        armor = d.armor,
        skin = d.skin,
        weapons = {},
        weapons_json = "[]",
        clothes = {},
        clothes_json = "{}",
        stats = {},
        stats_json = "{}",
        deaths = d.deaths,
        arrests = d.arrests,
        crimes = d.crimes,
        updated_at = 0,
    }
end

M.makeDefaultProfile = M.createDefaultProfile

function M.computeMoneyAdjustment(currentMoney, delta)
    local base = isFiniteNumber(currentMoney) and math.floor(currentMoney) or 0
    if base < 0 then
        base = 0
    elseif base > M.MAX_MONEY then
        base = M.MAX_MONEY
    end
    if not isFiniteNumber(delta) then
        return false, base
    end
    if math.abs(delta) > M.MAX_MONEY then
        return false, base
    end
    local nextBal = math.floor(base + delta)
    if not isFiniteNumber(nextBal) or nextBal < 0 then
        return false, base
    end
    if nextBal > M.MAX_MONEY then
        nextBal = M.MAX_MONEY
    end
    return true, nextBal
end

function M.computeFee(currentMoney, amount)
    local base = isFiniteNumber(currentMoney) and math.max(0, math.floor(currentMoney)) or 0
    if not isFiniteNumber(amount) or amount <= 0 then
        return 0, base
    end
    local fee = math.floor(amount)
    if fee <= 0 then
        return 0, base
    end
    local charged = math.min(base, fee)
    local newBalance = base - charged
    return charged, newBalance
end

function M.buildSaveParams(accountKey, lastNick, profile, nowTs)
    local p = type(profile) == "table" and profile or M.DEFAULT_PROFILE
    local d = M.DEFAULT_PROFILE

    local accKey = tostring(accountKey or p.account_key or "guest")
    local nick = tostring(lastNick or p.last_nick or "Player")
    local x = isFiniteNumber(tonumber(p.x)) and tonumber(p.x) or d.x
    local y = isFiniteNumber(tonumber(p.y)) and tonumber(p.y) or d.y
    local z = isFiniteNumber(tonumber(p.z)) and tonumber(p.z) or d.z
    local rot = isFiniteNumber(tonumber(p.rot)) and tonumber(p.rot) or d.rot
    local interior = isFiniteNumber(tonumber(p.interior)) and math.floor(tonumber(p.interior)) or d.interior
    local dimension = isFiniteNumber(tonumber(p.dimension)) and math.floor(tonumber(p.dimension)) or d.dimension
    local money = isFiniteNumber(tonumber(p.money))
        and math.min(M.MAX_MONEY, math.max(0, math.floor(tonumber(p.money))))
        or d.money
    local health = isFiniteNumber(tonumber(p.health)) and tonumber(p.health) or d.health
    local armor = isFiniteNumber(tonumber(p.armor)) and tonumber(p.armor) or d.armor
    local skin = isFiniteNumber(tonumber(p.skin)) and math.floor(tonumber(p.skin)) or d.skin

    local weaponsJson
    if type(p.weapons) == "table" then
        weaponsJson = M.encodeWeaponsJson(p.weapons)
    elseif type(p.weapons_json) == "string" then
        weaponsJson = M.encodeWeaponsJson(M.decodeWeaponsJson(p.weapons_json))
    else
        weaponsJson = "[]"
    end

    local clothesJson
    if type(p.clothes) == "table" then
        clothesJson = M.encodeClothesJson(p.clothes)
    elseif type(p.clothes_json) == "string" then
        clothesJson = M.encodeClothesJson(M.decodeClothesJson(p.clothes_json))
    else
        clothesJson = "{}"
    end

    local statsJson
    if type(p.stats) == "table" then
        statsJson = M.encodeStatsJson(p.stats)
    elseif type(p.stats_json) == "string" then
        statsJson = M.encodeStatsJson(M.decodeStatsJson(p.stats_json))
    else
        statsJson = "{}"
    end

    local deaths = isFiniteNumber(tonumber(p.deaths)) and math.max(0, math.floor(tonumber(p.deaths))) or d.deaths
    local arrests = isFiniteNumber(tonumber(p.arrests)) and math.max(0, math.floor(tonumber(p.arrests))) or d.arrests
    local crimes = isFiniteNumber(tonumber(p.crimes)) and math.max(0, math.floor(tonumber(p.crimes))) or d.crimes
    local updatedAt = isFiniteNumber(tonumber(nowTs)) and math.floor(tonumber(nowTs))
        or (isFiniteNumber(tonumber(p.updated_at)) and math.floor(tonumber(p.updated_at)) or 0)

    return {
        accKey,
        nick,
        x,
        y,
        z,
        rot,
        interior,
        dimension,
        money,
        health,
        armor,
        skin,
        weaponsJson,
        deaths,
        arrests,
        crimes,
        updatedAt,
        clothesJson,
        statsJson,
    }
end

function M.rowToProfile(row)
    if type(row) ~= "table" then
        return M.createDefaultProfile()
    end
    local d = M.DEFAULT_PROFILE
    local weapons
    if type(row.weapons_json) == "string" then
        weapons = M.decodeWeaponsJson(row.weapons_json)
    elseif type(row.weapons) == "table" then
        weapons = M.decodeWeaponsJson(M.encodeWeaponsJson(row.weapons))
    else
        weapons = {}
    end

    local clothes
    if type(row.clothes_json) == "string" then
        clothes = M.decodeClothesJson(row.clothes_json)
    elseif type(row.clothes) == "table" then
        clothes = M.decodeClothesJson(M.encodeClothesJson(row.clothes))
    else
        clothes = {}
    end

    local stats
    if type(row.stats_json) == "string" then
        stats = M.decodeStatsJson(row.stats_json)
    elseif type(row.stats) == "table" then
        stats = M.decodeStatsJson(M.encodeStatsJson(row.stats))
    else
        stats = {}
    end

    return {
        account_key = tostring(row.account_key or "guest"),
        last_nick = tostring(row.last_nick or "Player"),
        x = isFiniteNumber(tonumber(row.x)) and tonumber(row.x) or d.x,
        y = isFiniteNumber(tonumber(row.y)) and tonumber(row.y) or d.y,
        z = isFiniteNumber(tonumber(row.z)) and tonumber(row.z) or d.z,
        rot = isFiniteNumber(tonumber(row.rot)) and tonumber(row.rot) or d.rot,
        interior = isFiniteNumber(tonumber(row.interior)) and math.floor(tonumber(row.interior)) or d.interior,
        dimension = isFiniteNumber(tonumber(row.dimension)) and math.floor(tonumber(row.dimension)) or d.dimension,
        money = isFiniteNumber(tonumber(row.money))
            and math.min(M.MAX_MONEY, math.max(0, math.floor(tonumber(row.money))))
            or d.money,
        health = isFiniteNumber(tonumber(row.health)) and tonumber(row.health) or d.health,
        armor = isFiniteNumber(tonumber(row.armor)) and tonumber(row.armor) or d.armor,
        skin = isFiniteNumber(tonumber(row.skin)) and math.floor(tonumber(row.skin)) or d.skin,
        weapons = weapons,
        weapons_json = M.encodeWeaponsJson(weapons),
        clothes = clothes,
        clothes_json = M.encodeClothesJson(clothes),
        stats = stats,
        stats_json = M.encodeStatsJson(stats),
        deaths = isFiniteNumber(tonumber(row.deaths)) and math.max(0, math.floor(tonumber(row.deaths))) or d.deaths,
        arrests = isFiniteNumber(tonumber(row.arrests)) and math.max(0, math.floor(tonumber(row.arrests))) or d.arrests,
        crimes = isFiniteNumber(tonumber(row.crimes)) and math.max(0, math.floor(tonumber(row.crimes))) or d.crimes,
        updated_at = isFiniteNumber(tonumber(row.updated_at)) and math.floor(tonumber(row.updated_at)) or 0,
    }
end

M.hydrateProfileFromRow = M.rowToProfile

return M
