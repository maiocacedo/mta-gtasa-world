-- luacheck: globals GtasaPedsLogic GtasaPedsData
GtasaPedsLogic = GtasaPedsLogic or {}
local M = GtasaPedsLogic

local MAX_PEDS = (GtasaPedsData and GtasaPedsData.MAX_PEDS_PER_CLUSTER) or 35
local DEFAULT_DESPAWN_RADIUS = (GtasaPedsData and GtasaPedsData.DESPAWN_RADIUS) or 190
local MELEE_TIMEOUT_MS = (GtasaPedsData and GtasaPedsData.MELEE_TIMEOUT_MS) or 30000
local MELEE_MAX_DIST = (GtasaPedsData and GtasaPedsData.MELEE_MAX_DIST) or 45
local MELEE_CLOSE_GUARD_DIST = (GtasaPedsData and GtasaPedsData.MELEE_CLOSE_GUARD_DIST) or 6
local CALM_FLEE_DURATION_MS = (GtasaPedsData and GtasaPedsData.CALM_FLEE_DURATION_MS) or 20000

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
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

local function resolveThreatCoords(pedState, attackerId, threatX, threatY)
    local tx = tonumber(threatX)
    local ty = tonumber(threatY)
    if isFinite(tx) and isFinite(ty) then
        return tx, ty
    end
    if type(attackerId) == "table" then
        if type(attackerId.pos) == "table" then
            local ax = tonumber(attackerId.pos[1])
            local ay = tonumber(attackerId.pos[2])
            if isFinite(ax) and isFinite(ay) then
                return ax, ay
            end
        end
        if isFinite(tonumber(attackerId.x)) and isFinite(tonumber(attackerId.y)) then
            return tonumber(attackerId.x), tonumber(attackerId.y)
        end
    end
    if type(pedState) == "table" then
        return tonumber(pedState.x) or 0, tonumber(pedState.y) or 0
    end
    return 0, 0
end

function M.decideDamageReaction(pedState, attackerId, isFatal, nowMs, threatX, threatY, allowMelee)
    if type(pedState) ~= "table" or isFatal == true or attackerId == nil or attackerId == false then
        return nil
    end
    local now = tonumber(nowMs) or 0
    if pedState.temperament == "angry" and allowMelee ~= false then
        return {
            mode = "fight_melee",
            target = attackerId,
            expiresAt = now + MELEE_TIMEOUT_MS,
        }
    end

    local tx, ty = resolveThreatCoords(pedState, attackerId, threatX, threatY)
    return {
        mode = "flee",
        threatX = tx,
        threatY = ty,
        expiresAt = now + CALM_FLEE_DURATION_MS,
    }
end

function M.shouldEndMelee(pedState, pedX, pedY, targetX, targetY, targetAlive, nowMs)
    if type(pedState) ~= "table" or pedState.mode ~= "fight_melee" or pedState.target == nil then
        return true
    end
    if not targetAlive then
        return true
    end
    local now = tonumber(nowMs) or 0
    if isFinite(tonumber(pedState.expiresAt)) and now >= pedState.expiresAt then
        return true
    end
    local px = tonumber(pedX)
    local py = tonumber(pedY)
    local tx = tonumber(targetX)
    local ty = tonumber(targetY)
    if isFinite(px) and isFinite(py) and isFinite(tx) and isFinite(ty) then
        if M.dist2D(px, py, tx, ty) > MELEE_MAX_DIST then
            return true
        end
    end
    return false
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

function M.shouldPanicOnAlert(pedState, pedX, pedY, originX, originY, radius, targetDist)
    if type(pedState) ~= "table" or pedState.dead then
        return false
    end
    local px = tonumber(pedX)
    local py = tonumber(pedY)
    local ox = tonumber(originX)
    local oy = tonumber(originY)
    local r = tonumber(radius)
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

function M.buildSyncPacket(pedState)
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
    return {
        ped = pedState.ped,
        mode = pedState.mode or "walk",
        waypoints = waypointsCopy,
        target = pedState.target,
        threatX = pedState.threatX,
        threatY = pedState.threatY,
        seq = pedState.syncSeq or 1,
    }
end

return M
