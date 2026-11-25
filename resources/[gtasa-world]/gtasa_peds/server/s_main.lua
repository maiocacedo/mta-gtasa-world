-- luacheck: globals root resourceRoot resource exports source client
-- luacheck: globals createPed destroyElement isElement getElementType getElementsByType
-- luacheck: globals getElementPosition getElementRotation getElementVelocity
-- luacheck: globals getElementHealth setElementHealth getElementSyncer getVehicleOccupant
-- luacheck: globals getElementInterior getElementDimension getElementData setElementData
-- luacheck: globals getPedOccupiedVehicle giveWeapon setPedWeaponSlot getSlotFromWeapon
-- luacheck: globals isPedDead addEvent addEventHandler removeEventHandler triggerClientEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer outputDebugString
-- luacheck: globals getResourceFromName getResourceState
-- luacheck: globals GtasaPedsData GtasaPedsLogic
-- luacheck: globals getActivePedCount isCivilianPed triggerPanicAt

local PEDS_BASE = "resources/[gtasa-world]/gtasa_peds/"
if not GtasaPedsData then
    dofile(PEDS_BASE .. "shared/g_peds_data.lua")
end
if not GtasaPedsLogic then
    dofile(PEDS_BASE .. "server/s_peds_logic.lua")
end

addEvent("gtasa:peds:reportGunfire", true)
addEvent("gtasa:peds:requestWaypoints", true)
addEvent("gtasa:peds:reportPedDamage", true)
addEvent("gtasa:peds:updateCameraYaw", true)

local activePeds = {}
local lastGunfireByPlayer = {}
local lastDamageReportByPlayer = {}
local lastDamageReportByPair = {}
local playerCameraForward = {}
local corpseTimers = {}
local mainTickTimer = nil
local spawnPickCursor = 1

local cachedDensity = 1.0
local cachedAngryChance = 0.35
local cachedArmedChance = 0.12

local WAYPOINT_BATCH_SIZE = 4
local CORPSE_CLEANUP_MS = 10000
local EXPLOSION_ALERT_RADIUS = 120
local PLAYER_DAMAGE_THROTTLE_MS = 120
local PAIR_DAMAGE_THROTTLE_MS = 300
local CAMERA_YAW_THROTTLE_MS = 200
local CAMERA_YAW_STALE_MS = 5000

local VALID_DAMAGE_KINDS = {
    melee = true,
    gunfire = true,
    explosion = true,
    runover = true,
}

local function resolveWeaponSlot(weaponId)
    if type(getSlotFromWeapon) == "function" then
        local slot = getSlotFromWeapon(weaponId)
        if type(slot) == "number" then
            return slot
        end
    end
    return GtasaPedsData.getWeaponSlot(weaponId)
end

local function clearPedFromDamageThrottle(ped)
    for _, byPed in pairs(lastDamageReportByPair) do
        byPed[ped] = nil
    end
end

local function setPedHostileTarget(ped, targetPlayer)
    if isElement(ped) and type(setElementData) == "function" then
        setElementData(ped, "gtasa:hostileTarget", targetPlayer or false)
    end
end

local function isResourceAvailable(resName)
    if type(exports) ~= "table" then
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
    return exports[resName] ~= nil
end

local function refreshConfig()
    if isResourceAvailable("gtasa_core") then
        local d = exports.gtasa_core:getConfig("ped_density", 1.0)
        if type(d) == "number" then
            cachedDensity = GtasaPedsLogic.clamp(d, 0, 1)
        end
        local c = exports.gtasa_core:getConfig("angry_ped_chance", 0.35)
        if type(c) == "number" then
            cachedAngryChance = GtasaPedsLogic.clamp(c, 0, 1)
        end
        local a = exports.gtasa_core:getConfig("armed_ped_chance", 0.12)
        if type(a) == "number" then
            cachedArmedChance = GtasaPedsLogic.clamp(a, 0, 1)
        end
    end
end

local function sendSyncStateToPlayer(player, pedState, nowMs)
    if not isElement(player) or not pedState or not isElement(pedState.ped) then
        return false
    end
    local pkt = GtasaPedsLogic.buildSyncPacket(pedState, nowMs or getTickCount())
    return triggerClientEvent(player, "gtasa:pedSyncState", resourceRoot, pkt)
end

local function sendSyncStateToSyncer(pedState, nowMs)
    if not pedState or not isElement(pedState.ped) then
        return false
    end
    local syncer = getElementSyncer(pedState.ped)
    if isElement(syncer) then
        return sendSyncStateToPlayer(syncer, pedState, nowMs)
    end
    return false
end

local function buildWaypointsFromNode(startNode, prevNodeId)
    local waypoints = {}
    if not startNode or not isResourceAvailable("gtasa_nav") then
        return waypoints, startNode and startNode.id or nil, prevNodeId
    end

    local curId = startNode.id
    local prevId = prevNodeId
    local heading = nil
    local lastId = curId

    for _ = 1, WAYPOINT_BATCH_SIZE do
        local nxt = exports.gtasa_nav:getNextNode("ped", curId, prevId, heading)
        if not nxt then
            break
        end
        if #waypoints > 0 then
            local prevWp = waypoints[#waypoints]
            heading = GtasaPedsData.computeHeadingMTA(nxt.x - prevWp.x, nxt.y - prevWp.y)
        else
            heading = GtasaPedsData.computeHeadingMTA(nxt.x - startNode.x, nxt.y - startNode.y)
        end
        table.insert(waypoints, {
            id = nxt.id,
            x = nxt.x,
            y = nxt.y,
            z = nxt.z,
        })
        prevId = curId
        curId = nxt.id
        lastId = nxt.id
    end

    if #waypoints == 0 then
        table.insert(waypoints, {
            id = startNode.id,
            x = startNode.x,
            y = startNode.y,
            z = startNode.z,
        })
    end

    return waypoints, lastId, prevId
end

local function ensureWalkWaypoints(pedState, forceRebuild)
    if not isResourceAvailable("gtasa_nav") then
        return
    end
    local ped = pedState.ped
    if not isElement(ped) then
        return
    end
    local px, py, pz = getElementPosition(ped)
    local startNode = nil
    if not forceRebuild and pedState.lastNodeId then
        startNode = exports.gtasa_nav:findNearestNode("ped", px, py, pz, 80)
    end
    if not startNode then
        startNode = exports.gtasa_nav:findNearestNode("ped", px, py, pz, 120)
    end
    if startNode then
        local prevNodeForBuild = forceRebuild and nil or pedState.prevNodeId
        local wps, lastId, prevId = buildWaypointsFromNode(startNode, prevNodeForBuild)
        pedState.waypoints = wps
        pedState.lastNodeId = lastId
        pedState.prevNodeId = prevId
    end
end

local function releasePedSlot(ped)
    if isResourceAvailable("gtasa_core") then
        exports.gtasa_core:releaseSlot("peds", "ped", ped)
    end
end

local function despawnPed(ped, shouldDestroy)
    local pedState = activePeds[ped]
    if not pedState then
        return false
    end
    activePeds[ped] = nil
    clearPedFromDamageThrottle(ped)
    releasePedSlot(ped)

    if isElement(ped) then
        local syncer = getElementSyncer(ped)
        if isElement(syncer) then
            triggerClientEvent(syncer, "gtasa:pedSyncState", resourceRoot, {
                ped = ped,
                mode = "despawn",
                seq = (pedState.syncSeq or 0) + 1,
            })
        end
        if shouldDestroy ~= false then
            destroyElement(ped)
        end
    end
    return true
end

local function transitionToWalk(pedState, notify)
    pedState.mode = "walk"
    pedState.target = nil
    pedState.threatX = nil
    pedState.threatY = nil
    pedState.expiresAt = nil
    pedState.combatStartedAt = nil
    pedState.syncSeq = (pedState.syncSeq or 0) + 1
    setPedHostileTarget(pedState.ped, false)
    if pedState.subtype == "armed" and isElement(pedState.ped) and type(setPedWeaponSlot) == "function" then
        setPedWeaponSlot(pedState.ped, 0)
    end
    ensureWalkWaypoints(pedState, true)
    if notify then
        sendSyncStateToSyncer(pedState)
    end
end

local function resolvePlayerForward(player, nowMs)
    local rec = playerCameraForward[player]
    if rec and (nowMs - rec.atMs) <= CAMERA_YAW_STALE_MS then
        return rec.fwdX, rec.fwdY
    end

    local elem = (type(getPedOccupiedVehicle) == "function" and getPedOccupiedVehicle(player)) or player
    if type(getElementVelocity) == "function" then
        local vx, vy = getElementVelocity(elem)
        vx = tonumber(vx) or 0
        vy = tonumber(vy) or 0
        local speed = math.sqrt((vx * vx) + (vy * vy))
        if speed > 0.04 then
            return vx / speed, vy / speed
        end
    end

    if type(getElementRotation) == "function" then
        local _, _, rz = getElementRotation(elem)
        local rad = math.rad(tonumber(rz) or 0)
        return -math.sin(rad), math.cos(rad)
    end

    return nil, nil
end

local function collectPlayersPosList(nowMs)
    local now = nowMs or getTickCount()
    local players = getElementsByType("player")
    local list = {}
    for i = 1, #players do
        local p = players[i]
        if isElement(p) then
            local px, py, pz = getElementPosition(p)
            if type(px) == "number" and type(py) == "number" then
                local fwdX, fwdY = resolvePlayerForward(p, now)
                table.insert(list, {
                    player = p,
                    x = px,
                    y = py,
                    z = tonumber(pz) or 0,
                    fwdX = fwdX,
                    fwdY = fwdY,
                })
            end
        end
    end
    return players, list
end

local function isNodeOccupiedNear(nx, ny, minSep)
    local sep = minSep or 4.0
    for ped, _ in pairs(activePeds) do
        if isElement(ped) then
            local px, py = getElementPosition(ped)
            if GtasaPedsLogic.dist2D(nx, ny, px, py) < sep then
                return true
            end
        end
    end
    return false
end

local function isPedNearClusterPlayers(px, py, cluster, radius)
    local rSq = radius * radius
    if type(cluster.players) == "table" and #cluster.players > 0 then
        for i = 1, #cluster.players do
            local m = cluster.players[i]
            if type(m) == "table" and type(m.x) == "number" and type(m.y) == "number" then
                local dx = px - m.x
                local dy = py - m.y
                if ((dx * dx) + (dy * dy)) <= rSq then
                    return true
                end
            end
        end
        return false
    end
    local dx = px - (tonumber(cluster.cx) or 0)
    local dy = py - (tonumber(cluster.cy) or 0)
    return ((dx * dx) + (dy * dy)) <= rSq
end

local function countPedsInCluster(cluster)
    local count = 0
    for ped, _ in pairs(activePeds) do
        if isElement(ped) and not isPedDead(ped) then
            local px, py = getElementPosition(ped)
            if isPedNearClusterPlayers(px, py, cluster, GtasaPedsData.DESPAWN_RADIUS) then
                count = count + 1
            end
        end
    end
    return count
end

local function getClusterDistanceSq(px, py, cluster)
    if type(cluster.players) == "table" and #cluster.players > 0 then
        local bestSq = math.huge
        for i = 1, #cluster.players do
            local m = cluster.players[i]
            if type(m) == "table" and type(m.x) == "number" and type(m.y) == "number" then
                local dx = px - m.x
                local dy = py - m.y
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
    local dx = px - (tonumber(cluster.cx) or 0)
    local dy = py - (tonumber(cluster.cy) or 0)
    return (dx * dx) + (dy * dy)
end

local function findNearestCluster(px, py, clusters)
    local bestCluster = nil
    local bestDistSq = math.huge
    for i = 1, #clusters do
        local cluster = clusters[i]
        local dSq = getClusterDistanceSq(px, py, cluster)
        if dSq < bestDistSq then
            bestDistSq = dSq
            bestCluster = cluster
        end
    end
    return bestCluster
end

local function rebindPedClusters(clusters)
    if type(clusters) ~= "table" or #clusters == 0 then
        return
    end

    local toRebind = {}
    for ped, pedState in pairs(activePeds) do
        if isElement(ped) and not isPedDead(ped) then
            local px, py = getElementPosition(ped)
            local nearestCluster = findNearestCluster(px, py, clusters)
            if nearestCluster and pedState.clusterId ~= nearestCluster.id then
                table.insert(toRebind, {
                    ped = ped,
                    pedState = pedState,
                    targetClusterId = nearestCluster.id,
                })
            end
        end
    end

    if #toRebind == 0 then
        return
    end

    -- Release all stale cluster slots first so two clusters swapping IDs never deadlock on capacity
    for i = 1, #toRebind do
        releasePedSlot(toRebind[i].ped)
    end

    local coreAvailable = isResourceAvailable("gtasa_core")
    for i = 1, #toRebind do
        local item = toRebind[i]
        local granted = true
        if coreAvailable then
            granted = exports.gtasa_core:reserveSlot("peds", "ped", item.targetClusterId, item.ped, 1)
        end
        if granted then
            item.pedState.clusterId = item.targetClusterId
        else
            despawnPed(item.ped, true)
        end
    end
end

local function spawnPedAtNode(node, clusterId)
    local region = "LS"
    if isResourceAvailable("gtasa_core") then
        region = exports.gtasa_core:getRegionAt(node.x, node.y, node.z)
    end
    local subtype = GtasaPedsLogic.rollSubtype(cachedArmedChance)
    local skin
    local weaponId = nil
    local isFirearm = false
    if subtype == "armed" then
        skin = GtasaPedsData.pickArmedSkinForRegion(region)
        weaponId, isFirearm = GtasaPedsLogic.pickArmedWeapon()
    else
        skin = GtasaPedsData.pickSkinForRegion(region)
    end

    local wps, lastId, prevId = buildWaypointsFromNode(node, nil)
    local rot = 0
    if #wps >= 1 then
        rot = GtasaPedsData.computeHeadingMTA(wps[1].x - node.x, wps[1].y - node.y)
    end

    local zOffset = (GtasaPedsData and GtasaPedsData.SPAWN_Z_OFFSET) or 0.85
    local ped = createPed(skin, node.x, node.y, (tonumber(node.z) or 0) + zOffset, rot)
    if not ped then
        return nil, false
    end
    setElementHealth(
        ped,
        (subtype == "armed") and GtasaPedsData.ARMED_SPAWN_HEALTH or GtasaPedsData.CIVILIAN_SPAWN_HEALTH
    )

    local granted = true
    if isResourceAvailable("gtasa_core") then
        granted = exports.gtasa_core:reserveSlot("peds", "ped", clusterId, ped, 1)
    end
    if not granted then
        destroyElement(ped)
        return nil, false
    end

    if subtype == "armed" and weaponId then
        if type(giveWeapon) == "function" then
            giveWeapon(ped, weaponId, 999, false)
        end
        if type(setPedWeaponSlot) == "function" then
            setPedWeaponSlot(ped, 0)
        end
    end

    local pedState = {
        ped = ped,
        clusterId = clusterId,
        subtype = subtype,
        weaponId = weaponId,
        isFirearm = isFirearm == true,
        temperament = GtasaPedsLogic.rollTemperament(cachedAngryChance),
        mode = "walk",
        waypoints = wps,
        lastNodeId = lastId or node.id,
        prevNodeId = prevId or node.id,
        target = nil,
        threatX = nil,
        threatY = nil,
        expiresAt = nil,
        combatStartedAt = nil,
        syncSeq = 1,
    }
    activePeds[ped] = pedState
    sendSyncStateToSyncer(pedState)
    return ped, true
end

local function updateActivePeds(playersPosList, nowMs)
    local toDespawn = {}
    local toUpdate = {}
    for ped, pedState in pairs(activePeds) do
        if not isElement(ped) or isPedDead(ped) then
            table.insert(toDespawn, { ped = ped, destroy = isElement(ped) })
        else
            local px, py = getElementPosition(ped)
            if GtasaPedsLogic.shouldDespawn(px, py, playersPosList, GtasaPedsData.DESPAWN_RADIUS) then
                table.insert(toDespawn, { ped = ped, destroy = true })
            else
                table.insert(toUpdate, pedState)
            end
        end
    end

    for i = 1, #toDespawn do
        local entry = toDespawn[i]
        despawnPed(entry.ped, entry.destroy)
    end

    for i = 1, #toUpdate do
        local pedState = toUpdate[i]
        local ped = pedState.ped
        if isElement(ped) then
            if pedState.mode == "fight_melee" or pedState.mode == "fight_gun" then
                local px, py = getElementPosition(ped)
                local target = pedState.target
                local targetAlive = isElement(target) and not isPedDead(target)
                local dist = nil
                if targetAlive then
                    local tx, ty = getElementPosition(target)
                    dist = GtasaPedsLogic.dist2D(px, py, tx, ty)
                end
                if GtasaPedsLogic.shouldEndCombat(pedState, targetAlive, dist, nowMs) then
                    transitionToWalk(pedState, true)
                end
            elseif pedState.mode == "flee" then
                if GtasaPedsLogic.shouldEndFlee(pedState, nowMs) then
                    transitionToWalk(pedState, true)
                end
            end
        end
    end
end

local function spawnMissingPeds(players, playersPosList)
    if #players == 0 then
        return
    end
    if not isResourceAvailable("gtasa_core") or not isResourceAvailable("gtasa_nav") then
        return
    end

    local clusters = exports.gtasa_core:getSpatialClusters(players, 200)
    if type(clusters) ~= "table" or #clusters == 0 then
        return
    end

    rebindPedClusters(clusters)

    local targetPerCluster = GtasaPedsLogic.computeTargetCount(cachedDensity)
    if targetPerCluster <= 0 then
        return
    end

    for cIdx = 1, #clusters do
        local cluster = clusters[cIdx]
        local existingCount = countPedsInCluster(cluster)
        local needed = targetPerCluster - existingCount
        if needed > 0 then
            local ringLimit = math.max(GtasaPedsData.MAX_PEDS_PER_CLUSTER * 2, 64)
            local nearNodes = exports.gtasa_nav:getNodesInRing(
                "ped",
                cluster.cx,
                cluster.cy,
                cluster.cz or 0,
                GtasaPedsData.SPAWN_MIN_RADIUS,
                GtasaPedsData.SPAWN_FOV_MIN_RADIUS,
                ringLimit
            )
            local farNodes = exports.gtasa_nav:getNodesInRing(
                "ped",
                cluster.cx,
                cluster.cy,
                cluster.cz or 0,
                GtasaPedsData.SPAWN_FOV_MIN_RADIUS,
                GtasaPedsData.SPAWN_MAX_RADIUS,
                ringLimit
            )
            local nodes = GtasaPedsLogic.mergeSpawnRings(nearNodes, farNodes, playersPosList)
            if type(nodes) == "table" and #nodes > 0 then
                local validNodes = GtasaPedsLogic.filterSpawnCandidates(
                    nodes,
                    playersPosList,
                    GtasaPedsData.SPAWN_MIN_RADIUS,
                    GtasaPedsData.SPAWN_MAX_RADIUS,
                    GtasaPedsData.SPAWN_FOV_MIN_RADIUS,
                    GtasaPedsData.SPAWN_FOV_COS
                )
                local total = #validNodes
                if total > 0 then
                    local startIdx = ((spawnPickCursor - 1) % total) + 1
                    local spawned = 0
                    for offset = 0, total - 1 do
                        if spawned >= needed then
                            break
                        end
                        local idx = ((startIdx - 1 + offset) % total) + 1
                        local node = validNodes[idx]
                        if not isNodeOccupiedNear(node.x, node.y, 4.0) then
                            local _, ok = spawnPedAtNode(node, cluster.id)
                            if not ok then
                                break
                            end
                            spawned = spawned + 1
                            spawnPickCursor = (idx % total) + 1
                        end
                    end
                end
            end
        end
    end
end

local function runServerTick()
    local nowMs = getTickCount()
    local players, playersPosList = collectPlayersPosList(nowMs)
    updateActivePeds(playersPosList, nowMs)
    spawnMissingPeds(players, playersPosList)
end

-- ============================================================================
-- Exported Server Functions (3 total)
-- ============================================================================

function getActivePedCount()
    local count = 0
    for ped, _ in pairs(activePeds) do
        if isElement(ped) and not isPedDead(ped) then
            count = count + 1
        end
    end
    return count
end

function isCivilianPed(ped)
    return ped ~= nil and activePeds[ped] ~= nil and isElement(ped)
end

local function triggerPanicAtInternal(x, y, _z, radius, excludePed)
    local ox = tonumber(x)
    local oy = tonumber(y)
    if type(ox) ~= "number" or ox ~= ox or type(oy) ~= "number" or oy ~= oy then
        return 0
    end
    local r = tonumber(radius)
    if type(r) ~= "number" or r ~= r or r < 0 then
        r = GtasaPedsData.DEFAULT_PANIC_RADIUS
    end

    local nowMs = getTickCount()
    local affected = 0

    for ped, pedState in pairs(activePeds) do
        if ped ~= excludePed and isElement(ped) and not isPedDead(ped) then
            local px, py = getElementPosition(ped)
            local targetDist = nil
            if (pedState.mode == "fight_melee" or pedState.mode == "fight_gun") and isElement(pedState.target) then
                local tx, ty = getElementPosition(pedState.target)
                targetDist = GtasaPedsLogic.dist2D(px, py, tx, ty)
            end
            if GtasaPedsLogic.shouldPanicOnAlert(pedState, px, py, ox, oy, r, targetDist) then
                pedState.mode = "flee"
                pedState.target = nil
                pedState.threatX = ox
                pedState.threatY = oy
                pedState.combatStartedAt = nil
                pedState.expiresAt = nowMs + math.random(GtasaPedsData.PANIC_MIN_MS, GtasaPedsData.PANIC_MAX_MS)
                pedState.syncSeq = (pedState.syncSeq or 0) + 1
                setPedHostileTarget(ped, false)
                sendSyncStateToSyncer(pedState, nowMs)
                affected = affected + 1
            end
        end
    end

    return affected
end

function triggerPanicAt(x, y, z, radius)
    return triggerPanicAtInternal(x, y, z, radius, nil)
end

-- ============================================================================
-- Event Handlers & Lifecycle
-- ============================================================================

local function countActiveGunPedsForTarget(targetPlayer, excludePed)
    local count = 0
    for ped, pedState in pairs(activePeds) do
        if ped ~= excludePed and isElement(ped) and not isPedDead(ped)
            and pedState.mode == "fight_gun" and pedState.target == targetPlayer then
            count = count + 1
        end
    end
    return count
end

local function validateRemoteClient()
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" or isPedDead(player) then
        return nil
    end
    if source ~= resourceRoot and source ~= player then
        return nil
    end
    return player
end

local function handleReportPedDamage(ped, damageKind, weapon, loss)
    local player = validateRemoteClient()
    if not player then
        return
    end
    if not isElement(ped) or getElementType(ped) ~= "ped" then
        return
    end
    local pedState = activePeds[ped]
    if not pedState or isPedDead(ped) or (getElementHealth(ped) or 0) <= 0 then
        return
    end
    if type(damageKind) ~= "string" or not VALID_DAMAGE_KINDS[damageKind] then
        return
    end
    if weapon ~= nil and (type(weapon) ~= "number" or not GtasaPedsLogic.isFinite(weapon)) then
        return
    end
    if loss ~= nil and (type(loss) ~= "number" or not GtasaPedsLogic.isFinite(loss) or loss < 0) then
        return
    end
    if getElementInterior(player) ~= getElementInterior(ped)
        or getElementDimension(player) ~= getElementDimension(ped) then
        return
    end

    local px, py, pz = getElementPosition(ped)
    local ax, ay, az = getElementPosition(player)
    local dist = GtasaPedsLogic.dist3D(ax, ay, az, px, py, pz)

    if damageKind == "melee" then
        if dist > 15.0 then
            return
        end
    elseif damageKind == "runover" then
        local veh = getPedOccupiedVehicle(player)
        if not isElement(veh) or getVehicleOccupant(veh, 0) ~= player then
            return
        end
        if dist > 25.0 then
            return
        end
    else
        if dist > 120.0 then
            return
        end
    end

    local nowMs = getTickCount()
    local lastPlayerMs = lastDamageReportByPlayer[player]
    if lastPlayerMs ~= nil and (nowMs - lastPlayerMs) < PLAYER_DAMAGE_THROTTLE_MS then
        return
    end
    local byPed = lastDamageReportByPair[player]
    local lastPairMs = byPed and byPed[ped]
    if lastPairMs ~= nil and (nowMs - lastPairMs) < PAIR_DAMAGE_THROTTLE_MS then
        return
    end
    lastDamageReportByPlayer[player] = nowMs
    if not byPed then
        byPed = {}
        lastDamageReportByPair[player] = byPed
    end
    byPed[ped] = nowMs

    local wasHostileToPlayer = (pedState.mode == "fight_melee" or pedState.mode == "fight_gun")
        and pedState.target == player

    local activeGunCount = countActiveGunPedsForTarget(player, ped)
    local nextMode = GtasaPedsLogic.decideDamageReaction(pedState, player, damageKind, nil, activeGunCount)
    if not nextMode then
        return
    end

    pedState.x = px
    pedState.y = py

    if nextMode == "fight_gun" or nextMode == "fight_melee" then
        if pedState.mode == nextMode and pedState.target == player then
            pedState.expiresAt = nowMs + GtasaPedsData.COMBAT_TIMEOUT_MS
            setPedHostileTarget(ped, player)
        else
            pedState.mode = nextMode
            pedState.target = player
            pedState.threatX = nil
            pedState.threatY = nil
            pedState.expiresAt = nowMs + GtasaPedsData.COMBAT_TIMEOUT_MS
            pedState.combatStartedAt = nowMs
            pedState.syncSeq = (pedState.syncSeq or 0) + 1
            if pedState.subtype == "armed" and pedState.weaponId and type(setPedWeaponSlot) == "function" then
                if nextMode == "fight_gun" or (nextMode == "fight_melee" and not pedState.isFirearm) then
                    local slot = resolveWeaponSlot(pedState.weaponId)
                    if slot and slot > 0 then
                        setPedWeaponSlot(ped, slot)
                    end
                else
                    setPedWeaponSlot(ped, 0)
                end
            end
            setPedHostileTarget(ped, player)
            sendSyncStateToSyncer(pedState, nowMs)
        end
    else
        pedState.mode = "flee"
        pedState.target = nil
        pedState.threatX = ax
        pedState.threatY = ay
        pedState.expiresAt = nowMs + GtasaPedsData.CALM_FLEE_DURATION_MS
        pedState.combatStartedAt = nil
        pedState.syncSeq = (pedState.syncSeq or 0) + 1
        setPedHostileTarget(ped, false)
        sendSyncStateToSyncer(pedState, nowMs)
    end

    if damageKind == "runover" then
        triggerPanicAtInternal(px, py, pz, GtasaPedsData.RUNOVER_PANIC_RADIUS, ped)
    end

    if isResourceAvailable("gtasa_police")
        and not wasHostileToPlayer
        and (damageKind == "melee" or damageKind == "gunfire" or damageKind == "runover") then
        exports.gtasa_police:addCrime(player, "ped_assault")
    end
end

-- Legacy server-side onPedDamage listener kept for mock backwards compatibility;
-- in MTA:SA 1.6 production, damage flows through onClientPedDamage -> gtasa:peds:reportPedDamage.
local function handlePedDamage(attacker, _weapon, _bodypart, _loss)
    local ped = source
    local pedState = activePeds[ped]
    if not pedState or not isElement(ped) or isPedDead(ped) then
        return
    end

    local health = getElementHealth(ped) or 100
    local isFatal = isPedDead(ped) or health <= 0
    if isFatal then
        return
    end

    local effectiveAttacker = attacker
    if isElement(attacker) and getElementType(attacker) == "vehicle" then
        local driver = getVehicleOccupant(attacker, 0)
        if isElement(driver) then
            effectiveAttacker = driver
        end
    end
    if not isElement(effectiveAttacker) then
        return
    end

    local attackerType = getElementType(effectiveAttacker)
    local allowMelee = (attackerType == "player" or attackerType == "ped")

    local px, py = getElementPosition(ped)
    pedState.x = px
    pedState.y = py
    local tx, ty = getElementPosition(effectiveAttacker)
    local nowMs = getTickCount()

    if pedState.temperament == "angry" and allowMelee then
        pedState.mode = "fight_melee"
        pedState.target = effectiveAttacker
        pedState.threatX = nil
        pedState.threatY = nil
        pedState.expiresAt = nowMs + GtasaPedsData.COMBAT_TIMEOUT_MS
        pedState.combatStartedAt = nowMs
        if attackerType == "player" then
            setPedHostileTarget(ped, effectiveAttacker)
        end
    else
        pedState.mode = "flee"
        pedState.target = nil
        pedState.threatX = tx
        pedState.threatY = ty
        pedState.expiresAt = nowMs + GtasaPedsData.CALM_FLEE_DURATION_MS
        pedState.combatStartedAt = nil
        setPedHostileTarget(ped, false)
    end
    pedState.syncSeq = (pedState.syncSeq or 0) + 1
    sendSyncStateToSyncer(pedState, nowMs)
end

local function handlePedWasted()
    local ped = source
    if not activePeds[ped] then
        return
    end
    activePeds[ped] = nil
    clearPedFromDamageThrottle(ped)
    releasePedSlot(ped)

    local timer
    timer = setTimer(function()
        corpseTimers[timer] = nil
        if isElement(ped) then
            destroyElement(ped)
        end
    end, CORPSE_CLEANUP_MS, 1)
    if timer then
        corpseTimers[timer] = true
    end
end

local function handleReportGunfire(alertType, ex, ey, ez)
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end

    local nowMs = getTickCount()
    local lastTs = lastGunfireByPlayer[player]
    if lastTs and (nowMs - lastTs) < GtasaPedsData.GUNFIRE_THROTTLE_MS then
        return
    end
    lastGunfireByPlayer[player] = nowMs

    local cx, cy, cz = getElementPosition(player)
    local ox, oy, oz = GtasaPedsLogic.resolveAlertOrigin(
        alertType,
        cx,
        cy,
        cz,
        ex,
        ey,
        ez,
        EXPLOSION_ALERT_RADIUS
    )
    if ox ~= nil and oy ~= nil then
        triggerPanicAt(ox, oy, oz, GtasaPedsData.DEFAULT_PANIC_RADIUS)
    end
end

local function handleRequestWaypoints(ped)
    local player = client
    if not isElement(player) or not isElement(ped) then
        return
    end
    local pedState = activePeds[ped]
    if not pedState or isPedDead(ped) then
        return
    end
    if getElementSyncer(ped) ~= player then
        return
    end
    if not isResourceAvailable("gtasa_nav") then
        return
    end

    local curNode = pedState.lastNodeId and exports.gtasa_nav:getNodeById("ped", pedState.lastNodeId)
    if not curNode then
        local px, py, pz = getElementPosition(ped)
        curNode = exports.gtasa_nav:findNearestNode("ped", px, py, pz, 120)
    end
    if not curNode then
        return
    end

    local wps, lastId, prevId = buildWaypointsFromNode(curNode, pedState.prevNodeId)
    pedState.waypoints = wps
    pedState.lastNodeId = lastId
    pedState.prevNodeId = prevId
    pedState.syncSeq = (pedState.syncSeq or 0) + 1
    sendSyncStateToPlayer(player, pedState)
end

local function handlePoolEvictRequest(category, entityIds)
    if category ~= "peds" or type(entityIds) ~= "table" then
        return
    end
    for i = 1, #entityIds do
        local ped = entityIds[i]
        if activePeds[ped] then
            despawnPed(ped, true)
        end
    end
end

local function handleElementStartSync(newSyncer)
    local ped = source
    local pedState = activePeds[ped]
    if not pedState or not isElement(ped) or isPedDead(ped) then
        return
    end
    if isElement(newSyncer) then
        sendSyncStateToPlayer(newSyncer, pedState)
    end
end

local function handleElementDestroy()
    local ped = source
    clearPedFromDamageThrottle(ped)
    if activePeds[ped] then
        activePeds[ped] = nil
        releasePedSlot(ped)
    end
end

local function handleConfigChanged(key, newValue)
    if key == "ped_density" and type(newValue) == "number" then
        cachedDensity = GtasaPedsLogic.clamp(newValue, 0, 1)
    elseif key == "angry_ped_chance" and type(newValue) == "number" then
        cachedAngryChance = GtasaPedsLogic.clamp(newValue, 0, 1)
    elseif key == "armed_ped_chance" and type(newValue) == "number" then
        cachedArmedChance = GtasaPedsLogic.clamp(newValue, 0, 1)
    end
end

local function handleUpdateCameraYaw(fwdX, fwdY)
    local player = client
    if not isElement(player) or getElementType(player) ~= "player" then
        return
    end
    local nowMs = getTickCount()
    local prev = playerCameraForward[player]
    if prev and (nowMs - prev.atMs) < CAMERA_YAW_THROTTLE_MS then
        return
    end
    if type(fwdX) ~= "number" or type(fwdY) ~= "number"
        or not GtasaPedsLogic.isFinite(fwdX) or not GtasaPedsLogic.isFinite(fwdY) then
        return
    end
    local len = math.sqrt((fwdX * fwdX) + (fwdY * fwdY))
    if len < 0.01 or len > 2.0 then
        return
    end
    playerCameraForward[player] = {
        fwdX = fwdX / len,
        fwdY = fwdY / len,
        atMs = nowMs,
    }
end

local function handlePlayerQuit()
    local player = source
    lastGunfireByPlayer[player] = nil
    lastDamageReportByPlayer[player] = nil
    lastDamageReportByPair[player] = nil
    playerCameraForward[player] = nil
    for ped, pedState in pairs(activePeds) do
        if isElement(ped)
            and (pedState.mode == "fight_melee" or pedState.mode == "fight_gun")
            and pedState.target == player then
            transitionToWalk(pedState, false)
            local syncer = getElementSyncer(ped)
            if isElement(syncer) and syncer ~= player then
                sendSyncStateToPlayer(syncer, pedState)
            end
        end
    end
end

local handleResourceStop
handleResourceStop = function()
    if mainTickTimer and isTimer(mainTickTimer) then
        killTimer(mainTickTimer)
        mainTickTimer = nil
    end
    for timer, _ in pairs(corpseTimers) do
        if isTimer(timer) then
            killTimer(timer)
        end
    end
    corpseTimers = {}

    local allPeds = {}
    for ped, _ in pairs(activePeds) do
        table.insert(allPeds, ped)
    end
    for i = 1, #allPeds do
        despawnPed(allPeds[i], true)
    end
    activePeds = {}
    lastGunfireByPlayer = {}
    lastDamageReportByPlayer = {}
    lastDamageReportByPair = {}
    playerCameraForward = {}
    spawnPickCursor = 1

    if type(removeEventHandler) == "function" then
        removeEventHandler("onPedDamage", root, handlePedDamage)
        removeEventHandler("onPedWasted", root, handlePedWasted)
        removeEventHandler("gtasa:peds:reportGunfire", resourceRoot, handleReportGunfire)
        removeEventHandler("gtasa:peds:requestWaypoints", resourceRoot, handleRequestWaypoints)
        removeEventHandler("gtasa:peds:reportPedDamage", resourceRoot, handleReportPedDamage)
        removeEventHandler("gtasa:peds:updateCameraYaw", resourceRoot, handleUpdateCameraYaw)
        removeEventHandler("gtasa:onPoolEvictRequest", root, handlePoolEvictRequest)
        removeEventHandler("onElementStartSync", root, handleElementStartSync)
        removeEventHandler("onElementDestroy", root, handleElementDestroy)
        removeEventHandler("gtasa:onConfigChanged", root, handleConfigChanged)
        removeEventHandler("onPlayerQuit", root, handlePlayerQuit)
        removeEventHandler("onResourceStop", resourceRoot, handleResourceStop)
    end
end

refreshConfig()
mainTickTimer = setTimer(runServerTick, GtasaPedsData.SERVER_TICK_MS, 0)

addEventHandler("onPedDamage", root, handlePedDamage)
addEventHandler("onPedWasted", root, handlePedWasted)
addEventHandler("gtasa:peds:reportGunfire", resourceRoot, handleReportGunfire)
addEventHandler("gtasa:peds:requestWaypoints", resourceRoot, handleRequestWaypoints)
addEventHandler("gtasa:peds:reportPedDamage", resourceRoot, handleReportPedDamage)
addEventHandler("gtasa:peds:updateCameraYaw", resourceRoot, handleUpdateCameraYaw)
addEventHandler("gtasa:onPoolEvictRequest", root, handlePoolEvictRequest)
addEventHandler("onElementStartSync", root, handleElementStartSync)
addEventHandler("onElementDestroy", root, handleElementDestroy)
addEventHandler("gtasa:onConfigChanged", root, handleConfigChanged)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onResourceStop", resourceRoot, handleResourceStop, false)

local loadedMock = package and package.loaded and package.loaded["tests.harness.mta_mock"]
if type(loadedMock) == "table" and type(loadedMock.registerExport) == "function" then
    loadedMock.registerExport("gtasa_peds", "getActivePedCount", getActivePedCount)
    loadedMock.registerExport("gtasa_peds", "isCivilianPed", isCivilianPed)
    loadedMock.registerExport("gtasa_peds", "triggerPanicAt", triggerPanicAt)
end
