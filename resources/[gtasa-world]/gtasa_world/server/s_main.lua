-- luacheck: globals root resourceRoot resource exports source client
-- luacheck: globals isElement getElementType getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementRotation setElementRotation getElementInterior setElementInterior
-- luacheck: globals getElementDimension setElementDimension getElementHealth setElementHealth
-- luacheck: globals getPedArmor setPedArmor getElementModel setElementModel
-- luacheck: globals getElementData setElementData getElementSyncer isPedDead
-- luacheck: globals createPed createVehicle createMarker createBlip destroyElement
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat getVehicleOccupants getVehicleOccupant
-- luacheck: globals removePedFromVehicle fixVehicle setVehicleColor getVehicleColor
-- luacheck: globals getPlayerMoney setPlayerMoney giveWeapon takeAllWeapons getPedWeapon getPedTotalAmmo
-- luacheck: globals spawnPlayer fadeCamera setCameraTarget setPedAnimation
-- luacheck: globals addEvent addEventHandler triggerEvent triggerClientEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals addCommandHandler outputChatBox outputDebugString
-- luacheck: globals setTime setWeather getWeather setMinuteDuration
-- luacheck: globals getResourceFromName getResourceState
-- luacheck: globals createTeam setTeamFriendlyFire setPlayerTeam
-- luacheck: globals setGarageOpen addPedClothes removePedClothes getClothesByTypeIndex
-- luacheck: globals GtasaWorldData GtasaWorldLogic GtasaRobberyLogic
-- luacheck: globals getNearestHospital getNearestPoliceStation triggerBustedRespawn
-- luacheck: globals isEmergencyVehicle getStoreRobberyState

local WORLD_BASE = "resources/[gtasa-world]/gtasa_world/"
if not GtasaWorldData then
    dofile(WORLD_BASE .. "shared/g_world_data.lua")
end
if not GtasaWorldLogic then
    dofile(WORLD_BASE .. "server/s_world_logic.lua")
end
if not GtasaRobberyLogic then
    dofile(WORLD_BASE .. "server/s_robbery_logic.lua")
end

-- Server-only custom events (allowRemote = false)
addEvent("gtasa:onPayNSprayUsed", false)
addEvent("gtasa:onPlayerWastedHandled", false)
addEvent("gtasa:onStoreRobberyStarted", false)

-- Remote client -> server events (allowRemote = true, strict client validation)
addEvent("gtasa:world:buyAmmu", true)
addEvent("gtasa:world:buyFood", true)
addEvent("gtasa:world:buyClothes", true)
addEvent("gtasa:world:setSkin", true)
addEvent("gtasa:world:aimAtClerk", true)
addEvent("gtasa:world:shotClerk", true)
addEvent("gtasa:world:claimRegister", true)
addEvent("gtasa:world:clientReady", true)

local REMOTE_RATE_LIMIT_MS = 500

local worldConfig = {
    minute_duration_ms = 60000,
    keep_weapons_on_wasted = false,
    robbery_cooldown_sec = 300,
    friendly_fire = true,
}

local robberyManager = GtasaRobberyLogic.createManager({
    defaultCooldownSec = worldConfig.robbery_cooldown_sec,
})

local worldInitialized = false
local coopTeam = nil
local weatherTimer = nil
local parkedCheckTimer = nil

local markerActions = {}
local roomClerks = {}
local clerkPrimaryStoreId = {}
local clerkRoomKey = {}
local clerkActiveStoreId = {}
local clerkCombatState = {}
local robberyTimers = {}
local clerkRespawnTimers = {}
local respawnTimers = {}
local playerTeleportCooldown = {}
local playerReturnExterior = {}
local playerCurrentStore = {}
local lastRemoteTick = {}
local readyPlayers = {}
local pnsVehicleCooldown = {}
local pnsColorIndex = 0
local parkedVehicles = {}
local parkedRespawnTimers = {}
local worldBlips = {}

local function isCoreRunning()
    if type(getResourceFromName) ~= "function" then
        return false
    end
    local res = getResourceFromName("gtasa_core")
    if not res then
        return false
    end
    if type(getResourceState) == "function" then
        return getResourceState(res) == "running"
    end
    return true
end

local function coreGetConfig(key, defaultVal)
    if isCoreRunning() and exports and exports.gtasa_core then
        local val = exports.gtasa_core:getConfig(key, defaultVal)
        if val ~= nil then
            return val
        end
    end
    return defaultVal
end

local function coreAdjustMoney(player, delta)
    if isCoreRunning() and exports and exports.gtasa_core then
        return exports.gtasa_core:adjustPlayerMoney(player, delta)
    end
    if not isElement(player) or getElementType(player) ~= "player" then
        return false, 0
    end
    local cur = getPlayerMoney(player) or 0
    local nextBal = cur + math.floor(tonumber(delta) or 0)
    if nextBal < 0 then
        return false, cur
    end
    setPlayerMoney(player, nextBal)
    return true, nextBal
end

local function coreChargeFee(player, amount)
    if isCoreRunning() and exports and exports.gtasa_core then
        return exports.gtasa_core:chargeFee(player, amount)
    end
    if not isElement(player) or getElementType(player) ~= "player" then
        return 0, 0
    end
    local cur = getPlayerMoney(player) or 0
    local req = math.max(0, math.floor(tonumber(amount) or 0))
    local charged = math.min(cur, req)
    local newBal = cur - charged
    setPlayerMoney(player, newBal)
    return charged, newBal
end

local function coreSaveProfile(player)
    if isCoreRunning() and exports and exports.gtasa_core then
        return exports.gtasa_core:savePlayerProfile(player) == true
    end
    return false
end

local function coreGetRegionAt(x, y, z)
    if isCoreRunning() and exports and exports.gtasa_core then
        local reg = exports.gtasa_core:getRegionAt(x, y, z)
        if type(reg) == "string" then
            return reg
        end
    end
    return "LS"
end

local function makeRoomKey(def)
    local anchor = def.exit or def.enter
    return tostring(def.interior)
        .. ":"
        .. tostring(math.floor(anchor.x))
        .. ":"
        .. tostring(math.floor(anchor.y))
end

local function validateRemoteClient()
    if not isElement(client) or getElementType(client) ~= "player" then
        outputDebugString("[gtasa_world] Evento remoto rejeitado: client invalido.", 2)
        return nil
    end
    if source ~= resourceRoot and source ~= client then
        outputDebugString("[gtasa_world] Evento remoto rejeitado: possivel spoofing (source ~= client).", 2)
        return nil
    end
    return client
end

local function checkRemoteRateLimit(player, evtName)
    local now = getTickCount()
    local byPlayer = lastRemoteTick[player]
    if not byPlayer then
        byPlayer = {}
        lastRemoteTick[player] = byPlayer
    end
    local prev = byPlayer[evtName]
    if prev ~= nil and (now - prev) < REMOTE_RATE_LIMIT_MS then
        return false
    end
    byPlayer[evtName] = now
    return true
end

local function sendSyncConfigToPlayer(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    triggerClientEvent(player, "gtasa:world:syncConfig", resourceRoot, {
        friendly_fire = worldConfig.friendly_fire == true,
    })
end

local function notifyPlayer(player, msg, r, g, b)
    if isElement(player) and getElementType(player) == "player" then
        outputChatBox(msg, player, r or 230, g or 220, b or 120)
        triggerClientEvent(player, "gtasa:world:notify", resourceRoot, msg, r or 230, g or 220, b or 120)
    end
end

local function collectWeaponsSnapshot(player)
    local list = {}
    for slot = 0, 12 do
        local wId = getPedWeapon(player, slot)
        local wAmmo = getPedTotalAmmo(player, slot)
        if type(wId) == "number" and wId > 0 and type(wAmmo) == "number" and wAmmo > 0 then
            table.insert(list, { id = wId, ammo = wAmmo })
        end
    end
    return list
end

local function applyFriendlyFireSetting(shouldBroadcast)
    if type(createTeam) == "function" and type(setTeamFriendlyFire) == "function" then
        if not coopTeam or not isElement(coopTeam) then
            coopTeam = createTeam("Coop", 220, 220, 220)
        end
        if coopTeam and isElement(coopTeam) then
            setTeamFriendlyFire(coopTeam, worldConfig.friendly_fire == true)
            if type(setPlayerTeam) == "function" then
                local players = getElementsByType("player")
                for i = 1, #players do
                    setPlayerTeam(players[i], coopTeam)
                end
            end
        end
    end
    if shouldBroadcast then
        for p, isReady in pairs(readyPlayers) do
            if isReady and isElement(p) then
                sendSyncConfigToPlayer(p)
            end
        end
    end
end

local function syncConfigFromCore()
    worldConfig.minute_duration_ms = coreGetConfig("minute_duration_ms", 60000)
    worldConfig.keep_weapons_on_wasted = coreGetConfig("keep_weapons_on_wasted", false) == true
    worldConfig.robbery_cooldown_sec = coreGetConfig("robbery_cooldown_sec", 300)
    worldConfig.friendly_fire = coreGetConfig("friendly_fire", true) == true

    setMinuteDuration(worldConfig.minute_duration_ms)
    applyFriendlyFireSetting(false)
end

local function getClerkForStore(storeId)
    local def = GtasaWorldData.INTERIORS_BY_ID[storeId]
    if not def then
        return nil
    end
    local rKey = makeRoomKey(def)
    local ped = roomClerks[rKey]
    if ped and isElement(ped) then
        return ped
    end
    return nil
end

local function stopClerkCombat(ped)
    if not ped then
        return
    end
    clerkCombatState[ped] = nil
    if isElement(ped) then
        triggerClientEvent(root, "gtasa:world:clerkCombat", resourceRoot, ped, nil, false)
    end
end

local function cancelStoreTimer(storeId)
    local t = robberyTimers[storeId]
    if t and isTimer(t) then
        killTimer(t)
    end
    robberyTimers[storeId] = nil
end

local function spawnClerkForRoom(def, rKey)
    if not def or not def.clerk then
        return nil
    end
    local existing = roomClerks[rKey]
    if existing and isElement(existing) then
        stopClerkCombat(existing)
        clerkPrimaryStoreId[existing] = nil
        clerkRoomKey[existing] = nil
        clerkActiveStoreId[existing] = nil
        destroyElement(existing)
    end

    local ped = createPed(def.clerk.skin, def.clerk.x, def.clerk.y, def.clerk.z, def.clerk.rot)
    if not ped then
        return nil
    end
    setElementInterior(ped, def.interior)
    setElementDimension(ped, def.dimension or 0)
    setElementData(ped, "gtasa:clerkStoreId", def.id)
    if def.category == "ammu_nation" and def.clerk.weapon then
        giveWeapon(ped, def.clerk.weapon, 999, true)
    end

    roomClerks[rKey] = ped
    clerkPrimaryStoreId[ped] = def.id
    clerkRoomKey[ped] = rKey
    clerkActiveStoreId[ped] = nil
    return ped
end

local function spawnParkedVehicle(def)
    local veh = createVehicle(def.model, def.x, def.y, def.z, 0, 0, def.rz or 0)
    if veh then
        setElementInterior(veh, 0)
        setElementDimension(veh, 0)
        parkedVehicles[veh] = def
    end
    return veh
end

local function cancelPlayerRobberies(player)
    local cancelled = robberyManager.cancelAllForPlayer(player, getTickCount())
    for i = 1, #cancelled do
        local item = cancelled[i]
        cancelStoreTimer(item.storeId)
        local ped = getClerkForStore(item.storeId)
        if ped and isElement(ped) then
            if clerkActiveStoreId[ped] == item.storeId then
                clerkActiveStoreId[ped] = nil
            end
            setPedAnimation(ped, false)
            stopClerkCombat(ped)
        end
    end
    return #cancelled > 0
end

-- ============================================================================
-- Exported Server Functions (5 total)
-- ============================================================================

function getNearestHospital(x, y, z)
    local hosp = GtasaWorldLogic.findNearestPoint(GtasaWorldData.HOSPITALS, x, y, z)
    return hosp
end

function getNearestPoliceStation(x, y, z)
    local pd = GtasaWorldLogic.findNearestPoint(GtasaWorldData.POLICE_STATIONS, x, y, z)
    return pd
end

function isEmergencyVehicle(modelId)
    return GtasaWorldLogic.isEmergencyVehicle(modelId)
end

function getStoreRobberyState(storeId)
    return robberyManager.getStoreState(storeId, getTickCount())
end

function triggerBustedRespawn(player, bailAmount)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false, nil, 0
    end

    cancelPlayerRobberies(player)
    if getPedOccupiedVehicle(player) then
        removePedFromVehicle(player)
    end

    local px, py, pz = getElementPosition(player)
    if getElementInterior(player) ~= 0 and playerReturnExterior[player] and playerReturnExterior[player].enter then
        local ext = playerReturnExterior[player].enter
        px, py, pz = ext.x, ext.y, ext.z
    end
    playerReturnExterior[player] = nil
    playerCurrentStore[player] = nil
    local pd = getNearestPoliceStation(px, py, pz)
    if not pd then
        return false, nil, 0
    end

    local bail = math.max(0, math.floor(tonumber(bailAmount) or GtasaWorldData.HOSPITAL_FEE))
    local charged = coreChargeFee(player, bail)
    takeAllWeapons(player)

    triggerClientEvent(player, "gtasa:world:showOverlay", resourceRoot, "BUSTED", 3000)
    fadeCamera(player, false, 1.0)

    if respawnTimers[player] and isTimer(respawnTimers[player]) then
        killTimer(respawnTimers[player])
    end

    local skin = getElementModel(player) or 0
    respawnTimers[player] = setTimer(function(targetPlayer, station, savedSkin)
        respawnTimers[targetPlayer] = nil
        if not isElement(targetPlayer) then
            return
        end
        spawnPlayer(targetPlayer, station.x, station.y, station.z, station.rot or 0, savedSkin, 0, 0)
        fadeCamera(targetPlayer, true, 1.0)
        setCameraTarget(targetPlayer, targetPlayer)
        coreSaveProfile(targetPlayer)
    end, 3000, 1, player, pd, skin)

    return true, pd, charged
end

-- ============================================================================
-- Pay 'n' Spray, Interior Markers, Purchases, Robberies, Wasted, Parked Cars
-- ============================================================================

local function pickNextPnsColor(veh)
    local curR, curG, curB = getVehicleColor(veh, true)
    local palette = GtasaWorldData.PAY_N_SPRAY_COLORS
    for _ = 1, #palette do
        pnsColorIndex = (pnsColorIndex % #palette) + 1
        local col = palette[pnsColorIndex]
        if col[1] ~= curR or col[2] ~= curG or col[3] ~= curB then
            return col[1], col[2], col[3]
        end
    end
    local fallback = palette[1]
    return fallback[1], fallback[2], fallback[3]
end

local function collectVehicleOccupantsList(veh)
    local rawOcc = getVehicleOccupants(veh)
    local seats = {}
    if type(rawOcc) == "table" then
        for seat, occ in pairs(rawOcc) do
            if type(seat) == "number" and isElement(occ) then
                table.insert(seats, seat)
            end
        end
    end
    table.sort(seats)
    local occupants = {}
    for i = 1, #seats do
        table.insert(occupants, rawOcc[seats[i]])
    end
    return occupants
end

local function handlePayNSprayHit(hitElement)
    local veh
    local driver

    if getElementType(hitElement) == "vehicle" then
        veh = hitElement
        driver = getVehicleOccupant(veh, 0)
    elseif getElementType(hitElement) == "player" then
        veh = getPedOccupiedVehicle(hitElement)
        if not veh then
            return
        end
        if getPedOccupiedVehicleSeat(hitElement) ~= 0 then
            return
        end
        driver = hitElement
    else
        return
    end

    if not isElement(veh) or not isElement(driver) or getElementType(driver) ~= "player" then
        return
    end

    local now = getTickCount()
    if pnsVehicleCooldown[veh] and (now - pnsVehicleCooldown[veh]) < 3000 then
        return
    end

    local modelId = getElementModel(veh)
    local driverMoney = getPlayerMoney(driver) or 0
    local ok, costOrErr = GtasaWorldLogic.validatePayNSpray(modelId, true, driverMoney, GtasaWorldData.PAY_N_SPRAY_COST)
    if not ok then
        if costOrErr == "emergency_vehicle" then
            notifyPlayer(driver, "Pay 'n' Spray nao atende veiculos de emergencia.", 230, 80, 80)
        elseif costOrErr == "insufficient_funds" then
            notifyPlayer(driver, "Dinheiro insuficiente para Pay 'n' Spray ($100).", 230, 80, 80)
        end
        return
    end

    local paid = coreAdjustMoney(driver, -costOrErr)
    if not paid then
        notifyPlayer(driver, "Dinheiro insuficiente para Pay 'n' Spray ($100).", 230, 80, 80)
        return
    end

    pnsVehicleCooldown[veh] = now
    fixVehicle(veh)
    local r, g, b = pickNextPnsColor(veh)
    setVehicleColor(veh, r, g, b, r, g, b)

    local occupants = collectVehicleOccupantsList(veh)
    for i = 1, #occupants do
        local occ = occupants[i]
        if isElement(occ) and getElementType(occ) == "player" then
            fadeCamera(occ, false, 0.4)
            setTimer(function(p)
                if isElement(p) then
                    fadeCamera(p, true, 0.4)
                end
            end, 600, 1, occ)
            notifyPlayer(occ, "Pay 'n' Spray concluido! Veiculo reparado e repintado ($100).", 90, 220, 120)
        end
    end

    triggerEvent("gtasa:onPayNSprayUsed", resourceRoot, veh, driver, occupants)
end

local function handleMarkerHit(hitElement, matchingDimension)
    if not matchingDimension or not isElement(hitElement) then
        return
    end
    local action = markerActions[source]
    if not action then
        return
    end

    if action.kind == "pay_n_spray" then
        handlePayNSprayHit(hitElement)
        return
    end

    if getElementType(hitElement) ~= "player" then
        return
    end
    if getPedOccupiedVehicle(hitElement) then
        return
    end

    local player = hitElement
    local now = getTickCount()

    if action.kind == "interior_enter" then
        local def = action.def
        local tpCd = GtasaWorldData.INTERIOR_COOLDOWN_MS
        if not GtasaWorldLogic.canTeleportInterior(playerTeleportCooldown[player], now, tpCd) then
            return
        end
        playerTeleportCooldown[player] = now
        playerReturnExterior[player] = def
        playerCurrentStore[player] = def.id
        setElementInterior(player, def.interior, def.exit.x, def.exit.y, def.exit.z)
        setElementDimension(player, def.dimension or 0)
        setElementRotation(player, 0, 0, def.exit.rot or 0)
    elseif action.kind == "interior_exit" then
        local def = action.def
        local tpCd = GtasaWorldData.INTERIOR_COOLDOWN_MS
        if not GtasaWorldLogic.canTeleportInterior(playerTeleportCooldown[player], now, tpCd) then
            return
        end
        playerTeleportCooldown[player] = now
        cancelPlayerRobberies(player)
        local retDef = playerReturnExterior[player] or def
        local dest = retDef.returnPos or retDef.enter
        playerReturnExterior[player] = nil
        playerCurrentStore[player] = nil
        setElementInterior(player, 0, dest.x, dest.y, dest.z)
        setElementDimension(player, 0)
        setElementRotation(player, 0, 0, dest.rot or 0)
        triggerClientEvent(player, "gtasa:world:closeMenu", resourceRoot)
    elseif action.kind == "counter" then
        local storeId = playerCurrentStore[player] or action.def.id
        local st = robberyManager.getStoreState(storeId, now)
        if st and st.state == "register_open" then
            local remaining = math.max(1, (st.registerExpiresAt or now) - now)
            triggerClientEvent(player, "gtasa:world:robberyUpdate", resourceRoot, {
                storeId = storeId,
                state = "register_open",
                windowMs = remaining,
            })
            notifyPlayer(player, "Caixa aberto! Pressione E para saquear antes que o tempo acabe.", 240, 200, 60)
        else
            triggerClientEvent(player, "gtasa:world:openMenu", resourceRoot, action.def.category, storeId)
        end
    elseif action.kind == "safehouse_save" then
        notifyPlayer(
            player,
            "Safehouse: digite /salvar para salvar seu progresso ou use o guarda-roupa.",
            110,
            210,
            240
        )
    elseif action.kind == "safehouse_wardrobe" then
        triggerClientEvent(player, "gtasa:world:openMenu", resourceRoot, "safehouse", action.def.id)
    end
end

local function handleMarkerLeave(leaveElement, matchingDimension)
    if not matchingDimension or not isElement(leaveElement) then
        return
    end
    if getElementType(leaveElement) ~= "player" then
        return
    end
    local action = markerActions[source]
    if not action then
        return
    end
    if action.kind == "counter" or action.kind == "safehouse_wardrobe" or action.kind == "clothes" then
        triggerClientEvent(leaveElement, "gtasa:world:closeMenu", resourceRoot)
    end
end

local function resolveTargetStore(player, category, requestedStoreId)
    local pInt = getElementInterior(player)
    local px, py, pz = getElementPosition(player)
    if type(requestedStoreId) == "string" then
        local candidate = GtasaWorldData.INTERIORS_BY_ID[requestedStoreId]
        if candidate and candidate.category == category then
            return candidate, pInt, px, py, pz
        end
    end
    local nearby = GtasaWorldLogic.findNearbyStoreByCategory(
        GtasaWorldData.INTERIORS,
        category,
        pInt,
        px,
        py,
        pz,
        GtasaWorldData.COUNTER_MAX_DIST
    )
    return nearby, pInt, px, py, pz
end

local function getPlayersInStoreInterior(storeDef)
    local out = {}
    if not storeDef then
        return out
    end
    local targetInt = storeDef.interior
    local targetDim = storeDef.dimension or 0
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and getElementInterior(p) == targetInt and getElementDimension(p) == targetDim then
            local curStore = playerCurrentStore[p]
            if not curStore or curStore == storeDef.id then
                table.insert(out, p)
            end
        end
    end
    return out
end

local function handleBuyAmmu(itemId, storeId)
    local player = validateRemoteClient()
    if not player or isPedDead(player) then
        return
    end
    if not checkRemoteRateLimit(player, "gtasa:world:buyAmmu") then
        return
    end
    local store, pInt, px, py, pz = resolveTargetStore(player, "ammu_nation", storeId)
    local ok, itemOrErr = GtasaWorldLogic.validateAmmuPurchase(itemId, pInt, px, py, pz, store)
    if not ok then
        notifyPlayer(player, "Compra invalida na Ammu-Nation (" .. tostring(itemOrErr) .. ").", 230, 80, 80)
        return
    end

    local paid = coreAdjustMoney(player, -itemOrErr.price)
    if not paid then
        notifyPlayer(player, "Dinheiro insuficiente ($" .. tostring(itemOrErr.price) .. ").", 230, 80, 80)
        return
    end

    if itemOrErr.armor then
        setPedArmor(player, itemOrErr.armor)
    else
        giveWeapon(player, itemOrErr.weapon, itemOrErr.ammo, true)
    end
    coreSaveProfile(player)
    notifyPlayer(player, "Comprou " .. itemOrErr.name .. " por $" .. tostring(itemOrErr.price) .. ".", 90, 220, 120)
end

local function handleBuyFood(itemId, storeId)
    local player = validateRemoteClient()
    if not player or isPedDead(player) then
        return
    end
    if not checkRemoteRateLimit(player, "gtasa:world:buyFood") then
        return
    end
    local store, pInt, px, py, pz = resolveTargetStore(player, "restaurant", storeId)
    local ok, itemOrErr = GtasaWorldLogic.validateFoodPurchase(itemId, pInt, px, py, pz, store)
    if not ok then
        notifyPlayer(player, "Compra invalida no restaurante (" .. tostring(itemOrErr) .. ").", 230, 80, 80)
        return
    end

    local paid = coreAdjustMoney(player, -itemOrErr.price)
    if not paid then
        notifyPlayer(player, "Dinheiro insuficiente ($" .. tostring(itemOrErr.price) .. ").", 230, 80, 80)
        return
    end

    local newHealth = GtasaWorldLogic.computeHealedHealth(getElementHealth(player), itemOrErr.heal)
    setElementHealth(player, newHealth)
    coreSaveProfile(player)
    notifyPlayer(player, "Consumiu " .. itemOrErr.name .. " por $" .. tostring(itemOrErr.price) .. ".", 90, 220, 120)
end

local function handleBuyClothes(itemId, storeId)
    local player = validateRemoteClient()
    if not player or isPedDead(player) then
        return
    end
    if not checkRemoteRateLimit(player, "gtasa:world:buyClothes") then
        return
    end
    local store, pInt, px, py, pz = resolveTargetStore(player, "clothes", storeId)
    local skin = getElementModel(player) or 0
    local ok, itemOrErr = GtasaWorldLogic.validateClothesPurchase(itemId, skin, pInt, px, py, pz, store)
    if not ok then
        if itemOrErr == "cj_only" then
            notifyPlayer(
                player,
                "Roupas customizadas so funcionam na skin do CJ (ID 0). Selecione 'Trocar para Skin do CJ'.",
                240,
                180,
                70
            )
        else
            notifyPlayer(player, "Troca de roupa invalida (" .. tostring(itemOrErr) .. ").", 230, 80, 80)
        end
        return
    end

    if itemOrErr.action == "switch_cj" then
        setElementModel(player, 0)
        coreSaveProfile(player)
        notifyPlayer(player, "Skin alterada para CJ (ID 0). Agora voce pode personalizar roupas!", 90, 220, 120)
        return
    end

    local price = tonumber(itemOrErr.price) or 0
    if price > 0 then
        local paid = coreAdjustMoney(player, -price)
        if not paid then
            notifyPlayer(player, "Dinheiro insuficiente ($" .. tostring(price) .. ").", 230, 80, 80)
            return
        end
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
    notifyPlayer(player, "Equipou " .. itemOrErr.name .. "!", 90, 220, 120)
end

local function handleSetSkin(skinId)
    local player = validateRemoteClient()
    if not player or isPedDead(player) then
        return
    end
    if not checkRemoteRateLimit(player, "gtasa:world:setSkin") then
        return
    end
    local pInt = getElementInterior(player)
    local px, py, pz = getElementPosition(player)
    local safehouse = GtasaWorldLogic.findNearbyStoreByCategory(
        GtasaWorldData.INTERIORS,
        "safehouse",
        pInt,
        px,
        py,
        pz,
        GtasaWorldData.COUNTER_MAX_DIST
    )
    local ok, sidOrErr = GtasaWorldLogic.validateSkinChange(skinId, pInt, px, py, pz, safehouse)
    if not ok then
        notifyPlayer(player, "Troca de skin rejeitada (" .. tostring(sidOrErr) .. ").", 230, 80, 80)
        return
    end
    if getElementModel(player) == sidOrErr then
        return
    end

    setElementModel(player, sidOrErr)
    coreSaveProfile(player)
    notifyPlayer(player, "Skin alterada para " .. tostring(sidOrErr) .. " e perfil salvo.", 90, 220, 120)
end

local function emitClerkScream(store, clerkPed, effectiveStoreId, robber, mode)
    if not store then
        return
    end
    local targetInt = store.interior
    local targetDim = store.dimension or 0
    local targetRoomKey = makeRoomKey(store)
    local recipients = {}
    local seen = {}
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and getElementInterior(p) == targetInt and getElementDimension(p) == targetDim then
            local curStoreId = playerCurrentStore[p]
            local curDef = curStoreId and GtasaWorldData.INTERIORS_BY_ID[curStoreId] or nil
            if p == robber or not curStoreId or (curDef and makeRoomKey(curDef) == targetRoomKey) then
                table.insert(recipients, p)
                seen[p] = true
            end
        end
    end
    if isElement(robber)
        and not seen[robber]
        and getElementInterior(robber) == targetInt
        and getElementDimension(robber) == targetDim
    then
        table.insert(recipients, robber)
    end
    local clerkSkin = store.clerk and store.clerk.skin or 0
    for i = 1, #recipients do
        triggerClientEvent(
            recipients[i],
            "gtasa:world:clerkScream",
            resourceRoot,
            clerkPed,
            effectiveStoreId,
            targetInt,
            targetDim,
            clerkSkin,
            mode
        )
    end
end

local function resetClerkAfterCombat(ped, stId)
    if isElement(ped) then
        setPedAnimation(ped, false)
        if clerkActiveStoreId[ped] == stId then
            clerkActiveStoreId[ped] = nil
        end
        stopClerkCombat(ped)
    end
end

local function attemptStartClerkRobbery(player, requestedStoreId, onlyCategory, weaponOverride)
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return
    end
    if type(requestedStoreId) ~= "string" then
        return
    end

    local store = GtasaWorldData.INTERIORS_BY_ID[requestedStoreId]
    if not store or (store.category ~= "restaurant" and store.category ~= "ammu_nation") then
        return
    end
    if onlyCategory and store.category ~= onlyCategory then
        return
    end

    local effectiveStoreId = requestedStoreId
    local enteredStoreId = playerCurrentStore[player]
    if type(enteredStoreId) == "string" and enteredStoreId ~= requestedStoreId then
        local enteredStore = GtasaWorldData.INTERIORS_BY_ID[enteredStoreId]
        if enteredStore and enteredStore.category == store.category
            and makeRoomKey(enteredStore) == makeRoomKey(store) then
            effectiveStoreId = enteredStoreId
            store = enteredStore
        end
    end

    local pInt = getElementInterior(player)
    if pInt ~= store.interior then
        return
    end

    local px, py, pz = getElementPosition(player)
    local clerkAnchor = store.clerk or store.counter
    local dist = GtasaWorldLogic.dist3D(px, py, pz, clerkAnchor.x, clerkAnchor.y, clerkAnchor.z)
    if dist > GtasaWorldData.ROBBERY_AIM_MAX_DIST then
        return
    end

    local weaponId = (weaponOverride ~= nil) and weaponOverride or (getPedWeapon(player) or 0)
    local hasWeapon = GtasaWorldData.isFirearmWeapon(weaponId)

    local clerkPed = getClerkForStore(effectiveStoreId)
    if not clerkPed or isPedDead(clerkPed) then
        return
    end

    local now = getTickCount()
    local activeAlias = clerkActiveStoreId[clerkPed]
    if activeAlias and activeAlias ~= effectiveStoreId then
        local aliasState = robberyManager.getStoreState(activeAlias, now)
        if aliasState and aliasState.state ~= "idle" then
            if aliasState.robber ~= player then
                notifyPlayer(player, "Esta loja ja esta sob alerta ou em cooldown.", 230, 180, 70)
            end
            return
        end
        resetClerkAfterCombat(clerkPed, activeAlias)
    end

    local curState = robberyManager.getStoreState(effectiveStoreId, now)
    if curState and curState.state == "clerk_combat" then
        local robber = curState.robber
        if not isElement(robber) or isPedDead(robber) or getElementInterior(robber) ~= store.interior then
            robberyManager.cancelRobbery(effectiveStoreId, robber, now)
            cancelStoreTimer(effectiveStoreId)
            resetClerkAfterCombat(clerkPed, effectiveStoreId)
        end
    elseif curState and curState.state == "idle" and clerkActiveStoreId[clerkPed] == effectiveStoreId then
        resetClerkAfterCombat(clerkPed, effectiveStoreId)
    end

    if curState and curState.state ~= "idle" and curState.robber == player then
        return
    end

    local res = robberyManager.startRobbery(
        effectiveStoreId,
        store.category,
        player,
        hasWeapon,
        now,
        worldConfig.robbery_cooldown_sec
    )
    if not res.ok then
        if res.reason == "cooldown" then
            notifyPlayer(
                player,
                "Loja em cooldown (" .. tostring(res.cooldownRemainingSec or 0) .. "s restantes).",
                230,
                160,
                70
            )
        elseif res.reason == "already_in_progress" then
            notifyPlayer(player, "Assalto ja esta em andamento nesta loja.", 230, 180, 70)
        end
        return
    end

    clerkActiveStoreId[clerkPed] = effectiveStoreId
    triggerEvent(
        "gtasa:onStoreRobberyStarted",
        resourceRoot,
        player,
        effectiveStoreId,
        store.category,
        store.enter.x,
        store.enter.y,
        store.enter.z
    )

    if res.mode == "surrender" then
        setPedAnimation(clerkPed, "ROB_BANK", "SHP_HandsUp_Scr", -1, false, false, false, true)
        emitClerkScream(store, clerkPed, effectiveStoreId, player, "surrender")
        triggerClientEvent(player, "gtasa:world:robberyUpdate", resourceRoot, {
            storeId = effectiveStoreId,
            state = "in_progress",
            durationMs = res.durationMs,
        })
        cancelStoreTimer(effectiveStoreId)
        robberyTimers[effectiveStoreId] = setTimer(function(robber, stId, stDef, ped)
            robberyTimers[stId] = nil
            local curNow = getTickCount()
            if not isElement(robber) or isPedDead(robber) then
                robberyManager.cancelRobbery(stId, robber, curNow)
                if isElement(ped) then
                    setPedAnimation(ped, false)
                    clerkActiveStoreId[ped] = nil
                end
                return
            end
            local rInt = getElementInterior(robber)
            local rx, ry, rz = getElementPosition(robber)
            local rDist = GtasaWorldLogic.dist3D(rx, ry, rz, stDef.counter.x, stDef.counter.y, stDef.counter.z)
            if rInt ~= stDef.interior or rDist > 15.0 then
                robberyManager.cancelRobbery(stId, robber, curNow)
                if isElement(ped) then
                    setPedAnimation(ped, false)
                    clerkActiveStoreId[ped] = nil
                end
                notifyPlayer(robber, "Voce saiu da loja antes de concluir o assalto!", 230, 120, 80)
                return
            end

            local compOk, payout = robberyManager.completeRestaurantRobbery(
                stId,
                robber,
                curNow,
                worldConfig.robbery_cooldown_sec
            )
            if isElement(ped) then
                setPedAnimation(ped, false)
                clerkActiveStoreId[ped] = nil
            end
            if compOk then
                coreAdjustMoney(robber, payout)
                coreSaveProfile(robber)
                triggerClientEvent(robber, "gtasa:world:robberyUpdate", resourceRoot, {
                    storeId = stId,
                    state = "completed",
                    payout = payout,
                })
                notifyPlayer(robber, "Assalto concluido! Voce levou $" .. tostring(payout) .. ".", 90, 220, 120)
            end
        end, res.durationMs, 1, player, effectiveStoreId, store, clerkPed)
    elseif res.mode == "combat" then
        clerkCombatState[clerkPed] = { storeId = effectiveStoreId, target = player }
        giveWeapon(clerkPed, store.clerk.weapon or 25, 999, true)
        emitClerkScream(store, clerkPed, effectiveStoreId, player, "combat")
        local syncer = getElementSyncer(clerkPed)
        local targetCli = (syncer and isElement(syncer)) and syncer or root
        triggerClientEvent(targetCli, "gtasa:world:clerkCombat", resourceRoot, clerkPed, player, true)
        notifyPlayer(player, "O vendedor da Ammu-Nation reagiu armado! Neutralize-o para abrir o caixa.", 240, 100, 80)

        cancelStoreTimer(effectiveStoreId)
        robberyTimers[effectiveStoreId] = setTimer(function(robber, stId, stDef, ped)
            local curNow = getTickCount()
            local st = robberyManager.getStoreState(stId, curNow)
            if not st or st.state ~= "clerk_combat" then
                cancelStoreTimer(stId)
                resetClerkAfterCombat(ped, stId)
                return
            end
            if not isElement(robber) or isPedDead(robber) or getElementInterior(robber) ~= stDef.interior then
                robberyManager.cancelRobbery(stId, robber, curNow)
                cancelStoreTimer(stId)
                resetClerkAfterCombat(ped, stId)
                if isElement(robber) and getElementInterior(robber) ~= stDef.interior then
                    notifyPlayer(robber, "Voce saiu da Ammu-Nation e o combate foi encerrado.", 230, 160, 70)
                end
            end
        end, 1000, 0, player, effectiveStoreId, store, clerkPed)
    end
end

local function handleAimAtClerk(requestedStoreId)
    local player = validateRemoteClient()
    if not player then
        return
    end
    attemptStartClerkRobbery(player, requestedStoreId, nil, nil)
end

local function handleShotClerk(requestedStoreId)
    local player = validateRemoteClient()
    if not player then
        return
    end
    attemptStartClerkRobbery(player, requestedStoreId, "ammu_nation", nil)
end

local function handlePedDamage(attacker, weapon)
    local ped = source
    local primaryId = clerkPrimaryStoreId[ped]
    if not primaryId then
        return
    end
    if not isElement(attacker) or getElementType(attacker) ~= "player" or isPedDead(attacker) then
        return
    end
    if not checkRemoteRateLimit(attacker, "onPedDamage") then
        return
    end
    local storeId = clerkActiveStoreId[ped] or primaryId
    attemptStartClerkRobbery(attacker, storeId, "ammu_nation", weapon)
end

local function handleClientReady()
    local player = validateRemoteClient()
    if not player then
        return
    end
    readyPlayers[player] = true
    sendSyncConfigToPlayer(player)
end

local function handleClaimRegister(requestedStoreId)
    local player = validateRemoteClient()
    if not player or isPedDead(player) then
        return
    end
    if type(requestedStoreId) ~= "string" then
        return
    end
    local store = GtasaWorldData.INTERIORS_BY_ID[requestedStoreId]
    if not store or store.category ~= "ammu_nation" then
        return
    end
    if getElementInterior(player) ~= store.interior then
        return
    end
    local px, py, pz = getElementPosition(player)
    local dist = GtasaWorldLogic.dist3D(px, py, pz, store.counter.x, store.counter.y, store.counter.z)
    if dist > GtasaWorldData.COUNTER_MAX_DIST then
        notifyPlayer(player, "Aproxime-se do caixa para saquear.", 230, 160, 70)
        return
    end

    local ok, payout, err = robberyManager.claimAmmuRegister(
        requestedStoreId,
        player,
        getTickCount(),
        worldConfig.robbery_cooldown_sec
    )
    if not ok then
        notifyPlayer(player, "Nao foi possivel saquear o caixa (" .. tostring(err) .. ").", 230, 90, 80)
        return
    end

    coreAdjustMoney(player, payout)
    coreSaveProfile(player)
    triggerClientEvent(player, "gtasa:world:robberyUpdate", resourceRoot, {
        storeId = requestedStoreId,
        state = "completed",
        payout = payout,
    })
    local peers = getPlayersInStoreInterior(store)
    for i = 1, #peers do
        if peers[i] ~= player then
            triggerClientEvent(peers[i], "gtasa:world:robberyUpdate", resourceRoot, {
                storeId = requestedStoreId,
                state = "completed",
            })
        end
    end
    notifyPlayer(player, "Caixa da Ammu-Nation saqueado! Voce levou $" .. tostring(payout) .. ".", 90, 220, 120)
end

local function handlePedWasted(_totalAmmo, killer)
    local ped = source
    local primaryId = clerkPrimaryStoreId[ped]
    if not primaryId then
        return
    end

    local storeId = clerkActiveStoreId[ped] or primaryId
    local rKey = clerkRoomKey[ped]
    local storeDef = GtasaWorldData.INTERIORS_BY_ID[primaryId]

    setPedAnimation(ped, false)
    cancelStoreTimer(storeId)
    stopClerkCombat(ped)
    clerkActiveStoreId[ped] = nil

    local validKiller = (isElement(killer) and getElementType(killer) == "player") and killer or nil
    local prevStateObj = robberyManager.getStoreState(storeId, getTickCount())
    local prevState = prevStateObj and prevStateObj.state or "idle"
    local res = robberyManager.onClerkKilled(
        storeId,
        validKiller,
        getTickCount(),
        worldConfig.robbery_cooldown_sec
    )

    if res.ok then
        if prevState == "idle" and validKiller and storeDef then
            triggerEvent(
                "gtasa:onStoreRobberyStarted",
                resourceRoot,
                validKiller,
                storeId,
                storeDef.category,
                storeDef.enter.x,
                storeDef.enter.y,
                storeDef.enter.z
            )
        end
        if res.mode == "reduced_payout" and validKiller then
            coreAdjustMoney(validKiller, res.payout)
            coreSaveProfile(validKiller)
            notifyPlayer(
                validKiller,
                "Atendente abatido! Voce pegou $" .. tostring(res.payout) .. " do caixa.",
                230,
                200,
                80
            )
        elseif res.mode == "register_open" then
            local activeStoreDef = GtasaWorldData.INTERIORS_BY_ID[storeId] or storeDef
            local recipients = getPlayersInStoreInterior(activeStoreDef)
            local seen = {}
            for i = 1, #recipients do
                seen[recipients[i]] = true
            end
            if validKiller and not seen[validKiller] then
                table.insert(recipients, validKiller)
            end
            for i = 1, #recipients do
                local targetPlayer = recipients[i]
                triggerClientEvent(targetPlayer, "gtasa:world:robberyUpdate", resourceRoot, {
                    storeId = storeId,
                    state = "register_open",
                    windowMs = res.windowMs,
                })
                notifyPlayer(
                    targetPlayer,
                    "Atendente neutralizado! Aproxime-se do balcao e pressione E em ate 20s para saquear.",
                    240,
                    210,
                    70
                )
            end
        end
    end

    if rKey and storeDef then
        if clerkRespawnTimers[rKey] and isTimer(clerkRespawnTimers[rKey]) then
            killTimer(clerkRespawnTimers[rKey])
        end
        local respawnDelay = math.max(30000, (worldConfig.robbery_cooldown_sec or 300) * 1000)
        clerkRespawnTimers[rKey] = setTimer(function(def, roomK)
            clerkRespawnTimers[roomK] = nil
            spawnClerkForRoom(def, roomK)
        end, respawnDelay, 1, storeDef, rKey)
    end
end

local function handleElementStartSync(newSyncer)
    local combat = clerkCombatState[source]
    if combat and isElement(source) and isElement(newSyncer) and getElementType(newSyncer) == "player" then
        triggerClientEvent(newSyncer, "gtasa:world:clerkCombat", resourceRoot, source, combat.target, true)
    end
end

local function handlePlayerWasted()
    local player = source
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end

    cancelPlayerRobberies(player)

    local px, py, pz = getElementPosition(player)
    if getElementInterior(player) ~= 0 and playerReturnExterior[player] and playerReturnExterior[player].enter then
        local ext = playerReturnExterior[player].enter
        px, py, pz = ext.x, ext.y, ext.z
    end
    playerReturnExterior[player] = nil
    playerCurrentStore[player] = nil
    local hosp = getNearestHospital(px, py, pz)
    local savedSkin = getElementModel(player) or 0
    local keptWeapons = nil

    coreChargeFee(player, GtasaWorldData.HOSPITAL_FEE)
    if worldConfig.keep_weapons_on_wasted then
        keptWeapons = collectWeaponsSnapshot(player)
    else
        takeAllWeapons(player)
    end

    triggerClientEvent(player, "gtasa:world:showOverlay", resourceRoot, "WASTED", 3000)
    fadeCamera(player, false, 1.0)
    triggerEvent("gtasa:onPlayerWastedHandled", resourceRoot, player)

    if respawnTimers[player] and isTimer(respawnTimers[player]) then
        killTimer(respawnTimers[player])
    end

    respawnTimers[player] = setTimer(function(targetPlayer, hospital, skin, weapons)
        respawnTimers[targetPlayer] = nil
        if not isElement(targetPlayer) or not hospital then
            return
        end
        spawnPlayer(targetPlayer, hospital.x, hospital.y, hospital.z, hospital.rot or 0, skin, 0, 0)
        if type(weapons) == "table" then
            takeAllWeapons(targetPlayer)
            for i = 1, #weapons do
                giveWeapon(targetPlayer, weapons[i].id, weapons[i].ammo, false)
            end
        end
        fadeCamera(targetPlayer, true, 1.0)
        setCameraTarget(targetPlayer, targetPlayer)
        coreSaveProfile(targetPlayer)
    end, 3000, 1, player, hosp, savedSkin, keptWeapons)
end

local function handlePlayerQuit()
    local player = source
    if not isElement(player) then
        return
    end
    cancelPlayerRobberies(player)
    if respawnTimers[player] and isTimer(respawnTimers[player]) then
        killTimer(respawnTimers[player])
    end
    respawnTimers[player] = nil
    playerTeleportCooldown[player] = nil
    playerReturnExterior[player] = nil
    playerCurrentStore[player] = nil
    lastRemoteTick[player] = nil
    readyPlayers[player] = nil
end

local function handlePlayerJoin()
    if coopTeam and isElement(coopTeam) and type(setPlayerTeam) == "function" then
        setPlayerTeam(source, coopTeam)
    end
end

local function handlePlayerResourceStart(loadedResource)
    if loadedResource ~= resource then
        return
    end
    if isElement(source) and getElementType(source) == "player" then
        readyPlayers[source] = true
        sendSyncConfigToPlayer(source)
    end
end

local function handleVehicleExplode()
    local veh = source
    local def = parkedVehicles[veh]
    if not def then
        return
    end
    parkedVehicles[veh] = nil

    if parkedRespawnTimers[def.id] and isTimer(parkedRespawnTimers[def.id]) then
        killTimer(parkedRespawnTimers[def.id])
    end
    parkedRespawnTimers[def.id] = setTimer(function(oldVeh, vDef)
        parkedRespawnTimers[vDef.id] = nil
        if isElement(oldVeh) then
            destroyElement(oldVeh)
        end
        spawnParkedVehicle(vDef)
    end, 15000, 1, veh, def)
end

local function checkAbandonedParkedVehicles()
    local players = getElementsByType("player")
    for veh, def in pairs(parkedVehicles) do
        if isElement(veh) then
            local occs = collectVehicleOccupantsList(veh)
            if #occs == 0 then
                local vx, vy, vz = getElementPosition(veh)
                local distFromHome = GtasaWorldLogic.dist3D(vx, vy, vz, def.x, def.y, def.z)
                if distFromHome > 30.0 then
                    local anyPlayerNear = false
                    for i = 1, #players do
                        local px, py, pz = getElementPosition(players[i])
                        if GtasaWorldLogic.dist3D(vx, vy, vz, px, py, pz) <= 120.0 then
                            anyPlayerNear = true
                            break
                        end
                    end
                    if not anyPlayerNear then
                        setElementPosition(veh, def.x, def.y, def.z)
                        setElementRotation(veh, 0, 0, def.rz or 0)
                        fixVehicle(veh)
                    end
                end
            end
        end
    end
end

local function handleSalvarCommand(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    local pInt = getElementInterior(player)
    local px, py, pz = getElementPosition(player)
    local ok = GtasaWorldLogic.validateSafehouseSave(pInt, px, py, pz, GtasaWorldData.INTERIORS)
    if not ok then
        notifyPlayer(player, "Va ate uma safehouse para usar /salvar.", 230, 120, 80)
        return
    end
    coreSaveProfile(player)
    notifyPlayer(player, "Progresso salvo com sucesso na safehouse!", 90, 220, 120)
end

local function handleConfigChanged(key, newValue)
    if key == "minute_duration_ms" then
        worldConfig.minute_duration_ms = tonumber(newValue) or 60000
        setMinuteDuration(worldConfig.minute_duration_ms)
    elseif key == "keep_weapons_on_wasted" then
        worldConfig.keep_weapons_on_wasted = (newValue == true)
    elseif key == "robbery_cooldown_sec" then
        worldConfig.robbery_cooldown_sec = tonumber(newValue) or 300
    elseif key == "friendly_fire" then
        worldConfig.friendly_fire = (newValue == true)
        applyFriendlyFireSetting(true)
    end
end

local function tickWeatherTransition()
    local region = "LS"
    local players = getElementsByType("player")
    if #players > 0 then
        local px, py, pz = getElementPosition(players[1])
        region = coreGetRegionAt(px, py, pz)
    end
    local curWeather = getWeather()
    local nextWeather = GtasaWorldLogic.pickNextWeather(region, curWeather)
    setWeather(nextWeather)
end

local function initWorld()
    if worldInitialized then
        return
    end
    worldInitialized = true

    syncConfigFromCore()
    setTime(12, 0)
    setWeather(0)

    -- Open Pay 'n' Spray garage doors physically and create markers/blips
    for i = 1, #GtasaWorldData.PAY_N_SPRAYS do
        local pns = GtasaWorldData.PAY_N_SPRAYS[i]
        if pns.garageId ~= nil and type(setGarageOpen) == "function" then
            setGarageOpen(pns.garageId, true)
        end
        local m = createMarker(pns.x, pns.y, pns.z - 1.0, "cylinder", 4.0, 255, 190, 0, 160)
        setElementInterior(m, 0)
        setElementDimension(m, 0)
        markerActions[m] = { kind = "pay_n_spray", def = pns }
        createBlip(pns.x, pns.y, pns.z, 63, 2, 255, 255, 255, 255, 0, 350)
    end
    if type(GtasaWorldData.EXTRA_OPEN_GARAGES) == "table" and type(setGarageOpen) == "function" then
        for i = 1, #GtasaWorldData.EXTRA_OPEN_GARAGES do
            setGarageOpen(GtasaWorldData.EXTRA_OPEN_GARAGES[i], true)
        end
    end

    -- Create shared interiors (dimension = 0), deduplicating physical rooms
    local createdRooms = {}
    for i = 1, #GtasaWorldData.INTERIORS do
        local def = GtasaWorldData.INTERIORS[i]
        local enterMarker = createMarker(
            def.enter.x,
            def.enter.y,
            def.enter.z - 1.0,
            "cylinder",
            1.5,
            255,
            220,
            0,
            180
        )
        setElementInterior(enterMarker, 0)
        setElementDimension(enterMarker, 0)
        markerActions[enterMarker] = { kind = "interior_enter", def = def }

        local blipIcon = 31
        if def.category == "ammu_nation" then
            blipIcon = 6
        elseif def.category == "restaurant" then
            blipIcon = 10
        elseif def.category == "clothes" then
            blipIcon = 45
        end
        createBlip(def.enter.x, def.enter.y, def.enter.z, blipIcon, 2, 255, 255, 255, 255, 0, 350)

        local rKey = makeRoomKey(def)
        if not createdRooms[rKey] then
            createdRooms[rKey] = true

            local exitMarker = createMarker(
                def.exit.x,
                def.exit.y,
                def.exit.z - 1.0,
                "cylinder",
                1.5,
                255,
                220,
                0,
                180
            )
            setElementInterior(exitMarker, def.interior)
            setElementDimension(exitMarker, def.dimension or 0)
            markerActions[exitMarker] = { kind = "interior_exit", def = def }

            if def.counter then
                local counterMarker = createMarker(
                    def.counter.x,
                    def.counter.y,
                    def.counter.z - 1.0,
                    "cylinder",
                    1.2,
                    255,
                    60,
                    60,
                    180
                )
                setElementInterior(counterMarker, def.interior)
                setElementDimension(counterMarker, def.dimension or 0)
                markerActions[counterMarker] = { kind = "counter", def = def }
            end

            if def.clerk then
                spawnClerkForRoom(def, rKey)
            end

            if def.savePoint then
                local saveMarker = createMarker(
                    def.savePoint.x,
                    def.savePoint.y,
                    def.savePoint.z - 1.0,
                    "cylinder",
                    1.2,
                    80,
                    190,
                    255,
                    180
                )
                setElementInterior(saveMarker, def.interior)
                setElementDimension(saveMarker, def.dimension or 0)
                markerActions[saveMarker] = { kind = "safehouse_save", def = def }
            end

            if def.wardrobe then
                local wardMarker = createMarker(
                    def.wardrobe.x,
                    def.wardrobe.y,
                    def.wardrobe.z - 1.0,
                    "cylinder",
                    1.2,
                    120,
                    230,
                    120,
                    180
                )
                setElementInterior(wardMarker, def.interior)
                setElementDimension(wardMarker, def.dimension or 0)
                markerActions[wardMarker] = { kind = "safehouse_wardrobe", def = def }
            end
        end
    end

    -- Create blips for Stunt Sites
    if type(GtasaWorldData.STUNT_SITES) == "table" then
        for i = 1, #GtasaWorldData.STUNT_SITES do
            local site = GtasaWorldData.STUNT_SITES[i]
            local blip = createBlip(
                site.x,
                site.y,
                site.z,
                site.blipIcon or 53,
                2,
                255,
                140,
                40,
                255,
                0,
                450.0
            )
            if blip then
                table.insert(worldBlips, blip)
            end
        end
    end

    -- Spawn curated parked vehicles
    for i = 1, #GtasaWorldData.PARKED_VEHICLES do
        spawnParkedVehicle(GtasaWorldData.PARKED_VEHICLES[i])
    end

    weatherTimer = setTimer(tickWeatherTransition, 180000, 0)
    parkedCheckTimer = setTimer(checkAbandonedParkedVehicles, 60000, 0)
end

local function handleResourceStop()
    if weatherTimer and isTimer(weatherTimer) then
        killTimer(weatherTimer)
    end
    if parkedCheckTimer and isTimer(parkedCheckTimer) then
        killTimer(parkedCheckTimer)
    end
    for _, t in pairs(robberyTimers) do
        if isTimer(t) then
            killTimer(t)
        end
    end
    for _, t in pairs(clerkRespawnTimers) do
        if isTimer(t) then
            killTimer(t)
        end
    end
    for _, t in pairs(respawnTimers) do
        if isTimer(t) then
            killTimer(t)
        end
    end
    for _, t in pairs(parkedRespawnTimers) do
        if isTimer(t) then
            killTimer(t)
        end
    end
    for i = 1, #worldBlips do
        if isElement(worldBlips[i]) then
            destroyElement(worldBlips[i])
        end
    end
    worldBlips = {}
end

local function handleAnyElementDestroy()
    pnsVehicleCooldown[source] = nil
    clerkCombatState[source] = nil
    clerkPrimaryStoreId[source] = nil
    clerkRoomKey[source] = nil
    clerkActiveStoreId[source] = nil
    markerActions[source] = nil
end

addEventHandler("onResourceStart", resourceRoot, initWorld)
addEventHandler("onResourceStop", resourceRoot, handleResourceStop)
addEventHandler("onElementDestroy", root, handleAnyElementDestroy)
addEventHandler("onMarkerHit", resourceRoot, handleMarkerHit)
addEventHandler("onMarkerLeave", resourceRoot, handleMarkerLeave)
addEventHandler("onPedDamage", resourceRoot, handlePedDamage)
addEventHandler("onPedWasted", resourceRoot, handlePedWasted)
addEventHandler("onElementStartSync", resourceRoot, handleElementStartSync)
addEventHandler("onVehicleExplode", resourceRoot, handleVehicleExplode)
addEventHandler("onPlayerWasted", root, handlePlayerWasted)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onPlayerJoin", root, handlePlayerJoin)
addEventHandler("onPlayerResourceStart", root, handlePlayerResourceStart)
addEventHandler("gtasa:onConfigChanged", root, handleConfigChanged)

addEventHandler("gtasa:world:buyAmmu", root, handleBuyAmmu)
addEventHandler("gtasa:world:buyFood", root, handleBuyFood)
addEventHandler("gtasa:world:buyClothes", root, handleBuyClothes)
addEventHandler("gtasa:world:setSkin", root, handleSetSkin)
addEventHandler("gtasa:world:aimAtClerk", root, handleAimAtClerk)
addEventHandler("gtasa:world:shotClerk", root, handleShotClerk)
addEventHandler("gtasa:world:claimRegister", root, handleClaimRegister)
addEventHandler("gtasa:world:clientReady", root, handleClientReady)

addCommandHandler("salvar", handleSalvarCommand, false, false)

initWorld()
