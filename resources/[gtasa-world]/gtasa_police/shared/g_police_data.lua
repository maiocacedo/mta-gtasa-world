-- luacheck: globals GtasaPoliceData
-- Shared constants, crime definitions, escalation tables, and math helpers (Lua 5.1.5)
GtasaPoliceData = GtasaPoliceData or {}
local M = GtasaPoliceData

M.MIN_WANTED = 0
M.MAX_WANTED = 6

M.BUSTED_MAX_DIST = 3.5
M.BUSTED_MAX_SPEED_KMH = 5.0
M.BUSTED_DURATION_MS = 2500
M.BAIL_PER_STAR = 100

M.SPAWN_MIN_RADIUS = 80
M.SPAWN_MAX_RADIUS = 160
M.DESPAWN_RADIUS = 190
M.CLUSTER_RADIUS = 200
M.MIN_SPAWN_SEPARATION = 14
M.POLICE_PRIORITY = 10

M.DISMOUNT_DIST = 22.0
M.SHOOT_RANGE = 24.0
M.MELEE_RANGE = 2.6
M.LOS_REPORT_THROTTLE_MS = 500
M.LOS_EXPIRE_MS = 2000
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
        maxVehicles = 2,
        pedsPerVeh = 2,
        force = "regional",
        intercept = false,
        weapons = { 3, 22 },
        decayMs = 45000,
    },
    [2] = {
        maxVehicles = 3,
        pedsPerVeh = 2,
        force = "regional",
        intercept = false,
        weapons = { 22, 25 },
        decayMs = 75000,
    },
    [3] = {
        maxVehicles = 4,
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
        maxVehicles = 8,
        pedsPerVeh = 2,
        force = "fbi",
        intercept = true,
        vehicleModels = { 490 },
        pedSkin = 286,
        weapons = { 31, 29 },
        decayMs = 150000,
    },
    [6] = {
        maxVehicles = 12,
        pedsPerVeh = 2,
        force = "army",
        intercept = true,
        vehicleModels = { 470, 433 },
        rhinoModel = 432,
        pedSkin = 287,
        weapons = { 31 },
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

-- Skips initial waypoints that are within reachDist or behind the vehicle's forward heading vector.
-- MTA heading: 0 deg = North (0, +1), 90 deg = West (-1, 0), 180 deg = South (0, -1), 270 deg = East (+1, 0)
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

return M
