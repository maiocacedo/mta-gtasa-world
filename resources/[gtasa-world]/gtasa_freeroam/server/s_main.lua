-- luacheck: globals root resourceRoot resource exports source client
-- luacheck: globals isElement getElementType getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementRotation setElementRotation getElementInterior setElementInterior
-- luacheck: globals getElementDimension setElementDimension setElementHealth setPedArmor
-- luacheck: globals getElementModel setElementModel getElementData setElementData removeElementData
-- luacheck: globals setElementVelocity setElementAngularVelocity setElementFrozen
-- luacheck: globals setCameraInterior setCameraTarget setPedGravity
-- luacheck: globals createVehicle destroyElement fixVehicle setVehicleColor getVehicleColor
-- luacheck: globals setVehicleDamageProof isVehicleDamageProof setVehicleHeadLightColor
-- luacheck: globals addVehicleUpgrade removeVehicleUpgrade getVehicleUpgrades getVehicleCompatibleUpgrades
-- luacheck: globals setVehiclePaintjob setVehiclePlateText getVehicleOverrideLights setVehicleOverrideLights
-- luacheck: globals getVehicleEngineState setVehicleEngineState isVehicleLocked setVehicleLocked
-- luacheck: globals warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle getPedOccupiedVehicleSeat
-- luacheck: globals isPedInVehicle isPedDead setPedAnimation cancelEvent
-- luacheck: globals getVehicleOccupants getPedStat setPedStat
-- luacheck: globals getPlayerName getPlayerMoney setPlayerMoney setPlayerWantedLevel
-- luacheck: globals giveWeapon takeAllWeapons addPedClothes removePedClothes getClothesByTypeIndex
-- luacheck: globals setPedWearingJetpack isPedWearingJetpack
-- luacheck: globals setWeather setTime setGravity getGravity setGameSpeed getGameSpeed
-- luacheck: globals addEvent addEventHandler triggerClientEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals outputChatBox outputDebugString getResourceFromName getResourceState
-- luacheck: globals GtasaFreeroamData GtasaFreeroamLogic

local FR_BASE = "resources/[gtasa-world]/gtasa_freeroam/"
if not GtasaFreeroamData then
    dofile(FR_BASE .. "shared/g_freeroam_data.lua")
end
if not GtasaFreeroamLogic then
    dofile(FR_BASE .. "server/s_freeroam_logic.lua")
end

local REMOTE_EVENTS = {
    "gtasa:fr:spawnVehicle",
    "gtasa:fr:vehicleAction",
    "gtasa:fr:setSkin",
    "gtasa:fr:cjClothes",
    "gtasa:fr:playerAction",
    "gtasa:fr:giveWeapon",
    "gtasa:fr:teleportPreset",
    "gtasa:fr:teleportCoords",
    "gtasa:fr:teleportPlayer",
    "gtasa:fr:groundReady",
    "gtasa:fr:setWanted",
    "gtasa:fr:setWeather",
    "gtasa:fr:setTime",
    "gtasa:fr:setConfig",
    "gtasa:fr:setChaos",
    "gtasa:fr:requestStatus",
    "gtasa:fr:setStat",
    "gtasa:fr:applyStatPreset",
    "gtasa:fr:setSuperman",
}

for i = 1, #REMOTE_EVENTS do
    addEvent(REMOTE_EVENTS[i], true)
end

local vehicleTracker = GtasaFreeroamLogic.createVehicleTracker(GtasaFreeroamData.MAX_VEHICLES_PER_PLAYER)
local rateLimiter = GtasaFreeroamLogic.createRateLimiter(GtasaFreeroamData.RATE_LIMIT_MS)
local orphanedFreeroamVehicles = {}
local orphanCleanupTimer = nil
local ORPHAN_CLEANUP_RADIUS = 190.0
local ORPHAN_CLEANUP_INTERVAL_MS = 15000
local pendingGroundFreeze = {}
local nextGroundToken = 0
local stuntPadIndex = {}
local currentWorldGravity = (type(getGravity) == "function" and getGravity()) or GtasaFreeroamData.DEFAULT_GRAVITY
local isRevertingElementData = false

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

local function validateClient(actionName)
    if not isElement(client) or getElementType(client) ~= "player" then
        return nil
    end
    if source ~= resourceRoot and source ~= client then
        outputDebugString("[gtasa_freeroam] Evento remoto rejeitado (source invalido): " .. tostring(actionName), 2)
        return nil
    end
    return client
end

local function validateRemote(actionName)
    local player = validateClient(actionName)
    if not player then
        return nil
    end
    if not rateLimiter.allow(player, actionName, getTickCount()) then
        return nil
    end
    return player
end

local function notify(player, msg, r, g, b)
    if isElement(player) and getElementType(player) == "player" then
        outputChatBox("[Sandbox] " .. tostring(msg), player, r or 120, g or 220, b or 140)
        triggerClientEvent(player, "gtasa:fr:notify", resourceRoot, tostring(msg), r or 120, g or 220, b or 140)
    end
end

local function coreSaveProfile(player)
    if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
        exports.gtasa_core:savePlayerProfile(player)
    end
end

local function hasJetpack(player)
    if type(isPedWearingJetpack) == "function" then
        return isPedWearingJetpack(player) == true
    end
    return false
end

local function setJetpack(player, enabled)
    if type(setPedWearingJetpack) == "function" then
        return setPedWearingJetpack(player, enabled == true)
    end
    return false
end

local function clearSupermanState(player)
    if isElement(player) and getElementData(player, "gtasa:superman") == true then
        setElementData(player, "gtasa:superman", false)
    end
end

local function isPlayerInAnyVehicle(player)
    if type(isPedInVehicle) == "function" and isPedInVehicle(player) == true then
        return true
    end
    return isElement(getPedOccupiedVehicle(player))
end

local function hasOtherPlayerOccupant(veh, ownerPlayer)
    if not isElement(veh) or type(getVehicleOccupants) ~= "function" then
        return false
    end
    local occs = getVehicleOccupants(veh)
    if type(occs) ~= "table" then
        return false
    end
    for _, occ in pairs(occs) do
        if isElement(occ) and getElementType(occ) == "player" and occ ~= ownerPlayer then
            return true
        end
    end
    return false
end

local function hasAnyPlayerOccupant(veh)
    return hasOtherPlayerOccupant(veh, nil)
end

local function isAnyPlayerNearVehicle(veh, radius)
    if not isElement(veh) then
        return false
    end
    local vx, vy, vz = getElementPosition(veh)
    if type(vx) ~= "number" or type(vy) ~= "number" or type(vz) ~= "number" then
        return false
    end
    local radSq = radius * radius
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) then
            local px, py, pz = getElementPosition(p)
            if type(px) == "number" and type(py) == "number" and type(pz) == "number" then
                local dx = px - vx
                local dy = py - vy
                local dz = pz - vz
                if (dx * dx + dy * dy + dz * dz) <= radSq then
                    return true
                end
            end
        end
    end
    return false
end

local function stopOrphanCleanupTimer()
    if orphanCleanupTimer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(orphanCleanupTimer) then
            killTimer(orphanCleanupTimer)
        end
    end
    orphanCleanupTimer = nil
end

local function cleanupOrphanedVehicles()
    local snapshot = {}
    for veh, _ in pairs(orphanedFreeroamVehicles) do
        table.insert(snapshot, veh)
    end
    for i = 1, #snapshot do
        local veh = snapshot[i]
        if not isElement(veh) then
            orphanedFreeroamVehicles[veh] = nil
        elseif not hasAnyPlayerOccupant(veh) and not isAnyPlayerNearVehicle(veh, ORPHAN_CLEANUP_RADIUS) then
            orphanedFreeroamVehicles[veh] = nil
            destroyElement(veh)
        end
    end
    if next(orphanedFreeroamVehicles) == nil then
        stopOrphanCleanupTimer()
    end
end

local function markVehicleOrphaned(veh)
    if not isElement(veh) then
        return
    end
    orphanedFreeroamVehicles[veh] = true
    if not orphanCleanupTimer and type(setTimer) == "function" then
        orphanCleanupTimer = setTimer(cleanupOrphanedVehicles, ORPHAN_CLEANUP_INTERVAL_MS, 0)
    end
end

local function applyGravityToPlayer(player, g)
    if isElement(player) and getElementType(player) == "player" then
        if type(setPedGravity) == "function" then
            setPedGravity(player, g)
        end
    end
end

local function applyWorldGravity(g)
    currentWorldGravity = g
    if type(setGravity) == "function" then
        setGravity(g)
    end
    setElementData(resourceRoot, "gtasa:gravity", g)
    local players = getElementsByType("player")
    for i = 1, #players do
        applyGravityToPlayer(players[i], g)
    end
    triggerClientEvent(root, "gtasa:fr:syncGravity", resourceRoot, g)
end

local function isFiniteNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function releaseGroundFreeze(player, resolvedGroundZ)
    local entry = pendingGroundFreeze[player]
    if not entry then
        return
    end
    pendingGroundFreeze[player] = nil
    if entry.timer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(entry.timer) then
            killTimer(entry.timer)
        end
    end

    local validGroundZ = nil
    local numGroundZ = tonumber(resolvedGroundZ)
    if numGroundZ ~= nil and isFiniteNumber(numGroundZ) and type(entry.targetZ) == "number" then
        if numGroundZ >= (entry.targetZ - 35.0) and numGroundZ <= (entry.targetZ + 15.0) then
            validGroundZ = numGroundZ
        end
    end

    local el = entry.element
    if isElement(el) and type(setElementFrozen) == "function" then
        setElementFrozen(el, false)
    end
    if isElement(player) and el ~= player and type(setElementFrozen) == "function" then
        setElementFrozen(player, false)
    end

    if el == player and isElement(player) and not (type(isPedDead) == "function" and isPedDead(player)) then
        local px, py, pz = getElementPosition(player)
        local safeX = entry.x or px or 0
        local safeY = entry.y or py or 0
        local safeZ
        if validGroundZ ~= nil then
            safeZ = validGroundZ + 1.05
        elseif type(pz) == "number" then
            safeZ = pz + 0.15
        else
            safeZ = (entry.targetZ or 0) + 1.05
        end
        setElementPosition(player, safeX, safeY, safeZ)
        if type(setElementVelocity) == "function" then
            setElementVelocity(player, 0, 0, 0.02)
        end
        if type(setPedAnimation) == "function" then
            setPedAnimation(player, false)
        end
    elseif isElement(el) and el ~= player and validGroundZ ~= nil then
        local vx, vy = getElementPosition(el)
        setElementPosition(el, entry.x or vx or 0, entry.y or vy or 0, validGroundZ + 1.1)
        if type(setElementVelocity) == "function" then
            setElementVelocity(el, 0, 0, 0)
        end
        if type(setElementAngularVelocity) == "function" then
            setElementAngularVelocity(el, 0, 0, 0)
        end
    end
end

local function teleportPlayerSafely(player, x, y, z, interior, dimension, rotZ, awaitGroundHint, deckZHint)
    local px, py = getElementPosition(player)
    local dx = (tonumber(x) or 0) - (tonumber(px) or 0)
    local dy = (tonumber(y) or 0) - (tonumber(py) or 0)
    local jumpDist2D = math.sqrt(dx * dx + dy * dy)

    releaseGroundFreeze(player)

    local targetInt = tonumber(interior) or 0
    local targetDim = tonumber(dimension) or 0
    local veh = getPedOccupiedVehicle(player)
    local movedVeh = nil

    if isElement(veh) and getPedOccupiedVehicleSeat(player) == 0 and targetInt == 0 then
        clearSupermanState(player)
        movedVeh = veh
        local _, _, rz = getElementRotation(veh)
        local targetRot = tonumber(rotZ)
        if targetRot == nil then
            targetRot = rz or 0
        end
        setElementInterior(veh, targetInt)
        setElementDimension(veh, targetDim)
        setElementPosition(veh, x, y, z + 1.0)
        setElementRotation(veh, 0, 0, targetRot)
        if type(setElementVelocity) == "function" then
            setElementVelocity(veh, 0, 0, 0)
        end
        if type(setElementAngularVelocity) == "function" then
            setElementAngularVelocity(veh, 0, 0, 0)
        end
        local occs = getVehicleOccupants(veh)
        if type(occs) == "table" then
            for _, occ in pairs(occs) do
                if isElement(occ) then
                    setElementInterior(occ, targetInt)
                    setElementDimension(occ, targetDim)
                    if type(setCameraInterior) == "function" and getElementType(occ) == "player" then
                        setCameraInterior(occ, targetInt)
                    end
                end
            end
        end
    else
        if targetInt ~= 0 then
            clearSupermanState(player)
        end
        if isElement(veh) then
            removePedFromVehicle(player)
        end
        local footZ = (targetInt == 0) and (z + 1.0) or (z + 0.5)
        setElementInterior(player, targetInt)
        setElementDimension(player, targetDim)
        setElementPosition(player, x, y, footZ)
        if tonumber(rotZ) ~= nil then
            setElementRotation(player, 0, 0, tonumber(rotZ))
        end
        if type(setElementVelocity) == "function" then
            setElementVelocity(player, 0, 0, 0)
        end
        if type(setPedAnimation) == "function" then
            setPedAnimation(player, false)
        end
        if type(setCameraInterior) == "function" then
            setCameraInterior(player, targetInt)
        end
        if type(setCameraTarget) == "function" then
            setCameraTarget(player, player)
        end
    end

    if targetInt == 0 and (awaitGroundHint == true or (movedVeh ~= nil and jumpDist2D > 250.0)) then
        local freezeTarget = movedVeh or player
        if type(setElementFrozen) == "function" and isElement(freezeTarget) then
            setElementFrozen(freezeTarget, true)
            nextGroundToken = nextGroundToken + 1
            local token = nextGroundToken
            local targetGroundZ = tonumber(deckZHint) or z
            local safetyTimer = nil
            if type(setTimer) == "function" then
                safetyTimer = setTimer(function(p, expectedToken)
                    local cur = pendingGroundFreeze[p]
                    if cur and cur.token == expectedToken then
                        releaseGroundFreeze(p)
                    end
                end, 5000, 1, player, token)
            end
            pendingGroundFreeze[player] = {
                token = token,
                element = freezeTarget,
                timer = safetyTimer,
                x = x,
                y = y,
                targetZ = targetGroundZ,
            }
            triggerClientEvent(
                player,
                "gtasa:fr:awaitGround",
                resourceRoot,
                token,
                x,
                y,
                targetGroundZ
            )
        end
    end
end

local function buildStatusSnapshot(player)
    local allCfg = {}
    local poolUsage = nil
    local clustersCount = 0
    if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
        local cfg = exports.gtasa_core:getAllConfig()
        if type(cfg) == "table" then
            for k, entry in pairs(cfg) do
                allCfg[k] = (type(entry) == "table") and entry.value or entry
            end
        end
        poolUsage = exports.gtasa_core:getPoolUsage()
        local clusters = exports.gtasa_core:getSpatialClusters()
        if type(clusters) == "table" then
            clustersCount = #clusters
        end
    end

    local navStats = nil
    if isResourceRunning("gtasa_nav") and exports and exports.gtasa_nav then
        navStats = exports.gtasa_nav:getStats()
    end

    local playersList = {}
    local allPlayers = getElementsByType("player")
    for i = 1, #allPlayers do
        local p = allPlayers[i]
        if isElement(p) then
            local px, py, pz = getElementPosition(p)
            table.insert(playersList, {
                name = getPlayerName(p) or "Player",
                isSelf = (p == player),
                x = px or 0,
                y = py or 0,
                z = pz or 0,
            })
        end
    end

    local veh = getPedOccupiedVehicle(player)
    local vehProof = false
    if isElement(veh) and type(isVehicleDamageProof) == "function" then
        vehProof = isVehicleDamageProof(veh) == true
    end

    local playerStats = {}
    if type(GtasaFreeroamData.PLAYER_STATS) == "table" then
        for i = 1, #GtasaFreeroamData.PLAYER_STATS do
            local st = GtasaFreeroamData.PLAYER_STATS[i]
            local curVal = (type(getPedStat) == "function" and getPedStat(player, st.id)) or st.default or 0
            playerStats[st.id] = math.floor(tonumber(curVal) or st.default or 0)
        end
    end

    return {
        config = allCfg,
        pool = poolUsage,
        clusters = clustersCount,
        nav = navStats,
        players = playersList,
        gravity = (type(getGravity) == "function" and getGravity()) or GtasaFreeroamData.DEFAULT_GRAVITY,
        gameSpeed = (type(getGameSpeed) == "function" and getGameSpeed()) or GtasaFreeroamData.DEFAULT_GAME_SPEED,
        godmode = getElementData(player, "gtasa:godmode") == true,
        vehProof = vehProof,
        skin = getElementModel(player) or 0,
        stats = playerStats,
    }
end

local function pushStatusToPlayer(player)
    if isElement(player) then
        triggerClientEvent(player, "gtasa:fr:statusData", resourceRoot, buildStatusSnapshot(player))
    end
end

-- ============================================================================
-- Remote Handlers (Open to all coop players, validated & rate-limited)
-- ============================================================================

local function handleSpawnVehicle(modelId)
    local player = validateRemote("spawnVehicle")
    if not player then
        return
    end
    local ok, validModel = GtasaFreeroamLogic.validateVehicleModel(modelId)
    if not ok then
        notify(player, "Modelo de veiculo invalido.", 230, 80, 80)
        return
    end

    clearSupermanState(player)

    local oldVeh = getPedOccupiedVehicle(player)
    if isElement(oldVeh) then
        removePedFromVehicle(player)
    end

    local px, py, pz = getElementPosition(player)
    local _, _, rz = getElementRotation(player)
    local pInt = getElementInterior(player) or 0
    local pDim = getElementDimension(player) or 0
    local rad = math.rad(rz or 0)
    local sx = px - math.sin(rad) * 3.0
    local sy = py + math.cos(rad) * 3.0
    local sz = pz + 1.0

    local veh = createVehicle(validModel, sx, sy, sz, 0, 0, rz or 0)
    if not veh then
        notify(player, "Falha ao criar veiculo.", 230, 80, 80)
        return
    end
    setElementInterior(veh, pInt)
    setElementDimension(veh, pDim)
    warpPedIntoVehicle(player, veh, 0)

    local evicted = vehicleTracker.track(player, veh)
    if evicted and isElement(evicted) then
        if hasOtherPlayerOccupant(evicted, player) then
            markVehicleOrphaned(evicted)
        else
            if getPedOccupiedVehicle(player) == evicted then
                removePedFromVehicle(player)
            end
            destroyElement(evicted)
        end
    end

    notify(player, "Veiculo #" .. tostring(validModel) .. " spawnado!")
end

local function getDriverVehicle(player)
    local veh = getPedOccupiedVehicle(player)
    if not isElement(veh) then
        notify(player, "Entre em um veiculo primeiro!", 230, 170, 70)
        return nil
    end
    if getPedOccupiedVehicleSeat(player) ~= 0 then
        notify(player, "Apenas o motorista pode modificar este veiculo!", 230, 170, 70)
        return nil
    end
    if isResourceRunning("gtasa_police") and exports and exports.gtasa_police then
        local okPol, isPol = pcall(function()
            return exports.gtasa_police:isPoliceVehicle(veh)
        end)
        if okPol and isPol == true then
            notify(player, "Nao e possivel modificar uma viatura policial ativa!", 230, 80, 80)
            return nil
        end
    end
    if isResourceRunning("gtasa_traffic") and exports and exports.gtasa_traffic then
        local okTraf, isTraf = pcall(function()
            return exports.gtasa_traffic:isTrafficVehicle(veh)
        end)
        if okTraf and isTraf == true then
            notify(player, "Nao e possivel modificar um veiculo de trafego NPC!", 230, 80, 80)
            return nil
        end
    end
    return veh
end

local function isUpgradeCompatible(veh, upgradeId)
    if type(getVehicleCompatibleUpgrades) == "function" then
        local compat = getVehicleCompatibleUpgrades(veh)
        if type(compat) == "table" and #compat > 0 then
            for i = 1, #compat do
                if compat[i] == upgradeId then
                    return true
                end
            end
            return false
        end
    end
    if GtasaFreeroamData.UNIVERSAL_WHEELS_BY_ID and GtasaFreeroamData.UNIVERSAL_WHEELS_BY_ID[upgradeId] then
        return true
    end
    return false
end

local function getPlayerMaxHealth(player)
    local stat24 = (type(getPedStat) == "function" and getPedStat(player, 24)) or 569
    return GtasaFreeroamLogic.computeMaxHealthForStat(stat24)
end

local function handleVehicleAction(action, arg1, arg2, arg3, arg4)
    local player = validateRemote("vehicleAction")
    if not player then
        return
    end

    if action == "destroy_mine" then
        local list = vehicleTracker.popAllForPlayer(player)
        local count = 0
        local spared = 0
        for i = 1, #list do
            local targetVeh = list[i]
            if isElement(targetVeh) then
                if hasOtherPlayerOccupant(targetVeh, player) then
                    markVehicleOrphaned(targetVeh)
                    spared = spared + 1
                else
                    if getPedOccupiedVehicle(player) == targetVeh then
                        removePedFromVehicle(player)
                    end
                    destroyElement(targetVeh)
                    count = count + 1
                end
            end
        end
        if spared > 0 then
            notify(player, string.format("%d veiculo(s) removido(s) (%d mantido(s) com amigo dentro).", count, spared))
        else
            notify(player, string.format("%d veiculo(s) spawnado(s) removido(s).", count))
        end
        return
    end

    local veh = getDriverVehicle(player)
    if not veh then
        return
    end

    if action == "repair" then
        fixVehicle(veh)
        notify(player, "Veiculo reparado!")
    elseif action == "flip" then
        local vx, vy, vz = getElementPosition(veh)
        local _, _, rz = getElementRotation(veh)
        setElementRotation(veh, 0, 0, rz or 0)
        setElementPosition(veh, vx, vy, vz + 0.8)
        notify(player, "Veiculo desvirado!")
    elseif action == "paint_random" then
        local r = math.random(15, 250)
        local g = math.random(15, 250)
        local b = math.random(15, 250)
        setVehicleColor(veh, r, g, b, r, g, b)
        notify(player, "Nova pintura aplicada!")
    elseif action == "paint_rgb" then
        if arg4 ~= nil then
            local slot = tonumber(arg1)
            if slot ~= 1 and slot ~= 2 then
                notify(player, "Slot de cor invalido (1 ou 2).", 230, 80, 80)
                return
            end
            local okRgb, r, g, b = GtasaFreeroamLogic.validateVehicleColorRGB(arg2, arg3, arg4)
            if not okRgb then
                notify(player, "Cor RGB invalida.", 230, 80, 80)
                return
            end
            local r1, g1, b1, r2, g2, b2 = 255, 255, 255, 255, 255, 255
            if type(getVehicleColor) == "function" then
                local cr1, cg1, cb1, cr2, cg2, cb2 = getVehicleColor(veh, true)
                r1 = cr1 or r1
                g1 = cg1 or g1
                b1 = cb1 or b1
                r2 = cr2 or r2
                g2 = cg2 or g2
                b2 = cb2 or b2
            end
            if slot == 1 then
                r1, g1, b1 = r, g, b
            else
                r2, g2, b2 = r, g, b
            end
            setVehicleColor(veh, r1, g1, b1, r2, g2, b2)
            notify(player, string.format("Cor %d aplicada (RGB %d, %d, %d)!", slot, r, g, b))
        else
            local okRgb, r, g, b = GtasaFreeroamLogic.validateVehicleColorRGB(arg1, arg2, arg3)
            if not okRgb then
                notify(player, "Cor RGB invalida.", 230, 80, 80)
                return
            end
            setVehicleColor(veh, r, g, b, r, g, b)
            notify(player, "Cor personalizada aplicada!")
        end
    elseif action == "headlight_rgb" then
        local okRgb, r, g, b = GtasaFreeroamLogic.validateVehicleColorRGB(arg1, arg2, arg3)
        if not okRgb then
            notify(player, "Cor de farol invalida.", 230, 80, 80)
            return
        end
        if type(setVehicleHeadLightColor) == "function" then
            setVehicleHeadLightColor(veh, r, g, b)
            notify(player, string.format("Cor do farol definida (RGB %d, %d, %d)!", r, g, b))
        end
    elseif action == "add_upgrade" then
        local okUpg, upgId = GtasaFreeroamLogic.validateVehicleUpgrade(arg1)
        if not okUpg then
            notify(player, "Peca de upgrade invalida.", 230, 80, 80)
            return
        end
        if not isUpgradeCompatible(veh, upgId) then
            notify(player, "Esta peca nao e compativel com este veiculo.", 230, 170, 70)
            return
        end
        if type(addVehicleUpgrade) == "function" then
            addVehicleUpgrade(veh, upgId)
            notify(player, "Peca #" .. tostring(upgId) .. " instalada!")
        end
    elseif action == "remove_upgrade" then
        local okUpg, upgId = GtasaFreeroamLogic.validateVehicleUpgrade(arg1)
        if not okUpg then
            notify(player, "Peca de upgrade invalida.", 230, 80, 80)
            return
        end
        if type(removeVehicleUpgrade) == "function" then
            removeVehicleUpgrade(veh, upgId)
            notify(player, "Peca #" .. tostring(upgId) .. " removida.")
        end
    elseif action == "clear_upgrades" then
        if type(getVehicleUpgrades) == "function" and type(removeVehicleUpgrade) == "function" then
            local upgs = getVehicleUpgrades(veh)
            if type(upgs) == "table" then
                for i = 1, #upgs do
                    removeVehicleUpgrade(veh, upgs[i])
                end
            end
        end
        if type(setVehiclePaintjob) == "function" then
            setVehiclePaintjob(veh, 3)
        end
        notify(player, "Todos os upgrades e paintjob removidos!")
    elseif action == "paintjob" then
        local okPj, pj = GtasaFreeroamLogic.validatePaintjob(arg1)
        if not okPj then
            notify(player, "Paintjob invalido (0-3).", 230, 80, 80)
            return
        end
        if type(setVehiclePaintjob) == "function" then
            setVehiclePaintjob(veh, pj)
        end
        if pj <= 2 then
            local r2, g2, b2 = 255, 255, 255
            if type(getVehicleColor) == "function" then
                local _, _, _, cr2, cg2, cb2 = getVehicleColor(veh, true)
                r2 = cr2 or r2
                g2 = cg2 or g2
                b2 = cb2 or b2
            end
            setVehicleColor(veh, 255, 255, 255, r2, g2, b2)
            notify(player, string.format("Paintjob %d aplicado!", pj))
        else
            notify(player, "Paintjob removido (pintura lisa).")
        end
    elseif action == "plate" then
        local okPlate, cleanText = GtasaFreeroamLogic.validatePlateText(arg1)
        if not okPlate then
            notify(player, "Placa invalida (1-8 chars: A-Z, 0-9, espaco ou hifen).", 230, 80, 80)
            return
        end
        if type(setVehiclePlateText) == "function" then
            setVehiclePlateText(veh, cleanText)
            notify(player, "Placa alterada para: " .. cleanText)
        end
    elseif action == "toggle_lights" then
        if type(setVehicleOverrideLights) == "function" then
            local cur = 0
            if type(getVehicleOverrideLights) == "function" then
                cur = getVehicleOverrideLights(veh) or 0
            end
            local nextState = (cur == 2) and 1 or 2
            setVehicleOverrideLights(veh, nextState)
            notify(player, nextState == 2 and "Farois LIGADOS!" or "Farois DESLIGADOS.")
        end
    elseif action == "toggle_engine" then
        if type(setVehicleEngineState) == "function" then
            local cur = true
            if type(getVehicleEngineState) == "function" then
                cur = getVehicleEngineState(veh) ~= false
            end
            local nextState = not cur
            setVehicleEngineState(veh, nextState)
            notify(player, nextState and "Motor LIGADO!" or "Motor DESLIGADO.")
        end
    elseif action == "toggle_lock" then
        if type(setVehicleLocked) == "function" then
            local cur = false
            if type(isVehicleLocked) == "function" then
                cur = isVehicleLocked(veh) == true
            end
            local nextState = not cur
            setVehicleLocked(veh, nextState)
            notify(player, nextState and "Portas TRANCADAS!" or "Portas DESTRANCADAS.")
        end
    elseif action == "nitro" then
        if type(addVehicleUpgrade) == "function" then
            addVehicleUpgrade(veh, 1010)
            notify(player, "Nitro 10x instalado!")
        end
    elseif action == "upgrades" then
        if type(addVehicleUpgrade) == "function" then
            addVehicleUpgrade(veh, 1010) -- Nitro 10x
            addVehicleUpgrade(veh, 1087) -- Hydraulics
            addVehicleUpgrade(veh, 1079) -- Cutter wheels
            notify(player, "Nitro + Hidraulica + Rodas instalados!")
        end
    elseif action == "toggle_proof" then
        local cur = (type(isVehicleDamageProof) == "function") and (isVehicleDamageProof(veh) == true) or false
        local nextVal = not cur
        setVehicleDamageProof(veh, nextVal)
        notify(player, nextVal and "Carro indestrutivel ATIVADO!" or "Carro indestrutivel DESATIVADO.")
        pushStatusToPlayer(player)
    end
end

local function handleSetSkin(skinId)
    local player = validateRemote("setSkin")
    if not player then
        return
    end
    local ok, validSkin = GtasaFreeroamLogic.validateSkinId(skinId)
    if not ok then
        notify(player, "ID de skin invalido (0-312).", 230, 80, 80)
        return
    end
    setElementModel(player, validSkin)
    coreSaveProfile(player)
    notify(player, "Skin alterada para #" .. tostring(validSkin) .. ".")
    pushStatusToPlayer(player)
end

local function handleCjClothes(itemId)
    local player = validateRemote("cjClothes")
    if not player then
        return
    end
    local skin = getElementModel(player) or 0
    local ok, itemOrErr = GtasaFreeroamLogic.validateClothesAction(itemId, skin)
    if not ok then
        if itemOrErr == "cj_only" then
            notify(player, "Roupas customizadas so funcionam na skin do CJ (ID 0)!", 240, 180, 70)
        else
            notify(player, "Peca de roupa invalida.", 230, 80, 80)
        end
        return
    end

    if itemOrErr.clearAll then
        if type(removePedClothes) == "function" then
            for slot = 0, 17 do
                removePedClothes(player, slot)
            end
        end
        coreSaveProfile(player)
        notify(player, "Todas as roupas extras do CJ foram removidas.")
        return
    end

    if itemOrErr.remove then
        if type(removePedClothes) == "function" then
            removePedClothes(player, itemOrErr.slot)
        end
    elseif type(getClothesByTypeIndex) == "function" and type(addPedClothes) == "function" then
        local tex, mod = getClothesByTypeIndex(itemOrErr.slot, itemOrErr.index)
        if tex and mod then
            addPedClothes(player, tex, mod, itemOrErr.slot)
        end
    end
    coreSaveProfile(player)
    notify(player, "Visual CJ atualizado: " .. tostring(itemOrErr.name))
end

local function handlePlayerAction(action, value)
    local player = validateRemote("playerAction")
    if not player then
        return
    end

    if action == "heal" then
        local maxHp = getPlayerMaxHealth(player)
        setElementHealth(player, maxHp)
        setPedArmor(player, 100)
        notify(player, string.format("Vida (%d HP) e colete restaurados!", maxHp))
    elseif action == "jetpack" then
        local nextState = not hasJetpack(player)
        setJetpack(player, nextState)
        notify(player, nextState and "Jetpack equipado!" or "Jetpack removido.")
    elseif action == "weapon_pack" then
        for i = 1, #GtasaFreeroamData.FULL_WEAPON_PACK do
            local w = GtasaFreeroamData.FULL_WEAPON_PACK[i]
            giveWeapon(player, w.id, w.ammo, false)
        end
        coreSaveProfile(player)
        notify(player, "Pacote completo de armas entregue!")
    elseif action == "clear_weapons" then
        takeAllWeapons(player)
        coreSaveProfile(player)
        notify(player, "Todas as armas removidas.")
    elseif action == "give_money" then
        local ok, delta = GtasaFreeroamLogic.validateMoneyDelta(value)
        if not ok then
            notify(player, "Valor de dinheiro invalido.", 230, 80, 80)
            return
        end
        if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
            exports.gtasa_core:adjustPlayerMoney(player, delta)
        else
            local cur = getPlayerMoney(player) or 0
            setPlayerMoney(player, math.max(0, cur + delta))
        end
        coreSaveProfile(player)
        notify(player, string.format("Saldo ajustado em $%d.", delta))
    elseif action == "zero_money" then
        setPlayerMoney(player, 0)
        coreSaveProfile(player)
        notify(player, "Dinheiro zerado.")
    elseif action == "save_profile" then
        coreSaveProfile(player)
        notify(player, "Perfil salvo no SQLite!")
    end
end

local function handleGiveWeapon(weaponId, ammo)
    local player = validateRemote("giveWeapon")
    if not player then
        return
    end
    local ok, wOrErr = GtasaFreeroamLogic.validateWeaponGrant(weaponId, ammo)
    if not ok then
        notify(player, "Arma invalida.", 230, 80, 80)
        return
    end
    giveWeapon(player, wOrErr.id, wOrErr.ammo, true)
    coreSaveProfile(player)
    notify(player, string.format("Equipou %s (%d municao).", wOrErr.name, wOrErr.ammo))
end

local function handleTeleportPreset(presetId)
    local player = validateRemote("teleportPreset")
    if not player then
        return
    end
    local loc = type(presetId) == "string" and GtasaFreeroamData.TELEPORTS_BY_ID[presetId] or nil
    if not loc then
        notify(player, "Destino de teleporte invalido.", 230, 80, 80)
        return
    end
    local tx, ty, tz = loc.x, loc.y, loc.z
    if type(loc.pads) == "table" and #loc.pads > 0 then
        local nextIdx = ((stuntPadIndex[loc.id] or 0) % #loc.pads) + 1
        stuntPadIndex[loc.id] = nextIdx
        local pad = loc.pads[nextIdx]
        if type(pad) == "table" then
            tx = tonumber(pad[1]) or tx
            ty = tonumber(pad[2]) or ty
            tz = tonumber(pad[3]) or tz
        end
    end
    teleportPlayerSafely(player, tx, ty, tz, 0, 0, loc.rot, loc.awaitGround == true, loc.deckZ)
    notify(player, "Teleportado para " .. loc.name .. "!")
end

local function handleTeleportCoords(x, y, z)
    local player = validateRemote("teleportCoords")
    if not player then
        return
    end
    local ok, nx, ny, nz = GtasaFreeroamLogic.validateTeleportCoords(x, y, z)
    if not ok then
        notify(player, "Coordenadas fora dos limites do mapa.", 230, 80, 80)
        return
    end
    teleportPlayerSafely(player, nx, ny, nz, 0, 0, nil, false, nz)
    notify(player, string.format("Teleportado para (%.0f, %.0f).", nx, ny))
end

local function handleTeleportPlayer(targetName)
    local player = validateRemote("teleportPlayer")
    if not player then
        return
    end
    if type(targetName) ~= "string" or targetName == "" then
        return
    end
    local players = getElementsByType("player")
    local target = nil
    for i = 1, #players do
        if getPlayerName(players[i]) == targetName then
            target = players[i]
            break
        end
    end
    if not isElement(target) or target == player then
        notify(player, "Jogador destino nao encontrado.", 230, 170, 70)
        return
    end
    local tx, ty, tz = getElementPosition(target)
    local tInt = getElementInterior(target) or 0
    local tDim = getElementDimension(target) or 0
    teleportPlayerSafely(player, tx + 2.0, ty + 2.0, tz + 0.5, tInt, tDim, nil, tInt == 0, tz)
    notify(player, "Teleportado ate " .. tostring(targetName) .. "!")
end

local function handleGroundReady(token, groundZ)
    local player = validateClient("groundReady")
    if not player then
        return
    end
    local entry = pendingGroundFreeze[player]
    if entry and entry.token == tonumber(token) then
        releaseGroundFreeze(player, groundZ)
    end
end

local function handleSetWanted(stars)
    local player = validateRemote("setWanted")
    if not player then
        return
    end
    local ok, validStars = GtasaFreeroamLogic.validateWantedStars(stars)
    if not ok then
        return
    end
    if isResourceRunning("gtasa_police") and exports and exports.gtasa_police then
        exports.gtasa_police:setWantedLevel(player, validStars, "freeroam_menu")
    else
        setPlayerWantedLevel(player, validStars)
    end
    notify(player, string.format("Nivel de procurado definido para %d estrela(s).", validStars))
end

local function handleSetWeather(weatherId)
    local player = validateRemote("setWeather")
    if not player then
        return
    end
    local ok, wid = GtasaFreeroamLogic.validateWeatherId(weatherId)
    if not ok then
        return
    end
    setWeather(wid)
    outputChatBox(
        string.format("[Sandbox] %s alterou o clima para #%d.", getPlayerName(player) or "Player", wid),
        root,
        120,
        200,
        255
    )
end

local function handleSetTime(hour, minute)
    local player = validateRemote("setTime")
    if not player then
        return
    end
    local ok, h, m = GtasaFreeroamLogic.validateTime(hour, minute)
    if not ok then
        notify(player, "Horario invalido.", 230, 80, 80)
        return
    end
    setTime(h, m)
    outputChatBox(
        string.format("[Sandbox] %s alterou o horario para %02d:%02d.", getPlayerName(player) or "Player", h, m),
        root,
        120,
        200,
        255
    )
end

local function handleSetConfig(key, value)
    local player = validateRemote("setConfig")
    if not player then
        return
    end
    local okKey = GtasaFreeroamLogic.validateConfigKey(key)
    if not okKey then
        notify(player, "Configuracao nao permitida: " .. tostring(key), 230, 80, 80)
        return
    end
    if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
        local ok, err = exports.gtasa_core:setConfig(key, value)
        if not ok then
            notify(player, "Valor invalido para " .. tostring(key) .. ": " .. tostring(err), 230, 80, 80)
            return
        end
        outputChatBox(
            string.format(
                "[Sandbox] %s ajustou %s = %s.",
                getPlayerName(player) or "Player",
                tostring(key),
                tostring(value)
            ),
            root,
            120,
            220,
            160
        )
        pushStatusToPlayer(player)
    end
end

local function handleSetChaos(kind, value)
    local player = validateRemote("setChaos")
    if not player then
        return
    end

    if kind == "gravity" then
        local ok, g = GtasaFreeroamLogic.validateGravity(value)
        if not ok then
            notify(player, "Gravidade fora do limite (0.001 - 0.05).", 230, 80, 80)
            return
        end
        applyWorldGravity(g)
        outputChatBox(
            string.format("[Sandbox] %s alterou a gravidade para %.3f.", getPlayerName(player) or "Player", g),
            root,
            240,
            190,
            90
        )
    elseif kind == "game_speed" then
        local ok, spd = GtasaFreeroamLogic.validateGameSpeed(value)
        if not ok then
            notify(player, "Velocidade fora do limite (0.25x - 3.0x).", 230, 80, 80)
            return
        end
        if type(setGameSpeed) == "function" then
            setGameSpeed(spd)
        end
        outputChatBox(
            string.format(
                "[Sandbox] %s alterou a velocidade do jogo para %.2fx.",
                getPlayerName(player) or "Player",
                spd
            ),
            root,
            240,
            190,
            90
        )
    elseif kind == "godmode" then
        local enabled = (value == true)
        setElementData(player, "gtasa:godmode", enabled)
        if enabled then
            setElementHealth(player, getPlayerMaxHealth(player))
        end
        notify(player, enabled and "Modo Imortal (Godmode) ATIVADO!" or "Modo Imortal DESATIVADO.")
    end

    pushStatusToPlayer(player)
end

local function handleSetStat(statId, value)
    local player = validateRemote("setStat")
    if not player then
        return
    end
    local ok, validId, clampedVal = GtasaFreeroamLogic.validatePedStat(statId, value)
    if not ok then
        notify(player, "Stat ou valor invalido.", 230, 80, 80)
        return
    end
    if type(setPedStat) == "function" then
        setPedStat(player, validId, clampedVal)
    end
    if validId == 24 then
        setElementHealth(player, GtasaFreeroamLogic.computeMaxHealthForStat(clampedVal))
    end
    coreSaveProfile(player)
    local statDef = GtasaFreeroamData.PLAYER_STATS_BY_ID and GtasaFreeroamData.PLAYER_STATS_BY_ID[validId]
    local statName = statDef and statDef.name or ("Stat #" .. tostring(validId))
    notify(player, string.format("%s ajustado para %d!", statName, clampedVal))
    pushStatusToPlayer(player)
end

local function handleApplyStatPreset(presetId)
    local player = validateRemote("applyStatPreset")
    if not player then
        return
    end
    local ok, preset = GtasaFreeroamLogic.validateStatPreset(presetId)
    if not ok then
        notify(player, "Preset de stats invalido.", 230, 80, 80)
        return
    end
    if type(preset.stats) == "table" and type(setPedStat) == "function" then
        for sid, sval in pairs(preset.stats) do
            local okStat, validId, clampedVal = GtasaFreeroamLogic.validatePedStat(sid, sval)
            if okStat then
                setPedStat(player, validId, clampedVal)
            end
        end
    end
    if preset.heal == true or (type(preset.stats) == "table" and preset.stats[24] ~= nil) then
        setElementHealth(player, getPlayerMaxHealth(player))
    end
    coreSaveProfile(player)
    notify(player, "Preset aplicado: " .. tostring(preset.name) .. "!")
    pushStatusToPlayer(player)
end

local function handleRequestStatus()
    local player = validateRemote("requestStatus")
    if not player then
        return
    end
    pushStatusToPlayer(player)
end

local function handleSetSuperman(isFlying)
    local player
    if isFlying == true then
        player = validateRemote("setSuperman")
    else
        player = validateClient("setSuperman")
    end
    if not player then
        return
    end
    if type(isPedDead) == "function" and isPedDead(player) then
        setElementData(player, "gtasa:superman", false)
        return
    end

    if isFlying == true then
        if isPlayerInAnyVehicle(player) or (getElementInterior(player) or 0) ~= 0 then
            setElementData(player, "gtasa:superman", false)
            return
        end
        if hasJetpack(player) then
            setJetpack(player, false)
        end
        setElementData(player, "gtasa:superman", true)
    else
        setElementData(player, "gtasa:superman", false)
    end
end

local function handleVehicleStartEnter(enteringPlayer)
    if isElement(enteringPlayer) and getElementData(enteringPlayer, "gtasa:superman") == true then
        cancelEvent()
    end
end

local function handlePlayerVehicleEnter()
    if isElement(source) and getElementData(source, "gtasa:superman") == true then
        removePedFromVehicle(source)
        setElementData(source, "gtasa:superman", false)
    end
end

local function handlePlayerStealthKill(targetPlayer)
    local attackerFlying = isElement(source) and getElementData(source, "gtasa:superman") == true
    local targetFlying = isElement(targetPlayer) and getElementData(targetPlayer, "gtasa:superman") == true
    if attackerFlying or targetFlying then
        cancelEvent()
    end
end

local function handlePlayerJoin()
    applyGravityToPlayer(source, currentWorldGravity)
    outputChatBox(
        "[Sandbox] Pressione F1 (ou /menu) para abrir o ModMenu | M para Mapa de Localizacao | F11 para Radar.",
        source,
        110,
        220,
        255
    )
end

local function handlePlayerResourceStart(loadedResource)
    if loadedResource == resource and isElement(source) then
        applyGravityToPlayer(source, currentWorldGravity)
        triggerClientEvent(source, "gtasa:fr:syncGravity", resourceRoot, currentWorldGravity)
    end
end

local function handlePlayerSpawn()
    applyGravityToPlayer(source, currentWorldGravity)
end

local function handlePlayerWasted()
    releaseGroundFreeze(source)
    clearSupermanState(source)
end

local function handlePlayerQuit()
    local player = source
    releaseGroundFreeze(player)
    clearSupermanState(player)
    rateLimiter.clearPlayer(player)
    local list = vehicleTracker.popAllForPlayer(player)
    for i = 1, #list do
        local veh = list[i]
        if isElement(veh) then
            if hasOtherPlayerOccupant(veh, player) then
                markVehicleOrphaned(veh)
            else
                destroyElement(veh)
            end
        end
    end
end

local function handleElementDestroy()
    if source and getElementType(source) == "vehicle" then
        vehicleTracker.removeVehicle(source)
        orphanedFreeroamVehicles[source] = nil
    end
end

local function handleElementDataChange(theKey, oldValue, _newValue)
    if isRevertingElementData then
        return
    end
    if client == nil then
        return
    end
    if type(theKey) == "string" and string.sub(theKey, 1, 6) == "gtasa:" then
        isRevertingElementData = true
        if oldValue == nil and type(removeElementData) == "function" then
            removeElementData(source, theKey)
        else
            setElementData(source, theKey, oldValue)
        end
        isRevertingElementData = false
    end
end

local function handleResourceStop()
    stopOrphanCleanupTimer()
    local frozenPlayers = {}
    for p, _ in pairs(pendingGroundFreeze) do
        table.insert(frozenPlayers, p)
    end
    for i = 1, #frozenPlayers do
        releaseGroundFreeze(frozenPlayers[i])
    end
    local all = vehicleTracker.popAll()
    for i = 1, #all do
        if isElement(all[i]) then
            destroyElement(all[i])
        end
    end
    local orphans = {}
    for veh, _ in pairs(orphanedFreeroamVehicles) do
        table.insert(orphans, veh)
    end
    orphanedFreeroamVehicles = {}
    for i = 1, #orphans do
        if isElement(orphans[i]) and not hasAnyPlayerOccupant(orphans[i]) then
            destroyElement(orphans[i])
        end
    end
    local players = getElementsByType("player")
    for i = 1, #players do
        clearSupermanState(players[i])
    end
end

addEventHandler("gtasa:fr:spawnVehicle", root, handleSpawnVehicle)
addEventHandler("gtasa:fr:vehicleAction", root, handleVehicleAction)
addEventHandler("gtasa:fr:setSkin", root, handleSetSkin)
addEventHandler("gtasa:fr:cjClothes", root, handleCjClothes)
addEventHandler("gtasa:fr:playerAction", root, handlePlayerAction)
addEventHandler("gtasa:fr:giveWeapon", root, handleGiveWeapon)
addEventHandler("gtasa:fr:teleportPreset", root, handleTeleportPreset)
addEventHandler("gtasa:fr:teleportCoords", root, handleTeleportCoords)
addEventHandler("gtasa:fr:teleportPlayer", root, handleTeleportPlayer)
addEventHandler("gtasa:fr:groundReady", root, handleGroundReady)
addEventHandler("gtasa:fr:setWanted", root, handleSetWanted)
addEventHandler("gtasa:fr:setWeather", root, handleSetWeather)
addEventHandler("gtasa:fr:setTime", root, handleSetTime)
addEventHandler("gtasa:fr:setConfig", root, handleSetConfig)
addEventHandler("gtasa:fr:setChaos", root, handleSetChaos)
addEventHandler("gtasa:fr:requestStatus", root, handleRequestStatus)
addEventHandler("gtasa:fr:setStat", root, handleSetStat)
addEventHandler("gtasa:fr:applyStatPreset", root, handleApplyStatPreset)
addEventHandler("gtasa:fr:setSuperman", root, handleSetSuperman)

addEventHandler("onPlayerJoin", root, handlePlayerJoin)
addEventHandler("onPlayerResourceStart", root, handlePlayerResourceStart)
addEventHandler("onPlayerSpawn", root, handlePlayerSpawn)
addEventHandler("onPlayerWasted", root, handlePlayerWasted)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onVehicleStartEnter", root, handleVehicleStartEnter)
addEventHandler("onPlayerVehicleEnter", root, handlePlayerVehicleEnter)
addEventHandler("onPlayerStealthKill", root, handlePlayerStealthKill)
addEventHandler("onElementDestroy", root, handleElementDestroy)
addEventHandler("onElementDataChange", root, handleElementDataChange)
addEventHandler("onResourceStop", resourceRoot, handleResourceStop)
