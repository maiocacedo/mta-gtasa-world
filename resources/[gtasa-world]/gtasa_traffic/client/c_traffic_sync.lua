-- luacheck: globals root resourceRoot source localPlayer GtasaTrafficData
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerServerEvent setTimer killTimer isTimer
-- luacheck: globals isElement isElementSyncer isElementOnScreen isPedDead getPedOccupiedVehicle
-- luacheck: globals getVehicleController getVehicleOccupant getElementType
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementVelocity setElementVelocity getElementMatrix
-- luacheck: globals getElementDistanceFromCentreOfMassToBaseOfModel getCameraMatrix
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
local MAX_CONCURRENT_RECOVERY = 2
local RECOVERY_STATIC_TRIGGER_MS = 2000
local RECOVERY_VEHICLE_TRIGGER_MS = 4500
local RECOVERY_FLEE_TRIGGER_MS = 1200
local RECOVERY_FAN_LEN = 12.0
local RECOVERY_REAR_RAY_LEN = 5.0
local RECOVERY_REAR_BUMPER_OFFSET = 2.6
local RECOVERY_REAR_ABORT_DIST = 2.0
local RECOVERY_REVERSE_CLEARANCE_DIST = 4.5
local RECOVERY_REVERSE_TIMEOUT_MS = 2400
local RECOVERY_EXIT_DISPLACEMENT = 8.0
local RECOVERY_MAX_DURATION_MS = 6000
local RECOVERY_LIGHT_QUEUE_MAX_DIST = 90.0
local RECOVERY_FAN_ANGLES = { -65, -28, 0, 28, 65 }
local RECOVERY_FAN_COS = {}
local RECOVERY_FAN_SIN = {}
for i = 1, #RECOVERY_FAN_ANGLES do
    local rad = math.rad(RECOVERY_FAN_ANGLES[i])
    RECOVERY_FAN_COS[i] = math.cos(rad)
    RECOVERY_FAN_SIN[i] = math.sin(rad)
end

local syncedPeds = {}         -- [ped] = state
local stationaryVehicles = {} -- [veh] = sinceMs
local activeRecoveryPeds = {} -- [ped] = true
local syncTimer = nil
local raycastTickPhase = 0
local CAM_YAW_MIN_INTERVAL_MS = 250
local CAM_YAW_HEARTBEAT_MS = 4000
local CAM_YAW_DOT_THRESHOLD = math.cos(math.rad(12))
local lastCamFwdX = nil
local lastCamFwdY = nil
local lastCamSentMs = nil
local lastVehicleAlertMs = {} -- [veh] = lastMs
local lastPedAlertMs = {}     -- [ped] = lastMs
local lastAmbientAlertMs = nil

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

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

local function releaseRecoverySlot(ped, state)
    if ped ~= nil then
        activeRecoveryPeds[ped] = nil
    end
    if type(state) == "table" then
        state.recovery = nil
    end
end

local function countActiveRecovery()
    local count = 0
    local toPrune = nil
    for ped, _ in pairs(activeRecoveryPeds) do
        local st = syncedPeds[ped]
        if st and st.recovery ~= nil and isElement(ped) and not isPedDead(ped) and isElementSyncer(ped) then
            count = count + 1
        else
            toPrune = toPrune or {}
            toPrune[#toPrune + 1] = ped
        end
    end
    if toPrune then
        for i = 1, #toPrune do
            local p = toPrune[i]
            releaseRecoverySlot(p, syncedPeds[p])
        end
    end
    return count
end

local function tryAcquireRecoverySlot(ped, state, vx, vy, nowMs)
    if activeRecoveryPeds[ped] == true and state.recovery ~= nil then
        return true
    end
    if countActiveRecovery() >= MAX_CONCURRENT_RECOVERY then
        return false
    end
    activeRecoveryPeds[ped] = true
    state.recovery = {
        phase = "reverse",
        startedAt = nowMs,
        startX = vx,
        startY = vy,
        phaseStartedAt = nowMs,
        phaseStartX = vx,
        phaseStartY = vy,
        reverseSteer = nil,
    }
    state.reverseUntilMs = nil
    state.stuckSinceMs = nil
    return true
end

local function getVehicleDriverPed(vehElem)
    if not isElement(vehElem) then
        return nil
    end
    local driver = nil
    if type(getVehicleController) == "function" then
        driver = getVehicleController(vehElem)
    end
    if not isElement(driver) and type(getVehicleOccupant) == "function" then
        driver = getVehicleOccupant(vehElem, 0)
    end
    return driver
end

local function isOccupiedVehicleElement(elem)
    if not isElement(elem) then
        return false
    end
    local et = (type(getElementType) == "function") and getElementType(elem) or nil
    if et ~= "vehicle" then
        return false
    end
    return isElement(getVehicleDriverPed(elem))
end

local function isVehicleBlockedAtLight(hitElem, lightState, waypoints, startIdx, vx, vy)
    if not isOccupiedVehicleElement(hitElem) then
        return false
    end
    local driver = getVehicleDriverPed(hitElem)
    local driverState = driver and syncedPeds[driver] or nil
    if driverState and (driverState.stoppedForLight == true or driverState.queuedForLight == true) then
        return true
    end
    if type(waypoints) == "table" and vx ~= nil and vy ~= nil then
        local fromIdx = startIdx or 1
        if fromIdx < 1 then
            fromIdx = 1
        end
        for i = fromIdx, #waypoints do
            local wp = waypoints[i]
            if type(wp) == "table" and type(wp.x) == "number" and type(wp.y) == "number" then
                if dist2D(vx, vy, wp.x, wp.y) <= RECOVERY_LIGHT_QUEUE_MAX_DIST then
                    local tlPhase = tonumber(wp.tl) or 0
                    if tlPhase == 1 or tlPhase == 2 then
                        return GtasaTrafficData.shouldStopForTrafficLight(lightState, tlPhase, 12.0, 0) == true
                    end
                end
            end
        end
    end
    return false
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

local function classifyHitElement(hitElem, nowMs, suppressAbandoned)
    if not isElement(hitElem) then
        return "building"
    end
    local et = (type(getElementType) == "function") and getElementType(hitElem) or nil
    if et == "vehicle" then
        local driver = getVehicleDriverPed(hitElem)
        if not isElement(driver) then
            return "object"
        end
        if suppressAbandoned == true then
            return "traffic"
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

local function castObstacleRay(veh, baseX, baseY, baseZ, dirX, dirY, dirZ, lookahead, nowMs, suppressAbandoned)
    local startX = baseX + (dirX * OBSTACLE_START_DIST)
    local startY = baseY + (dirY * OBSTACLE_START_DIST)
    local startZ = baseZ + (dirZ * OBSTACLE_START_DIST)
    local endX = baseX + (dirX * lookahead)
    local endY = baseY + (dirY * lookahead)
    local endZ = baseZ + (dirZ * lookahead)

    local hit, hx, hy, hz, hitElem, _, _, nz = processLineOfSight(
        startX, startY, startZ,
        endX, endY, endZ,
        true, true, true, true,
        false, false, false, false,
        veh
    )
    if not hit then
        return false, nil, lookahead, nil
    end
    if hitElem == nil and type(nz) == "number" and nz >= GtasaTrafficData.GROUND_NORMAL_Z_THRESHOLD then
        return false, nil, lookahead, nil
    end
    local hitDist = OBSTACLE_START_DIST
    if type(hx) == "number" and type(hy) == "number" and type(hz) == "number" then
        local dx = hx - baseX
        local dy = hy - baseY
        local dz = hz - baseZ
        hitDist = math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
    end
    return true, classifyHitElement(hitElem, nowMs, suppressAbandoned), hitDist, hitElem
end

local function detectObstacles3Ray(veh, x, y, z, rotZ, targetWp, speedKmh, nowMs)
    if type(processLineOfSight) ~= "function" then
        return false, false, false, nil, nil
    end
    local fwdX, fwdY, fwdZ, upX, upY, upZ = getVehicleVectors(veh, x, y, z, rotZ, targetWp)
    local baseX = x + (upX * OBSTACLE_UP_OFFSET)
    local baseY = y + (upY * OBSTACLE_UP_OFFSET)
    local baseZ = z + (upZ * OBSTACLE_UP_OFFSET)

    local centerHit, centerKind, _, centerElem = castObstacleRay(
        veh, baseX, baseY, baseZ,
        fwdX, fwdY, fwdZ,
        OBSTACLE_LOOKAHEAD_DIST,
        nowMs,
        false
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

    local leftHit = castObstacleRay(veh, baseX, baseY, baseZ, leftX, leftY, fwdZ, sideLookahead, nowMs, false)
    local rightHit = castObstacleRay(veh, baseX, baseY, baseZ, rightX, rightY, fwdZ, sideLookahead, nowMs, false)

    return centerHit, leftHit, rightHit, centerKind, centerElem
end

local function scanRecovery5Ray(veh, x, y, z, rotZ, targetWp)
    local fwdX, fwdY, fwdZ, upX, upY, upZ = getVehicleVectors(veh, x, y, z, rotZ, targetWp)
    local baseX = x + (upX * OBSTACLE_UP_OFFSET)
    local baseY = y + (upY * OBSTACLE_UP_OFFSET)
    local baseZ = z + (upZ * OBSTACLE_UP_OFFSET)
    local dists = {}

    if type(processLineOfSight) ~= "function" then
        for i = 1, #RECOVERY_FAN_ANGLES do
            dists[i] = RECOVERY_FAN_LEN
        end
        return dists, RECOVERY_FAN_LEN, RECOVERY_FAN_LEN * 2, RECOVERY_FAN_LEN * 2,
            baseX, baseY, baseZ, fwdX, fwdY, fwdZ
    end

    for i = 1, #RECOVERY_FAN_ANGLES do
        local c = RECOVERY_FAN_COS[i]
        local s = RECOVERY_FAN_SIN[i]
        local dirX = (fwdX * c) - (fwdY * s)
        local dirY = (fwdX * s) + (fwdY * c)
        local startX = baseX + (dirX * OBSTACLE_START_DIST)
        local startY = baseY + (dirY * OBSTACLE_START_DIST)
        local startZ = baseZ + (fwdZ * OBSTACLE_START_DIST)
        local endX = baseX + (dirX * RECOVERY_FAN_LEN)
        local endY = baseY + (dirY * RECOVERY_FAN_LEN)
        local endZ = baseZ + (fwdZ * RECOVERY_FAN_LEN)

        local hit, hx, hy, hz, hitElem, _, _, nz = processLineOfSight(
            startX, startY, startZ,
            endX, endY, endZ,
            true, true, true, true,
            false, false, false, false,
            veh
        )
        local isGround = (hitElem == nil and type(nz) == "number"
            and nz >= GtasaTrafficData.GROUND_NORMAL_Z_THRESHOLD)
        if not hit or isGround then
            dists[i] = RECOVERY_FAN_LEN
        elseif type(hx) == "number" and type(hy) == "number" and type(hz) == "number" then
            local dx = hx - baseX
            local dy = hy - baseY
            local dz = hz - baseZ
            dists[i] = math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
        else
            dists[i] = OBSTACLE_START_DIST
        end
    end

    local rightScore = dists[1] + dists[2]
    local centerClearDist = dists[3]
    local leftScore = dists[4] + dists[5]
    return dists, centerClearDist, leftScore, rightScore, baseX, baseY, baseZ, fwdX, fwdY, fwdZ
end

local function castRecoveryRearRay(veh, baseX, baseY, baseZ, fwdX, fwdY, fwdZ)
    if type(processLineOfSight) ~= "function" then
        return RECOVERY_REAR_RAY_LEN
    end
    local sx = baseX - (fwdX * RECOVERY_REAR_BUMPER_OFFSET)
    local sy = baseY - (fwdY * RECOVERY_REAR_BUMPER_OFFSET)
    local sz = baseZ - (fwdZ * RECOVERY_REAR_BUMPER_OFFSET)
    local ex = sx - (fwdX * RECOVERY_REAR_RAY_LEN)
    local ey = sy - (fwdY * RECOVERY_REAR_RAY_LEN)
    local ez = sz - (fwdZ * RECOVERY_REAR_RAY_LEN)

    local hit, hx, hy, hz, hitElem, _, _, nz = processLineOfSight(
        sx, sy, sz,
        ex, ey, ez,
        true, true, true, true,
        false, false, false, false,
        veh
    )
    if not hit or (hitElem == nil and type(nz) == "number" and nz >= GtasaTrafficData.GROUND_NORMAL_Z_THRESHOLD) then
        return RECOVERY_REAR_RAY_LEN
    end
    if type(hx) == "number" and type(hy) == "number" and type(hz) == "number" then
        local dx = hx - sx
        local dy = hy - sy
        local dz = hz - sz
        return math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
    end
    return 0.0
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

local function stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, targetWp, baseSteer, nowMs)
    local rec = state.recovery
    if type(rec) ~= "table" then
        return false
    end

    local dists, centerClearDist, leftScore, rightScore, baseX, baseY, baseZ, fwdX, fwdY, fwdZ =
        scanRecovery5Ray(veh, vx, vy, vz, rz, targetWp)

    local elapsed = math.max(0, nowMs - rec.startedAt)
    local totalDisp = dist2D(vx, vy, rec.startX, rec.startY)
    if elapsed >= RECOVERY_MAX_DURATION_MS
        or (totalDisp >= RECOVERY_EXIT_DISPLACEMENT and centerClearDist >= (RECOVERY_FAN_LEN - 0.5)) then
        releaseRecoverySlot(ped, state)
        state.recoveryBlockSinceMs = nil
        state.recoveryBlockKind = nil
        return false
    end

    if rec.phase == "reverse" then
        local rearClearDist = castRecoveryRearRay(veh, baseX, baseY, baseZ, fwdX, fwdY, fwdZ)
        local backedDist = dist2D(vx, vy, rec.phaseStartX, rec.phaseStartY)
        local phaseElapsed = math.max(0, nowMs - rec.phaseStartedAt)

        if rec.reverseSteer == nil then
            rec.reverseSteer = (leftScore >= rightScore) and -0.85 or 0.85
        end

        if backedDist >= RECOVERY_REVERSE_CLEARANCE_DIST
            or phaseElapsed >= RECOVERY_REVERSE_TIMEOUT_MS
            or rearClearDist < RECOVERY_REAR_ABORT_DIST
            or (centerClearDist >= 8.5 and backedDist >= 2.0) then
            rec.phase = "forward"
            rec.phaseStartedAt = nowMs
            rec.phaseStartX = vx
            rec.phaseStartY = vy
        else
            applySteerControls(ped, rec.reverseSteer)
            if type(setPedControlState) == "function" then
                setPedControlState(ped, "handbrake", false)
            end
            setAnalogOrBool(ped, "accelerate", 0)
            setAnalogOrBool(ped, "brake_reverse", 0.75)
            return true
        end
    end

    local phaseElapsed = math.max(0, nowMs - rec.phaseStartedAt)
    if centerClearDist < 4.0 and speedKmh < 3.0 and phaseElapsed >= 900
        and (elapsed + 1200) < RECOVERY_MAX_DURATION_MS then
        rec.phase = "reverse"
        rec.phaseStartedAt = nowMs
        rec.phaseStartX = vx
        rec.phaseStartY = vy
        rec.reverseSteer = -(rec.reverseSteer or -0.85)
        applySteerControls(ped, rec.reverseSteer)
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "handbrake", false)
        end
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.75)
        return true
    end

    local desiredAngle = GtasaTrafficData.clamp((baseSteer or 0) * 45.0, -65.0, 65.0)
    local bestAngle = 0.0
    local bestWeight = -1.0
    local weightedAngleSum = 0.0
    local totalWeight = 0.0
    local span = math.max(1.0, RECOVERY_FAN_LEN - OBSTACLE_START_DIST)
    for i = 1, #RECOVERY_FAN_ANGLES do
        local ang = RECOVERY_FAN_ANGLES[i]
        local clearRatio = GtasaTrafficData.clamp((dists[i] - OBSTACLE_START_DIST) / span, 0.0, 1.0)
        local alignFactor = 1.0 - (math.abs(ang - desiredAngle) / 130.0) * 0.35
        local w = clearRatio * alignFactor
        if w > bestWeight then
            bestWeight = w
            bestAngle = ang
        end
        if clearRatio > 0.25 then
            weightedAngleSum = weightedAngleSum + (ang * w)
            totalWeight = totalWeight + w
        end
    end
    local chosenAngle = (totalWeight > 1e-4) and (weightedAngleSum / totalWeight) or bestAngle
    local steer = GtasaTrafficData.clamp(chosenAngle / 45.0, -1.0, 1.0)

    applySteerControls(ped, steer)
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
    end
    setAnalogOrBool(ped, "accelerate", (speedKmh < 26.0) and 0.65 or 0.2)
    setAnalogOrBool(ped, "brake_reverse", 0)
    return true
end

local function checkAndRecoverVehicleGroundSink(veh, state, vx, vy, vz, nowMs)
    local checkIntervalMs = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_CHECK_INTERVAL_MS) or 450
    if state.lastGroundCheckMs ~= nil and (nowMs - state.lastGroundCheckMs) < checkIntervalMs then
        return vz
    end
    state.lastGroundCheckMs = nowMs

    if type(processLineOfSight) ~= "function" or type(setElementPosition) ~= "function" then
        return vz
    end

    local _, _, _, _, _, upZ = getVehicleVectors(veh, vx, vy, vz, 0, nil)
    if upZ < 0.5 then
        return vz
    end

    local probeUp = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_PROBE_UP) or 2.20
    local probeDown = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_PROBE_DOWN) or 2.50
    local hit, _, _, hz, _, _, _, nz = processLineOfSight(
        vx, vy, vz + probeUp,
        vx, vy, vz - probeDown,
        true, false, false, true,
        false, false, false, false,
        veh
    )

    local minNormalZ = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_MIN_NORMAL_Z) or 0.55
    if hit and isFinite(hz) and isFinite(nz) and nz >= minNormalZ then
        local distToBase = (GtasaTrafficData and GtasaTrafficData.DEFAULT_VEH_BASE_DIST) or 0.95
        if type(getElementDistanceFromCentreOfMassToBaseOfModel) == "function" then
            local d = getElementDistanceFromCentreOfMassToBaseOfModel(veh)
            if isFinite(d) and d > 0.1 then
                distToBase = d
            end
        end
        local wheelZ = vz - distToBase
        local sinkDepth = hz - wheelZ
        local minDepth = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_MIN_DEPTH) or 0.30
        local maxDepth = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_MAX_DEPTH) or 2.80
        local cooldownMs = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_LIFT_COOLDOWN_MS) or 600
        if sinkDepth > minDepth and sinkDepth <= maxDepth
            and (nowMs - (state.lastGroundLiftMs or -10000)) >= cooldownMs then
            local clearance = (GtasaTrafficData and GtasaTrafficData.GROUND_SINK_CLEARANCE) or 0.15
            local newZ = hz + distToBase + clearance
            setElementPosition(veh, vx, vy, newZ)
            if type(getElementVelocity) == "function" and type(setElementVelocity) == "function" then
                local velX, velY, velZ = getElementVelocity(veh)
                if isFinite(velZ) and velZ < 0 then
                    setElementVelocity(veh, velX or 0, velY or 0, 0)
                end
            end
            state.lastGroundLiftMs = nowMs
            return newZ
        end
    end

    return vz
end

local function updateCruise(ped, state, nowMs, refreshRays, isPanic)
    local panicMode = (isPanic == true) or (state.mode == "panic")
    local veh = getPedOccupiedVehicle(ped)
    if not isElement(veh) then
        releaseRecoverySlot(ped, state)
        clearVehicleControls(ped)
        return
    end

    local vx, vy, vz = getElementPosition(veh)
    vz = checkAndRecoverVehicleGroundSink(veh, state, vx, vy, vz, nowMs)
    local _, _, rz = getElementRotation(veh)
    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0

    local wps = state.waypoints
    if type(wps) ~= "table" or #wps == 0 then
        if panicMode then
            if (nowMs - (state.lastRequestTick or -WAYPOINT_REQUEST_COOLDOWN_MS)) >= WAYPOINT_REQUEST_COOLDOWN_MS then
                state.lastRequestTick = nowMs
                triggerServerEvent("gtasa:traffic:requestWaypoints", resourceRoot, ped)
            end
            local threatX = tonumber(state.threatX) or vx
            local threatY = tonumber(state.threatY) or (vy + 1.0)
            local dx = vx - threatX
            local dy = vy - threatY
            if math.abs(dx) < 0.05 and math.abs(dy) < 0.05 then
                dx = 0
                dy = -1
            end
            local escapeX = vx + (dx * 50.0)
            local escapeY = vy + (dy * 50.0)
            local panicKmh = (GtasaTrafficData and GtasaTrafficData.PANIC_TARGET_KMH) or 115.0
            local baseSteer = GtasaTrafficData.computeSteerAndSpeed(vx, vy, rz, escapeX, escapeY, panicKmh)

            state.stoppedForLight = false
            state.queuedForLight = false
            updateHardStuckAnchor(ped, veh, state, vx, vy, vz, false, nowMs)

            if state.recovery ~= nil then
                if stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, nil, baseSteer, nowMs) then
                    return
                end
            end

            local centerHit, leftHit, rightHit = detectObstacles3Ray(veh, vx, vy, vz, rz, nil, speedKmh, nowMs)
            if speedKmh < 3.0 then
                if state.recoveryBlockSinceMs == nil or state.recoveryBlockKind ~= "panic" then
                    state.recoveryBlockSinceMs = nowMs
                    state.recoveryBlockKind = "panic"
                    state.recoveryBlockX = vx
                    state.recoveryBlockY = vy
                elseif dist2D(vx, vy, state.recoveryBlockX or vx, state.recoveryBlockY or vy) >= 4.0 then
                    state.recoveryBlockSinceMs = nowMs
                    state.recoveryBlockX = vx
                    state.recoveryBlockY = vy
                end
                if (nowMs - state.recoveryBlockSinceMs) > RECOVERY_FLEE_TRIGGER_MS then
                    if tryAcquireRecoverySlot(ped, state, vx, vy, nowMs) then
                        if stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, nil, baseSteer, nowMs) then
                            return
                        end
                    end
                end
            elseif speedKmh >= 5.0 then
                state.recoveryBlockSinceMs = nil
                state.recoveryBlockKind = nil
            end

            local steer = baseSteer
            if centerHit then
                if not leftHit and rightHit then
                    steer = 0.75
                elseif leftHit and not rightHit then
                    steer = -0.75
                end
            end
            applySteerControls(ped, steer)
            if type(setPedControlState) == "function" then
                setPedControlState(ped, "handbrake", false)
            end
            setAnalogOrBool(ped, "accelerate", 1.0)
            setAnalogOrBool(ped, "brake_reverse", 0)
            return
        end
        releaseRecoverySlot(ped, state)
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
        releaseRecoverySlot(ped, state)
        clearVehicleControls(ped)
        return
    end

    local baseKmh = panicMode
        and ((GtasaTrafficData and GtasaTrafficData.PANIC_TARGET_KMH) or 115.0)
        or GtasaTrafficData.speedLevelToKmh(targetWp.speed)
    local baseSteer, baseTargetKmh, distToWp = GtasaTrafficData.computeSteerAndSpeed(
        vx, vy, rz,
        targetWp.x, targetWp.y,
        baseKmh
    )

    -- Check native traffic light state when approaching a signalized waypoint (skipped in panic mode)
    local lightState = 0
    local tlPhase = tonumber(targetWp.tl) or 0
    if panicMode then
        state.stoppedForLight = false
        state.lightWaitSinceMs = nil
    else
        local wpId = targetWp.id or targetWp.nodeId
        if state.lightWaitWpId ~= wpId then
            state.lightWaitWpId = wpId
            state.lightWaitSinceMs = nil
        end
        lightState = (type(getTrafficLightState) == "function") and getTrafficLightState() or 0
        local lightWaitMs = (state.lightWaitSinceMs ~= nil) and math.max(0, nowMs - state.lightWaitSinceMs) or 0
        local stoppedForLight = GtasaTrafficData.shouldStopForTrafficLight(lightState, tlPhase, distToWp, lightWaitMs)
        state.stoppedForLight = stoppedForLight
        if stoppedForLight then
            state.queuedForLight = false
            if state.lightWaitSinceMs == nil then
                state.lightWaitSinceMs = nowMs
            end
            state.stuckSinceMs = nil
            state.recoveryBlockSinceMs = nil
            state.recoveryBlockKind = nil
            releaseRecoverySlot(ped, state)
            updateHardStuckAnchor(ped, veh, state, vx, vy, vz, true, nowMs)
            applySteerControls(ped, baseSteer)
            applyBrakeHoldControls(ped, speedKmh)
            return
        else
            state.lightWaitSinceMs = nil
        end
    end

    updateHardStuckAnchor(ped, veh, state, vx, vy, vz, false, nowMs)

    if state.recovery ~= nil then
        state.queuedForLight = false
        if stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, targetWp, baseSteer, nowMs) then
            return
        end
    end

    local centerHit, leftHit, rightHit, centerKind, centerElem
    if panicMode or refreshRays ~= false or not state.hasRayCache then
        centerHit, leftHit, rightHit, centerKind, centerElem = detectObstacles3Ray(
            veh, vx, vy, vz, rz, targetWp, speedKmh, nowMs
        )
        state.cachedCenterHit = centerHit
        state.cachedLeftHit = leftHit
        state.cachedRightHit = rightHit
        state.cachedCenterKind = centerKind
        state.cachedCenterElem = centerElem
        state.hasRayCache = true
    else
        centerHit = state.cachedCenterHit == true
        leftHit = state.cachedLeftHit == true
        rightHit = state.cachedRightHit == true
        centerKind = state.cachedCenterKind
        centerElem = state.cachedCenterElem
    end

    local queuedForLight = (not panicMode)
        and centerHit
        and isVehicleBlockedAtLight(centerElem, lightState, wps, idx, vx, vy)
    state.queuedForLight = queuedForLight
    if queuedForLight then
        state.stuckSinceMs = nil
        state.recoveryBlockSinceMs = nil
        state.recoveryBlockKind = nil
        releaseRecoverySlot(ped, state)
        updateHardStuckAnchor(ped, veh, state, vx, vy, vz, true, nowMs)
        applySteerControls(ped, baseSteer)
        applyBrakeHoldControls(ped, speedKmh)
        return
    end

    -- Track on-demand recovery trigger timers (strictly outside red light & red-light queue)
    if centerHit and speedKmh < 3.0 then
        local blockKind = isOccupiedVehicleElement(centerElem) and "vehicle" or "static"
        if state.recoveryBlockSinceMs == nil or state.recoveryBlockKind ~= blockKind then
            state.recoveryBlockSinceMs = nowMs
            state.recoveryBlockKind = blockKind
            state.recoveryBlockX = vx
            state.recoveryBlockY = vy
        elseif dist2D(vx, vy, state.recoveryBlockX or vx, state.recoveryBlockY or vy) >= 4.0 then
            state.recoveryBlockSinceMs = nowMs
            state.recoveryBlockX = vx
            state.recoveryBlockY = vy
        end

        local triggerMs
        if panicMode then
            triggerMs = RECOVERY_FLEE_TRIGGER_MS
        else
            triggerMs = (blockKind == "vehicle") and RECOVERY_VEHICLE_TRIGGER_MS or RECOVERY_STATIC_TRIGGER_MS
        end
        if (nowMs - state.recoveryBlockSinceMs) > triggerMs then
            if tryAcquireRecoverySlot(ped, state, vx, vy, nowMs) then
                if stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, targetWp, baseSteer, nowMs) then
                    return
                end
            end
        end
    elseif speedKmh >= 5.0 or not centerHit then
        state.recoveryBlockSinceMs = nil
        state.recoveryBlockKind = nil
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

        if state.waypointIndex < #wps and distToWp <= (WAYPOINT_REACH_DIST * 1.5)
            and tlPhase ~= 1 and tlPhase ~= 2 then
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

local function updateFlee(ped, state, nowMs)
    local veh = getPedOccupiedVehicle(ped)
    if isElement(veh) then
        local vx, vy, vz = getElementPosition(veh)
        vz = checkAndRecoverVehicleGroundSink(veh, state, vx, vy, vz, nowMs)
        local _, _, rz = getElementRotation(veh)
        local velX, velY, velZ = getElementVelocity(veh)
        local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0
        local threatX = tonumber(state.threatX) or vx
        local threatY = tonumber(state.threatY) or (vy + 1.0)
        local dx = vx - threatX
        local dy = vy - threatY
        if math.abs(dx) < 0.05 and math.abs(dy) < 0.05 then
            dx = 0
            dy = -1
        end
        local escapeTargetX = vx + (dx * 50.0)
        local escapeTargetY = vy + (dy * 50.0)
        local baseSteer = GtasaTrafficData.computeSteerAndSpeed(vx, vy, rz, escapeTargetX, escapeTargetY, 75.0)

        if state.recovery ~= nil then
            if stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, nil, baseSteer, nowMs) then
                return
            end
        end

        local centerHit, leftHit, rightHit = detectObstacles3Ray(veh, vx, vy, vz, rz, nil, speedKmh, nowMs)
        if speedKmh < 3.0 then
            if state.recoveryBlockSinceMs == nil or state.recoveryBlockKind ~= "flee" then
                state.recoveryBlockSinceMs = nowMs
                state.recoveryBlockKind = "flee"
                state.recoveryBlockX = vx
                state.recoveryBlockY = vy
            elseif dist2D(vx, vy, state.recoveryBlockX or vx, state.recoveryBlockY or vy) >= 4.0 then
                state.recoveryBlockSinceMs = nowMs
                state.recoveryBlockX = vx
                state.recoveryBlockY = vy
            end
            if (nowMs - state.recoveryBlockSinceMs) > RECOVERY_FLEE_TRIGGER_MS then
                if tryAcquireRecoverySlot(ped, state, vx, vy, nowMs) then
                    if stepTrafficRecovery(ped, veh, state, vx, vy, vz, rz, speedKmh, nil, baseSteer, nowMs) then
                        return
                    end
                end
            end
        elseif speedKmh >= 5.0 then
            state.recoveryBlockSinceMs = nil
            state.recoveryBlockKind = nil
        end

        local steer = baseSteer
        if centerHit then
            if not leftHit and rightHit then
                steer = 0.75
            elseif leftHit and not rightHit then
                steer = -0.75
            end
        end
        applySteerControls(ped, steer)
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "handbrake", false)
        end
        setAnalogOrBool(ped, "accelerate", 1.0)
        setAnalogOrBool(ped, "brake_reverse", 0)
        return
    end

    releaseRecoverySlot(ped, state)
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

local function maybeSendCameraForward(nowMs)
    if type(getCameraMatrix) ~= "function" or type(triggerServerEvent) ~= "function" then
        return
    end
    if lastCamSentMs ~= nil and (nowMs - lastCamSentMs) < CAM_YAW_MIN_INTERVAL_MS then
        return
    end
    local cx, cy, _, lx, ly = getCameraMatrix()
    if not isFinite(cx) or not isFinite(cy) or not isFinite(lx) or not isFinite(ly) then
        return
    end
    local dx = lx - cx
    local dy = ly - cy
    local len = math.sqrt((dx * dx) + (dy * dy))
    if not isFinite(len) or len <= 1e-4 then
        return
    end
    local fx = dx / len
    local fy = dy / len
    local needSend = (lastCamFwdX == nil or lastCamFwdY == nil)
        or (((fx * lastCamFwdX) + (fy * lastCamFwdY)) < CAM_YAW_DOT_THRESHOLD)
        or ((nowMs - (lastCamSentMs or 0)) >= CAM_YAW_HEARTBEAT_MS)
    if needSend then
        lastCamFwdX = fx
        lastCamFwdY = fy
        lastCamSentMs = nowMs
        triggerServerEvent("gtasa:traffic:updateCameraYaw", resourceRoot, fx, fy)
    end
end

local function syncTick()
    local nowMs = getTickCount()
    maybeSendCameraForward(nowMs)
    local stale = {}
    local cruiseCount = 0

    -- Pass 1: release recovery slots on dead/invalid/lost-syncer peds before evaluating new recovery acquisitions
    for ped, state in pairs(syncedPeds) do
        if not isElement(ped) or isPedDead(ped) then
            releaseRecoverySlot(ped, state)
        elseif isElementSyncer(ped) then
            if state.mode == "cruise" then
                cruiseCount = cruiseCount + 1
            end
        elseif state.wasLocalSync then
            state.wasLocalSync = false
            releaseRecoverySlot(ped, state)
            clearVehicleControls(ped)
            clearFootControls(ped)
        end
    end

    raycastTickPhase = (raycastTickPhase + 1) % 3
    local useRoundRobin = (cruiseCount > ROUND_ROBIN_THRESHOLD)
    local cruiseIdx = 0

    for ped, state in pairs(syncedPeds) do
        if not isElement(ped) or isPedDead(ped) then
            stale[#stale + 1] = ped
        elseif isElementSyncer(ped) then
            state.wasLocalSync = true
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
                local refreshRays = (not useRoundRobin)
                    or (state.recovery ~= nil)
                    or (((cruiseIdx - 1) % 3) == raycastTickPhase)
                updateCruise(ped, state, nowMs, refreshRays, false)
            elseif state.mode == "panic" then
                updateCruise(ped, state, nowMs, true, true)
            elseif state.mode == "fight_melee" then
                releaseRecoverySlot(ped, state)
                updateFightMelee(ped, state, nowMs)
            elseif state.mode == "flee" then
                updateFlee(ped, state, nowMs)
            else
                releaseRecoverySlot(ped, state)
                clearVehicleControls(ped)
                clearFootControls(ped)
                stale[#stale + 1] = ped
            end
        end
    end

    for i = 1, #stale do
        local deadPed = stale[i]
        releaseRecoverySlot(deadPed, syncedPeds[deadPed])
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
        releaseRecoverySlot(ped, syncedPeds[ped])
        clearVehicleControls(ped)
        clearFootControls(ped)
        syncedPeds[ped] = nil
        return
    end

    local prev = syncedPeds[ped]
    local nextMode = payload.mode or "cruise"
    local prevIsDrive = (prev ~= nil) and (prev.mode == "cruise" or prev.mode == "panic")
    local nextIsDrive = (nextMode == "cruise" or nextMode == "panic")
    local keepDrive = prevIsDrive and nextIsDrive
    local keepCruise = (prev ~= nil) and (prev.mode == "cruise") and (nextMode == "cruise")
    local keepFlee = (prev ~= nil) and (prev.mode == "flee") and (nextMode == "flee")
    local keepRecovery = keepDrive or keepFlee
    local keepMelee = (prev ~= nil) and (prev.mode == "fight_melee") and (nextMode == "fight_melee")
    if prev ~= nil and not keepRecovery then
        releaseRecoverySlot(ped, prev)
    end
    local newWps = type(payload.waypoints) == "table" and payload.waypoints or {}
    local nextWpIdx = 1
    if keepDrive and #newWps >= 2 and type(prev.waypoints) == "table" and #prev.waypoints == #newWps then
        local firstOld = prev.waypoints[1]
        local lastOld = prev.waypoints[#prev.waypoints]
        local firstNew = newWps[1]
        local lastNew = newWps[#newWps]
        if firstOld and lastOld and firstNew and lastNew
            and (firstOld.id or firstOld.nodeId) == (firstNew.id or firstNew.nodeId)
            and (lastOld.id or lastOld.nodeId) == (lastNew.id or lastNew.nodeId) then
            nextWpIdx = math.min(prev.waypointIndex or 1, #newWps)
        end
    end
    local initialHp = (type(getElementHealth) == "function") and getElementHealth(ped) or nil
    syncedPeds[ped] = {
        ped = ped,
        vehicle = payload.vehicle,
        mode = nextMode,
        waypoints = newWps,
        waypointIndex = nextWpIdx,
        target = payload.target,
        threatX = payload.threatX,
        threatY = payload.threatY,
        punchActive = keepMelee and (prev.punchActive == true) or false,
        nextPunchAtMs = keepMelee and prev.nextPunchAtMs or 0,
        staggerUntilMs = keepMelee and prev.staggerUntilMs or nil,
        lastHealth = (keepMelee and prev.lastHealth ~= nil) and prev.lastHealth or initialHp,
        requestedRefreshForId = nil,
        lastRequestTick = prev and prev.lastRequestTick or nil,
        anchorX = keepDrive and prev.anchorX or nil,
        anchorY = keepDrive and prev.anchorY or nil,
        anchorSinceMs = keepDrive and prev.anchorSinceMs or nil,
        lastStuckReportTick = keepDrive and prev.lastStuckReportTick or nil,
        reverseUntilMs = keepDrive and prev.reverseUntilMs or nil,
        reverseSteer = keepDrive and prev.reverseSteer or nil,
        reverseAttempts = keepDrive and prev.reverseAttempts or 0,
        lastReverseSteer = keepDrive and prev.lastReverseSteer or nil,
        stuckSinceMs = keepDrive and prev.stuckSinceMs or nil,
        lightWaitWpId = keepCruise and prev.lightWaitWpId or nil,
        lightWaitSinceMs = keepCruise and prev.lightWaitSinceMs or nil,
        stoppedForLight = keepCruise and (prev.stoppedForLight == true) or false,
        queuedForLight = keepCruise and (prev.queuedForLight == true) or false,
        cachedCenterHit = keepDrive and prev.cachedCenterHit or false,
        cachedLeftHit = keepDrive and prev.cachedLeftHit or false,
        cachedRightHit = keepDrive and prev.cachedRightHit or false,
        cachedCenterKind = keepDrive and prev.cachedCenterKind or nil,
        cachedCenterElem = keepDrive and prev.cachedCenterElem or nil,
        hasRayCache = keepDrive and prev.hasRayCache or false,
        wasLocalSync = prev and (prev.wasLocalSync == true) or false,
        recovery = keepRecovery and prev.recovery or nil,
        recoveryBlockSinceMs = keepRecovery and prev.recoveryBlockSinceMs or nil,
        recoveryBlockKind = keepRecovery and prev.recoveryBlockKind or nil,
        recoveryBlockX = keepRecovery and prev.recoveryBlockX or nil,
        recoveryBlockY = keepRecovery and prev.recoveryBlockY or nil,
        lastGroundCheckMs = keepRecovery and prev.lastGroundCheckMs or nil,
        lastGroundLiftMs = keepRecovery and prev.lastGroundLiftMs or nil,
    }
end

local function isPlayerAttributableDamage(attacker, weapon)
    if isElement(attacker) and type(getElementType) == "function" then
        local et = getElementType(attacker)
        if et == "player" then
            return true
        end
        if et == "vehicle" then
            local driver = getVehicleDriverPed(attacker)
            if isElement(driver) and getElementType(driver) == "player" then
                return true
            end
        end
    end
    if type(weapon) == "number" and weapon >= 16 and weapon <= 39 then
        return true
    end
    return false
end

local function handleClientVehicleDamage(attacker, weapon, loss)
    if not isElement(localPlayer) then
        return
    end
    local veh = source
    if not isElement(veh) then
        return
    end
    local numLoss = tonumber(loss) or 0
    if numLoss < 2.0 then
        return
    end
    if not isPlayerAttributableDamage(attacker, weapon) then
        return
    end
    local driver = getVehicleDriverPed(veh)
    local state = driver and syncedPeds[driver] or nil
    if not state then
        for p, st in pairs(syncedPeds) do
            if st.vehicle == veh and isElement(p) and not isPedDead(p) then
                state = st
                break
            end
        end
    end
    if not state or (state.mode ~= "cruise" and state.mode ~= "panic") then
        return
    end
    local nowMs = getTickCount()
    local cdMs = (GtasaTrafficData and GtasaTrafficData.ALERT_DAMAGE_COOLDOWN_MS) or 350
    local lastSent = lastVehicleAlertMs[veh]
    if lastSent ~= nil and (nowMs - lastSent) < cdMs then
        return
    end
    lastVehicleAlertMs[veh] = nowMs
    local ax, ay
    if isElement(attacker) then
        ax, ay = getElementPosition(attacker)
    end
    if not isFinite(ax) or not isFinite(ay) then
        ax, ay = getElementPosition(veh)
    end
    triggerServerEvent("gtasa:traffic:reportAlert", resourceRoot, veh, "damage", ax, ay)
end

local function handleClientPedDamage(attacker, weapon, _bodypart, loss)
    local ped = source
    local state = syncedPeds[ped]
    if not state then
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
    if state.mode == "fight_melee" then
        local staggerMs = (GtasaTrafficData and GtasaTrafficData.MELEE_STAGGER_MS) or 750
        state.staggerUntilMs = nowMs + staggerMs
        if type(getElementHealth) == "function" then
            local curHp = getElementHealth(ped)
            if type(curHp) == "number" then
                state.lastHealth = math.max(0, curHp - numLoss)
            end
        end
        return
    end
    if (state.mode == "cruise" or state.mode == "panic") and numLoss >= 1.0 then
        if not isElement(localPlayer) then
            return
        end
        if not isPlayerAttributableDamage(attacker, weapon) then
            return
        end
        local cdMs = (GtasaTrafficData and GtasaTrafficData.ALERT_DAMAGE_COOLDOWN_MS) or 350
        local lastSent = lastPedAlertMs[ped]
        if lastSent ~= nil and (nowMs - lastSent) < cdMs then
            return
        end
        lastPedAlertMs[ped] = nowMs
        local ax, ay
        if isElement(attacker) then
            ax, ay = getElementPosition(attacker)
        end
        if not isFinite(ax) or not isFinite(ay) then
            ax, ay = getElementPosition(ped)
        end
        triggerServerEvent("gtasa:traffic:reportAlert", resourceRoot, ped, "damage", ax, ay)
    end
end

local function handleClientPlayerWeaponFire(weapon)
    if not isElement(localPlayer) or source ~= localPlayer then
        return
    end
    local w = tonumber(weapon)
    if not w or w < 22 or w > 38 then
        return
    end
    local nowMs = getTickCount()
    local cdMs = (GtasaTrafficData and GtasaTrafficData.ALERT_AMBIENT_COOLDOWN_MS) or 800
    if lastAmbientAlertMs ~= nil and (nowMs - lastAmbientAlertMs) < cdMs then
        return
    end
    local px, py = getElementPosition(localPlayer)
    if not isFinite(px) or not isFinite(py) then
        return
    end
    lastAmbientAlertMs = nowMs
    triggerServerEvent("gtasa:traffic:reportAlert", resourceRoot, nil, "gunfire", px, py)
end

local function handleClientExplosion(x, y, _z)
    if not isElement(localPlayer) then
        return
    end
    if not isFinite(x) or not isFinite(y) then
        return
    end
    local lpx, lpy = getElementPosition(localPlayer)
    if not isFinite(lpx) or not isFinite(lpy) then
        return
    end
    local maxDist = (GtasaTrafficData and GtasaTrafficData.ALERT_MAX_REPORT_DIST) or 120.0
    if dist2D(lpx, lpy, x, y) > maxDist then
        return
    end
    local nowMs = getTickCount()
    local cdMs = (GtasaTrafficData and GtasaTrafficData.ALERT_AMBIENT_COOLDOWN_MS) or 800
    if lastAmbientAlertMs ~= nil and (nowMs - lastAmbientAlertMs) < cdMs then
        return
    end
    lastAmbientAlertMs = nowMs
    triggerServerEvent("gtasa:traffic:reportAlert", resourceRoot, nil, "explosion", x, y)
end

local function handleClientElementDestroy()
    if syncedPeds[source] ~= nil then
        releaseRecoverySlot(source, syncedPeds[source])
        syncedPeds[source] = nil
    else
        for ped, state in pairs(syncedPeds) do
            if state.vehicle == source then
                releaseRecoverySlot(ped, state)
            end
        end
    end
    if stationaryVehicles[source] ~= nil then
        stationaryVehicles[source] = nil
    end
    if lastVehicleAlertMs[source] ~= nil then
        lastVehicleAlertMs[source] = nil
    end
    if lastPedAlertMs[source] ~= nil then
        lastPedAlertMs[source] = nil
    end
end

local function startClientSync()
    if not isTimer(syncTimer) then
        syncTimer = setTimer(syncTick, SYNC_TICK_MS, 0)
    end
end

local stopClientSync
stopClientSync = function()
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
    activeRecoveryPeds = {}
    lastVehicleAlertMs = {}
    lastPedAlertMs = {}
    lastAmbientAlertMs = nil
    lastCamFwdX = nil
    lastCamFwdY = nil
    lastCamSentMs = nil

    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:npcSyncState", resourceRoot, handleNpcSyncState)
        removeEventHandler("onClientVehicleDamage", resourceRoot, handleClientVehicleDamage)
        removeEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
        removeEventHandler("onClientPlayerWeaponFire", root, handleClientPlayerWeaponFire)
        removeEventHandler("onClientExplosion", root, handleClientExplosion)
        removeEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
        removeEventHandler("onClientResourceStart", resourceRoot, startClientSync)
        removeEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
    end
end

addEventHandler("gtasa:npcSyncState", resourceRoot, handleNpcSyncState)
addEventHandler("onClientVehicleDamage", resourceRoot, handleClientVehicleDamage)
addEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
addEventHandler("onClientPlayerWeaponFire", root, handleClientPlayerWeaponFire)
addEventHandler("onClientExplosion", root, handleClientExplosion)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientResourceStart", resourceRoot, startClientSync)
addEventHandler("onClientResourceStop", resourceRoot, stopClientSync)

startClientSync()
