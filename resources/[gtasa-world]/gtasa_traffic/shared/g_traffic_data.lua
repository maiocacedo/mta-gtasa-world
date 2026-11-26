-- luacheck: globals GtasaTrafficData
-- Shared constants, regional vehicle/skin pools, and pure MTA steering helpers (Lua 5.1.5)
GtasaTrafficData = GtasaTrafficData or {}
local M = GtasaTrafficData

M.SPAWN_MIN_RADIUS = 55
M.SPAWN_MAX_RADIUS = 165
M.DESPAWN_RADIUS = 195
M.SPAWN_FOV_MIN_RADIUS = 115
M.SPAWN_FOV_COS = 0.57
M.SPAWN_Z_OFFSET = 1.25
M.SPAWN_MAX_PITCH_DEG = 22.0
M.SPAWN_ROLLING_SPEED_KMH = 36.0
M.GROUND_SINK_CHECK_INTERVAL_MS = 450
M.GROUND_SINK_LIFT_COOLDOWN_MS = 600
M.GROUND_SINK_MIN_DEPTH = 0.30
M.GROUND_SINK_MAX_DEPTH = 2.80
M.GROUND_SINK_MIN_NORMAL_Z = 0.55
M.GROUND_SINK_PROBE_UP = 2.20
M.GROUND_SINK_PROBE_DOWN = 2.50
M.GROUND_SINK_CLEARANCE = 0.15
M.DEFAULT_VEH_BASE_DIST = 0.95
M.MAX_TRAFFIC_PER_CLUSTER = 35
M.ANGRY_TIMEOUT_MS = 30000
M.ANGRY_MAX_DIST = 45
M.MIN_SPAWN_SEPARATION = 14
M.DEFAULT_WAYPOINT_COUNT = 4
M.CLUSTER_RADIUS = 200

M.TRAFFIC_LIGHT_STOP_MIN_DIST = 6.0
M.TRAFFIC_LIGHT_STOP_MAX_DIST = 18.0
M.TRAFFIC_LIGHT_MAX_WAIT_MS = 15000
M.GROUND_NORMAL_Z_THRESHOLD = 0.75
M.UNSTUCK_REVERSE_DURATION_MS = 1800
M.UNSTUCK_STUCK_MS = 1400
M.OVERTAKE_WAIT_MS = 2500
M.HARD_STUCK_DESPAWN_MS = 10000
M.HARD_STUCK_RADIUS = 4.0
M.DRIVER_SPAWN_HEALTH = 70
M.MELEE_STAGGER_MS = 750
M.MELEE_PUNCH_COOLDOWN_MS = 700
M.PANIC_DURATION_MS = 18000
M.PANIC_RADIUS_DAMAGE_SPLASH = 30.0
M.PANIC_RADIUS_GUNFIRE = 45.0
M.PANIC_RADIUS_EXPLOSION = 85.0
M.PANIC_TARGET_KMH = 115.0
M.ALERT_MAX_REPORT_DIST = 120.0
M.ALERT_DAMAGE_COOLDOWN_MS = 350
M.ALERT_AMBIENT_COOLDOWN_MS = 800

M.SPEED_LEVEL_KMH = {
    [1] = 45,
    [2] = 65,
    [3] = 90,
}

M.VEHICLES_BY_REGION = {
    LS = {
        401, 405, 410, 412, 418, 421, 426, 436, 439, 445,
        466, 467, 492, 517, 518, 526, 527, 536, 540, 546,
        547, 551, 566, 567, 580, 585,
    },
    SF = {
        402, 405, 411, 415, 429, 451, 458, 474, 477, 479,
        480, 491, 496, 507, 516, 541, 550, 558, 559, 560,
        561, 562, 565, 587,
    },
    LV = {
        400, 402, 409, 411, 415, 420, 429, 438, 445, 451,
        475, 480, 506, 507, 529, 533, 534, 535, 542, 555,
        579, 580,
    },
    COUNTRYSIDE = {
        400, 422, 478, 489, 500, 505, 525, 531, 543, 552,
        554, 578, 600, 605,
    },
}

M.DRIVER_SKINS_BY_REGION = {
    LS = {
        7, 14, 15, 19, 20, 21, 22, 23, 24, 25,
        28, 29, 30, 47, 48, 56, 66, 67, 93, 143,
        170, 184, 193, 299,
    },
    SF = {
        12, 17, 26, 37, 40, 41, 46, 55, 57, 58,
        59, 60, 91, 98, 120, 141, 150, 169, 172, 185,
        186, 187, 221, 224,
    },
    LV = {
        11, 20, 43, 45, 46, 59, 60, 72, 91, 113,
        124, 125, 126, 127, 141, 150, 171, 172, 185, 187,
        211, 240, 258, 295,
    },
    COUNTRYSIDE = {
        31, 32, 33, 34, 44, 128, 129, 130, 131, 132,
        133, 157, 158, 159, 160, 161, 162, 196, 197, 198,
        199, 200, 201, 202,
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

function M.getRegionVehicles(region)
    if type(region) == "string" and M.VEHICLES_BY_REGION[region] then
        return M.VEHICLES_BY_REGION[region]
    end
    return M.VEHICLES_BY_REGION.LS
end

function M.getRegionSkins(region)
    if type(region) == "string" and M.DRIVER_SKINS_BY_REGION[region] then
        return M.DRIVER_SKINS_BY_REGION[region]
    end
    return M.DRIVER_SKINS_BY_REGION.LS
end

function M.pickVehicleModel(region, randIdx)
    local list = M.getRegionVehicles(region)
    local idx = tonumber(randIdx)
    if not idx then
        idx = math.random(1, #list)
    else
        idx = ((math.floor(idx) - 1) % #list) + 1
    end
    return list[idx]
end

function M.pickDriverSkin(region, randIdx)
    local list = M.getRegionSkins(region)
    local idx = tonumber(randIdx)
    if not idx then
        idx = math.random(1, #list)
    else
        idx = ((math.floor(idx) - 1) % #list) + 1
    end
    return list[idx]
end

function M.speedLevelToKmh(speedVal)
    local s = tonumber(speedVal)
    if not isFinite(s) or s <= 0 then
        return M.SPEED_LEVEL_KMH[1]
    end
    if s > 10 then
        return M.clamp(s, 15, 130)
    end
    local level = math.floor(s + 0.5)
    return M.SPEED_LEVEL_KMH[level] or M.SPEED_LEVEL_KMH[1]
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

-- Signed shortest angular delta from fromDeg to toDeg in [-180, 180].
-- Positive = counter-clockwise (turn left in MTA); negative = clockwise (turn right in MTA).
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

-- Computes steering command in [-1, 1] (negative = right, positive = left in MTA),
-- reduced targetSpeedKmh in sharp curves (|angleDiff| > 25 deg ramps down to 35% speed),
-- and 2D distance to target.
function M.computeSteerAndSpeed(curX, curY, curRotZ, targetX, targetY, baseSpeedKmh)
    local cx = tonumber(curX) or 0
    local cy = tonumber(curY) or 0
    local tx = tonumber(targetX) or 0
    local ty = tonumber(targetY) or 0
    local rotZ = tonumber(curRotZ) or 0
    local base = tonumber(baseSpeedKmh) or M.SPEED_LEVEL_KMH[1]
    if not isFinite(base) or base < 0 then
        base = 0
    end

    local dx = tx - cx
    local dy = ty - cy
    local distToTarget = math.sqrt((dx * dx) + (dy * dy))
    if not isFinite(distToTarget) or distToTarget < 1e-4 then
        return 0, base, 0
    end

    local desiredHeading = M.computeHeadingMTA(dx, dy)
    local diff = M.angleDiffDeg(rotZ, desiredHeading)
    local steer = 0
    if math.abs(diff) >= 1e-6 then
        steer = M.clamp(diff / 45.0, -1.0, 1.0)
    end

    local absDiff = math.abs(diff)
    local speedFactor = 1.0
    if absDiff > 25.0 then
        local t = M.clamp((absDiff - 25.0) / (110.0 - 25.0), 0.0, 1.0)
        speedFactor = 1.0 - (0.65 * t)
    end
    local targetSpeedKmh = base * speedFactor

    return steer, targetSpeedKmh, distToTarget
end

-- MTA setPedCameraRotation uses clockwise degrees from North:
-- 0 = North, 90 = East, 180 = South, 270 = West.
function M.computePedCameraRotation(dx, dy)
    local heading = M.computeHeadingMTA(dx, dy)
    local camRot = (360 - heading) % 360
    if camRot == 0 then
        return 0
    end
    return camRot
end

-- Returns right-hand lane lateral offset in meters from the CPathNode line.
function M.computeLaneOffsetMeters(edgeLanes, isOneWay)
    local lanes = math.max(1, math.floor(tonumber(edgeLanes) or 1))
    if isOneWay == true or isOneWay == 1 then
        if lanes <= 1 then
            return 0.0
        end
        return 2.0
    end
    if lanes <= 1 then
        return 2.25
    end
    return 2.75
end

-- Shifts endpoint (bx, by) perpendicular to directed segment A(ax, ay) -> B(bx, by) into the right lane.
function M.computeRightLanePoint(ax, ay, bx, by, edgeLanes, isOneWay)
    local x1 = tonumber(ax) or 0
    local y1 = tonumber(ay) or 0
    local x2 = tonumber(bx) or 0
    local y2 = tonumber(by) or 0
    local dx = x2 - x1
    local dy = y2 - y1
    local len = math.sqrt((dx * dx) + (dy * dy))
    if not isFinite(len) or len < 1e-4 then
        return x2, y2
    end
    local offset = M.computeLaneOffsetMeters(edgeLanes, isOneWay)
    local rx = dy / len
    local ry = -dx / len
    return x2 + (rx * offset), y2 + (ry * offset)
end

local TL_NS_STOP_STATES = {
    [1] = true,
    [2] = true,
    [3] = true,
    [4] = true,
    [6] = true,
    [7] = true,
}

local TL_EW_STOP_STATES = {
    [0] = true,
    [1] = true,
    [2] = true,
    [4] = true,
    [6] = true,
    [8] = true,
}

-- Evaluates MTA:SA 1.6 getTrafficLightState() (0..9) for N-S (tlPhase=1) and E-W (tlPhase=2).
function M.shouldStopForTrafficLight(lightState, tlPhase, distToWp, waitMs)
    local phase = tonumber(tlPhase) or 0
    if phase ~= 1 and phase ~= 2 then
        return false
    end
    local dist = tonumber(distToWp)
    if not isFinite(dist) or dist < M.TRAFFIC_LIGHT_STOP_MIN_DIST or dist > M.TRAFFIC_LIGHT_STOP_MAX_DIST then
        return false
    end
    local waited = tonumber(waitMs) or 0
    if waited >= M.TRAFFIC_LIGHT_MAX_WAIT_MS then
        return false
    end
    local st = tonumber(lightState)
    if not isFinite(st) then
        return false
    end
    st = math.floor(st)
    if phase == 1 then
        return TL_NS_STOP_STATES[st] == true
    end
    return TL_EW_STOP_STATES[st] == true
end

-- Multi-ray obstacle avoidance, anti-sidewalk traffic queueing, and unstuck recovery decision.
-- Returns { steer, targetKmh, mode = "drive"|"avoid"|"brake"|"reverse", startReverse, reverseSteer }.
function M.computeObstacleAvoidance(
    baseSteer,
    baseTargetKmh,
    centerHit,
    leftHit,
    rightHit,
    speedKmh,
    stuckMs,
    isReversing,
    reverseSteer,
    centerKind,
    edgeLanes
)
    local bSteer = M.clamp(baseSteer or 0, -1.0, 1.0)
    local bSpeed = math.max(0, tonumber(baseTargetKmh) or 0)
    local spd = math.max(0, tonumber(speedKmh) or 0)
    local stuck = math.max(0, tonumber(stuckMs) or 0)
    local kind = (type(centerKind) == "string" and centerKind ~= "") and centerKind or "object"
    local lanes = math.max(1, math.floor(tonumber(edgeLanes) or 1))

    if isReversing == true then
        local rSteer = M.clamp(reverseSteer or -0.85, -1.0, 1.0)
        return {
            steer = rSteer,
            targetKmh = 0,
            mode = "reverse",
            startReverse = false,
            reverseSteer = rSteer,
        }
    end

    if not centerHit then
        local steer = bSteer
        if leftHit and not rightHit then
            steer = M.clamp(steer - 0.35, -1.0, 1.0)
        elseif rightHit and not leftHit then
            steer = M.clamp(steer + 0.35, -1.0, 1.0)
        end

        if spd < 2.0 and stuck >= 2800 then
            local rSteer = (steer >= 0) and -0.85 or 0.85
            return {
                steer = rSteer,
                targetKmh = 0,
                mode = "reverse",
                startReverse = true,
                reverseSteer = rSteer,
            }
        end

        return {
            steer = steer,
            targetKmh = bSpeed,
            mode = "drive",
            startReverse = false,
            reverseSteer = 0,
        }
    end

    if kind == "traffic" then
        if stuck >= M.OVERTAKE_WAIT_MS and not leftHit and lanes >= 2 then
            return {
                steer = 0.45,
                targetKmh = math.min(bSpeed, 24.0),
                mode = "avoid",
                startReverse = false,
                reverseSteer = 0,
            }
        end
        return {
            steer = bSteer,
            targetKmh = 0,
            mode = "brake",
            startReverse = false,
            reverseSteer = 0,
        }
    end

    if stuck >= M.UNSTUCK_STUCK_MS and spd < 3.0 then
        local rSteer = (bSteer >= 0) and -0.85 or 0.85
        return {
            steer = rSteer,
            targetKmh = 0,
            mode = "reverse",
            startReverse = true,
            reverseSteer = rSteer,
        }
    end

    if spd >= 5.0 and (not leftHit or not rightHit) then
        local avoidSteer
        if not leftHit and rightHit then
            avoidSteer = 0.65
        elseif leftHit and not rightHit then
            avoidSteer = -0.65
        else
            avoidSteer = (bSteer < -0.1) and -0.65 or 0.65
        end
        return {
            steer = avoidSteer,
            targetKmh = math.min(bSpeed, 22.0),
            mode = "avoid",
            startReverse = false,
            reverseSteer = 0,
        }
    end

    return {
        steer = bSteer,
        targetKmh = 0,
        mode = "brake",
        startReverse = false,
        reverseSteer = 0,
    }
end

-- Computes road slope pitch in degrees (MTA:SA ZYX: positive rotX tilts nose UP for uphill dz > 0).
function M.computeRoadSlopePitch(x1, y1, z1, x2, y2, z2, maxPitchDeg)
    local ax = tonumber(x1)
    local ay = tonumber(y1)
    local az = tonumber(z1)
    local bx = tonumber(x2)
    local by = tonumber(y2)
    local bz = tonumber(z2)
    if not isFinite(ax) or not isFinite(ay) or not isFinite(az)
        or not isFinite(bx) or not isFinite(by) or not isFinite(bz) then
        return 0, 0
    end
    local dx = bx - ax
    local dy = by - ay
    local dz = bz - az
    local d2 = math.sqrt((dx * dx) + (dy * dy))
    if not isFinite(d2) or d2 < 2.0 then
        return 0, 0
    end
    local maxPitch = tonumber(maxPitchDeg)
    if not isFinite(maxPitch) or maxPitch <= 0 then
        maxPitch = M.SPAWN_MAX_PITCH_DEG
    end
    local pitch = M.clamp(math.deg(math.atan2(dz, d2)), -maxPitch, maxPitch)
    return pitch, dz
end

-- Computes elevated spawn Z offset with extra clearance proportional to road slope delta-Z.
function M.computeSpawnZOffset(baseOffset, slopeDz)
    local base = tonumber(baseOffset)
    if not isFinite(base) then
        base = M.SPAWN_Z_OFFSET
    end
    local dz = tonumber(slopeDz)
    if not isFinite(dz) then
        dz = 0
    end
    local extra = math.min(0.80, math.abs(dz) * 0.25)
    return base + extra
end

return M
