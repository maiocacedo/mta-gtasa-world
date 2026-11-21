-- luacheck: globals GtasaTrafficData
-- Shared constants, regional vehicle/skin pools, and pure MTA steering helpers (Lua 5.1.5)
GtasaTrafficData = GtasaTrafficData or {}
local M = GtasaTrafficData

M.SPAWN_MIN_RADIUS = 80
M.SPAWN_MAX_RADIUS = 160
M.DESPAWN_RADIUS = 190
M.MAX_TRAFFIC_PER_CLUSTER = 35
M.ANGRY_TIMEOUT_MS = 30000
M.ANGRY_MAX_DIST = 45
M.MIN_SPAWN_SEPARATION = 14
M.DEFAULT_WAYPOINT_COUNT = 4
M.CLUSTER_RADIUS = 200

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

-- Multi-ray obstacle avoidance and unstuck recovery decision.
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
    reverseSteer
)
    local bSteer = M.clamp(baseSteer or 0, -1.0, 1.0)
    local bSpeed = math.max(0, tonumber(baseTargetKmh) or 0)
    local spd = math.max(0, tonumber(speedKmh) or 0)
    local stuck = math.max(0, tonumber(stuckMs) or 0)

    if isReversing then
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

        if stuck >= 3000 and spd < 2.0 then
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

    -- Center ray blocked: actively steer around the obstacle if either side is clear
    if not leftHit and rightHit then
        return {
            steer = 0.85,
            targetKmh = math.min(bSpeed, 28.0),
            mode = "avoid",
            startReverse = false,
            reverseSteer = 0,
        }
    elseif leftHit and not rightHit then
        return {
            steer = -0.85,
            targetKmh = math.min(bSpeed, 28.0),
            mode = "avoid",
            startReverse = false,
            reverseSteer = 0,
        }
    elseif not leftHit and not rightHit then
        local side = (bSteer < -0.1) and -0.85 or 0.85
        return {
            steer = side,
            targetKmh = math.min(bSpeed, 28.0),
            mode = "avoid",
            startReverse = false,
            reverseSteer = 0,
        }
    end

    -- All three rays blocked: brake cleanly, and reverse out if stuck >= 2.2s
    if stuck >= 2200 and spd < 3.0 then
        local rSteer = (bSteer >= 0) and -0.85 or 0.85
        return {
            steer = rSteer,
            targetKmh = 0,
            mode = "reverse",
            startReverse = true,
            reverseSteer = rSteer,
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

return M
