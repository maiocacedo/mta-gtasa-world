-- luacheck: globals root resourceRoot exports source sourceResource os
-- luacheck: globals isElement getElementType getElementsByType getElementPosition getElementRotation
-- luacheck: globals getElementVelocity setElementVelocity
-- luacheck: globals getElementInterior getElementDimension getElementHealth setElementHealth getPedArmor setPedArmor
-- luacheck: globals getElementData setElementData getElementSyncer isPedDead killPed setPedAnimation
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat
-- luacheck: globals getElementModel getPlayerName getPlayerSerial getPlayerMoney setPlayerMoney setPlayerWantedLevel
-- luacheck: globals giveWeapon takeAllWeapons getPedWeapon getPedTotalAmmo spawnPlayer fadeCamera setCameraTarget
-- luacheck: globals addPedClothes removePedClothes getPedClothes getPedStat setPedStat
-- luacheck: globals getPlayerAccount getAccountName isGuestAccount aclGetGroup isObjectInACLGroup
-- luacheck: globals hasObjectPermissionTo addEvent addEventHandler removeEventHandler triggerEvent triggerClientEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals addCommandHandler removeCommandHandler outputChatBox outputDebugString
-- luacheck: globals setTime setWeather setMinuteDuration
-- luacheck: globals get set dbConnect dbExec dbQuery dbPoll getResourceFromName getResourceState
-- luacheck: globals GtasaMath GtasaConfigSchema GtasaCombatLogic GtasaPoolLogic GtasaProfileLogic GtasaCommandsLogic
-- luacheck: globals getConfig setConfig getAllConfig getSpatialClusters reserveSlot releaseSlot getPoolUsage
-- luacheck: globals getPlayerProfile savePlayerProfile adjustPlayerMoney chargeFee getRegionAt

local CORE_BASE = "resources/[gtasa-world]/gtasa_core/"
if not GtasaMath then
    dofile(CORE_BASE .. "shared/g_math.lua")
end
if not GtasaConfigSchema then
    dofile(CORE_BASE .. "shared/g_config_schema.lua")
end
if not GtasaCombatLogic then
    dofile(CORE_BASE .. "shared/g_combat_logic.lua")
end
if not GtasaPoolLogic then
    dofile(CORE_BASE .. "server/s_pool_logic.lua")
end
if not GtasaProfileLogic then
    dofile(CORE_BASE .. "server/s_profile_logic.lua")
end
if not GtasaCommandsLogic then
    dofile(CORE_BASE .. "server/s_commands_logic.lua")
end

-- Register server custom events
addEvent("gtasa:onPoolEvictRequest", false)
addEvent("gtasa:onPlayerProfileLoaded", false)
addEvent("gtasa:onConfigChanged", false)
-- Custom NPC headshot reports stay disabled: server damage events omit attacker,
-- weapon and bodypart, while onPlayerWeaponFire cannot reliably identify peds.
addEvent("gtasa:core:reportKnockback", true)

local configStore = GtasaConfigSchema.getDefaults()
local poolManager = GtasaPoolLogic.createManager()
local activeProfiles = {}
local memoryProfilesByKey = {}
local dbConn = nil
local dbTableReady = false

local function syncRagdollKnockbackElementData()
    if type(setElementData) == "function" and isElement(resourceRoot) then
        setElementData(resourceRoot, "gtasa:ragdollKnockback", configStore.ragdoll_knockback == true)
    end
end

local function initSettings()
    local keys = GtasaConfigSchema.KEYS
    for i = 1, #keys do
        local key = keys[i]
        local raw = get("gtasa_core." .. key)
        if raw == false or raw == nil then
            raw = get(key)
        end
        if raw ~= false and raw ~= nil then
            local ok, parsed = GtasaConfigSchema.validateAndParse(key, raw)
            if ok then
                configStore[key] = parsed
            end
        end
    end
    syncRagdollKnockbackElementData()
end

local MIGRATION_COLUMNS = {
    { name = "clothes_json", ddl = "TEXT DEFAULT '{}'" },
    { name = "stats_json", ddl = "TEXT DEFAULT '{}'" },
}

local function fetchPlayersColumnSet()
    if not dbConn then
        return nil
    end
    local qh = dbQuery(dbConn, "PRAGMA table_info(players)")
    if not qh then
        return nil
    end
    local cols = dbPoll(qh, -1)
    if type(cols) ~= "table" then
        return nil
    end
    local colSet = {}
    for i = 1, #cols do
        if type(cols[i]) == "table" and type(cols[i].name) == "string" then
            colSet[string.lower(cols[i].name)] = true
        end
    end
    return colSet
end

local function migratePlayersTableSchema()
    local colSet = fetchPlayersColumnSet()
    if not colSet then
        dbTableReady = false
        return false
    end
    local hadMissing = false
    for i = 1, #MIGRATION_COLUMNS do
        local spec = MIGRATION_COLUMNS[i]
        if not colSet[spec.name] then
            hadMissing = true
            local alterSql = string.format("ALTER TABLE players ADD COLUMN %s %s", spec.name, spec.ddl)
            dbExec(dbConn, alterSql)
        end
    end
    if not hadMissing then
        return true
    end
    local updatedColSet = fetchPlayersColumnSet()
    local allPresent = true
    for i = 1, #MIGRATION_COLUMNS do
        local spec = MIGRATION_COLUMNS[i]
        if not updatedColSet or not updatedColSet[spec.name] then
            outputDebugString(
                "[gtasa_core] Falha ao migrar coluna '" .. spec.name .. "' na tabela players.",
                1
            )
            allPresent = false
        end
    end
    if not allPresent then
        dbTableReady = false
        return false
    end
    return true
end

local function initDatabase()
    dbConn = dbConnect("sqlite", ":/gtasa_world.db")
    if not dbConn then
        dbTableReady = false
        outputDebugString("[gtasa_core] Falha em dbConnect SQLite; usando fallback em memoria.", 2)
        return
    end
    local ok = dbExec(dbConn, GtasaProfileLogic.CREATE_TABLE_SQL)
    dbTableReady = (ok == true)
    if not ok then
        outputDebugString("[gtasa_core] Falha ao criar tabela players no SQLite; usando fallback em memoria.", 2)
        return
    end
    dbTableReady = migratePlayersTableSchema()
end

local function ensureDbTable()
    if not dbConn then
        return false
    end
    if dbTableReady then
        return true
    end
    local ok = dbExec(dbConn, GtasaProfileLogic.CREATE_TABLE_SQL)
    dbTableReady = (ok == true)
    if dbTableReady then
        dbTableReady = migratePlayersTableSchema()
    end
    return dbTableReady
end

local function resolveGuestKey(player)
    local serial = getPlayerSerial(player)
    if type(serial) == "string" and serial ~= "" then
        return "serial:" .. serial
    end
    local name = getPlayerName(player)
    if type(name) == "string" and name ~= "" then
        return "nick:" .. name
    end
    return "guest_fallback"
end

local function extractAccountKey(acc)
    if acc and not isGuestAccount(acc) then
        local accName = getAccountName(acc)
        if type(accName) == "string" and accName ~= "" and accName ~= "guest" then
            return "acc:" .. accName
        end
    end
    return nil
end

local function resolveAccountKey(player)
    return extractAccountKey(getPlayerAccount(player)) or resolveGuestKey(player)
end

local function resolveAccountKeyFromAccount(acc, player)
    return extractAccountKey(acc) or resolveAccountKey(player)
end

local function isResourceRunning(resName)
    if type(getResourceFromName) ~= "function" then
        return false
    end
    local res = getResourceFromName(resName)
    if not res then
        return false
    end
    if type(getResourceState) == "function" then
        return getResourceState(res) == "running"
    end
    return true
end

local function shallowCopyProfile(profile)
    if type(profile) ~= "table" then
        return nil
    end
    local copy = {}
    for k, v in pairs(profile) do
        if string.sub(tostring(k), 1, 1) ~= "_" then
            if k == "weapons" and type(v) == "table" then
                local wCopy = {}
                for i = 1, #v do
                    local w = v[i]
                    if type(w) == "table" then
                        wCopy[i] = { id = w.id, ammo = w.ammo }
                    end
                end
                copy.weapons = wCopy
            elseif (k == "clothes" or k == "stats") and type(v) == "table" then
                local tCopy = {}
                for tk, tv in pairs(v) do
                    tCopy[tk] = tv
                end
                copy[k] = tCopy
            else
                copy[k] = v
            end
        end
    end
    return copy
end

local function queryProfileFromDb(accountKey)
    if not dbConn then
        return nil, false
    end
    if not ensureDbTable() then
        return nil, false
    end
    local qh = dbQuery(dbConn, GtasaProfileLogic.SELECT_PLAYER_SQL, accountKey)
    if not qh then
        outputDebugString("[gtasa_core] Falha em dbQuery ao carregar perfil de " .. tostring(accountKey), 2)
        return nil, false
    end
    local rows = dbPoll(qh, -1)
    if rows == false or type(rows) ~= "table" then
        outputDebugString("[gtasa_core] Falha em dbPoll ao carregar perfil de " .. tostring(accountKey), 2)
        return nil, false
    end
    return rows[1], true
end

local function isPlayerAdmin(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false
    end
    if hasObjectPermissionTo(player, "general.adminpanel", false) then
        return true
    end
    local acc = getPlayerAccount(player)
    if acc and not isGuestAccount(acc) then
        local accName = getAccountName(acc)
        local adminGroup = aclGetGroup("Admin")
        if type(accName) == "string" and accName ~= "" and adminGroup then
            if isObjectInACLGroup("user." .. accName, adminGroup) then
                return true
            end
        end
    end
    return false
end

local function collectPlayerWeapons(player)
    local weapons = {}
    for slot = 0, 12 do
        local wId = getPedWeapon(player, slot)
        local wAmmo = getPedTotalAmmo(player, slot)
        if type(wId) == "number" and wId > 0 and type(wAmmo) == "number" and wAmmo > 0 then
            table.insert(weapons, { id = math.floor(wId), ammo = math.floor(wAmmo) })
        end
    end
    return weapons
end

local function collectPlayerClothes(player)
    local clothes = {}
    if type(getPedClothes) ~= "function" then
        return clothes
    end
    for slot = 0, 17 do
        local tex, mod = getPedClothes(player, slot)
        if type(tex) == "string" and tex ~= "" and type(mod) == "string" and mod ~= "" then
            clothes[slot] = { tex = tex, mod = mod }
        end
    end
    return clothes
end

local function applyProfileClothes(player, profile)
    if profile.skin ~= 0 or type(addPedClothes) ~= "function" then
        return
    end
    if type(profile.clothes) ~= "table" then
        return
    end
    for slot = 0, 17 do
        local entry = profile.clothes[slot]
        if type(entry) == "table" and type(entry.tex) == "string" and type(entry.mod) == "string" then
            addPedClothes(player, entry.tex, entry.mod, slot)
        end
    end
end

local function collectPlayerStats(player, existingStats)
    local stats = {}
    if type(getPedStat) ~= "function" then
        if type(existingStats) == "table" then
            for k, v in pairs(existingStats) do
                stats[k] = v
            end
        end
        return stats
    end
    local statIds = GtasaProfileLogic.STAT_IDS
    for i = 1, #statIds do
        local statId = statIds[i]
        local val = getPedStat(player, statId)
        if type(val) == "number" then
            local intVal = math.max(0, math.min(1000, math.floor(val)))
            local defaultVal = (statId == 24) and 569 or 0
            local hadExisting = type(existingStats) == "table" and existingStats[statId] ~= nil
            if intVal ~= defaultVal or hadExisting then
                stats[statId] = intVal
            end
        end
    end
    return stats
end

local function resetPlayerStatsToDefaults(player)
    if type(setPedStat) ~= "function" then
        return
    end
    local statIds = GtasaProfileLogic.STAT_IDS
    for i = 1, #statIds do
        local statId = statIds[i]
        setPedStat(player, statId, (statId == 24) and 569 or 0)
    end
end

local function applyProfileStats(player, profile)
    if type(setPedStat) ~= "function" or type(profile.stats) ~= "table" then
        return
    end
    if next(profile.stats) == nil then
        return
    end
    local statIds = GtasaProfileLogic.STAT_IDS
    for i = 1, #statIds do
        local statId = statIds[i]
        local val = profile.stats[statId]
        if type(val) == "number" then
            setPedStat(player, statId, math.max(0, math.min(1000, math.floor(val))))
        end
    end
end

local function syncProfileFromElement(player, profile)
    local x, y, z = getElementPosition(player)
    if type(x) == "number" and type(y) == "number" and type(z) == "number" then
        profile.x = x
        profile.y = y
        profile.z = z
    end
    local _, _, rz = getElementRotation(player)
    if type(rz) == "number" then
        profile.rot = rz
    end
    local interior = getElementInterior(player)
    if type(interior) == "number" then
        profile.interior = interior
    end
    local dimension = getElementDimension(player)
    if type(dimension) == "number" then
        profile.dimension = dimension
    end
    local money = getPlayerMoney(player)
    if type(money) == "number" then
        profile.money = math.min(GtasaProfileLogic.MAX_MONEY, math.max(0, math.floor(money)))
    end
    local health = getElementHealth(player)
    if type(health) == "number" and health > 0 then
        profile.health = health
    end
    local armor = getPedArmor(player)
    if type(armor) == "number" then
        profile.armor = armor
    end
    local skin = getElementModel(player)
    if type(skin) == "number" then
        profile.skin = skin
    end
    local weapons = collectPlayerWeapons(player)
    profile.weapons = weapons
    profile.weapons_json = GtasaProfileLogic.encodeWeaponsJson(weapons)
    if profile.skin == 0 then
        profile.clothes = collectPlayerClothes(player)
    elseif type(profile.clothes) ~= "table" then
        profile.clothes = {}
    end
    profile.clothes_json = GtasaProfileLogic.encodeClothesJson(profile.clothes)
    profile.stats = collectPlayerStats(player, profile.stats)
    profile.stats_json = GtasaProfileLogic.encodeStatsJson(profile.stats)
end

local function applyProfileToPlayer(player, profile)
    spawnPlayer(player, profile.x, profile.y, profile.z, profile.rot, profile.skin, profile.interior, profile.dimension)
    applyProfileStats(player, profile)
    setElementHealth(player, profile.health > 0 and profile.health or 100)
    setPedArmor(player, profile.armor)
    setPlayerMoney(player, profile.money)
    takeAllWeapons(player)
    if type(profile.weapons) == "table" then
        for i = 1, #profile.weapons do
            local w = profile.weapons[i]
            if type(w) == "table" and w.id and w.ammo then
                giveWeapon(player, w.id, w.ammo, false)
            end
        end
    end
    applyProfileClothes(player, profile)
    fadeCamera(player, true)
    setCameraTarget(player, player)
end

local function loadAndSpawnPlayer(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return nil
    end

    local accountKey = resolveAccountKey(player)
    local nick = getPlayerName(player) or "Player"
    local dbRow, dbReadOk = queryProfileFromDb(accountKey)
    local profile

    if dbReadOk and dbRow then
        profile = GtasaProfileLogic.rowToProfile(dbRow)
    elseif memoryProfilesByKey[accountKey] then
        profile = GtasaProfileLogic.rowToProfile(memoryProfilesByKey[accountKey])
    else
        profile = GtasaProfileLogic.createDefaultProfile(accountKey, nick)
    end

    profile.account_key = accountKey
    profile.last_nick = nick
    profile._dbLoaded = dbReadOk
    activeProfiles[player] = profile
    if dbReadOk or not memoryProfilesByKey[accountKey] then
        memoryProfilesByKey[accountKey] = GtasaProfileLogic.rowToProfile(profile)
    end

    applyProfileToPlayer(player, profile)
    triggerEvent("gtasa:onPlayerProfileLoaded", player, player, shallowCopyProfile(profile))
    return profile
end

local function loadConnectedPlayerProfile(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return nil
    end
    if activeProfiles[player] then
        return activeProfiles[player]
    end

    local accountKey = resolveAccountKey(player)
    local nick = getPlayerName(player) or "Player"
    local dbRow, dbReadOk = queryProfileFromDb(accountKey)
    local profile

    if dbReadOk and dbRow then
        profile = GtasaProfileLogic.rowToProfile(dbRow)
    elseif memoryProfilesByKey[accountKey] then
        profile = GtasaProfileLogic.rowToProfile(memoryProfilesByKey[accountKey])
    else
        profile = GtasaProfileLogic.createDefaultProfile(accountKey, nick)
    end

    profile.account_key = accountKey
    profile.last_nick = nick
    profile._dbLoaded = dbReadOk
    -- Preserve live element position/money/weapons while keeping loaded DB counters (deaths/arrests/crimes)
    syncProfileFromElement(player, profile)
    activeProfiles[player] = profile
    if dbReadOk or not memoryProfilesByKey[accountKey] then
        memoryProfilesByKey[accountKey] = GtasaProfileLogic.rowToProfile(profile)
    end
    return profile
end

local function findPlayerByName(targetName)
    if type(targetName) ~= "string" or targetName == "" then
        return nil
    end
    local lowerTarget = string.lower(targetName)
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        local pName = getPlayerName(p)
        if type(pName) == "string" and string.lower(pName) == lowerTarget then
            return p
        end
    end
    for i = 1, #players do
        local p = players[i]
        local pName = getPlayerName(p)
        if type(pName) == "string" and string.find(string.lower(pName), lowerTarget, 1, true) then
            return p
        end
    end
    return nil
end

-- ============================================================================
-- Exported Server Functions (12 total)
-- ============================================================================

function getConfig(key, defaultValue)
    if type(key) == "string" and configStore[key] ~= nil then
        return configStore[key]
    end
    return defaultValue
end

function setConfig(key, value)
    local ok, parsed, err = GtasaConfigSchema.validateAndParse(key, value)
    if not ok then
        return false, err
    end
    configStore[key] = parsed
    set("gtasa_core." .. key, tostring(parsed))
    set(key, tostring(parsed))
    if key == "minute_duration_ms" and type(setMinuteDuration) == "function" then
        setMinuteDuration(parsed)
    elseif key == "ragdoll_knockback" then
        syncRagdollKnockbackElementData()
    end
    triggerEvent("gtasa:onConfigChanged", resourceRoot, key, parsed)
    return true, nil
end

function getAllConfig()
    local out = {}
    local keys = GtasaConfigSchema.KEYS
    for i = 1, #keys do
        local k = keys[i]
        local spec = GtasaConfigSchema.getSpec(k)
        local entry = {
            value = configStore[k],
        }
        if spec then
            entry.type = spec.type
            entry.min = spec.min
            entry.max = spec.max
            entry.default = spec.default
        end
        out[k] = entry
    end
    return out
end

function getSpatialClusters(players, radius)
    local sourceList = players
    if type(sourceList) ~= "table" then
        sourceList = getElementsByType("player")
    end

    local posList = {}
    for i = 1, #sourceList do
        local item = sourceList[i]
        if type(item) == "table" and item.x ~= nil and item.y ~= nil then
            table.insert(posList, item)
        elseif isElement(item) then
            local px, py, pz = getElementPosition(item)
            if type(px) == "number" and type(py) == "number" then
                table.insert(posList, {
                    id = item,
                    player = item,
                    x = px,
                    y = py,
                    z = tonumber(pz) or 0,
                })
            end
        end
    end

    return GtasaPoolLogic.getSpatialClusters(posList, radius)
end

function reserveSlot(category, entityType, clusterId, entityId, priority)
    local owner = sourceResource
    local granted, evictedList = poolManager.reserveSlot(category, entityType, clusterId, entityId, priority, owner)
    if granted and type(evictedList) == "table" and #evictedList > 0 then
        local byCat = {}
        local catOrder = {}
        for i = 1, #evictedList do
            local ev = evictedList[i]
            local cat = ev.category
            if not byCat[cat] then
                byCat[cat] = {}
                table.insert(catOrder, cat)
            end
            table.insert(byCat[cat], ev.entityId)
        end
        for i = 1, #catOrder do
            local cat = catOrder[i]
            triggerEvent("gtasa:onPoolEvictRequest", resourceRoot, cat, byCat[cat])
        end
    end
    return granted, evictedList
end

function releaseSlot(category, entityType, entityId)
    return poolManager.releaseSlot(category, entityType, entityId)
end

function getPoolUsage(clusterId)
    return poolManager.getPoolUsage(clusterId)
end

function getPlayerProfile(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return nil
    end
    local profile = activeProfiles[player]
    if not profile then
        return nil
    end
    syncProfileFromElement(player, profile)
    return GtasaProfileLogic.rowToProfile(profile)
end

function savePlayerProfile(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false
    end
    local nick = getPlayerName(player) or "Player"
    local profile = activeProfiles[player]
    local accountKey
    if profile and type(profile.account_key) == "string" and profile.account_key ~= "" then
        accountKey = profile.account_key
    else
        accountKey = resolveAccountKey(player)
    end
    if not profile then
        profile = GtasaProfileLogic.createDefaultProfile(accountKey, nick)
        profile._dbLoaded = false
        activeProfiles[player] = profile
    end

    syncProfileFromElement(player, profile)
    profile.account_key = accountKey
    profile.last_nick = nick
    local nowTs = (type(os) == "table" and type(os.time) == "function" and os.time()) or getTickCount()
    profile.updated_at = nowTs

    -- M2: Protect SQLite from being overwritten with a fallback/default profile after transient read failure
    if profile._dbLoaded == false then
        if dbConn then
            local existingRow, verifyOk = queryProfileFromDb(accountKey)
            if verifyOk then
                if existingRow ~= nil then
                    outputDebugString(
                        "[gtasa_core] Recusando sobrescrever perfil existente no SQLite para "
                            .. tostring(accountKey)
                            .. " (carregamento inicial falhou).",
                        2
                    )
                    return false
                end
                profile._dbLoaded = true
            else
                memoryProfilesByKey[accountKey] = GtasaProfileLogic.rowToProfile(profile)
                outputDebugString(
                    "[gtasa_core] SQLite indisponivel ao verificar perfil de "
                        .. tostring(accountKey)
                        .. "; mantido apenas em memoria.",
                    2
                )
                return true
            end
        else
            memoryProfilesByKey[accountKey] = GtasaProfileLogic.rowToProfile(profile)
            outputDebugString(
                "[gtasa_core] SQLite offline ao salvar perfil de " .. tostring(accountKey) .. "; mantido em memoria.",
                2
            )
            return true
        end
    end

    local params = GtasaProfileLogic.buildSaveParams(accountKey, nick, profile, nowTs)
    memoryProfilesByKey[accountKey] = GtasaProfileLogic.rowToProfile(profile)

    if dbConn and ensureDbTable() then
        local ok = dbExec(dbConn, GtasaProfileLogic.UPSERT_PLAYER_SQL, unpack(params, 1, 19))
        if not ok then
            outputDebugString(
                "[gtasa_core] Falha em dbExec ao salvar perfil de " .. tostring(accountKey) .. "; mantido em memoria.",
                2
            )
        end
    else
        outputDebugString(
            "[gtasa_core] SQLite offline ao salvar perfil de " .. tostring(accountKey) .. "; mantido em memoria.",
            2
        )
    end
    return true
end

function adjustPlayerMoney(player, delta)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false, 0
    end
    local current = getPlayerMoney(player) or 0
    local ok, newBalance = GtasaProfileLogic.computeMoneyAdjustment(current, delta)
    if not ok then
        return false, current
    end
    setPlayerMoney(player, newBalance)
    if activeProfiles[player] then
        activeProfiles[player].money = newBalance
    end
    return true, newBalance
end

function chargeFee(player, amount)
    if not isElement(player) or getElementType(player) ~= "player" then
        return 0, 0
    end
    local current = getPlayerMoney(player) or 0
    local charged, newBalance = GtasaProfileLogic.computeFee(current, amount)
    setPlayerMoney(player, newBalance)
    if activeProfiles[player] then
        activeProfiles[player].money = newBalance
    end
    return charged, newBalance
end

function getRegionAt(x, y, z)
    return GtasaMath.getRegionAt(x, y, z)
end

-- ============================================================================
-- Initialization, Events, Autosave Timer & Commands
-- ============================================================================

initSettings()
initDatabase()

local function handlePlayerJoin()
    loadAndSpawnPlayer(source)
end

local function handlePlayerQuit()
    if isElement(source) and getElementType(source) == "player" then
        savePlayerProfile(source)
        activeProfiles[source] = nil
    end
end

local function handlePlayerLogin(_prevAcc, curAcc)
    if not isElement(source) or getElementType(source) ~= "player" then
        return
    end
    local player = source
    local nick = getPlayerName(player) or "Player"

    -- Save current guest/serial profile safely before switching identity
    local prevProfile = activeProfiles[player]
    if prevProfile then
        savePlayerProfile(player)
    end

    local newAccountKey = resolveAccountKeyFromAccount(curAcc, player)
    if prevProfile and prevProfile.account_key == newAccountKey then
        return
    end

    local dbRow, dbReadOk = queryProfileFromDb(newAccountKey)
    local newProfile
    local shouldApplyToElement = false
    local migrated = false

    if dbReadOk and dbRow then
        newProfile = GtasaProfileLogic.rowToProfile(dbRow)
        shouldApplyToElement = true
    elseif dbReadOk then
        -- Account has no saved row yet -> migrate current progress so player doesn't lose session work
        if prevProfile then
            syncProfileFromElement(player, prevProfile)
            newProfile = GtasaProfileLogic.rowToProfile(prevProfile)
            migrated = true
        elseif memoryProfilesByKey[newAccountKey] then
            newProfile = GtasaProfileLogic.rowToProfile(memoryProfilesByKey[newAccountKey])
            shouldApplyToElement = true
        else
            newProfile = GtasaProfileLogic.createDefaultProfile(newAccountKey, nick)
            shouldApplyToElement = true
        end
    else
        -- Transient DB read error during login
        if memoryProfilesByKey[newAccountKey] then
            newProfile = GtasaProfileLogic.rowToProfile(memoryProfilesByKey[newAccountKey])
            shouldApplyToElement = true
        elseif prevProfile then
            syncProfileFromElement(player, prevProfile)
            newProfile = GtasaProfileLogic.rowToProfile(prevProfile)
        else
            newProfile = GtasaProfileLogic.createDefaultProfile(newAccountKey, nick)
            shouldApplyToElement = true
        end
    end

    newProfile.account_key = newAccountKey
    newProfile.last_nick = nick
    newProfile._dbLoaded = dbReadOk
    activeProfiles[player] = newProfile
    if dbReadOk or not memoryProfilesByKey[newAccountKey] then
        memoryProfilesByKey[newAccountKey] = GtasaProfileLogic.rowToProfile(newProfile)
    end

    if shouldApplyToElement then
        resetPlayerStatsToDefaults(player)
        applyProfileToPlayer(player, newProfile)
    elseif migrated then
        savePlayerProfile(player)
    end

    triggerEvent("gtasa:onPlayerProfileLoaded", player, player, shallowCopyProfile(newProfile))
end

local function handlePlayerLogout(_prevAcc, curAcc)
    if not isElement(source) or getElementType(source) ~= "player" then
        return
    end
    local player = source
    local nick = getPlayerName(player) or "Player"

    -- Save currently active logged-in account profile using its stored account_key
    if activeProfiles[player] then
        savePlayerProfile(player)
    end

    local serialKey = extractAccountKey(curAcc) or resolveGuestKey(player)

    local dbRow, dbReadOk = queryProfileFromDb(serialKey)
    local profile
    if dbReadOk and dbRow then
        profile = GtasaProfileLogic.rowToProfile(dbRow)
    elseif memoryProfilesByKey[serialKey] then
        profile = GtasaProfileLogic.rowToProfile(memoryProfilesByKey[serialKey])
    else
        profile = GtasaProfileLogic.createDefaultProfile(serialKey, nick)
    end

    profile.account_key = serialKey
    profile.last_nick = nick
    profile._dbLoaded = dbReadOk
    activeProfiles[player] = profile
    if dbReadOk or not memoryProfilesByKey[serialKey] then
        memoryProfilesByKey[serialKey] = GtasaProfileLogic.rowToProfile(profile)
    end

    resetPlayerStatsToDefaults(player)
    applyProfileToPlayer(player, profile)
    triggerEvent("gtasa:onPlayerProfileLoaded", player, player, shallowCopyProfile(profile))
end

local function handleCoreResourceStart()
    local players = getElementsByType("player")
    for i = 1, #players do
        loadConnectedPlayerProfile(players[i])
    end
end

local function handleAnyResourceStop(stoppedRes)
    if stoppedRes ~= nil then
        poolManager.releaseByOwner(stoppedRes)
    end
end

local function handleAnyElementDestroy()
    if source ~= nil then
        poolManager.releaseByEntity(source)
    end
end

local function applyPedKnockback(ped, imp)
    if not isElement(ped) or getElementType(ped) ~= "ped" or type(imp) ~= "table" then
        return false
    end
    if type(setElementVelocity) == "function" then
        setElementVelocity(ped, imp.vx, imp.vy, imp.vz)
    end
    if not isPedDead(ped)
        and type(setPedAnimation) == "function"
        and type(imp.animBlock) == "string"
        and type(imp.animName) == "string"
    then
        setPedAnimation(ped, imp.animBlock, imp.animName, 1200, false, true, false, false)
    end
    if type(getElementSyncer) == "function" and type(triggerClientEvent) == "function" then
        local syncer = getElementSyncer(ped)
        if isElement(syncer) and getElementType(syncer) == "player" then
            triggerClientEvent(
                syncer,
                "gtasa:core:applyKnockback",
                resourceRoot,
                ped,
                imp.vx,
                imp.vy,
                imp.vz,
                imp.animBlock,
                imp.animName
            )
        end
    end
    return true
end

local function handleVerifiedPedWasted(_totalAmmo, killer, weapon, bodypart)
    local ped = source
    if configStore.ragdoll_knockback ~= true
        or not isElement(ped) or getElementType(ped) ~= "ped"
        or not isElement(killer) or getElementType(killer) ~= "player" then
        return
    end

    local kind
    if GtasaCombatLogic.SHOTGUN_WEAPONS[weapon] == true then
        kind = "shotgun"
    elseif GtasaCombatLogic.EXPLOSION_WEAPONS[weapon] == true then
        kind = "explosion"
    elseif bodypart == GtasaCombatLogic.HEAD_BODYPART
        and GtasaCombatLogic.HIGH_CALIBER_WEAPONS[weapon] == true then
        kind = "headshot_heavy"
    end
    if not kind then
        return
    end

    local kx, ky = getElementPosition(killer)
    local px, py = getElementPosition(ped)
    local impulse = GtasaCombatLogic.computeKnockbackImpulse(kind, weapon, kx, ky, px, py, 0)
    if impulse then
        applyPedKnockback(ped, impulse)
    end
end

local function handleReportKnockback()
    -- Apply knockback only through the server-verified onPedWasted event.
end
local function handlePlayerDamage(attacker, weapon, bodypart, loss)
    if not isElement(source) or getElementType(source) ~= "player" or isPedDead(source) then
        return
    end
    if attacker == source or not isElement(attacker) or getElementType(attacker) ~= "player" then
        return
    end
    if bodypart ~= GtasaCombatLogic.HEAD_BODYPART then
        return
    end
    if not GtasaCombatLogic.isHeadshotFirearm(weapon) then
        return
    end
    if configStore.friendly_fire ~= true then
        return
    end
    if getElementData(source, "gtasa:godmode") == true then
        return
    end

    local numLoss = tonumber(loss) or 0
    if numLoss ~= numLoss or numLoss <= 0 then
        return
    end
    local clampedLoss = GtasaMath.clamp(numLoss, 0, 100)
    local currentHp = tonumber(getElementHealth(source)) or 0
    local killNow, nextHealth = GtasaCombatLogic.computePlayerHeadshotBonus(currentHp, clampedLoss, weapon)
    if killNow then
        killPed(source, attacker, weapon, GtasaCombatLogic.HEAD_BODYPART)
    elseif nextHealth < currentHp then
        setElementHealth(source, nextHealth)
    end
end

local autosaveTimer = setTimer(function()
    local players = getElementsByType("player")
    for i = 1, #players do
        savePlayerProfile(players[i])
    end
end, 120000, 0)

local function handleGtasaCommand(player, _cmd, subcmd, ...)
    local ctx = {
        isAdmin = isPlayerAdmin(player),
        getConfig = getConfig,
        setConfig = setConfig,
        getAllConfig = getAllConfig,
        getClusters = function()
            return getSpatialClusters()
        end,
        getPoolUsage = function()
            return getPoolUsage()
        end,
        getNavStats = function()
            if isResourceRunning("gtasa_nav") and exports and exports.gtasa_nav then
                return exports.gtasa_nav:getStats()
            end
            return nil
        end,
        onWanted = function(targetName, stars)
            local target = findPlayerByName(targetName)
            if not target then
                return false, "Jogador nao encontrado: " .. tostring(targetName)
            end
            if isResourceRunning("gtasa_police") and exports and exports.gtasa_police then
                exports.gtasa_police:setWantedLevel(target, stars, "admin_cmd")
            else
                setPlayerWantedLevel(target, stars)
            end
            return true, string.format("[GTASA] Wanted de %s ajustado para %d.", getPlayerName(target), stars)
        end,
        onWeather = function(weatherId)
            setWeather(weatherId)
            return true, string.format("[GTASA] Clima alterado para %d.", weatherId)
        end,
        onTime = function(hour, minute)
            setTime(hour, minute)
            return true, string.format("[GTASA] Horario alterado para %02d:%02d.", hour, minute)
        end,
        onGiveMoney = function(targetName, amount)
            local target = findPlayerByName(targetName)
            if not target then
                return false, "Jogador nao encontrado: " .. tostring(targetName)
            end
            local ok, newBal = adjustPlayerMoney(target, amount)
            if not ok then
                return false, "Saldo insuficiente ou valor invalido."
            end
            return true, string.format("[GTASA] Novo saldo de %s: $%d.", getPlayerName(target), newBal)
        end,
        onSaveAll = function()
            local players = getElementsByType("player")
            for i = 1, #players do
                savePlayerProfile(players[i])
            end
            return true, string.format("[GTASA] %d perfil(s) salvo(s).", #players)
        end,
    }

    local ok, msg = GtasaCommandsLogic.executeGtasaCommand(ctx, subcmd, ...)
    if isElement(player) then
        if ok then
            outputChatBox(msg, player, 100, 220, 100)
        else
            outputChatBox(msg, player, 230, 80, 80)
        end
    end
end

local function handleAjudaCommand(player)
    local _, msg = GtasaCommandsLogic.executeAjudaCommand()
    if isElement(player) then
        outputChatBox(msg, player, 231, 217, 176)
    end
end

local handleCoreResourceStop
handleCoreResourceStop = function()
    local players = getElementsByType("player")
    for i = 1, #players do
        savePlayerProfile(players[i])
    end
    activeProfiles = {}
    if autosaveTimer and isTimer and isTimer(autosaveTimer) then
        killTimer(autosaveTimer)
        autosaveTimer = nil
    end
    if removeEventHandler then
        removeEventHandler("onPlayerJoin", root, handlePlayerJoin)
        removeEventHandler("onPlayerQuit", root, handlePlayerQuit)
        removeEventHandler("onPlayerLogin", root, handlePlayerLogin)
        removeEventHandler("onPlayerLogout", root, handlePlayerLogout)
        removeEventHandler("onResourceStart", resourceRoot, handleCoreResourceStart)
        removeEventHandler("onResourceStop", resourceRoot, handleCoreResourceStop)
        removeEventHandler("onResourceStop", root, handleAnyResourceStop)
        removeEventHandler("onElementDestroy", root, handleAnyElementDestroy)
        removeEventHandler("gtasa:core:reportKnockback", resourceRoot, handleReportKnockback)
        removeEventHandler("onPlayerDamage", root, handlePlayerDamage)
        removeEventHandler("onPedWasted", root, handleVerifiedPedWasted)
    end
    if removeCommandHandler then
        removeCommandHandler("gtasa", handleGtasaCommand)
        removeCommandHandler("ajuda", handleAjudaCommand)
    end
end

addEventHandler("onPlayerJoin", root, handlePlayerJoin)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onPlayerLogin", root, handlePlayerLogin)
addEventHandler("onPlayerLogout", root, handlePlayerLogout)
addEventHandler("onResourceStart", resourceRoot, handleCoreResourceStart, false)
addEventHandler("onResourceStop", resourceRoot, handleCoreResourceStop, false)
addEventHandler("onResourceStop", root, handleAnyResourceStop)
addEventHandler("onElementDestroy", root, handleAnyElementDestroy)
addEventHandler("gtasa:core:reportKnockback", resourceRoot, handleReportKnockback, false)
addEventHandler("onPlayerDamage", root, handlePlayerDamage)
addEventHandler("onPedWasted", root, handleVerifiedPedWasted)

addCommandHandler("gtasa", handleGtasaCommand, false, false)
addCommandHandler("ajuda", handleAjudaCommand, false, false)

local loadedMock = package and package.loaded and package.loaded["tests.harness.mta_mock"]
if type(loadedMock) == "table" and type(loadedMock.registerExport) == "function" then
    loadedMock.registerExport("gtasa_core", "getConfig", getConfig)
    loadedMock.registerExport("gtasa_core", "setConfig", setConfig)
    loadedMock.registerExport("gtasa_core", "getAllConfig", getAllConfig)
    loadedMock.registerExport("gtasa_core", "getSpatialClusters", getSpatialClusters)
    loadedMock.registerExport("gtasa_core", "reserveSlot", reserveSlot)
    loadedMock.registerExport("gtasa_core", "releaseSlot", releaseSlot)
    loadedMock.registerExport("gtasa_core", "getPoolUsage", getPoolUsage)
    loadedMock.registerExport("gtasa_core", "getPlayerProfile", getPlayerProfile)
    loadedMock.registerExport("gtasa_core", "savePlayerProfile", savePlayerProfile)
    loadedMock.registerExport("gtasa_core", "adjustPlayerMoney", adjustPlayerMoney)
    loadedMock.registerExport("gtasa_core", "chargeFee", chargeFee)
    loadedMock.registerExport("gtasa_core", "getRegionAt", getRegionAt)
end
