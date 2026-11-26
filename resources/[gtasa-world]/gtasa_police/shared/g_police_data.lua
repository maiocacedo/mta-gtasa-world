-- luacheck: globals GtasaPoliceData
-- Shared constants, crime definitions, escalation tables, and math helpers (Lua 5.1.5)
GtasaPoliceData = GtasaPoliceData or {}
local M = GtasaPoliceData

M.MIN_WANTED = 0
M.MAX_WANTED = 6

M.SPAWN_MIN_RADIUS = 90
M.SPAWN_MAX_RADIUS = 170
M.DESPAWN_RADIUS = 300
M.COOLDOWN_DESPAWN_RADIUS = 420
M.SEARCH_SPAWN_MIN_PLAYER_DIST = 110
M.SEARCH_SPAWN_MAX_PLAYER_DIST = 250
M.COOLDOWN_SCOUT_MAX_UNITS = 1
M.COOLDOWN_SCOUT_MIN_DIST = 160
M.COOLDOWN_SCOUT_MAX_DIST = 230
M.COOLDOWN_SCOUT_MIN_PLAYER_DIST = 140
M.COOLDOWN_SCOUT_MAX_PLAYER_DIST = 250
M.COOLDOWN_SCOUT_ANCHOR_DIST = 195
M.COOLDOWN_SCOUT_CHECK_RADIUS = 260
M.COOLDOWN_SCOUT_MIN_DOT = 0.35
M.SPAWN_FRONTAL_CONE_DIST = 140.0
M.CLUSTER_RADIUS = 200
M.MIN_SPAWN_SEPARATION = 14
M.POLICE_PRIORITY = 10

-- Slope-aware spawn clearance & client terrain-embed ground recovery
M.SPAWN_Z_OFFSET = 1.25
M.SPAWN_MAX_PITCH_DEG = 22.0
M.GROUND_SINK_CHECK_INTERVAL_MS = 450
M.GROUND_SINK_LIFT_COOLDOWN_MS = 600
M.GROUND_SINK_MIN_DEPTH = 0.30
M.GROUND_SINK_MAX_DEPTH = 2.80
M.GROUND_SINK_MIN_NORMAL_Z = 0.55
M.GROUND_SINK_PROBE_UP = 2.20
M.GROUND_SINK_PROBE_DOWN = 2.50
M.GROUND_SINK_CLEARANCE = 0.15
M.DEFAULT_VEH_BASE_DIST = 0.95

-- Wave 2: GTA IV 3-phase pursuit, Search Zone, LKP extrapolation & perception constants
M.SEARCH_ZONE_RADIUS = {
    [1] = 220,
    [2] = 260,
    [3] = 320,
    [4] = 380,
    [5] = 420,
    [6] = 450,
}
M.SEARCH_TIMEOUT_MS = {
    [1] = 25000,
    [2] = 30000,
    [3] = 35000,
    [4] = 40000,
    [5] = 45000,
    [6] = 45000,
}
M.COOLDOWN_MS = {
    [1] = 20000,
    [2] = 30000,
    [3] = 40000,
    [4] = 50000,
    [5] = 60000,
    [6] = 70000,
}
M.ACTIVE_TO_SEARCH_MS = 3000
M.ARRIVAL_GRACE_MS = 10000
M.LKP_EXTRAPOLATION_SEC = 2.5
M.LKP_EXTRAPOLATION_MAX_DIST = 45.0
M.SEARCH_NODE_REACH_DIST = 18.0
M.SEARCH_NODE_MIN_UNIT_SPACING = 40.0
M.MTA_VEL_TO_MPS = 50.0
M.RADAR_BLIP_RANGE = 250.0

M.VISION_CONE_HALF_ANGLE_DEG = 60.0
M.VISION_RANGE_NORMAL = 75.0
M.VISION_RANGE_STEALTH = 40.0
M.AUDIO_RANGE_QUIET = 16.0
M.AUDIO_RANGE_LOUD = 35.0
M.AWARENESS_GRACE_DIST = 25.0
M.AWARENESS_GRACE_MS = 500

-- Wave 3: Tactical squad roles, Vehicle Swap Stealth & hidden cooldown boost
M.INTERCEPTOR_LEAD_SEC = 5.0
M.INTERCEPTOR_MAX_LEAD_DIST = 140.0
M.INTERCEPTOR_MIN_TARGET_KMH = 15.0
M.INTERCEPTOR_DIRECT_FALLBACK_DIST = 35.0
M.VEHICLE_SWAP_RECOGNITION_DIST = 25.0
M.HIDDEN_COOLDOWN_MAX_KMH = 10.0
M.HIDDEN_COOLDOWN_DELAY_MS = 4000
M.HIDDEN_COOLDOWN_RATE = 1.75

M.EXPLOSION_REPORT_MAX_DIST = 120.0
M.PUBLIC_EXPLOSION_THROTTLE_MS = 1000
M.EXPLOSION_VEHICLE_RECENT_SHOT_MS = 3000
M.VEHICLE_EXPLOSION_TYPES = {
    [4] = true,
    [5] = true,
    [6] = true,
    [7] = true,
}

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
M.OBSTACLE_RAY_START_DIST = 2.1
M.OBSTACLE_RAY_CENTER_DIST = 11.5
M.OBSTACLE_RAY_SIDE_DIST = 9.5
M.OBSTACLE_FEELER_DEG = 25.0
M.POLICE_STUCK_MS = 1400
M.POLICE_REVERSE_DURATION_MS = 1350

-- Timing & distances
M.LOS_REPORT_THROTTLE_MS = 500
M.LOS_EXPIRE_MS = 2000
M.POLICE_DETECTION_RADIUS = 75.0
M.PUBLIC_SHOT_WITNESS_RADIUS = 65.0
M.PUBLIC_SHOT_THROTTLE_MS = 1000
M.INTERCEPT_REFRESH_MS = 2000
M.INTERCEPT_MAX_STEPS = 200
M.SERVER_TICK_MS = 500

-- Wave 1: Context Steering, Pure Pursuit, K-Turn Unstuck FSM, Driveable LOS & On-Foot Safety
-- Sign convention (consistent with computeSteerForTarget and angleDiffDeg):
--   +deg / steer > 0 => LEFT  ("vehicle_left",  CCW in MTA rotZ)
--   -deg / steer < 0 => RIGHT ("vehicle_right", CW  in MTA rotZ)
M.CONTEXT_RAY_ANGLES_FULL = { -78, -42, -18, 0, 18, 42, 78 }
M.CONTEXT_RAY_ANGLES_LOD = { -42, 0, 42 }
M.CONTEXT_RAY_MIN_LEN = 8.0
M.CONTEXT_RAY_MAX_LEN = 28.0
M.CONTEXT_RAY_SPEED_FACTOR = 0.20
M.CONTEXT_DANGER_BLEED = 0.22
M.CONTEXT_DANGER_BLOCK_THRESHOLD = 0.82
M.CONTEXT_STEER_SLEW_NORMAL = 0.38
M.CONTEXT_STEER_SLEW_URGENT = 0.72
M.CONTEXT_FRONTAL_BLOCK_THRESHOLD = 0.85
M.CONTEXT_LOD_DIST = 100.0
M.CONTEXT_LOD_EXPAND_DIST = 90.0
M.CONTEXT_LOD_CLEAR_TICKS = 3

M.PURE_PURSUIT_MIN_LD = 8.0
M.PURE_PURSUIT_MAX_LD = 26.0
M.PURE_PURSUIT_SPEED_FACTOR = 0.22
M.CORNER_BRAKE_FULL_DIST = 16.0
M.CORNER_BRAKE_START_DIST = 48.0
M.CORNER_BRAKE_DECEL_MPS2 = 9.0
M.CORNER_NO_CUT_TURN_DEG = 40.0
M.CORNER_NO_CUT_RELEASE_DIST = 9.5
M.PURSUIT_COAST_MARGIN_KMH = 8.0
M.PURSUIT_BOOST_MIN_KMH = 35.0
M.PURSUIT_BOOST_MIN_DIST = 18.0
M.PURSUIT_BOOST_MAX_ANGLE_DEG = 18.0
M.PURSUIT_BOOST_STEP_KMH = 2.2
M.PURSUIT_BOOST_MAX_KMH = 205.0
M.PURSUIT_BOOST_LEAD_KMH = 22.0

M.UNSTUCK_PROGRESS_WINDOW_MS = 750
M.UNSTUCK_MIN_DISPLACEMENT = 1.5
M.UNSTUCK_RECOVER_DISPLACEMENT = 2.0
M.UNSTUCK_CONFIRM_MS = 500
M.UNSTUCK_REVERSE_DIST = 5.0
M.UNSTUCK_FRONT_CLEAR_DIST = 8.0
M.UNSTUCK_FRONT_CLEAR_MIN_REV_DIST = 2.6
M.UNSTUCK_FRONT_CLEAR_MIN_REV_MS = 600
M.UNSTUCK_REAR_STOP_DIST = 2.5
M.UNSTUCK_REAR_RAY_LEN = 6.0
M.UNSTUCK_REVERSE_TIMEOUT_MS = 1800
M.UNSTUCK_REVERSE_STALL_MS = 700
M.UNSTUCK_REVERSE_STALL_MIN_DIST = 0.55
M.UNSTUCK_STUCK_MAX_SPEED_KMH = 6.0
M.UNSTUCK_REVERSE_STALL_MAX_SPEED_KMH = 2.0
M.UNSTUCK_PIVOT_DIST = 4.5
M.UNSTUCK_PIVOT_ALIGN_DEG = 25.0
M.UNSTUCK_PIVOT_TIMEOUT_MS = 1200
M.UNSTUCK_PIVOT_KMH = 32.0
M.UNSTUCK_REPLAN_ATTEMPTS = 2
M.UNSTUCK_REPLAN_WINDOW_MS = 12000

M.DRIVEABLE_LOS_MAX_DZ = 4.5
M.DRIVEABLE_LOS_MAX_DIST = 95.0
M.DRIVEABLE_LOS_LATERAL_OFFSET = 1.25
M.DRIVEABLE_LOS_Z_OFFSET = 0.45
M.DRIVEABLE_LOS_GROUND_NORMAL_Z = 0.75

M.ON_FOOT_BRAKE_START_DIST = 35.0
M.ON_FOOT_STOP_MIN_DIST = 14.0
M.ON_FOOT_STOP_MAX_DIST = 22.0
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
        maxVehicles = 2,
        pedsPerVeh = 2,
        force = "regional",
        intercept = false,
        weapons = { 3, 22 },
        decayMs = 20000,
    },
    [2] = {
        maxVehicles = 3,
        pedsPerVeh = 2,
        force = "regional",
        intercept = false,
        weapons = { 22, 25 },
        decayMs = 30000,
    },
    [3] = {
        maxVehicles = 4,
        pedsPerVeh = 2,
        force = "regional",
        intercept = true,
        weapons = { 25, 29 },
        decayMs = 40000,
    },
    [4] = {
        maxVehicles = 5,
        pedsPerVeh = 2,
        force = "swat",
        intercept = true,
        vehicleModels = { 427 },
        includeRegional = true,
        pedSkin = 285,
        weapons = { 29, 31 },
        decayMs = 50000,
    },
    [5] = {
        maxVehicles = 6,
        pedsPerVeh = 2,
        force = "fbi",
        intercept = true,
        vehicleModels = { 490 },
        pedSkin = 286,
        weapons = { 31, 29 },
        decayMs = 60000,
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
        decayMs = 70000,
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

function M.computeRoadSlopePitch(x1, y1, z1, x2, y2, z2, maxPitchDeg)
    if not (isFinite(x1) and isFinite(y1) and isFinite(z1)
        and isFinite(x2) and isFinite(y2) and isFinite(z2))
    then
        return 0, 0
    end
    local dx = x2 - x1
    local dy = y2 - y1
    local d2 = math.sqrt((dx * dx) + (dy * dy))
    if not isFinite(d2) or d2 < 2.0 then
        return 0, 0
    end
    local dz = z2 - z1
    local maxP = isFinite(maxPitchDeg) and math.abs(maxPitchDeg) or M.SPAWN_MAX_PITCH_DEG
    local pitch = M.clamp(math.deg(math.atan2(dz, d2)), -maxP, maxP)
    return pitch, dz
end

function M.computeSpawnZOffset(baseOffset, slopeDz)
    local base = isFinite(baseOffset) and baseOffset or M.SPAWN_Z_OFFSET
    local dz = isFinite(slopeDz) and slopeDz or 0
    local extra = math.min(0.80, math.abs(dz) * 0.25)
    return base + extra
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

function M.computeInitialWaypointIndex(waypoints, curX, curY, _curRotZ, reachDist)
    if type(waypoints) ~= "table" or #waypoints == 0 then
        return 1
    end
    local vx = tonumber(curX) or 0
    local vy = tonumber(curY) or 0
    local reach = tonumber(reachDist) or 14.0
    if not isFinite(vx) or not isFinite(vy) then
        return 1
    end
    if not isFinite(reach) then
        reach = 14.0
    end

    local count = #waypoints
    local idx = 1
    while idx <= count do
        local wp = waypoints[idx]
        if type(wp) ~= "table" or type(wp.x) ~= "number" or type(wp.y) ~= "number" then
            idx = idx + 1
        else
            local dist = M.dist2D(vx, vy, wp.x, wp.y)
            if dist < reach then
                idx = idx + 1
            elseif idx < count then
                local wpNext = nil
                for j = idx + 1, count do
                    local cand = waypoints[j]
                    if type(cand) == "table" and type(cand.x) == "number" and type(cand.y) == "number" then
                        wpNext = cand
                        break
                    end
                end
                if wpNext ~= nil then
                    local segX = wpNext.x - wp.x
                    local segY = wpNext.y - wp.y
                    local segProgress = ((vx - wp.x) * segX) + ((vy - wp.y) * segY)
                    if segProgress > 0.0 then
                        idx = idx + 1
                    else
                        break
                    end
                else
                    break
                end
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

    if d <= 14.0 and speedTKmh >= 15.0 and dotFwd > 0.30 then
        local relRight = ((xC - xT) * rightTX) + ((yC - yT) * rightTY)
        local side = (relRight >= 0) and 1.0 or -1.0
        local dtLead = M.clamp(d / math.max(speedCKmh / 3.6, 18.0), 0.05, 0.30)
        local predX = xT + (velTX * 50.0) * dtLead
        local predY = yT + (velTY * 50.0) * dtLead
        local pitX = predX + (fwdTX * -0.9) + (rightTX * (side * 0.25))
        local pitY = predY + (fwdTY * -0.9) + (rightTY * (side * 0.25))
        return pitX, pitY, "pit"
    end

    if d <= 22.0 and speedTKmh >= 8.0 then
        local dtLead = M.clamp(d / math.max(speedCKmh / 3.6, 20.0), 0.05, 0.45)
        local aimX = xT + (velTX * 50.0) * dtLead
        local aimY = yT + (velTY * 50.0) * dtLead
        return aimX, aimY, "ram"
    end

    if d > 22.0 and d <= 65.0 then
        local dtLead = M.clamp(d / math.max(speedCKmh / 3.6, 18.0), 0.15, 1.05)
        local aimX = xT + (velTX * 50.0) * dtLead
        local aimY = yT + (velTY * 50.0) * dtLead
        return aimX, aimY, "lead"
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

-- Deprecated legacy obstacle avoidance helper (retained for backwards-compatible unit tests;
-- production uses computeContextSteering + stepUnstuckFsm)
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

function M.isOnFootRammingAllowed(vehModel)
    return tonumber(vehModel) == 432
end

function M.computeContextRayLength(speedKmh)
    local spd = tonumber(speedKmh) or 0.0
    if not isFinite(spd) or spd < 0.0 then
        spd = 0.0
    end
    return M.clamp(
        M.CONTEXT_RAY_MIN_LEN + (M.CONTEXT_RAY_SPEED_FACTOR * spd),
        M.CONTEXT_RAY_MIN_LEN,
        M.CONTEXT_RAY_MAX_LEN
    )
end

function M.computeContextRayLengthForAngle(angDeg, baseRayLen)
    local absAng = math.abs(tonumber(angDeg) or 0.0)
    if not isFinite(absAng) then
        absAng = 0.0
    end
    local rawBase = tonumber(baseRayLen)
    if not isFinite(rawBase) then
        rawBase = 12.0
    end
    local base = math.max(M.CONTEXT_RAY_MIN_LEN or 8.0, rawBase)
    if absAng <= 5.0 then
        return base
    elseif absAng <= 25.0 then
        return base * 0.85
    elseif absAng <= 55.0 then
        return math.max(6.0, base * 0.55)
    end
    return math.max(4.5, base * 0.32)
end

function M.smoothSteer(prevSteer, targetSteer, frontalDanger)
    local tgt = M.clamp(targetSteer, -1.0, 1.0)
    if math.abs(tgt) < 1e-6 then
        tgt = 0.0
    end
    if prevSteer == nil or type(prevSteer) ~= "number" or not isFinite(prevSteer) then
        return tgt
    end
    local prev = M.clamp(prevSteer, -1.0, 1.0)
    local fd = tonumber(frontalDanger) or 0.0
    if not isFinite(fd) then
        fd = 0.0
    end
    local normalSlew = M.CONTEXT_STEER_SLEW_NORMAL or 0.38
    local urgentSlew = M.CONTEXT_STEER_SLEW_URGENT or 0.72
    local isSignFlip = (prev * tgt) < 0.0
    if isSignFlip and fd > 0.35 then
        return tgt
    end
    local maxDelta
    if isSignFlip and fd > 0.20 then
        maxDelta = math.max(math.abs(prev) + normalSlew, urgentSlew)
    elseif fd > 0.35 then
        maxDelta = urgentSlew
    else
        maxDelta = normalSlew
    end
    local stepped = M.clamp(M.clamp(tgt, prev - maxDelta, prev + maxDelta), -1.0, 1.0)
    if math.abs(stepped) < 1e-6 then
        return 0.0
    end
    return stepped
end

function M.computeRayDanger(hitDist, startDist, rayLen)
    if hitDist == nil then
        return 0.0
    end
    local hd = tonumber(hitDist)
    if not hd or not isFinite(hd) then
        return 0.0
    end
    local sd = tonumber(startDist) or 0.0
    if not isFinite(sd) then
        sd = 0.0
    end
    local rl = tonumber(rayLen) or M.CONTEXT_RAY_MIN_LEN
    if not isFinite(rl) then
        rl = M.CONTEXT_RAY_MIN_LEN
    end
    local span = math.max(0.1, rl - sd)
    return M.clamp(1.0 - ((hd - sd) / span), 0.0, 1.0)
end

-- Context Steering over a signed ray fan (+deg = LEFT / vehicle_left, -deg = RIGHT / vehicle_right).
function M.computeContextSteering(anglesDeg, rawDangers, goalRelDeg, baseTargetKmh)
    local angles = (type(anglesDeg) == "table" and #anglesDeg > 0) and anglesDeg or M.CONTEXT_RAY_ANGLES_FULL
    local n = #angles
    local goalRel = M.normalizeAngle180(goalRelDeg or 0.0)
    local baseKmh = tonumber(baseTargetKmh) or 105.0
    if not isFinite(baseKmh) or baseKmh < 0.0 then
        baseKmh = 0.0
    end

    local raw = {}
    local danger = {}
    for i = 1, n do
        local d = M.clamp((type(rawDangers) == "table" and rawDangers[i]) or 0.0, 0.0, 1.0)
        raw[i] = d
        danger[i] = d
    end

    local bleedFactor = M.CONTEXT_DANGER_BLEED or 0.22
    for i = 1, n do
        local bleed = raw[i] * bleedFactor
        if bleed > 0.0 then
            if i > 1 then
                danger[i - 1] = M.clamp(danger[i - 1] + bleed, 0.0, 1.0)
            end
            if i < n then
                danger[i + 1] = M.clamp(danger[i + 1] + bleed, 0.0, 1.0)
            end
        end
    end

    local blockThresh = M.CONTEXT_DANGER_BLOCK_THRESHOLD or 0.82
    local frontalBlockThresh = M.CONTEXT_FRONTAL_BLOCK_THRESHOLD or 0.85
    local scores = {}
    local blocked = {}
    local unblockedCount = 0
    local frontalCount = 0
    local frontalBlockedCount = 0
    local maxFrontalDanger = 0.0
    local leftClearSum, leftCount = 0.0, 0
    local rightClearSum, rightCount = 0.0, 0
    local centerIdx = 1
    local minAbsAng = math.huge

    for i = 1, n do
        local ang = tonumber(angles[i]) or 0.0
        local absAng = math.abs(ang)
        if absAng < minAbsAng then
            minAbsAng = absAng
            centerIdx = i
        end
        if absAng <= 45.0 then
            frontalCount = frontalCount + 1
            if raw[i] > frontalBlockThresh then
                frontalBlockedCount = frontalBlockedCount + 1
            end
            if danger[i] > maxFrontalDanger then
                maxFrontalDanger = danger[i]
            end
        end

        local clear = 1.0 - danger[i]
        if ang > 0.0 then
            leftClearSum = leftClearSum + clear
            leftCount = leftCount + 1
        elseif ang < 0.0 then
            rightClearSum = rightClearSum + clear
            rightCount = rightCount + 1
        end

        local deltaRad = math.rad(M.normalizeAngle180(ang - goalRel))
        local interest = math.max(0.0, math.cos(deltaRad))
        if danger[i] > blockThresh then
            blocked[i] = true
            scores[i] = 0.0
        else
            blocked[i] = false
            unblockedCount = unblockedCount + 1
            scores[i] = interest * clear
        end
    end

    local leftClearScore = (leftCount > 0) and (leftClearSum / leftCount) or 0.0
    local rightClearScore = (rightCount > 0) and (rightClearSum / rightCount) or 0.0
    local frontDanger = danger[centerIdx] or 0.0
    local frontClearRatio = M.clamp(1.0 - frontDanger, 0.0, 1.0)
    local allBlocked = (unblockedCount == 0)
    local allFrontalBlocked = (frontalCount > 0) and (frontalBlockedCount == frontalCount)

    if allBlocked then
        return {
            steer = 0.0,
            targetKmh = 0.0,
            allBlocked = true,
            allFrontalBlocked = allFrontalBlocked,
            bestAngleDeg = 0.0,
            leftClearScore = leftClearScore,
            rightClearScore = rightClearScore,
            frontClearRatio = frontClearRatio,
            maxFrontalDanger = maxFrontalDanger,
            dangers = danger,
        }
    end

    local bestIdx = nil
    local maxScore = -1.0
    for i = 1, n do
        if not blocked[i] then
            local sc = scores[i]
            local better = false
            if bestIdx == nil or sc > (maxScore + 1e-9) then
                better = true
            elseif math.abs(sc - maxScore) <= 1e-9 then
                local curDist = math.abs(M.normalizeAngle180((tonumber(angles[i]) or 0.0) - goalRel))
                local bestDist = math.abs(M.normalizeAngle180((tonumber(angles[bestIdx]) or 0.0) - goalRel))
                if curDist < (bestDist - 1e-9) then
                    better = true
                elseif math.abs(curDist - bestDist) <= 1e-9 then
                    local curAbs = math.abs(tonumber(angles[i]) or 0.0)
                    local bestAbs = math.abs(tonumber(angles[bestIdx]) or 0.0)
                    if curAbs < (bestAbs - 1e-9) then
                        better = true
                    end
                end
            end
            if better then
                bestIdx = i
                maxScore = sc
            end
        end
    end

    local bestAngleDeg = tonumber(angles[bestIdx]) or 0.0
    local chosenAngleDeg = bestAngleDeg

    if maxScore <= 1e-9 then
        -- Goal is strictly behind (~180 deg) so cos <= 0 across the fan; steer toward best unblocked edge
        local fallbackIdx = bestIdx
        local bestFallbackMetric = math.huge
        for i = 1, n do
            if not blocked[i] then
                local ang = tonumber(angles[i]) or 0.0
                local metric = math.abs(M.normalizeAngle180(ang - goalRel)) + (danger[i] * 30.0)
                if metric < bestFallbackMetric then
                    bestFallbackMetric = metric
                    fallbackIdx = i
                end
            end
        end
        bestIdx = fallbackIdx
        bestAngleDeg = tonumber(angles[bestIdx]) or 0.0
        chosenAngleDeg = bestAngleDeg
    else
        local useQuadratic = false
        if bestIdx > 1 and bestIdx < n and not blocked[bestIdx - 1] and not blocked[bestIdx + 1] then
            local x1 = tonumber(angles[bestIdx - 1]) or 0.0
            local x2 = bestAngleDeg
            local x3 = tonumber(angles[bestIdx + 1]) or 0.0
            local y1 = scores[bestIdx - 1]
            local y2 = scores[bestIdx]
            local y3 = scores[bestIdx + 1]
            if y2 >= y1 and y2 >= y3 then
                local d1 = x2 - x1
                local d3 = x2 - x3
                local dy3 = y2 - y3
                local dy1 = y2 - y1
                local num = (d1 * d1 * dy3) - (d3 * d3 * dy1)
                local den = (d1 * dy3) - (d3 * dy1)
                if math.abs(den) > 1e-6 then
                    local lo = math.min(x1, x3)
                    local hi = math.max(x1, x3)
                    chosenAngleDeg = M.clamp(x2 - (0.5 * (num / den)), lo, hi)
                    useQuadratic = true
                end
            end
        end
        if not useQuadratic then
            local wSum = scores[bestIdx]
            local angSum = bestAngleDeg * scores[bestIdx]
            if bestIdx > 1 and not blocked[bestIdx - 1] and scores[bestIdx - 1] > 0.0 then
                wSum = wSum + scores[bestIdx - 1]
                angSum = angSum + ((tonumber(angles[bestIdx - 1]) or 0.0) * scores[bestIdx - 1])
            end
            if bestIdx < n and not blocked[bestIdx + 1] and scores[bestIdx + 1] > 0.0 then
                wSum = wSum + scores[bestIdx + 1]
                angSum = angSum + ((tonumber(angles[bestIdx + 1]) or 0.0) * scores[bestIdx + 1])
            end
            if wSum > 0.0 then
                chosenAngleDeg = angSum / wSum
            end
        end
    end

    local steer = M.clamp(chosenAngleDeg / 28.0, -1.0, 1.0)
    if math.abs(steer) < 1e-6 then
        steer = 0.0
    end

    local speedScale
    if frontDanger <= 0.25 then
        speedScale = 1.0
    else
        speedScale = M.clamp(1.0 - (0.60 * ((frontDanger - 0.25) / 0.75)), 0.30, 1.0)
    end
    local targetKmh = baseKmh * speedScale

    return {
        steer = steer,
        targetKmh = targetKmh,
        allBlocked = false,
        allFrontalBlocked = allFrontalBlocked,
        bestAngleDeg = bestAngleDeg,
        leftClearScore = leftClearScore,
        rightClearScore = rightClearScore,
        frontClearRatio = frontClearRatio,
        maxFrontalDanger = maxFrontalDanger,
        dangers = danger,
    }
end

function M.computeCornerSpeedCap(turnDeg)
    local deg = math.abs(tonumber(turnDeg) or 0.0)
    if not isFinite(deg) then
        deg = 0.0
    end
    if deg <= 15.0 then
        return 185.0
    elseif deg <= 45.0 then
        return 185.0 - (((deg - 15.0) / 30.0) * 70.0)
    elseif deg <= 90.0 then
        return 115.0 - (((deg - 45.0) / 45.0) * 61.0)
    end
    return M.clamp(54.0 - (((deg - 90.0) / 90.0) * 20.0), 34.0, 54.0)
end

local function segmentTurnAngleDeg(ax, ay, bx, by, cx, cy)
    local v1x, v1y = bx - ax, by - ay
    local v2x, v2y = cx - bx, cy - by
    local len1 = math.sqrt((v1x * v1x) + (v1y * v1y))
    local len2 = math.sqrt((v2x * v2x) + (v2y * v2y))
    if len1 < 1e-4 or len2 < 1e-4 then
        return 0.0
    end
    local dot = M.clamp(((v1x * v2x) + (v1y * v2y)) / (len1 * len2), -1.0, 1.0)
    return math.deg(math.acos(dot))
end

function M.computePurePursuitLookahead(vehX, vehY, vehRotZ, speedKmh, waypoints, startIdx)
    local vx = tonumber(vehX) or 0.0
    local vy = tonumber(vehY) or 0.0
    local rotZ = tonumber(vehRotZ) or 0.0
    local spd = tonumber(speedKmh) or 0.0
    if not isFinite(spd) or spd < 0.0 then
        spd = 0.0
    end
    local ld = M.clamp(
        M.PURE_PURSUIT_MIN_LD + (M.PURE_PURSUIT_SPEED_FACTOR * spd),
        M.PURE_PURSUIT_MIN_LD,
        M.PURE_PURSUIT_MAX_LD
    )

    if type(waypoints) ~= "table" or #waypoints == 0 then
        return vx, vy, 1, 185.0, 0.0
    end

    local count = #waypoints
    local idx = math.floor(tonumber(startIdx) or 1)
    if idx < 1 then
        idx = 1
    elseif idx > count then
        idx = count
    end

    local nextIdx = idx
    while nextIdx < count do
        local wp = waypoints[nextIdx]
        if type(wp) == "table" and type(wp.x) == "number" and type(wp.y) == "number" then
            if M.dist2D(vx, vy, wp.x, wp.y) < M.PURE_PURSUIT_MIN_LD then
                nextIdx = nextIdx + 1
            else
                break
            end
        else
            nextIdx = nextIdx + 1
        end
    end

    local prevX, prevY = vx, vy
    local accum = 0.0
    local goalX, goalY = vx, vy
    local found = false
    local noCutTurn = M.CORNER_NO_CUT_TURN_DEG or 40.0
    local noCutRelease = M.CORNER_NO_CUT_RELEASE_DIST or 9.5

    for i = idx, count do
        local wp = waypoints[i]
        if type(wp) == "table" and type(wp.x) == "number" and type(wp.y) == "number" then
            local segLen = M.dist2D(prevX, prevY, wp.x, wp.y)
            if (accum + segLen) >= ld and segLen > 1e-6 then
                local t = M.clamp((ld - accum) / segLen, 0.0, 1.0)
                goalX = prevX + ((wp.x - prevX) * t)
                goalY = prevY + ((wp.y - prevY) * t)
                found = true
                break
            end
            if i < count then
                local wpNext = nil
                for j = i + 1, count do
                    local cand = waypoints[j]
                    if type(cand) == "table" and type(cand.x) == "number" and type(cand.y) == "number" then
                        wpNext = cand
                        break
                    end
                end
                if wpNext ~= nil then
                    local turn = segmentTurnAngleDeg(prevX, prevY, wp.x, wp.y, wpNext.x, wpNext.y)
                    if turn >= noCutTurn and M.dist2D(vx, vy, wp.x, wp.y) > noCutRelease then
                        goalX, goalY = wp.x, wp.y
                        found = true
                        break
                    end
                end
            end
            accum = accum + segLen
            prevX, prevY = wp.x, wp.y
            goalX, goalY = wp.x, wp.y
        end
    end
    if not found then
        goalX, goalY = prevX, prevY
    end

    local rad = math.rad(rotZ)
    local rightX = math.cos(rad)
    local rightY = math.sin(rad)
    local xLocal = ((goalX - vx) * rightX) + ((goalY - vy) * rightY)
    -- Sign convention: + = LEFT (xLocal < 0), - = RIGHT (xLocal > 0)
    local curvature = -(2.0 * xLocal) / (ld * ld)
    if math.abs(curvature) < 1e-9 then
        curvature = 0.0
    end

    -- Collect upcoming polyline vertices from vehicle through the next 5 waypoints (up to 4 turns)
    local pts = { { x = vx, y = vy } }
    for i = idx, math.min(count, idx + 4) do
        local wp = waypoints[i]
        if type(wp) == "table" and type(wp.x) == "number" and type(wp.y) == "number" then
            local last = pts[#pts]
            if M.dist2D(last.x, last.y, wp.x, wp.y) > 1e-3 then
                pts[#pts + 1] = { x = wp.x, y = wp.y }
            end
        end
    end

    local minBrakeStartDist = M.CORNER_BRAKE_START_DIST or 48.0
    local brakeFullDist = M.CORNER_BRAKE_FULL_DIST or 16.0
    local brakeDecel = M.CORNER_BRAKE_DECEL_MPS2 or 9.0
    local vMps = spd / 3.6
    local cornerSpeedCapKmh = 185.0
    local distToTurn = 0.0
    for i = 1, #pts - 2 do
        distToTurn = distToTurn + M.dist2D(pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y)
        local turn = segmentTurnAngleDeg(
            pts[i].x, pts[i].y,
            pts[i + 1].x, pts[i + 1].y,
            pts[i + 2].x, pts[i + 2].y
        )
        local rawCap = M.computeCornerSpeedCap(turn)
        local capMps = rawCap / 3.6
        local dynamicSpan = 0.0
        if vMps > capMps then
            dynamicSpan = ((vMps * vMps) - (capMps * capMps)) / (2.0 * brakeDecel)
        end
        local brakeStartDist = math.max(minBrakeStartDist, brakeFullDist + dynamicSpan)
        local effCap
        if distToTurn >= brakeStartDist then
            effCap = 185.0
        elseif distToTurn <= brakeFullDist then
            effCap = rawCap
        else
            local blend = (distToTurn - brakeFullDist) / math.max(0.1, brakeStartDist - brakeFullDist)
            effCap = rawCap + ((185.0 - rawCap) * blend)
        end
        if effCap < cornerSpeedCapKmh then
            cornerSpeedCapKmh = effCap
        end
    end

    return goalX, goalY, nextIdx, cornerSpeedCapKmh, curvature
end

function M.computePursuitBoostVelocity(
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
    fsmMode
)
    local vx = tonumber(velX) or 0.0
    local vy = tonumber(velY) or 0.0
    local vz = tonumber(velZ) or 0.0
    local spd = tonumber(speedKmh) or 0.0
    local tgtKmh = tonumber(targetKmh) or 0.0
    local dist = tonumber(distToTarget) or 0.0
    local ang = tonumber(absDiff) or 180.0

    if not (isFinite(vx) and isFinite(vy) and isFinite(vz)
        and isFinite(spd) and isFinite(tgtKmh) and isFinite(dist) and isFinite(ang))
    then
        return vx, vy, false
    end

    if driveMode ~= "drive"
        or (fsmMode ~= nil and fsmMode ~= "drive")
        or targetInVeh ~= true
        or isRhino == true
        or protectOnFootTarget == true
        or anyObstacle == true
        or not (isFinite(upZ) and upZ >= 0.85)
        or math.abs(vz) >= 0.08
        or spd < (M.PURSUIT_BOOST_MIN_KMH or 35.0)
        or dist <= (M.PURSUIT_BOOST_MIN_DIST or 18.0)
        or ang > (M.PURSUIT_BOOST_MAX_ANGLE_DEG or 18.0)
    then
        return vx, vy, false
    end

    local boostCapKmh = M.clamp(
        math.max(155.0, (tonumber(targetSpeedKmh) or 0.0) + (M.PURSUIT_BOOST_LEAD_KMH or 22.0)),
        155.0,
        M.PURSUIT_BOOST_MAX_KMH or 205.0
    )
    local effectiveCap = math.min(tgtKmh, boostCapKmh)
    if spd >= (effectiveCap - 0.5) then
        return vx, vy, false
    end

    local hSpd = math.sqrt((vx * vx) + (vy * vy))
    if hSpd < 1e-4 then
        return vx, vy, false
    end

    if fwdX ~= nil or fwdY ~= nil then
        if not (isFinite(fwdX) and isFinite(fwdY)) then
            return vx, vy, false
        end
        local fLen = math.sqrt((fwdX * fwdX) + (fwdY * fwdY))
        if fLen < 1e-4 then
            return vx, vy, false
        end
        local alignDot = ((vx * (fwdX / fLen)) + (vy * (fwdY / fLen))) / hSpd
        if alignDot < 0.95 then
            return vx, vy, false
        end
    end

    local nextSpeedKmh = math.min(effectiveCap, spd + (M.PURSUIT_BOOST_STEP_KMH or 2.2))
    local scale = nextSpeedKmh / spd
    return vx * scale, vy * scale, true
end

local function pruneAttemptTimestamps(list, nowMs, windowMs)
    local out = {}
    if type(list) ~= "table" then
        return out
    end
    for i = 1, #list do
        local ts = tonumber(list[i])
        if ts and (nowMs - ts) <= windowMs then
            out[#out + 1] = ts
        end
    end
    return out
end

local function chooseReverseSteer(leftClearScore, rightClearScore, headingDeg, desiredHeadingDeg)
    local leftClear = tonumber(leftClearScore) or 0.0
    local rightClear = tonumber(rightClearScore) or 0.0
    -- Reversing with vehicle_left (+1.0) swings the vehicle nose RIGHT;
    -- reversing with vehicle_right (-1.0) swings the vehicle nose LEFT.
    if rightClear > (leftClear + 1e-6) then
        return 1.0
    elseif leftClear > (rightClear + 1e-6) then
        return -1.0
    end
    local diff = M.angleDiffDeg(headingDeg, desiredHeadingDeg)
    if diff < 0.0 then
        return 1.0
    end
    return -1.0
end

local function computeEscapeHeading(headingDeg, reverseSteer)
    local offset = (reverseSteer >= 0.0) and -55.0 or 55.0
    local esc = (headingDeg + offset) % 360.0
    if esc == 0.0 then
        return 0.0
    end
    return esc
end

function M.stepUnstuckFsm(fsmState, input)
    local inp = type(input) == "table" and input or {}
    local nowMs = tonumber(inp.nowMs) or 0
    local x = tonumber(inp.x) or 0.0
    local y = tonumber(inp.y) or 0.0
    local speedKmh = (type(inp.speedKmh) == "number" and isFinite(inp.speedKmh)) and math.abs(inp.speedKmh) or 0.0
    local wantsMove = inp.wantsMove == true
    local allFrontalBlocked = inp.allFrontalBlocked == true
    local frontClearDist = (type(inp.frontClearDist) == "number" and isFinite(inp.frontClearDist))
        and inp.frontClearDist or nil
    local rearClearDist = (type(inp.rearClearDist) == "number" and isFinite(inp.rearClearDist))
        and inp.rearClearDist or nil
    local leftClearScore = tonumber(inp.leftClearScore) or 0.0
    local rightClearScore = tonumber(inp.rightClearScore) or 0.0
    local headingDeg = tonumber(inp.headingDeg) or 0.0
    local desiredHeadingDeg = tonumber(inp.desiredHeadingDeg) or headingDeg

    local st
    if type(fsmState) == "table" and type(fsmState.state) == "string" then
        st = {
            state = fsmState.state,
            anchorX = tonumber(fsmState.anchorX) or x,
            anchorY = tonumber(fsmState.anchorY) or y,
            anchorMs = tonumber(fsmState.anchorMs) or nowMs,
            stateEnteredMs = tonumber(fsmState.stateEnteredMs) or nowMs,
            stuckCheckX = tonumber(fsmState.stuckCheckX) or x,
            stuckCheckY = tonumber(fsmState.stuckCheckY) or y,
            reverseStartX = tonumber(fsmState.reverseStartX) or x,
            reverseStartY = tonumber(fsmState.reverseStartY) or y,
            reverseSteer = tonumber(fsmState.reverseSteer) or 0.0,
            enteredByFrontalBlock = (fsmState.enteredByFrontalBlock == true),
            pivotStartX = tonumber(fsmState.pivotStartX) or x,
            pivotStartY = tonumber(fsmState.pivotStartY) or y,
            escapeHeadingDeg = fsmState.escapeHeadingDeg,
            attemptTimestamps = pruneAttemptTimestamps(
                fsmState.attemptTimestamps, nowMs, M.UNSTUCK_REPLAN_WINDOW_MS
            ),
        }
    else
        st = {
            state = "DRIVE",
            anchorX = x,
            anchorY = y,
            anchorMs = nowMs,
            stateEnteredMs = nowMs,
            stuckCheckX = x,
            stuckCheckY = y,
            reverseStartX = x,
            reverseStartY = y,
            reverseSteer = 0.0,
            enteredByFrontalBlock = false,
            pivotStartX = x,
            pivotStartY = y,
            escapeHeadingDeg = nil,
            attemptTimestamps = {},
        }
    end

    local function enterReverse(revSteer)
        st.state = "REVERSE_COMMIT"
        st.stateEnteredMs = nowMs
        st.reverseStartX = x
        st.reverseStartY = y
        st.reverseSteer = revSteer
        st.enteredByFrontalBlock = allFrontalBlocked
        st.escapeHeadingDeg = computeEscapeHeading(headingDeg, revSteer)
        st.attemptTimestamps[#st.attemptTimestamps + 1] = nowMs
        local attempts = #st.attemptTimestamps
        return st, {
            mode = "reverse",
            steer = revSteer,
            targetKmh = 0.0,
            castRearRay = true,
            requestReplan = (attempts >= M.UNSTUCK_REPLAN_ATTEMPTS),
            attempts = attempts,
        }
    end

    local function enterPivot()
        st.state = "PIVOT_EXIT"
        st.stateEnteredMs = nowMs
        st.enteredByFrontalBlock = false
        st.pivotStartX = x
        st.pivotStartY = y
        st.anchorX = x
        st.anchorY = y
        st.anchorMs = nowMs
        local esc = st.escapeHeadingDeg or computeEscapeHeading(headingDeg, st.reverseSteer)
        st.escapeHeadingDeg = esc
        local pivotSteer = M.clamp(M.angleDiffDeg(headingDeg, esc) / 28.0, -1.0, 1.0)
        return st, {
            mode = "pivot",
            steer = pivotSteer,
            targetKmh = M.UNSTUCK_PIVOT_KMH,
            castRearRay = false,
            requestReplan = false,
            attempts = #st.attemptTimestamps,
        }
    end

    local function enterDrive()
        st.state = "DRIVE"
        st.stateEnteredMs = nowMs
        st.enteredByFrontalBlock = false
        st.anchorX = x
        st.anchorY = y
        st.anchorMs = nowMs
        return st, {
            mode = "drive",
            steer = 0.0,
            targetKmh = 0.0,
            castRearRay = false,
            requestReplan = false,
            attempts = #st.attemptTimestamps,
        }
    end

    if st.state == "DRIVE" then
        if not wantsMove then
            st.anchorX = x
            st.anchorY = y
            st.anchorMs = nowMs
        elseif allFrontalBlocked and speedKmh < 12.0 then
            st.state = "STUCK_CHECK"
            st.stateEnteredMs = nowMs
            st.stuckCheckX = x
            st.stuckCheckY = y
        else
            local disp = M.dist2D(st.anchorX, st.anchorY, x, y)
            if disp >= M.UNSTUCK_MIN_DISPLACEMENT then
                st.anchorX = x
                st.anchorY = y
                st.anchorMs = nowMs
            elseif (nowMs - st.anchorMs) >= M.UNSTUCK_PROGRESS_WINDOW_MS then
                if speedKmh < (M.UNSTUCK_STUCK_MAX_SPEED_KMH or 6.0) then
                    st.state = "STUCK_CHECK"
                    st.stateEnteredMs = nowMs
                    st.stuckCheckX = x
                    st.stuckCheckY = y
                else
                    st.anchorX = x
                    st.anchorY = y
                    st.anchorMs = nowMs
                end
            end
        end
        return st, {
            mode = "drive",
            steer = 0.0,
            targetKmh = 0.0,
            castRearRay = false,
            requestReplan = false,
            attempts = #st.attemptTimestamps,
        }
    elseif st.state == "STUCK_CHECK" then
        if not wantsMove then
            return enterDrive()
        end
        local disp = M.dist2D(st.stuckCheckX, st.stuckCheckY, x, y)
        if disp >= M.UNSTUCK_RECOVER_DISPLACEMENT and not allFrontalBlocked then
            return enterDrive()
        end
        if (nowMs - st.stateEnteredMs) >= M.UNSTUCK_CONFIRM_MS then
            local revSteer = chooseReverseSteer(leftClearScore, rightClearScore, headingDeg, desiredHeadingDeg)
            return enterReverse(revSteer)
        end
        return st, {
            mode = "drive",
            steer = 0.0,
            targetKmh = 0.0,
            castRearRay = false,
            requestReplan = false,
            attempts = #st.attemptTimestamps,
        }
    elseif st.state == "REVERSE_COMMIT" then
        local revDist = M.dist2D(st.reverseStartX, st.reverseStartY, x, y)
        local revElapsed = nowMs - st.stateEnteredMs
        local minRevDist = M.UNSTUCK_FRONT_CLEAR_MIN_REV_DIST or 2.6
        local minRevMs = M.UNSTUCK_FRONT_CLEAR_MIN_REV_MS or 600
        local hasFrontClearance = (frontClearDist ~= nil and frontClearDist >= M.UNSTUCK_FRONT_CLEAR_DIST)
        local frontClear
        if st.enteredByFrontalBlock == true then
            frontClear = hasFrontClearance and (revDist >= minRevDist or revElapsed >= minRevMs)
        else
            frontClear = hasFrontClearance and (revDist >= minRevDist)
        end
        local rearBlocked = (rearClearDist ~= nil and rearClearDist < M.UNSTUCK_REAR_STOP_DIST)
        local reverseStalled = (revElapsed >= (M.UNSTUCK_REVERSE_STALL_MS or 700))
            and (revDist < (M.UNSTUCK_REVERSE_STALL_MIN_DIST or 0.55))
            and (speedKmh < (M.UNSTUCK_REVERSE_STALL_MAX_SPEED_KMH or 2.0))
        if revDist >= M.UNSTUCK_REVERSE_DIST
            or frontClear
            or rearBlocked
            or reverseStalled
            or revElapsed >= M.UNSTUCK_REVERSE_TIMEOUT_MS
        then
            return enterPivot()
        end
        return st, {
            mode = "reverse",
            steer = st.reverseSteer,
            targetKmh = 0.0,
            castRearRay = true,
            requestReplan = false,
            attempts = #st.attemptTimestamps,
        }
    elseif st.state == "PIVOT_EXIT" then
        local pivotDist = M.dist2D(st.pivotStartX, st.pivotStartY, x, y)
        local pivotElapsed = nowMs - st.stateEnteredMs
        local esc = st.escapeHeadingDeg or headingDeg
        local alignErr = math.abs(M.angleDiffDeg(headingDeg, esc))
        local progressDisp = M.dist2D(st.anchorX, st.anchorY, x, y)
        local stuckAgain = allFrontalBlocked
            or ((nowMs - st.anchorMs) >= M.UNSTUCK_PROGRESS_WINDOW_MS
                and progressDisp < M.UNSTUCK_MIN_DISPLACEMENT)

        if stuckAgain then
            local nextRevSteer
            if math.abs(leftClearScore - rightClearScore) >= 0.15 then
                nextRevSteer = chooseReverseSteer(leftClearScore, rightClearScore, headingDeg, desiredHeadingDeg)
            else
                nextRevSteer = (st.reverseSteer >= 0.0) and -1.0 or 1.0
            end
            return enterReverse(nextRevSteer)
        end
        if pivotDist >= M.UNSTUCK_PIVOT_DIST
            or alignErr <= M.UNSTUCK_PIVOT_ALIGN_DEG
            or pivotElapsed >= M.UNSTUCK_PIVOT_TIMEOUT_MS
        then
            return enterDrive()
        end
        if progressDisp >= M.UNSTUCK_MIN_DISPLACEMENT then
            st.anchorX = x
            st.anchorY = y
            st.anchorMs = nowMs
        end
        local pivotSteer = M.clamp(M.angleDiffDeg(headingDeg, esc) / 28.0, -1.0, 1.0)
        return st, {
            mode = "pivot",
            steer = pivotSteer,
            targetKmh = M.UNSTUCK_PIVOT_KMH,
            castRearRay = false,
            requestReplan = false,
            attempts = #st.attemptTimestamps,
        }
    end

    return enterDrive()
end

function M.computeOnFootApproachSpeed(distToTarget, baseTargetKmh)
    local dist = tonumber(distToTarget) or 0.0
    if not isFinite(dist) or dist < 0.0 then
        dist = 0.0
    end
    local baseKmh = tonumber(baseTargetKmh) or 105.0
    if not isFinite(baseKmh) or baseKmh < 0.0 then
        baseKmh = 0.0
    end
    local brakeStart = M.ON_FOOT_BRAKE_START_DIST or 35.0
    local stopMax = M.ON_FOOT_STOP_MAX_DIST or 22.0
    local stopMin = M.ON_FOOT_STOP_MIN_DIST or 14.0
    if dist >= brakeStart then
        return baseKmh
    end
    if dist <= stopMin then
        return 0.0
    end
    local bandEntryKmh = math.min(baseKmh, M.DISMOUNT_VEH_MAX_SPEED_KMH or 28.0)
    if dist > stopMax then
        local t = (dist - stopMax) / math.max(0.1, brakeStart - stopMax)
        return bandEntryKmh + ((baseKmh - bandEntryKmh) * t)
    end
    local t = (dist - stopMin) / math.max(0.1, stopMax - stopMin)
    return bandEntryKmh * t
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
