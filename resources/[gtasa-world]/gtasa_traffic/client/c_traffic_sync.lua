-- luacheck: globals root resourceRoot source localPlayer GtasaTrafficData
-- luacheck: globals addEvent addEventHandler triggerServerEvent setTimer killTimer isTimer
-- luacheck: globals isElement isElementSyncer isElementOnScreen isPedDead getPedOccupiedVehicle
-- luacheck: globals getVehicleController getVehicleOccupant getElementType
-- luacheck: globals getElementPosition getElementRotation setElementRotation getElementVelocity getElementMatrix
-- luacheck: globals getElementHealth
-- luacheck: globals setPedControlState setPedAnalogControlState setPedCameraRotation
-- luacheck: globals processLineOfSight getTrafficLightState getTickCount
-- Client Syncer controller for gtasa_traffic (strict Lua 5.1.5, cache="false", <oop>false</oop>)

addEvent("gtasa:npcSyncState", true)

local SYNC_TICK_MS = 150
local WAYPOINT_REACH_DIST = 12.0
local WAYPOINT_REQUEST_COOLDOWN_MS = 800
local OBSTACLE_START_DIST = 2.8
local OBSTACLE_LOOKAHEAD_DIST = 10.5
local OBSTACLE_SIDE_MIN_DIST = 6.0
local OBSTACLE_SIDE_MAX_DIST = 9.5
local OBSTACLE_UP_OFFSET = 0.35
local OBSTACLE_FEELER_COS = math.cos(math.rad(22))
local OBSTACLE_FEELER_SIN = math.sin(math.rad(22))
local ABANDONED_STATIONARY_MS = 3000
local REPORT_STUCK_THROTTLE_MS = 2500
local REPORT_STUCK_LOCAL_DIST = 45.0
local ROUND_ROBIN_THRESHOLD = 6
local MELEE_RANGE = 2.2
local MELEE_STOP_WALK_RANGE = 1.3
local SPRINT_CHASE_DIST = 5.0

local syncedPeds = {}         -- [ped] = state
local stationaryVehicles = {} -- [veh] = sinceMs
local syncTimer = nil
local raycastTickPhase = 0

local function setAnalogOrBool(ped, ctrl, value)
    if type(setPedAnalogControlState) == "function" then
        setPedAnalogControlState(ped, ctrl, value)
    elseif type(setPedControlState) == "function" then
        setPedControlState(ped, ctrl, value > 0.1)
    end
end

local function clearVehicleControls(ped)
    if not isElement(ped) then
        return
    end
    setAnalogOrBool(ped, "vehicle_left", 0)
    setAnalogOrBool(ped, "vehicle_right", 0)
    setAnalogOrBool(ped, "accelerate", 0)
    setAnalogOrBool(ped, "brake_reverse", 0)
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
    end
end

local function clearFootControls(ped)
    if not isElement(ped) or type(setPedControlState) ~= "function" then
        return
    end
    setPedControlState(ped, "forwards", false)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "fire", false)
end

local function dist2D(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    return math.sqrt((dx * dx) + (dy * dy))
end

local function getVehicleVectors(veh, x, y, z, rotZ, targetWp)
    local upX, upY, upZ = 0, 0, 1
    if type(getElementMatrix) == "function" then
        local mat = getElementMatrix(veh)
        if type(mat) == "table" then
            if type(mat[3]) == "table" then
                local ux = tonumber(mat[3][1])
                local uy = tonumber(mat[3][2])
                local uz = tonumber(mat[3][3])
                if ux and uy and uz then
                    local uLen = math.sqrt((ux * ux) + (uy * uy) + (uz * uz))
                    if uLen > 1e-4 then
                        upX, upY, upZ = ux / uLen, uy / uLen, uz / uLen
                    end
                end
            end
            if type(mat[2]) == "table" then
                local fx = tonumber(mat[2][1])
                local fy = tonumber(mat[2][2])
                local fz = tonumber(mat[2][3])
                if fx and fy and fz then
                    local len = math.sqrt((fx * fx) + (fy * fy) + (fz * fz))
                    if len > 1e-4 then
                        return fx / len, fy / len, fz / len, upX, upY, upZ
                    end
                end
            end
        end
    end

    if type(targetWp) == "table" then
        local tx = tonumber(targetWp.x)
        local ty = tonumber(targetWp.y)
        local tz = tonumber(targetWp.z)
        if tx and ty then
            local dx = tx - x
            local dy = ty - y
            local dz = tz and (tz - z) or 0
            local len = math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
            if len > 1e-4 then
                return dx / len, dy / len, dz / len, upX, upY, upZ
            end
        end
    end

    local rad = math.rad(rotZ or 0)
    return -math.sin(rad), math.cos(rad), 0, upX, upY, upZ
end

local function classifyHitElement(hitElem, nowMs)
    if not isElement(hitElem) then
        return "building"
    end
    local et = (type(getElementType) == "function") and getElementType(hitElem) or nil
    if et == "vehicle" then
        local driver = nil
        if type(getVehicleController) == "function" then
            driver = getVehicleController(hitElem)
        end
        if not isElement(driver) and type(getVehicleOccupant) == "function" then
            driver = getVehicleOccupant(hitElem, 0)
        end
        if not isElement(driver) then
            return "object"
        end

        local hvx, hvy, hvz = 0, 0, 0
        if type(getElementVelocity) == "function" then
            hvx, hvy, hvz = getElementVelocity(hitElem)
        end
        hvx = tonumber(hvx) or 0
        hvy = tonumber(hvy) or 0
        hvz = tonumber(hvz) or 0
        local hitSpeedKmh = math.sqrt((hvx * hvx) + (hvy * hvy) + (hvz * hvz)) * 180.0
        if hitSpeedKmh < 1.0 then
            local since = stationaryVehicles[hitElem]
            if since == nil then
                stationaryVehicles[hitElem] = nowMs
            elseif (nowMs - since) > ABANDONED_STATIONARY_MS then
                return "object"
            end
        else
            stationaryVehicles[hitElem] = nil
        end
        return "traffic"
    elseif et == "player" or et == "ped" then
        return "traffic"
    end
    return "object"
end

local function castObstacleRay(veh, baseX, baseY, baseZ, dirX, dirY, dirZ, lookahead, nowMs)
    local startX = baseX + (dirX * OBSTACLE_START_DIST)
    local startY = baseY + (dirY * OBSTACLE_START_DIST)
    local startZ = baseZ + (dirZ * OBSTACLE_START_DIST)
    local endX = baseX + (dirX * lookahead)
    local endY = baseY + (dirY * lookahead)
    local endZ = baseZ + (dirZ * lookahead)

    local hit, _, _, _, hitElem, _, _, nz = processLineOfSight(
        startX, startY, startZ,
        endX, endY, endZ,
        true, true, true, true,
        false, false, false, false,
        veh
    )
    if not hit then
        return false, nil
    end
    if hitElem == nil and type(nz) == "number" and nz >= GtasaTrafficData.GROUND_NORMAL_Z_THRESHOLD then
        return false, nil
    end
    return true, classifyHitElement(hitElem, nowMs)
end

local function detectObstacles3Ray(veh, x, y, z, rotZ, targetWp, speedKmh, nowMs)
    if type(processLineOfSight) ~= "function" then
        return false, false, false, nil
    end
    local fwdX, fwdY, fwdZ, upX, upY, upZ = getVehicleVectors(veh, x, y, z, rotZ, targetWp)
    local baseX = x + (upX * OBSTACLE_UP_OFFSET)
    local baseY = y + (upY * OBSTACLE_UP_OFFSET)
    local baseZ = z + (upZ * OBSTACLE_UP_OFFSET)

    local centerHit, centerKind = castObstacleRay(
        veh, baseX, baseY, baseZ,
        fwdX, fwdY, fwdZ,
        OBSTACLE_LOOKAHEAD_DIST,
        nowMs
    )

    local sideLookahead = GtasaTrafficData.clamp(
        6.0 + ((tonumber(speedKmh) or 0) * 0.08),
        OBSTACLE_SIDE_MIN_DIST,
        OBSTACLE_SIDE_MAX_DIST
    )

    -- Left (+22 deg CCW) and Right (-22 deg CW) angled feeler rays in XY plane
    local leftX = (fwdX * OBSTACLE_FEELER_COS) - (fwdY * OBSTACLE_FEELER_SIN)
    local leftY = (fwdX * OBSTACLE_FEELER_SIN) + (fwdY * OBSTACLE_FEELER_COS)
    local rightX = (fwdX * OBSTACLE_FEELER_COS) + (fwdY * OBSTACLE_FEELER_SIN)
    local rightY = -(fwdX * OBSTACLE_FEELER_SIN) + (fwdY * OBSTACLE_FEELER_COS)

    local leftHit = castObstacleRay(veh, baseX, baseY, baseZ, leftX, leftY, fwdZ, sideLookahead, nowMs)
    local rightHit = castObstacleRay(veh, baseX, baseY, baseZ, rightX, rightY, fwdZ, sideLookahead, nowMs)

    return centerHit, leftHit, rightHit, centerKind
end

local function applySteerControls(ped, steer)
    if steer > 0 then
        setAnalogOrBool(ped, "vehicle_left", steer)
        setAnalogOrBool(ped, "vehicle_right", 0)
    elseif steer < 0 then
        setAnalogOrBool(ped, "vehicle_left", 0)
        setAnalogOrBool(ped, "vehicle_right", -steer)
    else
        setAnalogOrBool(ped, "vehicle_left", 0)
        setAnalogOrBool(ped, "vehicle_right", 0)
    end
end

local function applyPedFootHeading(ped, state, dx, dy, isMoving)
    local heading = GtasaTrafficData.computeHeadingMTA(dx, dy)
    if type(setPedCameraRotation) == "function" then
        local camRot = GtasaTrafficData.computePedCameraRotation(dx, dy)
        setPedCameraRotation(ped, camRot)
        if not isMoving or not state.rotInitialized then
            setElementRotation(ped, 0, 0, heading)
            state.rotInitialized = true
        end
    else
        setElementRotation(ped, 0, 0, heading)
    end
end

local function applyBrakeHoldControls(ped, speedKmh)
    setAnalogOrBool(ped, "accelerate", 0)
    if speedKmh > 3 then
        setAnalogOrBool(ped, "brake_reverse", 1.0)
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "handbrake", false)
        end
    else
        -- Never press brake_reverse when stopped/crawling; in GTA:SA it engages reverse gear
        setAnalogOrBool(ped, "brake_reverse", 0)
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "handbrake", true)
        end
    end
end

local function updateHardStuckAnchor(ped, veh, state, vx, vy, vz, stoppedForLight, nowMs)
    local hardRadius = (GtasaTrafficData and GtasaTrafficData.HARD_STUCK_RADIUS) or 4.0
    local hardDespawnMs = (GtasaTrafficData and GtasaTrafficData.HARD_STUCK_DESPAWN_MS) or 10000

    if stoppedForLight or state.anchorX == nil or state.anchorY == nil or state.anchorSinceMs == nil then
        state.anchorX = vx
        state.anchorY = vy
        state.anchorSinceMs = nowMs
        return
    end

    if dist2D(vx, vy, state.anchorX, state.anchorY) >= hardRadius then
        state.anchorX = vx
        state.anchorY = vy
        state.anchorSinceMs = nowMs
        return
    end

    if (nowMs - state.anchorSinceMs) < hardDespawnMs then
        return
    end

    local onScreen = (type(isElementOnScreen) == "function") and isElementOnScreen(veh) or false
    local farFromLocal = true
    if isElement(localPlayer) then
        local lpx, lpy, lpz = getElementPosition(localPlayer)
        if type(lpx) == "number" and type(lpy) == "number" and type(lpz) == "number" then
            local dx = vx - lpx
            local dy = vy - lpy
            local dz = vz - lpz
            local dist3D = math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
            farFromLocal = (dist3D > REPORT_STUCK_LOCAL_DIST)
        end
    end

    if (not onScreen) or farFromLocal then
        if state.lastStuckReportTick == nil or (nowMs - state.lastStuckReportTick) >= REPORT_STUCK_THROTTLE_MS then
            state.lastStuckReportTick = nowMs
            triggerServerEvent("gtasa:traffic:reportStuck", resourceRoot, ped)
        end
    end
end

local function updateCruise(ped, state, nowMs, refreshRays)
    local veh = getPedOccupiedVehicle(ped)
    if not isElement(veh) then
        clearVehicleControls(ped)
        return
    end

    local vx, vy, vz = getElementPosition(veh)
    local _, _, rz = getElementRotation(veh)
    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0

    local wps = state.waypoints
    if type(wps) ~= "table" or #wps == 0 then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", (speedKmh > 2) and 0.5 or 0)
        return
    end

    local idx = state.waypointIndex or 1
    while idx <= #wps do
        local wp = wps[idx]
        if dist2D(vx, vy, wp.x, wp.y) < WAYPOINT_REACH_DIST then
            idx = idx + 1
        else
            break
        end
    end
    state.waypointIndex = idx

    -- Request waypoint refresh when approaching penultimate waypoint
    if idx >= (#wps - 1) then
        local lastWp = wps[#wps]
        local lastId = lastWp and (lastWp.id or lastWp.nodeId) or 0
        if state.requestedRefreshForId ~= lastId
            and (nowMs - (state.lastRequestTick or -WAYPOINT_REQUEST_COOLDOWN_MS)) >= WAYPOINT_REQUEST_COOLDOWN_MS then
            state.requestedRefreshForId = lastId
            state.lastRequestTick = nowMs
            triggerServerEvent("gtasa:traffic:requestWaypoints", resourceRoot, ped)
        end
    end

    local targetWp = wps[idx] or wps[#wps]
    if not targetWp then
        clearVehicleControls(ped)
        return
    end

    local baseKmh = GtasaTrafficData.speedLevelToKmh(targetWp.speed)
    local baseSteer, baseTargetKmh, distToWp = GtasaTrafficData.computeSteerAndSpeed(
        vx, vy, rz,
        targetWp.x, targetWp.y,
        baseKmh
    )

    -- Check native traffic light state when approaching a signalized waypoint
    local wpId = targetWp.id or targetWp.nodeId
    if state.lightWaitWpId ~= wpId then
        state.lightWaitWpId = wpId
        state.lightWaitSinceMs = nil
    end
    local lightState = (type(getTrafficLightState) == "function") and getTrafficLightState() or 0
    local tlPhase = tonumber(targetWp.tl) or 0
    local lightWaitMs = (state.lightWaitSinceMs ~= nil) and math.max(0, nowMs - state.lightWaitSinceMs) or 0
    local stoppedForLight = GtasaTrafficData.shouldStopForTrafficLight(lightState, tlPhase, distToWp, lightWaitMs)
    if stoppedForLight then
        if state.lightWaitSinceMs == nil then
            state.lightWaitSinceMs = nowMs
        end
        state.stuckSinceMs = nil
        updateHardStuckAnchor(ped, veh, state, vx, vy, vz, true, nowMs)
        applySteerControls(ped, baseSteer)
        applyBrakeHoldControls(ped, speedKmh)
        return
    else
        state.lightWaitSinceMs = nil
    end

    updateHardStuckAnchor(ped, veh, state, vx, vy, vz, false, nowMs)

    local centerHit, leftHit, rightHit, centerKind
    if refreshRays ~= false or not state.hasRayCache then
        centerHit, leftHit, rightHit, centerKind = detectObstacles3Ray(
            veh, vx, vy, vz, rz, targetWp, speedKmh, nowMs
        )
        state.cachedCenterHit = centerHit
        state.cachedLeftHit = leftHit
        state.cachedRightHit = rightHit
        state.cachedCenterKind = centerKind
        state.hasRayCache = true
    else
        centerHit = state.cachedCenterHit == true
        leftHit = state.cachedLeftHit == true
        rightHit = state.cachedRightHit == true
        centerKind = state.cachedCenterKind
    end

    local isReversing = (state.reverseUntilMs ~= nil) and (nowMs < state.reverseUntilMs)
    if not isReversing then
        state.reverseUntilMs = nil
        if speedKmh < 3.0 then
            if state.stuckSinceMs == nil then
                state.stuckSinceMs = nowMs
            end
        else
            state.stuckSinceMs = nil
        end
    end

    local stuckMs = (state.stuckSinceMs ~= nil) and math.max(0, nowMs - state.stuckSinceMs) or 0
    local decision = GtasaTrafficData.computeObstacleAvoidance(
        baseSteer,
        baseTargetKmh,
        centerHit,
        leftHit,
        rightHit,
        speedKmh,
        stuckMs,
        isReversing,
        state.reverseSteer,
        centerKind,
        targetWp.lanes
    )

    if decision.startReverse then
        local revDuration = (GtasaTrafficData and GtasaTrafficData.UNSTUCK_REVERSE_DURATION_MS) or 1800
        state.reverseUntilMs = nowMs + revDuration
        state.reverseAttempts = (state.reverseAttempts or 0) + 1
        local rSteer = decision.reverseSteer or -0.85
        if (state.reverseAttempts % 2) == 0 then
            rSteer = -rSteer
        end
        if state.lastReverseSteer ~= nil and rSteer == state.lastReverseSteer then
            rSteer = -rSteer
        end
        state.lastReverseSteer = rSteer
        state.reverseSteer = rSteer
        decision.steer = rSteer
        state.stuckSinceMs = nil

        if state.waypointIndex < #wps then
            state.waypointIndex = state.waypointIndex + 1
        end
        if (nowMs - (state.lastRequestTick or -WAYPOINT_REQUEST_COOLDOWN_MS)) >= WAYPOINT_REQUEST_COOLDOWN_MS then
            state.lastRequestTick = nowMs
            triggerServerEvent("gtasa:traffic:requestWaypoints", resourceRoot, ped)
        end
    end

    applySteerControls(ped, decision.steer)

    if decision.mode == "reverse" then
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "handbrake", false)
        end
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.75)
        return
    end

    if decision.mode == "brake" then
        applyBrakeHoldControls(ped, speedKmh)
        return
    end

    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
    end

    local targetKmh = decision.targetKmh
    if speedKmh < (targetKmh - 2.0) then
        local throttle = GtasaTrafficData.clamp((targetKmh - speedKmh) / 25.0, 0.25, 1.0)
        setAnalogOrBool(ped, "accelerate", throttle)
        setAnalogOrBool(ped, "brake_reverse", 0)
    elseif speedKmh > (targetKmh + 5.0) then
        local brake = GtasaTrafficData.clamp((speedKmh - targetKmh) / 30.0, 0.2, 0.8)
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", brake)
    else
        setAnalogOrBool(ped, "accelerate", 0.2)
        setAnalogOrBool(ped, "brake_reverse", 0)
    end
end

local function updateFightMelee(ped, state, nowMs)
    clearVehicleControls(ped)
    local target = state.target
    if not isElement(target) or isPedDead(target) then
        clearFootControls(ped)
        return
    end

    if nowMs < (state.staggerUntilMs or 0) then
        state.punchActive = false
        setPedControlState(ped, "fire", false)
        setPedControlState(ped, "forwards", false)
        setPedControlState(ped, "sprint", false)
        return
    end

    local px, py = getElementPosition(ped)
    local tx, ty = getElementPosition(target)
    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    local moving = dist > MELEE_STOP_WALK_RANGE
    applyPedFootHeading(ped, state, dx, dy, true)

    if dist > MELEE_RANGE then
        state.punchActive = false
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "sprint", dist > SPRINT_CHASE_DIST)
        setPedControlState(ped, "fire", false)
    else
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "forwards", moving)
        local cooldownMs = (GtasaTrafficData and GtasaTrafficData.MELEE_PUNCH_COOLDOWN_MS) or 700
        if not state.punchActive and nowMs >= (state.nextPunchAtMs or 0) then
            state.punchActive = true
            state.nextPunchAtMs = nowMs + cooldownMs
            setPedControlState(ped, "fire", true)
        else
            state.punchActive = false
            setPedControlState(ped, "fire", false)
        end
    end
end

local function updateFlee(ped, state)
    clearVehicleControls(ped)
    local px, py = getElementPosition(ped)
    local threatX = tonumber(state.threatX) or px
    local threatY = tonumber(state.threatY) or (py + 1.0)
    local dx = px - threatX
    local dy = py - threatY
    if math.abs(dx) < 0.05 and math.abs(dy) < 0.05 then
        dx = 0
        dy = -1
    end
    applyPedFootHeading(ped, state, dx, dy, true)
    setPedControlState(ped, "fire", false)
    setPedControlState(ped, "forwards", true)
    setPedControlState(ped, "sprint", true)
end

local function syncTick()
    local nowMs = getTickCount()
    local stale = {}
    local cruiseCount = 0

    for ped, state in pairs(syncedPeds) do
        if isElement(ped) and not isPedDead(ped) and isElementSyncer(ped) and state.mode == "cruise" then
            cruiseCount = cruiseCount + 1
        end
    end

    raycastTickPhase = (raycastTickPhase + 1) % 3
    local useRoundRobin = (cruiseCount > ROUND_ROBIN_THRESHOLD)
    local cruiseIdx = 0

    for ped, state in pairs(syncedPeds) do
        if not isElement(ped) or isPedDead(ped) then
            stale[#stale + 1] = ped
        elseif isElementSyncer(ped) then
            local curHp = (type(getElementHealth) == "function") and getElementHealth(ped) or nil
            if type(curHp) == "number" then
                if state.mode == "fight_melee" and type(state.lastHealth) == "number" and curHp < state.lastHealth then
                    local staggerMs = (GtasaTrafficData and GtasaTrafficData.MELEE_STAGGER_MS) or 750
                    state.staggerUntilMs = nowMs + staggerMs
                end
                state.lastHealth = curHp
            end
            if state.mode == "cruise" then
                cruiseIdx = cruiseIdx + 1
                local refreshRays = (not useRoundRobin) or (((cruiseIdx - 1) % 3) == raycastTickPhase)
                updateCruise(ped, state, nowMs, refreshRays)
            elseif state.mode == "fight_melee" then
                updateFightMelee(ped, state, nowMs)
            elseif state.mode == "flee" then
                updateFlee(ped, state)
            else
                clearVehicleControls(ped)
                clearFootControls(ped)
                stale[#stale + 1] = ped
            end
        end
    end

    for i = 1, #stale do
        local deadPed = stale[i]
        if isElement(deadPed) then
            clearVehicleControls(deadPed)
            clearFootControls(deadPed)
        end
        syncedPeds[deadPed] = nil
    end
end

local function handleNpcSyncState(payload)
    if type(payload) ~= "table" or not isElement(payload.ped) then
        return
    end
    local ped = payload.ped
    if payload.mode == "dead" or payload.mode == "despawn" then
        clearVehicleControls(ped)
        clearFootControls(ped)
        syncedPeds[ped] = nil
        return
    end

    local prev = syncedPeds[ped]
    local nextMode = payload.mode or "cruise"
    local keepCruise = (prev ~= nil) and (prev.mode == "cruise") and (nextMode == "cruise")
    local keepMelee = (prev ~= nil) and (prev.mode == "fight_melee") and (nextMode == "fight_melee")
    local initialHp = (type(getElementHealth) == "function") and getElementHealth(ped) or nil
    syncedPeds[ped] = {
        ped = ped,
        vehicle = payload.vehicle,
        mode = nextMode,
        waypoints = type(payload.waypoints) == "table" and payload.waypoints or {},
        waypointIndex = 1,
        target = payload.target,
        threatX = payload.threatX,
        threatY = payload.threatY,
        punchActive = keepMelee and (prev.punchActive == true) or false,
        nextPunchAtMs = keepMelee and prev.nextPunchAtMs or 0,
        staggerUntilMs = keepMelee and prev.staggerUntilMs or nil,
        lastHealth = (keepMelee and prev.lastHealth ~= nil) and prev.lastHealth or initialHp,
        requestedRefreshForId = nil,
        lastRequestTick = prev and prev.lastRequestTick or nil,
        anchorX = keepCruise and prev.anchorX or nil,
        anchorY = keepCruise and prev.anchorY or nil,
        anchorSinceMs = keepCruise and prev.anchorSinceMs or nil,
        lastStuckReportTick = keepCruise and prev.lastStuckReportTick or nil,
        reverseUntilMs = keepCruise and prev.reverseUntilMs or nil,
        reverseSteer = keepCruise and prev.reverseSteer or nil,
        reverseAttempts = keepCruise and prev.reverseAttempts or 0,
        lastReverseSteer = keepCruise and prev.lastReverseSteer or nil,
        stuckSinceMs = keepCruise and prev.stuckSinceMs or nil,
        lightWaitWpId = keepCruise and prev.lightWaitWpId or nil,
        lightWaitSinceMs = keepCruise and prev.lightWaitSinceMs or nil,
        cachedCenterHit = keepCruise and prev.cachedCenterHit or false,
        cachedLeftHit = keepCruise and prev.cachedLeftHit or false,
        cachedRightHit = keepCruise and prev.cachedRightHit or false,
        cachedCenterKind = keepCruise and prev.cachedCenterKind or nil,
        hasRayCache = keepCruise and prev.hasRayCache or false,
    }
end

local function handleClientPedDamage(_attacker, _weapon, _bodypart, loss)
    local ped = source
    local state = syncedPeds[ped]
    if not state or state.mode ~= "fight_melee" then
        return
    end
    if not isElement(ped) or isPedDead(ped) then
        return
    end
    local numLoss = tonumber(loss) or 0
    if numLoss <= 0 then
        return
    end
    local nowMs = getTickCount()
    local staggerMs = (GtasaTrafficData and GtasaTrafficData.MELEE_STAGGER_MS) or 750
    state.staggerUntilMs = nowMs + staggerMs
    if type(getElementHealth) == "function" then
        local curHp = getElementHealth(ped)
        if type(curHp) == "number" then
            state.lastHealth = math.max(0, curHp - numLoss)
        end
    end
end

local function handleClientElementDestroy()
    if syncedPeds[source] ~= nil then
        syncedPeds[source] = nil
    end
    if stationaryVehicles[source] ~= nil then
        stationaryVehicles[source] = nil
    end
end

local function startClientSync()
    if not isTimer(syncTimer) then
        syncTimer = setTimer(syncTick, SYNC_TICK_MS, 0)
    end
end

local function stopClientSync()
    if isTimer(syncTimer) then
        killTimer(syncTimer)
        syncTimer = nil
    end
    for ped, _ in pairs(syncedPeds) do
        if isElement(ped) then
            clearVehicleControls(ped)
            clearFootControls(ped)
        end
    end
    syncedPeds = {}
    stationaryVehicles = {}
end

addEventHandler("gtasa:npcSyncState", resourceRoot, handleNpcSyncState)
addEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientResourceStart", resourceRoot, startClientSync)
addEventHandler("onClientResourceStop", resourceRoot, stopClientSync)

startClientSync()
