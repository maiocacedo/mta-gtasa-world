-- luacheck: globals GtasaCombatLogic
GtasaCombatLogic = GtasaCombatLogic or {}
local M = GtasaCombatLogic

M.HEAD_BODYPART = 9
M.HEADSHOT_MAX_DIST = 160.0
M.HEADSHOT_THROTTLE_MS = 150
M.HEAVY_POLICE_SKINS = {
    [285] = true,
    [287] = true,
}

M.HIGH_CALIBER_WEAPONS = {
    [24] = true, -- Desert Eagle
    [25] = true, -- Shotgun
    [26] = true, -- Sawn-off Shotgun
    [27] = true, -- Combat Shotgun
    [30] = true, -- AK-47
    [31] = true, -- M4
    [33] = true, -- Country Rifle
    [34] = true, -- Sniper Rifle
    [38] = true, -- Minigun
}

M.KNOCKBACK_MIN_RUNOVER_KMH = 25.0
M.KNOCKBACK_THROTTLE_MS = 250
M.SHOTGUN_WEAPONS = {
    [25] = true,
    [26] = true,
    [27] = true,
}
M.EXPLOSION_WEAPONS = {
    [16] = true,
    [35] = true,
    [36] = true,
    [37] = true,
    [39] = true,
    [51] = true,
}

local function clampNumber(v, lo, hi)
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

function M.isHeadshotFirearm(weaponId)
    if type(weaponId) ~= "number" then
        return false
    end
    if weaponId ~= weaponId or math.floor(weaponId) ~= weaponId then
        return false
    end
    return weaponId >= 22 and weaponId <= 38
end

function M.computeHeadshotOutcome(currentHealth, baseLoss, weaponId, isPolice, pedModel)
    if not M.isHeadshotFirearm(weaponId) then
        return false, currentHealth
    end

    if not isPolice then
        return true, 0
    end

    local hp = tonumber(currentHealth) or 0
    if hp ~= hp or hp < 0 then
        hp = 0
    end

    local loss = tonumber(baseLoss) or 0
    if loss ~= loss or loss < 0 or loss == math.huge then
        loss = 0
    end

    local isHeavy = (M.HEAVY_POLICE_SKINS[pedModel] == true)
    local isHighCaliber = (M.HIGH_CALIBER_WEAPONS[weaponId] == true)

    local extra
    if isHighCaliber then
        if not isHeavy then
            return true, 0
        end
        extra = math.max(60, loss * 1.5)
    else
        if not isHeavy then
            extra = math.max(65, loss * 1.8)
        else
            extra = math.max(45, loss * 1.2)
        end
    end

    local nextHp = hp - extra
    if nextHp <= 0 then
        return true, 0
    end
    return false, nextHp
end

function M.computePlayerHeadshotBonus(currentHealth, baseLoss, weaponId)
    if not M.isHeadshotFirearm(weaponId) then
        return false, currentHealth
    end

    local hp = tonumber(currentHealth) or 0
    if hp ~= hp or hp < 0 then
        hp = 0
    end

    local loss = tonumber(baseLoss) or 0
    if loss ~= loss or loss <= 0 or loss == math.huge then
        return false, hp
    end

    local extra = math.min(50, loss * 0.5)
    local nextHp = hp - extra
    if nextHp <= 0 then
        return true, 0
    end
    return false, nextHp
end

function M.classifyKnockbackKind(weaponId, isVehicleAttacker, vehSpeedKmh)
    if isVehicleAttacker == true then
        local spd = tonumber(vehSpeedKmh) or 0
        if spd ~= spd then
            spd = 0
        end
        if spd >= M.KNOCKBACK_MIN_RUNOVER_KMH then
            return "runover"
        end
        return nil
    end

    local w = tonumber(weaponId)
    if w == nil or w ~= w then
        return nil
    end
    if M.EXPLOSION_WEAPONS[w] == true then
        return "explosion"
    end
    if M.SHOTGUN_WEAPONS[w] == true then
        return "shotgun"
    end
    return nil
end

function M.computeKnockbackImpulse(kind, weaponId, srcX, srcY, pedX, pedY, vehSpeedKmh)
    local sx = tonumber(srcX) or 0
    local sy = tonumber(srcY) or 0
    local px = tonumber(pedX) or 0
    local py = tonumber(pedY) or 0
    if sx ~= sx or sy ~= sy or px ~= px or py ~= py then
        return nil
    end

    local dx = px - sx
    local dy = py - sy
    local dist = math.sqrt(dx * dx + dy * dy)
    local ux, uy
    if dist < 1e-4 then
        ux, uy = 0, 1
    else
        ux = dx / dist
        uy = dy / dist
    end

    local h, vz, animBlock, animName
    if kind == "runover" then
        local spd = tonumber(vehSpeedKmh) or 0
        if spd ~= spd or spd < 20.0 then
            return nil
        end
        h = clampNumber(spd / 180.0, 0.16, 0.45)
        vz = clampNumber(0.14 + spd * 0.0016, 0.16, 0.30)
        animBlock = "PED"
        animName = "FALL_back"
    elseif kind == "explosion" then
        h = 0.36
        vz = 0.28
        animBlock = "PED"
        animName = "KO_shot_front"
    elseif kind == "shotgun" then
        h = 0.26
        vz = 0.18
        animBlock = "PED"
        animName = "KO_shot_front"
    elseif kind == "headshot_heavy" then
        if M.HIGH_CALIBER_WEAPONS[weaponId] ~= true then
            return nil
        end
        h = 0.18
        vz = 0.12
        animBlock = "PED"
        animName = "KO_shot_face"
    else
        return nil
    end

    return {
        vx = ux * h,
        vy = uy * h,
        vz = vz,
        animBlock = animBlock,
        animName = animName,
    }
end

return M
