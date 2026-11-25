-- luacheck: globals GtasaPedsLogic GtasaPedsData
GtasaPedsLogic = GtasaPedsLogic or {}
local M = GtasaPedsLogic

local MAX_PEDS = (GtasaPedsData and GtasaPedsData.MAX_PEDS_PER_CLUSTER) or 35
local DEFAULT_DESPAWN_RADIUS = (GtasaPedsData and GtasaPedsData.DESPAWN_RADIUS) or 155
local MELEE_MAX_DIST = (GtasaPedsData and GtasaPedsData.MELEE_MAX_DIST) or 45
local GUN_MAX_DIST = (GtasaPedsData and GtasaPedsData.GUN_MAX_DIST) or 65
local MELEE_CLOSE_GUARD_DIST = (GtasaPedsData and GtasaPedsData.MELEE_CLOSE_GUARD_DIST) or 6
local MELEE_RETALIATE_CHANCE = (GtasaPedsData and GtasaPedsData.MELEE_RETALIATE_CHANCE) or 0.80
local DEFAULT_PANIC_RADIUS = (GtasaPedsData and GtasaPedsData.DEFAULT_PANIC_RADIUS) or 45
local MAX_SIMULTANEOUS_GUN_PEDS = (GtasaPedsData and GtasaPedsData.MAX_SIMULTANEOUS_GUN_PEDS_PER_TARGET) or 2

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function sampleRng(rng)
    local val
    if type(rng) == "function" then
        val = tonumber(rng())
    elseif type(rng) == "number" then
        val = rng
    else
        val = math.random()
    end
    if not isFinite(val) then
        val = math.random()
    end
    return val
end

M.isFinite = isFinite

function M.clamp(val, minVal, maxVal)
    local n = tonumber(val)
    if not isFinite(n) then
        n = minVal
    end
    if n < minVal then
        return minVal
    end
    if n > maxVal then
        return maxVal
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

function M.computeTargetCount(density)
    if density == nil then
        density = 1.0
    end
    local d = tonumber(density)
    if not isFinite(d) then
        d = 0
    end
    d = M.clamp(d, 0, 1)
    return math.floor((MAX_PEDS * d) + 0.5)
end

function M.rollTemperament(angryPedChance, randVal)
    local chance = tonumber(angryPedChance)
    if not isFinite(chance) then
        chance = 0.35
    end
    chance = M.clamp(chance, 0, 1)

    local r = tonumber(randVal)
    if not isFinite(r) then
        r = math.random()
    end

    if r < chance then
        return "angry"
    end
    return "calm"
end

function M.rollSubtype(armedChance, rng)
    local chance = tonumber(armedChance)
    if not isFinite(chance) then
        chance = 0.12
    end
    chance = M.clamp(chance, 0, 1)

    local r = sampleRng(rng)
    if r < chance then
        return "armed"
    end
    return "civilian"
end

function M.pickArmedWeapon(rng)
    local weights = (GtasaPedsData and GtasaPedsData.ARMED_WEAPON_WEIGHTS) or {
        { weaponId = 4, weight = 0.225, isFirearm = false },
        { weaponId = 5, weight = 0.225, isFirearm = false },
        { weaponId = 22, weight = 0.30, isFirearm = true },
        { weaponId = 28, weight = 0.10, isFirearm = true },
        { weaponId = 32, weight = 0.10, isFirearm = true },
        { weaponId = 25, weight = 0.05, isFirearm = true },
    }
    local r = M.clamp(sampleRng(rng), 0, 0.999999)
    local acc = 0
    for i = 1, #weights do
        local entry = weights[i]
        acc = acc + entry.weight
        if r < acc then
            return entry.weaponId, entry.isFirearm == true
        end
    end
    local last = weights[#weights]
    return last.weaponId, last.isFirearm == true
end

function M.shouldDespawn(pedX, pedY, playersPosList, despawnRadius)
    if type(playersPosList) ~= "table" or #playersPosList == 0 then
        return true
    end
    local px = tonumber(pedX)
    local py = tonumber(pedY)
    if not isFinite(px) or not isFinite(py) then
        return true
    end
    local radius = tonumber(despawnRadius)
    if not isFinite(radius) or radius <= 0 then
        radius = DEFAULT_DESPAWN_RADIUS
    end

    local anyValidPlayer = false
    for i = 1, #playersPosList do
        local p = playersPosList[i]
        if type(p) == "table" and isFinite(tonumber(p.x)) and isFinite(tonumber(p.y)) then
            anyValidPlayer = true
            local d = M.dist2D(px, py, tonumber(p.x), tonumber(p.y))
            if d <= radius then
                return false
            end
        end
    end

    return true or not anyValidPlayer
end

local function extractValidPlayers(playersPosList)
    local validPlayers = {}
    local anyHasFwd = false
    if type(playersPosList) ~= "table" then
        return validPlayers, anyHasFwd
    end
    for i = 1, #playersPosList do
        local p = playersPosList[i]
        if type(p) == "table" then
            local px = tonumber(p.x)
            local py = tonumber(p.y)
            if isFinite(px) and isFinite(py) then
                local fx = tonumber(p.fwdX)
                local fy = tonumber(p.fwdY)
                local hasFwd = false
                local nfx, nfy = 0, 0
                if isFinite(fx) and isFinite(fy) then
                    local flen = math.sqrt((fx * fx) + (fy * fy))
                    if flen > 1e-4 then
                        nfx = fx / flen
                        nfy = fy / flen
                        hasFwd = true
                        anyHasFwd = true
                    end
                end
                table.insert(validPlayers, {
                    x = px,
                    y = py,
                    hasFwd = hasFwd,
                    fwdX = nfx,
                    fwdY = nfy,
                })
            end
        end
    end
    return validPlayers, anyHasFwd
end

local function isValidNavNode(node)
    if type(node) ~= "table" then
        return false
    end
    return isFinite(tonumber(node.x)) and isFinite(tonumber(node.y))
end

local function isNodeAheadOfAnyPlayer(nx, ny, validPlayers)
    for i = 1, #validPlayers do
        local pl = validPlayers[i]
        if pl.hasFwd then
            local dx = nx - pl.x
            local dy = ny - pl.y
            local dot = (dx * pl.fwdX) + (dy * pl.fwdY)
            if dot >= 0 then
                return true
            end
        end
    end
    return false
end

--- Merge near (35..85m) and far (85..125m) nav rings without starving either zone.
--- Deduplicates nodes, prioritizes far nodes ahead of any player interleaved
--- 1-by-1 with near off-frustum nodes, and places far rear nodes last.
function M.mergeSpawnRings(nearNodes, farNodes, playersPosList)
    local validPlayers, anyHasFwd = extractValidPlayers(playersPosList)
    local seen = {}
    local farAhead = {}
    local farRear = {}
    local nearList = {}

    if type(farNodes) == "table" then
        for i = 1, #farNodes do
            local node = farNodes[i]
            if isValidNavNode(node) then
                local key = (node.id ~= nil) and node.id or node
                if not seen[key] then
                    seen[key] = true
                    if not anyHasFwd or isNodeAheadOfAnyPlayer(tonumber(node.x), tonumber(node.y), validPlayers) then
                        table.insert(farAhead, node)
                    else
                        table.insert(farRear, node)
                    end
                end
            end
        end
    end

    if type(nearNodes) == "table" then
        for i = 1, #nearNodes do
            local node = nearNodes[i]
            if isValidNavNode(node) then
                local key = (node.id ~= nil) and node.id or node
                if not seen[key] then
                    seen[key] = true
                    table.insert(nearList, node)
                end
            end
        end
    end

    local merged = {}
    local maxLen = math.max(#farAhead, #nearList)
    for i = 1, maxLen do
        if i <= #farAhead then
            table.insert(merged, farAhead[i])
        end
        if i <= #nearList then
            table.insert(merged, nearList[i])
        end
    end
    for i = 1, #farRear do
        table.insert(merged, farRear[i])
    end
    return merged
end

function M.filterSpawnCandidates(candidateNodes, playersPosList, minRadius, maxRadius, fovMinRadius, fovCos)
    if type(candidateNodes) ~= "table" or #candidateNodes == 0 then
        return {}
    end
    if type(playersPosList) ~= "table" or #playersPosList == 0 then
        return {}
    end

    local minR = tonumber(minRadius)
    if not isFinite(minR) then
        minR = (GtasaPedsData and GtasaPedsData.SPAWN_MIN_RADIUS) or 35
    end
    local maxR = tonumber(maxRadius)
    if not isFinite(maxR) then
        maxR = (GtasaPedsData and GtasaPedsData.SPAWN_MAX_RADIUS) or 125
    end
    local fovMinR = tonumber(fovMinRadius)
    if not isFinite(fovMinR) then
        fovMinR = (GtasaPedsData and GtasaPedsData.SPAWN_FOV_MIN_RADIUS) or 85
    end
    local fovC = tonumber(fovCos)
    if not isFinite(fovC) then
        fovC = (GtasaPedsData and GtasaPedsData.SPAWN_FOV_COS) or 0.57
    end

    local validPlayers = extractValidPlayers(playersPosList)

    if #validPlayers == 0 then
        return {}
    end

    local offFov = {}
    local allInRing = {}
    for i = 1, #candidateNodes do
        local node = candidateNodes[i]
        if isValidNavNode(node) then
            local nx = tonumber(node.x)
            local ny = tonumber(node.y)
            local tooClose = false
            local withinMax = false
            local inCloseFov = false
            for j = 1, #validPlayers do
                local pl = validPlayers[j]
                local dx = nx - pl.x
                local dy = ny - pl.y
                local d = math.sqrt((dx * dx) + (dy * dy))
                if d < minR then
                    tooClose = true
                    break
                end
                if d <= maxR then
                    withinMax = true
                end
                if pl.hasFwd and d < fovMinR and d > 1e-4 then
                    local dot = ((dx * pl.fwdX) + (dy * pl.fwdY)) / d
                    if dot > fovC then
                        inCloseFov = true
                    end
                end
            end
            if not tooClose and withinMax then
                table.insert(allInRing, node)
                if not inCloseFov then
                    table.insert(offFov, node)
                end
            end
        end
    end

    if #offFov > 0 then
        return offFov
    end
    return allInRing
end

function M.decideDamageReaction(pedState, attacker, damageKind, rng, activeGunCountForTarget)
    if type(pedState) ~= "table" or pedState.dead == true or attacker == nil or attacker == false then
        return nil
    end

    if pedState.subtype == "armed" then
        if pedState.isFirearm == true then
            local activeCount = tonumber(activeGunCountForTarget) or 0
            if activeCount < MAX_SIMULTANEOUS_GUN_PEDS then
                return "fight_gun"
            end
            if damageKind == "gunfire" or damageKind == "explosion" then
                return "flee"
            end
            return "fight_melee"
        end
        return "fight_melee"
    end

    if damageKind == "melee" then
        if pedState.temperament == "angry" then
            return "fight_melee"
        end
        if sampleRng(rng) < MELEE_RETALIATE_CHANCE then
            return "fight_melee"
        end
        return "flee"
    elseif damageKind == "runover" then
        if pedState.temperament == "angry" and sampleRng(rng) < 0.50 then
            return "fight_melee"
        end
        return "flee"
    end

    return "flee"
end

function M.shouldEndCombat(pedState, targetAlive, dist, nowMs)
    if type(pedState) ~= "table" or pedState.target == nil then
        return true
    end
    if pedState.mode ~= "fight_melee" and pedState.mode ~= "fight_gun" then
        return true
    end
    if not targetAlive then
        return true
    end
    local now = tonumber(nowMs) or 0
    if isFinite(tonumber(pedState.expiresAt)) and now >= tonumber(pedState.expiresAt) then
        return true
    end
    local maxDist = (pedState.mode == "fight_gun") and GUN_MAX_DIST or MELEE_MAX_DIST
    local d = tonumber(dist)
    if isFinite(d) and d > maxDist then
        return true
    end
    return false
end

function M.shouldEndMelee(pedState, pedX, pedY, targetX, targetY, targetAlive, nowMs)
    if type(pedState) ~= "table" or pedState.mode ~= "fight_melee" then
        return true
    end
    local dist = nil
    local px = tonumber(pedX)
    local py = tonumber(pedY)
    local tx = tonumber(targetX)
    local ty = tonumber(targetY)
    if isFinite(px) and isFinite(py) and isFinite(tx) and isFinite(ty) then
        dist = M.dist2D(px, py, tx, ty)
    end
    return M.shouldEndCombat(pedState, targetAlive, dist, nowMs)
end

function M.shouldEndFlee(pedState, nowMs)
    if type(pedState) ~= "table" or pedState.mode ~= "flee" then
        return false
    end
    local now = tonumber(nowMs) or 0
    local exp = tonumber(pedState.expiresAt)
    if not isFinite(exp) then
        return true
    end
    return now >= exp
end

function M.shouldPanicOnAlert(pedState, a1, a2, a3, a4, a5, a6)
    if type(pedState) ~= "table" or pedState.dead then
        return false
    end
    if pedState.mode == "fight_gun" then
        return false
    end
    if pedState.subtype == "armed" and (pedState.mode == "fight_melee" or pedState.mode == "fight_gun") then
        return false
    end

    if a3 == nil and a4 == nil then
        local distToAlert = tonumber(a1)
        local r = (a2 ~= nil) and tonumber(a2) or DEFAULT_PANIC_RADIUS
        if not isFinite(distToAlert) or distToAlert < 0 or not isFinite(r) or r < 0 then
            return false
        end
        return distToAlert <= r
    end

    local px = tonumber(a1)
    local py = tonumber(a2)
    local ox = tonumber(a3)
    local oy = tonumber(a4)
    local r = tonumber(a5)
    local targetDist = a6
    if not isFinite(px) or not isFinite(py) or not isFinite(ox) or not isFinite(oy) or not isFinite(r) or r < 0 then
        return false
    end

    if M.dist2D(px, py, ox, oy) > r then
        return false
    end

    if pedState.temperament == "angry" and pedState.mode == "fight_melee" then
        local td = tonumber(targetDist)
        if td ~= nil and isFinite(td) and td < MELEE_CLOSE_GUARD_DIST then
            return false
        end
    end

    return true
end

function M.resolveAlertOrigin(alertType, clientX, clientY, clientZ, ex, ey, ez, explosionRadius)
    local cx = tonumber(clientX)
    local cy = tonumber(clientY)
    local cz = tonumber(clientZ) or 0
    if not isFinite(cx) or not isFinite(cy) then
        return nil, nil, nil
    end

    if alertType == "explosion" then
        local rx = tonumber(ex)
        local ry = tonumber(ey)
        local maxR = tonumber(explosionRadius) or 120
        if isFinite(rx) and isFinite(ry) and isFinite(maxR) and maxR >= 0 then
            if M.dist2D(rx, ry, cx, cy) <= maxR then
                local rz = tonumber(ez)
                return rx, ry, isFinite(rz) and rz or cz
            end
        end
    end

    return cx, cy, cz
end

function M.buildSyncPacket(pedState, nowMs)
    if type(pedState) ~= "table" then
        return nil
    end
    local waypointsCopy = {}
    if type(pedState.waypoints) == "table" then
        for i = 1, #pedState.waypoints do
            local wp = pedState.waypoints[i]
            if type(wp) == "table" then
                waypointsCopy[i] = {
                    id = wp.id,
                    x = wp.x,
                    y = wp.y,
                    z = wp.z,
                }
            end
        end
    end
    local pkt = {
        ped = pedState.ped,
        mode = pedState.mode or "walk",
        waypoints = waypointsCopy,
        target = pedState.target,
        threatX = pedState.threatX,
        threatY = pedState.threatY,
        seq = pedState.syncSeq or 1,
    }
    if pedState.mode == "fight_gun" then
        pkt.weaponId = pedState.weaponId
        pkt.combatStartedAt = pedState.combatStartedAt
        if type(nowMs) == "number" and type(pedState.combatStartedAt) == "number" then
            pkt.combatElapsedMs = math.max(0, nowMs - pedState.combatStartedAt)
        end
    end
    return pkt
end

return M
