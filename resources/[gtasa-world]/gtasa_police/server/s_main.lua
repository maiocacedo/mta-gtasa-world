-- luacheck: globals root resourceRoot resource exports source client
-- luacheck: globals isElement getElementType getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementRotation setElementRotation getElementModel getElementHealth isVehicleBlown
-- luacheck: globals getElementVelocity getElementInterior getElementDimension getElementSyncer isPedDead
-- luacheck: globals getElementData createVehicle createPed destroyElement giveWeapon
-- luacheck: globals getPedWeapon getPedTotalAmmo
-- luacheck: globals warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle getPedOccupiedVehicleSeat
-- luacheck: globals getVehicleOccupants getVehicleOccupant setPedDoingGangDriveby
-- luacheck: globals toggleVehicleRespawn getVehicleMaxPassengers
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
addEvent("gtasa:police:reportExplosiveFire", true)
addEvent("gtasa:police:reportVehicleDamage", true)
addEvent("gtasa:police:reportPedAssault", true)
addEvent("gtasa:police:reportStuckReplan", true)
addEvent("gtasa:police:evadeStatus", false)
addEvent("gtasa:police:radarState", false)
addEvent("gtasa:police:requestEvadeStatus", true)

local SPAWN_Z_OFFSET = GtasaPoliceData.SPAWN_Z_OFFSET or 1.25
local EXPLOSIVE_FIRE_THROTTLE_MS = 250
local VEHICLE_DAMAGE_THROTTLE_MS = 400
local PED_ASSAULT_THROTTLE_MS = 400
local STUCK_REPLAN_THROTTLE_MS = 4000
local STUCK_RECYCLE_MIN_DIST = 120.0
local MAX_ASTAR_REFRESHES_PER_TICK = 3
local WAYPOINT_GOAL_MOVE_THRESHOLD = 20.0
local ENTER_LOCK_DURATION_MS = 3000
local SEARCH_NODE_REASSIGN_DIST = 22.0
local COOLDOWN_PATROL_STEPS = 5
local FIREARM_SLOTS = { 5, 4, 3, 2 }

local config = {
    enable_army_rhino = true,
    police_radar_cones = true,
}

local policeState = GtasaPoliceLogic.createState()
local nextUnitId = 0
local spawnPickCursor = 0
local modelPickCursor = 0
local waypointRefreshCursor = 0

local activeUnits = {}           -- [unitId] = unit
local policeVehicles = {}        -- [vehElem] = unit
local policePeds = {}            -- [pedElem] = unit
local stolenPoliceVehicles = {}  -- [vehElem] = true
local vehicleLastAttacker = {}   -- [vehElem] = { player = p, atMs = ms }
local lastPlayerShotAt = {}      -- [player] = ms
local lastExplosiveFireAt = {}   -- [player] = ms
local losReports = {}            -- [targetPlayer][copPed] = { hasLOS = bool, reportedAt = ms }
local losThrottle = {}           -- [clientPlayer][copPed][targetPlayer] = lastMs
local shotThrottle = {}          -- [clientPlayer] = lastMs
local explosiveFireThrottle = {} -- [clientPlayer] = lastMs
local explosionThrottle = {}     -- [clientPlayer] = lastMs
local vehicleDamageThrottle = {} -- [clientPlayer][vehElem] = lastMs
local pedAssaultThrottle = {}    -- [clientPlayer][pedElem] = lastMs
local stuckReplanThrottle = {}   -- [unitId] = lastMs
local corpseTimers = {}          -- [timer] = true
local wreckTimers = {}           -- [vehElem] = timer
local playerEvadeStatusCache = {} -- [player] = last status sent
local evadeStatusRequestThrottle = {} -- [player] = last request ms
local playerRadarActive = {}     -- [player] = true while wanted radar state active
local searchNodeHistory = {}     -- [player] = { [nodeId] = lastVisitedMs }
local searchExtrapolationUsed = {} -- [player] = true once initial extrapolated LKP assigned
local lastObservedPlayerVehicle = {} -- [player] = vehElem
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
        local conesVal = exports.gtasa_core:getConfig("police_radar_cones", true)
        if type(conesVal) == "boolean" then
            config.police_radar_cones = conesVal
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
        return waypoints, false
    end
    local goalNode = exports.gtasa_nav:findNearestNode("vehicle", targetX, targetY, targetZ, 200)
    if not goalNode or goalNode.id == nil then
        return waypoints, false
    end
    local coords = exports.gtasa_nav:findPathCoords(
        "vehicle",
        startNodeId,
        goalNode.id,
        GtasaPoliceData.INTERCEPT_MAX_STEPS,
        true
    )
    if type(coords) == "table" then
        for i = 1, #coords do
            local node = coords[i]
            if type(node) == "table" and type(node.x) == "number" and type(node.y) == "number" then
                waypoints[#waypoints + 1] = {
                    id = node.id,
                    x = node.x,
                    y = node.y,
                    z = tonumber(node.z) or 0,
                }
            end
        end
        local isPartial = (#waypoints > 0) and (waypoints[#waypoints].id ~= goalNode.id)
        return waypoints, isPartial
    end
    -- Graceful fallback for legacy nav mocks that only expose findPath + getNodeById
    local pathIds = exports.gtasa_nav:findPath(
        "vehicle",
        startNodeId,
        goalNode.id,
        GtasaPoliceData.INTERCEPT_MAX_STEPS,
        true
    )
    if type(pathIds) ~= "table" then
        return waypoints, false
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
    local isPartial = (#waypoints > 0) and (waypoints[#waypoints].id ~= goalNode.id)
    return waypoints, isPartial
end

local function sameWaypoints(a, b)
    local listA = type(a) == "table" and a or {}
    local listB = type(b) == "table" and b or {}
    if #listA ~= #listB then
        return false
    end
    for i = 1, #listA do
        local wa, wb = listA[i], listB[i]
        if wa.id ~= wb.id
            or math.abs((tonumber(wa.x) or 0) - (tonumber(wb.x) or 0)) > 0.5
            or math.abs((tonumber(wa.y) or 0) - (tonumber(wb.y) or 0)) > 0.5 then
            return false
        end
    end
    return true
end

local function isPedSyncedByClient(copPed, unit, sender)
    if not isElement(copPed) or not unit or not isElement(sender) then
        return false
    end
    if getElementSyncer(copPed) == sender then
        return true
    end
    local occVeh = getPedOccupiedVehicle(copPed)
    if isElement(occVeh) and policeVehicles[occVeh] == unit and getElementSyncer(occVeh) == sender then
        return true
    end
    return false
end

local function unitHasOccupiedVehicle(unit)
    if not unit or not isElement(unit.vehicle) or policeVehicles[unit.vehicle] ~= unit then
        return false
    end
    if type(unit.peds) ~= "table" then
        return false
    end
    for i = 1, #unit.peds do
        local ped = unit.peds[i]
        if isElement(ped) and not isPedDead(ped) and getPedOccupiedVehicle(ped) == unit.vehicle then
            return true
        end
    end
    return false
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

local function normalizeEvadeStatus(status)
    local src = type(status) == "table" and status or {}
    return {
        stars = tonumber(src.stars) or 0,
        phase = src.phase or "clear",
        remainingSec = tonumber(src.remainingSec) or 0,
        searchCenterX = src.searchCenterX,
        searchCenterY = src.searchCenterY,
        searchRadius = src.searchRadius,
        cooldownBoosted = (src.cooldownBoosted == true),
        vehicleSwapStealth = (src.vehicleSwapStealth == true),
    }
end

local function sendEvadeStatus(player, status, force)
    if not isElement(player) or getElementType(player) ~= "player" then return end
    local payload = normalizeEvadeStatus(status)
    local previous = playerEvadeStatusCache[player]
    if not force and payload.stars == 0 and not previous then return end
    if not force and previous
        and previous.stars == payload.stars
        and previous.phase == payload.phase
        and previous.remainingSec == payload.remainingSec
        and previous.searchCenterX == payload.searchCenterX
        and previous.searchCenterY == payload.searchCenterY
        and previous.searchRadius == payload.searchRadius
        and previous.cooldownBoosted == payload.cooldownBoosted
        and previous.vehicleSwapStealth == payload.vehicleSwapStealth then
        return
    end
    if payload.stars <= 0 or payload.phase == "clear" or payload.phase == "ESCAPED" then
        playerEvadeStatusCache[player] = nil
    else
        playerEvadeStatusCache[player] = {
            stars = payload.stars,
            phase = payload.phase,
            remainingSec = payload.remainingSec,
            searchCenterX = payload.searchCenterX,
            searchCenterY = payload.searchCenterY,
            searchRadius = payload.searchRadius,
            cooldownBoosted = payload.cooldownBoosted,
            vehicleSwapStealth = payload.vehicleSwapStealth,
        }
    end
    triggerClientEvent(player, "gtasa:police:evadeStatus", resourceRoot, payload)
end

local function collectNearbyRadarUnits(player)
    local out = {}
    if not isElement(player) then
        return out
    end
    local px, py = getElementPosition(player)
    if type(px) ~= "number" or type(py) ~= "number" then
        return out
    end
    local pInt = getElementInterior(player)
    local pDim = getElementDimension(player)
    local maxRange = GtasaPoliceData.RADAR_BLIP_RANGE or 250.0

    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" then
            local veh = isElement(unit.vehicle) and unit.vehicle or nil
            local leadPed = nil
            if type(unit.peds) == "table" then
                for i = 1, #unit.peds do
                    local ped = unit.peds[i]
                    if isElement(ped) and not isPedDead(ped) then
                        leadPed = ped
                        break
                    end
                end
            end
            local anchor = veh or leadPed
            if isElement(anchor)
                and getElementInterior(anchor) == pInt
                and getElementDimension(anchor) == pDim
            then
                local ux, uy = getElementPosition(anchor)
                if type(ux) == "number" and type(uy) == "number"
                    and GtasaPoliceData.dist2D(px, py, ux, uy) <= maxRange
                then
                    local model = veh and ((type(getElementModel) == "function" and getElementModel(veh)) or 596) or nil
                    out[#out + 1] = {
                        veh = veh,
                        ped = leadPed,
                        model = model,
                    }
                end
            end
        end
    end
    return out
end

local function sendRadarStateToPlayer(player, status, force)
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    local normalized = normalizeEvadeStatus(status)
    if normalized.stars < 1 then
        if not playerRadarActive[player] and not force then
            return
        end
        playerRadarActive[player] = nil
        triggerClientEvent(player, "gtasa:police:radarState", resourceRoot, {
            stars = 0,
            phase = normalized.phase,
            searchCenterX = nil,
            searchCenterY = nil,
            searchRadius = nil,
            showCones = (config.police_radar_cones == true),
            units = {},
        })
        return
    end
    playerRadarActive[player] = true
    triggerClientEvent(player, "gtasa:police:radarState", resourceRoot, {
        stars = normalized.stars,
        phase = normalized.phase,
        searchCenterX = normalized.searchCenterX,
        searchCenterY = normalized.searchCenterY,
        searchRadius = normalized.searchRadius,
        showCones = (config.police_radar_cones == true),
        units = collectNearbyRadarUnits(player),
    })
end

local function broadcastRadarStateToWanted()
    local nowMs = getTickCount()
    local players = getElementsByType("player")
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and GtasaPoliceLogic.getWantedLevel(policeState, p) >= 1 then
            local status = playerEvadeStatusCache[p] or GtasaPoliceLogic.getPursuitStatusSnapshot(policeState, p, nowMs)
            sendRadarStateToPlayer(p, status, true)
        end
    end
end

local function hasFreshLOS(player, nowMs)
    local byCop = losReports[player]
    if type(byCop) ~= "table" or not isElement(player) then return false end
    local px, py, pz = getElementPosition(player)
    local playerInterior, playerDimension = getElementInterior(player), getElementDimension(player)
    local latestReportAt = nil
    for cop, report in pairs(byCop) do
        if not isElement(cop) or isPedDead(cop) or not policePeds[cop] then
            byCop[cop] = nil
        elseif report.hasLOS == true and nowMs - (report.reportedAt or 0) < GtasaPoliceData.LOS_EXPIRE_MS
            and getElementInterior(cop) == playerInterior and getElementDimension(cop) == playerDimension then
            local cx, cy, cz = getElementPosition(cop)
            if GtasaPoliceData.dist3D(px, py, pz, cx, cy, cz) <= GtasaPoliceData.POLICE_DETECTION_RADIUS then
                if latestReportAt == nil or report.reportedAt > latestReportAt then
                    latestReportAt = report.reportedAt
                end
            end
        end
    end
    return latestReportAt ~= nil, latestReportAt
end

local function buildPedSyncPayload(unit, ped)
    local targets = copyElementList(unit.eligibleTargets)
    if #targets == 0 and isElement(unit.target) and unit.mode ~= "idle" then
        targets[1] = unit.target
    end
    local lkpX, lkpY, lkpZ
    if unit.mode ~= "idle" then
        if (unit.searchPhase == "SEARCH" or unit.searchPhase == "COOLDOWN")
            and type(unit.searchTargetNode) == "table"
            and type(unit.searchTargetNode.x) == "number"
            and type(unit.searchTargetNode.y) == "number"
        then
            lkpX = unit.searchTargetNode.x
            lkpY = unit.searchTargetNode.y
            lkpZ = tonumber(unit.searchTargetNode.z) or 0
        elseif isElement(unit.target) then
            lkpX, lkpY, lkpZ = GtasaPoliceLogic.getLastKnownPosition(policeState, unit.target)
        end
    end
    local canShoot = false
    if unit.mode ~= "idle" and type(unit.pedCanShoot) == "table" then
        canShoot = (unit.pedCanShoot[ped] == true)
    end
    local targetStealthByPlayer = nil
    local primarySwapStealth = false
    if unit.mode ~= "idle" then
        targetStealthByPlayer = {}
        for i = 1, #targets do
            local t = targets[i]
            targetStealthByPlayer[t] = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, t)
        end
        if isElement(unit.target) then
            primarySwapStealth = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, unit.target)
            targetStealthByPlayer[unit.target] = primarySwapStealth
        end
    end
    return {
        ped = ped,
        vehicle = isElement(unit.vehicle) and unit.vehicle or nil,
        target = (unit.mode ~= "idle" and isElement(unit.target)) and unit.target or nil,
        targets = (unit.mode ~= "idle") and targets or {},
        stars = (unit.mode ~= "idle") and unit.stars or 0,
        mode = unit.mode or "chase",
        role = (unit.mode ~= "idle") and (unit.role or "PURSUER") or nil,
        pursuitPhase = (unit.mode ~= "idle") and (unit.searchPhase or "ACTIVE_PURSUIT") or "clear",
        vehicleSwapStealth = primarySwapStealth,
        targetStealthByPlayer = targetStealthByPlayer,
        canShoot = canShoot,
        waypoints = (unit.mode ~= "idle") and copyWaypoints(unit.waypoints) or {},
        lkpX = lkpX,
        lkpY = lkpY,
        lkpZ = lkpZ,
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
    stuckReplanThrottle[unit.id] = nil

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
                local veh = getPedOccupiedVehicle(p)
                local rotRef = isElement(veh) and veh or p
                local _, _, rz = getElementRotation(rotRef)
                list[#list + 1] = {
                    player = p,
                    x = px,
                    y = py,
                    z = tonumber(pz) or 0,
                    rotZ = tonumber(rz) or 0,
                }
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
    local rhinoCandidatesByTarget = {}
    local targetStars = {}
    local desiredByPed = {}

    for uIdx = 1, #unitsList do
        local unit = unitsList[uIdx]
        local target = unit.target
        if unit.mode ~= "idle" and isElement(target) and not isPedDead(target) then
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
                    if isElement(ped) and not isPedDead(ped) then
                        local occVeh = getPedOccupiedVehicle(ped)
                        local inVeh = isElement(occVeh)
                        local vehModel = inVeh
                            and ((type(getElementModel) == "function" and getElementModel(occVeh)) or 596)
                            or nil
                        if vehModel == 432 then
                            local posElem = occVeh
                            local px, py = getElementPosition(posElem)
                            local rhinos = rhinoCandidatesByTarget[target] or {}
                            rhinoCandidatesByTarget[target] = rhinos
                            rhinos[#rhinos + 1] = {
                                ped = ped, tier = 0, dist = GtasaPoliceData.dist2D(px, py, tx, ty),
                                unitId = unit.id or 0, pedIndex = pIdx,
                            }
                        elseif pedHasFirearm(ped) then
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

    -- A single tank can fire per wanted target, globally across all Syncers.
    for _, candidates in pairs(rhinoCandidatesByTarget) do
        table.sort(candidates, compareShooterCandidates)
        if candidates[1] then desiredByPed[candidates[1].ped] = true end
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
    unit.waypointGoalX = nil
    unit.waypointGoalY = nil
    unit.waypointGoalZ = nil
    unit.searchPhase = nil
    unit.searchTargetNode = nil
    unit.role = nil
    unit.forceReplan = false
    unit.pendingRecycle = false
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
                if GtasaPoliceLogic.shouldDespawnUnit(ux, uy, allPlayerPos, GtasaPoliceData.DESPAWN_RADIUS) then
                    despawnUnit(unit)
                elseif #filteredWanted == 0 then
                    setUnitIdle(unit, allPlayerPos)
                elseif unit.target == excludePlayer or not isElement(unit.target)
                    or getElementInterior(unit.target) ~= 0
                    or GtasaPoliceLogic.getWantedLevel(policeState, unit.target) < 1 then
                    local nearest = GtasaPoliceLogic.findNearestWanted(ux, uy, filteredWanted)
                    if not nearest
                        or GtasaPoliceData.dist2D(ux, uy, nearest.x, nearest.y) > GtasaPoliceData.DESPAWN_RADIUS then
                        setUnitIdle(unit, allPlayerPos)
                    else
                        unit.mode = "chase"
                        unit.target = nearest.player
                        unit.stars = nearest.stars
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

local function countUnitsInCluster(cluster, radius, anchorX, anchorY)
    local count = 0
    local r = tonumber(radius) or GtasaPoliceData.DESPAWN_RADIUS
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" then
            if unit.clusterId == nil or unit.clusterId == cluster.id then
                local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
                if isElement(anchor) then
                    local ux, uy = getElementPosition(anchor)
                    local inRange = distanceToCluster(ux, uy, cluster) <= r
                    if not inRange and type(anchorX) == "number" and type(anchorY) == "number" then
                        inRange = GtasaPoliceData.dist2D(ux, uy, anchorX, anchorY) <= r
                    end
                    if inRange then
                        count = count + 1
                    end
                end
            end
        end
    end
    return count
end

local function countUnitsNearCluster(cluster, radius)
    local count = 0
    local r = tonumber(radius) or (GtasaPoliceData.COOLDOWN_SCOUT_CHECK_RADIUS or 260)
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" then
            local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
            if isElement(anchor) then
                local ux, uy = getElementPosition(anchor)
                if type(ux) == "number" and type(uy) == "number"
                    and distanceToCluster(ux, uy, cluster) <= r
                then
                    count = count + 1
                end
            end
        end
    end
    return count
end

local function buildCooldownPatrolRoute(startNode, prevNodeId, preferredHeading, stepCount)
    local waypoints = {}
    if not isResourceAvailable("gtasa_nav") or type(startNode) ~= "table" or startNode.id == nil then
        return waypoints, prevNodeId
    end
    local steps = math.max(1, tonumber(stepCount) or COOLDOWN_PATROL_STEPS)
    local curId = startNode.id
    local curX = tonumber(startNode.x) or 0
    local curY = tonumber(startNode.y) or 0
    local prevId = prevNodeId
    local heading = preferredHeading
    local hasGetNext = (type(exports.gtasa_nav.getNextNode) == "function")
    local hasGetById = (type(exports.gtasa_nav.getNodeById) == "function")

    for _ = 1, steps do
        local nextNode = nil
        if hasGetNext then
            nextNode = exports.gtasa_nav:getNextNode("vehicle", curId, prevId, heading)
        elseif hasGetById then
            local curNode = exports.gtasa_nav:getNodeById("vehicle", curId)
            if type(curNode) == "table" and type(curNode.neighbors) == "table" and #curNode.neighbors > 0 then
                local fallbackId = nil
                for nIdx = 1, #curNode.neighbors do
                    local nid = curNode.neighbors[nIdx]
                    if nid ~= prevId then
                        fallbackId = nid
                        break
                    end
                end
                fallbackId = fallbackId or curNode.neighbors[1]
                nextNode = exports.gtasa_nav:getNodeById("vehicle", fallbackId)
            end
        end
        if type(nextNode) ~= "table" or type(nextNode.x) ~= "number" or type(nextNode.y) ~= "number" then
            break
        end
        waypoints[#waypoints + 1] = {
            id = nextNode.id,
            x = nextNode.x,
            y = nextNode.y,
            z = tonumber(nextNode.z) or 0,
        }
        heading = GtasaPoliceData.computeHeadingMTA(nextNode.x - curX, nextNode.y - curY)
        prevId = curId
        curId = nextNode.id
        curX = nextNode.x
        curY = nextNode.y
    end

    return waypoints, prevId
end

local function collectCooldownScoutCandidates(player, policy)
    if not isResourceAvailable("gtasa_nav") or not isElement(player) then
        return {}
    end
    local px, py, pz = getElementPosition(player)
    if type(px) ~= "number" or type(py) ~= "number" then
        return {}
    end
    local veh = getPedOccupiedVehicle(player)
    local ref = isElement(veh) and veh or player
    local vx, vy = getElementVelocity(ref)
    local _, _, rz = getElementRotation(ref)
    local anchorX, anchorY, dirX, dirY = GtasaPoliceLogic.computeCooldownScoutAnchor(px, py, vx, vy, rz)
    local minR = policy.minRadius or GtasaPoliceData.COOLDOWN_SCOUT_MIN_DIST or 160
    local maxR = policy.maxRadius or GtasaPoliceData.COOLDOWN_SCOUT_MAX_DIST or 230
    local minDot = GtasaPoliceData.COOLDOWN_SCOUT_MIN_DOT or 0.35

    local function filterAhead(rawNodes)
        local filtered = {}
        if type(rawNodes) ~= "table" then
            return filtered
        end
        for i = 1, #rawNodes do
            local n = rawNodes[i]
            if type(n) == "table" and type(n.x) == "number" and type(n.y) == "number" then
                local dx = n.x - px
                local dy = n.y - py
                local d = math.sqrt((dx * dx) + (dy * dy))
                if d >= minR and d <= maxR and d > 1e-3 then
                    local dot = ((dx * dirX) + (dy * dirY)) / d
                    if dot > minDot then
                        filtered[#filtered + 1] = n
                    end
                end
            end
        end
        return filtered
    end

    local aroundAnchor = exports.gtasa_nav:getNodesInRing("vehicle", anchorX, anchorY, pz or 0, 0, 80, 48)
    local filtered = filterAhead(aroundAnchor)
    if #filtered > 0 then
        return filtered
    end
    local ringNodes = exports.gtasa_nav:getNodesInRing("vehicle", px, py, pz or 0, minR, maxR, 64)
    return filterAhead(ringNodes)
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

local function spawnPoliceUnit(cluster, spawnNode, profile, targetPlayer, eligibleTargets, deferSync, searchOpts)
    local x = tonumber(spawnNode.x) or 0
    local y = tonumber(spawnNode.y) or 0
    local z = tonumber(spawnNode.z) or 0
    local searchNode = (type(searchOpts) == "table" and type(searchOpts.searchNode) == "table")
        and searchOpts.searchNode or nil
    local searchPhase = (type(searchOpts) == "table" and type(searchOpts.phase) == "string")
        and searchOpts.phase or "ACTIVE_PURSUIT"
    local presetWaypoints = (type(searchOpts) == "table" and type(searchOpts.waypoints) == "table"
        and #searchOpts.waypoints > 0) and searchOpts.waypoints or nil
    local headingX, headingY = nil, nil
    if presetWaypoints then
        headingX = presetWaypoints[1].x
        headingY = presetWaypoints[1].y
    end
    local tx, ty, tz
    if searchNode and type(searchNode.x) == "number" and type(searchNode.y) == "number" then
        tx, ty, tz = searchNode.x, searchNode.y, tonumber(searchNode.z) or 0
    elseif presetWaypoints then
        local lastWp = presetWaypoints[#presetWaypoints]
        tx, ty, tz = lastWp.x, lastWp.y, tonumber(lastWp.z) or 0
    else
        tx, ty, tz = getElementPosition(targetPlayer)
    end
    local heading = GtasaPoliceData.computeHeadingMTA((headingX or tx or x) - x, (headingY or ty or y) - y)

    local refX, refY, refZ = nil, nil, nil
    if presetWaypoints and type(presetWaypoints[1]) == "table"
        and type(presetWaypoints[1].x) == "number"
        and type(presetWaypoints[1].y) == "number"
        and type(presetWaypoints[1].z) == "number"
    then
        refX, refY, refZ = presetWaypoints[1].x, presetWaypoints[1].y, presetWaypoints[1].z
    elseif spawnNode.id ~= nil
        and isResourceAvailable("gtasa_nav")
        and type(exports.gtasa_nav.getNextNode) == "function"
    then
        local nextNode = exports.gtasa_nav:getNextNode("vehicle", spawnNode.id, nil, heading)
        if type(nextNode) == "table"
            and type(nextNode.x) == "number"
            and type(nextNode.y) == "number"
            and type(nextNode.z) == "number"
        then
            refX, refY, refZ = nextNode.x, nextNode.y, nextNode.z
        end
    end
    if refX == nil and type(tx) == "number" and type(ty) == "number" and type(tz) == "number"
        and GtasaPoliceData.dist2D(x, y, tx, ty) <= 60.0
    then
        refX, refY, refZ = tx, ty, tz
    end

    local pitchDeg, slopeDz = 0, 0
    if refX ~= nil then
        pitchDeg, slopeDz = GtasaPoliceData.computeRoadSlopePitch(x, y, z, refX, refY, refZ)
    end
    local spawnZ = z + GtasaPoliceData.computeSpawnZOffset(SPAWN_Z_OFFSET, slopeDz)

    modelPickCursor = modelPickCursor + 1
    local models = profile.vehicleModels
    local vehModel = models[((modelPickCursor - 1) % #models) + 1]

    local veh = createVehicle(vehModel, x, y, spawnZ, pitchDeg, 0, heading)
    if not isElement(veh) then
        return nil
    end
    if type(toggleVehicleRespawn) == "function" then
        toggleVehicleRespawn(veh, false)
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
        local ped = createPed(profile.pedSkin, x, y, spawnZ, heading)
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

    local deferWaypoints = (type(searchOpts) == "table" and searchOpts.deferWaypoints == true)
    local waypoints, isPartialPath = {}, false
    if presetWaypoints then
        waypoints = copyWaypoints(presetWaypoints)
    elseif not deferWaypoints and type(tx) == "number" and type(ty) == "number" then
        waypoints, isPartialPath = computeInterceptWaypoints(spawnNode.id, tx, ty, tonumber(tz) or 0)
    end

    local resolvedEligible = copyElementList(eligibleTargets)
    if #resolvedEligible == 0 and isElement(targetPlayer) then
        resolvedEligible[1] = targetPlayer
    end

    local hasGoal = (presetWaypoints ~= nil or not deferWaypoints) and type(tx) == "number" and type(ty) == "number"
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
        role = (searchPhase == "SEARCH" or searchPhase == "COOLDOWN") and "SEARCHER" or nil,
        searchPhase = searchPhase,
        searchTargetNode = searchNode,
        isCooldownScout = (type(searchOpts) == "table" and searchOpts.isCooldownScout == true),
        patrolPrevNodeId = (type(searchOpts) == "table") and searchOpts.patrolPrevNodeId or nil,
        spawnNodeId = spawnNode.id,
        pedCanShoot = {},
        waypoints = waypoints,
        isPartialPath = (isPartialPath == true),
        waypointGoalX = hasGoal and tx or nil,
        waypointGoalY = hasGoal and ty or nil,
        waypointGoalZ = hasGoal and (tonumber(tz) or 0) or nil,
        forceReplan = false,
        pendingRecycle = false,
        lastInterceptAt = getTickCount(),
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

local function getPlayerExteriorLkp(player)
    if not isElement(player) or getElementInterior(player) ~= 0 or getElementDimension(player) ~= 0 then
        return nil
    end
    local x, y, z = getElementPosition(player)
    if type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    local veh = getPedOccupiedVehicle(player)
    local ref = isElement(veh) and veh or player
    local vx, vy = getElementVelocity(ref)
    local mps = GtasaPoliceData.MTA_VEL_TO_MPS or 50.0
    return {
        x = x,
        y = y,
        z = tonumber(z) or 0,
        vx = (tonumber(vx) or 0) * mps,
        vy = (tonumber(vy) or 0) * mps,
        vehicle = isElement(veh) and veh or nil,
    }
end

local function initPlayerLkp(player, nowMs)
    local lkp = getPlayerExteriorLkp(player)
    if not lkp then return end
    GtasaPoliceLogic.updateLastKnownPosition(policeState, player, lkp.x, lkp.y, lkp.z, nowMs, lkp.vx, lkp.vy)
end

local function collectAssignedSearchTargetsForTarget(targetPlayer, excludeUnit)
    local assigned = {}
    for _, unit in pairs(activeUnits) do
        if unit ~= excludeUnit
            and not unit.despawning
            and unit.mode ~= "idle"
            and unit.target == targetPlayer
            and type(unit.searchTargetNode) == "table"
            and type(unit.searchTargetNode.x) == "number"
            and type(unit.searchTargetNode.y) == "number"
        then
            assigned[#assigned + 1] = {
                x = unit.searchTargetNode.x,
                y = unit.searchTargetNode.y,
            }
        end
    end
    return assigned
end

local function pickSearchNodeForNewUnit(targetPlayer, status, nowMs)
    if not isResourceAvailable("gtasa_nav") or not isElement(targetPlayer) then
        return nil
    end
    local lkpX, lkpY, lkpZ = GtasaPoliceLogic.getLastKnownPosition(policeState, targetPlayer)
    local cx = (type(status) == "table" and type(status.searchCenterX) == "number") and status.searchCenterX or lkpX
    local cy = (type(status) == "table" and type(status.searchCenterY) == "number") and status.searchCenterY or lkpY
    if type(cx) ~= "number" or type(cy) ~= "number" then
        return nil
    end
    local stars = GtasaPoliceLogic.getWantedLevel(policeState, targetPlayer)
    local sr = (type(status) == "table" and type(status.searchRadius) == "number")
        and status.searchRadius
        or ((GtasaPoliceData.SEARCH_ZONE_RADIUS and GtasaPoliceData.SEARCH_ZONE_RADIUS[stars]) or 260)
    local candidates = exports.gtasa_nav:getNodesInRing("vehicle", cx, cy, lkpZ or 0, 0, sr, 48)
    if type(candidates) ~= "table" or #candidates == 0 then
        return nil
    end
    local history = searchNodeHistory[targetPlayer] or {}
    local assigned = collectAssignedSearchTargetsForTarget(targetPlayer, nil)
    local picked = GtasaPoliceLogic.pickDistributedSearchNode(candidates, history, assigned, nowMs)
    if not picked then
        return nil
    end
    return {
        id = picked.id,
        x = picked.x,
        y = picked.y,
        z = tonumber(picked.z) or 0,
    }
end

local function assignSearchNodesForTargets(unitSnapshot, pursuitStatusByTarget, nowMs, dirtyUnits)
    if not isResourceAvailable("gtasa_nav") then
        return
    end
    local unitsByTarget = {}
    for i = 1, #unitSnapshot do
        local unit = unitSnapshot[i]
        if activeUnits[unit.id]
            and not unit.despawning
            and unit.mode ~= "idle"
            and isElement(unit.target)
            and (unit.searchPhase == "SEARCH" or unit.searchPhase == "COOLDOWN")
        then
            local list = unitsByTarget[unit.target]
            if not list then
                list = {}
                unitsByTarget[unit.target] = list
            end
            list[#list + 1] = unit
        end
    end

    local reachDist = math.max(GtasaPoliceData.SEARCH_NODE_REACH_DIST or 18.0, SEARCH_NODE_REASSIGN_DIST)
    local minSpacing = GtasaPoliceData.SEARCH_NODE_MIN_UNIT_SPACING or 40.0

    for target, units in pairs(unitsByTarget) do
        local searchUnits = {}
        for i = 1, #units do
            local u = units[i]
            if u.searchPhase == "COOLDOWN" then
                local curNode = u.searchTargetNode
                local hasWps = (type(u.waypoints) == "table" and #u.waypoints > 0)
                local anchor = isElement(u.vehicle) and u.vehicle or u.peds[1]
                local ux, uy, uz = nil, nil, nil
                if isElement(anchor) then
                    ux, uy, uz = getElementPosition(anchor)
                end
                local reached = (type(curNode) == "table"
                    and type(curNode.x) == "number"
                    and type(curNode.y) == "number"
                    and type(ux) == "number"
                    and GtasaPoliceData.dist2D(ux, uy, curNode.x, curNode.y) < reachDist)
                if curNode == nil or (not hasWps) or reached then
                    local startNode = nil
                    if reached and curNode.id ~= nil then
                        startNode = curNode
                    elseif type(ux) == "number" and type(uy) == "number" then
                        startNode = exports.gtasa_nav:findNearestNode("vehicle", ux, uy, tonumber(uz) or 0, 150)
                    end
                    if startNode then
                        local prefHeading = nil
                        if isElement(anchor) then
                            local _, _, rz = getElementRotation(anchor)
                            prefHeading = tonumber(rz)
                        end
                        local patrolWps, patrolPrevId = buildCooldownPatrolRoute(
                            startNode, u.patrolPrevNodeId, prefHeading, COOLDOWN_PATROL_STEPS
                        )
                        if #patrolWps > 0 then
                            local endNode = patrolWps[#patrolWps]
                            u.waypoints = patrolWps
                            u.searchTargetNode = {
                                id = endNode.id,
                                x = endNode.x,
                                y = endNode.y,
                                z = endNode.z,
                            }
                            u.patrolPrevNodeId = patrolPrevId
                            u.waypointGoalX = endNode.x
                            u.waypointGoalY = endNode.y
                            u.waypointGoalZ = endNode.z
                            u.isPartialPath = false
                            u.forceReplan = false
                            u.lastInterceptAt = nowMs
                            dirtyUnits[u] = true
                        end
                    end
                end
            else
                searchUnits[#searchUnits + 1] = u
            end
        end

        local status = pursuitStatusByTarget[target]
        local stars = GtasaPoliceLogic.getWantedLevel(policeState, target)
        local lkpX, lkpY, lkpZ, lkvX, lkvY = GtasaPoliceLogic.getLastKnownPosition(policeState, target)
        local cx = (type(status) == "table" and type(status.searchCenterX) == "number") and status.searchCenterX or lkpX
        local cy = (type(status) == "table" and type(status.searchCenterY) == "number") and status.searchCenterY or lkpY
        if #searchUnits > 0 and type(cx) == "number" and type(cy) == "number" then
            local sr = (type(status) == "table" and type(status.searchRadius) == "number")
                and status.searchRadius
                or ((GtasaPoliceData.SEARCH_ZONE_RADIUS and GtasaPoliceData.SEARCH_ZONE_RADIUS[stars]) or 320)

            local history = searchNodeHistory[target]
            if not history then
                history = {}
                searchNodeHistory[target] = history
            end

            -- Sort units closest to LKP first so the closest unit gets the extrapolated LKP point
            local unitDists = {}
            for i = 1, #searchUnits do
                local u = searchUnits[i]
                local anchor = isElement(u.vehicle) and u.vehicle or u.peds[1]
                local d = math.huge
                if isElement(anchor) then
                    local ux, uy = getElementPosition(anchor)
                    d = GtasaPoliceData.dist2D(ux, uy, cx, cy)
                end
                unitDists[u] = d
            end
            table.sort(searchUnits, function(a, b)
                if math.abs(unitDists[a] - unitDists[b]) > 1e-4 then
                    return unitDists[a] < unitDists[b]
                end
                return (a.id or 0) < (b.id or 0)
            end)

            -- Pass 1: detect units that reached < 22m of their assigned search node or have empty waypoints
            local needAssign = {}
            local assignedTargets = {}
            for i = 1, #searchUnits do
                local u = searchUnits[i]
                local curNode = u.searchTargetNode
                local hasWps = (type(u.waypoints) == "table" and #u.waypoints > 0)
                if type(curNode) == "table" and type(curNode.x) == "number" and type(curNode.y) == "number" then
                    local anchor = isElement(u.vehicle) and u.vehicle or u.peds[1]
                    local reached = false
                    if isElement(anchor) then
                        local ux, uy = getElementPosition(anchor)
                        if GtasaPoliceData.dist2D(ux, uy, curNode.x, curNode.y) < reachDist then
                            reached = true
                        end
                    end
                    if reached or (not hasWps and unitHasOccupiedVehicle(u)) then
                        if reached and curNode.id ~= nil then
                            history[curNode.id] = nowMs
                        end
                        u.searchTargetNode = nil
                        needAssign[#needAssign + 1] = u
                    else
                        assignedTargets[#assignedTargets + 1] = { x = curNode.x, y = curNode.y }
                    end
                else
                    needAssign[#needAssign + 1] = u
                end
            end

            -- Pass 2: assign extrapolated LKP node (first SEARCH unit) or distributed road nodes (> 40m apart)
            if #needAssign > 0 then
                local candidates = exports.gtasa_nav:getNodesInRing("vehicle", cx, cy, lkpZ or 0, 0, sr, 48)
                for i = 1, #needAssign do
                    local u = needAssign[i]
                    local chosen = nil

                    if u.searchPhase == "SEARCH" and not searchExtrapolationUsed[target] then
                        searchExtrapolationUsed[target] = true
                        local extX, extY = GtasaPoliceLogic.computeExtrapolatedLkp(
                            lkpX or cx, lkpY or cy, lkvX, lkvY
                        )
                        local extNode = exports.gtasa_nav:findNearestNode("vehicle", extX, extY, lkpZ or 0, 150)
                        if type(extNode) == "table"
                            and type(extNode.x) == "number"
                            and type(extNode.y) == "number"
                        then
                            local spacedOk = true
                            for aIdx = 1, #assignedTargets do
                                local t = assignedTargets[aIdx]
                                if GtasaPoliceData.dist2D(extNode.x, extNode.y, t.x, t.y) <= minSpacing then
                                    spacedOk = false
                                    break
                                end
                            end
                            if spacedOk then
                                chosen = extNode
                            end
                        end
                    end

                    if not chosen and type(candidates) == "table" and #candidates > 0 then
                        chosen = GtasaPoliceLogic.pickDistributedSearchNode(
                            candidates, history, assignedTargets, nowMs
                        )
                    end

                    if chosen then
                        u.searchTargetNode = {
                            id = chosen.id,
                            x = chosen.x,
                            y = chosen.y,
                            z = tonumber(chosen.z) or 0,
                        }
                        if unitHasOccupiedVehicle(u) then
                            local vx, vy, vz = getElementPosition(u.vehicle)
                            local startNode = exports.gtasa_nav:findNearestNode("vehicle", vx, vy, vz, 150)
                            if startNode then
                                local newWps, newIsPartial = computeInterceptWaypoints(
                                    startNode.id, chosen.x, chosen.y, tonumber(chosen.z) or 0
                                )
                                u.waypoints = newWps
                                u.isPartialPath = (newIsPartial == true)
                                u.waypointGoalX = chosen.x
                                u.waypointGoalY = chosen.y
                                u.waypointGoalZ = tonumber(chosen.z) or 0
                                u.lastInterceptAt = nowMs
                                u.forceReplan = (#newWps == 0)
                            else
                                u.forceReplan = true
                            end
                        else
                            u.forceReplan = true
                        end
                        dirtyUnits[u] = true
                        assignedTargets[#assignedTargets + 1] = { x = chosen.x, y = chosen.y }
                    end
                end
            end
        end
    end
end

local function upgradeUnitWeapons(unit, stars)
    if not unit or type(unit.peds) ~= "table" then return end
    local profile = GtasaPoliceLogic.getEscalationProfile(stars, "LS", config.enable_army_rhino)
    if not profile or type(profile.weapons) ~= "table" then return end
    for i = 1, #unit.peds do
        local ped = unit.peds[i]
        if isElement(ped) and not isPedDead(ped) then
            for wIdx = 1, #profile.weapons do
                giveWeapon(ped, profile.weapons[wIdx], 999, wIdx == #profile.weapons)
            end
        end
    end
end

local function getPhaseDespawnRadius(phase)
    if phase == "SEARCH" or phase == "COOLDOWN" then
        return GtasaPoliceData.COOLDOWN_DESPAWN_RADIUS or 420
    end
    return GtasaPoliceData.DESPAWN_RADIUS or 300
end

local function syncUnitsForTargetStealthChange(targetPlayer)
    if not isElement(targetPlayer) then
        return
    end
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" and isTargetEligibleForUnit(unit, targetPlayer) then
            sendUnitSyncState(unit, unit.target or targetPlayer)
        end
    end
end

local function markUnitsDirtyForTarget(targetPlayer, dirtyUnits)
    if not isElement(targetPlayer) or type(dirtyUnits) ~= "table" then
        return
    end
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" and isTargetEligibleForUnit(unit, targetPlayer) then
            dirtyUnits[unit] = true
        end
    end
end

local function collectActivePoliceConesForPlayer(player)
    local cones = {}
    if not isElement(player) then
        return cones
    end
    local pInt = getElementInterior(player)
    local pDim = getElementDimension(player)
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and unit.mode ~= "idle" then
            local veh = isElement(unit.vehicle) and unit.vehicle or nil
            local hasVehCop = false
            if type(unit.peds) == "table" then
                for i = 1, #unit.peds do
                    local ped = unit.peds[i]
                    if isElement(ped) and not isPedDead(ped) then
                        if veh ~= nil and getPedOccupiedVehicle(ped) == veh then
                            hasVehCop = true
                        elseif getElementInterior(ped) == pInt and getElementDimension(ped) == pDim then
                            local cx, cy = getElementPosition(ped)
                            local _, _, rz = getElementRotation(ped)
                            if type(cx) == "number" and type(cy) == "number" then
                                cones[#cones + 1] = {
                                    x = cx,
                                    y = cy,
                                    rotZ = tonumber(rz) or 0,
                                }
                            end
                        end
                    end
                end
            end
            if hasVehCop and veh ~= nil
                and getElementInterior(veh) == pInt
                and getElementDimension(veh) == pDim
            then
                local vx, vy = getElementPosition(veh)
                local _, _, rz = getElementRotation(veh)
                if type(vx) == "number" and type(vy) == "number" then
                    cones[#cones + 1] = {
                        x = vx,
                        y = vy,
                        rotZ = tonumber(rz) or 0,
                    }
                end
            end
        end
    end
    return cones
end

local function resolveUnitWaypointTarget(unit, nowMs)
    if not unit or not isElement(unit.target) then
        return nil, nil, nil
    end
    if (unit.searchPhase == "SEARCH" or unit.searchPhase == "COOLDOWN")
        and type(unit.searchTargetNode) == "table"
        and type(unit.searchTargetNode.x) == "number"
        and type(unit.searchTargetNode.y) == "number"
    then
        return unit.searchTargetNode.x, unit.searchTargetNode.y, tonumber(unit.searchTargetNode.z) or 0
    end

    local tx, ty, tz
    local velXMps, velYMps = 0.0, 0.0
    local targetSpeedKmh = 0.0
    local usingLkp = false

    if not hasFreshLOS(unit.target, nowMs) then
        local lx, ly, lz, lvx, lvy = GtasaPoliceLogic.getLastKnownPosition(policeState, unit.target)
        if type(lx) == "number" and type(ly) == "number" then
            tx, ty, tz = lx, ly, tonumber(lz) or 0
            velXMps = tonumber(lvx) or 0.0
            velYMps = tonumber(lvy) or 0.0
            targetSpeedKmh = math.sqrt((velXMps * velXMps) + (velYMps * velYMps)) * 3.6
            usingLkp = true
        end
    end

    if not usingLkp then
        tx, ty, tz = getElementPosition(unit.target)
        local targetVeh = getPedOccupiedVehicle(unit.target)
        local velRef = isElement(targetVeh) and targetVeh or unit.target
        local tvx, tvy, tvz = getElementVelocity(velRef)
        local mps = GtasaPoliceData.MTA_VEL_TO_MPS or 50.0
        velXMps = (tonumber(tvx) or 0.0) * mps
        velYMps = (tonumber(tvy) or 0.0) * mps
        targetSpeedKmh = GtasaPoliceLogic.computeVehicleSpeedKmh(tvx, tvy, tvz)
    end

    if type(tx) ~= "number" or type(ty) ~= "number" then
        return nil, nil, nil
    end

    if unit.role == "INTERCEPTOR"
        and unit.searchPhase ~= "SEARCH"
        and unit.searchPhase ~= "COOLDOWN"
        and targetSpeedKmh > (GtasaPoliceData.INTERCEPTOR_MIN_TARGET_KMH or 15.0)
    then
        local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
        local distToTarget = math.huge
        if isElement(anchor) then
            local vx, vy = getElementPosition(anchor)
            if type(vx) == "number" and type(vy) == "number" then
                distToTarget = GtasaPoliceData.dist2D(vx, vy, tx, ty)
            end
        end
        if distToTarget >= (GtasaPoliceData.INTERCEPTOR_DIRECT_FALLBACK_DIST or 35.0) then
            tx, ty = GtasaPoliceLogic.computeInterceptorPoint(tx, ty, velXMps, velYMps)
        end
    end

    return tx, ty, tonumber(tz) or 0
end

local function assignSquadRolesForTargets(unitsList, pursuitPhaseByTarget, dirtyUnits, markReplanOnChange)
    local unitsByTarget = {}
    for i = 1, #unitsList do
        local unit = unitsList[i]
        if activeUnits[unit.id]
            and not unit.despawning
            and unit.mode ~= "idle"
            and isElement(unit.target)
        then
            local list = unitsByTarget[unit.target]
            if not list then
                list = {}
                unitsByTarget[unit.target] = list
            end
            list[#list + 1] = unit
        end
    end

    local minMoveKmh = GtasaPoliceData.INTERCEPTOR_MIN_TARGET_KMH or 15.0

    for target, list in pairs(unitsByTarget) do
        local phase = pursuitPhaseByTarget[target] or "ACTIVE_PURSUIT"
        local tx, ty = getElementPosition(target)
        local targetSpeedKmh = computePlayerSpeedKmh(target)
        local descriptors = {}
        for i = 1, #list do
            local u = list[i]
            local anchor = isElement(u.vehicle) and u.vehicle or u.peds[1]
            local dist = math.huge
            if isElement(anchor) and type(tx) == "number" and type(ty) == "number" then
                local ux, uy = getElementPosition(anchor)
                if type(ux) == "number" and type(uy) == "number" then
                    dist = GtasaPoliceData.dist2D(ux, uy, tx, ty)
                end
            end
            local model = isElement(u.vehicle)
                and ((type(getElementModel) == "function" and getElementModel(u.vehicle)) or 596)
                or 0
            descriptors[#descriptors + 1] = {
                id = u.id,
                model = model,
                dist = dist,
            }
        end

        local roles = GtasaPoliceLogic.assignPoliceSquadRoles(descriptors, phase)
        for i = 1, #list do
            local u = list[i]
            local prevRole = u.role
            local nextRole = roles[u.id] or ((phase == "SEARCH" or phase == "COOLDOWN") and "SEARCHER" or "PURSUER")
            if prevRole ~= nextRole then
                u.role = nextRole
                if type(dirtyUnits) == "table" then
                    dirtyUnits[u] = true
                end
                if markReplanOnChange and prevRole ~= nil then
                    if prevRole == "INTERCEPTOR"
                        or prevRole == "SEARCHER"
                        or nextRole == "SEARCHER"
                        or targetSpeedKmh > minMoveKmh
                    then
                        u.forceReplan = true
                    end
                end
            end
        end
    end
end

local function policeTick()
    local nowMs = getTickCount()
    local wantedPlayers, _ = collectLiveWantedPlayers(false)
    local pursuitPhaseByTarget = {}
    local pursuitStatusByTarget = {}
    local stealthDirtyTargets = {}

    -- 1. Update per-player 3-phase GTA IV pursuit FSM using fresh Syncer LOS reports,
    --    Vehicle Swap Stealth transitions, and Hidden Cooldown 1.75x boost.
    for i = 1, #wantedPlayers do
        local p = wantedPlayers[i]
        if isElement(p) and GtasaPoliceLogic.getWantedLevel(policeState, p) >= 1 then
            local extX, extY = nil, nil
            if getElementInterior(p) == 0 and getElementDimension(p) == 0 then
                if GtasaPoliceLogic.getLastKnownPosition(policeState, p) == nil then
                    initPlayerLkp(p, nowMs)
                end
                local px, py = getElementPosition(p)
                if type(px) == "number" and type(py) == "number" then
                    extX, extY = px, py
                end
            end

            local freshLOS, lastSightAt = hasFreshLOS(p, nowMs)
            local curVeh = getPedOccupiedVehicle(p)
            local validCurVeh = isElement(curVeh) and curVeh or nil
            local prevVeh = lastObservedPlayerVehicle[p]
            lastObservedPlayerVehicle[p] = validCurVeh

            local wasStealth = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, p)
            if freshLOS then
                if validCurVeh then
                    GtasaPoliceLogic.recordSeenVehicle(policeState, p, validCurVeh)
                end
            else
                if validCurVeh ~= nil and validCurVeh ~= prevVeh and not policeVehicles[validCurVeh] then
                    local activated, shouldNotify = GtasaPoliceLogic.tryActivateVehicleSwapStealth(
                        policeState, p, validCurVeh, false
                    )
                    if activated and shouldNotify then
                        outputChatBox(
                            "[Policia] Veiculo trocado fora de visao — deteccao reduzida.",
                            p, 120, 210, 240
                        )
                    end
                end
            end

            local preSnap = GtasaPoliceLogic.getPursuitStatusSnapshot(policeState, p, nowMs)
            local prevPhase = preSnap.phase
            local cdRate, cdBoosted = 1.0, false
            local playerSpeedKmh = nil
            local inAnyCone = false

            if prevPhase == "COOLDOWN" then
                playerSpeedKmh = computePlayerSpeedKmh(p)
                if not freshLOS then
                    local px, py = getElementPosition(p)
                    if type(px) == "number" and type(py) == "number" then
                        local cones = collectActivePoliceConesForPlayer(p)
                        local coneRange = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, p)
                            and GtasaPoliceData.VISION_RANGE_STEALTH
                            or GtasaPoliceData.VISION_RANGE_NORMAL
                        inAnyCone = GtasaPoliceLogic.isPlayerInsideAnyPoliceCone(px, py, cones, coneRange)
                    end
                end
                cdRate, cdBoosted = GtasaPoliceLogic.updateHiddenCooldownState(
                    policeState, p, freshLOS, inAnyCone, playerSpeedKmh, nowMs
                )
            end

            local cleared, newStars, status = GtasaPoliceLogic.updatePursuitPhase(
                policeState,
                p,
                freshLOS,
                extX,
                extY,
                nowMs,
                lastSightAt,
                {
                    cooldownRate = cdRate,
                    cooldownBoosted = cdBoosted,
                    seenVehicle = validCurVeh,
                }
            )
            if cleared then
                setPlayerWantedLevel(p, 0)
                losReports[p] = nil
                searchNodeHistory[p] = nil
                searchExtrapolationUsed[p] = nil
                lastObservedPlayerVehicle[p] = nil
                sendEvadeStatus(p, status, true)
                sendRadarStateToPlayer(p, status, true)
                outputChatBox("[Policia] Voce despistou a policia!", p, 100, 220, 120)
            else
                if newStars > 0 then
                    if prevPhase ~= "COOLDOWN" and status.phase == "COOLDOWN" then
                        -- Prime hiddenSinceMs immediately on COOLDOWN entry if already hidden & slow
                        playerSpeedKmh = playerSpeedKmh or computePlayerSpeedKmh(p)
                        local px, py = getElementPosition(p)
                        local cones = collectActivePoliceConesForPlayer(p)
                        local coneRange = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, p)
                            and GtasaPoliceData.VISION_RANGE_STEALTH
                            or GtasaPoliceData.VISION_RANGE_NORMAL
                        inAnyCone = (type(px) == "number" and type(py) == "number")
                            and GtasaPoliceLogic.isPlayerInsideAnyPoliceCone(px, py, cones, coneRange)
                            or false
                        GtasaPoliceLogic.updateHiddenCooldownState(
                            policeState, p, freshLOS, inAnyCone, playerSpeedKmh, nowMs
                        )
                    end
                    pursuitPhaseByTarget[p] = status.phase
                    pursuitStatusByTarget[p] = status
                    if status.phase == "ACTIVE_PURSUIT" then
                        searchNodeHistory[p] = nil
                        searchExtrapolationUsed[p] = nil
                    end
                    if GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, p) ~= wasStealth then
                        stealthDirtyTargets[p] = true
                    end
                end
                sendEvadeStatus(p, status)
            end
        end
    end

    -- 2. Re-collect exterior player positions (for despawn hysteresis) and exterior wanted players
    local allPlayerPos = collectAllPlayerPositions(nil)
    local extWantedPlayers, extWantedPosList = collectLiveWantedPlayers(true)

    -- Despawn empty stolen police cruisers >300m from all players
    cleanupStolenPoliceVehicles(allPlayerPos)

    -- Compute spatial clusters for exterior wanted players
    local clusters = computeWantedClusters(extWantedPlayers, extWantedPosList)

    -- 3. Update active police units: hysteresis despawn (300m ACTIVE / 340m SEARCH & COOLDOWN),
    --    clusterId re-binding, eligibleTargets refresh, phase sync, dismount/reboard
    local unitSnapshot = {}
    for _, unit in pairs(activeUnits) do
        unitSnapshot[#unitSnapshot + 1] = unit
    end
    table.sort(unitSnapshot, function(a, b)
        return (a.id or 0) < (b.id or 0)
    end)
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

            if #unit.peds == 0 then
                despawnUnit(unit)
            else
                local anchor = isElement(unit.vehicle) and unit.vehicle or unit.peds[1]
                local ux, uy = getElementPosition(anchor)
                local recycled = false
                if unit.pendingRecycle then
                    local farFromAll = GtasaPoliceLogic.shouldDespawnUnit(ux, uy, allPlayerPos, STUCK_RECYCLE_MIN_DIST)
                    local targetHasLOS = isElement(unit.target) and hasFreshLOS(unit.target, nowMs)
                    if farFromAll and not targetHasLOS then
                        despawnUnit(unit)
                        recycled = true
                    else
                        unit.pendingRecycle = false
                    end
                end

                if not recycled then
                    local curTargetPhase = isElement(unit.target) and pursuitPhaseByTarget[unit.target] or nil
                    local unitDespawnRadius = getPhaseDespawnRadius(curTargetPhase or unit.searchPhase)
                    if GtasaPoliceLogic.shouldDespawnUnit(ux, uy, allPlayerPos, unitDespawnRadius) then
                        despawnUnit(unit)
                    elseif #extWantedPosList == 0 then
                        setUnitIdle(unit, allPlayerPos)
                    else
                        local nearestCluster = findNearestCluster(ux, uy, clusters)
                        if nearestCluster and unit.clusterId ~= nearestCluster.id then
                            rebindUnitCluster(unit, nearestCluster.id)
                        end

                        local needSync = false
                        local targetInvalid = (unit.mode == "idle")
                            or (not isElement(unit.target))
                            or isPedDead(unit.target)
                            or (getElementInterior(unit.target) ~= 0)
                            or (GtasaPoliceLogic.getWantedLevel(policeState, unit.target) < 1)

                        if not targetInvalid and isElement(unit.target) then
                            local tx, ty = getElementPosition(unit.target)
                            if GtasaPoliceData.dist2D(ux, uy, tx, ty) > unitDespawnRadius then
                                targetInvalid = true
                            end
                        end

                        if targetInvalid then
                            local nearest = GtasaPoliceLogic.findNearestWanted(ux, uy, extWantedPosList)
                            local nearestPhase = nearest and pursuitPhaseByTarget[nearest.player] or "ACTIVE_PURSUIT"
                            local maxR = getPhaseDespawnRadius(nearestPhase)
                            if nearest and GtasaPoliceData.dist2D(ux, uy, nearest.x, nearest.y) <= maxR then
                                unit.mode = "chase"
                                unit.target = nearest.player
                                unit.searchPhase = nearestPhase
                                unit.searchTargetNode = nil
                                local previousStars = unit.stars or 0
                                unit.stars = nearest.stars
                                if unit.stars > previousStars then upgradeUnitWeapons(unit, unit.stars) end
                                unit.intercept = (nearest.stars >= 3)
                                unit.eligibleTargets = collectClusterEligibleTargets(nearestCluster, unit.target)
                                unit.waypointGoalX = nil
                                unit.waypointGoalY = nil
                                unit.waypointGoalZ = nil
                                needSync = true
                            else
                                setUnitIdle(unit, allPlayerPos)
                                needSync = false
                            end
                        elseif activeUnits[unit.id] then
                            local nextPhase = curTargetPhase or "ACTIVE_PURSUIT"
                            if unit.searchPhase ~= nextPhase then
                                unit.searchPhase = nextPhase
                                if nextPhase == "ACTIVE_PURSUIT" then
                                    unit.searchTargetNode = nil
                                    unit.forceReplan = true
                                end
                                needSync = true
                            end
                            local newEligible = collectClusterEligibleTargets(nearestCluster, unit.target)
                            if not sameElementList(unit.eligibleTargets, newEligible) then
                                unit.eligibleTargets = newEligible
                                needSync = true
                            end
                            local curTargetStars = GtasaPoliceLogic.getWantedLevel(policeState, unit.target)
                            if curTargetStars ~= unit.stars then
                                if curTargetStars > (unit.stars or 0) then upgradeUnitWeapons(unit, curTargetStars) end
                                unit.stars = curTargetStars
                                unit.intercept = (curTargetStars >= 3)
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
                                    local vehModel = (type(getElementModel) == "function"
                                        and getElementModel(veh)) or 596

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
                        end

                        if needSync and activeUnits[unit.id] then
                            dirtyUnits[unit] = true
                        end
                    end
                end
            end
        end
    end

    -- 3a. Distributed Search Zone sweeping, initial extrapolated LKP & tactical squad roles
    assignSearchNodesForTargets(unitSnapshot, pursuitStatusByTarget, nowMs, dirtyUnits)
    assignSquadRolesForTargets(unitSnapshot, pursuitPhaseByTarget, dirtyUnits, true)
    for targetP, _ in pairs(stealthDirtyTargets) do
        markUnitsDirtyForTarget(targetP, dirtyUnits)
    end

    -- 3b. Amortized vehicle pursuit A* waypoint refresh (max 3 units per 500ms tick via round-robin cursor)
    if isResourceAvailable("gtasa_nav") and #unitSnapshot > 0 then
        local count = #unitSnapshot
        local refreshesDone = 0
        local startCursor = waypointRefreshCursor % count
        local lastCheckedOffset = -1

        for offset = 0, count - 1 do
            if refreshesDone >= MAX_ASTAR_REFRESHES_PER_TICK then
                break
            end
            local idx = ((startCursor + offset) % count) + 1
            local unit = unitSnapshot[idx]
            if activeUnits[unit.id]
                and not unit.despawning
                and unit.mode ~= "idle"
                and isElement(unit.target)
                and not isPedDead(unit.target)
                and unitHasOccupiedVehicle(unit)
            then
                local wantReplan = (unit.forceReplan == true)
                local periodicDue = (nowMs - (unit.lastInterceptAt or 0)) >= GtasaPoliceData.INTERCEPT_REFRESH_MS
                if wantReplan or periodicDue then
                    local tx, ty, tz = resolveUnitWaypointTarget(unit, nowMs)
                    if type(tx) == "number" and type(ty) == "number" then
                        local hasWaypoints = (type(unit.waypoints) == "table" and #unit.waypoints > 0)
                        local goalMoved = (type(unit.waypointGoalX) ~= "number"
                            or type(unit.waypointGoalY) ~= "number")
                            or (
                                GtasaPoliceData.dist2D(unit.waypointGoalX, unit.waypointGoalY, tx, ty)
                                > WAYPOINT_GOAL_MOVE_THRESHOLD
                            )

                        if wantReplan or (not hasWaypoints) or goalMoved or (unit.isPartialPath == true) then
                            local vx, vy, vz = getElementPosition(unit.vehicle)
                            local startNode = exports.gtasa_nav:findNearestNode("vehicle", vx, vy, vz, 150)
                            unit.lastInterceptAt = nowMs
                            unit.forceReplan = false
                            refreshesDone = refreshesDone + 1
                            lastCheckedOffset = offset

                            if startNode then
                                if unit.searchPhase == "COOLDOWN" then
                                    local patrolWps, patrolPrevId = buildCooldownPatrolRoute(
                                        startNode, nil, nil, COOLDOWN_PATROL_STEPS
                                    )
                                    if #patrolWps > 0 then
                                        local endNode = patrolWps[#patrolWps]
                                        unit.waypoints = patrolWps
                                        unit.searchTargetNode = {
                                            id = endNode.id,
                                            x = endNode.x,
                                            y = endNode.y,
                                            z = endNode.z,
                                        }
                                        unit.patrolPrevNodeId = patrolPrevId
                                        unit.isPartialPath = false
                                        unit.waypointGoalX = endNode.x
                                        unit.waypointGoalY = endNode.y
                                        unit.waypointGoalZ = endNode.z
                                        dirtyUnits[unit] = true
                                    end
                                else
                                    local newWps, newIsPartial = computeInterceptWaypoints(
                                        startNode.id, tx, ty, tonumber(tz) or 0
                                    )
                                    unit.isPartialPath = (newIsPartial == true)
                                    unit.waypointGoalX = tx
                                    unit.waypointGoalY = ty
                                    unit.waypointGoalZ = tonumber(tz) or 0
                                    if wantReplan or not sameWaypoints(unit.waypoints, newWps) then
                                        unit.waypoints = newWps
                                        dirtyUnits[unit] = true
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if lastCheckedOffset >= 0 then
            waypointRefreshCursor = (startCursor + lastCheckedOffset + 1) % count
        end
    end

    -- 4. Spawn new police units per cluster with phase-specific hysteresis:
    --    ACTIVE_PURSUIT: 90-170m around cluster (prefer outside <140m frontal cone)
    --    SEARCH: rim of LKP Search Zone (0.75R..1.15R, 110..250m from players)
    --    COOLDOWN: COOLDOWN_SCOUT (max 1 unit ahead 160..230m when 0 police within 260m)
    local newlySpawnedUnits = {}
    if #extWantedPlayers > 0 and isResourceAvailable("gtasa_nav") and #clusters > 0 then
        local allVehPos = collectAllVehiclePositions()

        for cIdx = 1, #clusters do
            local cluster = clusters[cIdx]
            local activeTargets = {}
            local searchTargets = {}
            local cooldownTargets = {}
            local clusterTargets = collectClusterEligibleTargets(cluster, nil)
            for mIdx = 1, #clusterTargets do
                local p = clusterTargets[mIdx]
                local ph = pursuitPhaseByTarget[p] or "ACTIVE_PURSUIT"
                if ph == "ACTIVE_PURSUIT" then
                    activeTargets[#activeTargets + 1] = p
                elseif ph == "SEARCH" then
                    searchTargets[#searchTargets + 1] = p
                else
                    cooldownTargets[#cooldownTargets + 1] = p
                end
            end

            local clusterPhase
            local spawnTargets
            if #activeTargets > 0 then
                clusterPhase = "ACTIVE_PURSUIT"
                spawnTargets = activeTargets
            elseif #searchTargets > 0 then
                clusterPhase = "SEARCH"
                spawnTargets = searchTargets
            else
                clusterPhase = "COOLDOWN"
                spawnTargets = cooldownTargets
            end

            local maxStars = 0
            for mIdx = 1, #spawnTargets do
                local p = spawnTargets[mIdx]
                local s = GtasaPoliceLogic.getWantedLevel(policeState, p)
                if s > maxStars then
                    maxStars = s
                end
            end

            if maxStars >= 1 and #spawnTargets > 0 then
                local anchorX, anchorY, anchorZ = cluster.cx, cluster.cy, cluster.cz or 0
                local searchRadius = nil
                local primaryCooldownTarget = nil
                if clusterPhase == "SEARCH" then
                    local primarySearchTarget = pickBalancedTargetForCluster(cluster, searchTargets)
                        or searchTargets[1]
                    local st = pursuitStatusByTarget[primarySearchTarget]
                    local lkpX, lkpY, lkpZ = GtasaPoliceLogic.getLastKnownPosition(policeState, primarySearchTarget)
                    if type(st) == "table" and type(st.searchCenterX) == "number"
                        and type(st.searchCenterY) == "number"
                    then
                        anchorX = st.searchCenterX
                        anchorY = st.searchCenterY
                        anchorZ = lkpZ or anchorZ
                        searchRadius = st.searchRadius
                    elseif type(lkpX) == "number" and type(lkpY) == "number" then
                        anchorX, anchorY, anchorZ = lkpX, lkpY, lkpZ or anchorZ
                    end
                    if not searchRadius then
                        local pStars = GtasaPoliceLogic.getWantedLevel(policeState, primarySearchTarget)
                        searchRadius = (GtasaPoliceData.SEARCH_ZONE_RADIUS
                            and GtasaPoliceData.SEARCH_ZONE_RADIUS[pStars]) or 320
                    end
                elseif clusterPhase == "COOLDOWN" then
                    primaryCooldownTarget = pickBalancedTargetForCluster(cluster, cooldownTargets)
                        or cooldownTargets[1]
                    if isElement(primaryCooldownTarget) then
                        local px, py, pz = getElementPosition(primaryCooldownTarget)
                        if type(px) == "number" and type(py) == "number" then
                            local pVeh = getPedOccupiedVehicle(primaryCooldownTarget)
                            local pRef = isElement(pVeh) and pVeh or primaryCooldownTarget
                            local pvx, pvy = getElementVelocity(pRef)
                            local _, _, prz = getElementRotation(pRef)
                            anchorX, anchorY = GtasaPoliceLogic.computeCooldownScoutAnchor(px, py, pvx, pvy, prz)
                            anchorZ = tonumber(pz) or anchorZ
                        end
                    end
                end

                local region = getRegionAtPos(anchorX, anchorY, anchorZ)
                local profile = GtasaPoliceLogic.getEscalationProfile(maxStars, region, config.enable_army_rhino)
                if profile then
                    local spawnPolicy = GtasaPoliceLogic.getPoliceSpawnPolicy(
                        clusterPhase, profile.maxVehicles, searchRadius
                    )
                    if spawnPolicy.allowSpawn then
                        local activeInCluster
                        if spawnPolicy.isCooldownScout then
                            activeInCluster = countUnitsNearCluster(
                                cluster, GtasaPoliceData.COOLDOWN_SCOUT_CHECK_RADIUS or 260
                            )
                        else
                            activeInCluster = countUnitsInCluster(
                                cluster, spawnPolicy.despawnRadius, anchorX, anchorY
                            )
                        end
                        local needed = spawnPolicy.maxVehicles - activeInCluster
                        if needed > 0 then
                            local candidates
                            local frontalConeDist = GtasaPoliceData.SPAWN_FRONTAL_CONE_DIST
                            if spawnPolicy.isCooldownScout then
                                candidates = collectCooldownScoutCandidates(primaryCooldownTarget, spawnPolicy)
                                frontalConeDist = nil
                            else
                                local ringLimit = spawnPolicy.maxPlayerDistance
                                    and math.max(needed * 8, 48)
                                    or math.max(needed * 4, 24)
                                candidates = exports.gtasa_nav:getNodesInRing(
                                    "vehicle",
                                    anchorX,
                                    anchorY,
                                    anchorZ,
                                    spawnPolicy.minRadius,
                                    spawnPolicy.maxRadius,
                                    ringLimit
                                )
                            end
                            local spawnTargetPos = nil
                            if spawnPolicy.maxPlayerDistance then
                                spawnTargetPos = {}
                                for tIdx = 1, #spawnTargets do
                                    local tp = spawnTargets[tIdx]
                                    if isElement(tp) then
                                        local tpx, tpy = getElementPosition(tp)
                                        spawnTargetPos[#spawnTargetPos + 1] = { x = tpx, y = tpy }
                                    end
                                end
                            end
                            if type(candidates) == "table" and #candidates > 0 then
                                for _ = 1, needed do
                                    spawnPickCursor = spawnPickCursor + 1
                                    local node = GtasaPoliceLogic.pickSpawnNode(
                                        candidates,
                                        allVehPos,
                                        allPlayerPos,
                                        spawnPolicy.minPlayerDistance,
                                        GtasaPoliceData.MIN_SPAWN_SEPARATION,
                                        spawnPickCursor,
                                        frontalConeDist,
                                        spawnPolicy.maxPlayerDistance,
                                        spawnTargetPos
                                    )
                                    if not node then
                                        break
                                    end
                                    local chosenTarget = pickBalancedTargetForCluster(cluster, spawnTargets)
                                    local searchOpts = {
                                        phase = clusterPhase,
                                        deferWaypoints = true,
                                    }
                                    if clusterPhase == "SEARCH" then
                                        searchOpts.searchNode = pickSearchNodeForNewUnit(
                                            chosenTarget, pursuitStatusByTarget[chosenTarget], nowMs
                                        )
                                    elseif clusterPhase == "COOLDOWN" then
                                        local patrolWps, patrolPrevId = buildCooldownPatrolRoute(
                                            node, nil, nil, COOLDOWN_PATROL_STEPS
                                        )
                                        searchOpts.isCooldownScout = true
                                        searchOpts.patrolPrevNodeId = patrolPrevId
                                        if #patrolWps > 0 then
                                            searchOpts.waypoints = patrolWps
                                            searchOpts.searchNode = patrolWps[#patrolWps]
                                            searchOpts.deferWaypoints = false
                                        else
                                            searchOpts.searchNode = {
                                                id = node.id,
                                                x = node.x,
                                                y = node.y,
                                                z = tonumber(node.z) or 0,
                                            }
                                        end
                                    end
                                    local spawned = spawnPoliceUnit(
                                        cluster,
                                        node,
                                        profile,
                                        chosenTarget,
                                        clusterTargets,
                                        true,
                                        searchOpts
                                    )
                                    if not spawned then
                                        break
                                    end
                                    dirtyUnits[spawned] = true
                                    newlySpawnedUnits[#newlySpawnedUnits + 1] = spawned
                                    allVehPos[#allVehPos + 1] = { x = node.x, y = node.y }
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 4b. Assign squad roles including newly spawned units and compute their initial role-aware waypoints once
    if #newlySpawnedUnits > 0 then
        local allActiveSnapshot = {}
        for _, u in pairs(activeUnits) do
            if not u.despawning then
                allActiveSnapshot[#allActiveSnapshot + 1] = u
            end
        end
        table.sort(allActiveSnapshot, function(a, b)
            return (a.id or 0) < (b.id or 0)
        end)
        assignSquadRolesForTargets(allActiveSnapshot, pursuitPhaseByTarget, dirtyUnits, false)

        if isResourceAvailable("gtasa_nav") then
            for i = 1, #newlySpawnedUnits do
                local u = newlySpawnedUnits[i]
                if activeUnits[u.id]
                    and not u.despawning
                    and u.spawnNodeId ~= nil
                    and (type(u.waypoints) ~= "table" or #u.waypoints == 0)
                then
                    local tx, ty, tz = resolveUnitWaypointTarget(u, nowMs)
                    if type(tx) == "number" and type(ty) == "number" then
                        local wps, isPartial = computeInterceptWaypoints(u.spawnNodeId, tx, ty, tonumber(tz) or 0)
                        u.waypoints = wps
                        u.isPartialPath = (isPartial == true)
                        u.waypointGoalX = tx
                        u.waypointGoalY = ty
                        u.waypointGoalZ = tonumber(tz) or 0
                        u.lastInterceptAt = nowMs
                    end
                end
            end
        end
    end

    -- 5. Compute global server-side shooter budget per target and sync state changes
    updateGlobalShooterBudgets(dirtyUnits)

    -- 6. Transmit tactical radar state only to wanted players (>= 1*)
    for p, status in pairs(pursuitStatusByTarget) do
        if isElement(p) and GtasaPoliceLogic.getWantedLevel(policeState, p) >= 1 then
            sendRadarStateToPlayer(p, status, false)
        end
    end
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
    local previousStars = GtasaPoliceLogic.getWantedLevel(policeState, player)
    local wasStealth = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, player)
    local nowMs = getTickCount()
    local lkp = (type(stars) == "number" and stars > 0) and getPlayerExteriorLkp(player) or nil
    local ok, curStars = GtasaPoliceLogic.setWantedLevel(policeState, player, stars, nowMs, lkp)
    if not ok then
        return false, curStars
    end
    setPlayerWantedLevel(player, curStars)
    searchNodeHistory[player] = nil
    searchExtrapolationUsed[player] = nil
    if curStars == 0 then
        losReports[player] = nil
        lastObservedPlayerVehicle[player] = nil
        local clearStatus = { stars = 0, phase = "clear", remainingSec = 0, cooldownBoosted = false }
        if previousStars > 0 then
            sendEvadeStatus(player, clearStatus, true)
        end
        sendRadarStateToPlayer(player, clearStatus, false)
        cleanupOrphanUnits(player, false)
    else
        local curVeh = getPedOccupiedVehicle(player)
        lastObservedPlayerVehicle[player] = isElement(curVeh) and curVeh or nil
        if wasStealth then
            syncUnitsForTargetStealthChange(player)
        end
    end
    return true, curStars
end

function addCrime(player, crimeType, _metadata)
    if not isElement(player) or getElementType(player) ~= "player" then
        return 0, false
    end
    local wasStealth = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, player)
    local nowMs = getTickCount()
    local lkp = getPlayerExteriorLkp(player)
    local newStars, changed, err = GtasaPoliceLogic.addCrime(policeState, player, crimeType, nowMs, lkp)
    if err == "unknown_crime" then
        return newStars, false
    end
    if err == "cooldown" then
        if wasStealth then
            local curVeh = getPedOccupiedVehicle(player)
            local validVeh = isElement(curVeh) and curVeh or nil
            GtasaPoliceLogic.clearVehicleSwapStealth(policeState, player, validVeh)
            lastObservedPlayerVehicle[player] = validVeh
            syncUnitsForTargetStealthChange(player)
            sendEvadeStatus(player, GtasaPoliceLogic.getPursuitStatusSnapshot(policeState, player, nowMs), true)
        end
        return newStars, false
    end

    setPlayerWantedLevel(player, newStars)
    searchNodeHistory[player] = nil
    searchExtrapolationUsed[player] = nil
    local curVeh = getPedOccupiedVehicle(player)
    lastObservedPlayerVehicle[player] = isElement(curVeh) and curVeh or nil
    if wasStealth then
        syncUnitsForTargetStealthChange(player)
    end

    -- Accomplice propagation for vehicle occupants on crime
    if newStars > 0 then
        local veh = curVeh
        if isElement(veh) then
            local occupants = collectVehiclePlayerOccupants(veh)
            local affected = GtasaPoliceLogic.propagateCrimeToVehicleOccupants(
                policeState,
                player,
                occupants,
                nowMs,
                lkp
            )
            for i = 1, #affected do
                local item = affected[i]
                if isElement(item.playerId) then
                    setPlayerWantedLevel(item.playerId, item.newStars)
                    searchNodeHistory[item.playerId] = nil
                    searchExtrapolationUsed[item.playerId] = nil
                    addVehicleAccompliceToUnits(veh, item.playerId)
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
    searchNodeHistory[player] = nil
    searchExtrapolationUsed[player] = nil
    lastObservedPlayerVehicle[player] = nil
    setPlayerWantedLevel(player, 0)
    local clearStatus = { stars = 0, phase = "clear", remainingSec = 0, cooldownBoosted = false }
    if hadStars then
        sendEvadeStatus(player, clearStatus, true)
    end
    sendRadarStateToPlayer(player, clearStatus, false)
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
    elseif key == "police_radar_cones" then
        config.police_radar_cones = (newValue == true)
        broadcastRadarStateToWanted()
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
        nowMs,
        getPlayerExteriorLkp(player)
    )
    if elevated then
        setPlayerWantedLevel(player, newStars)
        searchNodeHistory[player] = nil
        searchExtrapolationUsed[player] = nil
        addVehicleAccompliceToUnits(vehicle, player)
        outputChatBox(
            "[Policia] Voce agora e cumplice de um procurado (" .. tostring(newStars) .. " estrelas)!",
            player,
            240,
            120,
            80
        )
    end

    local isCarjacking = (seat == 0 and isElement(jacked) and getElementType(jacked) == "ped")
    if isCarjacking then
        addCrime(player, "carjacking")
    end

    lastObservedPlayerVehicle[player] = vehicle

    -- Wave 3: Vehicle Swap Stealth when entering a different non-police vehicle out of LOS
    if not elevated and not polUnit and not isCarjacking
        and GtasaPoliceLogic.getWantedLevel(policeState, player) >= 1
    then
        local hasLOS = hasFreshLOS(player, nowMs)
        local activated, shouldNotify = GtasaPoliceLogic.tryActivateVehicleSwapStealth(
            policeState, player, vehicle, hasLOS
        )
        if activated then
            if shouldNotify then
                outputChatBox(
                    "[Policia] Veiculo trocado fora de visao — deteccao reduzida.",
                    player, 120, 210, 240
                )
            end
            syncUnitsForTargetStealthChange(player)
            sendEvadeStatus(player, GtasaPoliceLogic.getPursuitStatusSnapshot(policeState, player, nowMs), true)
        end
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

local function handleRequestEvadeStatus()
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" then return end
    local nowMs = getTickCount()
    local previousMs = evadeStatusRequestThrottle[player]
    if previousMs and (nowMs - previousMs) < 1000 then return end
    evadeStatusRequestThrottle[player] = nowMs

    if GtasaPoliceLogic.getWantedLevel(policeState, player) < 1 then return end
    local snapshot = playerEvadeStatusCache[player]
        or GtasaPoliceLogic.getPursuitStatusSnapshot(policeState, player, nowMs)
    triggerClientEvent(player, "gtasa:police:evadeStatus", resourceRoot, normalizeEvadeStatus(snapshot))
    sendRadarStateToPlayer(player, snapshot, true)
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
            local expTs = lastExplosiveFireAt[p]
            local recentShot = (shotTs ~= nil and (nowMs - shotTs) <= GtasaPoliceData.VEHICLE_ATTACK_WINDOW_MS)
            local recentExp = (expTs ~= nil and (nowMs - expTs) <= GtasaPoliceData.VEHICLE_ATTACK_WINDOW_MS)
            if recentShot or recentExp then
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

    if #unit.peds == 0 then
        despawnUnit(unit)
    end
end

local function handlePlayerQuit()
    local player = source
    if not isElement(player) then
        return
    end
    GtasaPoliceLogic.clearPlayer(policeState, player)
    playerEvadeStatusCache[player] = nil
    evadeStatusRequestThrottle[player] = nil
    playerRadarActive[player] = nil
    searchNodeHistory[player] = nil
    searchExtrapolationUsed[player] = nil
    lastObservedPlayerVehicle[player] = nil
    losReports[player] = nil
    losThrottle[player] = nil
    clearTargetFromLosThrottle(player)
    shotThrottle[player] = nil
    explosiveFireThrottle[player] = nil
    explosionThrottle[player] = nil
    vehicleDamageThrottle[player] = nil
    pedAssaultThrottle[player] = nil
    lastPlayerShotAt[player] = nil
    lastExplosiveFireAt[player] = nil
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
    for p, veh in pairs(lastObservedPlayerVehicle) do
        if veh == elem then
            lastObservedPlayerVehicle[p] = nil
        end
    end
    if type(policeState) == "table" and type(policeState.players) == "table" then
        for _, rec in pairs(policeState.players) do
            if rec.lastSeenVehicle == elem then
                rec.lastSeenVehicle = nil
            end
        end
    end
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
        if #vehUnit.peds == 0 then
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
    if not isPedSyncedByClient(copPed, unit, sender) then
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

    local isSwapStealth = GtasaPoliceLogic.isVehicleSwapStealthActive(policeState, targetPlayer)
    local visible = (hasLOS == true)
    if visible then
        local sameSpace = (getElementInterior(copPed) == getElementInterior(targetPlayer))
            and (getElementDimension(copPed) == getElementDimension(targetPlayer))
        if not sameSpace then
            visible = false
        else
            local cx, cy, cz = getElementPosition(copPed)
            local tx, ty, tz = getElementPosition(targetPlayer)
            local maxDist = isSwapStealth
                and (GtasaPoliceData.VISION_RANGE_STEALTH or 40.0)
                or GtasaPoliceData.POLICE_DETECTION_RADIUS
            if GtasaPoliceData.dist3D(cx, cy, cz, tx, ty, tz) > maxDist then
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
    if visible and policeState.players[targetPlayer] then
        local tx, ty, tz = getElementPosition(targetPlayer)
        local targetVeh = getPedOccupiedVehicle(targetPlayer)
        local validVeh = isElement(targetVeh) and targetVeh or nil
        local velRef = validVeh or targetPlayer
        local tvx, tvy = getElementVelocity(velRef)
        local mps = GtasaPoliceData.MTA_VEL_TO_MPS or 50.0
        GtasaPoliceLogic.updateLastKnownPosition(
            policeState, targetPlayer, tx, ty, tz, nowMs,
            (tonumber(tvx) or 0) * mps,
            (tonumber(tvy) or 0) * mps
        )
        if isSwapStealth then
            GtasaPoliceLogic.clearVehicleSwapStealth(policeState, targetPlayer, validVeh)
            syncUnitsForTargetStealthChange(targetPlayer)
            sendEvadeStatus(
                targetPlayer,
                GtasaPoliceLogic.getPursuitStatusSnapshot(policeState, targetPlayer, nowMs),
                true
            )
        elseif validVeh ~= nil then
            GtasaPoliceLogic.recordSeenVehicle(policeState, targetPlayer, validVeh)
        end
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

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function handleReportExplosiveFire()
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return
    end
    local nowMs = getTickCount()
    local prevTs = explosiveFireThrottle[player]
    if prevTs ~= nil and (nowMs - prevTs) < EXPLOSIVE_FIRE_THROTTLE_MS then
        return
    end
    explosiveFireThrottle[player] = nowMs
    lastExplosiveFireAt[player] = nowMs
end

local function handleReportPublicShot(isExplosion, ex, ey, ez, explosionType)
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return
    end
    local nowMs = getTickCount()

    if isExplosion == true then
        local prevExpTs = explosionThrottle[player]
        local expThrottleMs = GtasaPoliceData.PUBLIC_EXPLOSION_THROTTLE_MS or GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS
        if prevExpTs ~= nil and (nowMs - prevExpTs) < expThrottleMs then
            return
        end

        if ex ~= nil or ey ~= nil or ez ~= nil then
            if not isFiniteNumber(ex) or not isFiniteNumber(ey) or not isFiniteNumber(ez) then
                return
            end
            local px, py, pz = getElementPosition(player)
            local maxDist = GtasaPoliceData.EXPLOSION_REPORT_MAX_DIST or 120.0
            if GtasaPoliceData.dist3D(px, py, pz, ex, ey, ez) > maxDist then
                return
            end
        end

        local expTypeNum = tonumber(explosionType)
        local vehExpTypes = GtasaPoliceData.VEHICLE_EXPLOSION_TYPES
        if expTypeNum ~= nil and type(vehExpTypes) == "table" and vehExpTypes[expTypeNum] == true then
            local recentWindow = GtasaPoliceData.EXPLOSION_VEHICLE_RECENT_SHOT_MS or 3000
            local lastExpFire = lastExplosiveFireAt[player]
            if lastExpFire == nil or (nowMs - lastExpFire) > recentWindow then
                return
            end
        end

        explosionThrottle[player] = nowMs
        if getElementInterior(player) == 0 or hasNearbyWitnessPed(player) then
            addCrime(player, "explosion")
        end
        return
    end

    lastPlayerShotAt[player] = nowMs
    local prevTs = shotThrottle[player]
    if prevTs ~= nil and (nowMs - prevTs) < GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS then
        return
    end
    shotThrottle[player] = nowMs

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

local function handleReportStuckReplan(copPed)
    local sender = client
    if not isElement(sender) or getElementType(sender) ~= "player" then
        return
    end
    local unit = policePeds[copPed]
    if not isElement(copPed) or not unit or unit.despawning or isPedDead(copPed) then
        return
    end
    if not isPedSyncedByClient(copPed, unit, sender) then
        outputDebugString("[gtasa_police] reportStuckReplan rejeitado: client ~= syncer do policial/viatura.", 2)
        return
    end

    local nowMs = getTickCount()
    local prevTs = stuckReplanThrottle[unit.id]
    if prevTs ~= nil and (nowMs - prevTs) < STUCK_REPLAN_THROTTLE_MS then
        return
    end
    stuckReplanThrottle[unit.id] = nowMs

    unit.forceReplan = true

    local anchor = isElement(unit.vehicle) and unit.vehicle or copPed
    if isElement(anchor) then
        local ux, uy = getElementPosition(anchor)
        local allPlayerPos = collectAllPlayerPositions(nil)
        local farFromAll = GtasaPoliceLogic.shouldDespawnUnit(ux, uy, allPlayerPos, STUCK_RECYCLE_MIN_DIST)
        local targetHasLOS = isElement(unit.target) and hasFreshLOS(unit.target, nowMs)
        if farFromAll and not targetHasLOS then
            unit.pendingRecycle = true
        end
    end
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
        end
    end

    policeState = GtasaPoliceLogic.createState()
    activeUnits = {}
    policeVehicles = {}
    policePeds = {}
    vehicleLastAttacker = {}
    lastPlayerShotAt = {}
    lastExplosiveFireAt = {}
    losReports = {}
    losThrottle = {}
    shotThrottle = {}
    explosiveFireThrottle = {}
    explosionThrottle = {}
    vehicleDamageThrottle = {}
    pedAssaultThrottle = {}
    stuckReplanThrottle = {}
    waypointRefreshCursor = 0
    playerEvadeStatusCache = {}
    evadeStatusRequestThrottle = {}
    playerRadarActive = {}
    searchNodeHistory = {}
    searchExtrapolationUsed = {}
    lastObservedPlayerVehicle = {}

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
        removeEventHandler("gtasa:police:reportExplosiveFire", resourceRoot, handleReportExplosiveFire)
        removeEventHandler("gtasa:police:reportVehicleDamage", resourceRoot, handleReportVehicleDamage)
        removeEventHandler("gtasa:police:reportPedAssault", resourceRoot, handleReportPedAssault)
        removeEventHandler("gtasa:police:reportStuckReplan", resourceRoot, handleReportStuckReplan)
        removeEventHandler("gtasa:police:requestEvadeStatus", resourceRoot, handleRequestEvadeStatus)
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
addEventHandler("gtasa:police:reportExplosiveFire", resourceRoot, handleReportExplosiveFire)
addEventHandler("gtasa:police:reportVehicleDamage", resourceRoot, handleReportVehicleDamage)
addEventHandler("gtasa:police:reportPedAssault", resourceRoot, handleReportPedAssault)
addEventHandler("gtasa:police:reportStuckReplan", resourceRoot, handleReportStuckReplan)
addEventHandler("gtasa:police:requestEvadeStatus", resourceRoot, handleRequestEvadeStatus)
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
