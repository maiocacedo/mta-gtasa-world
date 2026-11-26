-- luacheck: globals root resourceRoot localPlayer source GtasaPoliceData GtasaPoliceClient
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerServerEvent
-- luacheck: globals isElement getElementType isElementSyncer isPedDead getElementModel getElementMatrix
-- luacheck: globals getProjectileType
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat getVehicleOccupant
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementVelocity setElementVelocity getElementDistanceFromCentreOfMassToBaseOfModel
-- luacheck: globals getElementData isPedDucked getVehicleEngineState isVehicleOnGround
-- luacheck: globals getPedWeapon getPedWeaponSlot setPedWeaponSlot getPedTotalAmmo
-- luacheck: globals setPedDoingGangDriveby isPedDoingGangDriveby
-- luacheck: globals setVehicleTurretPosition getVehicleTurretPosition
-- luacheck: globals setPedControlState getPedControlState setPedAnalogControlState getPedAnalogControlState
-- luacheck: globals setPedCameraRotation setPedAimTarget
-- luacheck: globals isLineOfSightClear processLineOfSight
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals guiGetScreenSize dxDrawRectangle dxDrawText tocolor dxGetStatus getPlayerHudComponentProperty
-- luacheck: globals outputDebugString
-- Client Syncer pursuit & combat controller for gtasa_police (strict Lua 5.1.5, cache="false", <oop>false</oop>)

GtasaPoliceClient = GtasaPoliceClient or {}

addEvent("gtasa:policeSyncState", true)
addEvent("gtasa:police:evadeStatus", true)

local WAYPOINT_REACH_DIST = 9.0
local VEHICLE_DAMAGE_THROTTLE_MS = 400
local PED_ASSAULT_THROTTLE_MS = 400
local STUCK_REPLAN_THROTTLE_MS = 4000
local DRIVEABLE_RECENT_LOS_MS = 1500
local STRING_PULL_MAX_DIST = 65.0
local STRING_PULL_MAX_STEPS = 2
local REAR_RAY_BUMPER_OFFSET = 2.6
local LOUD_ACTION_WINDOW_MS = 3000
local LOUD_SPEED_KMH = 60.0
local STEALTH_STATIONARY_MAX_KMH = 3.0
local EXPLOSIVE_WEAPONS = {
    [16] = true,
    [18] = true,
    [35] = true,
    [36] = true,
    [39] = true,
}
local EXPLOSIVE_PROJECTILE_TYPES = {
    [16] = true, -- Grenade
    [18] = true, -- Molotov
    [19] = true, -- Rocket (simple)
    [20] = true, -- Rocket (heat-seeking)
    [39] = true, -- Satchel
}
-- Native gang drive-by control is reliable with the SMG slot; rifles/shotguns
-- can be carried by cops but are not valid fallback drive-by weapons.
local PASSENGER_DRIVEBY_SLOTS = { 4 }
local DRIVER_DRIVEBY_SLOTS = { 4 }
local FOOT_FIREARM_SLOTS = { 5, 4, 3, 2 }

local syncedCops = {}        -- [ped] = state
local syncTimer = nil
local lastShotReportedMs = -10000
local lastExplosiveFireMs = -10000
local lastExplosiveReportMs = -10000
local lastExplosionReportedMs = -10000
local EXPLOSIVE_REPORT_THROTTLE_MS = 250
local recentLoudActionMs = {}  -- [player] = ms
local lastVehicleDamageMs = {} -- [veh] = ms
local lastPedAssaultMs = {}    -- [ped] = ms
local evadeHud = nil
local evadeHudBound = false

-- Reusable per-tick scratch buffers (cleared after use to avoid GC churn & element retention)
local scratchStale = {}
local scratchActiveShooters = {}
local scratchRhinoFired = {}
local scratchLosTargets = {}
local scratchLosSeen = {}
local scratchConfirmedLos = {}
local scratchTargetSet = {}
local scratchRawDangers = {}
local scratchUnstuckInput = {}

local function clearTable(tbl)
    for k in pairs(tbl) do
        tbl[k] = nil
    end
end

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
    local st = syncedCops[ped]
    if st then
        st.lastSteer = nil
    end
    clearVehicleControls(ped)
    clearFootControls(ped)
    if type(setPedDoingGangDriveby) == "function" then
        setPedDoingGangDriveby(ped, false)
    end
end

local function checkLineOfSight(px, py, pz, tx, ty, tz, ped)
    if GtasaPoliceData.dist3D(px, py, pz, tx, ty, tz) > GtasaPoliceData.POLICE_DETECTION_RADIUS then
        return false
    end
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

local function logRhinoDiagnostic(st, message)
    if st.rhinoLastDiagnostic == message then return end
    st.rhinoLastDiagnostic = message
    if type(outputDebugString) == "function" then
        outputDebugString("[gtasa_police] Rhino " .. message, 3)
    end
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

local function addTargetToSet(set, t, allowOnFootRam)
    if not isElement(t) then
        return
    end
    local v = getPedOccupiedVehicle(t)
    if isElement(v) then
        set[v] = true
        set[t] = true
    elseif allowOnFootRam then
        set[t] = true
    end
end

local function fillTargetElementSet(st, primaryTarget, allowOnFootRam)
    clearTable(scratchTargetSet)
    addTargetToSet(scratchTargetSet, primaryTarget, allowOnFootRam)
    if type(st.targets) == "table" then
        for i = 1, #st.targets do
            addTargetToSet(scratchTargetSet, st.targets[i], allowOnFootRam)
        end
    end
    return scratchTargetSet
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

local function castObstacleRayHitDist(veh, sx, sy, sz, ex, ey, ez, targetSet, checkPeds, originX, originY, originZ)
    if type(processLineOfSight) ~= "function" then
        return nil
    end
    local hit, hx, hy, hz, hitElem, _, _, normalZ = processLineOfSight(
        sx,
        sy,
        sz,
        ex,
        ey,
        ez,
        true,
        true,
        checkPeds == true,
        true,
        false,
        false,
        false,
        false,
        veh
    )
    if not hit then
        return nil
    end
    if hitElem ~= nil and targetSet[hitElem] == true then
        return nil
    end
    local groundThresh = GtasaPoliceData.DRIVEABLE_LOS_GROUND_NORMAL_Z or GtasaPoliceData.GROUND_NORMAL_Z_THRESHOLD
    if hitElem == nil and type(normalZ) == "number" and normalZ >= groundThresh then
        return nil
    end
    if type(hx) == "number" and type(hy) == "number" and type(hz) == "number" then
        return GtasaPoliceData.dist3D(originX, originY, originZ, hx, hy, hz)
    end
    return 0.0
end

local function hasClearVehicleCorridor(veh, vx, vy, vz, tx, ty, tz, dist, targetSet, checkPeds)
    if dist < 1e-3 or type(processLineOfSight) ~= "function" then
        return true
    end

    local ux = (tx - vx) / dist
    local uy = (ty - vy) / dist
    local perpX = uy
    local perpY = -ux
    local lat = GtasaPoliceData.DRIVEABLE_LOS_LATERAL_OFFSET or 1.25
    local zOff = GtasaPoliceData.DRIVEABLE_LOS_Z_OFFSET or 0.45
    local startFwd = math.min(2.4, dist * 0.3)

    local baseSX = vx + (ux * startFwd)
    local baseSY = vy + (uy * startFwd)
    local sz = vz + zOff
    local ez = tz + zOff

    local leftHit = castObstacleRayHitDist(
        veh,
        baseSX - (perpX * lat),
        baseSY - (perpY * lat),
        sz,
        tx - (perpX * lat),
        ty - (perpY * lat),
        ez,
        targetSet,
        checkPeds,
        vx,
        vy,
        sz
    )
    if leftHit ~= nil then
        return false
    end

    local rightHit = castObstacleRayHitDist(
        veh,
        baseSX + (perpX * lat),
        baseSY + (perpY * lat),
        sz,
        tx + (perpX * lat),
        ty + (perpY * lat),
        ez,
        targetSet,
        checkPeds,
        vx,
        vy,
        sz
    )
    return rightHit == nil
end

local function hasDriveableLOS(veh, vx, vy, vz, tx, ty, tz, distToTarget, hasLOS, st, nowMs, targetSet, checkPeds)
    local recentlySeen = (st.lastSeenAtMs ~= nil) and ((nowMs - st.lastSeenAtMs) < DRIVEABLE_RECENT_LOS_MS)
    local hasVision = (hasLOS == true) or (distToTarget <= 22.0 and recentlySeen)
    if not hasVision then
        return false
    end
    if math.abs(tz - vz) > (GtasaPoliceData.DRIVEABLE_LOS_MAX_DZ or 4.5) then
        return false
    end
    if distToTarget > (GtasaPoliceData.DRIVEABLE_LOS_MAX_DIST or 95.0) then
        return false
    end
    return hasClearVehicleCorridor(veh, vx, vy, vz, tx, ty, tz, distToTarget, targetSet, checkPeds)
end

local function computeTurnAngleDeg(ax, ay, bx, by, cx, cy)
    local v1x, v1y = bx - ax, by - ay
    local v2x, v2y = cx - bx, cy - by
    local len1 = math.sqrt((v1x * v1x) + (v1y * v1y))
    local len2 = math.sqrt((v2x * v2x) + (v2y * v2y))
    if len1 < 1e-4 or len2 < 1e-4 then
        return 0.0
    end
    local dot = GtasaPoliceData.clamp(((v1x * v2x) + (v1y * v2y)) / (len1 * len2), -1.0, 1.0)
    return math.deg(math.acos(dot))
end

local function canStringPullToWaypoint(veh, vx, vy, vz, wp, targetSet, checkPeds, curWp)
    if type(wp) ~= "table" or type(wp.x) ~= "number" or type(wp.y) ~= "number" then
        return false
    end
    if type(curWp) == "table" and type(curWp.x) == "number" and type(curWp.y) == "number" then
        local distToCur = GtasaPoliceData.dist2D(vx, vy, curWp.x, curWp.y)
        local noCutTurn = GtasaPoliceData.CORNER_NO_CUT_TURN_DEG or 40.0
        if distToCur > 10.0 and computeTurnAngleDeg(vx, vy, curWp.x, curWp.y, wp.x, wp.y) >= noCutTurn then
            return false
        end
    end
    local wz = tonumber(wp.z) or vz
    if math.abs(wz - vz) > (GtasaPoliceData.DRIVEABLE_LOS_MAX_DZ or 4.5) then
        return false
    end
    local dist = GtasaPoliceData.dist2D(vx, vy, wp.x, wp.y)
    if dist > STRING_PULL_MAX_DIST then
        return false
    end
    return hasClearVehicleCorridor(veh, vx, vy, vz, wp.x, wp.y, wz, dist, targetSet, checkPeds)
end

local function scanContextSteeringDangers(veh, vx, vy, vz, anglesDeg, rayLen, targetSet, checkPeds)
    local rightX, rightY, rightZ, fwdX, fwdY, fwdZ, upX, upY, upZ = extractVehicleBasis3D(veh)
    -- Low 3D ray origin: base + 0.35 * Up (zero upward +0.06 bias!)
    local ox = vx + (upX * 0.35)
    local oy = vy + (upY * 0.35)
    local oz = vz + (upZ * 0.35)
    local startDist = GtasaPoliceData.OBSTACLE_RAY_START_DIST or 2.1

    local n = #anglesDeg
    local anyObstacle = false
    local frontClearDist = GtasaPoliceData.computeContextRayLengthForAngle(0.0, rayLen)

    for i = 1, n do
        local angDeg = anglesDeg[i]
        local thisRayLen = GtasaPoliceData.computeContextRayLengthForAngle(angDeg, rayLen)
        local rad = math.rad(angDeg)
        local c = math.cos(rad)
        local s = math.sin(rad)
        -- +deg = LEFT (-right), -deg = RIGHT (+right)
        local dirX = (fwdX * c) - (rightX * s)
        local dirY = (fwdY * c) - (rightY * s)
        local dirZ = (fwdZ * c) - (rightZ * s)

        local sx = ox + (dirX * startDist)
        local sy = oy + (dirY * startDist)
        local sz = oz + (dirZ * startDist)
        local ex = ox + (dirX * thisRayLen)
        local ey = oy + (dirY * thisRayLen)
        local ez = oz + (dirZ * thisRayLen)

        local hitDist = castObstacleRayHitDist(veh, sx, sy, sz, ex, ey, ez, targetSet, checkPeds, ox, oy, oz)
        local danger = GtasaPoliceData.computeRayDanger(hitDist, startDist, thisRayLen)
        scratchRawDangers[i] = danger
        if danger > 0.0 then
            anyObstacle = true
        end
        if angDeg == 0 then
            frontClearDist = hitDist or thisRayLen
        end
    end
    for i = n + 1, #scratchRawDangers do
        scratchRawDangers[i] = nil
    end

    return scratchRawDangers, anyObstacle, frontClearDist, ox, oy, oz, fwdX, fwdY, fwdZ, upZ
end

local function castRearUnstuckRay(veh, ox, oy, oz, fwdX, fwdY, fwdZ, targetSet, checkPeds)
    local rearLen = GtasaPoliceData.UNSTUCK_REAR_RAY_LEN or 6.0
    local sx = ox - (fwdX * REAR_RAY_BUMPER_OFFSET)
    local sy = oy - (fwdY * REAR_RAY_BUMPER_OFFSET)
    local sz = oz - (fwdZ * REAR_RAY_BUMPER_OFFSET)
    local ex = sx - (fwdX * rearLen)
    local ey = sy - (fwdY * rearLen)
    local ez = sz - (fwdZ * rearLen)
    local hitDist = castObstacleRayHitDist(veh, sx, sy, sz, ex, ey, ez, targetSet, checkPeds, sx, sy, sz)
    return hitDist or rearLen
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
        if type(setPedDoingGangDriveby) == "function" then setPedDoingGangDriveby(ped, false) end
        return
    end

    local slot = selectDrivebyWeaponSlot(ped, seat)
    if not slot then
        st.losAcquiredAtMs = nil
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "vehicle_fire", false)
        end
        if type(setPedDoingGangDriveby) == "function" then setPedDoingGangDriveby(ped, false) end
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

    local canFire = st.canShoot ~= false
        and (hasLOS == true)
        and (not rhinoFiredByTarget[target])
        and (dist3D >= GtasaPoliceData.RHINO_MIN_FIRE_DIST)
        and (dist3D <= GtasaPoliceData.RHINO_MAX_FIRE_DIST)
        and (aimErrorDeg <= GtasaPoliceData.RHINO_MAX_AIM_ERROR_DEG)
        and ((nowMs - (st.lastRhinoFireMs or -10000)) >= GtasaPoliceData.RHINO_FIRE_COOLDOWN_MS)

    if canFire then
        st.rhinoFirePulse = true
        if type(setPedControlState) == "function" then
            local accepted = setPedControlState(ped, "vehicle_fire", true)
            logRhinoDiagnostic(st, "vehicle_fire control " .. (accepted == true and "accepted" or "rejected"))
            if accepted == true then
                st.lastRhinoFireMs = nowMs
                rhinoFiredByTarget[target] = true
            end
        else
            st.rhinoFirePulse = false
            logRhinoDiagnostic(st, "vehicle_fire control unavailable")
        end
    else
        st.rhinoFirePulse = false
        if type(setPedControlState) == "function" then
            setPedControlState(ped, "vehicle_fire", false)
        end
        local reason = "aim-or-fire-gate"
        if st.canShoot == false then
            reason = "canShoot gate"
        elseif hasLOS ~= true then
            reason = "LOS/range gate"
        elseif rhinoFiredByTarget[target] then
            reason = "one-shot-per-target gate"
        elseif dist3D < GtasaPoliceData.RHINO_MIN_FIRE_DIST or dist3D > GtasaPoliceData.RHINO_MAX_FIRE_DIST then
            reason = "14..68m range gate"
        elseif aimErrorDeg > GtasaPoliceData.RHINO_MAX_AIM_ERROR_DEG then
            reason = "aim gate"
        elseif (nowMs - (st.lastRhinoFireMs or -10000)) < GtasaPoliceData.RHINO_FIRE_COOLDOWN_MS then
            reason = "cooldown gate"
        end
        logRhinoDiagnostic(st, reason)
    end
end

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function checkAndRecoverPoliceVehicleGroundSink(veh, st, vx, vy, vz, nowMs)
    local checkInterval = GtasaPoliceData.GROUND_SINK_CHECK_INTERVAL_MS or 450
    if st.lastGroundCheckMs ~= nil and (nowMs - st.lastGroundCheckMs) < checkInterval then
        return vz
    end
    if type(processLineOfSight) ~= "function" or type(setElementPosition) ~= "function" then
        return vz
    end
    st.lastGroundCheckMs = nowMs

    local _, _, _, _, _, _, _, _, upZ = extractVehicleBasis3D(veh)
    if upZ < 0.5 then
        return vz
    end

    local probeUp = GtasaPoliceData.GROUND_SINK_PROBE_UP or 2.20
    local probeDown = GtasaPoliceData.GROUND_SINK_PROBE_DOWN or 2.50
    local hit, _, _, hz, _, _, _, nz = processLineOfSight(
        vx,
        vy,
        vz + probeUp,
        vx,
        vy,
        vz - probeDown,
        true,
        false,
        false,
        true,
        false,
        false,
        false,
        false,
        veh
    )
    local minNormalZ = GtasaPoliceData.GROUND_SINK_MIN_NORMAL_Z or 0.55
    if hit and isFinite(hz) and isFinite(nz) and nz >= minNormalZ then
        local distToBase = GtasaPoliceData.DEFAULT_VEH_BASE_DIST or 0.95
        if type(getElementDistanceFromCentreOfMassToBaseOfModel) == "function" then
            local apiDist = getElementDistanceFromCentreOfMassToBaseOfModel(veh)
            if isFinite(apiDist) and apiDist > 0.1 then
                distToBase = apiDist
            end
        end
        local wheelZ = vz - distToBase
        local sinkDepth = hz - wheelZ
        local minDepth = GtasaPoliceData.GROUND_SINK_MIN_DEPTH or 0.30
        local maxDepth = GtasaPoliceData.GROUND_SINK_MAX_DEPTH or 2.80
        local cooldownMs = GtasaPoliceData.GROUND_SINK_LIFT_COOLDOWN_MS or 600
        if sinkDepth > minDepth
            and sinkDepth <= maxDepth
            and (nowMs - (st.lastGroundLiftMs or -10000)) >= cooldownMs
        then
            local clearance = GtasaPoliceData.GROUND_SINK_CLEARANCE or 0.15
            local newZ = hz + distToBase + clearance
            setElementPosition(veh, vx, vy, newZ)
            if type(getElementVelocity) == "function" and type(setElementVelocity) == "function" then
                local velX, velY, velZ = getElementVelocity(veh)
                if isFinite(velZ) and velZ < 0 then
                    setElementVelocity(veh, tonumber(velX) or 0, tonumber(velY) or 0, 0)
                end
            end
            st.lastGroundLiftMs = nowMs
            return newZ
        end
    end
    return vz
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
    rhinoFiredByTarget,
    hasCombatLOS
)
    local combatLOS = hasLOS
    if hasCombatLOS ~= nil then
        combatLOS = (hasCombatLOS == true)
    end
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(ped) or 0
    local vx, vy, vz = getElementPosition(veh)
    if seat == 0 then
        vz = checkAndRecoverPoliceVehicleGroundSink(veh, st, vx, vy, vz, nowMs)
    end
    local rx, ry, rz = getElementRotation(veh)
    local distToTarget = GtasaPoliceData.dist2D(vx, vy, tx, ty)
    local model = (type(getElementModel) == "function" and getElementModel(veh)) or 596
    local isRhino = (model == 432)

    local targetVeh = getPedOccupiedVehicle(target)
    local targetRef = isElement(targetVeh) and targetVeh or target
    local targetSpeedKmh = computeElementSpeedKmh(targetRef)
    local usingLkp = not hasLOS and type(st.lkpX) == "number" and type(st.lkpY) == "number"
    local navX = usingLkp and st.lkpX or tx
    local navY = usingLkp and st.lkpY or ty

    if not isRhino then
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
                combatLOS,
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
                combatLOS,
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
    end

    local velX, velY, velZ = getElementVelocity(veh)
    local speedKmh = math.sqrt((velX * velX) + (velY * velY) + (velZ * velZ)) * 180.0
    local tvx, tvy = getElementVelocity(targetRef)
    local _, _, rzt = getElementRotation(targetRef)

    local allowOnFootRam = GtasaPoliceData.isOnFootRammingAllowed(model)
    local protectOnFootTarget = (not targetInVeh) and (not allowOnFootRam)
    local checkPeds = (not targetInVeh)
    local targetSet = fillTargetElementSet(st, target, allowOnFootRam)

    local directGoalX, directGoalY
    if usingLkp then
        directGoalX, directGoalY = navX, navY
    elseif targetInVeh then
        directGoalX, directGoalY = GtasaPoliceData.computePursuitTargetPoint(
            vx, vy, rz, velX, velY, tx, ty, rzt, tvx, tvy
        )
    else
        directGoalX, directGoalY = getElementPosition(targetRef)
    end
    local goalX, goalY = directGoalX, directGoalY

    local wps = st.waypoints
    local hasWaypoints = (type(wps) == "table" and #wps > 0)
    local useWaypoints = false
    local isInterceptorFar = (st.role == "INTERCEPTOR")
        and (distToTarget >= (GtasaPoliceData.INTERCEPTOR_DIRECT_FALLBACK_DIST or 35.0))
    if hasWaypoints then
        if usingLkp or isInterceptorFar then
            useWaypoints = true
        else
            local distToDirect = GtasaPoliceData.dist2D(vx, vy, directGoalX, directGoalY)
            local directClear = hasDriveableLOS(
                veh, vx, vy, vz, directGoalX, directGoalY, tz, distToDirect, hasLOS, st, nowMs, targetSet, checkPeds
            )
            if directClear then
                useWaypoints = false
            else
                local sameAsTarget = GtasaPoliceData.dist2D(directGoalX, directGoalY, tx, ty) < 0.25
                if (not sameAsTarget) and hasDriveableLOS(
                    veh, vx, vy, vz, tx, ty, tz, distToTarget, hasLOS, st, nowMs, targetSet, checkPeds
                ) then
                    goalX, goalY = tx, ty
                    useWaypoints = false
                else
                    useWaypoints = true
                end
            end
        end
    end

    local cornerSpeedCapKmh = 185.0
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
        if idx <= #wps then
            local pulled = 0
            while idx < #wps and pulled < STRING_PULL_MAX_STEPS do
                if canStringPullToWaypoint(veh, vx, vy, vz, wps[idx + 1], targetSet, checkPeds, wps[idx]) then
                    idx = idx + 1
                    pulled = pulled + 1
                else
                    break
                end
            end
            local ppX, ppY, _, cornerCap = GtasaPoliceData.computePurePursuitLookahead(
                vx, vy, rz, speedKmh, wps, idx
            )
            st.waypointIndex = idx
            goalX, goalY = ppX, ppY
            cornerSpeedCapKmh = cornerCap
        else
            st.waypointIndex = idx
            useWaypoints = false
        end
    end

    local distToNav = GtasaPoliceData.dist2D(vx, vy, navX, navY)
    local cruiseAwaitSearch = usingLkp and (not useWaypoints) and (distToNav < 12.0)
    if cruiseAwaitSearch then
        local radZ = math.rad(tonumber(rz) or 0)
        goalX = vx + (-math.sin(radZ) * 20.0)
        goalY = vy + (math.cos(radZ) * 20.0)
    end

    local _, diff = GtasaPoliceData.computeSteerForTarget(vx, vy, rz, goalX, goalY)
    local absDiff = math.abs(diff)
    local isRammingClose = (not cruiseAwaitSearch)
        and (not protectOnFootTarget)
        and (not useWaypoints)
        and targetInVeh
        and (distToTarget <= 42.0)
        and (absDiff <= 45.0)

    local baseTargetKmh
    if cruiseAwaitSearch then
        baseTargetKmh = 25.0
    elseif isRammingClose then
        baseTargetKmh = GtasaPoliceData.clamp(math.max(195.0, targetSpeedKmh + 35.0), 195.0, 220.0)
    elseif absDiff <= 32.0 then
        if targetInVeh then
            baseTargetKmh = GtasaPoliceData.clamp(math.max(175.0, targetSpeedKmh + 28.0), 175.0, 210.0)
        else
            baseTargetKmh = 170.0
        end
    elseif absDiff <= 60.0 then
        baseTargetKmh = 110.0
    else
        baseTargetKmh = 68.0
    end
    if useWaypoints then
        baseTargetKmh = math.min(baseTargetKmh, cornerSpeedCapKmh)
    end
    if protectOnFootTarget then
        baseTargetKmh = GtasaPoliceData.computeOnFootApproachSpeed(distToTarget, baseTargetKmh)
    end

    -- Dynamic LOD for Context Steering (full 7-ray fan whenever <=100m, obstacle detected, or in unstuck;
    -- 3-ray LOD only for distant cruisers >100m without obstacles/unstuck)
    local distToLocal = 0.0
    if isElement(localPlayer) then
        local lpx, lpy = getElementPosition(localPlayer)
        if type(lpx) == "number" and type(lpy) == "number" then
            distToLocal = GtasaPoliceData.dist2D(vx, vy, lpx, lpy)
        end
    end
    if distToLocal > GtasaPoliceData.CONTEXT_LOD_DIST then
        st.isDistantLod = true
    elseif distToLocal <= GtasaPoliceData.CONTEXT_LOD_EXPAND_DIST then
        st.isDistantLod = false
    end

    local inUnstuck = (st.unstuckFsm ~= nil and st.unstuckFsm.state ~= "DRIVE")
    local useFullRays = (not st.isDistantLod) or st.lastHadObstacle or inUnstuck
    local anglesDeg = useFullRays
        and GtasaPoliceData.CONTEXT_RAY_ANGLES_FULL
        or GtasaPoliceData.CONTEXT_RAY_ANGLES_LOD

    local rayLen = GtasaPoliceData.computeContextRayLength(speedKmh)
    local rawDangers, anyObstacle, frontClearDist, ox, oy, oz, fwdX, fwdY, fwdZ, upZ = scanContextSteeringDangers(
        veh, vx, vy, vz, anglesDeg, rayLen, targetSet, checkPeds
    )
    st.lastHadObstacle = anyObstacle
    if not anyObstacle and absDiff <= 20.0 then
        st.clearTicks = math.min(GtasaPoliceData.CONTEXT_LOD_CLEAR_TICKS, (st.clearTicks or 0) + 1)
    else
        st.clearTicks = 0
    end

    local cs = GtasaPoliceData.computeContextSteering(anglesDeg, rawDangers, diff, baseTargetKmh)

    -- Rear ray strictly gated to REVERSE_COMMIT (castRearRay == true)
    local rearClearDist = nil
    if st.unstuckFsm ~= nil and st.unstuckFsm.state == "REVERSE_COMMIT" then
        rearClearDist = castRearUnstuckRay(veh, ox, oy, oz, fwdX, fwdY, fwdZ, targetSet, checkPeds)
    end

    scratchUnstuckInput.nowMs = nowMs
    scratchUnstuckInput.x = vx
    scratchUnstuckInput.y = vy
    scratchUnstuckInput.speedKmh = speedKmh
    scratchUnstuckInput.wantsMove = (baseTargetKmh > 1.0)
    scratchUnstuckInput.allFrontalBlocked = (cs.allFrontalBlocked == true)
    scratchUnstuckInput.frontClearDist = frontClearDist
    scratchUnstuckInput.rearClearDist = rearClearDist
    scratchUnstuckInput.leftClearScore = cs.leftClearScore
    scratchUnstuckInput.rightClearScore = cs.rightClearScore
    scratchUnstuckInput.headingDeg = tonumber(rz) or 0
    scratchUnstuckInput.desiredHeadingDeg = GtasaPoliceData.computeHeadingMTA(goalX - vx, goalY - vy)

    local nextFsm, fsmOut = GtasaPoliceData.stepUnstuckFsm(st.unstuckFsm, scratchUnstuckInput)
    st.unstuckFsm = nextFsm
    clearTable(scratchTargetSet)

    if fsmOut.requestReplan
        and (nowMs - (st.lastStuckReplanSentMs or -10000)) >= STUCK_REPLAN_THROTTLE_MS
    then
        st.lastStuckReplanSentMs = nowMs
        if type(triggerServerEvent) == "function" then
            triggerServerEvent("gtasa:police:reportStuckReplan", resourceRoot, ped)
        end
    end

    local steer, driveMode, targetKmh
    if fsmOut.mode == "reverse" then
        steer = fsmOut.steer
        driveMode = "reverse"
        targetKmh = 0.0
    elseif fsmOut.mode == "pivot" then
        if cs.allBlocked then
            steer = cs.steer
            driveMode = "brake"
            targetKmh = 0.0
        elseif frontClearDist < 5.0 then
            steer = cs.steer
            driveMode = "drive"
            targetKmh = fsmOut.targetKmh * GtasaPoliceData.clamp(cs.frontClearRatio, 0.35, 1.0)
            if protectOnFootTarget then
                targetKmh = GtasaPoliceData.computeOnFootApproachSpeed(distToTarget, targetKmh)
            end
        else
            steer = fsmOut.steer
            driveMode = "drive"
            targetKmh = fsmOut.targetKmh
            if protectOnFootTarget then
                targetKmh = GtasaPoliceData.computeOnFootApproachSpeed(distToTarget, targetKmh)
            end
        end
    elseif cs.allBlocked then
        steer = cs.steer
        driveMode = "brake"
        targetKmh = 0.0
    else
        local frontalDanger = cs.maxFrontalDanger or (1.0 - (cs.frontClearRatio or 1.0))
        steer = GtasaPoliceData.smoothSteer(st.lastSteer, cs.steer, frontalDanger)
        driveMode = "drive"
        targetKmh = cs.targetKmh
        if isRammingClose then
            targetKmh = math.max(cs.targetKmh, baseTargetKmh * 0.85)
        end
    end
    st.lastSteer = steer

    if steer > 0 then
        setAnalogOrBool(ped, "vehicle_right", 0)
        setAnalogOrBool(ped, "vehicle_left", steer)
    elseif steer < 0 then
        setAnalogOrBool(ped, "vehicle_left", 0)
        setAnalogOrBool(ped, "vehicle_right", -steer)
    else
        setAnalogOrBool(ped, "vehicle_left", 0)
        setAnalogOrBool(ped, "vehicle_right", 0)
    end

    if driveMode == "reverse" then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 1.0)
    elseif driveMode == "brake" or targetKmh <= 0.1 then
        setAnalogOrBool(ped, "accelerate", 0)
        if speedKmh <= 2.5 then
            setAnalogOrBool(ped, "brake_reverse", 0)
            if type(setPedControlState) == "function" then
                setPedControlState(ped, "handbrake", true)
            end
        else
            setAnalogOrBool(ped, "brake_reverse", 0.8)
        end
    elseif speedKmh < targetKmh then
        setAnalogOrBool(ped, "accelerate", 1.0)
        setAnalogOrBool(ped, "brake_reverse", 0)
    elseif (not protectOnFootTarget)
        and speedKmh <= (targetKmh + (GtasaPoliceData.PURSUIT_COAST_MARGIN_KMH or 8.0))
    then
        setAnalogOrBool(ped, "accelerate", 0)
        setAnalogOrBool(ped, "brake_reverse", 0)
    else
        setAnalogOrBool(ped, "accelerate", 0)
        if speedKmh <= 2.5 then
            setAnalogOrBool(ped, "brake_reverse", 0)
            if type(setPedControlState) == "function" then
                setPedControlState(ped, "handbrake", true)
            end
        else
            setAnalogOrBool(ped, "brake_reverse", GtasaPoliceData.clamp((speedKmh - targetKmh) / 35.0, 0.35, 1.0))
        end
    end

    local canBoostPath = (not useWaypoints) or (cornerSpeedCapKmh >= 180.0)
    local onGround = (type(isVehicleOnGround) ~= "function") or (isVehicleOnGround(veh) == true)
    if driveMode == "drive"
        and fsmOut.mode == "drive"
        and canBoostPath
        and onGround
        and type(setElementVelocity) == "function"
    then
        local nextVx, nextVy, boosted = GtasaPoliceData.computePursuitBoostVelocity(
            velX,
            velY,
            velZ,
            speedKmh,
            targetKmh,
            targetSpeedKmh,
            distToTarget,
            absDiff,
            anyObstacle,
            upZ,
            targetInVeh,
            isRhino,
            protectOnFootTarget,
            driveMode,
            fwdX,
            fwdY,
            fsmOut.mode
        )
        if boosted then
            setElementVelocity(veh, nextVx, nextVy, velZ)
        end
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
            combatLOS,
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
            combatLOS,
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

    if not hasLOS and type(st.lkpX) == "number" and type(st.lkpY) == "number" then
        tx, ty = st.lkpX, st.lkpY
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

local function evaluatePolicePerception(
    copX,
    copY,
    copZ,
    copRotZ,
    targetX,
    targetY,
    targetZ,
    targetStealth,
    targetLoud,
    dist3D
)
    local dx = (tonumber(targetX) or 0) - (tonumber(copX) or 0)
    local dy = (tonumber(targetY) or 0) - (tonumber(copY) or 0)
    local dz = (tonumber(targetZ) or 0) - (tonumber(copZ) or 0)
    local d3 = tonumber(dist3D)
    if not d3 then
        d3 = math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
    end

    local audioRange = (targetLoud == true)
        and (GtasaPoliceData.AUDIO_RANGE_LOUD or 35.0)
        or (GtasaPoliceData.AUDIO_RANGE_QUIET or 16.0)
    if d3 <= audioRange then
        return true, "audio"
    end

    local visionRange = (targetStealth == true)
        and (GtasaPoliceData.VISION_RANGE_STEALTH or 40.0)
        or (GtasaPoliceData.VISION_RANGE_NORMAL or 75.0)
    if d3 > visionRange then
        return false, "out_of_range"
    end

    local dist2D = math.sqrt((dx * dx) + (dy * dy))
    if dist2D < 1e-4 then
        return false, "out_of_cone"
    end

    local rad = math.rad(tonumber(copRotZ) or 0)
    local fwdX = -math.sin(rad)
    local fwdY = math.cos(rad)
    local dot = ((dx / dist2D) * fwdX) + ((dy / dist2D) * fwdY)
    local minDot = math.cos(math.rad(GtasaPoliceData.VISION_CONE_HALF_ANGLE_DEG or 60.0))
    if dot >= (minDot - 1e-6) then
        return true, "vision"
    end
    return false, "out_of_cone"
end

GtasaPoliceClient.evaluatePolicePerception = evaluatePolicePerception

local function isTargetVehicleSwapStealth(target, st)
    if not isElement(target) then
        return false
    end
    if type(st.targetStealthByPlayer) == "table" and st.targetStealthByPlayer[target] ~= nil then
        return st.targetStealthByPlayer[target] == true
    end
    if st.vehicleSwapStealth == true and (st.target == nil or target == st.target) then
        return true
    end
    if type(getElementData) == "function" and getElementData(target, "gtasa:vehicleSwapStealth") == true then
        return true
    end
    return false
end

local function isTargetStealth(target, st)
    if not isElement(target) then
        return false
    end
    if isTargetVehicleSwapStealth(target, st) then
        return true
    end
    local targetVeh = getPedOccupiedVehicle(target)
    if isElement(targetVeh) then
        local speedKmh = computeElementSpeedKmh(targetVeh)
        if speedKmh <= STEALTH_STATIONARY_MAX_KMH
            and type(getVehicleEngineState) == "function"
            and getVehicleEngineState(targetVeh) == false
        then
            return true
        end
        return false
    end
    if type(isPedDucked) == "function" and isPedDucked(target) == true then
        return true
    end
    if type(getPedControlState) == "function" and getPedControlState(target, "crouch") == true then
        return true
    end
    return false
end

local function isTargetLoud(target, nowMs)
    if not isElement(target) then
        return false
    end
    local loudTs = recentLoudActionMs[target]
    if loudTs ~= nil and (nowMs - loudTs) <= LOUD_ACTION_WINDOW_MS then
        return true
    end
    if type(getPedControlState) == "function" then
        if getPedControlState(target, "vehicle_fire") == true then
            return true
        end
        if getPedControlState(target, "fire") == true and isTargetArmedWithFirearm(target) then
            return true
        end
    end
    local targetVeh = getPedOccupiedVehicle(target)
    if isElement(targetVeh) then
        if type(getPedControlState) == "function" and getPedControlState(target, "horn") == true then
            return true
        end
        if computeElementSpeedKmh(targetVeh) >= LOUD_SPEED_KMH then
            return true
        end
        local engineOn = (type(getVehicleEngineState) ~= "function")
            or (getVehicleEngineState(targetVeh) ~= false)
        if engineOn then
            if type(getPedAnalogControlState) == "function"
                and (tonumber(getPedAnalogControlState(target, "accelerate")) or 0) >= 0.75
            then
                return true
            end
            if type(getPedControlState) == "function" and getPedControlState(target, "accelerate") == true then
                return true
            end
        end
    end
    return false
end

local function checkTargetPerceptionAndLOS(ped, px, py, pz, copRotZ, cand, cx, cy, cz, st, nowMs)
    local dist3D = GtasaPoliceData.dist3D(px, py, pz, cx, cy, cz)
    local stealth = isTargetStealth(cand, st)
    local loud = isTargetLoud(cand, nowMs)
    local perceived = evaluatePolicePerception(px, py, pz, copRotZ, cx, cy, cz, stealth, loud, dist3D)
    if not perceived then
        return false, dist3D
    end
    return checkLineOfSight(px, py, pz, cx, cy, cz, ped), dist3D
end

local function evaluateTargetAwareness(st, cand, detectedNow, dist3D, nowMs)
    if not detectedNow then
        if st.awarenessStartMs then
            st.awarenessStartMs[cand] = nil
        end
        return false
    end
    local graceDist = isTargetVehicleSwapStealth(cand, st)
        and (GtasaPoliceData.VEHICLE_SWAP_RECOGNITION_DIST or GtasaPoliceData.AWARENESS_GRACE_DIST or 25.0)
        or (GtasaPoliceData.AWARENESS_GRACE_DIST or 25.0)
    local graceMs = GtasaPoliceData.AWARENESS_GRACE_MS or 500
    st.awarenessStartMs = st.awarenessStartMs or {}
    if dist3D <= graceDist then
        st.awarenessStartMs[cand] = st.awarenessStartMs[cand] or nowMs
        return true
    end
    local startMs = st.awarenessStartMs[cand]
    if startMs == nil then
        st.awarenessStartMs[cand] = nowMs
        return false
    end
    return (nowMs - startMs) >= graceMs
end

local function collectLiveLosTargets(st)
    clearTable(scratchLosTargets)
    clearTable(scratchLosSeen)
    if type(st.targets) == "table" then
        for i = 1, #st.targets do
            local t = st.targets[i]
            if isElement(t) and not isPedDead(t) and not scratchLosSeen[t] then
                scratchLosSeen[t] = true
                scratchLosTargets[#scratchLosTargets + 1] = t
            end
        end
    end
    if #scratchLosTargets == 0 and isElement(st.target) and not isPedDead(st.target) then
        scratchLosTargets[1] = st.target
    end
    clearTable(scratchLosSeen)
    return scratchLosTargets
end

local function syncTick()
    if type(isElementSyncer) ~= "function" then
        return
    end
    local nowMs = getTickCount()
    clearTable(scratchStale)
    clearTable(scratchActiveShooters)
    clearTable(scratchRhinoFired)

    for ped, st in pairs(syncedCops) do
        if not isElement(ped) or isPedDead(ped) then
            scratchStale[#scratchStale + 1] = ped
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
                        local _, _, copRotZ = getElementRotation(isElement(occVeh) and occVeh or ped)
                        copRotZ = tonumber(copRotZ) or 0
                        local tx, ty, tz = getElementPosition(target)
                        local primaryDetected, primaryDist3D = checkTargetPerceptionAndLOS(
                            ped, px, py, pz, copRotZ, target, tx, ty, tz, st, nowMs
                        )
                        local primaryConfirmed = evaluateTargetAwareness(
                            st, target, primaryDetected, primaryDist3D, nowMs
                        )

                        clearTable(scratchConfirmedLos)
                        scratchConfirmedLos[target] = primaryConfirmed
                        for tIdx = 1, #losTargets do
                            local cand = losTargets[tIdx]
                            if cand ~= target then
                                local cx, cy, cz = getElementPosition(cand)
                                local candDetected, candDist3D = checkTargetPerceptionAndLOS(
                                    ped, px, py, pz, copRotZ, cand, cx, cy, cz, st, nowMs
                                )
                                scratchConfirmedLos[cand] = evaluateTargetAwareness(
                                    st, cand, candDetected, candDist3D, nowMs
                                )
                            end
                        end

                        local inSearchOrCooldown = (st.pursuitPhase == "SEARCH" or st.pursuitPhase == "COOLDOWN")
                        local primarySwapStealth = isTargetVehicleSwapStealth(target, st)
                        local hasPerceptionLOS
                        if inSearchOrCooldown or primarySwapStealth then
                            hasPerceptionLOS = primaryConfirmed
                        else
                            hasPerceptionLOS = primaryDetected
                        end
                        if hasPerceptionLOS then
                            st.lastSeenAtMs = nowMs
                        end

                        -- Separate combat LOS (raw line-of-sight inside weapon range in ACTIVE_PURSUIT)
                        -- so lateral drive-by windows (90 deg) and 360 deg Rhino turret aren't blocked by hull cone,
                        -- while SEARCH/COOLDOWN remain strictly gated behind hasPerceptionLOS.
                        local hasCombatLOS = hasPerceptionLOS
                        if not inSearchOrCooldown and not hasCombatLOS and isElement(occVeh) then
                            local vehModel = (type(getElementModel) == "function" and getElementModel(occVeh)) or 596
                            local combatRange = nil
                            if vehModel == 432 then
                                combatRange = GtasaPoliceData.RHINO_MAX_FIRE_DIST
                            elseif (st.stars or 1) >= 3 then
                                combatRange = GtasaPoliceData.DRIVEBY_RANGE
                            end
                            if combatRange and primaryDist3D <= combatRange then
                                hasCombatLOS = checkLineOfSight(px, py, pz, tx, ty, tz, ped)
                            end
                        end

                        st.lastLosSentByTarget = st.lastLosSentByTarget or {}
                        st.lastReportedLos = st.lastReportedLos or {}
                        for tIdx = 1, #losTargets do
                            local cand = losTargets[tIdx]
                            local candConfirmed = (scratchConfirmedLos[cand] == true)
                            local lastSent = st.lastLosSentByTarget[cand] or -1000
                            local prevReported = st.lastReportedLos[cand]
                            local needsSend = candConfirmed or (prevReported ~= candConfirmed)
                            if needsSend and (nowMs - lastSent) >= GtasaPoliceData.LOS_REPORT_THROTTLE_MS then
                                st.lastLosSentByTarget[cand] = nowMs
                                st.lastReportedLos[cand] = candConfirmed
                                st.lastLosSentMs = nowMs
                                triggerServerEvent(
                                    "gtasa:police:reportLOS",
                                    resourceRoot,
                                    ped,
                                    cand,
                                    candConfirmed
                                )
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
                                hasPerceptionLOS,
                                nowMs,
                                scratchActiveShooters,
                                scratchRhinoFired,
                                hasCombatLOS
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
                                hasPerceptionLOS,
                                nowMs,
                                scratchActiveShooters
                            )
                        end
                    end
                end
            end
        end
    end

    for i = 1, #scratchStale do
        local deadPed = scratchStale[i]
        if isElement(deadPed) then
            clearAllCopControls(deadPed)
        end
        syncedCops[deadPed] = nil
    end

    clearTable(scratchStale)
    clearTable(scratchActiveShooters)
    clearTable(scratchRhinoFired)
    clearTable(scratchLosTargets)
    clearTable(scratchConfirmedLos)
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
        role = payload.role or (prev and prev.role) or "PURSUER",
        pursuitPhase = payload.pursuitPhase or (prev and prev.pursuitPhase) or "ACTIVE_PURSUIT",
        vehicleSwapStealth = (payload.vehicleSwapStealth == true),
        targetStealthByPlayer = type(payload.targetStealthByPlayer) == "table" and payload.targetStealthByPlayer or nil,
        canShoot = canShoot,
        waypoints = waypoints,
        lkpX = type(payload.lkpX) == "number" and payload.lkpX or nil,
        lkpY = type(payload.lkpY) == "number" and payload.lkpY or nil,
        lkpZ = type(payload.lkpZ) == "number" and payload.lkpZ or nil,
        waypointIndex = waypointIndex,
        meleePhase = false,
        wasLocalSync = prev and prev.wasLocalSync or false,
        losAcquiredAtMs = prev and prev.losAcquiredAtMs or nil,
        lastSeenAtMs = prev and prev.lastSeenAtMs or nil,
        awarenessStartMs = prev and prev.awarenessStartMs or {},
        lastLosSentByTarget = prev and prev.lastLosSentByTarget or {},
        lastReportedLos = prev and prev.lastReportedLos or {},
        lastRhinoFireMs = prev and prev.lastRhinoFireMs or -10000,
        lastLosSentMs = prev and prev.lastLosSentMs or -1000,
        unstuckFsm = prev and prev.unstuckFsm or nil,
        lastStuckReplanSentMs = prev and prev.lastStuckReplanSentMs or -10000,
        clearTicks = prev and prev.clearTicks or 0,
        lastHadObstacle = prev and prev.lastHadObstacle or false,
        isDistantLod = prev and prev.isDistantLod or false,
        lastSteer = prev and prev.lastSteer or nil,
        lastGroundCheckMs = prev and prev.lastGroundCheckMs or nil,
        lastGroundLiftMs = prev and prev.lastGroundLiftMs or nil,
    }
end

local EVADE_HUD_LAYOUT_CACHE_MS = 1000
local evadeHudLayoutCache = {
    screenW = 0,
    screenH = 0,
    updatedAtMs = -10000,
    x = 0,
    y = 0,
    w = 0,
    h = 0,
    textScale = 0.9,
    accentW = 4,
    padLeft = 10,
    padRight = 6,
}

local function queryWantedStarsRect(screenW, screenH)
    if type(getPlayerHudComponentProperty) ~= "function" then
        return nil
    end
    local posX, posY = getPlayerHudComponentProperty("wanted", "position")
    if type(posX) ~= "number" or type(posY) ~= "number" or posX <= 0 or posY <= 0 then
        return nil
    end
    local sizeW, sizeH = getPlayerHudComponentProperty("wanted", "size")
    local textW, textH = getPlayerHudComponentProperty("wanted", "textSize")
    -- Never query "fontAlignment": MTA's CHudSA::GetComponentFontAlignment ignores the
    -- component and returns global CFontSA::GetOrientation() from the last rendered text.
    -- GTA:SA CHud::DrawWanted always anchors "wanted" stars right-aligned ("right") at posX.
    return GtasaPoliceData.buildWantedStarsRectFromApi(
        screenW,
        screenH,
        posX,
        posY,
        sizeW,
        sizeH,
        textW,
        textH,
        "right"
    )
end

local function queryHudAspectSettings()
    if type(dxGetStatus) ~= "function" then
        return nil, nil
    end
    local st = dxGetStatus()
    if type(st) ~= "table" then
        return nil, nil
    end
    return st.SettingHUDMatchAspectRatio, st.SettingAspectRatio
end

local function getEvadeBannerLayout(nowMs)
    local screenW, screenH = 1280, 720
    if type(guiGetScreenSize) == "function" then
        local width, height = guiGetScreenSize()
        if type(width) == "number" and width > 0 then screenW = width end
        if type(height) == "number" and height > 0 then screenH = height end
    end

    if evadeHudLayoutCache.screenW == screenW
        and evadeHudLayoutCache.screenH == screenH
        and (nowMs - evadeHudLayoutCache.updatedAtMs) < EVADE_HUD_LAYOUT_CACHE_MS
    then
        return evadeHudLayoutCache.x,
            evadeHudLayoutCache.y,
            evadeHudLayoutCache.w,
            evadeHudLayoutCache.h,
            evadeHudLayoutCache.textScale,
            evadeHudLayoutCache.accentW,
            evadeHudLayoutCache.padLeft,
            evadeHudLayoutCache.padRight
    end

    local starsRect = queryWantedStarsRect(screenW, screenH)
    local matchAspect, aspectSetting = nil, nil
    if not starsRect then
        matchAspect, aspectSetting = queryHudAspectSettings()
    end

    local x, y, w, h, textScale, accentW, padLeft, padRight = GtasaPoliceData.computeEvadeBannerRect(
        screenW,
        screenH,
        starsRect,
        matchAspect,
        aspectSetting
    )

    evadeHudLayoutCache.screenW = screenW
    evadeHudLayoutCache.screenH = screenH
    evadeHudLayoutCache.updatedAtMs = nowMs
    evadeHudLayoutCache.x = x
    evadeHudLayoutCache.y = y
    evadeHudLayoutCache.w = w
    evadeHudLayoutCache.h = h
    evadeHudLayoutCache.textScale = textScale
    evadeHudLayoutCache.accentW = accentW
    evadeHudLayoutCache.padLeft = padLeft
    evadeHudLayoutCache.padRight = padRight

    return x, y, w, h, textScale, accentW, padLeft, padRight
end

local function renderEvadeHud()
    local status = evadeHud
    if not status then return end
    local nowMs = getTickCount()
    if status.phase == "clear" and nowMs >= status.clearUntilMs then
        evadeHud = nil
        if type(removeEventHandler) == "function" then
            removeEventHandler("onClientRender", root, renderEvadeHud)
        end
        evadeHudBound = false
        return
    end
    if type(dxDrawRectangle) ~= "function"
        or type(dxDrawText) ~= "function"
        or type(tocolor) ~= "function"
    then
        return
    end

    local phase = status.phase
    local label
    local accent = tocolor(225, 55, 55, 255)
    if phase == "SEARCH" or phase == "search" then
        label = string.format(
            "POLICIA PROCURANDO NA AREA: %ds (SAIA DO CIRCULO)",
            tonumber(status.remainingSec) or 0
        )
        accent = tocolor(245, 190, 45, 255)
    elseif phase == "COOLDOWN" or phase == "evading" then
        if status.cooldownBoosted == true then
            label = string.format("DESPISTANDO A POLICIA: %ds (ESCONDIDO)", tonumber(status.remainingSec) or 0)
        else
            label = string.format("DESPISTANDO A POLICIA: %ds", tonumber(status.remainingSec) or 0)
        end
        accent = tocolor(70, 210, 110, 255)
    elseif phase == "ESCAPED" or phase == "escaped" or phase == "clear" then
        label = "VOCE DESPISTOU A POLICIA"
        accent = tocolor(70, 210, 110, 255)
    else
        label = "PERSEGUICAO POLICIAL ATIVA: " .. tostring(status.stars or 0) .. " ESTRELAS"
    end

    local x, y, w, h, textScale, accentW, padLeft, padRight = getEvadeBannerLayout(nowMs)
    dxDrawRectangle(x, y, w, h, tocolor(12, 14, 18, 195))
    dxDrawRectangle(x, y, accentW, h, accent)
    dxDrawText(label, x + padLeft, y, x + w - padRight, y + h, tocolor(255, 245, 230, 255),
        textScale, "default-bold", "center", "center", true, false, false)
end

local function handleEvadeStatus(status)
    if type(status) ~= "table" then return end
    local ph = status.phase
    if ph == "clear" or ph == "escaped" or ph == "ESCAPED" or (tonumber(status.stars) or 0) < 1 then
        evadeHud = { phase = "clear", clearUntilMs = getTickCount() + 2200 }
    else
        evadeHud = status
    end
    if not evadeHudBound then
        evadeHudBound = true
        addEventHandler("onClientRender", root, renderEvadeHud)
    end
end

function GtasaPoliceClient.getRadarSnapshot()
    local st = evadeHud
    local ph = (st and st.phase) or "clear"
    local stars = (st and tonumber(st.stars)) or 0
    if ph == "clear" or ph == "ESCAPED" or ph == "escaped" then
        stars = 0
    end
    local units = {}
    local seenVeh = {}
    for ped, copState in pairs(syncedCops) do
        if isElement(ped) and not isPedDead(ped) and copState.mode ~= "idle" then
            local veh = getPedOccupiedVehicle(ped)
            if not isElement(veh) and isElement(copState.vehicle) then
                veh = copState.vehicle
            end
            if isElement(veh) then
                if not seenVeh[veh] then
                    seenVeh[veh] = true
                    units[#units + 1] = { veh = veh, ped = ped }
                end
            else
                units[#units + 1] = { veh = nil, ped = ped }
            end
        end
    end
    return {
        stars = stars,
        phase = ph,
        searchCenterX = st and st.searchCenterX or nil,
        searchCenterY = st and st.searchCenterY or nil,
        searchRadius = st and st.searchRadius or nil,
        cooldownBoosted = (st and st.cooldownBoosted == true) or false,
        units = units,
    }
end

local function handleLocalPlayerWasted()
    evadeHud = nil
    if evadeHudBound and type(removeEventHandler) == "function" then
        removeEventHandler("onClientRender", root, renderEvadeHud)
    end
    evadeHudBound = false
end

local function markLocalExplosiveFire(nowMs)
    if localPlayer ~= nil then
        recentLoudActionMs[localPlayer] = nowMs
    end
    lastExplosiveFireMs = nowMs
    if (nowMs - lastExplosiveReportMs) >= EXPLOSIVE_REPORT_THROTTLE_MS then
        lastExplosiveReportMs = nowMs
        if type(triggerServerEvent) == "function" then
            triggerServerEvent("gtasa:police:reportExplosiveFire", resourceRoot)
        end
    end
end

local function handleClientWeaponFire(weapon)
    if type(weapon) ~= "number" then
        return
    end
    if (weapon >= 22 and weapon <= 39) or weapon == 16 or weapon == 18 then
        local nowMs = getTickCount()
        if localPlayer ~= nil then
            recentLoudActionMs[localPlayer] = nowMs
        end
        if EXPLOSIVE_WEAPONS[weapon] then
            markLocalExplosiveFire(nowMs)
        end
        if (nowMs - lastShotReportedMs) >= GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS then
            lastShotReportedMs = nowMs
            triggerServerEvent("gtasa:police:reportPublicShot", resourceRoot, false)
        end
    end
end

local function handleClientProjectileCreation(creator)
    if localPlayer == nil or creator ~= localPlayer then
        return
    end
    if type(getProjectileType) == "function" and isElement(source) then
        local projType = getProjectileType(source)
        if type(projType) == "number" and EXPLOSIVE_PROJECTILE_TYPES[projType] ~= true then
            return
        end
    end
    markLocalExplosiveFire(getTickCount())
end

local function handleClientExplosion(x, y, z, theType)
    if source ~= localPlayer then
        return
    end
    local nowMs = getTickCount()
    local expType = tonumber(theType)
    local vehTypes = GtasaPoliceData.VEHICLE_EXPLOSION_TYPES
    if expType ~= nil and type(vehTypes) == "table" and vehTypes[expType] == true then
        local recentWindow = GtasaPoliceData.EXPLOSION_VEHICLE_RECENT_SHOT_MS or 3000
        if (nowMs - lastExplosiveFireMs) > recentWindow then
            return
        end
    end
    if localPlayer ~= nil then
        recentLoudActionMs[localPlayer] = nowMs
    end
    local expThrottle = GtasaPoliceData.PUBLIC_EXPLOSION_THROTTLE_MS or GtasaPoliceData.PUBLIC_SHOT_THROTTLE_MS
    if (nowMs - lastExplosionReportedMs) >= expThrottle then
        lastExplosionReportedMs = nowMs
        triggerServerEvent("gtasa:police:reportPublicShot", resourceRoot, true, x, y, z, expType)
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
    if not localPlayer then
        return
    end
    local ped = source
    if not isElement(ped) or getElementType(ped) ~= "ped" or isPedDead(ped) then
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

    local nowMs = getTickCount()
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
    for _, st in pairs(syncedCops) do
        if st.awarenessStartMs then
            st.awarenessStartMs[source] = nil
        end
        if st.lastLosSentByTarget then
            st.lastLosSentByTarget[source] = nil
        end
        if st.lastReportedLos then
            st.lastReportedLos[source] = nil
        end
    end
    recentLoudActionMs[source] = nil
    lastVehicleDamageMs[source] = nil
    lastPedAssaultMs[source] = nil
end

local function startClientSync()
    if not isTimer(syncTimer) then
        syncTimer = setTimer(syncTick, GtasaPoliceData.SYNC_TICK_MS, 0)
    end
    if localPlayer ~= nil and type(triggerServerEvent) == "function" then
        triggerServerEvent("gtasa:police:requestEvadeStatus", resourceRoot)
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
    recentLoudActionMs = {}
    lastShotReportedMs = -10000
    lastExplosiveFireMs = -10000
    lastExplosiveReportMs = -10000
    lastExplosionReportedMs = -10000
    lastVehicleDamageMs = {}
    lastPedAssaultMs = {}
    clearTable(scratchStale)
    clearTable(scratchActiveShooters)
    clearTable(scratchRhinoFired)
    clearTable(scratchLosTargets)
    clearTable(scratchLosSeen)
    clearTable(scratchConfirmedLos)
    clearTable(scratchTargetSet)
    clearTable(scratchRawDangers)
    clearTable(scratchUnstuckInput)
    evadeHud = nil
    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:policeSyncState", resourceRoot, handlePoliceSyncState)
        removeEventHandler("gtasa:police:evadeStatus", resourceRoot, handleEvadeStatus)
        if evadeHudBound then removeEventHandler("onClientRender", root, renderEvadeHud) end
        removeEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
        removeEventHandler("onClientVehicleDamage", root, handleClientVehicleDamage)
        removeEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
        removeEventHandler("onClientProjectileCreation", root, handleClientProjectileCreation)
        removeEventHandler("onClientResourceStart", resourceRoot, startClientSync)
        removeEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
        if localPlayer ~= nil then
            removeEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
            removeEventHandler("onClientExplosion", localPlayer, handleClientExplosion)
            removeEventHandler("onClientPlayerWasted", localPlayer, handleLocalPlayerWasted)
        end
    end
    evadeHudBound = false
end

addEventHandler("gtasa:policeSyncState", resourceRoot, handlePoliceSyncState)
addEventHandler("gtasa:police:evadeStatus", resourceRoot, handleEvadeStatus)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientVehicleDamage", root, handleClientVehicleDamage)
addEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
addEventHandler("onClientProjectileCreation", root, handleClientProjectileCreation)
addEventHandler("onClientResourceStart", resourceRoot, startClientSync)
addEventHandler("onClientResourceStop", resourceRoot, stopClientSync)
if localPlayer ~= nil then
    addEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
    addEventHandler("onClientExplosion", localPlayer, handleClientExplosion)
    addEventHandler("onClientPlayerWasted", localPlayer, handleLocalPlayerWasted)
end

startClientSync()
