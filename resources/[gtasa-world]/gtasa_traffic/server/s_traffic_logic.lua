-- luacheck: globals GtasaTrafficLogic GtasaTrafficData
-- Pure Lua 5.1.5 server logic for gtasa_traffic (zero MTA global calls)
GtasaTrafficLogic = GtasaTrafficLogic or {}
local M = GtasaTrafficLogic

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function clamp(val, lo, hi)
    if GtasaTrafficData and type(GtasaTrafficData.clamp) == "function" then
        return GtasaTrafficData.clamp(val, lo, hi)
    end
    local n = tonumber(val) or 0
    if not isFinite(n) then
        n = 0
    end
    if n < lo then
        return lo
    end
    if n > hi then
        return hi
    end
    return n
end

local function dist2D(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    return math.sqrt((dx * dx) + (dy * dy))
end

local function computeHeading(dx, dy)
    if GtasaTrafficData and type(GtasaTrafficData.computeHeadingMTA) == "function" then
        return GtasaTrafficData.computeHeadingMTA(dx, dy)
    end
    if dx == 0 and dy == 0 then
        return 0
    end
    return (math.deg(math.atan2(-dx, dy)) + 360) % 360
end

local function extractXY(entry)
    if type(entry) ~= "table" then
        return nil, nil
    end
    local x = tonumber(entry.x ~= nil and entry.x or entry[1])
    local y = tonumber(entry.y ~= nil and entry.y or entry[2])
    if isFinite(x) and isFinite(y) then
        return x, y
    end
    return nil, nil
end

local function extractValidPlayers(playersPosList)
    local validPlayers = {}
    if type(playersPosList) ~= "table" then
        return validPlayers
    end
    for i = 1, #playersPosList do
        local entry = playersPosList[i]
        local px, py = extractXY(entry)
        if px ~= nil and py ~= nil then
            local fx, fy = nil, nil
            if type(entry) == "table" then
                local rawFx = tonumber(entry.fwdX)
                local rawFy = tonumber(entry.fwdY)
                if isFinite(rawFx) and isFinite(rawFy) then
                    local fLen = math.sqrt((rawFx * rawFx) + (rawFy * rawFy))
                    if isFinite(fLen) and fLen > 1e-4 then
                        fx = rawFx / fLen
                        fy = rawFy / fLen
                    end
                end
            end
            validPlayers[#validPlayers + 1] = { x = px, y = py, fwdX = fx, fwdY = fy }
        end
    end
    return validPlayers
end

function M.computeTargetCount(density, maxPerCluster)
    local cap = tonumber(maxPerCluster)
    if not isFinite(cap) then
        cap = (GtasaTrafficData and GtasaTrafficData.MAX_TRAFFIC_PER_CLUSTER) or 35
    end
    if cap <= 0 then
        return 0
    end
    local d = tonumber(density)
    if not isFinite(d) then
        return 0
    end
    local clamped = clamp(d, 0, 1)
    return math.floor((cap * clamped) + 0.5)
end

function M.shouldDespawn(entityX, entityY, playersPosList, despawnRadius)
    local ex = tonumber(entityX)
    local ey = tonumber(entityY)
    if not isFinite(ex) or not isFinite(ey) then
        return true
    end
    if type(playersPosList) ~= "table" or #playersPosList == 0 then
        return true
    end

    local radius = tonumber(despawnRadius)
    if not isFinite(radius) or radius < 0 then
        radius = (GtasaTrafficData and GtasaTrafficData.DESPAWN_RADIUS) or 195
    end

    local validPlayers = 0
    for i = 1, #playersPosList do
        local px, py = extractXY(playersPosList[i])
        if px ~= nil and py ~= nil then
            validPlayers = validPlayers + 1
            if dist2D(ex, ey, px, py) <= radius then
                return false
            end
        end
    end

    if validPlayers == 0 then
        return true
    end
    return true
end

function M.mergeSpawnRings(nearNodes, farNodes, playersPosList)
    local validPlayers = extractValidPlayers(playersPosList)
    local playersWithFwd = {}
    for i = 1, #validPlayers do
        local p = validPlayers[i]
        if p.fwdX ~= nil and p.fwdY ~= nil then
            playersWithFwd[#playersWithFwd + 1] = p
        end
    end
    local hasFwd = (#playersWithFwd > 0)

    local seen = {}
    local farAhead = {}
    local rawFarRear = {}

    if type(farNodes) == "table" then
        for i = 1, #farNodes do
            local node = farNodes[i]
            local nx, ny = extractXY(node)
            if nx ~= nil and ny ~= nil then
                local isAhead = not hasFwd
                if hasFwd then
                    for j = 1, #playersWithFwd do
                        local p = playersWithFwd[j]
                        local dot = ((nx - p.x) * p.fwdX) + ((ny - p.y) * p.fwdY)
                        if dot >= 0 then
                            isAhead = true
                            break
                        end
                    end
                end
                if isAhead then
                    local key = (node.id ~= nil) and node.id or node
                    if not seen[key] then
                        seen[key] = true
                        farAhead[#farAhead + 1] = node
                    end
                else
                    rawFarRear[#rawFarRear + 1] = node
                end
            end
        end
    end

    local nearUnique = {}
    if type(nearNodes) == "table" then
        for i = 1, #nearNodes do
            local node = nearNodes[i]
            local nx, ny = extractXY(node)
            if nx ~= nil and ny ~= nil then
                local key = (node.id ~= nil) and node.id or node
                if not seen[key] then
                    seen[key] = true
                    nearUnique[#nearUnique + 1] = node
                end
            end
        end
    end

    local farRear = {}
    for i = 1, #rawFarRear do
        local node = rawFarRear[i]
        local key = (node.id ~= nil) and node.id or node
        if not seen[key] then
            seen[key] = true
            farRear[#farRear + 1] = node
        end
    end

    local merged = {}
    local maxInterleave = math.max(#farAhead, #nearUnique)
    for i = 1, maxInterleave do
        if farAhead[i] ~= nil then
            merged[#merged + 1] = farAhead[i]
        end
        if nearUnique[i] ~= nil then
            merged[#merged + 1] = nearUnique[i]
        end
    end
    for i = 1, #farRear do
        merged[#merged + 1] = farRear[i]
    end
    return merged
end

function M.filterSpawnCandidates(candidateNodes, playersPosList, minRadius, maxRadius, fovMinRadius, fovCos)
    local normalOffFov = {}
    local allOffFov = {}
    local normalAll = {}
    local allFiltered = {}
    if type(candidateNodes) ~= "table" or #candidateNodes == 0 then
        return allFiltered
    end
    if type(playersPosList) ~= "table" or #playersPosList == 0 then
        return allFiltered
    end

    local minR = tonumber(minRadius)
    if not isFinite(minR) or minR < 0 then
        minR = (GtasaTrafficData and GtasaTrafficData.SPAWN_MIN_RADIUS) or 55
    end
    local maxR = tonumber(maxRadius)
    if not isFinite(maxR) or maxR < minR then
        maxR = (GtasaTrafficData and GtasaTrafficData.SPAWN_MAX_RADIUS) or 165
    end
    local fovMinR = tonumber(fovMinRadius)
    if not isFinite(fovMinR) or fovMinR < 0 then
        fovMinR = (GtasaTrafficData and GtasaTrafficData.SPAWN_FOV_MIN_RADIUS) or 115
    end
    local fovC = tonumber(fovCos)
    if not isFinite(fovC) then
        fovC = (GtasaTrafficData and GtasaTrafficData.SPAWN_FOV_COS) or 0.57
    end

    local validPlayers = extractValidPlayers(playersPosList)
    if #validPlayers == 0 then
        return allFiltered
    end

    for i = 1, #candidateNodes do
        local cand = candidateNodes[i]
        local cx, cy = extractXY(cand)
        if cx ~= nil and cy ~= nil then
            local tooClose = false
            local withinMax = false
            local inCloseFov = false
            for j = 1, #validPlayers do
                local p = validPlayers[j]
                local dx = cx - p.x
                local dy = cy - p.y
                local d = math.sqrt((dx * dx) + (dy * dy))
                if d < minR then
                    tooClose = true
                    break
                end
                if d <= maxR then
                    withinMax = true
                end
                if not inCloseFov and p.fwdX ~= nil and p.fwdY ~= nil and d < fovMinR and d > 1e-4 then
                    local dot = ((dx * p.fwdX) + (dy * p.fwdY)) / d
                    if dot > fovC then
                        inCloseFov = true
                    end
                end
            end
            if not tooClose and withinMax then
                local isNormal = ((cand.flags or 0) == 0)
                allFiltered[#allFiltered + 1] = cand
                if isNormal then
                    normalAll[#normalAll + 1] = cand
                end
                if not inCloseFov then
                    allOffFov[#allOffFov + 1] = cand
                    if isNormal then
                        normalOffFov[#normalOffFov + 1] = cand
                    end
                end
            end
        end
    end

    if #normalOffFov > 0 then
        return normalOffFov
    end
    if #allOffFov > 0 then
        return allOffFov
    end
    if #normalAll > 0 then
        return normalAll
    end
    return allFiltered
end

function M.pickSpawnNode(candidateNodes, activeVehiclesPos, minSeparation, startIndex)
    if type(candidateNodes) ~= "table" or #candidateNodes == 0 then
        return nil
    end
    local sep = tonumber(minSeparation)
    if not isFinite(sep) or sep < 0 then
        sep = (GtasaTrafficData and GtasaTrafficData.MIN_SPAWN_SEPARATION) or 14
    end

    local active = type(activeVehiclesPos) == "table" and activeVehiclesPos or {}
    local total = #candidateNodes
    local offset = tonumber(startIndex)
    if isFinite(offset) and offset >= 1 then
        offset = ((math.floor(offset) - 1) % total) + 1
    else
        offset = 1
    end

    local function pickPass(onlyNormal)
        for step = 0, total - 1 do
            local idx = ((offset - 1 + step) % total) + 1
            local cand = candidateNodes[idx]
            if not onlyNormal or (cand.flags or 0) == 0 then
                local cx, cy = extractXY(cand)
                if cx ~= nil and cy ~= nil then
                    local blocked = false
                    for j = 1, #active do
                        local vx, vy = extractXY(active[j])
                        if vx ~= nil and vy ~= nil then
                            if dist2D(cx, cy, vx, vy) < sep then
                                blocked = true
                                break
                            end
                        end
                    end
                    if not blocked then
                        return cand
                    end
                end
            end
        end
        return nil
    end

    return pickPass(true) or pickPass(false)
end

function M.buildWaypointSlice(navApi, startNodeId, prevNodeId, preferredHeading, count)
    local slice = {}
    if type(navApi) ~= "table" or type(navApi.getNextNode) ~= "function" then
        return slice
    end
    if startNodeId == nil then
        return slice
    end

    local targetCount = tonumber(count)
    if not isFinite(targetCount) then
        targetCount = (GtasaTrafficData and GtasaTrafficData.DEFAULT_WAYPOINT_COUNT) or 4
    end
    targetCount = math.floor(clamp(targetCount, 1, 10))

    local curId = startNodeId
    local prevId = prevNodeId
    local curHeading = tonumber(preferredHeading)
    local curNodeX, curNodeY = nil, nil

    if type(navApi.getNodeById) == "function" then
        local startNode = navApi.getNodeById("vehicle", startNodeId)
        if type(startNode) == "table" then
            curNodeX, curNodeY = extractXY(startNode)
        end
    end

    local nextOpts = { excludeEmergency = true }
    for _ = 1, targetCount do
        local nextNode = navApi.getNextNode("vehicle", curId, prevId, curHeading, nextOpts)
        if type(nextNode) ~= "table" or nextNode.id == nil or nextNode.id == curId then
            break
        end
        local nx, ny = extractXY(nextNode)
        if nx == nil or ny == nil then
            break
        end

        if (curNodeX == nil or curNodeY == nil) and type(navApi.getNodeById) == "function" then
            local curNode = navApi.getNodeById("vehicle", curId)
            if type(curNode) == "table" then
                curNodeX, curNodeY = extractXY(curNode)
            end
        end

        local edgeLanes = tonumber(nextNode.edgeLanes) or tonumber(nextNode.lanes) or 1
        local isOneWay = (nextNode.oneWay == true or nextNode.oneWay == 1)
        local tlPhase = tonumber(nextNode.tl) or 0
        local wpX, wpY = nx, ny
        if curNodeX ~= nil and curNodeY ~= nil
            and GtasaTrafficData and type(GtasaTrafficData.computeRightLanePoint) == "function" then
            wpX, wpY = GtasaTrafficData.computeRightLanePoint(curNodeX, curNodeY, nx, ny, edgeLanes, isOneWay)
        end

        slice[#slice + 1] = {
            id = nextNode.id,
            nodeId = nextNode.id,
            x = wpX,
            y = wpY,
            z = tonumber(nextNode.z) or 0,
            speed = tonumber(nextNode.speed) or 1,
            lanes = edgeLanes,
            oneWay = isOneWay,
            tl = tlPhase,
        }

        if curNodeX ~= nil and curNodeY ~= nil then
            curHeading = computeHeading(nx - curNodeX, ny - curNodeY)
        end
        curNodeX = nx
        curNodeY = ny
        prevId = curId
        curId = nextNode.id
    end

    return slice
end

function M.decideCarjackReaction(angryDriverChance, randVal)
    local chance = tonumber(angryDriverChance)
    if not isFinite(chance) then
        chance = 0
    end
    chance = clamp(chance, 0, 1)

    if chance <= 0 then
        return "flee"
    end
    if chance >= 1 then
        return "fight_melee"
    end

    local r = tonumber(randVal)
    if not isFinite(r) then
        r = math.random()
    end
    if r < chance then
        return "fight_melee"
    end
    return "flee"
end

function M.shouldEndAngryMelee(state, driverX, driverY, targetX, targetY, targetAlive, nowMs)
    if type(state) ~= "table" then
        return true
    end
    if targetAlive ~= true then
        return true
    end

    local now = tonumber(nowMs)
    if isFinite(now) and type(state.expiresAt) == "number" and now >= state.expiresAt then
        return true
    end

    local dx = tonumber(driverX)
    local dy = tonumber(driverY)
    local tx = tonumber(targetX)
    local ty = tonumber(targetY)
    if not isFinite(dx) or not isFinite(dy) or not isFinite(tx) or not isFinite(ty) then
        return true
    end

    local maxDist = tonumber(state.maxDist)
    if not isFinite(maxDist) or maxDist <= 0 then
        maxDist = (GtasaTrafficData and GtasaTrafficData.ANGRY_MAX_DIST) or 45
    end

    if dist2D(dx, dy, tx, ty) > maxDist then
        return true
    end
    return false
end

function M.shouldPanicOnAlert(unitMode, unitX, unitY, threatX, threatY, radius)
    if unitMode ~= "cruise" and unitMode ~= "panic" then
        return false
    end
    local ux = tonumber(unitX)
    local uy = tonumber(unitY)
    local tx = tonumber(threatX)
    local ty = tonumber(threatY)
    local r = tonumber(radius)
    if not isFinite(ux) or not isFinite(uy) or not isFinite(tx) or not isFinite(ty) or not isFinite(r) or r < 0 then
        return false
    end
    return dist2D(ux, uy, tx, ty) <= r
end

function M.shouldEndVehiclePanic(unit, nowMs)
    if type(unit) ~= "table" or unit.mode ~= "panic" then
        return false
    end
    if not isFinite(unit.panicExpiresAt) then
        return false
    end
    local now = tonumber(nowMs)
    if not isFinite(now) then
        return false
    end
    return now >= unit.panicExpiresAt
end

function M.computePanicPreferredHeading(unitX, unitY, threatX, threatY, fallbackHeading)
    local ux = tonumber(unitX)
    local uy = tonumber(unitY)
    local tx = tonumber(threatX)
    local ty = tonumber(threatY)
    if isFinite(ux) and isFinite(uy) and isFinite(tx) and isFinite(ty) then
        if dist2D(ux, uy, tx, ty) > 0.5 then
            return computeHeading(ux - tx, uy - ty)
        end
    end
    return fallbackHeading
end

return M
