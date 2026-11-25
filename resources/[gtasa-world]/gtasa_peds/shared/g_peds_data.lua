-- luacheck: globals GtasaPedsData
GtasaPedsData = GtasaPedsData or {}
local D = GtasaPedsData

D.SPAWN_MIN_RADIUS = 95
D.SPAWN_MAX_RADIUS = 185
D.DESPAWN_RADIUS = 220
D.SPAWN_FOV_MIN_RADIUS = 145
D.SPAWN_FOV_COS = 0.34
D.SPAWN_Z_OFFSET = 0.85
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
D.SYNC_TICK_MS = 160

D.MELEE_RETALIATE_CHANCE = 0.80
D.RUNOVER_PANIC_RADIUS = 25.0
D.RUNOVER_MIN_SPEED_KMH = 20.0
D.RUNOVER_MIN_LOSS = 10.0
D.GUN_SHOOT_RANGE = 32.0
D.GUN_MAX_DIST = 65.0
D.COMBAT_TIMEOUT_MS = 30000
D.ARMED_DRAW_DELAY_MS = 900
D.MAX_SIMULTANEOUS_GUN_PEDS_PER_TARGET = 2
D.CIVILIAN_SPAWN_HEALTH = 65
D.ARMED_SPAWN_HEALTH = 80
D.MELEE_STAGGER_MS = 750
D.MELEE_PUNCH_COOLDOWN_MS = 700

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

-- Verified gang/criminal ped skins from GTA:SA peds.ide (excluding 0, 74, 208, 280..288)
D.ARMED_SKINS_BY_REGION = {
    LS = {
        21, 24, 25, 28, 29, 30, 47, 102, 103, 104, 105, 106, 107, 108, 109,
        110, 114, 115, 116,
    },
    SF = {
        117, 118, 120, 121, 122, 123, 173, 174, 175, 223, 247, 248, 250,
    },
    LV = {
        111, 112, 113, 124, 125, 126, 127, 163, 164, 181, 183, 184,
    },
    COUNTRYSIDE = {
        34, 100, 128, 161, 162, 200, 202, 254,
    },
}

-- Weighted loadout for "armed" subtype: 45% melee (4/5), 30% Colt 45 (22),
-- 20% Uzi/Tec-9 (28/32), 5% Shotgun (25).
D.ARMED_WEAPON_WEIGHTS = {
    { weaponId = 4, weight = 0.225, isFirearm = false, slot = 1 },
    { weaponId = 5, weight = 0.225, isFirearm = false, slot = 1 },
    { weaponId = 22, weight = 0.30, isFirearm = true, slot = 2 },
    { weaponId = 28, weight = 0.10, isFirearm = true, slot = 4 },
    { weaponId = 32, weight = 0.10, isFirearm = true, slot = 4 },
    { weaponId = 25, weight = 0.05, isFirearm = true, slot = 3 },
}

D.WEAPON_SLOTS = {
    [4] = 1,
    [5] = 1,
    [22] = 2,
    [25] = 3,
    [28] = 4,
    [32] = 4,
}

function D.getSkinsForRegion(region)
    if type(region) == "string" and D.SKINS_BY_REGION[region] then
        return D.SKINS_BY_REGION[region]
    end
    return D.SKINS_BY_REGION.LS
end

function D.getArmedSkinsForRegion(region)
    if type(region) == "string" and D.ARMED_SKINS_BY_REGION[region] then
        return D.ARMED_SKINS_BY_REGION[region]
    end
    return D.ARMED_SKINS_BY_REGION.LS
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

function D.pickArmedSkinForRegion(region, randVal)
    local list = D.getArmedSkinsForRegion(region)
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

function D.getWeaponSlot(weaponId)
    local id = tonumber(weaponId)
    if not id then
        return 0
    end
    return D.WEAPON_SLOTS[math.floor(id)] or 0
end

function D.computePedGunSpread(dist)
    local d = math.max(0, tonumber(dist) or 0)
    return 0.9 + (0.04 * d)
end

function D.computeGunAimPoint(tx, ty, tz, seed, nowMs, dist)
    local spread = D.computePedGunSpread(dist)
    local s = tonumber(seed) or 1
    local t = (tonumber(nowMs) or 0) * 0.001
    local angle = (s * 2.399963) + (t * 3.17)
    local radial = 0.35 + (0.65 * math.abs(math.sin((s * 1.73) + (t * 1.91))))
    local ox = math.cos(angle) * spread * radial
    local oy = math.sin(angle) * spread * radial
    local oz = math.sin((s * 3.11) + (t * 2.41)) * (spread * 0.35)
    return (tonumber(tx) or 0) + ox, (tonumber(ty) or 0) + oy, (tonumber(tz) or 0) + 0.45 + oz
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
