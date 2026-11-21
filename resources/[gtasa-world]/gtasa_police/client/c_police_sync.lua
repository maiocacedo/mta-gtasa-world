-- luacheck: globals root resourceRoot localPlayer source GtasaPoliceData
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerServerEvent
-- luacheck: globals isElement getElementType isElementSyncer isPedDead getPedOccupiedVehicle getPedOccupiedVehicleSeat
-- luacheck: globals getElementPosition getElementRotation setElementRotation getElementVelocity
-- luacheck: globals setPedControlState setPedAnalogControlState setPedCameraRotation setPedAimTarget isLineOfSightClear
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- Client Syncer pursuit & combat controller for gtasa_police (strict Lua 5.1.5, cache="false", <oop>false</oop>)

addEvent("gtasa:policeSyncState", true)

local WAYPOINT_REACH_DIST = 14.0
local VEHICLE_DAMAGE_THROTTLE_MS = 400
local syncedCops = {} -- [ped] = state
local syncTimer = nil
local lastShotReportedMs = -10000
local lastVehicleDamageMs = {} -- [veh] = ms

local function setAnalogOrBool(ped, ctrl, val)
    if type(setPedAnalogControlState) == "function" then
        setPedAnalogControlState(ped, ctrl, val)
    elseif type(setPedControlState) == "function" then
        setPedControlState(ped, ctrl, val > 0.1)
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
        setPedControlState(ped, "enter_exit", false)
    end
end

local function clearFootControls(ped)
    if not isElement(ped) or type(setPedControlState) ~= "function" then
        return
    end
    setPedControlState(ped, "forwards", false)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "aim_weapon", false)
    setPedControlState(ped, "fire", false)
end

local function checkLineOfSight(px, py, pz, tx, ty, tz, ped)
    if type(isLineOfSightClear) ~= "function" then
        return false
    end
    return isLineOfSightClear(
        px,
        py,
        pz + 0.6,
        tx,
        ty,
        tz + 0.6,
        true,
        false,
        false,
        true,
        false,
        false,
        false,
        ped
    ) == true
end

local function updateVehiclePursuit(ped, veh, st, tx, ty, targetInVeh)
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(ped) or 0
    local vx, vy = getElementPosition(veh)
    local distToTarget = GtasaPoliceData.dist2D(vx, vy, tx, ty)

    if not targetInVeh and distToTarget < GtasaPoliceData.DISMOUNT_DIST then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0)
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "handbrake", true)
            setPedControlState(ped, "enter_exit", true)
        end
        return
    end

    if seat ~= 0 then
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "enter_exit", false)
        end
        return
    end

    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
        setPedControlState(ped, "enter_exit", false)
    end

    local goalX, goalY = tx, ty
    local wps = st.waypoints
    if type(wps) == "table" and #wps > 0 then
        local idx = st.waypointIndex or 1
        while idx <= #wps do
            local wp = wps[idx]
            if GtasaPoliceData.dist2D(vx, vy, wp.x, wp.y) < WAYPOINT_REACH_DIST then
                idx = idx + 1
            else
                break
            end
        end
        st.waypointIndex = idx
        if idx <= #wps then
            goalX = wps[idx].x
            goalY = wps[idx].y
        end
    end

    local _, _, rz = getElementRotation(veh)
    local steer, diff = GtasaPoliceData.computeSteerForTarget(vx, vy, rz, goalX, goalY)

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

    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0
    local targetKmh = (math.abs(diff) > 45.0) and 45.0 or 105.0

    if speedKmh < targetKmh then
        setAnalogOrBool(ped, "accelerate", 1.0)
        setAnalogOrBool(ped, "brake_reverse", 0)
    else
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.4)
    end
end

local function applyCopFootHeading(ped, st, dx, dy, isMoving)
    local heading = GtasaPoliceData.computeHeadingMTA(dx, dy)
    if type(setPedCameraRotation) == "function" then
        local camRot = GtasaPoliceData.computePedCameraRotation(dx, dy)
        setPedCameraRotation(ped, camRot)
        if not isMoving or not st.rotInitialized then
            setElementRotation(ped, 0, 0, heading)
            st.rotInitialized = true
        end
    else
        setElementRotation(ped, 0, 0, heading)
    end
end

local function updateFootPursuit(ped, st, px, py, tx, ty, tz, hasLOS)
    clearVehicleControls(ped)
    if type(setPedControlState) ~= "function" then
        return
    end

    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))

    local stars = st.stars or 1
    if stars <= 1 then
        local moving = dist > 1.4
        applyCopFootHeading(ped, st, dx, dy, moving)
        setPedControlState(ped, "aim_weapon", false)
        if dist > GtasaPoliceData.MELEE_RANGE then
            setPedControlState(ped, "forwards", true)
            setPedControlState(ped, "sprint", dist > 4.0)
            setPedControlState(ped, "fire", false)
            st.meleePhase = false
        else
            setPedControlState(ped, "sprint", false)
            setPedControlState(ped, "forwards", moving)
            st.meleePhase = not st.meleePhase
            setPedControlState(ped, "fire", st.meleePhase)
        end
        return
    end

    if dist > GtasaPoliceData.SHOOT_RANGE or not hasLOS then
        applyCopFootHeading(ped, st, dx, dy, true)
        setPedControlState(ped, "aim_weapon", false)
        setPedControlState(ped, "fire", false)
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "sprint", dist > 6.0)
    else
        applyCopFootHeading(ped, st, dx, dy, false)
        if type(setPedAimTarget) == "function" then
            setPedAimTarget(ped, tx, ty, tz + 0.4)
        end
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "forwards", dist > 8.0)
        setPedControlState(ped, "aim_weapon", true)
        setPedControlState(ped, "fire", true)
    end
end

local function updateIdleBehavior(ped)
    clearFootControls(ped)
    local veh = getPedOccupiedVehicle(ped)
    if not isElement(veh) then
        clearVehicleControls(ped)
        return
    end
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(ped) or 0
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
        setPedControlState(ped, "enter_exit", false)
    end
    if seat ~= 0 then
        return
    end
    setAnalogOrBool(ped, "vehicle_left", 0)
    setAnalogOrBool(ped, "vehicle_right", 0)
    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0
    if speedKmh < 35.0 then
        setAnalogOrBool(ped, "accelerate", 0.35)
        setAnalogOrBool(ped, "brake_reverse", 0)
    else
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.2)
    end
end

local function collectLiveLosTargets(st)
    local out = {}
    local seen = {}
    if type(st.targets) == "table" then
        for i = 1, #st.targets do
            local t = st.targets[i]
            if isElement(t) and not isPedDead(t) and not seen[t] then
                seen[t] = true
                out[#out + 1] = t
            end
        end
    end
    if #out == 0 and isElement(st.target) and not isPedDead(st.target) then
        out[1] = st.target
    end
    return out
end

local function syncTick()
    if type(isElementSyncer) ~= "function" then
        return
    end
    local nowMs = getTickCount()
    local stale = {}

    for ped, st in pairs(syncedCops) do
        if not isElement(ped) or isPedDead(ped) then
            stale[#stale + 1] = ped
        elseif isElementSyncer(ped) then
            if st.mode == "idle" then
                updateIdleBehavior(ped)
            else
                local target = st.target
                local losTargets = collectLiveLosTargets(st)
                if (not isElement(target) or isPedDead(target)) and #losTargets > 0 then
                    target = losTargets[1]
                end

                if not isElement(target) or isPedDead(target) then
                    clearVehicleControls(ped)
                    clearFootControls(ped)
                else
                    local px, py, pz = getElementPosition(ped)
                    local tx, ty, tz = getElementPosition(target)
                    local hasLOS = checkLineOfSight(px, py, pz, tx, ty, tz, ped)

                    if (nowMs - (st.lastLosSentMs or -1000)) >= GtasaPoliceData.LOS_REPORT_THROTTLE_MS then
                        st.lastLosSentMs = nowMs
                        for tIdx = 1, #losTargets do
                            local cand = losTargets[tIdx]
                            local candLOS = hasLOS
                            if cand ~= target then
                                local cx, cy, cz = getElementPosition(cand)
                                candLOS = checkLineOfSight(px, py, pz, cx, cy, cz, ped)
                            end
                            triggerServerEvent("gtasa:police:reportLOS", resourceRoot, ped, cand, candLOS)
                        end
                    end

                    local veh = getPedOccupiedVehicle(ped)
                    if isElement(veh) then
                        local targetInVeh = isElement(getPedOccupiedVehicle(target))
                        updateVehiclePursuit(ped, veh, st, tx, ty, targetInVeh)
                    else
                        updateFootPursuit(ped, st, px, py, tx, ty, tz, hasLOS)
                    end
                end
            end
        end
    end

    for i = 1, #stale do
        local deadPed = stale[i]
        if isElement(deadPed) then
            clearVehicleControls(deadPed)
            clearFootControls(deadPed)
        end
        syncedCops[deadPed] = nil
    end
end

local function handlePoliceSyncState(payload)
    if type(payload) ~= "table" or not isElement(payload.ped) then
        return
    end
    local ped = payload.ped
    if payload.mode == "dead" or payload.mode == "despawn" then
        clearVehicleControls(ped)
        clearFootControls(ped)
        syncedCops[ped] = nil
        return
    end

    local waypoints = type(payload.waypoints) == "table" and payload.waypoints or {}
    local waypointIndex = 1
    if #waypoints > 0 then
        local refVeh = getPedOccupiedVehicle(ped)
        if not isElement(refVeh) and isElement(payload.vehicle) then
            refVeh = payload.vehicle
        end
        if isElement(refVeh) then
            local vx, vy = getElementPosition(refVeh)
            local _, _, rz = getElementRotation(refVeh)
            if type(vx) == "number" and type(vy) == "number" and type(rz) == "number" then
                waypointIndex = GtasaPoliceData.computeInitialWaypointIndex(
                    waypoints,
                    vx,
                    vy,
                    rz,
                    WAYPOINT_REACH_DIST
                )
            end
        end
    end

    local prev = syncedCops[ped]
    syncedCops[ped] = {
        ped = ped,
        vehicle = payload.vehicle,
        target = payload.target,
        targets = type(payload.targets) == "table" and payload.targets or {},
        stars = tonumber(payload.stars) or 1,
        mode = payload.mode or "chase",
        waypoints = waypoints,
        waypointIndex = waypointIndex,
        meleePhase = false,
        lastLosSentMs = prev and prev.lastLosSentMs or -1000,
    }
end

local function handleClientWeaponFire(weapon)
    if type(weapon) ~= "number" then
        return
    end
    if (weapon >= 22 and weapon <= 39) or weapon == 16 or weapon == 18 then
        local nowMs = getTickCount()
        if (nowMs - lastShotReportedMs) >= GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS then
            lastShotReportedMs = nowMs
            triggerServerEvent("gtasa:police:reportPublicShot", resourceRoot, false)
        end
    end
end

local function handleClientExplosion()
    if source ~= localPlayer then
        return
    end
    local nowMs = getTickCount()
    if (nowMs - lastShotReportedMs) >= GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS then
        lastShotReportedMs = nowMs
        triggerServerEvent("gtasa:police:reportPublicShot", resourceRoot, true)
    end
end

local function handleClientVehicleDamage(attacker)
    if not localPlayer or attacker ~= localPlayer then
        return
    end
    local veh = source
    if not isElement(veh) or getElementType(veh) ~= "vehicle" then
        return
    end
    local nowMs = getTickCount()
    local prevMs = lastVehicleDamageMs[veh]
    if prevMs ~= nil and (nowMs - prevMs) < VEHICLE_DAMAGE_THROTTLE_MS then
        return
    end
    lastVehicleDamageMs[veh] = nowMs
    triggerServerEvent("gtasa:police:reportVehicleDamage", resourceRoot, veh)
end

local function handleClientElementDestroy()
    if syncedCops[source] ~= nil then
        syncedCops[source] = nil
    end
    lastVehicleDamageMs[source] = nil
end

local function startClientSync()
    if not isTimer(syncTimer) then
        syncTimer = setTimer(syncTick, GtasaPoliceData.SYNC_TICK_MS, 0)
    end
end

local stopClientSync
stopClientSync = function()
    if isTimer(syncTimer) then
        killTimer(syncTimer)
        syncTimer = nil
    end
    for ped, _ in pairs(syncedCops) do
        if isElement(ped) then
            clearVehicleControls(ped)
            clearFootControls(ped)
        end
    end
    syncedCops = {}
    lastVehicleDamageMs = {}
    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:policeSyncState", resourceRoot, handlePoliceSyncState)
        removeEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
        removeEventHandler("onClientVehicleDamage", root, handleClientVehicleDamage)
        removeEventHandler("onClientResourceStart", resourceRoot, startClientSync)
        removeEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
        if localPlayer ~= nil then
            removeEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
            removeEventHandler("onClientExplosion", localPlayer, handleClientExplosion)
        end
    end
end

addEventHandler("gtasa:policeSyncState", resourceRoot, handlePoliceSyncState)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientVehicleDamage", root, handleClientVehicleDamage)
addEventHandler("onClientResourceStart", resourceRoot, startClientSync)
addEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
if localPlayer ~= nil then
    addEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
    addEventHandler("onClientExplosion", localPlayer, handleClientExplosion)
end

startClientSync()
