-- luacheck: globals GtasaPoliceData
-- Shared constants, crime definitions, escalation tables, and math helpers (Lua 5.1.5)
GtasaPoliceData = GtasaPoliceData or {}
local M = GtasaPoliceData

M.MIN_WANTED = 0
M.MAX_WANTED = 6

M.SPAWN_MIN_RADIUS = 80
M.SPAWN_MAX_RADIUS = 160
M.EVASION_SPAWN_MIN_RADIUS = 180
M.EVASION_SPAWN_MAX_RADIUS = 300
M.DESPAWN_RADIUS = 190
M.CLUSTER_RADIUS = 200
M.MIN_SPAWN_SEPARATION = 14
M.POLICE_PRIORITY = 10

-- Dismount & Reboard constants
M.DISMOUNT_DIST = 22.0
M.DISMOUNT_TARGET_MAX_SPEED_KMH = 10.0
M.DISMOUNT_VEH_MAX_SPEED_KMH = 28.0
M.DISMOUNT_LATERAL_OFFSET = 1.9
M.REBOARD_DIST = 42.0
M.REBOARD_MAX_VEH_DIST = 26.0
M.REBOARD_COOLDOWN_MS = 4500

-- Combat, Drive-By & Rhino constants
M.SHOOT_RANGE = 35.0
M.MELEE_RANGE = 2.6
M.DRIVEBY_RANGE = 38.0
M.DRIVEBY_SPREAD_XY = 1.35
M.DRIVEBY_SPREAD_Z = 0.45

M.RHINO_MIN_FIRE_DIST = 14.0
M.RHINO_MAX_FIRE_DIST = 68.0
M.RHINO_FIRE_COOLDOWN_MS = 5200
M.RHINO_MAX_AIM_ERROR_DEG = 12.0
M.RHINO_TURRET_STEP_DEG = 18.0
M.RHINO_TURRET_YAW_SIGN = 1

M.FIRST_SHOT_DELAY_MS = 800
M.BURST_ON_MS = 480
M.BURST_CYCLE_MS = 1430
M.GROUND_NORMAL_Z_THRESHOLD = 0.75

-- 3D Obstacle Avoidance constants
M.OBSTACLE_RAY_START_DIST = 3.2
M.OBSTACLE_RAY_CENTER_DIST = 11.5
M.OBSTACLE_RAY_SIDE_DIST = 9.5
M.OBSTACLE_FEELER_DEG = 25.0
M.POLICE_STUCK_MS = 1400
M.POLICE_REVERSE_DURATION_MS = 1350

-- Timing & distances
M.LOS_REPORT_THROTTLE_MS = 500
M.LOS_EXPIRE_MS = 2000
M.POLICE_DETECTION_RADIUS = 70.0
M.PUBLIC_SHOT_WITNESS_RADIUS = 65.0
M.PUBLIC_SHOT_THROTTLE_MS = 1000
M.INTERCEPT_REFRESH_MS = 2000
M.INTERCEPT_MAX_STEPS = 16
M.SERVER_TICK_MS = 500
M.SYNC_TICK_MS = 120
M.CORPSE_CLEANUP_MS = 10000
M.WRECK_CLEANUP_MS = 10000
M.MAX_LOS_DISTANCE = 120.0
M.VEHICLE_ATTACK_WINDOW_MS = 10000
M.VEHICLE_ATTACK_SHOT_RADIUS = 60.0

M.VEHICLE_SEAT_CAPACITY = {
    [432] = 1, -- Rhino
    [523] = 1, -- HPV1000 police bike
    [596] = 4, -- Police LS
    [597] = 4, -- Police SF
    [598] = 4, -- Police LV
    [599] = 2, -- Police Ranger
    [427] = 4, -- Enforcer
    [490] = 4, -- FBI Rancher
    [470] = 4, -- Patriot
    [433] = 2, -- Barracks
}

M.CRIMES = {
    public_shooting = {
        minStars = 1,
        cooldownMs = 8000,
    },
    carjacking = {
        minStars = 1,
        cooldownMs = 5000,
    },
    ped_assault = {
        minStars = 1,
        cooldownMs = 5000,
    },
    police_assault = {
        minStars = 2,
        cooldownMs = 1000,
    },
    rob_restaurant = {
        minStars = 2,
        cooldownMs = 5000,
    },
    rob_ammu_nation = {
        minStars = 3,
        cooldownMs = 5000,
    },
    kill_civilian = {
        minStars = 2,
        cooldownMs = 2000,
        escalateCount = 3,
        escalateTo = 3,
    },
    explosion = {
        minStars = 2,
        cooldownMs = 6000,
        stepMinStars = 2,
        maxStars = 4,
    },
    kill_police = {
        minStars = 3,
        cooldownMs = 1000,
        stepEvery = 3,
        maxStars = 6,
    },
    destroy_police_vehicle = {
        minStars = 3,
        cooldownMs = 1000,
        stepEvery = 2,
        maxStars = 6,
    },
}

M.REGIONAL_POLICE = {
    LS = {
        vehicleModel = 596,
        pedSkin = 280,
        label = "LSPD",
    },
    SF = {
        vehicleModel = 597,
        pedSkin = 281,
        label = "SFPD",
    },
    LV = {
        vehicleModel = 598,
        pedSkin = 282,
        label = "LVPD",
    },
    COUNTRYSIDE = {
        vehicleModel = 599,
        pedSkin = 283,
        label = "Ranger",
    },
}

M.ESCALATION = {
    [1] = {
        maxVehicles = 3,
        pedsPerVeh = 2,
        force = "regional",
        intercept = false,
        weapons = { 3, 22 },
        decayMs = 45000,
    },
    [2] = {
        maxVehicles = 5,
        pedsPerVeh = 2,
        force = "regional",
        intercept = false,
        weapons = { 22, 25 },
        decayMs = 75000,
    },
    [3] = {
        maxVehicles = 5,
        pedsPerVeh = 2,
        force = "regional",
        intercept = true,
        weapons = { 25, 29 },
        decayMs = 150000,
    },
    [4] = {
        maxVehicles = 6,
        pedsPerVeh = 2,
        force = "swat",
        intercept = true,
        vehicleModels = { 427 },
        includeRegional = true,
        pedSkin = 285,
        weapons = { 29, 31 },
        decayMs = 150000,
    },
    [5] = {
        maxVehicles = 6,
        pedsPerVeh = 2,
        force = "fbi",
        intercept = true,
        vehicleModels = { 490 },
        pedSkin = 286,
        weapons = { 31, 29 },
        decayMs = 150000,
    },
    [6] = {
        maxVehicles = 7,
        pedsPerVeh = 2,
        force = "army",
        intercept = true,
        vehicleModels = { 470, 433 },
        rhinoModel = 432,
        pedSkin = 287,
        weapons = { 29, 31 },
        decayMs = 150000,
    },
}

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function M.clamp(val, minV, maxV)
    local n = tonumber(val) or 0
    if not isFinite(n) then
        n = 0
    end
    local lo = tonumber(minV) or 0
    local hi = tonumber(maxV) or 0
    if lo > hi then
        lo, hi = hi, lo
    end
    if n < lo then
        return lo
    end
    if n > hi then
        return hi
    end
    return n
end

function M.dist2D(x1, y1, x2, y2)
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    return math.sqrt((dx * dx) + (dy * dy))
end

function M.dist3D(x1, y1, z1, x2, y2, z2)
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    local dz = (tonumber(z2) or 0) - (tonumber(z1) or 0)
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
end

function M.normalizeAngle180(deg)
    local d = tonumber(deg) or 0
    if not isFinite(d) then
        return 0
    end
    local norm = ((d + 180) % 360) - 180
    if norm == 0 then
        return 0
    end
    return norm
end

function M.isVehicleFlipped(rx, ry)
    local normRx = M.normalizeAngle180(rx or 0)
    local normRy = M.normalizeAngle180(ry or 0)
    return math.abs(normRx) > 110 or math.abs(normRy) > 110
end

-- MTA:SA heading convention:
-- 0 deg = North (0, +1), 90 deg = West (-1, 0), 180 deg = South (0, -1), 270 deg = East (+1, 0)
function M.computeHeadingMTA(dx, dy)
    local x = tonumber(dx) or 0
    local y = tonumber(dy) or 0
    if not isFinite(x) or not isFinite(y) or (x == 0 and y == 0) then
        return 0
    end
    local heading = (math.deg(math.atan2(-x, y)) + 360) % 360
    if heading == 0 then
        return 0
    end
    return heading
end

function M.computePedCameraRotation(dx, dy)
    local heading = M.computeHeadingMTA(dx, dy)
    local camRot = (360 - heading) % 360
    if camRot == 0 then
        return 0
    end
    return camRot
end

function M.angleDiffDeg(fromDeg, toDeg)
    local f = tonumber(fromDeg) or 0
    local t = tonumber(toDeg) or 0
    if not isFinite(f) or not isFinite(t) then
        return 0
    end
    local diff = ((t - f + 180) % 360) - 180
    if diff == 0 then
        return 0
    end
    return diff
end

function M.computeSteerForTarget(curX, curY, curRotZ, targetX, targetY)
    local dx = (tonumber(targetX) or 0) - (tonumber(curX) or 0)
    local dy = (tonumber(targetY) or 0) - (tonumber(curY) or 0)
    local dist = math.sqrt((dx * dx) + (dy * dy))
    if not isFinite(dist) or dist < 1e-4 then
        return 0, 0, 0
    end
    local desired = M.computeHeadingMTA(dx, dy)
    local diff = M.angleDiffDeg(curRotZ, desired)
    local steer = 0
    if math.abs(diff) >= 1e-6 then
        steer = M.clamp(diff / 40.0, -1.0, 1.0)
    end
    return steer, diff, dist
end

function M.getVehicleSeatCapacity(modelId, maxPassengersFromApi)
    local fromTable = M.VEHICLE_SEAT_CAPACITY[tonumber(modelId) or 0]
    local fromApi = nil
    if type(maxPassengersFromApi) == "number" and isFinite(maxPassengersFromApi) and maxPassengersFromApi >= 0 then
        fromApi = math.floor(maxPassengersFromApi) + 1
    end
    if fromTable and fromApi then
        return math.min(fromTable, fromApi)
    end
    return fromTable or fromApi or 2
end

function M.computeInitialWaypointIndex(waypoints, curX, curY, curRotZ, reachDist)
    if type(waypoints) ~= "table" or #waypoints == 0 then
        return 1
    end
    local vx = tonumber(curX) or 0
    local vy = tonumber(curY) or 0
    local rot = tonumber(curRotZ) or 0
    local reach = tonumber(reachDist) or 14.0
    if not isFinite(vx) or not isFinite(vy) or not isFinite(rot) then
        return 1
    end
    local rad = math.rad(rot)
    local fwdX = -math.sin(rad)
    local fwdY = math.cos(rad)

    local idx = 1
    while idx <= #waypoints do
        local wp = waypoints[idx]
        if type(wp) ~= "table" or type(wp.x) ~= "number" or type(wp.y) ~= "number" then
            idx = idx + 1
        else
            local dx = wp.x - vx
            local dy = wp.y - vy
            local dist = math.sqrt((dx * dx) + (dy * dy))
            local dot = (dx * fwdX) + (dy * fwdY)
            if dist < reach or dot < 0 then
                idx = idx + 1
            else
                break
            end
        end
    end
    return idx
end

function M.computeDismountTransform(vx, vy, vz, rz, seat, tx, ty)
    local x = tonumber(vx) or 0
    local y = tonumber(vy) or 0
    local z = tonumber(vz) or 0
    local rotZ = tonumber(rz) or 0
    local s = math.max(0, math.floor(tonumber(seat) or 0))

    local rad = math.rad(rotZ)
    local fwdX = -math.sin(rad)
    local fwdY = math.cos(rad)
    local rightX = math.cos(rad)
    local rightY = math.sin(rad)

    local sideSign = ((s % 2) == 0) and -1.0 or 1.0
    local latOffset = sideSign * (M.DISMOUNT_LATERAL_OFFSET or 1.9)
    local longOffset = (s <= 1) and 0.45 or -0.85

    local outX = x + (rightX * latOffset) + (fwdX * longOffset)
    local outY = y + (rightY * latOffset) + (fwdY * longOffset)
    local outZ = z + 0.30

    local heading = (rotZ % 360)
    if tx ~= nil and ty ~= nil then
        local targetX = tonumber(tx) or outX
        local targetY = tonumber(ty) or outY
        heading = M.computeHeadingMTA(targetX - outX, targetY - outY)
    end
    return outX, outY, outZ, heading
end

function M.computePursuitTargetPoint(vx, vy, rz, vcx, vcy, tx, ty, rzt, vtx, vty)
    local xC = tonumber(vx) or 0
    local yC = tonumber(vy) or 0
    local rotC = tonumber(rz) or 0
    local velCX = tonumber(vcx) or 0
    local velCY = tonumber(vcy) or 0
    local xT = tonumber(tx) or 0
    local yT = tonumber(ty) or 0
    local rotT = tonumber(rzt) or 0
    local velTX = tonumber(vtx) or 0
    local velTY = tonumber(vty) or 0

    local d = M.dist2D(xC, yC, xT, yT)
    local speedTKmh = math.sqrt((velTX * velTX) + (velTY * velTY)) * 180.0
    local speedCKmh = math.sqrt((velCX * velCX) + (velCY * velCY)) * 180.0

    local radT = math.rad(rotT)
    local fwdTX = -math.sin(radT)
    local fwdTY = math.cos(radT)
    local rightTX = math.cos(radT)
    local rightTY = math.sin(radT)

    local radC = math.rad(rotC)
    local fwdCX = -math.sin(radC)
    local fwdCY = math.cos(radC)
    local dotFwd = (fwdCX * fwdTX) + (fwdCY * fwdTY)

    if d <= 12.0 and speedTKmh >= 15.0 and dotFwd > 0.35 then
        local relRight = ((xC - xT) * rightTX) + ((yC - yT) * rightTY)
        local side = (relRight >= 0) and 1.0 or -1.0
        local pitX = xT + (fwdTX * -1.6) + (rightTX * (side * 0.65))
        local pitY = yT + (fwdTY * -1.6) + (rightTY * (side * 0.65))
        return pitX, pitY, "pit"
    end

    if d > 16.0 and d <= 55.0 then
        local dtLead = M.clamp(d / math.max(speedCKmh / 3.6, 15.0), 0.15, 1.10)
        local aimX = xT + (velTX * 50.0) * dtLead
        local aimY = yT + (velTY * 50.0) * dtLead
        return aimX, aimY, "lead"
    end

    if d <= 16.0 and speedTKmh >= 10.0 then
        local dtLead = M.clamp(d / math.max(speedCKmh / 3.6, 20.0), 0.0, 0.35)
        local aimX = xT + (velTX * 50.0) * dtLead
        local aimY = yT + (velTY * 50.0) * dtLead
        return aimX, aimY, "ram"
    end

    return xT, yT, "direct"
end

function M.computeScaledSpread(dist, targetInVeh)
    local d = tonumber(dist) or 0
    if not isFinite(d) or d < 0 then
        d = 0
    end
    local base = 0.8 + (0.04 * d)
    if targetInVeh then
        base = base * 1.5
    end
    return base
end

function M.computeDrivebyAimPoint(tx, ty, tz, seat, nowMs, spreadRadius)
    local x = tonumber(tx) or 0
    local y = tonumber(ty) or 0
    local z = tonumber(tz) or 0
    local s = tonumber(seat) or 0
    local t = tonumber(nowMs) or 0

    local baseXY = M.DRIVEBY_SPREAD_XY or 1.35
    local baseZ = M.DRIVEBY_SPREAD_Z or 0.45
    local xySpread = baseXY
    local zSpread = baseZ
    if type(spreadRadius) == "number" and isFinite(spreadRadius) and spreadRadius >= 0 then
        xySpread = spreadRadius
        if baseXY > 0 then
            zSpread = baseZ * (spreadRadius / baseXY)
        end
    end

    local phase = s * 1.9
    local aimX = x + math.sin((0.0065 * t) + phase) * xySpread
    local aimY = y + math.cos((0.0083 * t) + phase) * xySpread
    local aimZ = z + 0.35 + math.sin(0.0051 * t) * zSpread
    return aimX, aimY, aimZ
end

function M.getMaxSimultaneousShooters(stars)
    return math.min(6, math.max(2, (tonumber(stars) or 1) + 1))
end

function M.computeRhinoTurretAngles(vx, vy, vz, rx, ry, rz, tx, ty, tz, curYawRad, _curPitchRad, maxStepDeg)
    local xV = tonumber(vx) or 0
    local yV = tonumber(vy) or 0
    local zV = tonumber(vz) or 0
    local normRx = M.normalizeAngle180(rx or 0)
    local normRy = M.normalizeAngle180(ry or 0)
    local rotZ = tonumber(rz) or 0
    local xT = tonumber(tx) or 0
    local yT = tonumber(ty) or 0
    local zT = tonumber(tz) or 0
    local curYaw = tonumber(curYawRad) or 0
    local stepLimitDeg = tonumber(maxStepDeg) or M.RHINO_TURRET_STEP_DEG or 18.0
    local yawSign = M.RHINO_TURRET_YAW_SIGN or 1

    local worldHeading = M.computeHeadingMTA(xT - xV, yT - yV)
    local targetYawDeg = M.angleDiffDeg(rotZ, worldHeading) * yawSign
    local curYawDeg = math.deg(curYaw)
    local deltaYawDeg = M.angleDiffDeg(curYawDeg, targetYawDeg)
    local stepDeg = M.clamp(deltaYawDeg, -stepLimitDeg, stepLimitDeg)
    local nextYawDeg = M.angleDiffDeg(0, curYawDeg + stepDeg)
    local nextYawRad = math.rad(nextYawDeg)
    local aimErrorDeg = math.abs(deltaYawDeg - stepDeg)

    local zTurret = zV + 1.15
    local zAim = zT + 0.45
    local d2D = math.max(1.0, M.dist2D(xV, yV, xT, yT))
    local d3D = M.dist3D(xV, yV, zV, xT, yT, zT)

    local rawPitch = math.atan2(zAim - zTurret, d2D)
    rawPitch = rawPitch - math.rad((normRx * math.cos(nextYawRad)) + (normRy * math.sin(nextYawRad)))
    local nextPitchRad = M.clamp(rawPitch, -0.20, 0.45)

    return nextYawRad, nextPitchRad, aimErrorDeg, d3D
end

function M.computePoliceObstacleAvoidance(
    baseSteer,
    baseTargetKmh,
    centerHit,
    leftHit,
    rightHit,
    speedKmh,
    stuckMs,
    isReversing,
    reverseSteer,
    isRammingClose
)
    local steer = M.clamp(tonumber(baseSteer) or 0, -1.0, 1.0)
    local targetKmh = tonumber(baseTargetKmh) or 105.0
    local spd = tonumber(speedKmh) or 0
    local stuck = tonumber(stuckMs) or 0

    if isReversing == true then
        local revSteer = tonumber(reverseSteer) or ((steer >= 0) and -0.9 or 0.9)
        return {
            mode = "reverse",
            steer = revSteer,
            targetKmh = 0,
            startReverse = false,
            reverseDurationMs = M.POLICE_REVERSE_DURATION_MS,
        }
    end

    if stuck >= (M.POLICE_STUCK_MS or 1400) and spd < 3.5 then
        local revSteer
        if leftHit and not rightHit then
            revSteer = 0.9
        elseif rightHit and not leftHit then
            revSteer = -0.9
        else
            revSteer = (steer >= 0) and -0.9 or 0.9
        end
        return {
            mode = "reverse",
            steer = revSteer,
            targetKmh = 0,
            startReverse = true,
            reverseDurationMs = M.POLICE_REVERSE_DURATION_MS,
        }
    end

    if not centerHit then
        if not isRammingClose then
            if leftHit and not rightHit then
                steer = M.clamp(steer - 0.35, -1.0, 1.0)
            elseif rightHit and not leftHit then
                steer = M.clamp(steer + 0.35, -1.0, 1.0)
            end
        end
        return {
            mode = "drive",
            steer = steer,
            targetKmh = targetKmh,
            startReverse = false,
        }
    end

    if not leftHit and rightHit then
        return {
            mode = "avoid",
            steer = 0.85,
            targetKmh = math.min(targetKmh, 48.0),
            startReverse = false,
        }
    elseif leftHit and not rightHit then
        return {
            mode = "avoid",
            steer = -0.85,
            targetKmh = math.min(targetKmh, 48.0),
            startReverse = false,
        }
    elseif not leftHit and not rightHit then
        local avoidSteer = (steer < -0.05) and -0.85 or 0.85
        return {
            mode = "avoid",
            steer = avoidSteer,
            targetKmh = math.min(targetKmh, 48.0),
            startReverse = false,
        }
    end

    return {
        mode = "brake",
        steer = steer,
        targetKmh = 0,
        startReverse = false,
    }
end

-- Native GTA:SA / MTA 1.6 HUD layout constants (640x448 virtual space).
-- Sources: gta-reversed-modern (Hud.cpp), mtasa-blue (CHudSA.cpp, CFontSA.cpp, CSettingsSA.cpp),
-- and GTA:SA 1.0 US CHud::DrawWanted (0x58D9A0; WantedY 0x866C5C = 114.0, YScale 0x866C64 = 1.21).
M.HUD_VIRTUAL_W = 640.0
M.HUD_VIRTUAL_H = 448.0
M.HUD_BASE_ASPECT = 4.0 / 3.0
M.HUD_WANTED_RIGHT_MARGIN_VIRTUAL = 32.0
M.HUD_WANTED_TOP_VIRTUAL = 114.0
M.HUD_WANTED_FONT_SCALE_X = 0.6
M.HUD_WANTED_FONT_SCALE_Y = 1.21
M.HUD_WANTED_EMPTY_SCALE_MULT = 1.2
M.HUD_FONT_HEIGHT_PER_SCALE = 18.0
M.HUD_WANTED_STAR_STEP_VIRTUAL = 22.0
M.HUD_WANTED_MAX_STARS = 6
M.HUD_TOP_RIGHT_TOP_VIRTUAL = 20.0
M.HUD_TOP_RIGHT_WIDTH_VIRTUAL = 190.0

-- Evade banner layout constants (720p reference height)
M.EVADE_BANNER_REF_H = 720.0
M.EVADE_BANNER_WIDTH_720 = 294.0
M.EVADE_BANNER_HEIGHT_720 = 36.0
M.EVADE_BANNER_GAP_720 = 6.0
M.EVADE_BANNER_ACCENT_W_720 = 4.0
M.EVADE_BANNER_TEXT_PAD_L_720 = 10.0
M.EVADE_BANNER_TEXT_PAD_R_720 = 6.0
M.EVADE_BANNER_TEXT_SCALE_720 = 0.9
M.EVADE_BANNER_SCREEN_MARGIN_720 = 8.0

local function resolveAspectRatioValue(screenW, screenH, aspectRatioSetting)
    if aspectRatioSetting == "4:3" then
        return 4.0 / 3.0
    elseif aspectRatioSetting == "16:10" then
        return 16.0 / 10.0
    elseif aspectRatioSetting == "16:9" then
        return 16.0 / 9.0
    end
    return screenW / screenH
end

function M.computeNativeHudScale(screenW, screenH, hudMatchAspectRatio, aspectRatioSetting)
    local sw = (isFinite(screenW) and screenW > 0) and screenW or 1280.0
    local sh = (isFinite(screenH) and screenH > 0) and screenH or 720.0
    local scaleX = sw / M.HUD_VIRTUAL_W
    local baseScaleY = sh / M.HUD_VIRTUAL_H

    if hudMatchAspectRatio == false then
        return scaleX, baseScaleY
    end

    local aspect = resolveAspectRatioValue(sw, sh, aspectRatioSetting)
    local aspectFactor = aspect / M.HUD_BASE_ASPECT
    if hudMatchAspectRatio == nil then
        -- Conservative default: MTA 1.6 enables HUD Match Aspect Ratio by default,
        -- so never place the fallback above the aspect-adjusted widescreen position.
        aspectFactor = math.max(1.0, aspectFactor)
    end
    return scaleX, baseScaleY * aspectFactor
end

function M.computeNativeWantedStarsRect(screenW, screenH, hudMatchAspectRatio, aspectRatioSetting)
    local sw = (isFinite(screenW) and screenW > 0) and screenW or 1280.0
    local sh = (isFinite(screenH) and screenH > 0) and screenH or 720.0
    local scaleX, scaleY = M.computeNativeHudScale(sw, sh, hudMatchAspectRatio, aspectRatioSetting)

    local right = sw - (M.HUD_WANTED_RIGHT_MARGIN_VIRTUAL * scaleX)
    local width = (M.HUD_WANTED_STAR_STEP_VIRTUAL * M.HUD_WANTED_MAX_STARS) * scaleX
    local left = right - width
    local top = M.HUD_WANTED_TOP_VIRTUAL * scaleY
    local height = (M.HUD_WANTED_FONT_SCALE_Y * M.HUD_WANTED_EMPTY_SCALE_MULT * M.HUD_FONT_HEIGHT_PER_SCALE) * scaleY

    return {
        left = left,
        top = top,
        right = right,
        bottom = top + height,
        width = width,
        height = height,
        source = "fallback",
    }
end

function M.computeNativeTopRightHudRect(screenW, screenH, hudMatchAspectRatio, aspectRatioSetting)
    local sw = (isFinite(screenW) and screenW > 0) and screenW or 1280.0
    local sh = (isFinite(screenH) and screenH > 0) and screenH or 720.0
    local scaleX, scaleY = M.computeNativeHudScale(sw, sh, hudMatchAspectRatio, aspectRatioSetting)
    local stars = M.computeNativeWantedStarsRect(sw, sh, hudMatchAspectRatio, aspectRatioSetting)

    local top = M.HUD_TOP_RIGHT_TOP_VIRTUAL * scaleY
    local right = stars.right
    local left = right - (M.HUD_TOP_RIGHT_WIDTH_VIRTUAL * scaleX)
    return {
        left = left,
        top = top,
        right = right,
        bottom = stars.bottom,
    }
end

function M.buildWantedStarsRectFromApi(screenW, screenH, posX, posY, sizeW, sizeH, textW, textH, _fontAlignment)
    local sw = (isFinite(screenW) and screenW > 0) and screenW or 1280.0
    local sh = (isFinite(screenH) and screenH > 0) and screenH or 720.0
    if not isFinite(posX) or not isFinite(posY) then
        return nil
    end
    -- CHudSA returns (0, 0) before RenderWanted has drawn at least once.
    if posX <= 0 or posY <= 0 or posX > sw or posY >= sh then
        return nil
    end

    local baseScaleY = sh / M.HUD_VIRTUAL_H
    local baseScaleX = sw / M.HUD_VIRTUAL_W
    local fontScaleMaxH = 8.0 * baseScaleY
    local fontScaleMaxW = 8.0 * baseScaleX

    local heightFromText = (isFinite(textH) and textH > 0) and textH or nil
    local heightFromSize = nil
    if isFinite(sizeH) and sizeH > 0 then
        if sizeH < fontScaleMaxH then
            -- MTA 1.6 "wanted" is a text component: "size" returns CFont scaleY.
            heightFromSize = sizeH * M.HUD_FONT_HEIGHT_PER_SCALE * M.HUD_WANTED_EMPTY_SCALE_MULT
        else
            heightFromSize = sizeH
        end
    end

    local starHeightPx
    if heightFromText and heightFromSize then
        starHeightPx = math.max(heightFromText, heightFromSize)
    else
        starHeightPx = heightFromText or heightFromSize
    end
    if not starHeightPx or starHeightPx <= 0 or starHeightPx >= (sh * 0.5) then
        return nil
    end

    local groupWidthPx
    if isFinite(textW) and textW > 0 then
        groupWidthPx = textW * M.HUD_WANTED_MAX_STARS
    elseif isFinite(sizeW) and sizeW > 0 then
        if sizeW < fontScaleMaxW then
            groupWidthPx = (sizeW / M.HUD_WANTED_FONT_SCALE_X)
                * M.HUD_WANTED_STAR_STEP_VIRTUAL
                * M.HUD_WANTED_MAX_STARS
        elseif sizeW >= (sw * 0.08) then
            groupWidthPx = sizeW
        else
            groupWidthPx = sizeW * M.HUD_WANTED_MAX_STARS
        end
    else
        groupWidthPx = M.HUD_WANTED_STAR_STEP_VIRTUAL * M.HUD_WANTED_MAX_STARS * baseScaleX
    end

    -- GTA:SA CHud::DrawWanted always anchors the star row right-aligned ("right") at posX.
    -- Ignore external fontAlignment because MTA's getter returns global CFontSA::GetOrientation().
    local right = posX
    local left = posX - groupWidthPx

    return {
        left = left,
        top = posY,
        right = right,
        bottom = posY + starHeightPx,
        width = right - left,
        height = starHeightPx,
        source = "api",
    }
end

function M.computeEvadeBannerRect(screenW, screenH, starsRect, hudMatchAspectRatio, aspectRatioSetting)
    local sw = (isFinite(screenW) and screenW > 0) and screenW or 1280.0
    local sh = (isFinite(screenH) and screenH > 0) and screenH or 720.0
    local uiScale = sh / M.EVADE_BANNER_REF_H

    local starsRight, starsBottom
    if type(starsRect) == "table" then
        local r = starsRect.right
        if not isFinite(r) and isFinite(starsRect.x) then
            local rw = starsRect.w or starsRect.width
            if isFinite(rw) then
                r = starsRect.x + rw
            end
        end
        local b = starsRect.bottom
        if not isFinite(b) and isFinite(starsRect.y) then
            local rh = starsRect.h or starsRect.height
            if isFinite(rh) then
                b = starsRect.y + rh
            end
        end
        if isFinite(r) and isFinite(b) and r > 0 and b > 0 then
            starsRight = r
            starsBottom = b
        end
    end

    if not starsRight or not starsBottom then
        local fallback = M.computeNativeWantedStarsRect(sw, sh, hudMatchAspectRatio, aspectRatioSetting)
        starsRight = fallback.right
        starsBottom = fallback.bottom
    end

    local margin = M.EVADE_BANNER_SCREEN_MARGIN_720 * uiScale
    local maxW = math.max(1.0, sw - (margin * 2.0))
    local w = math.min(M.EVADE_BANNER_WIDTH_720 * uiScale, maxW)
    local h = M.EVADE_BANNER_HEIGHT_720 * uiScale
    local gap = M.EVADE_BANNER_GAP_720 * uiScale

    local x = M.clamp(starsRight - w, margin, math.max(margin, sw - w - margin))
    local y = M.clamp(starsBottom + gap, margin, math.max(margin, sh - h - margin))

    local textScale = M.EVADE_BANNER_TEXT_SCALE_720 * uiScale
    local accentW = M.EVADE_BANNER_ACCENT_W_720 * uiScale
    local padLeft = M.EVADE_BANNER_TEXT_PAD_L_720 * uiScale
    local padRight = M.EVADE_BANNER_TEXT_PAD_R_720 * uiScale

    return x, y, w, h, textScale, accentW, padLeft, padRight
end

return M
