-- luacheck: globals root resourceRoot source GtasaTrafficData
-- luacheck: globals addEvent addEventHandler triggerServerEvent setTimer killTimer isTimer
-- luacheck: globals isElement isElementSyncer isPedDead getPedOccupiedVehicle
-- luacheck: globals getElementPosition getElementRotation setElementRotation getElementVelocity getElementMatrix
-- luacheck: globals setPedControlState setPedAnalogControlState setPedCameraRotation processLineOfSight getTickCount
-- Client Syncer controller for gtasa_traffic (strict Lua 5.1.5, cache="false", <oop>false</oop>)

addEvent("gtasa:npcSyncState", true)

local SYNC_TICK_MS = 100
local WAYPOINT_REACH_DIST = 12.0
local WAYPOINT_REQUEST_COOLDOWN_MS = 800
local OBSTACLE_START_DIST = 3.2
local OBSTACLE_LOOKAHEAD_DIST = 14.0
local OBSTACLE_SIDE_LOOKAHEAD_DIST = 12.5
local OBSTACLE_FEELER_COS = math.cos(math.rad(24))
local OBSTACLE_FEELER_SIN = math.sin(math.rad(24))
local UNSTUCK_REVERSE_DURATION_MS = 1200
local MELEE_RANGE = 2.2
local MELEE_STOP_WALK_RANGE = 1.3
local SPRINT_CHASE_DIST = 5.0

local syncedPeds = {} -- [ped] = state
local syncTimer = nil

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

local function getForwardVector(veh, x, y, z, rotZ, targetWp)
    if type(getElementMatrix) == "function" then
        local mat = getElementMatrix(veh)
        if type(mat) == "table" and type(mat[2]) == "table" then
            local fx = tonumber(mat[2][1])
            local fy = tonumber(mat[2][2])
            local fz = tonumber(mat[2][3])
            if fx and fy and fz then
                local len = math.sqrt((fx * fx) + (fy * fy) + (fz * fz))
                if len > 1e-4 then
                    return fx / len, fy / len, fz / len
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
                return dx / len, dy / len, dz / len
            end
        end
    end

    local rad = math.rad(rotZ or 0)
    return -math.sin(rad), math.cos(rad), 0
end

local function castObstacleRay(veh, x, y, baseZ, dirX, dirY, dirZ, lookahead)
    local startX = x + (dirX * OBSTACLE_START_DIST)
    local startY = y + (dirY * OBSTACLE_START_DIST)
    local startZ = baseZ + (dirZ * OBSTACLE_START_DIST)
    local endX = x + (dirX * lookahead)
    local endY = y + (dirY * lookahead)
    local endZ = baseZ + (dirZ * lookahead)
    -- Disable static building/terrain checks so T-junctions and steep SF hills do not stall traffic
    local hit = processLineOfSight(
        startX, startY, startZ,
        endX, endY, endZ,
        false, true, true, true,
        false, false, false, false,
        veh
    )
    return hit == true
end

local function detectObstacles3Ray(veh, x, y, z, rotZ, targetWp)
    if type(processLineOfSight) ~= "function" then
        return false, false, false
    end
    local fwdX, fwdY, fwdZ = getForwardVector(veh, x, y, z, rotZ, targetWp)
    local baseZ = z + 0.7

    local centerHit = castObstacleRay(veh, x, y, baseZ, fwdX, fwdY, fwdZ, OBSTACLE_LOOKAHEAD_DIST)

    -- Left (+24 deg CCW) and Right (-24 deg CW) angled feeler rays in XY plane
    local leftX = (fwdX * OBSTACLE_FEELER_COS) - (fwdY * OBSTACLE_FEELER_SIN)
    local leftY = (fwdX * OBSTACLE_FEELER_SIN) + (fwdY * OBSTACLE_FEELER_COS)
    local rightX = (fwdX * OBSTACLE_FEELER_COS) + (fwdY * OBSTACLE_FEELER_SIN)
    local rightY = -(fwdX * OBSTACLE_FEELER_SIN) + (fwdY * OBSTACLE_FEELER_COS)

    local leftHit = castObstacleRay(veh, x, y, baseZ, leftX, leftY, fwdZ, OBSTACLE_SIDE_LOOKAHEAD_DIST)
    local rightHit = castObstacleRay(veh, x, y, baseZ, rightX, rightY, fwdZ, OBSTACLE_SIDE_LOOKAHEAD_DIST)

    return centerHit, leftHit, rightHit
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

local function updateCruise(ped, state, nowMs)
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
        local lastId = lastWp and lastWp.id or 0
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
    local baseSteer, baseTargetKmh = GtasaTrafficData.computeSteerAndSpeed(
        vx, vy, rz,
        targetWp.x, targetWp.y,
        baseKmh
    )

    local centerHit, leftHit, rightHit = detectObstacles3Ray(veh, vx, vy, vz, rz, targetWp)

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
        state.reverseSteer
    )

    if decision.startReverse then
        state.reverseUntilMs = nowMs + UNSTUCK_REVERSE_DURATION_MS
        state.reverseSteer = decision.reverseSteer
        state.stuckSinceMs = nil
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

local function updateFightMelee(ped, state)
    clearVehicleControls(ped)
    local target = state.target
    if not isElement(target) or isPedDead(target) then
        clearFootControls(ped)
        return
    end

    local px, py = getElementPosition(ped)
    local tx, ty = getElementPosition(target)
    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    local moving = dist > MELEE_STOP_WALK_RANGE
    applyPedFootHeading(ped, state, dx, dy, moving)

    if dist > MELEE_RANGE then
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "sprint", dist > SPRINT_CHASE_DIST)
        setPedControlState(ped, "fire", false)
        state.punchPhase = false
    else
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "forwards", moving)
        state.punchPhase = not state.punchPhase
        setPedControlState(ped, "fire", state.punchPhase)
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

    for ped, state in pairs(syncedPeds) do
        if not isElement(ped) or isPedDead(ped) then
            stale[#stale + 1] = ped
        elseif isElementSyncer(ped) then
            if state.mode == "cruise" then
                updateCruise(ped, state, nowMs)
            elseif state.mode == "fight_melee" then
                updateFightMelee(ped, state)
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
    syncedPeds[ped] = {
        ped = ped,
        vehicle = payload.vehicle,
        mode = payload.mode or "cruise",
        waypoints = type(payload.waypoints) == "table" and payload.waypoints or {},
        waypointIndex = 1,
        target = payload.target,
        threatX = payload.threatX,
        threatY = payload.threatY,
        punchPhase = false,
        requestedRefreshForId = nil,
        lastRequestTick = prev and prev.lastRequestTick or nil,
    }
end

local function handleClientElementDestroy()
    if syncedPeds[source] ~= nil then
        syncedPeds[source] = nil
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
end

addEventHandler("gtasa:npcSyncState", resourceRoot, handleNpcSyncState)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientResourceStart", resourceRoot, startClientSync)
addEventHandler("onClientResourceStop", resourceRoot, stopClientSync)

startClientSync()
