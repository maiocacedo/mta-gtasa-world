-- luacheck: globals root resourceRoot resource exports source client
-- luacheck: globals isElement getElementType getElementsByType getElementPosition getElementRotation
-- luacheck: globals getElementVelocity setElementVelocity
-- luacheck: globals getElementSyncer isPedDead createVehicle createPed destroyElement setElementHealth
-- luacheck: globals warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle getVehicleOccupants
-- luacheck: globals addEvent addEventHandler triggerClientEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals getResourceFromName getResourceState outputDebugString
-- luacheck: globals GtasaTrafficData GtasaTrafficLogic
-- luacheck: globals getActiveTrafficCount isTrafficVehicle isTrafficPed despawnTrafficEntity
-- Server MTA:SA 1.6.0 adapter for gtasa_traffic (strict Lua 5.1.5, <oop>false</oop>)

local TRAFFIC_BASE = "resources/[gtasa-world]/gtasa_traffic/"
if not GtasaTrafficData then
    dofile(TRAFFIC_BASE .. "shared/g_traffic_data.lua")
end
if not GtasaTrafficLogic then
    dofile(TRAFFIC_BASE .. "server/s_traffic_logic.lua")
end

addEvent("gtasa:traffic:requestWaypoints", true)
addEvent("gtasa:traffic:reportStuck", true)
addEvent("gtasa:traffic:updateCameraYaw", true)
addEvent("gtasa:traffic:reportAlert", true)

local TICK_INTERVAL_MS = 1000
local WP_REQUEST_COOLDOWN_MS = 400
local STUCK_REPORT_COOLDOWN_MS = 2000
local STUCK_REPORT_MAX_DIST = 120.0
local CAMERA_YAW_THROTTLE_MS = 200
local CAMERA_YAW_TTL_MS = 5000
local PANIC_SYNC_REFRESH_MIN_MS = 1500
local SPAWN_Z_OFFSET = GtasaTrafficData.SPAWN_Z_OFFSET or 1.25

local config = {
    traffic_density = 1.0,
    angry_driver_chance = 0.30,
}

local nextUnitId = 0
local spawnPickCursor = 0
local activeUnits = {}         -- [unitId] = unit
local trafficVehicles = {}     -- [vehElem] = unit
local trafficPeds = {}         -- [pedElem] = unit
local promotedVehicles = {}    -- [vehElem] = true
local stuckReportByClient = {} -- [playerElem] = lastTickMs
local alertReportByClient = {} -- [playerElem] = { damage = ms, ambient = ms }
local playerCameraForward = {} -- [playerElem] = { fwdX, fwdY, atMs }
local tickTimer = nil

local function isResourceAvailable(resName)
    if not exports or not exports[resName] then
        return false
    end
    if type(getResourceFromName) == "function" then
        local res = getResourceFromName(resName)
        if not res then
            return false
        end
        if type(getResourceState) == "function" then
            return getResourceState(res) == "running"
        end
    end
    return true
end

local function refreshConfigFromCore()
    if not isResourceAvailable("gtasa_core") then
        return
    end
    local density = exports.gtasa_core:getConfig("traffic_density", config.traffic_density)
    if type(density) == "number" then
        config.traffic_density = GtasaTrafficData.clamp(density, 0, 1)
    end
    local angryChance = exports.gtasa_core:getConfig("angry_driver_chance", config.angry_driver_chance)
    if type(angryChance) == "number" then
        config.angry_driver_chance = GtasaTrafficData.clamp(angryChance, 0, 1)
    end
end

local function safeReserveSlot(category, entityType, clusterId, entityId, priority)
    if not isResourceAvailable("gtasa_core") then
        return true
    end
    local granted = exports.gtasa_core:reserveSlot(category, entityType, clusterId, entityId, priority)
    return granted == true
end

local function safeReleaseSlot(category, entityType, entityId)
    if not isResourceAvailable("gtasa_core") or entityId == nil then
        return false
    end
    return exports.gtasa_core:releaseSlot(category, entityType, entityId) == true
end

local function getRegionAtPos(x, y, z)
    if isResourceAvailable("gtasa_core") then
        local region = exports.gtasa_core:getRegionAt(x, y, z)
        if type(region) == "string" and region ~= "" then
            return region
        end
    end
    return "LS"
end

local function makeNavApi()
    if not isResourceAvailable("gtasa_nav") then
        return nil
    end
    return {
        getNodeById = function(nodeType, nodeId)
            return exports.gtasa_nav:getNodeById(nodeType, nodeId)
        end,
        getNextNode = function(nodeType, curId, prevId, heading, opts)
            return exports.gtasa_nav:getNextNode(nodeType, curId, prevId, heading, opts)
        end,
        findNearestNode = function(nodeType, x, y, z, maxRadius)
            return exports.gtasa_nav:findNearestNode(nodeType, x, y, z, maxRadius)
        end,
    }
end

local function copyWaypoints(wps)
    local out = {}
    if type(wps) ~= "table" then
        return out
    end
    for i = 1, #wps do
        local wp = wps[i]
        local wpId = wp.id ~= nil and wp.id or wp.nodeId
        out[i] = {
            id = wpId,
            nodeId = wp.nodeId ~= nil and wp.nodeId or wpId,
            x = wp.x,
            y = wp.y,
            z = wp.z,
            speed = wp.speed,
            lanes = wp.lanes,
            oneWay = wp.oneWay,
            tl = wp.tl,
        }
    end
    return out
end

local function buildSyncPayload(unit)
    return {
        ped = unit.ped,
        vehicle = unit.vehicle,
        mode = unit.mode,
        waypoints = copyWaypoints(unit.waypoints),
        target = unit.target,
        threatX = unit.threatX,
        threatY = unit.threatY,
    }
end

local function sendSyncState(unit, fallbackPlayer)
    if not unit or not isElement(unit.ped) then
        return false
    end
    local targetPlayer = getElementSyncer(unit.ped)
    if not isElement(targetPlayer) and isElement(unit.vehicle) then
        targetPlayer = getElementSyncer(unit.vehicle)
    end
    if not isElement(targetPlayer) and isElement(fallbackPlayer) then
        targetPlayer = fallbackPlayer
    end
    if not isElement(targetPlayer) or getElementType(targetPlayer) ~= "player" then
        return false
    end
    triggerClientEvent(targetPlayer, "gtasa:npcSyncState", resourceRoot, buildSyncPayload(unit))
    return true
end

local function hasPlayerOccupant(veh)
    if not isElement(veh) or type(getVehicleOccupants) ~= "function" then
        return false
    end
    local occupants = getVehicleOccupants(veh)
    if type(occupants) ~= "table" then
        return false
    end
    for _, occ in pairs(occupants) do
        if isElement(occ) and getElementType(occ) == "player" then
            return true
        end
    end
    return false
end

local function despawnUnit(unit)
    if not unit or unit.despawning then
        return false
    end
    unit.despawning = true

    local veh = unit.vehicle
    local ped = unit.ped
    local relVeh = unit.slotVehReserved == true
    local relPed = unit.slotPedReserved == true

    activeUnits[unit.id] = nil
    if veh ~= nil then
        trafficVehicles[veh] = nil
    end
    if ped ~= nil then
        trafficPeds[ped] = nil
    end

    unit.vehicle = nil
    unit.ped = nil
    unit.slotVehReserved = false
    unit.slotPedReserved = false

    if relVeh and veh ~= nil then
        safeReleaseSlot("traffic", "vehicle", veh)
    end
    if relPed and ped ~= nil then
        safeReleaseSlot("traffic", "ped", ped)
    end

    if isElement(ped) then
        destroyElement(ped)
    end
    if isElement(veh) then
        if hasPlayerOccupant(veh) then
            promotedVehicles[veh] = true
        else
            destroyElement(veh)
        end
    end

    return true
end

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function computePlayerForward(p, nowMs)
    local rec = playerCameraForward[p]
    if type(rec) == "table" and type(rec.atMs) == "number" and (nowMs - rec.atMs) <= CAMERA_YAW_TTL_MS then
        return rec.fwdX, rec.fwdY
    end

    local refElem = p
    if type(getPedOccupiedVehicle) == "function" then
        local occ = getPedOccupiedVehicle(p)
        if isElement(occ) then
            refElem = occ
        end
    end

    if type(getElementVelocity) == "function" then
        local vx, vy = getElementVelocity(refElem)
        if isFiniteNumber(vx) and isFiniteNumber(vy) then
            local spd = math.sqrt((vx * vx) + (vy * vy))
            if isFiniteNumber(spd) and spd > 0.04 then
                return vx / spd, vy / spd
            end
        end
    end

    local _, _, rz = getElementRotation(refElem)
    local rad = math.rad(isFiniteNumber(rz) and rz or 0)
    return -math.sin(rad), math.cos(rad)
end

local function collectPlayerPositions(players, nowMs)
    local list = {}
    local tick = nowMs or getTickCount()
    for i = 1, #players do
        local p = players[i]
        if isElement(p) then
            local px, py, pz = getElementPosition(p)
            if type(px) == "number" and type(py) == "number" then
                local fx, fy = computePlayerForward(p, tick)
                list[#list + 1] = {
                    player = p,
                    x = px,
                    y = py,
                    z = tonumber(pz) or 0,
                    fwdX = fx,
                    fwdY = fy,
                }
            end
        end
    end
    return list
end

local function collectActiveVehiclePositions()
    local list = {}
    local allVehs = getElementsByType("vehicle")
    for i = 1, #allVehs do
        local v = allVehs[i]
        if isElement(v) then
            local vx, vy = getElementPosition(v)
            if type(vx) == "number" and type(vy) == "number" then
                list[#list + 1] = { x = vx, y = vy }
            end
        end
    end
    return list
end

local function isPosNearCluster(x, y, cluster, radius)
    local members = type(cluster.players) == "table" and cluster.players or {}
    for i = 1, #members do
        local m = members[i]
        local mx = tonumber(m.x)
        local my = tonumber(m.y)
        if mx and my then
            local dx = x - mx
            local dy = y - my
            if math.sqrt((dx * dx) + (dy * dy)) <= radius then
                return true
            end
        end
    end
    if #members == 0 then
        local dx = x - (tonumber(cluster.cx) or 0)
        local dy = y - (tonumber(cluster.cy) or 0)
        if math.sqrt((dx * dx) + (dy * dy)) <= radius then
            return true
        end
    end
    return false
end

local function countTrafficInCluster(cluster)
    local count = 0
    local radius = GtasaTrafficData.DESPAWN_RADIUS
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and (unit.slotVehReserved or unit.slotPedReserved) then
            local anchor = isElement(unit.vehicle) and unit.vehicle or unit.ped
            if isElement(anchor) then
                local ax, ay = getElementPosition(anchor)
                if type(ax) == "number" and type(ay) == "number" then
                    if isPosNearCluster(ax, ay, cluster, radius) then
                        count = count + 1
                    end
                end
            end
        end
    end
    return count
end

local function getClusterDistanceSq(x, y, cluster)
    local members = type(cluster.players) == "table" and cluster.players or {}
    if #members > 0 then
        local bestSq = math.huge
        for i = 1, #members do
            local m = members[i]
            local mx = tonumber(m.x)
            local my = tonumber(m.y)
            if mx and my then
                local dx = x - mx
                local dy = y - my
                local dSq = (dx * dx) + (dy * dy)
                if dSq < bestSq then
                    bestSq = dSq
                end
            end
        end
        if bestSq < math.huge then
            return bestSq
        end
    end
    local dx = x - (tonumber(cluster.cx) or 0)
    local dy = y - (tonumber(cluster.cy) or 0)
    return (dx * dx) + (dy * dy)
end

local function findNearestCluster(x, y, clusters)
    local bestCluster = nil
    local bestDistSq = math.huge
    for i = 1, #clusters do
        local cluster = clusters[i]
        local dSq = getClusterDistanceSq(x, y, cluster)
        if dSq < bestDistSq then
            bestDistSq = dSq
            bestCluster = cluster
        end
    end
    return bestCluster
end

local function rebindTrafficClusters(clusters)
    if type(clusters) ~= "table" or #clusters == 0 then
        return
    end

    local toRebind = {}
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and (unit.slotVehReserved or unit.slotPedReserved) then
            local anchor = isElement(unit.vehicle) and unit.vehicle or unit.ped
            if isElement(anchor) then
                local ax, ay = getElementPosition(anchor)
                if type(ax) == "number" and type(ay) == "number" then
                    local nearestCluster = findNearestCluster(ax, ay, clusters)
                    if nearestCluster and unit.clusterId ~= nearestCluster.id then
                        toRebind[#toRebind + 1] = {
                            unit = unit,
                            targetClusterId = nearestCluster.id,
                            hadVeh = unit.slotVehReserved == true and isElement(unit.vehicle),
                            hadPed = unit.slotPedReserved == true and isElement(unit.ped),
                        }
                    end
                end
            end
        end
    end

    if #toRebind == 0 then
        return
    end

    -- Release all stale cluster slots first so two clusters swapping IDs never deadlock on capacity
    for i = 1, #toRebind do
        local item = toRebind[i]
        local unit = item.unit
        if item.hadVeh then
            unit.slotVehReserved = false
            safeReleaseSlot("traffic", "vehicle", unit.vehicle)
        end
        if item.hadPed then
            unit.slotPedReserved = false
            safeReleaseSlot("traffic", "ped", unit.ped)
        end
    end

    for i = 1, #toRebind do
        local item = toRebind[i]
        local unit = item.unit
        if activeUnits[unit.id] and not unit.despawning then
            local ok = true
            if item.hadVeh then
                if isElement(unit.vehicle)
                    and safeReserveSlot("traffic", "vehicle", item.targetClusterId, unit.vehicle, 1) then
                    unit.slotVehReserved = true
                else
                    ok = false
                end
            end
            if ok and item.hadPed then
                if isElement(unit.ped)
                    and safeReserveSlot("traffic", "ped", item.targetClusterId, unit.ped, 1) then
                    unit.slotPedReserved = true
                else
                    ok = false
                end
            end
            if ok then
                unit.clusterId = item.targetClusterId
            else
                despawnUnit(unit)
            end
        end
    end
end

local function hasTrafficPoolCapacity(clusterId)
    if not isResourceAvailable("gtasa_core") then
        return true
    end
    local usage = exports.gtasa_core:getPoolUsage(clusterId)
    if type(usage) ~= "table" then
        return true
    end
    local vehs = usage.vehicles
    if type(vehs) == "table" then
        if type(vehs.max) == "number" and type(vehs.total) == "number" and vehs.total >= vehs.max then
            return false
        end
        if type(vehs.traffic) == "number" and vehs.traffic >= GtasaTrafficData.MAX_TRAFFIC_PER_CLUSTER then
            return false
        end
    end
    local peds = usage.peds
    if type(peds) == "table" then
        if type(peds.max) == "number" and type(peds.total) == "number" and peds.total >= peds.max then
            return false
        end
        if type(peds.traffic) == "number" and peds.traffic >= GtasaTrafficData.MAX_TRAFFIC_PER_CLUSTER then
            return false
        end
    end
    return true
end

local function findNearestClusterPlayer(cluster, x, y)
    if type(cluster) ~= "table" or type(cluster.players) ~= "table" then
        return nil
    end
    local bestPlayer = nil
    local bestDist = math.huge
    for i = 1, #cluster.players do
        local entry = cluster.players[i]
        local p = entry.player or entry.id
        if isElement(p) and getElementType(p) == "player" then
            local dx = (tonumber(entry.x) or 0) - x
            local dy = (tonumber(entry.y) or 0) - y
            local d = math.sqrt((dx * dx) + (dy * dy))
            if d < bestDist then
                bestDist = d
                bestPlayer = p
            end
        end
    end
    return bestPlayer
end

local function extendUnitWaypoints(unit)
    local navApi = makeNavApi()
    if not navApi then
        return {}, unit.lastNodeId, unit.prevNodeId, unit.heading
    end

    local wps = unit.waypoints or {}
    local anchor = wps[#wps]
    local anchorId = anchor and anchor.id or unit.lastNodeId
    local prevId = unit.prevNodeId
    local heading = unit.heading

    if anchorId == nil and isElement(unit.vehicle) then
        local vx, vy, vz = getElementPosition(unit.vehicle)
        local nearest = navApi.findNearestNode("vehicle", vx, vy, vz, 60)
        if nearest then
            anchor = {
                id = nearest.id,
                nodeId = nearest.id,
                x = nearest.x,
                y = nearest.y,
                z = nearest.z,
                speed = nearest.speed or 1,
                lanes = nearest.edgeLanes or nearest.lanes or 1,
                oneWay = (nearest.oneWay == true or nearest.oneWay == 1),
                tl = nearest.tl or 0,
            }
            anchorId = nearest.id
            prevId = nil
        end
    end

    if anchorId == nil then
        return {}, unit.lastNodeId, unit.prevNodeId, unit.heading
    end

    if unit.mode == "panic" and isElement(unit.vehicle) then
        local vx, vy = getElementPosition(unit.vehicle)
        heading = GtasaTrafficLogic.computePanicPreferredHeading(vx, vy, unit.threatX, unit.threatY, heading)
    end

    local nextSlice = GtasaTrafficLogic.buildWaypointSlice(
        navApi,
        anchorId,
        prevId,
        heading,
        GtasaTrafficData.DEFAULT_WAYPOINT_COUNT
    )
    if #nextSlice == 0 then
        return {}, anchorId, prevId, heading
    end

    local combined = {}
    if anchor then
        local aId = anchor.id ~= nil and anchor.id or anchor.nodeId
        combined[1] = {
            id = aId,
            nodeId = anchor.nodeId ~= nil and anchor.nodeId or aId,
            x = anchor.x,
            y = anchor.y,
            z = anchor.z,
            speed = anchor.speed or 1,
            lanes = anchor.lanes,
            oneWay = anchor.oneWay,
            tl = anchor.tl or 0,
        }
    end
    for i = 1, #nextSlice do
        combined[#combined + 1] = nextSlice[i]
    end

    local lastWp = nextSlice[#nextSlice]
    local prevWp = (#nextSlice >= 2) and nextSlice[#nextSlice - 1] or anchor
    local newHeading = heading
    if prevWp and lastWp then
        newHeading = GtasaTrafficData.computeHeadingMTA(lastWp.x - prevWp.x, lastWp.y - prevWp.y)
    end
    return combined, lastWp.id, (prevWp and prevWp.id or prevId), newHeading
end

local function transitionAngryToFlee(unit, threatX, threatY, skipFallback)
    if not unit or unit.mode ~= "fight_melee" then
        return
    end
    local tx = threatX
    local ty = threatY
    if (tx == nil or ty == nil) and isElement(unit.ped) then
        local px, py = getElementPosition(unit.ped)
        tx = px
        ty = py
    end
    local prevTarget = unit.target
    unit.mode = "flee"
    unit.target = nil
    unit.expiresAt = nil
    unit.threatX = tx
    unit.threatY = ty
    unit.waypoints = {}
    local fallback = (not skipFallback and isElement(prevTarget)) and prevTarget or nil
    sendSyncState(unit, fallback)
end

local function triggerUnitPanic(unit, threatX, threatY, nowMs, fallbackPlayer, alwaysSync)
    if not unit or unit.despawning then
        return false
    end
    if unit.mode ~= "cruise" and unit.mode ~= "panic" then
        return false
    end
    if not isElement(unit.vehicle) or not isElement(unit.ped) or isPedDead(unit.ped) then
        return false
    end
    local wasPanic = (unit.mode == "panic")
    local durationMs = (GtasaTrafficData and GtasaTrafficData.PANIC_DURATION_MS) or 18000
    unit.mode = "panic"
    unit.threatX = threatX
    unit.threatY = threatY
    unit.panicExpiresAt = nowMs + durationMs

    local shouldSend = (not wasPanic)
        or (alwaysSync == true)
        or (unit.lastPanicSyncAt == nil)
        or ((nowMs - unit.lastPanicSyncAt) >= PANIC_SYNC_REFRESH_MIN_MS)
    if shouldSend then
        unit.lastPanicSyncAt = nowMs
        sendSyncState(unit, fallbackPlayer)
    end
    return true
end

local function spawnTrafficUnit(cluster, spawnNode, navApi)
    local x = tonumber(spawnNode.x) or 0
    local y = tonumber(spawnNode.y) or 0
    local z = tonumber(spawnNode.z) or 0
    local region = getRegionAtPos(x, y, z)

    local waypoints = {}
    if navApi then
        waypoints = GtasaTrafficLogic.buildWaypointSlice(
            navApi,
            spawnNode.id,
            nil,
            nil,
            GtasaTrafficData.DEFAULT_WAYPOINT_COUNT
        )
    end

    local spawnX = x
    local spawnY = y
    local heading = 0
    local pitchDeg, slopeDz = 0, 0
    if #waypoints >= 1 then
        local firstWp = waypoints[1]
        local firstNodeId = firstWp.nodeId or firstWp.id
        local firstNext = nil
        if navApi and type(navApi.getNodeById) == "function" and firstNodeId ~= nil then
            firstNext = navApi.getNodeById("vehicle", firstNodeId)
        end
        if type(firstNext) == "table" and type(firstNext.x) == "number" and type(firstNext.y) == "number" then
            local fnx = tonumber(firstNext.x)
            local fny = tonumber(firstNext.y)
            local wpX, wpY = GtasaTrafficData.computeRightLanePoint(
                x,
                y,
                fnx,
                fny,
                firstNext.edgeLanes or firstWp.lanes or firstNext.lanes,
                (firstNext.oneWay ~= nil) and firstNext.oneWay or firstWp.oneWay
            )
            spawnX = x + (wpX - fnx)
            spawnY = y + (wpY - fny)
        end
        heading = GtasaTrafficData.computeHeadingMTA(firstWp.x - spawnX, firstWp.y - spawnY)
        pitchDeg, slopeDz = GtasaTrafficData.computeRoadSlopePitch(
            spawnX,
            spawnY,
            z,
            firstWp.x,
            firstWp.y,
            firstWp.z
        )
    end

    if not hasTrafficPoolCapacity(cluster.id) then
        return nil
    end

    local vehModel = GtasaTrafficData.pickVehicleModel(region)
    local skinId = GtasaTrafficData.pickDriverSkin(region)
    local spawnZ = z + GtasaTrafficData.computeSpawnZOffset(SPAWN_Z_OFFSET, slopeDz)

    local veh = createVehicle(vehModel, spawnX, spawnY, spawnZ, pitchDeg, 0, heading)
    if not isElement(veh) then
        return nil
    end
    local ped = createPed(skinId, spawnX, spawnY, spawnZ, heading)
    if not isElement(ped) then
        destroyElement(veh)
        return nil
    end
    setElementHealth(ped, GtasaTrafficData.DRIVER_SPAWN_HEALTH)

    local vehGranted = safeReserveSlot("traffic", "vehicle", cluster.id, veh, 1)
    if not vehGranted then
        destroyElement(ped)
        destroyElement(veh)
        return nil
    end

    local pedGranted = safeReserveSlot("traffic", "ped", cluster.id, ped, 1)
    if not pedGranted then
        safeReleaseSlot("traffic", "vehicle", veh)
        destroyElement(ped)
        destroyElement(veh)
        return nil
    end

    warpPedIntoVehicle(ped, veh, 0)

    if #waypoints >= 1 and math.abs(slopeDz) <= 2.5 and type(setElementVelocity) == "function" then
        local speedUnits = (GtasaTrafficData.SPAWN_ROLLING_SPEED_KMH or 36.0) / 180.0
        local hRad = math.rad(heading)
        local pRad = math.rad(pitchDeg)
        local cp = math.cos(pRad)
        setElementVelocity(
            veh,
            (-math.sin(hRad)) * cp * speedUnits,
            math.cos(hRad) * cp * speedUnits,
            math.sin(pRad) * speedUnits
        )
    end

    local lastNodeId = spawnNode.id
    local prevNodeId = nil
    local lastHeading = heading
    if #waypoints >= 1 then
        lastNodeId = waypoints[#waypoints].id
        if #waypoints >= 2 then
            local prevWp = waypoints[#waypoints - 1]
            prevNodeId = prevWp.id
            lastHeading = GtasaTrafficData.computeHeadingMTA(
                waypoints[#waypoints].x - prevWp.x,
                waypoints[#waypoints].y - prevWp.y
            )
        else
            prevNodeId = spawnNode.id
        end
    end

    nextUnitId = nextUnitId + 1
    local unit = {
        id = nextUnitId,
        vehicle = veh,
        ped = ped,
        clusterId = cluster.id,
        region = region,
        mode = "cruise",
        waypoints = waypoints,
        lastNodeId = lastNodeId,
        prevNodeId = prevNodeId,
        heading = lastHeading,
        slotVehReserved = true,
        slotPedReserved = true,
        vehiclePromoted = false,
        target = nil,
        threatX = nil,
        threatY = nil,
        expiresAt = nil,
        panicExpiresAt = nil,
        lastPanicSyncAt = nil,
        maxDist = GtasaTrafficData.ANGRY_MAX_DIST,
        lastWpRequestAt = nil,
        lastStuckReportAt = nil,
        stuckProbe = nil,
        despawning = false,
    }

    activeUnits[unit.id] = unit
    trafficVehicles[veh] = unit
    trafficPeds[ped] = unit

    local fallbackPlayer = findNearestClusterPlayer(cluster, x, y)
    sendSyncState(unit, fallbackPlayer)
    return unit
end

local function trafficTick()
    local players = getElementsByType("player")
    local nowMs = getTickCount()
    local playerPosList = collectPlayerPositions(players, nowMs)

    -- 1. Despawn entities > 190m from ALL players and update angry ex-drivers
    local unitSnapshot = {}
    for _, unit in pairs(activeUnits) do
        unitSnapshot[#unitSnapshot + 1] = unit
    end

    for i = 1, #unitSnapshot do
        local unit = unitSnapshot[i]
        if activeUnits[unit.id] then
            local anchorElem = isElement(unit.vehicle) and unit.vehicle or unit.ped
            if not isElement(anchorElem) then
                despawnUnit(unit)
            else
                local ex, ey = getElementPosition(anchorElem)
                if GtasaTrafficLogic.shouldDespawn(ex, ey, playerPosList, GtasaTrafficData.DESPAWN_RADIUS) then
                    despawnUnit(unit)
                elseif unit.mode == "panic" then
                    if not isElement(unit.ped) or isPedDead(unit.ped) then
                        unit.mode = "dead"
                        unit.target = nil
                        unit.expiresAt = nil
                        unit.panicExpiresAt = nil
                        unit.lastPanicSyncAt = nil
                        unit.threatX = nil
                        unit.threatY = nil
                    elseif GtasaTrafficLogic.shouldEndVehiclePanic(unit, nowMs) then
                        unit.mode = "cruise"
                        unit.panicExpiresAt = nil
                        unit.lastPanicSyncAt = nil
                        unit.threatX = nil
                        unit.threatY = nil
                        sendSyncState(unit, nil)
                    end
                elseif unit.mode == "fight_melee" then
                    if not isElement(unit.ped) or isPedDead(unit.ped) then
                        unit.mode = "dead"
                        unit.target = nil
                        unit.expiresAt = nil
                    else
                        local target = unit.target
                        local targetAlive = isElement(target) and not isPedDead(target)
                        local tx, ty = nil, nil
                        if isElement(target) then
                            tx, ty = getElementPosition(target)
                        end
                        local px, py = getElementPosition(unit.ped)
                        if GtasaTrafficLogic.shouldEndAngryMelee(unit, px, py, tx, ty, targetAlive, nowMs) then
                            transitionAngryToFlee(unit, tx, ty)
                        end
                    end
                end
            end
        end
    end

    -- 1b. Clean up abandoned promoted vehicles (> 190m from ALL players and zero occupants)
    local promotedSnapshot = {}
    for veh, _ in pairs(promotedVehicles) do
        promotedSnapshot[#promotedSnapshot + 1] = veh
    end
    for i = 1, #promotedSnapshot do
        local veh = promotedSnapshot[i]
        if not isElement(veh) then
            promotedVehicles[veh] = nil
        else
            local occupants = getVehicleOccupants(veh)
            local hasOccupant = type(occupants) == "table" and next(occupants) ~= nil
            if not hasOccupant then
                local vx, vy = getElementPosition(veh)
                if GtasaTrafficLogic.shouldDespawn(vx, vy, playerPosList, GtasaTrafficData.DESPAWN_RADIUS) then
                    promotedVehicles[veh] = nil
                    destroyElement(veh)
                end
            end
        end
    end

    -- 2. Spawn new traffic per cluster up to target count
    if #playerPosList == 0 then
        return
    end
    local targetPerCluster = GtasaTrafficLogic.computeTargetCount(
        config.traffic_density,
        GtasaTrafficData.MAX_TRAFFIC_PER_CLUSTER
    )
    if targetPerCluster <= 0 then
        return
    end
    if not isResourceAvailable("gtasa_nav") then
        return
    end

    local clusters
    if isResourceAvailable("gtasa_core") then
        clusters = exports.gtasa_core:getSpatialClusters(players, GtasaTrafficData.CLUSTER_RADIUS)
    else
        clusters = {}
    end
    if type(clusters) ~= "table" or #clusters == 0 then
        return
    end

    rebindTrafficClusters(clusters)

    local navApi = makeNavApi()
    local activeVehPositions = collectActiveVehiclePositions()

    for cIdx = 1, #clusters do
        local cluster = clusters[cIdx]
        local activeInCluster = countTrafficInCluster(cluster)
        local needed = targetPerCluster - activeInCluster

        if needed > 0 and hasTrafficPoolCapacity(cluster.id) then
            local ringLimit = math.max(needed * 3, 64)
            local nearCandidates = exports.gtasa_nav:getNodesInRing(
                "vehicle",
                cluster.cx,
                cluster.cy,
                cluster.cz or 0,
                GtasaTrafficData.SPAWN_MIN_RADIUS,
                GtasaTrafficData.SPAWN_FOV_MIN_RADIUS,
                ringLimit
            )
            local farCandidates = exports.gtasa_nav:getNodesInRing(
                "vehicle",
                cluster.cx,
                cluster.cy,
                cluster.cz or 0,
                GtasaTrafficData.SPAWN_FOV_MIN_RADIUS,
                GtasaTrafficData.SPAWN_MAX_RADIUS,
                ringLimit
            )
            local candidates = GtasaTrafficLogic.mergeSpawnRings(nearCandidates, farCandidates, playerPosList)

            if type(candidates) == "table" and #candidates > 0 then
                local validCandidates = GtasaTrafficLogic.filterSpawnCandidates(
                    candidates,
                    playerPosList,
                    GtasaTrafficData.SPAWN_MIN_RADIUS,
                    GtasaTrafficData.SPAWN_MAX_RADIUS,
                    GtasaTrafficData.SPAWN_FOV_MIN_RADIUS,
                    GtasaTrafficData.SPAWN_FOV_COS
                )
                for _ = 1, needed do
                    if #validCandidates == 0 or not hasTrafficPoolCapacity(cluster.id) then
                        break
                    end
                    spawnPickCursor = spawnPickCursor + 1
                    local picked = GtasaTrafficLogic.pickSpawnNode(
                        validCandidates,
                        activeVehPositions,
                        GtasaTrafficData.MIN_SPAWN_SEPARATION,
                        spawnPickCursor
                    )
                    if not picked then
                        break
                    end
                    local spawned = spawnTrafficUnit(cluster, picked, navApi)
                    if not spawned then
                        break
                    end
                    activeVehPositions[#activeVehPositions + 1] = { x = picked.x, y = picked.y }
                end
            end
        end
    end
end

-- ============================================================================
-- Exported Global Server Functions (4)
-- ============================================================================

function getActiveTrafficCount()
    local count = 0
    for veh, _ in pairs(trafficVehicles) do
        if isElement(veh) then
            count = count + 1
        end
    end
    return count
end

function isTrafficVehicle(vehicle)
    return vehicle ~= nil and trafficVehicles[vehicle] ~= nil and isElement(vehicle)
end

function isTrafficPed(ped)
    return ped ~= nil and trafficPeds[ped] ~= nil and isElement(ped)
end

function despawnTrafficEntity(entity)
    if entity == nil then
        return false
    end
    local unit = trafficVehicles[entity] or trafficPeds[entity]
    if not unit then
        return false
    end
    return despawnUnit(unit)
end

-- ============================================================================
-- Event Handlers
-- ============================================================================

local function handleVehicleEnter(player, seat, _jacked)
    if seat ~= 0 then
        return
    end
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    local veh = source
    local unit = trafficVehicles[veh]
    if not unit then
        return
    end

    -- Promote vehicle: remove from traffic management and release vehicle slot so it never despawns while used
    trafficVehicles[veh] = nil
    promotedVehicles[veh] = true
    unit.vehicle = nil
    unit.vehiclePromoted = true
    if unit.slotVehReserved then
        unit.slotVehReserved = false
        safeReleaseSlot("traffic", "vehicle", veh)
    end

    local ped = unit.ped
    if not isElement(ped) or isPedDead(ped) then
        despawnUnit(unit)
        return
    end

    if getPedOccupiedVehicle(ped) == veh then
        removePedFromVehicle(ped)
    end

    local reaction = GtasaTrafficLogic.decideCarjackReaction(config.angry_driver_chance, math.random())
    unit.panicExpiresAt = nil
    unit.lastPanicSyncAt = nil
    if reaction == "fight_melee" then
        unit.mode = "fight_melee"
        unit.target = player
        unit.expiresAt = getTickCount() + GtasaTrafficData.ANGRY_TIMEOUT_MS
        unit.maxDist = GtasaTrafficData.ANGRY_MAX_DIST
        unit.threatX = nil
        unit.threatY = nil
        unit.waypoints = {}
        sendSyncState(unit, player)
    else
        local px, py = getElementPosition(player)
        unit.mode = "flee"
        unit.target = nil
        unit.expiresAt = nil
        unit.threatX = px
        unit.threatY = py
        unit.waypoints = {}
        sendSyncState(unit, player)
    end
end

local function handlePoolEvictRequest(category, entityIds)
    if category ~= "traffic" or type(entityIds) ~= "table" then
        return
    end
    for i = 1, #entityIds do
        despawnTrafficEntity(entityIds[i])
    end
end

local function handleElementStartSync(newSyncer)
    local unit = trafficPeds[source]
    if not unit or unit.mode == "dead" then
        return
    end
    local syncer = getElementSyncer(source)
    if not isElement(syncer) and isElement(newSyncer) then
        syncer = newSyncer
    end
    if isElement(syncer) and getElementType(syncer) == "player" then
        triggerClientEvent(syncer, "gtasa:npcSyncState", resourceRoot, buildSyncPayload(unit))
    end
end

local function validateRemoteClient(player)
    return isElement(player) and getElementType(player) == "player"
end

local function handleRequestWaypoints(ped)
    if not validateRemoteClient(client) then
        return
    end
    if not isElement(ped) then
        return
    end
    local unit = trafficPeds[ped]
    if not unit or (unit.mode ~= "cruise" and unit.mode ~= "panic") then
        return
    end
    local pedSynced = getElementSyncer(ped) == client
    local vehSynced = isElement(unit.vehicle) and getElementSyncer(unit.vehicle) == client
    if not pedSynced and not vehSynced then
        return
    end

    local nowMs = getTickCount()
    if unit.lastWpRequestAt ~= nil and (nowMs - unit.lastWpRequestAt) < WP_REQUEST_COOLDOWN_MS then
        return
    end
    unit.lastWpRequestAt = nowMs

    local newWps, newLastId, newPrevId, newHeading = extendUnitWaypoints(unit)
    if #newWps > 0 then
        unit.waypoints = newWps
        unit.lastNodeId = newLastId
        unit.prevNodeId = newPrevId
        unit.heading = newHeading
        sendSyncState(unit, nil)
    end
end

local function handleReportStuck(ped)
    if not validateRemoteClient(client) then
        return
    end
    if not isElement(ped) then
        return
    end
    local unit = trafficPeds[ped]
    if not unit or (unit.mode ~= "cruise" and unit.mode ~= "panic") then
        return
    end
    local veh = unit.vehicle
    if not isElement(veh) or trafficVehicles[veh] ~= unit then
        return
    end
    if hasPlayerOccupant(veh) then
        return
    end
    if getElementSyncer(ped) ~= client and getElementSyncer(veh) ~= client then
        return
    end

    local cx, cy, cz = getElementPosition(client)
    local vx, vy, vz = getElementPosition(veh)
    if type(cx) ~= "number" or type(cy) ~= "number" or type(cz) ~= "number"
        or type(vx) ~= "number" or type(vy) ~= "number" or type(vz) ~= "number" then
        return
    end
    local dx = vx - cx
    local dy = vy - cy
    local dz = vz - cz
    local dist3D = math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
    if dist3D > STUCK_REPORT_MAX_DIST then
        return
    end

    local nowMs = getTickCount()
    local lastClientAt = stuckReportByClient[client]
    if lastClientAt ~= nil and (nowMs - lastClientAt) < STUCK_REPORT_COOLDOWN_MS then
        return
    end
    if unit.lastStuckReportAt ~= nil and (nowMs - unit.lastStuckReportAt) < STUCK_REPORT_COOLDOWN_MS then
        return
    end
    stuckReportByClient[client] = nowMs
    unit.lastStuckReportAt = nowMs

    local probe = unit.stuckProbe
    if type(probe) ~= "table" then
        unit.stuckProbe = { x = vx, y = vy, t = nowMs }
        return
    end

    local pdx = vx - (tonumber(probe.x) or vx)
    local pdy = vy - (tonumber(probe.y) or vy)
    local probeDist2D = math.sqrt((pdx * pdx) + (pdy * pdy))
    local maxRadius = (GtasaTrafficData and GtasaTrafficData.HARD_STUCK_RADIUS) or 4.0
    if probeDist2D >= maxRadius then
        unit.stuckProbe = { x = vx, y = vy, t = nowMs }
        return
    end

    local minStuckMs = (GtasaTrafficData and GtasaTrafficData.HARD_STUCK_DESPAWN_MS) or 10000
    if (nowMs - (tonumber(probe.t) or nowMs)) >= minStuckMs then
        despawnUnit(unit)
    end
end

local function handleUpdateCameraYaw(fwdX, fwdY)
    if not validateRemoteClient(client) then
        return
    end
    if not isFiniteNumber(fwdX) or not isFiniteNumber(fwdY) then
        return
    end
    local len = math.sqrt((fwdX * fwdX) + (fwdY * fwdY))
    if not isFiniteNumber(len) or len < 0.01 or len > 2.0 then
        return
    end
    local nowMs = getTickCount()
    local prev = playerCameraForward[client]
    if type(prev) == "table" and type(prev.atMs) == "number" and (nowMs - prev.atMs) < CAMERA_YAW_THROTTLE_MS then
        return
    end
    playerCameraForward[client] = {
        fwdX = fwdX / len,
        fwdY = fwdY / len,
        atMs = nowMs,
    }
end

local function handleReportAlert(targetElem, alertKind, ax, ay)
    if not validateRemoteClient(client) then
        return
    end
    if alertKind ~= "damage" and alertKind ~= "gunfire" and alertKind ~= "explosion" then
        return
    end
    local cx, cy = getElementPosition(client)
    if not isFiniteNumber(cx) or not isFiniteNumber(cy) then
        return
    end

    local nowMs = getTickCount()
    local bucket = (alertKind == "damage") and "damage" or "ambient"
    local cooldownMs = (alertKind == "damage")
        and ((GtasaTrafficData and GtasaTrafficData.ALERT_DAMAGE_COOLDOWN_MS) or 350)
        or ((GtasaTrafficData and GtasaTrafficData.ALERT_AMBIENT_COOLDOWN_MS) or 800)
    local clientRec = alertReportByClient[client]
    if type(clientRec) == "table" and clientRec[bucket] ~= nil and (nowMs - clientRec[bucket]) < cooldownMs then
        return
    end
    if type(clientRec) ~= "table" then
        clientRec = {}
        alertReportByClient[client] = clientRec
    end
    clientRec[bucket] = nowMs

    local maxReportDist = (GtasaTrafficData and GtasaTrafficData.ALERT_MAX_REPORT_DIST) or 120.0
    local threatX, threatY = cx, cy
    if alertKind == "explosion" or alertKind == "damage" then
        local rx = tonumber(ax)
        local ry = tonumber(ay)
        if isFiniteNumber(rx) and isFiniteNumber(ry) then
            local dx = rx - cx
            local dy = ry - cy
            if math.sqrt((dx * dx) + (dy * dy)) <= maxReportDist then
                threatX, threatY = rx, ry
            end
        end
    end

    if alertKind == "damage" then
        if targetElem == nil then
            return
        end
        local unit = trafficVehicles[targetElem] or trafficPeds[targetElem]
        if not unit or activeUnits[unit.id] ~= unit or unit.despawning then
            return
        end
        if unit.mode ~= "cruise" and unit.mode ~= "panic" then
            return
        end
        if not isElement(unit.vehicle) then
            return
        end
        local vx, vy = getElementPosition(unit.vehicle)
        if not isFiniteNumber(vx) or not isFiniteNumber(vy) then
            return
        end
        local cdx = vx - cx
        local cdy = vy - cy
        if math.sqrt((cdx * cdx) + (cdy * cdy)) > maxReportDist then
            return
        end

        triggerUnitPanic(unit, threatX, threatY, nowMs, client, true)

        local splashRadius = (GtasaTrafficData and GtasaTrafficData.PANIC_RADIUS_DAMAGE_SPLASH) or 30.0
        for _, other in pairs(activeUnits) do
            if other ~= unit and not other.despawning and isElement(other.vehicle) then
                local ox, oy = getElementPosition(other.vehicle)
                if GtasaTrafficLogic.shouldPanicOnAlert(other.mode, ox, oy, vx, vy, splashRadius) then
                    triggerUnitPanic(other, threatX, threatY, nowMs, client, false)
                end
            end
        end
        return
    end

    local radius = (alertKind == "gunfire")
        and ((GtasaTrafficData and GtasaTrafficData.PANIC_RADIUS_GUNFIRE) or 45.0)
        or ((GtasaTrafficData and GtasaTrafficData.PANIC_RADIUS_EXPLOSION) or 85.0)
    for _, unit in pairs(activeUnits) do
        if not unit.despawning and isElement(unit.vehicle) then
            local vx, vy = getElementPosition(unit.vehicle)
            if GtasaTrafficLogic.shouldPanicOnAlert(unit.mode, vx, vy, threatX, threatY, radius) then
                triggerUnitPanic(unit, threatX, threatY, nowMs, client, false)
            end
        end
    end
end

local function handleConfigChanged(key, newValue)
    if key == "traffic_density" and type(newValue) == "number" then
        config.traffic_density = GtasaTrafficData.clamp(newValue, 0, 1)
    elseif key == "angry_driver_chance" and type(newValue) == "number" then
        config.angry_driver_chance = GtasaTrafficData.clamp(newValue, 0, 1)
    end
end

local function handlePedWasted()
    local unit = trafficPeds[source]
    if not unit then
        return
    end
    unit.mode = "dead"
    unit.target = nil
    unit.expiresAt = nil
    unit.panicExpiresAt = nil
    unit.lastPanicSyncAt = nil
end

local function handlePlayerWasted()
    local deadPlayer = source
    local tx, ty = nil, nil
    if isElement(deadPlayer) then
        tx, ty = getElementPosition(deadPlayer)
    end
    for _, unit in pairs(activeUnits) do
        if unit.mode == "fight_melee" and unit.target == deadPlayer then
            transitionAngryToFlee(unit, tx, ty, false)
        end
    end
end

local function handlePlayerQuit()
    local gonePlayer = source
    if gonePlayer ~= nil then
        stuckReportByClient[gonePlayer] = nil
        alertReportByClient[gonePlayer] = nil
        playerCameraForward[gonePlayer] = nil
    end
    local tx, ty = nil, nil
    if isElement(gonePlayer) then
        tx, ty = getElementPosition(gonePlayer)
    end
    for _, unit in pairs(activeUnits) do
        if unit.mode == "fight_melee" and unit.target == gonePlayer then
            transitionAngryToFlee(unit, tx, ty, true)
        end
    end
end

local function handleElementDestroy()
    local elem = source
    if promotedVehicles[elem] then
        promotedVehicles[elem] = nil
    end

    local vehUnit = trafficVehicles[elem]
    if vehUnit and not vehUnit.despawning then
        trafficVehicles[elem] = nil
        vehUnit.vehicle = nil
        if vehUnit.slotVehReserved then
            vehUnit.slotVehReserved = false
            safeReleaseSlot("traffic", "vehicle", elem)
        end
        despawnUnit(vehUnit)
        return
    end

    local pedUnit = trafficPeds[elem]
    if pedUnit and not pedUnit.despawning then
        trafficPeds[elem] = nil
        pedUnit.ped = nil
        if pedUnit.slotPedReserved then
            pedUnit.slotPedReserved = false
            safeReleaseSlot("traffic", "ped", elem)
        end
        despawnUnit(pedUnit)
    end
end

local function startTrafficSystem()
    refreshConfigFromCore()
    if not isTimer(tickTimer) then
        tickTimer = setTimer(trafficTick, TICK_INTERVAL_MS, 0)
    end
end

local function stopTrafficSystem()
    if isTimer(tickTimer) then
        killTimer(tickTimer)
        tickTimer = nil
    end
    local snapshot = {}
    for _, unit in pairs(activeUnits) do
        snapshot[#snapshot + 1] = unit
    end
    for i = 1, #snapshot do
        despawnUnit(snapshot[i])
    end
    local promotedSnapshot = {}
    for veh, _ in pairs(promotedVehicles) do
        promotedSnapshot[#promotedSnapshot + 1] = veh
    end
    promotedVehicles = {}
    for i = 1, #promotedSnapshot do
        local veh = promotedSnapshot[i]
        if isElement(veh) then
            destroyElement(veh)
        end
    end
    activeUnits = {}
    trafficVehicles = {}
    trafficPeds = {}
    stuckReportByClient = {}
    alertReportByClient = {}
    playerCameraForward = {}
end

addEventHandler("onVehicleEnter", root, handleVehicleEnter)
addEventHandler("gtasa:onPoolEvictRequest", root, handlePoolEvictRequest)
addEventHandler("onElementStartSync", root, handleElementStartSync)
addEventHandler("gtasa:traffic:requestWaypoints", resourceRoot, handleRequestWaypoints)
addEventHandler("gtasa:traffic:reportStuck", resourceRoot, handleReportStuck)
addEventHandler("gtasa:traffic:updateCameraYaw", resourceRoot, handleUpdateCameraYaw)
addEventHandler("gtasa:traffic:reportAlert", resourceRoot, handleReportAlert)
addEventHandler("gtasa:onConfigChanged", root, handleConfigChanged)
addEventHandler("onPedWasted", root, handlePedWasted)
addEventHandler("onPlayerWasted", root, handlePlayerWasted)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onElementDestroy", root, handleElementDestroy)
addEventHandler("onResourceStart", resourceRoot, startTrafficSystem)
addEventHandler("onResourceStop", resourceRoot, stopTrafficSystem)

startTrafficSystem()
