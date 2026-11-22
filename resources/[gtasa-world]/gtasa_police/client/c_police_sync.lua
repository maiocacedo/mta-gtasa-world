-- luacheck: globals root resourceRoot localPlayer source GtasaPoliceData
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerServerEvent
-- luacheck: globals isElement getElementType isElementSyncer isPedDead getElementModel getElementMatrix
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat getVehicleOccupant
-- luacheck: globals getElementPosition getElementRotation setElementRotation getElementVelocity
-- luacheck: globals getPedWeapon getPedWeaponSlot setPedWeaponSlot getPedTotalAmmo
-- luacheck: globals setPedDoingGangDriveby isPedDoingGangDriveby
-- luacheck: globals setVehicleTurretPosition getVehicleTurretPosition
-- luacheck: globals setPedControlState setPedAnalogControlState setPedCameraRotation setPedAimTarget
-- luacheck: globals isLineOfSightClear processLineOfSight
-- luacheck: globals guiGetScreenSize dxDrawRectangle dxDrawText tocolor
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- Client Syncer pursuit & combat controller for gtasa_police (strict Lua 5.1.5, cache="false", <oop>false</oop>)

addEvent("gtasa:policeSyncState", true)
addEvent("gtasa:police:evadeStatus", true)

local WAYPOINT_REACH_DIST = 14.0
local VEHICLE_DAMAGE_THROTTLE_MS = 400
local PED_ASSAULT_THROTTLE_MS = 400
local PASSENGER_DRIVEBY_SLOTS = { 4, 5, 3, 2 }
local DRIVER_DRIVEBY_SLOTS = { 4 }
local FOOT_FIREARM_SLOTS = { 5, 4, 3, 2 }

local syncedCops = {}        -- [ped] = state
local syncTimer = nil
local lastShotReportedMs = -10000
local lastVehicleDamageMs = {} -- [veh] = ms
local lastPedAssaultMs = {}    -- [ped] = ms
local evadeHud = nil
local evadeHudRenderBound = false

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
        setPedControlState(ped, "vehicle_fire", false)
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

local function clearAllCopControls(ped)
    if not isElement(ped) then
        return
    end
    clearVehicleControls(ped)
    clearFootControls(ped)
    if type(setPedDoingGangDriveby) == "function" then
        setPedDoingGangDriveby(ped, false)
    end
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

local function computeElementSpeedKmh(elem)
    if not isElement(elem) or type(getElementVelocity) ~= "function" then
        return 0
    end
    local vx, vy, vz = getElementVelocity(elem)
    vx = tonumber(vx) or 0
    vy = tonumber(vy) or 0
    vz = tonumber(vz) or 0
    return math.sqrt((vx * vx) + (vy * vy) + (vz * vz)) * 180.0
end

local function buildTargetElementSet(st, primaryTarget)
    local set = {}
    local function addTargetAndVeh(t)
        if isElement(t) then
            set[t] = true
            local v = getPedOccupiedVehicle(t)
            if isElement(v) then
                set[v] = true
            end
        end
    end
    addTargetAndVeh(primaryTarget)
    if type(st.targets) == "table" then
        for i = 1, #st.targets do
            addTargetAndVeh(st.targets[i])
        end
    end
    return set
end

local function extractVehicleBasis3D(veh)
    if type(getElementMatrix) == "function" then
        local mat = getElementMatrix(veh)
        if type(mat) == "table" and type(mat[1]) == "table" and type(mat[2]) == "table" and type(mat[3]) == "table" then
            return mat[1][1], mat[1][2], mat[1][3],
                mat[2][1], mat[2][2], mat[2][3],
                mat[3][1], mat[3][2], mat[3][3]
        end
    end
    local _, _, rz = getElementRotation(veh)
    local rad = math.rad(tonumber(rz) or 0)
    local rightX = math.cos(rad)
    local rightY = math.sin(rad)
    local fwdX = -math.sin(rad)
    local fwdY = math.cos(rad)
    return rightX, rightY, 0, fwdX, fwdY, 0, 0, 0, 1
end

local function castSinglePoliceObstacleRay(veh, ox, oy, oz, dirX, dirY, dirZ, startDist, endDist, targetSet)
    if type(processLineOfSight) ~= "function" then
        return false
    end
    local sx = ox + (dirX * startDist)
    local sy = oy + (dirY * startDist)
    local sz = oz + (dirZ * startDist)
    local ex = ox + (dirX * endDist)
    local ey = oy + (dirY * endDist)
    local ez = oz + (dirZ * endDist)

    local hit, _, _, _, hitElem, _, _, normalZ = processLineOfSight(
        sx,
        sy,
        sz,
        ex,
        ey,
        ez,
        true,
        true,
        false,
        true,
        false,
        false,
        false,
        false,
        veh
    )
    if not hit then
        return false
    end
    if hitElem ~= nil and targetSet[hitElem] == true then
        return false
    end
    if hitElem == nil and type(normalZ) == "number" and normalZ >= GtasaPoliceData.GROUND_NORMAL_Z_THRESHOLD then
        return false
    end
    return true
end

local function detectPoliceObstacles3Ray(veh, vx, vy, vz, targetSet)
    local rightX, rightY, rightZ, fwdX, fwdY, fwdZ, upX, upY, upZ = extractVehicleBasis3D(veh)
    -- Low 3D ray origin: base + 0.35 * Up (zero upward +0.06 bias!)
    local ox = vx + (upX * 0.35)
    local oy = vy + (upY * 0.35)
    local oz = vz + (upZ * 0.35)

    local startD = GtasaPoliceData.OBSTACLE_RAY_START_DIST or 3.2
    local centerD = GtasaPoliceData.OBSTACLE_RAY_CENTER_DIST or 11.5
    local sideD = GtasaPoliceData.OBSTACLE_RAY_SIDE_DIST or 9.5
    local feelerRad = math.rad(GtasaPoliceData.OBSTACLE_FEELER_DEG or 25.0)
    local cosF = math.cos(feelerRad)
    local sinF = math.sin(feelerRad)

    local leftDirX = (fwdX * cosF) - (rightX * sinF)
    local leftDirY = (fwdY * cosF) - (rightY * sinF)
    local leftDirZ = (fwdZ * cosF) - (rightZ * sinF)

    local rightDirX = (fwdX * cosF) + (rightX * sinF)
    local rightDirY = (fwdY * cosF) + (rightY * sinF)
    local rightDirZ = (fwdZ * cosF) + (rightZ * sinF)

    local centerHit = castSinglePoliceObstacleRay(veh, ox, oy, oz, fwdX, fwdY, fwdZ, startD, centerD, targetSet)
    local leftHit = castSinglePoliceObstacleRay(veh, ox, oy, oz, leftDirX, leftDirY, leftDirZ, startD, sideD, targetSet)
    local rightHit = castSinglePoliceObstacleRay(
        veh,
        ox,
        oy,
        oz,
        rightDirX,
        rightDirY,
        rightDirZ,
        startD,
        sideD,
        targetSet
    )
    return centerHit, leftHit, rightHit
end

local function selectDrivebyWeaponSlot(ped, seat)
    if type(getPedWeapon) ~= "function" then
        return 4
    end
    local slots = (seat == 0) and DRIVER_DRIVEBY_SLOTS or PASSENGER_DRIVEBY_SLOTS
    for i = 1, #slots do
        local s = slots[i]
        local wId = getPedWeapon(ped, s)
        local ammo = (type(getPedTotalAmmo) == "function") and getPedTotalAmmo(ped, s) or 999
        if type(wId) == "number" and wId > 0 and (type(ammo) ~= "number" or ammo > 0) then
            return s
        end
    end
    return nil
end

local function selectFootFirearmSlot(ped)
    if type(getPedWeapon) ~= "function" then
        return nil
    end
    for i = 1, #FOOT_FIREARM_SLOTS do
        local s = FOOT_FIREARM_SLOTS[i]
        local wId = getPedWeapon(ped, s)
        local ammo = (type(getPedTotalAmmo) == "function") and getPedTotalAmmo(ped, s) or 999
        if type(wId) == "number" and wId > 15 and (type(ammo) ~= "number" or ammo > 0) then
            return s
        end
    end
    return nil
end

local function isTargetArmedWithFirearm(target)
    if not isElement(target) then
        return false
    end
    if type(getPedWeaponSlot) == "function" then
        local slot = getPedWeaponSlot(target)
        if type(slot) == "number" and slot > 1 then
            if type(getPedWeapon) == "function" then
                local wId = getPedWeapon(target, slot)
                return type(wId) == "number" and wId > 15
            end
            return true
        end
    end
    if type(getPedWeapon) == "function" then
        local wId = getPedWeapon(target)
        if type(wId) == "number" and wId > 15 then
            return true
        end
    end
    return false
end

local function evaluateBurstFire(st, inCombatSight, nowMs, canShootSlot)
    if not inCombatSight or not canShootSlot then
        st.losAcquiredAtMs = nil
        return false
    end
    if st.losAcquiredAtMs == nil then
        st.losAcquiredAtMs = nowMs
    end
    local elapsed = nowMs - st.losAcquiredAtMs
    local delayMs = GtasaPoliceData.FIRST_SHOT_DELAY_MS or 800
    if elapsed < delayMs then
        return false
    end
    local cycleMs = GtasaPoliceData.BURST_CYCLE_MS or 1430
    local onMs = GtasaPoliceData.BURST_ON_MS or 480
    local cyclePos = (elapsed - delayMs) % cycleMs
    return cyclePos < onMs
end

local function resolveCanShootSlot(st, target, activeShootersByTarget)
    if st.canShoot == false then
        return false
    end
    if st.canShoot == true then
        return true
    end
    local curShooters = activeShootersByTarget[target] or 0
    local maxShooters = GtasaPoliceData.getMaxSimultaneousShooters(st.stars)
    if curShooters >= maxShooters then
        return false
    end
    activeShootersByTarget[target] = curShooters + 1
    return true
end

local function updatePoliceDriveby(
    ped,
    veh,
    seat,
    st,
    tx,
    ty,
    tz,
    distToTarget,
    hasLOS,
    steerDiff,
    nowMs,
    targetInVeh,
    activeShootersByTarget,
    target
)
    local model = (type(getElementModel) == "function" and getElementModel(veh)) or 596
    local canDriveby = (st.stars or 1) >= 3
        and model ~= 432
        and hasLOS == true
        and distToTarget <= GtasaPoliceData.DRIVEBY_RANGE
        and (seat ~= 0 or math.abs(steerDiff or 0) <= 35.0)

    if not canDriveby then
        st.losAcquiredAtMs = nil
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "vehicle_fire", false)
        end
        return
    end

    local slot = selectDrivebyWeaponSlot(ped, seat)
    if not slot then
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "vehicle_fire", false)
        end
        return
    end

    local canShootSlot = resolveCanShootSlot(st, target, activeShootersByTarget)

    if type(setPedWeaponSlot) == "function" then
        setPedWeaponSlot(ped, slot)
    end
    if type(setPedDoingGangDriveby) == "function" then
        local already = (type(isPedDoingGangDriveby) == "function") and isPedDoingGangDriveby(ped)
        if not already then
            setPedDoingGangDriveby(ped, true)
        end
    end

    local spreadRadius = GtasaPoliceData.computeScaledSpread(distToTarget, targetInVeh)
    local aimX, aimY, aimZ = GtasaPoliceData.computeDrivebyAimPoint(tx, ty, tz, seat, nowMs, spreadRadius)
    if type(setPedAimTarget) == "function" then
        setPedAimTarget(ped, aimX, aimY, aimZ)
    end

    local shouldFire = evaluateBurstFire(st, true, nowMs, canShootSlot)
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "vehicle_fire", shouldFire)
    end
end

local function updateRhinoCannon(
    ped,
    veh,
    st,
    vx,
    vy,
    vz,
    rx,
    ry,
    rz,
    tx,
    ty,
    tz,
    hasLOS,
    nowMs,
    rhinoFiredByTarget,
    target
)
    local curYaw, curPitch = 0, 0
    if type(getVehicleTurretPosition) == "function" then
        local y, p = getVehicleTurretPosition(veh)
        curYaw = tonumber(y) or 0
        curPitch = tonumber(p) or 0
    end

    local yawRad, pitchRad, aimErrorDeg, dist3D = GtasaPoliceData.computeRhinoTurretAngles(
        vx,
        vy,
        vz,
        rx,
        ry,
        rz,
        tx,
        ty,
        tz,
        curYaw,
        curPitch,
        GtasaPoliceData.RHINO_TURRET_STEP_DEG
    )

    if type(setVehicleTurretPosition) == "function" then
        setVehicleTurretPosition(veh, yawRad, pitchRad)
    end

    local canFire = (hasLOS == true)
        and (not rhinoFiredByTarget[target])
        and (dist3D >= GtasaPoliceData.RHINO_MIN_FIRE_DIST)
        and (dist3D <= GtasaPoliceData.RHINO_MAX_FIRE_DIST)
        and (aimErrorDeg <= GtasaPoliceData.RHINO_MAX_AIM_ERROR_DEG)
        and ((nowMs - (st.lastRhinoFireMs or -10000)) >= GtasaPoliceData.RHINO_FIRE_COOLDOWN_MS)

    if canFire then
        st.lastRhinoFireMs = nowMs
        st.rhinoFirePulse = true
        rhinoFiredByTarget[target] = true
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "vehicle_fire", true)
        end
    else
        st.rhinoFirePulse = false
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "vehicle_fire", false)
        end
    end
end

local function updateVehiclePursuit(
    ped,
    veh,
    st,
    target,
    tx,
    ty,
    tz,
    targetInVeh,
    hasLOS,
    nowMs,
    activeShootersByTarget,
    rhinoFiredByTarget
)
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(ped) or 0
    local vx, vy, vz = getElementPosition(veh)
    local rx, ry, rz = getElementRotation(veh)
    local distToTarget = GtasaPoliceData.dist2D(vx, vy, tx, ty)
    local model = (type(getElementModel) == "function" and getElementModel(veh)) or 596
    local isRhino = (model == 432)

    local targetVeh = getPedOccupiedVehicle(target)
    local targetRef = isElement(targetVeh) and targetVeh or target
    local targetSpeedKmh = computeElementSpeedKmh(targetRef)

    local usingLkp = (not hasLOS) and (type(st.lkpX) == "number") and (type(st.lkpY) == "number")
    local navX = usingLkp and st.lkpX or tx
    local navY = usingLkp and st.lkpY or ty
    local distToNav = GtasaPoliceData.dist2D(vx, vy, navX, navY)

    if not isRhino and not usingLkp then
        local shouldPrepareDismount = (
            not targetInVeh
            or targetSpeedKmh < GtasaPoliceData.DISMOUNT_TARGET_MAX_SPEED_KMH
        ) and (distToTarget <= GtasaPoliceData.DISMOUNT_DIST)

        if shouldPrepareDismount then
            if seat == 0 then
                setAnalogOrBool(ped, "accelerate", 0)
                setAnalogOrBool(ped, "brake_reverse", 1.0)
                setAnalogOrBool(ped, "vehicle_left", 0)
                setAnalogOrBool(ped, "vehicle_right", 0)
                if type(setPedControlState) == "function" then
                    setPedControlState(ped, "handbrake", true)
                    setPedControlState(ped, "enter_exit", false)
                end
            else
                if type(setPedControlState) == "function" then
                    setPedControlState(ped, "enter_exit", false)
                end
            end
            updatePoliceDriveby(
                ped,
                veh,
                seat,
                st,
                tx,
                ty,
                tz,
                distToTarget,
                hasLOS,
                0,
                nowMs,
                targetInVeh,
                activeShootersByTarget,
                target
            )
            return
        end
    end

    if seat ~= 0 then
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "enter_exit", false)
        end
        if not isRhino then
            updatePoliceDriveby(
                ped,
                veh,
                seat,
                st,
                tx,
                ty,
                tz,
                distToTarget,
                hasLOS,
                0,
                nowMs,
                targetInVeh,
                activeShootersByTarget,
                target
            )
        end
        return
    end

    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
        setPedControlState(ped, "enter_exit", false)
    end

    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0
    local tvx, tvy = getElementVelocity(targetRef)
    local _, _, rzt = getElementRotation(targetRef)

    local goalX, goalY
    if usingLkp then
        goalX, goalY = navX, navY
    else
        goalX, goalY = GtasaPoliceData.computePursuitTargetPoint(
            vx,
            vy,
            rz,
            velX,
            velY,
            tx,
            ty,
            rzt,
            tvx,
            tvy
        )
    end

    local wps = st.waypoints
    local useWaypoints = (distToNav > 38.0)
        and not (hasLOS and distToTarget <= 55.0)
        and type(wps) == "table"
        and #wps > 0
    if useWaypoints then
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

    local baseSteer, diff = GtasaPoliceData.computeSteerForTarget(vx, vy, rz, goalX, goalY)
    local absDiff = math.abs(diff)
    local isRammingClose = (distToTarget <= 28.0 and absDiff <= 35.0)
    local baseTargetKmh
    if isRammingClose then
        baseTargetKmh = 140.0
    elseif absDiff <= 35.0 then
        baseTargetKmh = 125.0
    elseif absDiff <= 65.0 then
        baseTargetKmh = 75.0
    else
        baseTargetKmh = 52.0
    end

    local targetSet = buildTargetElementSet(st, target)
    local centerHit, leftHit, rightHit = detectPoliceObstacles3Ray(veh, vx, vy, vz, targetSet)

    local dt = (st.lastPursuitTickMs and (nowMs - st.lastPursuitTickMs)) or GtasaPoliceData.SYNC_TICK_MS
    st.lastPursuitTickMs = nowMs
    local isReversing = (st.reverseUntilMs ~= nil and nowMs < st.reverseUntilMs)
    if not isReversing then
        if speedKmh < 3.5 then
            st.stuckMs = (st.stuckMs or 0) + dt
        else
            st.stuckMs = 0
        end
    end

    local avoid = GtasaPoliceData.computePoliceObstacleAvoidance(
        baseSteer,
        baseTargetKmh,
        centerHit,
        leftHit,
        rightHit,
        speedKmh,
        st.stuckMs,
        isReversing,
        st.reverseSteer,
        isRammingClose
    )

    if avoid.startReverse then
        st.reverseUntilMs = nowMs + (avoid.reverseDurationMs or GtasaPoliceData.POLICE_REVERSE_DURATION_MS)
        st.reverseSteer = avoid.steer
        st.stuckMs = 0
        if type(wps) == "table" and (st.waypointIndex or 1) <= #wps then
            st.waypointIndex = (st.waypointIndex or 1) + 1
        end
    end

    local steer = avoid.steer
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

    if avoid.mode == "reverse" then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 1.0)
    elseif avoid.mode == "brake" then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.8)
    elseif speedKmh < avoid.targetKmh then
        setAnalogOrBool(ped, "accelerate", 1.0)
        setAnalogOrBool(ped, "brake_reverse", 0)
    else
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.4)
    end

    if isRhino then
        updateRhinoCannon(
            ped,
            veh,
            st,
            vx,
            vy,
            vz,
            rx,
            ry,
            rz,
            tx,
            ty,
            tz,
            hasLOS,
            nowMs,
            rhinoFiredByTarget,
            target
        )
    else
        updatePoliceDriveby(
            ped,
            veh,
            0,
            st,
            tx,
            ty,
            tz,
            distToTarget,
            hasLOS,
            diff,
            nowMs,
            targetInVeh,
            activeShootersByTarget,
            target
        )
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

local function updateFootPursuit(ped, st, target, px, py, tx, ty, tz, hasLOS, nowMs, activeShootersByTarget)
    clearVehicleControls(ped)
    if type(setPedDoingGangDriveby) == "function" then
        setPedDoingGangDriveby(ped, false)
    end
    if type(setPedControlState) ~= "function" then
        return
    end

    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    local stars = st.stars or 1
    local targetInVeh = isElement(getPedOccupiedVehicle(target))
    local targetArmed = isTargetArmedWithFirearm(target)

    -- 1*: if target is on foot and unarmed (slot <= 1), pursue and engage with melee (nightstick/fists)
    local useMelee = (stars <= 1) and (not targetInVeh) and (not targetArmed)
    local firearmSlot = selectFootFirearmSlot(ped)
    if not useMelee and firearmSlot and type(setPedWeaponSlot) == "function" then
        setPedWeaponSlot(ped, firearmSlot)
    elseif useMelee and type(setPedWeaponSlot) == "function" and type(getPedWeapon) == "function" then
        local hasStick = (getPedWeapon(ped, 1) or 0) > 0
        setPedWeaponSlot(ped, hasStick and 1 or 0)
    end

    if useMelee then
        st.losAcquiredAtMs = nil
        if nowMs < (st.staggerUntilMs or 0) then
            setPedControlState(ped, "aim_weapon", false)
            setPedControlState(ped, "fire", false)
            setPedControlState(ped, "forwards", false)
            setPedControlState(ped, "sprint", false)
            st.meleePhase = false
            return
        end
        local moving = dist > 1.4
        if type(setPedCameraRotation) == "function" then
            setPedCameraRotation(ped, GtasaPoliceData.computePedCameraRotation(dx, dy))
        elseif not st.rotInitialized then
            setElementRotation(ped, 0, 0, GtasaPoliceData.computeHeadingMTA(dx, dy))
            st.rotInitialized = true
        end
        setPedControlState(ped, "aim_weapon", false)
        if dist > GtasaPoliceData.MELEE_RANGE then
            setPedControlState(ped, "forwards", true)
            setPedControlState(ped, "sprint", dist > 4.0)
            setPedControlState(ped, "fire", false)
            st.meleePhase = false
        else
            setPedControlState(ped, "sprint", false)
            setPedControlState(ped, "forwards", moving)
            local cooldownMs = GtasaPoliceData.MELEE_COOLDOWN_MS or 650
            if nowMs >= (st.nextMeleeAtMs or 0) then
                st.nextMeleeAtMs = nowMs + cooldownMs
                st.meleePhase = true
                setPedControlState(ped, "fire", true)
            else
                st.meleePhase = false
                setPedControlState(ped, "fire", false)
            end
        end
        return
    end

    if dist > GtasaPoliceData.SHOOT_RANGE or not hasLOS then
        st.losAcquiredAtMs = nil
        applyCopFootHeading(ped, st, dx, dy, true)
        setPedControlState(ped, "aim_weapon", false)
        setPedControlState(ped, "fire", false)
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "sprint", dist > 6.0)
        return
    end

    local canShootSlot = resolveCanShootSlot(st, target, activeShootersByTarget)
    if not canShootSlot then
        -- Excess cops beyond simultaneous shooter cap flank/advance toward target
        st.losAcquiredAtMs = nil
        applyCopFootHeading(ped, st, dx, dy, true)
        setPedControlState(ped, "aim_weapon", false)
        setPedControlState(ped, "fire", false)
        setPedControlState(ped, "forwards", dist > 4.0)
        setPedControlState(ped, "sprint", dist > 8.0)
        return
    end

    applyCopFootHeading(ped, st, dx, dy, false)
    if type(setPedAimTarget) == "function" then
        local spread = GtasaPoliceData.computeScaledSpread(dist, targetInVeh)
        local aimX, aimY, aimZ = GtasaPoliceData.computeDrivebyAimPoint(tx, ty, tz, 0, nowMs, spread)
        setPedAimTarget(ped, aimX, aimY, aimZ)
    end
    local shouldFire = evaluateBurstFire(st, true, nowMs, true)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "forwards", dist > 10.0)
    setPedControlState(ped, "aim_weapon", true)
    setPedControlState(ped, "fire", shouldFire)
end

local function updatePatrolBehavior(ped, st, nowMs)
    clearFootControls(ped)
    if type(setPedDoingGangDriveby) == "function" then
        setPedDoingGangDriveby(ped, false)
    end
    local veh = getPedOccupiedVehicle(ped)
    if not isElement(veh) then
        clearVehicleControls(ped)
        return
    end
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(ped) or 0
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
        setPedControlState(ped, "enter_exit", false)
        setPedControlState(ped, "vehicle_fire", false)
    end
    if seat ~= 0 then
        return
    end

    local vx, vy, vz = getElementPosition(veh)
    local _, _, rz = getElementRotation(veh)
    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0
    local patrolKmh = GtasaPoliceData.PATROL_SPEED_KMH or 42.0

    local wps = st.waypoints
    local baseSteer = 0
    local targetKmh = patrolKmh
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
            local steer, diff = GtasaPoliceData.computeSteerForTarget(vx, vy, rz, wps[idx].x, wps[idx].y)
            baseSteer = steer
            if math.abs(diff) > 45.0 then
                targetKmh = math.min(patrolKmh, 28.0)
            end
        else
            if (nowMs - (st.lastPatrolReqMs or -10000)) >= 2000 then
                st.lastPatrolReqMs = nowMs
                triggerServerEvent("gtasa:police:requestPatrolWaypoints", resourceRoot, ped)
            end
            targetKmh = 30.0
        end
    else
        if (nowMs - (st.lastPatrolReqMs or -10000)) >= 2000 then
            st.lastPatrolReqMs = nowMs
            triggerServerEvent("gtasa:police:requestPatrolWaypoints", resourceRoot, ped)
        end
        targetKmh = 30.0
    end

    local centerHit, leftHit, rightHit = detectPoliceObstacles3Ray(veh, vx, vy, vz, {})
    local dt = (st.lastPursuitTickMs and (nowMs - st.lastPursuitTickMs)) or GtasaPoliceData.SYNC_TICK_MS
    st.lastPursuitTickMs = nowMs
    local isReversing = (st.reverseUntilMs ~= nil and nowMs < st.reverseUntilMs)
    if not isReversing then
        if speedKmh < 3.5 then
            st.stuckMs = (st.stuckMs or 0) + dt
        else
            st.stuckMs = 0
        end
    end

    local avoid = GtasaPoliceData.computePoliceObstacleAvoidance(
        baseSteer,
        targetKmh,
        centerHit,
        leftHit,
        rightHit,
        speedKmh,
        st.stuckMs,
        isReversing,
        st.reverseSteer,
        false
    )
    if avoid.startReverse then
        st.reverseUntilMs = nowMs + (avoid.reverseDurationMs or GtasaPoliceData.POLICE_REVERSE_DURATION_MS)
        st.reverseSteer = avoid.steer
        st.stuckMs = 0
    end

    local steer = avoid.steer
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

    local capKmh = math.min(avoid.targetKmh, patrolKmh)
    if avoid.mode == "reverse" then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.8)
    elseif avoid.mode == "brake" then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.6)
    elseif speedKmh < capKmh then
        setAnalogOrBool(ped, "accelerate", 0.55)
        setAnalogOrBool(ped, "brake_reverse", 0)
    else
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0.25)
    end
end

local function updateIdleBehavior(ped)
    clearFootControls(ped)
    if type(setPedDoingGangDriveby) == "function" then
        setPedDoingGangDriveby(ped, false)
    end
    local veh = getPedOccupiedVehicle(ped)
    if not isElement(veh) then
        clearVehicleControls(ped)
        return
    end
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(ped) or 0
    if type(setPedControlState) == "function" then
        setPedControlState(ped, "handbrake", false)
        setPedControlState(ped, "enter_exit", false)
        setPedControlState(ped, "vehicle_fire", false)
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
    local activeShootersByTarget = {}
    local rhinoFiredByTarget = {}

    for ped, st in pairs(syncedCops) do
        if not isElement(ped) or isPedDead(ped) then
            stale[#stale + 1] = ped
        else
            local occVeh = getPedOccupiedVehicle(ped)
            local isLocalSync = isElementSyncer(ped) or (isElement(occVeh) and isElementSyncer(occVeh))
            if not isLocalSync then
                if st.wasLocalSync then
                    clearAllCopControls(ped)
                    st.wasLocalSync = false
                end
            else
                st.wasLocalSync = true
                if st.mode == "idle" then
                    updateIdleBehavior(ped)
                elseif st.mode == "patrol" then
                    updatePatrolBehavior(ped, st, nowMs)
                else
                    local target = st.target
                    local losTargets = collectLiveLosTargets(st)
                    if (not isElement(target) or isPedDead(target)) and #losTargets > 0 then
                        target = losTargets[1]
                    end

                    if not isElement(target) or isPedDead(target) then
                        clearAllCopControls(ped)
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

                        if isElement(occVeh) then
                            local targetInVeh = isElement(getPedOccupiedVehicle(target))
                            updateVehiclePursuit(
                                ped,
                                occVeh,
                                st,
                                target,
                                tx,
                                ty,
                                tz,
                                targetInVeh,
                                hasLOS,
                                nowMs,
                                activeShootersByTarget,
                                rhinoFiredByTarget
                            )
                        else
                            updateFootPursuit(
                                ped,
                                st,
                                target,
                                px,
                                py,
                                tx,
                                ty,
                                tz,
                                hasLOS,
                                nowMs,
                                activeShootersByTarget
                            )
                        end
                    end
                end
            end
        end
    end

    for i = 1, #stale do
        local deadPed = stale[i]
        if isElement(deadPed) then
            clearAllCopControls(deadPed)
        end
        syncedCops[deadPed] = nil
    end
end

local function handlePoliceSyncState(payload)
    if type(payload) ~= "table" or not isElement(payload.ped) then
        return
    end
    local ped = payload.ped
    if payload.mode == "dead" or payload.mode == "despawn" or payload.mode == "release" then
        clearAllCopControls(ped)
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
    local canShoot = nil
    if type(payload.canShoot) == "boolean" then
        canShoot = payload.canShoot
    end
    syncedCops[ped] = {
        ped = ped,
        vehicle = payload.vehicle,
        target = payload.target,
        targets = type(payload.targets) == "table" and payload.targets or {},
        stars = tonumber(payload.stars) or 1,
        mode = payload.mode or "chase",
        canShoot = canShoot,
        waypoints = waypoints,
        waypointIndex = waypointIndex,
        lkpX = type(payload.lkpX) == "number" and payload.lkpX or nil,
        lkpY = type(payload.lkpY) == "number" and payload.lkpY or nil,
        lkpZ = type(payload.lkpZ) == "number" and payload.lkpZ or nil,
        meleePhase = false,
        wasLocalSync = prev and prev.wasLocalSync or false,
        losAcquiredAtMs = prev and prev.losAcquiredAtMs or nil,
        lastRhinoFireMs = prev and prev.lastRhinoFireMs or -10000,
        lastLosSentMs = prev and prev.lastLosSentMs or -1000,
        lastPatrolReqMs = prev and prev.lastPatrolReqMs or -10000,
        staggerUntilMs = prev and prev.staggerUntilMs or 0,
        nextMeleeAtMs = prev and prev.nextMeleeAtMs or 0,
        stuckMs = prev and prev.stuckMs or 0,
        reverseUntilMs = prev and prev.reverseUntilMs or nil,
        reverseSteer = prev and prev.reverseSteer or 0,
    }
end

local function renderEvadeHud()
    if not evadeHud or (tonumber(evadeHud.stars) or 0) < 1 then
        return
    end
    if type(dxDrawRectangle) ~= "function"
        or type(dxDrawText) ~= "function"
        or type(tocolor) ~= "function" then
        return
    end
    local sw = 1280
    if type(guiGetScreenSize) == "function" then
        local w = guiGetScreenSize()
        if type(w) == "number" and w > 0 then
            sw = w
        end
    end
    local boxX = sw - 256
    local boxY = 138
    local boxW = 240
    local boxH = 34
    local label
    local accentColor
    local textColor

    if evadeHud.phase == "search" then
        label = string.format("SAIA DA AREA DE BUSCA (%dm)", tonumber(evadeHud.remainingDist) or 0)
        accentColor = tocolor(240, 195, 45, 255)
        textColor = tocolor(255, 235, 140, 255)
    elseif evadeHud.phase == "evading" then
        local suffix = evadeHud.vehicleSwapped and " [CARRO NOVO]" or ""
        label = string.format("DESPISTANDO... (%ds)%s", tonumber(evadeHud.remainingSec) or 0, suffix)
        accentColor = tocolor(70, 210, 110, 255)
        textColor = tocolor(175, 255, 195, 255)
    else
        label = "POLICIA: PERSEGUICAO ATIVA"
        local blink = (math.floor(getTickCount() / 400) % 2) == 0
        accentColor = blink and tocolor(220, 45, 45, 255) or tocolor(45, 110, 235, 255)
        textColor = tocolor(255, 225, 225, 255)
    end

    dxDrawRectangle(boxX, boxY, boxW, boxH, tocolor(12, 14, 18, 195))
    dxDrawRectangle(boxX, boxY, 4, boxH, accentColor)
    dxDrawText(
        label,
        boxX + 10,
        boxY,
        boxX + boxW - 6,
        boxY + boxH,
        textColor,
        0.95,
        "default-bold",
        "center",
        "center",
        true,
        false,
        false
    )
end

local function setEvadeHudRenderActive(active)
    if active and not evadeHudRenderBound then
        evadeHudRenderBound = true
        addEventHandler("onClientRender", root, renderEvadeHud)
    elseif not active and evadeHudRenderBound then
        evadeHudRenderBound = false
        if type(removeEventHandler) == "function" then
            removeEventHandler("onClientRender", root, renderEvadeHud)
        end
    end
end

local function handleEvadeStatus(status)
    if type(status) ~= "table"
        or (tonumber(status.stars) or 0) < 1
        or status.phase == "clear"
        or status.phase == "escaped" then
        evadeHud = nil
        setEvadeHudRenderActive(false)
        return
    end
    evadeHud = status
    setEvadeHudRenderActive(true)
end

local function handleLocalPlayerWasted()
    evadeHud = nil
    setEvadeHudRenderActive(false)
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

local function handleClientPedDamage(attacker, weapon)
    local ped = source
    if not isElement(ped) or getElementType(ped) ~= "ped" or isPedDead(ped) then
        return
    end
    local nowMs = getTickCount()
    if syncedCops[ped] ~= nil then
        syncedCops[ped].staggerUntilMs = nowMs + (GtasaPoliceData.MELEE_STAGGER_MS or 700)
    end
    if not localPlayer then
        return
    end
    local isLocalAttacker = (attacker == localPlayer)
    if not isLocalAttacker and isElement(attacker) and getElementType(attacker) == "vehicle" then
        if type(getVehicleOccupant) == "function" and getVehicleOccupant(attacker, 0) == localPlayer then
            isLocalAttacker = true
        end
    end
    if not isLocalAttacker then
        return
    end

    local prevMs = lastPedAssaultMs[ped]
    if prevMs ~= nil and (nowMs - prevMs) < PED_ASSAULT_THROTTLE_MS then
        return
    end
    lastPedAssaultMs[ped] = nowMs
    triggerServerEvent("gtasa:police:reportPedAssault", resourceRoot, ped, tonumber(weapon) or 0)
end

local function handleClientElementDestroy()
    if syncedCops[source] ~= nil then
        syncedCops[source] = nil
    end
    lastVehicleDamageMs[source] = nil
    lastPedAssaultMs[source] = nil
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
            clearAllCopControls(ped)
        end
    end
    syncedCops = {}
    lastVehicleDamageMs = {}
    lastPedAssaultMs = {}
    evadeHud = nil
    setEvadeHudRenderActive(false)
    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:policeSyncState", resourceRoot, handlePoliceSyncState)
        removeEventHandler("gtasa:police:evadeStatus", resourceRoot, handleEvadeStatus)
        removeEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
        removeEventHandler("onClientVehicleDamage", root, handleClientVehicleDamage)
        removeEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
        removeEventHandler("onClientResourceStart", resourceRoot, startClientSync)
        removeEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
        if localPlayer ~= nil then
            removeEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
            removeEventHandler("onClientExplosion", localPlayer, handleClientExplosion)
            removeEventHandler("onClientPlayerWasted", localPlayer, handleLocalPlayerWasted)
        end
    end
end

addEventHandler("gtasa:policeSyncState", resourceRoot, handlePoliceSyncState)
addEventHandler("gtasa:police:evadeStatus", resourceRoot, handleEvadeStatus)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientVehicleDamage", root, handleClientVehicleDamage)
addEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
addEventHandler("onClientResourceStart", resourceRoot, startClientSync)
addEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
if localPlayer ~= nil then
    addEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
    addEventHandler("onClientExplosion", localPlayer, handleClientExplosion)
    addEventHandler("onClientPlayerWasted", localPlayer, handleLocalPlayerWasted)
end

startClientSync()
