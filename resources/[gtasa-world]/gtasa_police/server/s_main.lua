-- luacheck: globals root resourceRoot resource exports source client
-- luacheck: globals isElement getElementType getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementRotation setElementRotation getElementModel getElementHealth isVehicleBlown
-- luacheck: globals getElementVelocity getElementInterior getElementDimension getElementSyncer isPedDead
-- luacheck: globals getElementData createVehicle createPed destroyElement giveWeapon
-- luacheck: globals getPedWeapon getPedTotalAmmo
-- luacheck: globals warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle getPedOccupiedVehicleSeat
-- luacheck: globals getVehicleOccupants getVehicleOccupant setPedDoingGangDriveby
-- luacheck: globals toggleVehicleRespawn getVehicleMaxPassengers setVehicleSirensOn
-- luacheck: globals setPlayerWantedLevel getPlayerWantedLevel
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerClientEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer outputChatBox outputDebugString
-- luacheck: globals getResourceFromName getResourceState
-- luacheck: globals GtasaPoliceData GtasaPoliceLogic
-- luacheck: globals getWantedLevel setWantedLevel addCrime clearWantedLevel
-- luacheck: globals isPolicePed isPoliceVehicle getActivePoliceCount
-- Server MTA:SA 1.6.0 adapter for gtasa_police (strict Lua 5.1.5, <oop>false</oop>)

local POLICE_BASE = "resources/[gtasa-world]/gtasa_police/"
if not GtasaPoliceData then
    dofile(POLICE_BASE .. "shared/g_police_data.lua")
end
if not GtasaPoliceLogic then
    dofile(POLICE_BASE .. "server/s_police_logic.lua")
end

-- Remote client -> server events (allowRemote = true, strict client & throttle validation)
addEvent("gtasa:police:reportLOS", true)
addEvent("gtasa:police:reportPublicShot", true)
addEvent("gtasa:police:reportVehicleDamage", true)
addEvent("gtasa:police:reportPedAssault", true)
addEvent("gtasa:police:requestPatrolWaypoints", true)

local SPAWN_Z_OFFSET = 0.5
local VEHICLE_DAMAGE_THROTTLE_MS = 400
local PED_ASSAULT_THROTTLE_MS = 400
local ENTER_LOCK_DURATION_MS = 3000
local FIREARM_SLOTS = { 5, 4, 3, 2 }

local config = {
    enable_army_rhino = true,
}

local policeState = GtasaPoliceLogic.createState()
local nextUnitId = 0
local spawnPickCursor = 0
local modelPickCursor = 0

local activeUnits = {}           -- [unitId] = unit
local policeVehicles = {}        -- [vehElem] = unit
local policePeds = {}            -- [pedElem] = unit
local stolenPoliceVehicles = {}  -- [vehElem] = true
local vehicleLastAttacker = {}   -- [vehElem] = { player = p, atMs = ms }
local lastPlayerShotAt = {}      -- [player] = ms
local losReports = {}            -- [targetPlayer][copPed] = { hasLOS = bool, reportedAt = ms }
local losThrottle = {}           -- [clientPlayer][copPed][targetPlayer] = lastMs
local shotThrottle = {}          -- [clientPlayer] = lastMs
local vehicleDamageThrottle = {} -- [clientPlayer][vehElem] = lastMs
local pedAssaultThrottle = {}    -- [clientPlayer][pedElem] = lastMs
local corpseTimers = {}          -- [timer] = true
local wreckTimers = {}           -- [vehElem] = timer
local playerEvadeStatusCache = {} -- [player] = last sent evade status
local clusterReinforceState = {}  -- [clusterId] = { lastSpawnMs = ms, maxStars = n }
local tickTimer = nil

local function isResourceAvailable(resName)
    if type(exports) ~= "table" or not exports[resName] then
        return false
    end
    if type(getResourceFromName) == "function" then
        local res = getResourceFromName(resName)
        if not res then
            return false
        end
        if type(getResourceState) == "function" then
            local rState = getResourceState(res)
            if rState and rState ~= "running" then
                return false
            end
        end
    end
    return true
end

local function refreshConfigFromCore()
    if isResourceAvailable("gtasa_core") then
        local val = exports.gtasa_core:getConfig("enable_army_rhino", true)
        if type(val) == "boolean" then
            config.enable_army_rhino = val
        end
    end
end

local function safeReservePoliceSlot(entityType, clusterId, entityId)
    if not isResourceAvailable("gtasa_core") then
        return true
    end
    local granted = exports.gtasa_core:reserveSlot(
        "police",
        entityType,
        clusterId,
        entityId,
        GtasaPoliceData.POLICE_PRIORITY
    )
    return granted == true
end

local function safeReleasePoliceSlot(entityType, entityId)
    if not isResourceAvailable("gtasa_core") or entityId == nil then
        return false
    end
    return exports.gtasa_core:releaseSlot("police", entityType, entityId) == true
end

local function getRegionAtPos(x, y, z)
    if isResourceAvailable("gtasa_core") then
        local reg = exports.gtasa_core:getRegionAt(x, y, z)
        if type(reg) == "string" and reg ~= "" then
            return reg
        end
    end
    return "LS"
end

local function collectVehiclePlayerOccupants(veh)
    local players = {}
    if not isElement(veh) then
        return players
    end
    local occs = getVehicleOccupants(veh)
    if type(occs) ~= "table" then
        return players
    end
    for _, occ in pairs(occs) do
        if isElement(occ) and getElementType(occ) == "player" then
            players[#players + 1] = occ
        end
    end
    return players
end

local function computeInterceptWaypoints(startNodeId, targetX, targetY, targetZ)
    local waypoints = {}
    if not isResourceAvailable("gtasa_nav") or startNodeId == nil then
        return waypoints
    end
    local goalNode = exports.gtasa_nav:findNearestNode("vehicle", targetX, targetY, targetZ, 200)
    if not goalNode or goalNode.id == nil then
        return waypoints
    end
    local pathIds = exports.gtasa_nav:findPath(
        "vehicle",
        startNodeId,
        goalNode.id,
        GtasaPoliceData.INTERCEPT_MAX_STEPS,
        true
    )
    if type(pathIds) ~= "table" then
        return waypoints
    end
    for i = 1, #pathIds do
        local node = exports.gtasa_nav:getNodeById("vehicle", pathIds[i])
        if type(node) == "table" then
            waypoints[#waypoints + 1] = {
                id = node.id,
                x = node.x,
                y = node.y,
                z = node.z,
            }
        end
    end
    return waypoints
end

local function copyWaypoints(wps)
    local out = {}
    if type(wps) ~= "table" then
        return out
    end
    for i = 1, #wps do
        local wp = wps[i]
        out[i] = {
            id = wp.id,
            x = wp.x,
            y = wp.y,
            z = wp.z,
        }
    end
    return out
end

local function copyElementList(list)
    local out = {}
    if type(list) ~= "table" then
        return out
    end
    local seen = {}
    for i = 1, #list do
        local el = list[i]
        if isElement(el) and not seen[el] then
            seen[el] = true
            out[#out + 1] = el
        end
    end
    return out
end

local function sameElementList(a, b)
    local listA = type(a) == "table" and a or {}
    local listB = type(b) == "table" and b or {}
    if #listA ~= #listB then
        return false
    end
    local setA = {}
    for i = 1, #listA do
        setA[listA[i]] = true
    end
    for i = 1, #listB do
        if not setA[listB[i]] then
            return false
        end
    end
    return true
end

local function isTargetEligibleForUnit(unit, targetPlayer)
    if not unit or not isElement(targetPlayer) then
        return false
    end
    if type(unit.eligibleTargets) == "table" then
        for i = 1, #unit.eligibleTargets do
            if unit.eligibleTargets[i] == targetPlayer then
                return true
            end
        end
    end
    return unit.target == targetPlayer
end

local function setUnitSirens(unit, enabled)
    if unit and isElement(unit.vehicle) and type(setVehicleSirensOn) == "function" then
        setVehicleSirensOn(unit.vehicle, enabled == true)
    end
end

local function buildPatrolWaypoints(startNode, prevNodeId, heading, count)
    local waypoints = {}
    if not isResourceAvailable("gtasa_nav") or type(startNode) ~= "table" or startNode.id == nil then
        return waypoints, startNode and startNode.id or nil, prevNodeId, heading or 0
    end
    local steps = tonumber(count) or 6
    local curNode = startNode
    local prevId = prevNodeId
    local curHeading = tonumber(heading) or 0
    for _ = 1, steps do
        local nextNode = exports.gtasa_nav:getNextNode("vehicle", curNode.id, prevId, curHeading)
        if type(nextNode) ~= "table" or nextNode.id == nil then
            break
        end
        curHeading = GtasaPoliceData.computeHeadingMTA(nextNode.x - curNode.x, nextNode.y - curNode.y)
        waypoints[#waypoints + 1] = {
            id = nextNode.id,
            x = nextNode.x,
            y = nextNode.y,
            z = nextNode.z,
        }
        prevId = curNode.id
        curNode = nextNode
    end
    return waypoints, curNode.id, prevId, curHeading
end

local function sendEvadeStatus(player, status, force)
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    local payload = status or {
        stars = 0,
        phase = "clear",
        remainingDist = 0,
        remainingSec = 0,
        searchRadius = 0,
        vehicleSwapped = false,
    }
    local prev = playerEvadeStatusCache[player]
    if not force then
        if payload.stars == 0 and prev == nil then
            return
        end
        if prev
            and prev.stars == payload.stars
            and prev.phase == payload.phase
            and prev.remainingDist == payload.remainingDist
            and prev.remainingSec == payload.remainingSec
            and prev.searchRadius == payload.searchRadius
            and prev.vehicleSwapped == (payload.vehicleSwapped == true) then
            return
        end
    end
    if (tonumber(payload.stars) or 0) <= 0 then
        playerEvadeStatusCache[player] = nil
    else
        playerEvadeStatusCache[player] = {
            stars = payload.stars,
            phase = payload.phase,
            remainingDist = payload.remainingDist,
            remainingSec = payload.remainingSec,
            searchRadius = payload.searchRadius,
            vehicleSwapped = payload.vehicleSwapped == true,
        }
    end
    triggerClientEvent(player, "gtasa:police:evadeStatus", resourceRoot, payload)
end

local function initPlayerLkp(player, nowMs)
    if not isElement(player) then
        return
    end
    if getElementInterior(player) ~= 0 or getElementDimension(player) ~= 0 then
        return
    end
    local px, py, pz = getElementPosition(player)
    if type(px) == "number" and type(py) == "number" then
        GtasaPoliceLogic.updateLastKnownPosition(
            policeState,
            player,
            px,
            py,
            tonumber(pz) or 0,
            nowMs,
            getPedOccupiedVehicle(player)
        )
    end
end

local function hasFreshLOS(player, nowMs)
    local byCop = losReports[player]
    if type(byCop) ~= "table" or not isElement(player) then
        return false
    end
    local pInt = getElementInterior(player)
    local pDim = getElementDimension(player)
    local px, py, pz = getElementPosition(player)
    for copPed, rec in pairs(byCop) do
        if isElement(copPed) and not isPedDead(copPed) and policePeds[copPed] ~= nil then
            if rec.hasLOS == true and (nowMs - (rec.reportedAt or 0)) <= GtasaPoliceData.LOS_EXPIRE_MS then
                if getElementInterior(copPed) == pInt and getElementDimension(copPed) == pDim then
                    local cx, cy, cz = getElementPosition(copPed)
                    if GtasaPoliceData.dist3D(px, py, pz, cx, cy, cz) <= GtasaPoliceData.MAX_LOS_DISTANCE then
                        return true
                    end
                end
            end
        else
            byCop[copPed] = nil
        end
    end
    return false
end

local function computeNearestLiveCopDist(player)
    if not isElement(player) then
        return math.huge
    end
    local pInt = getElementInterior(player)
    local pDim = getElementDimension(player)
    local px, py = getElementPosition(player)
    if type(px) ~= "number" or type(py) ~= "number" then
        return math.huge
    end
    local best = math.huge
    for ped, unit in pairs(policePeds) do
        if isElement(ped) and not isPedDead(ped) and unit and not unit.despawning then
            if getElementInterior(ped) == pInt and getElementDimension(ped) == pDim then
                local occVeh = getPedOccupiedVehicle(ped)
                local posElem = isElement(occVeh) and occVeh or ped
                local cx, cy = getElementPosition(posElem)
                if type(cx) == "number" and type(cy) == "number" then
                    local d = GtasaPoliceData.dist2D(px, py, cx, cy)
                    if d < best then
                        best = d
                    end
                end
            end
        end
    end
    return best
end

local function buildPedSyncPayload(unit, ped)
    local isPassive = (unit.mode == "idle" or unit.mode == "patrol")
    local targets = isPassive and {} or copyElementList(unit.eligibleTargets)
    if not isPassive and #targets == 0 and isElement(unit.target) then
        targets[1] = unit.target
    end
    local canShoot = false
    if not isPassive and type(unit.pedCanShoot) == "table" then
        canShoot = (unit.pedCanShoot[ped] == true)
    end
    return {
        ped = ped,
        vehicle = isElement(unit.vehicle) and unit.vehicle or nil,
        target = (not isPassive and isElement(unit.target)) and unit.target or nil,
        targets = targets,
        stars = (not isPassive) and unit.stars or 0,
        mode = unit.mode or "chase",
        canShoot = canShoot,
        waypoints = (unit.mode ~= "idle") and copyWaypoints(unit.waypoints) or {},
        lkpX = (not isPassive) and unit.lkpX or nil,
        lkpY = (not isPassive) and unit.lkpY or nil,
        lkpZ = (not isPassive) and unit.lkpZ or nil,
    }
end

local function sendPedSyncState(unit, ped, fallbackPlayer)
    if not unit or not isElement(ped) or isPedDead(ped) then
        return false
    end
    local pedSyncer = getElementSyncer(ped)
    if not isElement(pedSyncer) or getElementType(pedSyncer) ~= "player" then
        pedSyncer = nil
    end

    local vehSyncer = nil
    local occVeh = getPedOccupiedVehicle(ped)
    if isElement(occVeh) and policeVehicles[occVeh] == unit then
        vehSyncer = getElementSyncer(occVeh)
    elseif isElement(unit.vehicle) and policeVehicles[unit.vehicle] == unit then
        vehSyncer = getElementSyncer(unit.vehicle)
    end
    if not isElement(vehSyncer) or getElementType(vehSyncer) ~= "player" then
        vehSyncer = nil
    end

    local payload = buildPedSyncPayload(unit, ped)
    local sent = false
    if pedSyncer ~= nil then
        triggerClientEvent(pedSyncer, "gtasa:policeSyncState", resourceRoot, payload)
        sent = true
    end
    if vehSyncer ~= nil and vehSyncer ~= pedSyncer then
        triggerClientEvent(vehSyncer, "gtasa:policeSyncState", resourceRoot, payload)
        sent = true
    end
    if not sent and isElement(fallbackPlayer) and getElementType(fallbackPlayer) == "player" then
        triggerClientEvent(fallbackPlayer, "gtasa:policeSyncState", resourceRoot, payload)
        sent = true
    end
    return sent
end

local function sendUnitSyncState(unit, fallbackPlayer)
    if not unit or type(unit.peds) ~= "table" then
        return
    end
    for i = 1, #unit.peds do
        sendPedSyncState(unit, unit.peds[i], fallbackPlayer)
    end
end

local function clearCopFromLosMaps(cop)
    for _, byCop in pairs(losReports) do
        byCop[cop] = nil
    end
    for _, byCop in pairs(losThrottle) do
        byCop[cop] = nil
    end
    for _, byCop in pairs(pedAssaultThrottle) do
        byCop[cop] = nil
    end
end

local function clearTargetFromLosThrottle(targetPlayer)
    for _, byCop in pairs(losThrottle) do
        for _, byTarget in pairs(byCop) do
            byTarget[targetPlayer] = nil
        end
    end
end

local function scheduleWreckCleanup(veh)
    if not isElement(veh) or wreckTimers[veh] then
        return
    end
    local timer
    timer = setTimer(function()
        wreckTimers[veh] = nil
        if isElement(veh) then
            destroyElement(veh)
        end
    end, GtasaPoliceData.WRECK_CLEANUP_MS, 1)
    if timer then
        wreckTimers[veh] = timer
    end
end

local function hasPlayerOccupant(veh)
    if not isElement(veh) then
        return false
    end
    local occs = getVehicleOccupants(veh)
    if type(occs) ~= "table" then
        return false
    end
    for _, occ in pairs(occs) do
        if isElement(occ) and getElementType(occ) == "player" then
            return true
        end
    end
    return false
end

local function dismountPedsFromVehicle(unit, veh, nowMs, fallbackTarget)
    if not unit or not isElement(veh) or type(unit.peds) ~= "table" then
        return false
    end
    local vx, vy, vz = getElementPosition(veh)
    local _, _, rz = getElementRotation(veh)
    local tx, ty = nil, nil
    local refTarget = isElement(unit.target) and unit.target or fallbackTarget
    if isElement(refTarget) then
        tx, ty = getElementPosition(refTarget)
    end

    local anyDismounted = false
    for i = 1, #unit.peds do
        local ped = unit.peds[i]
        if isElement(ped) and not isPedDead(ped) and getPedOccupiedVehicle(ped) == veh then
            local seat = (type(getPedOccupiedVehicleSeat) == "function" and getPedOccupiedVehicleSeat(ped)) or (i - 1)
            if type(setPedDoingGangDriveby) == "function" then
                setPedDoingGangDriveby(ped, false)
            end
            local outX, outY, outZ, heading = GtasaPoliceData.computeDismountTransform(vx, vy, vz, rz, seat, tx, ty)
            removePedFromVehicle(ped)
            setElementPosition(ped, outX, outY, outZ)
            setElementRotation(ped, 0, 0, heading)
            anyDismounted = true
        end
    end
    if anyDismounted then
        unit.dismountedAt = nowMs
    end
    return anyDismounted
end

local function dismountUnitPeds(unit, nowMs)
    if not unit or not isElement(unit.vehicle) then
        return false
    end
    return dismountPedsFromVehicle(unit, unit.vehicle, nowMs, unit.target)
end

local function reboardUnitPeds(unit, nowMs)
    if not unit or unit.despawning or not unit.dismountedAt then
        return false
    end
    local veh = unit.vehicle
    if not isElement(veh) or policeVehicles[veh] ~= unit then
        return false
    end
    if type(isVehicleBlown) == "function" and isVehicleBlown(veh) then
        return false
    end
    if type(getElementHealth) == "function" and (getElementHealth(veh) or 0) <= 250 then
        return false
    end
    local rx, ry = getElementRotation(veh)
    if GtasaPoliceData.isVehicleFlipped(rx, ry) then
        return false
    end
    if unit.enterLockUntil and nowMs < unit.enterLockUntil then
        return false
    end
    if hasPlayerOccupant(veh) then
        return false
    end
    if not isElement(unit.target) or isPedDead(unit.target) then
        return false
    end

    local vx, vy = getElementPosition(veh)
    local tx, ty = getElementPosition(unit.target)
    local distToTarget = GtasaPoliceData.dist2D(vx, vy, tx, ty)
    local vehModel = (type(getElementModel) == "function" and getElementModel(veh)) or 596
    if not GtasaPoliceLogic.shouldUnitReboard(vehModel, distToTarget, unit.dismountedAt, nowMs) then
        return false
    end

    local apiMaxPass = (type(getVehicleMaxPassengers) == "function") and getVehicleMaxPassengers(veh) or nil
    local seatCap = GtasaPoliceData.getVehicleSeatCapacity(vehModel, apiMaxPass)
    local anyReboarded = false

    for i = 1, #unit.peds do
        local ped = unit.peds[i]
        if isElement(ped) and not isPedDead(ped) and getPedOccupiedVehicle(ped) ~= veh then
            local px, py = getElementPosition(ped)
            if GtasaPoliceData.dist2D(px, py, vx, vy) <= GtasaPoliceData.REBOARD_MAX_VEH_DIST then
                local freeSeat = nil
                for s = 0, seatCap - 1 do
                    if not isElement(getVehicleOccupant(veh, s)) then
                        freeSeat = s
                        break
                    end
                end
                if freeSeat ~= nil then
                    if type(setPedDoingGangDriveby) == "function" then
                        setPedDoingGangDriveby(ped, false)
                    end
                    if warpPedIntoVehicle(ped, veh, freeSeat) then
                        anyReboarded = true
                    end
                end
            end
        end
    end

    if anyReboarded then
        if isElement(getVehicleOccupant(veh, 0)) then
            unit.dismountedAt = nil
        end
    end
    return anyReboarded
end

local function despawnUnit(unit, forceDestroyVeh)
    if not unit or unit.despawning then
        return false
    end
    unit.despawning = true
    activeUnits[unit.id] = nil

    local veh = unit.vehicle
    local hadVehSlot = unit.slotVehReserved == true
    unit.vehicle = nil
    unit.slotVehReserved = false
    if veh ~= nil then
        policeVehicles[veh] = nil
        vehicleLastAttacker[veh] = nil
    end

    local pedsCopy = {}
    if type(unit.peds) == "table" then
        for i = 1, #unit.peds do
            pedsCopy[i] = unit.peds[i]
        end
    end
    unit.peds = {}

    for i = 1, #pedsCopy do
        local ped = pedsCopy[i]
        policePeds[ped] = nil
        clearCopFromLosMaps(ped)
        if unit.pedSlotsReserved and unit.pedSlotsReserved[ped] then
            unit.pedSlotsReserved[ped] = nil
            safeReleasePoliceSlot("ped", ped)
        end
        if isElement(ped) then
            local syncer = getElementSyncer(ped)
            if isElement(syncer) and getElementType(syncer) == "player" then
                triggerClientEvent(syncer, "gtasa:policeSyncState", resourceRoot, {
                    ped = ped,
                    mode = "despawn",
                })
            end
            destroyElement(ped)
        end
    end

    if hadVehSlot and veh ~= nil then
        safeReleasePoliceSlot("vehicle", veh)
    end
    if isElement(veh) then
        if forceDestroyVeh == true or not hasPlayerOccupant(veh) then
            destroyElement(veh)
        else
            stolenPoliceVehicles[veh] = true
        end
    end
    return true
end

local function collectLiveWantedPlayers(exteriorOnly)
    local wantedPlayers = {}
    local wantedPosList = {}
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and not isPedDead(p) then
            if not exteriorOnly or getElementInterior(p) == 0 then
                local stars = GtasaPoliceLogic.getWantedLevel(policeState, p)
                if stars >= 1 then
                    local px, py, pz = getElementPosition(p)
                    if type(px) == "number" and type(py) == "number" then
                        wantedPlayers[#wantedPlayers + 1] = p
                        wantedPosList[#wantedPosList + 1] = {
                            player = p,
                            stars = stars,
                            x = px,
                            y = py,
                            z = tonumber(pz) or 0,
                        }
                    end
                end
            end
        end
    end
    return wantedPlayers, wantedPosList
end

local function collectAllPlayerPositions(excludePlayer)
    local list = {}
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and p ~= excludePlayer and getElementInterior(p) == 0 then
            local px, py, pz = getElementPosition(p)
            if type(px) == "number" and type(py) == "number" then
                list[#list + 1] = { player = p, x = px, y = py, z = tonumber(pz) or 0 }
            end
        end
    end
    return list
end

local function pedHasFirearm(ped)
    if type(getPedWeapon) ~= "function" then
        return true
    end
    for i = 1, #FIREARM_SLOTS do
        local s = FIREARM_SLOTS[i]
        local wId = getPedWeapon(ped, s)
        local ammo = (type(getPedTotalAmmo) == "function") and getPedTotalAmmo(ped, s) or 999
        if type(wId) == "number" and wId > 15 and (type(ammo) ~= "number" or ammo > 0) then
            return true
        end
    end
    return false
end

local function compareShooterCandidates(a, b)
    if a.tier ~= b.tier then
        return a.tier < b.tier
    end
    if math.abs(a.dist - b.dist) > 1e-4 then
        return a.dist < b.dist
    end
    if a.isPassenger ~= b.isPassenger then
        return a.isPassenger
    end
    if a.unitId ~= b.unitId then
        return a.unitId < b.unitId
    end
    return a.pedIndex < b.pedIndex
end

local function updateGlobalShooterBudgets(dirtyUnits)
    local unitsList = {}
    for _, unit in pairs(activeUnits) do
        if not unit.despawning then
            unitsList[#unitsList + 1] = unit
        end
    end
    table.sort(unitsList, function(a, b)
        return (a.id or 0) < (b.id or 0)
    end)

    local candidatesByTarget = {}
    local targetStars = {}
    local desiredByPed = {}

    for uIdx = 1, #unitsList do
        local unit = unitsList[uIdx]
        local target = unit.target
        if unit.mode ~= "idle" and unit.mode ~= "patrol" and isElement(target) and not isPedDead(target) then
            local stars = GtasaPoliceLogic.getWantedLevel(policeState, target)
            if stars >= 1 then
                targetStars[target] = stars
                local list = candidatesByTarget[target]
                if not list then
                    list = {}
                    candidatesByTarget[target] = list
                end
                local tx, ty = getElementPosition(target)
                for pIdx = 1, #unit.peds do
                    local ped = unit.peds[pIdx]
                    if isElement(ped) and not isPedDead(ped) and pedHasFirearm(ped) then
                        local occVeh = getPedOccupiedVehicle(ped)
                        local inVeh = isElement(occVeh)
                        local vehModel = inVeh
                            and ((type(getElementModel) == "function" and getElementModel(occVeh)) or 596)
                            or nil
                        if vehModel ~= 432 then
                            local posElem = inVeh and occVeh or ped
                            local px, py = getElementPosition(posElem)
                            local dist = GtasaPoliceData.dist2D(px, py, tx, ty)
                            local seat = inVeh
                                and ((type(getPedOccupiedVehicleSeat) == "function"
                                    and getPedOccupiedVehicleSeat(ped)) or 0)
                                or nil
                            local isPassenger = (inVeh and seat ~= 0)
                            local tier
                            if (not inVeh) or unit.mode == "chase_foot" or unit.mode == "shoot" then
                                tier = 1
                            elseif stars >= 3 and dist <= GtasaPoliceData.DRIVEBY_RANGE then
                                tier = isPassenger and 2 or 3
                            else
                                tier = 4
                            end
                            list[#list + 1] = {
                                unitId = unit.id or 0,
                                ped = ped,
                                pedIndex = pIdx,
                                tier = tier,
                                dist = dist,
                                isPassenger = isPassenger,
                            }
                        end
                    end
                end
            end
        end
    end

    for target, candidates in pairs(candidatesByTarget) do
        table.sort(candidates, compareShooterCandidates)
        local maxShooters = GtasaPoliceData.getMaxSimultaneousShooters(targetStars[target] or 1)
        local grantCount = math.min(maxShooters, #candidates)
        for k = 1, grantCount do
            desiredByPed[candidates[k].ped] = true
        end
    end

    for uIdx = 1, #unitsList do
        local unit = unitsList[uIdx]
        local prevMap = type(unit.pedCanShoot) == "table" and unit.pedCanShoot or {}
        local nextMap = {}
        local toSync = {}
        local unitDirty = (type(dirtyUnits) == "table" and dirtyUnits[unit] == true)

        for pIdx = 1, #unit.peds do
            local ped = unit.peds[pIdx]
            if isElement(ped) and not isPedDead(ped) then
                local nextCanShoot = (desiredByPed[ped] == true)
                local prevCanShoot = prevMap[ped]
                nextMap[ped] = nextCanShoot
                local changed = (prevCanShoot ~= nextCanShoot)
                if unitDirty or (changed and (unit.mode ~= "idle" or prevCanShoot == true)) then
                    toSync[#toSync + 1] = ped
                end
            end
        end

        unit.pedCanShoot = nextMap
        for sIdx = 1, #toSync do
            sendPedSyncState(unit, toSync[sIdx], unit.target)
        end
    end
end

local function setUnitIdle(unit, allPlayerPos)
    if not unit or unit.despawning then
        return
    end
    local wasIdle = (unit.mode == "idle" and unit.target == nil)
    unit.mode = "idle"
    unit.target = nil
    unit.eligibleTargets = {}
    unit.waypoints = {}
    unit.lkpX = nil
    unit.lkpY = nil
    unit.lkpZ = nil
    setUnitSirens(unit, false)
    local clearedShoot = {}
    if type(unit.peds) == "table" then
        for i = 1, #unit.peds do
            clearedShoot[unit.peds[i]] = false
        end
    end
    unit.pedCanShoot = clearedShoot
    if not wasIdle then
        local fallback = nil
        if type(allPlayerPos) == "table" and #allPlayerPos > 0 then
            fallback = allPlayerPos[1].player
        end
        sendUnitSyncState(unit, fallback)
    end
end

local function refreshPatrolUnitWaypoints(unit, nowMs)
    if not unit or unit.despawning or not isElement(unit.vehicle) or not isResourceAvailable("gtasa_nav") then
        return false
    end
    local vx, vy, vz = getElementPosition(unit.vehicle)
    local anchor = nil
    if unit.patrolLastNodeId ~= nil then
        anchor = exports.gtasa_nav:getNodeById("vehicle", unit.patrolLastNodeId)
    end
    if not anchor then
        anchor = exports.gtasa_nav:findNearestNode("vehicle", vx, vy, vz, 150)
    end
    if not anchor then
        return false
    end
    local wps, lastId, prevId, h = buildPatrolWaypoints(anchor, unit.patrolPrevNodeId, unit.patrolHeading, 6)
    if #wps == 0 then
        return false
    end
    unit.waypoints = wps
    unit.patrolLastNodeId = lastId
    unit.patrolPrevNodeId = prevId
    unit.patrolHeading = h
    unit.lastPatrolWpAt = nowMs
    return true
end

local function setUnitPatrol(unit, allPlayerPos, nowMs)
    if not unit or unit.despawning then
        return
    end
    if unit.isPatrol == true and not isElement(unit.vehicle) then
        despawnUnit(unit)
        return
    end
    local wasPatrol = (unit.mode == "patrol" and unit.target == nil)
    unit.mode = "patrol"
    unit.target = nil
    unit.stars = 0
    unit.intercept = false
    unit.eligibleTargets = {}
    unit.lkpX = nil
    unit.lkpY = nil
    unit.lkpZ = nil
    setUnitSirens(unit, false)
    local clearedShoot = {}
    if type(unit.peds) == "table" then
        for i = 1, #unit.peds do
            clearedShoot[unit.peds[i]] = false
        end
    end
    unit.pedCanShoot = clearedShoot
    local refreshed = false
    if not wasPatrol or type(unit.waypoints) ~= "table" or #unit.waypoints == 0 then
        refreshed = refreshPatrolUnitWaypoints(unit, nowMs or getTickCount())
    end
    if not wasPatrol or refreshed then
        local fallback = nil
        if type(allPlayerPos) == "table" and #allPlayerPos > 0 then
            fallback = allPlayerPos[1].player
        end
        sendUnitSyncState(unit, fallback)
    end
end

local function addVehicleAccompliceToUnits(vehicle, newWantedPlayer)
    if not isElement(vehicle) or not isElement(newWantedPlayer) then
        return
    end
    local occupants = collectVehiclePlayerOccupants(vehicle)
    local occSet = {}
    for i = 1, #occupants do
        occSet[occupants[i]] = true
    end
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" then
            local relevant = (unit.target ~= nil and occSet[unit.target] == true)
            if not relevant and type(unit.eligibleTargets) == "table" then
                for k = 1, #unit.eligibleTargets do
                    if occSet[unit.eligibleTargets[k]] then
                        relevant = true
                        break
                    end
                end
            end
            if relevant and not isTargetEligibleForUnit(unit, newWantedPlayer) then
                unit.eligibleTargets = unit.eligibleTargets or {}
                unit.eligibleTargets[#unit.eligibleTargets + 1] = newWantedPlayer
                sendUnitSyncState(unit, unit.target)
            end
        end
    end
end

local function cleanupOrphanUnits(excludePlayer, isQuit)
    local allPlayerPos = collectAllPlayerPositions(isQuit and excludePlayer or nil)
    local _, wantedPosList = collectLiveWantedPlayers(true)
    local filteredWanted = {}
    for i = 1, #wantedPosList do
        if wantedPosList[i].player ~= excludePlayer then
            filteredWanted[#filteredWanted + 1] = wantedPosList[i]
        end
    end

    local snapshot = {}
    for _, unit in pairs(activeUnits) do
        snapshot[#snapshot + 1] = unit
    end

    local dirtyUnits = {}
    local hasDirty = false
    for i = 1, #snapshot do
        local unit = snapshot[i]
        if activeUnits[unit.id] then
            local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
            if not isElement(anchor) then
                despawnUnit(unit)
            else
                local ux, uy = getElementPosition(anchor)
                local maxR = (unit.mode == "patrol")
                    and GtasaPoliceData.PATROL_DESPAWN_RADIUS
                    or GtasaPoliceData.DESPAWN_RADIUS
                if GtasaPoliceLogic.shouldDespawnUnit(ux, uy, allPlayerPos, maxR) then
                    despawnUnit(unit)
                elseif #filteredWanted == 0 then
                    if unit.isPatrol then
                        setUnitPatrol(unit, allPlayerPos, getTickCount())
                    elseif GtasaPoliceLogic.shouldDespawnUnit(
                        ux,
                        uy,
                        allPlayerPos,
                        GtasaPoliceData.CLEAR_DESPAWN_DIST
                    ) then
                        despawnUnit(unit)
                    else
                        setUnitIdle(unit, allPlayerPos)
                    end
                elseif unit.mode ~= "patrol" and (unit.target == excludePlayer or not isElement(unit.target)
                    or getElementInterior(unit.target) ~= 0
                    or GtasaPoliceLogic.getWantedLevel(policeState, unit.target) < 1) then
                    local nearest = GtasaPoliceLogic.findNearestWanted(ux, uy, filteredWanted)
                    if not nearest
                        or GtasaPoliceData.dist2D(ux, uy, nearest.x, nearest.y) > GtasaPoliceData.DESPAWN_RADIUS then
                        if unit.isPatrol then
                            setUnitPatrol(unit, allPlayerPos, getTickCount())
                        else
                            setUnitIdle(unit, allPlayerPos)
                        end
                    else
                        unit.mode = "chase"
                        unit.target = nearest.player
                        unit.stars = nearest.stars
                        setUnitSirens(unit, true)
                        if not isTargetEligibleForUnit(unit, nearest.player) then
                            unit.eligibleTargets = { nearest.player }
                        end
                        dirtyUnits[unit] = true
                        hasDirty = true
                    end
                end
            end
        end
    end

    if hasDirty then
        updateGlobalShooterBudgets(dirtyUnits)
    end

    if isQuit then
        local stolenSnap = {}
        for veh, _ in pairs(stolenPoliceVehicles) do
            stolenSnap[#stolenSnap + 1] = veh
        end
        for i = 1, #stolenSnap do
            local veh = stolenSnap[i]
            if not isElement(veh) then
                stolenPoliceVehicles[veh] = nil
            elseif not hasPlayerOccupant(veh) then
                local vx, vy = getElementPosition(veh)
                if GtasaPoliceLogic.shouldDespawnUnit(vx, vy, allPlayerPos, GtasaPoliceData.DESPAWN_RADIUS) then
                    stolenPoliceVehicles[veh] = nil
                    destroyElement(veh)
                end
            end
        end
    end
end

local function collectAllVehiclePositions()
    local list = {}
    local vehs = getElementsByType("vehicle")
    for i = 1, #vehs do
        local v = vehs[i]
        if isElement(v) then
            local vx, vy = getElementPosition(v)
            if type(vx) == "number" and type(vy) == "number" then
                list[#list + 1] = { x = vx, y = vy }
            end
        end
    end
    return list
end

local function computeWantedClusters(wantedPlayers, wantedPosList)
    if #wantedPlayers == 0 then
        return {}
    end
    local clusters
    if isResourceAvailable("gtasa_core") then
        clusters = exports.gtasa_core:getSpatialClusters(wantedPlayers, GtasaPoliceData.CLUSTER_RADIUS)
    else
        clusters = {}
        for i = 1, #wantedPosList do
            local item = wantedPosList[i]
            clusters[#clusters + 1] = {
                id = "cluster_" .. tostring(i),
                cx = item.x,
                cy = item.y,
                cz = item.z,
                players = { item },
            }
        end
    end
    if type(clusters) ~= "table" then
        return {}
    end
    return clusters
end

local function distanceToCluster(ux, uy, cluster)
    local members = type(cluster.players) == "table" and cluster.players or {}
    if #members > 0 then
        local best = math.huge
        for i = 1, #members do
            local m = members[i]
            local d = GtasaPoliceData.dist2D(ux, uy, m.x, m.y)
            if d < best then
                best = d
            end
        end
        return best
    end
    return GtasaPoliceData.dist2D(ux, uy, cluster.cx, cluster.cy)
end

local function findNearestCluster(ux, uy, clusters)
    if type(clusters) ~= "table" or #clusters == 0 then
        return nil, math.huge
    end
    local best = nil
    local bestDist = math.huge
    for i = 1, #clusters do
        local cl = clusters[i]
        local d = distanceToCluster(ux, uy, cl)
        if d < bestDist then
            bestDist = d
            best = cl
        end
    end
    return best, bestDist
end

local function rebindUnitCluster(unit, newClusterId)
    if not unit or unit.despawning or not newClusterId or unit.clusterId == newClusterId then
        return true
    end
    local oldClusterId = unit.clusterId

    if unit.slotVehReserved and isElement(unit.vehicle) then
        safeReleasePoliceSlot("vehicle", unit.vehicle)
        local okVeh = safeReservePoliceSlot("vehicle", newClusterId, unit.vehicle)
        if not okVeh then
            unit.slotVehReserved = safeReservePoliceSlot("vehicle", oldClusterId, unit.vehicle)
            return false
        end
    end

    if type(unit.peds) == "table" and type(unit.pedSlotsReserved) == "table" then
        for i = 1, #unit.peds do
            local ped = unit.peds[i]
            if unit.pedSlotsReserved[ped] and isElement(ped) then
                safeReleasePoliceSlot("ped", ped)
                if not safeReservePoliceSlot("ped", newClusterId, ped) then
                    unit.pedSlotsReserved[ped] = safeReservePoliceSlot("ped", oldClusterId, ped)
                end
            end
        end
    end

    unit.clusterId = newClusterId
    return true
end

local function collectClusterEligibleTargets(cluster, extraTarget)
    local out = {}
    local seen = {}

    local function addPlayerAndOccupants(p)
        if not isElement(p) or getElementType(p) ~= "player" or isPedDead(p) then
            return
        end
        if GtasaPoliceLogic.getWantedLevel(policeState, p) < 1 then
            return
        end
        if not seen[p] then
            seen[p] = true
            out[#out + 1] = p
        end
        local veh = getPedOccupiedVehicle(p)
        if isElement(veh) then
            local occs = collectVehiclePlayerOccupants(veh)
            for k = 1, #occs do
                local occ = occs[k]
                if not seen[occ] and not isPedDead(occ) and GtasaPoliceLogic.getWantedLevel(policeState, occ) >= 1 then
                    seen[occ] = true
                    out[#out + 1] = occ
                end
            end
        end
    end

    if type(cluster) == "table" and type(cluster.players) == "table" then
        for i = 1, #cluster.players do
            local p = cluster.players[i].player or cluster.players[i].id
            addPlayerAndOccupants(p)
        end
    end
    if isElement(extraTarget) then
        addPlayerAndOccupants(extraTarget)
    end
    return out
end

local function countUnitsInCluster(cluster)
    local count = 0
    local radius = GtasaPoliceData.DESPAWN_RADIUS
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" then
            if unit.clusterId == nil or unit.clusterId == cluster.id then
                local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
                if isElement(anchor) then
                    local ux, uy = getElementPosition(anchor)
                    if distanceToCluster(ux, uy, cluster) <= radius then
                        count = count + 1
                    end
                end
            end
        end
    end
    return count
end

local function pickBalancedTargetForCluster(cluster, clusterTargets)
    if type(clusterTargets) ~= "table" or #clusterTargets == 0 then
        return nil
    end
    if #clusterTargets == 1 then
        return clusterTargets[1]
    end
    local counts = {}
    for i = 1, #clusterTargets do
        counts[clusterTargets[i]] = 0
    end
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" and unit.clusterId == cluster.id then
            if unit.target ~= nil and counts[unit.target] ~= nil then
                counts[unit.target] = counts[unit.target] + 1
            end
        end
    end
    local bestTarget = clusterTargets[1]
    local bestCount = counts[bestTarget] or 0
    for i = 2, #clusterTargets do
        local cand = clusterTargets[i]
        local c = counts[cand] or 0
        if c < bestCount then
            bestCount = c
            bestTarget = cand
        end
    end
    return bestTarget
end

local function countPatrolUnitsInRegion(region)
    local count = 0
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.isPatrol == true and unit.mode == "patrol"
            and unit.region == region and isElement(unit.vehicle) then
            count = count + 1
        end
    end
    return count
end

local function spawnPatrolUnit(cluster, spawnNode, region, fallbackPlayer, nowMs)
    local reg = GtasaPoliceData.REGIONAL_POLICE[region] or GtasaPoliceData.REGIONAL_POLICE.LS
    local x = tonumber(spawnNode.x) or 0
    local y = tonumber(spawnNode.y) or 0
    local z = tonumber(spawnNode.z) or 0

    local wps, lastNodeId, prevNodeId, wpHeading = buildPatrolWaypoints(spawnNode, nil, 0, 6)
    local heading = 0
    if #wps > 0 then
        heading = GtasaPoliceData.computeHeadingMTA(wps[1].x - x, wps[1].y - y)
    end

    local veh = createVehicle(reg.vehicleModel, x, y, z + SPAWN_Z_OFFSET, 0, 0, heading)
    if not isElement(veh) then
        return nil
    end
    if type(toggleVehicleRespawn) == "function" then
        toggleVehicleRespawn(veh, false)
    end
    if type(setVehicleSirensOn) == "function" then
        setVehicleSirensOn(veh, false)
    end

    if not safeReservePoliceSlot("vehicle", cluster.id, veh) then
        destroyElement(veh)
        return nil
    end

    local peds = {}
    local pedSlots = {}
    local apiMaxPass = (type(getVehicleMaxPassengers) == "function") and getVehicleMaxPassengers(veh) or nil
    local seatCap = GtasaPoliceData.getVehicleSeatCapacity(reg.vehicleModel, apiMaxPass)
    local pedsToSpawn = math.min(2, seatCap)
    local weapons = { 3, 22 }

    for seat = 0, pedsToSpawn - 1 do
        local ped = createPed(reg.pedSkin, x, y, z + SPAWN_Z_OFFSET, heading)
        if isElement(ped) then
            if safeReservePoliceSlot("ped", cluster.id, ped) then
                if warpPedIntoVehicle(ped, veh, seat) then
                    pedSlots[ped] = true
                    peds[#peds + 1] = ped
                    for wIdx = 1, #weapons do
                        giveWeapon(ped, weapons[wIdx], 999, wIdx == #weapons)
                    end
                else
                    safeReleasePoliceSlot("ped", ped)
                    destroyElement(ped)
                    break
                end
            else
                destroyElement(ped)
                break
            end
        end
    end

    if #peds == 0 then
        safeReleasePoliceSlot("vehicle", veh)
        destroyElement(veh)
        return nil
    end

    nextUnitId = nextUnitId + 1
    local unit = {
        id = nextUnitId,
        vehicle = veh,
        peds = peds,
        pedSlotsReserved = pedSlots,
        slotVehReserved = true,
        clusterId = cluster.id,
        region = region,
        target = nil,
        eligibleTargets = {},
        stars = 0,
        intercept = false,
        mode = "patrol",
        isPatrol = true,
        pedCanShoot = {},
        waypoints = wps,
        patrolLastNodeId = lastNodeId,
        patrolPrevNodeId = prevNodeId,
        patrolHeading = wpHeading,
        lastPatrolWpAt = nowMs or getTickCount(),
        lastInterceptAt = 0,
        lkpX = nil,
        lkpY = nil,
        lkpZ = nil,
        despawning = false,
    }

    activeUnits[unit.id] = unit
    policeVehicles[veh] = unit
    for i = 1, #peds do
        policePeds[peds[i]] = unit
    end

    sendUnitSyncState(unit, fallbackPlayer)
    return unit
end

local function spawnPoliceUnit(cluster, spawnNode, profile, targetPlayer, eligibleTargets, deferSync)
    local x = tonumber(spawnNode.x) or 0
    local y = tonumber(spawnNode.y) or 0
    local z = tonumber(spawnNode.z) or 0
    local tx, ty, tz = getElementPosition(targetPlayer)
    local heading = GtasaPoliceData.computeHeadingMTA((tx or x) - x, (ty or y) - y)

    modelPickCursor = modelPickCursor + 1
    local models = profile.vehicleModels
    local vehModel = models[((modelPickCursor - 1) % #models) + 1]

    local veh = createVehicle(vehModel, x, y, z + SPAWN_Z_OFFSET, 0, 0, heading)
    if not isElement(veh) then
        return nil
    end
    if type(toggleVehicleRespawn) == "function" then
        toggleVehicleRespawn(veh, false)
    end
    if type(setVehicleSirensOn) == "function" then
        setVehicleSirensOn(veh, true)
    end

    if not safeReservePoliceSlot("vehicle", cluster.id, veh) then
        destroyElement(veh)
        return nil
    end

    local peds = {}
    local pedSlots = {}
    local apiMaxPass = (type(getVehicleMaxPassengers) == "function") and getVehicleMaxPassengers(veh) or nil
    local seatCap = GtasaPoliceData.getVehicleSeatCapacity(vehModel, apiMaxPass)
    local pedsToSpawn = math.min(profile.pedsPerVeh or 2, seatCap)

    for seat = 0, pedsToSpawn - 1 do
        local ped = createPed(profile.pedSkin, x, y, z + SPAWN_Z_OFFSET, heading)
        if isElement(ped) then
            if safeReservePoliceSlot("ped", cluster.id, ped) then
                local warped = warpPedIntoVehicle(ped, veh, seat)
                if warped then
                    pedSlots[ped] = true
                    peds[#peds + 1] = ped
                    local weapons = profile.weapons or {}
                    for wIdx = 1, #weapons do
                        local isPrimary = (wIdx == #weapons)
                        giveWeapon(ped, weapons[wIdx], 999, isPrimary)
                    end
                else
                    safeReleasePoliceSlot("ped", ped)
                    destroyElement(ped)
                    break
                end
            else
                destroyElement(ped)
                break
            end
        end
    end

    if #peds == 0 then
        safeReleasePoliceSlot("vehicle", veh)
        destroyElement(veh)
        return nil
    end

    local waypoints = {}
    if profile.intercept and type(tx) == "number" and type(ty) == "number" then
        waypoints = computeInterceptWaypoints(spawnNode.id, tx, ty, tonumber(tz) or 0)
    end

    local resolvedEligible = copyElementList(eligibleTargets)
    if #resolvedEligible == 0 and isElement(targetPlayer) then
        resolvedEligible[1] = targetPlayer
    end

    nextUnitId = nextUnitId + 1
    local unit = {
        id = nextUnitId,
        vehicle = veh,
        peds = peds,
        pedSlotsReserved = pedSlots,
        slotVehReserved = true,
        clusterId = cluster.id,
        target = targetPlayer,
        eligibleTargets = resolvedEligible,
        stars = profile.stars,
        intercept = profile.intercept,
        mode = "chase",
        isPatrol = false,
        pedCanShoot = {},
        waypoints = waypoints,
        lastInterceptAt = getTickCount(),
        lkpX = nil,
        lkpY = nil,
        lkpZ = nil,
        despawning = false,
    }

    activeUnits[unit.id] = unit
    policeVehicles[veh] = unit
    for i = 1, #peds do
        policePeds[peds[i]] = unit
    end

    if not deferSync then
        sendUnitSyncState(unit, targetPlayer)
    end
    return unit
end

local function computePlayerSpeedKmh(player)
    local veh = getPedOccupiedVehicle(player)
    local target = isElement(veh) and veh or player
    local vx, vy, vz = getElementVelocity(target)
    return GtasaPoliceLogic.computeVehicleSpeedKmh(vx, vy, vz)
end

local function cleanupStolenPoliceVehicles(allPlayerPos)
    local snapshot = {}
    for veh, _ in pairs(stolenPoliceVehicles) do
        snapshot[#snapshot + 1] = veh
    end
    for i = 1, #snapshot do
        local veh = snapshot[i]
        if not isElement(veh) then
            stolenPoliceVehicles[veh] = nil
        elseif not hasPlayerOccupant(veh) then
            local vx, vy = getElementPosition(veh)
            if GtasaPoliceLogic.shouldDespawnUnit(vx, vy, allPlayerPos, GtasaPoliceData.DESPAWN_RADIUS) then
                stolenPoliceVehicles[veh] = nil
                destroyElement(veh)
            end
        end
    end
end

local function policeTick()
    local nowMs = getTickCount()
    local wantedPlayers, _ = collectLiveWantedPlayers(false)

    -- 1. Update Search Zone escape decay & evade HUD status for all live wanted players
    for i = 1, #wantedPlayers do
        local p = wantedPlayers[i]
        if isElement(p) and GtasaPoliceLogic.getWantedLevel(policeState, p) >= 1 then
            if getElementInterior(p) ~= 0 or getElementDimension(p) ~= 0 then
                -- Interior coordinates belong to a different space. Keep the exterior LKP and pause
                -- elapsed evasion time until the player returns to the exterior.
                GtasaPoliceLogic.pauseEscapeDecay(policeState, p, nowMs)
            else
                local lkpX = GtasaPoliceLogic.getLastKnownPosition(policeState, p)
                if lkpX == nil then
                    -- Wanted first acquired indoors has no valid street LKP until the player exits.
                    initPlayerLkp(p, nowMs)
                end

                local freshLOS = hasFreshLOS(p, nowMs)
                local px, py = getElementPosition(p)
                local nearestCopDist = computeNearestLiveCopDist(p)
                local curVeh = getPedOccupiedVehicle(p)
                local decayed, newStars, status = GtasaPoliceLogic.updateEscapeDecay(
                    policeState,
                    p,
                    freshLOS,
                    nowMs,
                    px,
                    py,
                    nearestCopDist,
                    curVeh
                )
                if decayed then
                    setPlayerWantedLevel(p, newStars)
                    if newStars == 0 then
                        losReports[p] = nil
                        sendEvadeStatus(p, {
                            stars = 0,
                            phase = "clear",
                            remainingDist = 0,
                            remainingSec = 0,
                            searchRadius = 0,
                            vehicleSwapped = false,
                        }, true)
                        outputChatBox("[Policia] Voce despistou a policia!", p, 100, 220, 120)
                    else
                        sendEvadeStatus(p, status, false)
                    end
                else
                    sendEvadeStatus(p, status, false)
                end
            end
        end
    end

    -- 2. Re-collect exterior player positions (for despawn/patrols) and exterior wanted players
    local allPlayerPos = collectAllPlayerPositions(nil)
    local extWantedPlayers, extWantedPosList = collectLiveWantedPlayers(true)

    -- Despawn empty stolen police cruisers >DESPAWN_RADIUS from all players (B5)
    cleanupStolenPoliceVehicles(allPlayerPos)

    -- Compute spatial clusters for exterior wanted players
    local clusters = computeWantedClusters(extWantedPlayers, extWantedPosList)
    local activeClusterIds = {}
    for cIdx = 1, #clusters do
        activeClusterIds[clusters[cIdx].id] = true
    end
    for cid, _ in pairs(clusterReinforceState) do
        if not activeClusterIds[cid] then
            clusterReinforceState[cid] = nil
        end
    end

    -- 3. Update active police units: patrol/chase/idle lifecycle, LKP convergence, dismount/reboard, waypoints
    local unitSnapshot = {}
    for _, unit in pairs(activeUnits) do
        unitSnapshot[#unitSnapshot + 1] = unit
    end
    local dirtyUnits = {}

    for i = 1, #unitSnapshot do
        local unit = unitSnapshot[i]
        if activeUnits[unit.id] then
            local alivePeds = {}
            for pIdx = 1, #unit.peds do
                local ped = unit.peds[pIdx]
                if isElement(ped) and not isPedDead(ped) then
                    alivePeds[#alivePeds + 1] = ped
                else
                    policePeds[ped] = nil
                end
            end
            unit.peds = alivePeds

            if unit.isPatrol == true and unit.mode == "patrol" and not isElement(unit.vehicle) then
                despawnUnit(unit)
            elseif #unit.peds == 0 and not (unit.isPatrol == true
                and unit.mode == "patrol" and isElement(unit.vehicle)) then
                despawnUnit(unit)
            else
                local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
                local ux, uy, uz = getElementPosition(anchor)
                local maxDespawnR = (unit.mode == "patrol")
                    and GtasaPoliceData.PATROL_DESPAWN_RADIUS
                    or GtasaPoliceData.DESPAWN_RADIUS
                if GtasaPoliceLogic.shouldDespawnUnit(ux, uy, allPlayerPos, maxDespawnR) then
                    despawnUnit(unit)
                elseif #extWantedPosList == 0 then
                    if unit.isPatrol then
                        setUnitPatrol(unit, allPlayerPos, nowMs)
                        if isElement(unit.vehicle)
                            and (nowMs - (unit.lastPatrolWpAt or 0)) >= 2000 then
                            local wps = unit.waypoints
                            local needMore = (type(wps) ~= "table" or #wps == 0)
                            if not needMore then
                                local lastWp = wps[#wps]
                                if GtasaPoliceData.dist2D(ux, uy, lastWp.x, lastWp.y) < 30.0 then
                                    needMore = true
                                end
                            end
                            if needMore and refreshPatrolUnitWaypoints(unit, nowMs) then
                                local fb = (#allPlayerPos > 0) and allPlayerPos[1].player or nil
                                sendUnitSyncState(unit, fb)
                            end
                        end
                    elseif GtasaPoliceLogic.shouldDespawnUnit(
                        ux,
                        uy,
                        allPlayerPos,
                        GtasaPoliceData.CLEAR_DESPAWN_DIST
                    ) then
                        despawnUnit(unit)
                    else
                        setUnitIdle(unit, allPlayerPos)
                    end
                else
                    local nearestCluster = findNearestCluster(ux, uy, clusters)
                    if nearestCluster and unit.clusterId ~= nearestCluster.id then
                        rebindUnitCluster(unit, nearestCluster.id)
                    end

                    local needSync = false
                    local targetInvalid = (unit.mode == "idle")
                        or (unit.mode == "patrol")
                        or (not isElement(unit.target))
                        or isPedDead(unit.target)
                        or (getElementInterior(unit.target) ~= 0)
                        or (GtasaPoliceLogic.getWantedLevel(policeState, unit.target) < 1)

                    if not targetInvalid and isElement(unit.target) then
                        local tx, ty = getElementPosition(unit.target)
                        if GtasaPoliceData.dist2D(ux, uy, tx, ty) > GtasaPoliceData.DESPAWN_RADIUS then
                            targetInvalid = true
                        end
                    end

                    if targetInvalid then
                        local nearest = GtasaPoliceLogic.findNearestWanted(ux, uy, extWantedPosList)
                        local maxR = GtasaPoliceData.DESPAWN_RADIUS
                        if nearest and GtasaPoliceData.dist2D(ux, uy, nearest.x, nearest.y) <= maxR then
                            unit.mode = "chase"
                            unit.target = nearest.player
                            unit.stars = nearest.stars
                            unit.intercept = (nearest.stars >= 3)
                            unit.eligibleTargets = collectClusterEligibleTargets(nearestCluster, unit.target)
                            setUnitSirens(unit, true)
                            if not hasFreshLOS(unit.target, nowMs) then
                                local lx, ly, lz = GtasaPoliceLogic.getLastKnownPosition(policeState, unit.target)
                                unit.lkpX, unit.lkpY, unit.lkpZ = lx, ly, lz
                            else
                                unit.lkpX, unit.lkpY, unit.lkpZ = nil, nil, nil
                            end
                            needSync = true
                        else
                            if unit.isPatrol then
                                setUnitPatrol(unit, allPlayerPos, nowMs)
                            elseif GtasaPoliceLogic.shouldDespawnUnit(
                                ux,
                                uy,
                                allPlayerPos,
                                GtasaPoliceData.CLEAR_DESPAWN_DIST
                            ) then
                                despawnUnit(unit)
                            else
                                setUnitIdle(unit, allPlayerPos)
                            end
                            needSync = false
                        end
                    elseif activeUnits[unit.id] then
                        local newEligible = collectClusterEligibleTargets(nearestCluster, unit.target)
                        if not sameElementList(unit.eligibleTargets, newEligible) then
                            unit.eligibleTargets = newEligible
                            needSync = true
                        end
                        local curTargetStars = GtasaPoliceLogic.getWantedLevel(policeState, unit.target)
                        if curTargetStars ~= unit.stars then
                            unit.stars = curTargetStars
                            unit.intercept = (curTargetStars >= 3)
                            needSync = true
                        end

                        -- Update LKP convergence when target is out of LOS
                        local targetHasLOS = hasFreshLOS(unit.target, nowMs)
                        local nextLkpX, nextLkpY, nextLkpZ = nil, nil, nil
                        if not targetHasLOS then
                            nextLkpX, nextLkpY, nextLkpZ = GtasaPoliceLogic.getLastKnownPosition(
                                policeState,
                                unit.target
                            )
                        end
                        if unit.lkpX ~= nextLkpX or unit.lkpY ~= nextLkpY or unit.lkpZ ~= nextLkpZ then
                            unit.lkpX = nextLkpX
                            unit.lkpY = nextLkpY
                            unit.lkpZ = nextLkpZ
                            needSync = true
                        end

                        -- Server-side Dismount & Reboard evaluation
                        local veh = unit.vehicle
                        if isElement(veh) and policeVehicles[veh] == unit and isElement(unit.target) then
                            local hasOccupiedCop = false
                            local hasFootCop = false
                            for pIdx = 1, #unit.peds do
                                local ped = unit.peds[pIdx]
                                if getPedOccupiedVehicle(ped) == veh then
                                    hasOccupiedCop = true
                                else
                                    hasFootCop = true
                                end
                            end

                            if hasOccupiedCop then
                                local vx, vy = getElementPosition(veh)
                                local rx, ry = getElementRotation(veh)
                                local cvx, cvy, cvz = getElementVelocity(veh)
                                local copSpd = GtasaPoliceLogic.computeVehicleSpeedKmh(cvx, cvy, cvz)
                                local tx, ty = getElementPosition(unit.target)
                                local distToTarget = GtasaPoliceData.dist2D(vx, vy, tx, ty)
                                local targetInVeh = isElement(getPedOccupiedVehicle(unit.target))
                                local targetSpd = computePlayerSpeedKmh(unit.target)
                                local flipped = GtasaPoliceData.isVehicleFlipped(rx, ry)
                                local vehModel = (type(getElementModel) == "function" and getElementModel(veh)) or 596

                                if GtasaPoliceLogic.shouldUnitDismount(
                                    vehModel,
                                    distToTarget,
                                    copSpd,
                                    targetInVeh,
                                    targetSpd,
                                    flipped
                                ) then
                                    if dismountUnitPeds(unit, nowMs) then
                                        needSync = true
                                    end
                                end
                            elseif hasFootCop and unit.dismountedAt then
                                if reboardUnitPeds(unit, nowMs) then
                                    needSync = true
                                end
                            end
                        end

                        local wantRoute = unit.intercept or (not targetHasLOS and unit.lkpX ~= nil)
                        if wantRoute
                            and isElement(unit.vehicle)
                            and isResourceAvailable("gtasa_nav")
                            and (nowMs - (unit.lastInterceptAt or 0)) >= GtasaPoliceData.INTERCEPT_REFRESH_MS then
                            unit.lastInterceptAt = nowMs
                            local startNode = exports.gtasa_nav:findNearestNode("vehicle", ux, uy, uz, 150)
                            if startNode and isElement(unit.target) then
                                local gx, gy, gz
                                if not targetHasLOS and unit.lkpX ~= nil and unit.lkpY ~= nil then
                                    gx, gy, gz = unit.lkpX, unit.lkpY, unit.lkpZ or 0
                                else
                                    gx, gy, gz = getElementPosition(unit.target)
                                end
                                unit.waypoints = computeInterceptWaypoints(startNode.id, gx, gy, gz)
                                needSync = true
                            end
                        end
                    end

                    if needSync and activeUnits[unit.id] then
                        dirtyUnits[unit] = true
                    end
                end
            end
        end
    end

    local allVehPos = nil

    -- 4. Spawn reinforcement police units per cluster of exterior wanted players
    if #extWantedPlayers > 0 and isResourceAvailable("gtasa_nav") and #clusters > 0 then
        allVehPos = collectAllVehiclePositions()

        for cIdx = 1, #clusters do
            local cluster = clusters[cIdx]
            local maxStars = 0
            local clusterTargets = collectClusterEligibleTargets(cluster, nil)
            local allTargetsPaused = (#clusterTargets > 0)
            for mIdx = 1, #clusterTargets do
                local p = clusterTargets[mIdx]
                local s = GtasaPoliceLogic.getWantedLevel(policeState, p)
                if s > maxStars then
                    maxStars = s
                end
                if not GtasaPoliceLogic.shouldPauseReinforcements(policeState, p, nowMs) then
                    allTargetsPaused = false
                end
            end

            if maxStars >= 1 and #clusterTargets > 0 and not allTargetsPaused then
                local region = getRegionAtPos(cluster.cx, cluster.cy, cluster.cz or 0)
                local profile = GtasaPoliceLogic.getEscalationProfile(maxStars, region, config.enable_army_rhino)
                if profile then
                    local activeInCluster = countUnitsInCluster(cluster)
                    local needed = profile.maxVehicles - activeInCluster
                    local rState = clusterReinforceState[cluster.id]
                    local canReinforce = (rState == nil)
                        or (maxStars > (rState.maxStars or 0))
                        or ((nowMs - (rState.lastSpawnMs or 0)) >= GtasaPoliceData.REINFORCEMENT_COOLDOWN_MS)

                    if needed > 0 and canReinforce then
                        local minSpawnR = GtasaPoliceData.SPAWN_MIN_RADIUS
                        local candidates = exports.gtasa_nav:getNodesInRing(
                            "vehicle",
                            cluster.cx,
                            cluster.cy,
                            cluster.cz or 0,
                            minSpawnR,
                            GtasaPoliceData.SPAWN_MAX_RADIUS,
                            math.max(needed * 4, 24)
                        )
                        if type(candidates) ~= "table" or #candidates == 0 then
                            minSpawnR = GtasaPoliceData.PATROL_SPAWN_MIN_RADIUS
                            candidates = exports.gtasa_nav:getNodesInRing(
                                "vehicle",
                                cluster.cx,
                                cluster.cy,
                                cluster.cz or 0,
                                minSpawnR,
                                GtasaPoliceData.SPAWN_MAX_RADIUS,
                                math.max(needed * 4, 24)
                            )
                        end
                        local spawnedCount = 0
                        if type(candidates) == "table" and #candidates > 0 then
                            for _ = 1, needed do
                                spawnPickCursor = spawnPickCursor + 1
                                local node = GtasaPoliceLogic.pickSpawnNode(
                                    candidates,
                                    allVehPos,
                                    allPlayerPos,
                                    minSpawnR,
                                    GtasaPoliceData.MIN_SPAWN_SEPARATION,
                                    spawnPickCursor
                                )
                                if not node then
                                    break
                                end
                                local chosenTarget = pickBalancedTargetForCluster(cluster, clusterTargets)
                                local spawned = spawnPoliceUnit(
                                    cluster,
                                    node,
                                    profile,
                                    chosenTarget,
                                    clusterTargets,
                                    true
                                )
                                if not spawned then
                                    break
                                end
                                spawnedCount = spawnedCount + 1
                                dirtyUnits[spawned] = true
                                allVehPos[#allVehPos + 1] = { x = node.x, y = node.y }
                            end
                        end
                        if spawnedCount > 0 then
                            clusterReinforceState[cluster.id] = {
                                lastSpawnMs = nowMs,
                                maxStars = maxStars,
                            }
                        end
                    elseif needed <= 0 and (rState == nil or maxStars > (rState.maxStars or 0)) then
                        clusterReinforceState[cluster.id] = {
                            lastSpawnMs = nowMs,
                            maxStars = maxStars,
                        }
                    end
                end
            end
        end
    end

    -- 4b. Keep a larger pool of organic 0* patrols in each active exterior region.
    if #allPlayerPos > 0 and isResourceAvailable("gtasa_nav") then
        local extPlayers = {}
        for i = 1, #allPlayerPos do
            local p = allPlayerPos[i].player
            if isElement(p) and not isPedDead(p) then
                extPlayers[#extPlayers + 1] = p
            end
        end
        if #extPlayers > 0 then
            local allClusters = computeWantedClusters(extPlayers, allPlayerPos)
            for cIdx = 1, #allClusters do
                local cluster = allClusters[cIdx]
                local hasWanted = false
                local fallbackPlayer = nil
                local members = type(cluster.players) == "table" and cluster.players or {}
                for mIdx = 1, #members do
                    local mp = members[mIdx].player or members[mIdx].id
                    if isElement(mp) then
                        fallbackPlayer = fallbackPlayer or mp
                        if GtasaPoliceLogic.getWantedLevel(policeState, mp) >= 1 then
                            hasWanted = true
                            break
                        end
                    end
                end
                if not hasWanted then
                    local region = getRegionAtPos(cluster.cx, cluster.cy, cluster.cz or 0)
                    local patrolCount = countPatrolUnitsInRegion(region)
                    local neededPatrols = GtasaPoliceData.PATROL_MAX_PER_REGION - patrolCount
                    if neededPatrols > 0 then
                        allVehPos = allVehPos or collectAllVehiclePositions()
                        local candidates = exports.gtasa_nav:getNodesInRing(
                            "vehicle",
                            cluster.cx,
                            cluster.cy,
                            cluster.cz or 0,
                            GtasaPoliceData.PATROL_SPAWN_MIN_RADIUS,
                            GtasaPoliceData.PATROL_SPAWN_MAX_RADIUS,
                            math.max(neededPatrols * 4, 16)
                        )
                        if type(candidates) == "table" and #candidates > 0 then
                            for _ = 1, neededPatrols do
                                spawnPickCursor = spawnPickCursor + 1
                                local node = GtasaPoliceLogic.pickSpawnNode(
                                    candidates,
                                    allVehPos,
                                    allPlayerPos,
                                    GtasaPoliceData.PATROL_SPAWN_MIN_RADIUS,
                                    GtasaPoliceData.MIN_SPAWN_SEPARATION,
                                    spawnPickCursor
                                )
                                if not node then
                                    break
                                end
                                local spawned = spawnPatrolUnit(cluster, node, region, fallbackPlayer, nowMs)
                                if not spawned then
                                    break
                                end
                                allVehPos[#allVehPos + 1] = { x = node.x, y = node.y }
                            end
                        end
                    end
                end
            end
        end
    end

    -- 5. Compute global server-side shooter budget per target and sync state changes
    updateGlobalShooterBudgets(dirtyUnits)
end

-- ============================================================================
-- Exported Server Functions (7 total)
-- ============================================================================

function getWantedLevel(player)
    if not isElement(player) or getElementType(player) ~= "player" then
        return 0
    end
    return GtasaPoliceLogic.getWantedLevel(policeState, player)
end

function setWantedLevel(player, stars, _reason)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false, 0
    end
    local nowMs = getTickCount()
    local ok, curStars, changed = GtasaPoliceLogic.setWantedLevel(policeState, player, stars, nowMs)
    if not ok then
        return false, curStars
    end
    setPlayerWantedLevel(player, curStars)
    if curStars == 0 then
        losReports[player] = nil
        sendEvadeStatus(player, {
            stars = 0,
            phase = "clear",
            remainingDist = 0,
            remainingSec = 0,
            searchRadius = 0,
            vehicleSwapped = false,
        }, changed == true)
        cleanupOrphanUnits(player, false)
    else
        initPlayerLkp(player, nowMs)
        sendEvadeStatus(player, {
            stars = curStars,
            phase = "chase",
            remainingDist = 0,
            remainingSec = math.ceil(GtasaPoliceData.getEvadeTimeMs(curStars, false) / 1000),
            searchRadius = GtasaPoliceData.getSearchRadius(curStars),
            vehicleSwapped = false,
        }, false)
    end
    return true, curStars
end

function addCrime(player, crimeType, _metadata)
    if not isElement(player) or getElementType(player) ~= "player" then
        return 0, false
    end
    local nowMs = getTickCount()
    local newStars, changed, err = GtasaPoliceLogic.addCrime(policeState, player, crimeType, nowMs)
    if err == "unknown_crime" or err == "cooldown" then
        return newStars, false
    end

    setPlayerWantedLevel(player, newStars)

    -- Accomplice propagation for vehicle occupants on crime
    if newStars > 0 then
        initPlayerLkp(player, nowMs)
        sendEvadeStatus(player, {
            stars = newStars,
            phase = "chase",
            remainingDist = 0,
            remainingSec = math.ceil(GtasaPoliceData.getEvadeTimeMs(newStars, false) / 1000),
            searchRadius = GtasaPoliceData.getSearchRadius(newStars),
            vehicleSwapped = false,
        }, false)
        local veh = getPedOccupiedVehicle(player)
        if isElement(veh) then
            local occupants = collectVehiclePlayerOccupants(veh)
            local affected = GtasaPoliceLogic.propagateCrimeToVehicleOccupants(
                policeState,
                player,
                occupants,
                nowMs
            )
            for i = 1, #affected do
                local item = affected[i]
                if isElement(item.playerId) then
                    initPlayerLkp(item.playerId, nowMs)
                    setPlayerWantedLevel(item.playerId, item.newStars)
                    addVehicleAccompliceToUnits(veh, item.playerId)
                    sendEvadeStatus(item.playerId, {
                        stars = item.newStars,
                        phase = "chase",
                        remainingDist = 0,
                        remainingSec = math.ceil(GtasaPoliceData.getEvadeTimeMs(item.newStars, false) / 1000),
                        searchRadius = GtasaPoliceData.getSearchRadius(item.newStars),
                        vehicleSwapped = false,
                    }, false)
                    outputChatBox(
                        "[Policia] Voce agora e cumplice (" .. tostring(item.newStars) .. " estrelas)!",
                        item.playerId,
                        240,
                        120,
                        80
                    )
                end
            end
        end
    end

    return newStars, changed
end

function clearWantedLevel(player, _reason)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false
    end
    local hadStars = GtasaPoliceLogic.clearPlayer(policeState, player)
    losReports[player] = nil
    setPlayerWantedLevel(player, 0)
    sendEvadeStatus(player, {
        stars = 0,
        phase = "clear",
        remainingDist = 0,
        remainingSec = 0,
        searchRadius = 0,
        vehicleSwapped = false,
    }, hadStars == true)
    cleanupOrphanUnits(player, false)
    return hadStars
end

function isPolicePed(ped)
    return ped ~= nil and policePeds[ped] ~= nil and isElement(ped)
end

function isPoliceVehicle(vehicle)
    return vehicle ~= nil and policeVehicles[vehicle] ~= nil and isElement(vehicle)
end

function getActivePoliceCount()
    local unitCount = 0
    local pedCount = 0
    local vehCount = 0
    for _, unit in pairs(activeUnits) do
        if not unit.despawning then
            unitCount = unitCount + 1
            if isElement(unit.vehicle) then
                vehCount = vehCount + 1
            end
            for i = 1, #unit.peds do
                if isElement(unit.peds[i]) and not isPedDead(unit.peds[i]) then
                    pedCount = pedCount + 1
                end
            end
        end
    end
    return unitCount, pedCount, vehCount
end

-- ============================================================================
-- Cross-Resource, Native MTA & Remote Event Handlers
-- ============================================================================

local function handleStoreRobberyStarted(player, storeId, storeType, x, y, z)
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    local crimeType = (storeType == "ammu_nation") and "rob_ammu_nation" or "rob_restaurant"
    addCrime(player, crimeType, {
        storeId = storeId,
        storeType = storeType,
        x = x,
        y = y,
        z = z,
    })
end

local function handlePayNSprayUsed(_vehicle, driver, occupants)
    local seen = {}
    if type(occupants) == "table" then
        for _, occ in pairs(occupants) do
            if isElement(occ) and getElementType(occ) == "player" and not seen[occ] then
                seen[occ] = true
                clearWantedLevel(occ, "pay_n_spray")
            end
        end
    end
    if isElement(driver) and getElementType(driver) == "player" and not seen[driver] then
        seen[driver] = true
        clearWantedLevel(driver, "pay_n_spray")
    end
end

local function handlePlayerWastedHandled(player)
    local target = isElement(player) and player or source
    if isElement(target) and getElementType(target) == "player" then
        clearWantedLevel(target, "wasted")
    end
end

local function handleConfigChanged(key, newValue)
    if key == "enable_army_rhino" then
        config.enable_army_rhino = (newValue == true)
    end
end

local function handleVehicleStartEnter(enteringPlayer)
    local veh = source
    local unit = policeVehicles[veh]
    if unit and isElement(enteringPlayer) and getElementType(enteringPlayer) == "player" then
        unit.enterLockUntil = getTickCount() + ENTER_LOCK_DURATION_MS
    end
end

local function handlePlayerVehicleEnter(vehicle, seat, jacked)
    local player = source
    if not isElement(player) or getElementType(player) ~= "player" or not isElement(vehicle) then
        return
    end

    local nowMs = getTickCount()

    -- B5 + I2: On seat 0 theft, immediately dismount any remaining police peds inside and unlink vehicle
    local polUnit = policeVehicles[vehicle]
    if seat == 0 and polUnit then
        dismountPedsFromVehicle(polUnit, vehicle, nowMs, player)
        policeVehicles[vehicle] = nil
        vehicleLastAttacker[vehicle] = nil
        polUnit.vehicle = nil
        if polUnit.slotVehReserved then
            polUnit.slotVehReserved = false
            safeReleasePoliceSlot("vehicle", vehicle)
        end
        stolenPoliceVehicles[vehicle] = true
        if not polUnit.despawning then
            if #polUnit.peds == 0 then
                despawnUnit(polUnit)
            else
                sendUnitSyncState(polUnit, isElement(polUnit.target) and polUnit.target or player)
            end
        end
    end

    local occupants = collectVehiclePlayerOccupants(vehicle)
    local elevated, newStars = GtasaPoliceLogic.applyVehicleAccompliceOnEnter(
        policeState,
        player,
        occupants,
        nowMs
    )
    if elevated then
        initPlayerLkp(player, nowMs)
        setPlayerWantedLevel(player, newStars)
        addVehicleAccompliceToUnits(vehicle, player)
        sendEvadeStatus(player, {
            stars = newStars,
            phase = "chase",
            remainingDist = 0,
            remainingSec = math.ceil(GtasaPoliceData.getEvadeTimeMs(newStars, false) / 1000),
            searchRadius = GtasaPoliceData.getSearchRadius(newStars),
            vehicleSwapped = false,
        }, false)
        outputChatBox(
            "[Policia] Voce agora e cumplice de um procurado (" .. tostring(newStars) .. " estrelas)!",
            player,
            240,
            120,
            80
        )
    end

    if seat == 0 and isElement(jacked) and getElementType(jacked) == "ped" then
        addCrime(player, "carjacking")
    end
end

local function resolveEffectivePlayer(attacker)
    if not isElement(attacker) then
        return nil
    end
    local aType = getElementType(attacker)
    if aType == "player" then
        return attacker
    end
    if aType == "vehicle" then
        local driver = getVehicleOccupant(attacker, 0)
        if isElement(driver) and getElementType(driver) == "player" then
            return driver
        end
    end
    return nil
end

local function handlePedDamage(attacker)
    local ped = source
    if not isElement(ped) or isPedDead(ped) then
        return
    end
    local player = resolveEffectivePlayer(attacker)
    if not player then
        return
    end
    local unit = policePeds[ped]
    local occVeh = getPedOccupiedVehicle(ped)
    local isCopVeh = isElement(occVeh) and policeVehicles[occVeh] ~= nil
    if unit or isCopVeh then
        if isCopVeh then
            vehicleLastAttacker[occVeh] = {
                player = player,
                atMs = getTickCount(),
            }
        end
        addCrime(player, "police_assault")
        return
    end
    if isResourceAvailable("gtasa_peds")
        and exports.gtasa_peds:isCivilianPed(ped)
        and GtasaPoliceLogic.getWantedLevel(policeState, player) == 0 then
        addCrime(player, "ped_assault")
    end
end

local function handleReportPedAssault(ped, _weapon)
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return
    end
    if not isElement(ped) or getElementType(ped) ~= "ped" or isPedDead(ped) then
        return
    end
    local unit = policePeds[ped]
    if not unit or unit.despawning then
        return
    end
    if getElementInterior(player) ~= getElementInterior(ped)
        or getElementDimension(player) ~= getElementDimension(ped) then
        return
    end

    local px, py, pz = getElementPosition(player)
    local cx, cy, cz = getElementPosition(ped)
    if GtasaPoliceData.dist3D(px, py, pz, cx, cy, cz) > GtasaPoliceData.MAX_LOS_DISTANCE then
        return
    end

    local nowMs = getTickCount()
    local byPed = pedAssaultThrottle[player]
    if not byPed then
        byPed = {}
        pedAssaultThrottle[player] = byPed
    end
    local prevTs = byPed[ped]
    if prevTs ~= nil and (nowMs - prevTs) < PED_ASSAULT_THROTTLE_MS then
        return
    end
    byPed[ped] = nowMs

    local occVeh = getPedOccupiedVehicle(ped)
    if isElement(occVeh) and policeVehicles[occVeh] then
        vehicleLastAttacker[occVeh] = {
            player = player,
            atMs = nowMs,
        }
    end
    addCrime(player, "police_assault")
end

local function handlePedWasted(_totalAmmo, killer)
    local ped = source
    local player = resolveEffectivePlayer(killer)
    local unit = policePeds[ped]

    if unit then
        local occVeh = getPedOccupiedVehicle(ped)
        if player and isElement(occVeh) and policeVehicles[occVeh] then
            vehicleLastAttacker[occVeh] = {
                player = player,
                atMs = getTickCount(),
            }
        end
        policePeds[ped] = nil
        clearCopFromLosMaps(ped)
        if unit.pedSlotsReserved and unit.pedSlotsReserved[ped] then
            unit.pedSlotsReserved[ped] = nil
            safeReleasePoliceSlot("ped", ped)
        end
        for i = #unit.peds, 1, -1 do
            if unit.peds[i] == ped then
                table.remove(unit.peds, i)
                break
            end
        end

        if isElement(ped) then
            local syncer = getElementSyncer(ped)
            if isElement(syncer) and getElementType(syncer) == "player" then
                triggerClientEvent(syncer, "gtasa:policeSyncState", resourceRoot, {
                    ped = ped,
                    mode = "dead",
                })
            end
            local timer
            timer = setTimer(function()
                corpseTimers[timer] = nil
                if isElement(ped) then
                    destroyElement(ped)
                end
            end, GtasaPoliceData.CORPSE_CLEANUP_MS, 1)
            if timer then
                corpseTimers[timer] = true
            end
        end

        if #unit.peds == 0 and not isElement(unit.vehicle) then
            despawnUnit(unit)
        end

        if player then
            addCrime(player, "kill_police")
        end
    else
        if player then
            local hostileTarget = (type(getElementData) == "function")
                and getElementData(ped, "gtasa:hostileTarget")
                or nil
            if hostileTarget == killer or hostileTarget == player then
                return
            end
            addCrime(player, "kill_civilian")
        end
    end
end

local function resolveVehicleExplosionOffender(veh, nowMs)
    local rec = vehicleLastAttacker[veh]
    if rec and (nowMs - (rec.atMs or 0)) <= GtasaPoliceData.VEHICLE_ATTACK_WINDOW_MS then
        if isElement(rec.player) and getElementType(rec.player) == "player" and not isPedDead(rec.player) then
            return rec.player
        end
        return nil
    end

    if not isElement(veh) then
        return nil
    end
    local vx, vy, vz = getElementPosition(veh)
    local vInt = getElementInterior(veh)
    local vDim = getElementDimension(veh)
    local bestPlayer = nil
    local bestDist = GtasaPoliceData.VEHICLE_ATTACK_SHOT_RADIUS + 1

    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and not isPedDead(p) then
            local shotTs = lastPlayerShotAt[p]
            if shotTs ~= nil and (nowMs - shotTs) <= GtasaPoliceData.VEHICLE_ATTACK_WINDOW_MS then
                if getElementInterior(p) == vInt and getElementDimension(p) == vDim then
                    local px, py, pz = getElementPosition(p)
                    local d = GtasaPoliceData.dist3D(vx, vy, vz, px, py, pz)
                    if d <= GtasaPoliceData.VEHICLE_ATTACK_SHOT_RADIUS and d < bestDist then
                        bestDist = d
                        bestPlayer = p
                    end
                end
            end
        end
    end
    return bestPlayer
end

local function handleVehicleExplode()
    local veh = source
    local unit = policeVehicles[veh]
    if not unit then
        if stolenPoliceVehicles[veh] then
            stolenPoliceVehicles[veh] = nil
            scheduleWreckCleanup(veh)
        end
        return
    end

    local nowMs = getTickCount()
    local offender = resolveVehicleExplosionOffender(veh, nowMs)

    policeVehicles[veh] = nil
    vehicleLastAttacker[veh] = nil
    unit.vehicle = nil
    if unit.slotVehReserved then
        unit.slotVehReserved = false
        safeReleasePoliceSlot("vehicle", veh)
    end

    scheduleWreckCleanup(veh)

    if offender then
        addCrime(offender, "destroy_police_vehicle")
    end

    if unit.isPatrol == true and unit.mode == "patrol" then
        -- A 0-star patrol has no pursuit role once its cruiser is gone.
        despawnUnit(unit)
    elseif #unit.peds == 0 then
        despawnUnit(unit)
    end
end

local function handlePlayerQuit()
    local player = source
    if not isElement(player) then
        return
    end
    GtasaPoliceLogic.clearPlayer(policeState, player)
    losReports[player] = nil
    losThrottle[player] = nil
    clearTargetFromLosThrottle(player)
    shotThrottle[player] = nil
    vehicleDamageThrottle[player] = nil
    pedAssaultThrottle[player] = nil
    lastPlayerShotAt[player] = nil
    playerEvadeStatusCache[player] = nil
    cleanupOrphanUnits(player, true)
end

local function handleElementStartSync(newSyncer)
    local elem = source
    local pedUnit = policePeds[elem]
    if pedUnit and isElement(elem) and not isPedDead(elem) then
        local syncer = isElement(newSyncer) and newSyncer or getElementSyncer(elem)
        if isElement(syncer) and getElementType(syncer) == "player" then
            triggerClientEvent(syncer, "gtasa:policeSyncState", resourceRoot, buildPedSyncPayload(pedUnit, elem))
        end
        return
    end

    local vehUnit = policeVehicles[elem]
    if vehUnit and not vehUnit.despawning and type(vehUnit.peds) == "table" then
        local syncer = isElement(newSyncer) and newSyncer or getElementSyncer(elem)
        if isElement(syncer) and getElementType(syncer) == "player" then
            for i = 1, #vehUnit.peds do
                local ped = vehUnit.peds[i]
                if isElement(ped) and not isPedDead(ped) then
                    triggerClientEvent(syncer, "gtasa:policeSyncState", resourceRoot, buildPedSyncPayload(vehUnit, ped))
                end
            end
        end
    end
end

local function handleElementStopSync(oldSyncer)
    if not isElement(oldSyncer) or getElementType(oldSyncer) ~= "player" then
        return
    end
    local elem = source
    local pedUnit = policePeds[elem]
    if pedUnit and isElement(elem) then
        local occVeh = getPedOccupiedVehicle(elem)
        if isElement(occVeh) and policeVehicles[occVeh] == pedUnit and getElementSyncer(occVeh) == oldSyncer then
            return
        end
        triggerClientEvent(oldSyncer, "gtasa:policeSyncState", resourceRoot, {
            ped = elem,
            mode = "release",
        })
        return
    end

    local vehUnit = policeVehicles[elem]
    if vehUnit and type(vehUnit.peds) == "table" then
        for i = 1, #vehUnit.peds do
            local ped = vehUnit.peds[i]
            if isElement(ped) and getElementSyncer(ped) ~= oldSyncer then
                triggerClientEvent(oldSyncer, "gtasa:policeSyncState", resourceRoot, {
                    ped = ped,
                    mode = "release",
                })
            end
        end
    end
end

local function handleElementDestroy()
    local elem = source
    stolenPoliceVehicles[elem] = nil
    vehicleLastAttacker[elem] = nil
    vehicleDamageThrottle[elem] = nil
    for _, byVeh in pairs(vehicleDamageThrottle) do
        byVeh[elem] = nil
    end
    for _, byPed in pairs(pedAssaultThrottle) do
        byPed[elem] = nil
    end

    local wreckTimer = wreckTimers[elem]
    if wreckTimer then
        wreckTimers[elem] = nil
        if isTimer(wreckTimer) then
            killTimer(wreckTimer)
        end
    end

    local vehUnit = policeVehicles[elem]
    if vehUnit and not vehUnit.despawning then
        policeVehicles[elem] = nil
        vehUnit.vehicle = nil
        if vehUnit.slotVehReserved then
            vehUnit.slotVehReserved = false
            safeReleasePoliceSlot("vehicle", elem)
        end
        if vehUnit.isPatrol == true and vehUnit.mode == "patrol" then
            despawnUnit(vehUnit)
        elseif #vehUnit.peds == 0 then
            despawnUnit(vehUnit)
        end
        return
    end

    local pedUnit = policePeds[elem]
    if pedUnit and not pedUnit.despawning then
        policePeds[elem] = nil
        clearCopFromLosMaps(elem)
        if pedUnit.pedSlotsReserved and pedUnit.pedSlotsReserved[elem] then
            pedUnit.pedSlotsReserved[elem] = nil
            safeReleasePoliceSlot("ped", elem)
        end
        for i = #pedUnit.peds, 1, -1 do
            if pedUnit.peds[i] == elem then
                table.remove(pedUnit.peds, i)
                break
            end
        end
        if #pedUnit.peds == 0 and not isElement(pedUnit.vehicle) then
            despawnUnit(pedUnit)
        end
    end
end

local function handlePoolEvictRequest(category, entityIds)
    if category ~= "police" or type(entityIds) ~= "table" then
        return
    end
    for i = 1, #entityIds do
        local elem = entityIds[i]
        local unit = policeVehicles[elem] or policePeds[elem]
        if unit then
            despawnUnit(unit)
        end
    end
end

local function handleReportLOS(copPed, targetPlayer, hasLOS)
    local sender = client
    if not isElement(sender) or getElementType(sender) ~= "player" then
        return
    end
    local unit = policePeds[copPed]
    if not isElement(copPed) or not unit or unit.despawning or isPedDead(copPed) then
        return
    end
    local occVeh = getPedOccupiedVehicle(copPed)
    local pedSyncer = getElementSyncer(copPed)
    local vehSyncer = (isElement(occVeh) and policeVehicles[occVeh] == unit) and getElementSyncer(occVeh) or nil
    if pedSyncer ~= sender and vehSyncer ~= sender then
        outputDebugString("[gtasa_police] reportLOS rejeitado: client ~= syncer do policial/viatura.", 2)
        return
    end
    if not isElement(targetPlayer) or getElementType(targetPlayer) ~= "player" or isPedDead(targetPlayer) then
        return
    end
    if GtasaPoliceLogic.getWantedLevel(policeState, targetPlayer) < 1 then
        return
    end
    if not isTargetEligibleForUnit(unit, targetPlayer) then
        outputDebugString("[gtasa_police] reportLOS rejeitado: alvo fora de eligibleTargets da unidade.", 2)
        return
    end

    local nowMs = getTickCount()
    local byCop = losThrottle[sender]
    if not byCop then
        byCop = {}
        losThrottle[sender] = byCop
    end
    local byTarget = byCop[copPed]
    if not byTarget then
        byTarget = {}
        byCop[copPed] = byTarget
    end
    local prevTs = byTarget[targetPlayer]
    if prevTs ~= nil and (nowMs - prevTs) < GtasaPoliceData.LOS_REPORT_THROTTLE_MS then
        return
    end
    byTarget[targetPlayer] = nowMs

    local visible = (hasLOS == true)
    if visible then
        local sameSpace = (getElementInterior(copPed) == getElementInterior(targetPlayer))
            and (getElementDimension(copPed) == getElementDimension(targetPlayer))
        if not sameSpace then
            visible = false
        else
            local cx, cy, cz = getElementPosition(copPed)
            local tx, ty, tz = getElementPosition(targetPlayer)
            if GtasaPoliceData.dist3D(cx, cy, cz, tx, ty, tz) > GtasaPoliceData.MAX_LOS_DISTANCE then
                visible = false
            end
        end
    end

    local targetLos = losReports[targetPlayer]
    if not targetLos then
        targetLos = {}
        losReports[targetPlayer] = targetLos
    end
    targetLos[copPed] = {
        hasLOS = visible,
        reportedAt = nowMs,
    }
    if visible
        and getElementInterior(targetPlayer) == 0
        and getElementDimension(targetPlayer) == 0
        and policeState.players[targetPlayer]
    then
        local tx, ty, tz = getElementPosition(targetPlayer)
        GtasaPoliceLogic.updateLastKnownPosition(
            policeState,
            targetPlayer,
            tx,
            ty,
            tonumber(tz) or 0,
            nowMs,
            getPedOccupiedVehicle(targetPlayer)
        )
    end
end

local function handleRequestPatrolWaypoints(copPed)
    local sender = client
    if not isElement(sender) or getElementType(sender) ~= "player" then
        return
    end
    local unit = policePeds[copPed]
    if not unit or unit.despawning or unit.mode ~= "patrol" or not isElement(unit.vehicle) then
        return
    end
    local pedSyncer = getElementSyncer(copPed)
    local vehSyncer = getElementSyncer(unit.vehicle)
    if pedSyncer ~= sender and vehSyncer ~= sender then
        return
    end
    local nowMs = getTickCount()
    if unit.lastPatrolWpAt and (nowMs - unit.lastPatrolWpAt) < 1000 then
        return
    end
    if refreshPatrolUnitWaypoints(unit, nowMs) then
        sendUnitSyncState(unit, sender)
    end
end

local function hasNearbyWitnessPed(player)
    local px, py, pz = getElementPosition(player)
    local pInt = getElementInterior(player)
    local pDim = getElementDimension(player)
    local peds = getElementsByType("ped")
    for i = 1, #peds do
        local ped = peds[i]
        if isElement(ped) and not isPedDead(ped) then
            if getElementInterior(ped) == pInt and getElementDimension(ped) == pDim then
                local nx, ny, nz = getElementPosition(ped)
                if GtasaPoliceData.dist3D(px, py, pz, nx, ny, nz) <= GtasaPoliceData.PUBLIC_SHOT_WITNESS_RADIUS then
                    return true
                end
            end
        end
    end
    return false
end

local function handleReportPublicShot(isExplosion)
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return
    end
    local nowMs = getTickCount()
    lastPlayerShotAt[player] = nowMs

    local prevTs = shotThrottle[player]
    if prevTs ~= nil and (nowMs - prevTs) < GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS then
        return
    end
    shotThrottle[player] = nowMs

    if isExplosion == true then
        if getElementInterior(player) == 0 or hasNearbyWitnessPed(player) then
            addCrime(player, "explosion")
        end
        return
    end

    if hasNearbyWitnessPed(player) then
        addCrime(player, "public_shooting")
    end
end

local function handleReportVehicleDamage(veh)
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return
    end
    if not isElement(veh) or getElementType(veh) ~= "vehicle" then
        return
    end
    if not policeVehicles[veh] and not stolenPoliceVehicles[veh] then
        return
    end
    if getElementInterior(player) ~= getElementInterior(veh)
        or getElementDimension(player) ~= getElementDimension(veh) then
        return
    end

    local px, py, pz = getElementPosition(player)
    local vx, vy, vz = getElementPosition(veh)
    if GtasaPoliceData.dist3D(px, py, pz, vx, vy, vz) > GtasaPoliceData.VEHICLE_ATTACK_SHOT_RADIUS then
        return
    end

    local nowMs = getTickCount()
    local byVeh = vehicleDamageThrottle[player]
    if not byVeh then
        byVeh = {}
        vehicleDamageThrottle[player] = byVeh
    end
    local prevTs = byVeh[veh]
    if prevTs ~= nil and (nowMs - prevTs) < VEHICLE_DAMAGE_THROTTLE_MS then
        return
    end
    byVeh[veh] = nowMs

    vehicleLastAttacker[veh] = {
        player = player,
        atMs = nowMs,
    }
end

local handleResourceStop
handleResourceStop = function()
    if tickTimer and isTimer(tickTimer) then
        killTimer(tickTimer)
        tickTimer = nil
    end
    for timer, _ in pairs(corpseTimers) do
        if isTimer(timer) then
            killTimer(timer)
        end
    end
    corpseTimers = {}

    local pendingWrecks = {}
    for veh, timer in pairs(wreckTimers) do
        if isTimer(timer) then
            killTimer(timer)
        end
        pendingWrecks[#pendingWrecks + 1] = veh
    end
    wreckTimers = {}
    for i = 1, #pendingWrecks do
        if isElement(pendingWrecks[i]) then
            destroyElement(pendingWrecks[i])
        end
    end

    local stolenSnap = {}
    for veh, _ in pairs(stolenPoliceVehicles) do
        stolenSnap[#stolenSnap + 1] = veh
    end
    stolenPoliceVehicles = {}
    for i = 1, #stolenSnap do
        if isElement(stolenSnap[i]) then
            destroyElement(stolenSnap[i])
        end
    end

    local snapshot = {}
    for _, unit in pairs(activeUnits) do
        snapshot[#snapshot + 1] = unit
    end
    for i = 1, #snapshot do
        despawnUnit(snapshot[i], true)
    end

    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) then
            setPlayerWantedLevel(p, 0)
            sendEvadeStatus(p, {
                stars = 0,
                phase = "clear",
                remainingDist = 0,
                remainingSec = 0,
                searchRadius = 0,
                vehicleSwapped = false,
            }, false)
        end
    end

    policeState = GtasaPoliceLogic.createState()
    activeUnits = {}
    policeVehicles = {}
    policePeds = {}
    vehicleLastAttacker = {}
    lastPlayerShotAt = {}
    losReports = {}
    losThrottle = {}
    shotThrottle = {}
    vehicleDamageThrottle = {}
    pedAssaultThrottle = {}
    playerEvadeStatusCache = {}
    clusterReinforceState = {}

    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:onStoreRobberyStarted", root, handleStoreRobberyStarted)
        removeEventHandler("gtasa:onPayNSprayUsed", root, handlePayNSprayUsed)
        removeEventHandler("gtasa:onPlayerWastedHandled", root, handlePlayerWastedHandled)
        removeEventHandler("gtasa:onConfigChanged", root, handleConfigChanged)
        removeEventHandler("gtasa:onPoolEvictRequest", root, handlePoolEvictRequest)
        removeEventHandler("onVehicleStartEnter", root, handleVehicleStartEnter)
        removeEventHandler("onPlayerVehicleEnter", root, handlePlayerVehicleEnter)
        removeEventHandler("onPedDamage", root, handlePedDamage)
        removeEventHandler("onPedWasted", root, handlePedWasted)
        removeEventHandler("onVehicleExplode", root, handleVehicleExplode)
        removeEventHandler("onPlayerQuit", root, handlePlayerQuit)
        removeEventHandler("onElementStartSync", root, handleElementStartSync)
        removeEventHandler("onElementStopSync", root, handleElementStopSync)
        removeEventHandler("onElementDestroy", root, handleElementDestroy)
        removeEventHandler("gtasa:police:reportLOS", resourceRoot, handleReportLOS)
        removeEventHandler("gtasa:police:reportPublicShot", resourceRoot, handleReportPublicShot)
        removeEventHandler("gtasa:police:reportVehicleDamage", resourceRoot, handleReportVehicleDamage)
        removeEventHandler("gtasa:police:reportPedAssault", resourceRoot, handleReportPedAssault)
        removeEventHandler("gtasa:police:requestPatrolWaypoints", resourceRoot, handleRequestPatrolWaypoints)
        removeEventHandler("onResourceStop", resourceRoot, handleResourceStop)
    end
end

local function startPoliceSystem()
    refreshConfigFromCore()
    if not isTimer(tickTimer) then
        tickTimer = setTimer(policeTick, GtasaPoliceData.SERVER_TICK_MS, 0)
    end
end

addEventHandler("gtasa:onStoreRobberyStarted", root, handleStoreRobberyStarted)
addEventHandler("gtasa:onPayNSprayUsed", root, handlePayNSprayUsed)
addEventHandler("gtasa:onPlayerWastedHandled", root, handlePlayerWastedHandled)
addEventHandler("gtasa:onConfigChanged", root, handleConfigChanged)
addEventHandler("gtasa:onPoolEvictRequest", root, handlePoolEvictRequest)
addEventHandler("onVehicleStartEnter", root, handleVehicleStartEnter)
addEventHandler("onPlayerVehicleEnter", root, handlePlayerVehicleEnter)
addEventHandler("onPedDamage", root, handlePedDamage)
addEventHandler("onPedWasted", root, handlePedWasted)
addEventHandler("onVehicleExplode", root, handleVehicleExplode)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onElementStartSync", root, handleElementStartSync)
addEventHandler("onElementStopSync", root, handleElementStopSync)
addEventHandler("onElementDestroy", root, handleElementDestroy)
addEventHandler("gtasa:police:reportLOS", resourceRoot, handleReportLOS)
addEventHandler("gtasa:police:reportPublicShot", resourceRoot, handleReportPublicShot)
addEventHandler("gtasa:police:reportVehicleDamage", resourceRoot, handleReportVehicleDamage)
addEventHandler("gtasa:police:reportPedAssault", resourceRoot, handleReportPedAssault)
addEventHandler("gtasa:police:requestPatrolWaypoints", resourceRoot, handleRequestPatrolWaypoints)
addEventHandler("onResourceStop", resourceRoot, handleResourceStop, false)

startPoliceSystem()

local loadedMock = package and package.loaded and package.loaded["tests.harness.mta_mock"]
if type(loadedMock) == "table" and type(loadedMock.registerExport) == "function" then
    loadedMock.registerExport("gtasa_police", "getWantedLevel", getWantedLevel)
    loadedMock.registerExport("gtasa_police", "setWantedLevel", setWantedLevel)
    loadedMock.registerExport("gtasa_police", "addCrime", addCrime)
    loadedMock.registerExport("gtasa_police", "clearWantedLevel", clearWantedLevel)
    loadedMock.registerExport("gtasa_police", "isPolicePed", isPolicePed)
    loadedMock.registerExport("gtasa_police", "isPoliceVehicle", isPoliceVehicle)
    loadedMock.registerExport("gtasa_police", "getActivePoliceCount", getActivePoliceCount)
end
