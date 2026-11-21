-- luacheck: globals GtasaPedsData
GtasaPedsData = GtasaPedsData or {}
local D = GtasaPedsData

D.SPAWN_MIN_RADIUS = 80
D.SPAWN_MAX_RADIUS = 160
D.DESPAWN_RADIUS = 190
D.MAX_PEDS_PER_CLUSTER = 35
D.MELEE_TIMEOUT_MS = 30000
D.MELEE_MAX_DIST = 45
D.MELEE_CLOSE_GUARD_DIST = 6
D.PANIC_MIN_MS = 15000
D.PANIC_MAX_MS = 25000
D.CALM_FLEE_DURATION_MS = 20000
D.GUNFIRE_THROTTLE_MS = 1500
D.DEFAULT_PANIC_RADIUS = 45
D.SERVER_TICK_MS = 1200
D.SYNC_TICK_MS = 120

D.SKINS_BY_REGION = {
    LS = {
        7, 9, 10, 12, 13, 14, 15, 17, 19, 20, 21, 22, 23, 24, 25, 28, 29, 30,
        35, 36, 40, 41, 43, 44, 47, 48, 55, 56, 60, 66, 67, 68, 69, 93,
    },
    SF = {
        26, 37, 38, 39, 45, 46, 57, 58, 59, 63, 64, 72, 73, 75, 76, 85, 87, 90,
        91, 94, 95, 98,
    },
    LV = {
        18, 82, 83, 84, 88, 89, 124, 142, 143, 147, 148, 150, 169, 170, 185,
        186, 187, 188, 189, 214, 215, 216, 221, 222, 223,
    },
    COUNTRYSIDE = {
        31, 32, 33, 34, 49, 50, 51, 52, 53, 54, 128, 129, 130, 131, 132, 133,
        157, 158, 159, 160, 161, 162, 196, 197, 198, 199, 200, 201, 202,
    },
}

function D.getSkinsForRegion(region)
    if type(region) == "string" and D.SKINS_BY_REGION[region] then
        return D.SKINS_BY_REGION[region]
    end
    return D.SKINS_BY_REGION.LS
end

function D.pickSkinForRegion(region, randVal)
    local list = D.getSkinsForRegion(region)
    local r = tonumber(randVal)
    if r == nil then
        r = math.random()
    end
    if r < 0 then
        r = 0
    elseif r >= 1 then
        r = 0.999999
    end
    local idx = math.floor(r * #list) + 1
    return list[idx]
end

-- Official MTA:SA rz heading convention:
-- 0 deg = North (0, +1), 90 deg = West (-1, 0), 180 deg = South (0, -1), 270 deg = East (+1, 0)
function D.computeHeadingMTA(dx, dy)
    local ndx = tonumber(dx) or 0
    local ndy = tonumber(dy) or 0
    if ndx == 0 and ndy == 0 then
        return 0
    end
    local deg = (math.deg(math.atan2(-ndx, ndy)) + 360) % 360
    return deg
end

-- MTA setPedCameraRotation uses clockwise degrees from North:
-- 0 = North, 90 = East, 180 = South, 270 = West.
function D.computePedCameraRotation(dx, dy)
    local heading = D.computeHeadingMTA(dx, dy)
    local camRot = (360 - heading) % 360
    if camRot == 0 then
        return 0
    end
    return camRot
end

return D
