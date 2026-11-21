-- luacheck: globals GtasaProfileLogic
GtasaProfileLogic = GtasaProfileLogic or {}
local M = GtasaProfileLogic

M.MAX_MONEY = 99999999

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
    .. "updated_at INTEGER)"

M.UPSERT_PLAYER_SQL = "INSERT OR REPLACE INTO players ("
    .. "account_key, last_nick, x, y, z, rot, interior, dimension, "
    .. "money, health, armor, skin, weapons_json, deaths, arrests, crimes, updated_at"
    .. ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"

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
        deaths = d.deaths,
        arrests = d.arrests,
        crimes = d.crimes,
        updated_at = 0,
    }
end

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
        deaths = isFiniteNumber(tonumber(row.deaths)) and math.max(0, math.floor(tonumber(row.deaths))) or d.deaths,
        arrests = isFiniteNumber(tonumber(row.arrests)) and math.max(0, math.floor(tonumber(row.arrests))) or d.arrests,
        crimes = isFiniteNumber(tonumber(row.crimes)) and math.max(0, math.floor(tonumber(row.crimes))) or d.crimes,
        updated_at = isFiniteNumber(tonumber(row.updated_at)) and math.floor(tonumber(row.updated_at)) or 0,
    }
end

return M
