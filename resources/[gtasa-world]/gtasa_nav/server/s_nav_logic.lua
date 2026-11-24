-- luacheck: globals GtasaNavLogic GtasaFallbackGraph
-- Modulo puro Lua 5.1.5 de grafo espacial 24x24, consultas por raio/anel e A* limitado
GtasaNavLogic = {}

local GRID_MIN = -3000.0
local GRID_CELL_SIZE = 250.0
local GRID_DIM = 24
local GRID_TOTAL_CELLS = GRID_DIM * GRID_DIM
local DEFAULT_MAX_STEPS = 200
local WRONG_WAY_COST_MULTIPLIER = 5.0
local NEAREST_Z_BAND = 6.0
local NEAREST_Z_WEIGHT = 4.0
local EDGE_Z_JUMP_THRESHOLD = 6.0
local EDGE_Z_JUMP_WEIGHT = 3.0
local MAX_PREFERRED_TURN_DEG = 115.0

local function trim(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function isFiniteNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function clampInt(val, low, high)
    if val < low then
        return low
    end
    if val > high then
        return high
    end
    return val
end

local function normalizeNodeType(nodeType)
    if type(nodeType) ~= "string" then
        return nil
    end
    local lower = string.lower(trim(nodeType))
    if lower == "vehicle" or lower == "v" or lower == "veh" or lower == "car" then
        return "vehicle"
    elseif lower == "ped" or lower == "p" or lower == "pedestrian" then
        return "ped"
    end
    return nil
end

local function cloneNode(node)
    if not node then
        return nil
    end
    local nbrs = {}
    for i = 1, #node.neighbors do
        nbrs[i] = node.neighbors[i]
    end
    local revNbrs = {}
    if node.reverseNeighbors then
        for i = 1, #node.reverseNeighbors do
            revNbrs[i] = node.reverseNeighbors[i]
        end
    end
    local edgeMetaCopy = nil
    if node.edgeMeta then
        edgeMetaCopy = {}
        for k, v in pairs(node.edgeMeta) do
            edgeMetaCopy[k] = {
                lanes = v.lanes,
                oneWay = v.oneWay,
                tl = v.tl,
            }
        end
    end
    return {
        id = node.id,
        type = node.type,
        kind = node.kind,
        x = node.x,
        y = node.y,
        z = node.z,
        lanes = node.lanes,
        speed = node.speed,
        flags = node.flags,
        neighbors = nbrs,
        reverseNeighbors = revNbrs,
        edgeMeta = edgeMetaCopy,
        cellX = node.cellX,
        cellY = node.cellY,
    }
end

local function normalizeAngleDeg(angle)
    local a = angle % 360.0
    if a < 0 then
        a = a + 360.0
    end
    return a
end

local function angleDiffDeg(a, b)
    local diff = (a - b) % 360.0
    if diff > 180.0 then
        diff = 360.0 - diff
    end
    return math.abs(diff)
end

local function dist2D(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    return math.sqrt(dx * dx + dy * dy)
end

function GtasaNavLogic.coordToCell(x, y)
    local nx = tonumber(x)
    local ny = tonumber(y)
    if not isFiniteNumber(nx) then
        nx = 0
    end
    if not isFiniteNumber(ny) then
        ny = 0
    end
    local gx = math.floor((nx - GRID_MIN) / GRID_CELL_SIZE) + 1
    local gy = math.floor((ny - GRID_MIN) / GRID_CELL_SIZE) + 1
    return clampInt(gx, 1, GRID_DIM), clampInt(gy, 1, GRID_DIM)
end

local function createEmptyGrid()
    local grid = {}
    for gy = 1, GRID_DIM do
        local row = {}
        for gx = 1, GRID_DIM do
            row[gx] = {}
        end
        grid[gy] = row
    end
    return grid
end

local function splitLineFields(line)
    local fields = {}
    local count = 0
    local pos = 1
    while true do
        local commaPos = string.find(line, ",", pos, true)
        if not commaPos then
            count = count + 1
            fields[count] = string.sub(line, pos)
            break
        end
        count = count + 1
        fields[count] = string.sub(line, pos, commaPos - 1)
        pos = commaPos + 1
    end
    return fields
end

local function parseNeighborsList(rawStr)
    local out = {}
    if type(rawStr) ~= "string" or rawStr == "" then
        return out
    end
    for token in string.gmatch(rawStr, "[^;]+") do
        local t = trim(token)
        if t ~= "" then
            if string.find(t, ":", 1, true) then
                local idStr, lanesStr, oneWayStr, tlStr = string.match(
                    t, "^(-?%d+):(%d+):([01]):([012])$"
                )
                if not idStr then
                    return nil
                end
                local num = tonumber(idStr)
                local edgeLanes = tonumber(lanesStr)
                local oneWayNum = tonumber(oneWayStr)
                local tlNum = tonumber(tlStr)
                if not isFiniteNumber(num) or math.floor(num) ~= num
                    or not isFiniteNumber(edgeLanes) or edgeLanes < 1 then
                    return nil
                end
                table.insert(out, {
                    id = num,
                    meta = {
                        lanes = math.max(1, math.floor(edgeLanes)),
                        oneWay = (oneWayNum == 1),
                        tl = tlNum,
                    },
                })
            else
                local num = tonumber(t)
                if not isFiniteNumber(num) or math.floor(num) ~= num then
                    return nil
                end
                table.insert(out, {
                    id = num,
                    meta = nil,
                })
            end
        end
    end
    return out
end

function GtasaNavLogic.parseGraph(content, sourceName)
    if type(content) ~= "string" then
        return nil, "content must be a string"
    end

    local cleaned = string.gsub(content, "^\239\187\191", "")
    local headerSeen = false
    local nodesById = {
        vehicle = {},
        ped = {},
    }
    local orderedIds = {
        vehicle = {},
        ped = {},
    }

    for rawLine in string.gmatch(cleaned, "[^\r\n]+") do
        local line = trim(rawLine)
        if line ~= "" and string.sub(line, 1, 1) ~= "#" and string.sub(line, 1, 2) ~= "--" then
            if not headerSeen then
                if line ~= "GTASANAV 1" then
                    return nil, "invalid header: expected 'GTASANAV 1'"
                end
                headerSeen = true
            else
                local fields = splitLineFields(line)
                if #fields < 8 or #fields > 9 then
                    return nil, "invalid field count in line: " .. line
                end

                local kindChar = trim(fields[1])
                local nodeType
                if kindChar == "V" then
                    nodeType = "vehicle"
                elseif kindChar == "P" then
                    nodeType = "ped"
                else
                    return nil, "invalid node kind: " .. tostring(kindChar)
                end

                local id = tonumber(fields[2])
                local x = tonumber(fields[3])
                local y = tonumber(fields[4])
                local z = tonumber(fields[5])
                local lanes = tonumber(fields[6])
                local speed = tonumber(fields[7])
                local flags = tonumber(fields[8])
                local rawNeighbors = parseNeighborsList(fields[9] or "")

                if not isFiniteNumber(id) or math.floor(id) ~= id
                    or not isFiniteNumber(x) or not isFiniteNumber(y) or not isFiniteNumber(z)
                    or not isFiniteNumber(lanes) or not isFiniteNumber(speed) or not isFiniteNumber(flags)
                    or not rawNeighbors then
                    return nil, "invalid numeric fields in line: " .. line
                end

                local gx, gy = GtasaNavLogic.coordToCell(x, y)
                local typeMap = nodesById[nodeType]
                if not typeMap[id] then
                    table.insert(orderedIds[nodeType], id)
                end
                typeMap[id] = {
                    id = id,
                    type = nodeType,
                    kind = kindChar,
                    x = x,
                    y = y,
                    z = z,
                    lanes = math.max(1, math.floor(lanes)),
                    speed = math.max(1, math.floor(speed)),
                    flags = math.floor(flags),
                    rawNeighbors = rawNeighbors,
                    neighbors = {},
                    reverseNeighbors = {},
                    edgeMeta = {},
                    cellX = gx,
                    cellY = gy,
                }
            end
        end
    end

    if not headerSeen then
        return nil, "missing GTASANAV 1 header"
    end

    local vehCount = #orderedIds.vehicle
    local pedCount = #orderedIds.ped
    if vehCount == 0 or pedCount == 0 then
        return nil, "graph requires both vehicle and ped nodes (V="
            .. tostring(vehCount) .. ", P=" .. tostring(pedCount) .. ")"
    end

    local grid = {
        vehicle = createEmptyGrid(),
        ped = createEmptyGrid(),
    }
    local occupiedCellsSet = {}
    local activeCells = 0

    local nodeTypes = { "vehicle", "ped" }
    for tIdx = 1, #nodeTypes do
        local nType = nodeTypes[tIdx]
        local typeMap = nodesById[nType]
        local idList = orderedIds[nType]
        table.sort(idList)

        for i = 1, #idList do
            local nid = idList[i]
            local node = typeMap[nid]
            local seenNbr = {}
            local validNbrs = {}
            local edgeMeta = {}
            for j = 1, #node.rawNeighbors do
                local entry = node.rawNeighbors[j]
                local targetId = entry.id
                if targetId ~= nid and typeMap[targetId] ~= nil and not seenNbr[targetId] then
                    seenNbr[targetId] = true
                    table.insert(validNbrs, targetId)
                    if entry.meta then
                        edgeMeta[targetId] = entry.meta
                    end
                end
            end
            node.neighbors = validNbrs
            node.edgeMeta = edgeMeta
            node.seenNbr = seenNbr
            node.rawNeighbors = nil

            table.insert(grid[nType][node.cellY][node.cellX], node)
            local cellKey = (node.cellY - 1) * GRID_DIM + node.cellX
            if not occupiedCellsSet[cellKey] then
                occupiedCellsSet[cellKey] = true
                activeCells = activeCells + 1
            end
        end
    end

    local vehMap = nodesById.vehicle
    local vehIds = orderedIds.vehicle
    for i = 1, #vehIds do
        local aid = vehIds[i]
        local nodeA = vehMap[aid]
        for j = 1, #nodeA.neighbors do
            local bid = nodeA.neighbors[j]
            local nodeB = vehMap[bid]
            if nodeB and not nodeB.seenNbr[aid] then
                table.insert(nodeB.reverseNeighbors, aid)
            end
        end
    end
    for tIdx = 1, #nodeTypes do
        local nType = nodeTypes[tIdx]
        local typeMap = nodesById[nType]
        local idList = orderedIds[nType]
        for i = 1, #idList do
            typeMap[idList[i]].seenNbr = nil
        end
    end

    return {
        loaded = true,
        source = sourceName or "file",
        nodesById = nodesById,
        grid = grid,
        stats = {
            vehicleNodes = vehCount,
            pedNodes = pedCount,
            cells = GRID_TOTAL_CELLS,
            activeCells = activeCells,
            source = sourceName or "file",
        },
    }, nil
end

function GtasaNavLogic.loadFallback(fallbackModule)
    local fb = fallbackModule or _G.GtasaFallbackGraph
    local text = nil
    if type(fb) == "string" then
        text = fb
    elseif type(fb) == "table" then
        if type(fb.getText) == "function" then
            text = fb.getText()
        elseif type(fb.DATA) == "string" then
            text = fb.DATA
        end
    end
    return GtasaNavLogic.parseGraph(text, "fallback")
end

function GtasaNavLogic.isLoaded(graph)
    return type(graph) == "table" and graph.loaded == true
end

function GtasaNavLogic.getStats(graph)
    if not GtasaNavLogic.isLoaded(graph) then
        return {
            vehicleNodes = 0,
            pedNodes = 0,
            cells = GRID_TOTAL_CELLS,
            activeCells = 0,
            source = "none",
        }
    end
    return {
        vehicleNodes = graph.stats.vehicleNodes,
        pedNodes = graph.stats.pedNodes,
        cells = graph.stats.cells,
        activeCells = graph.stats.activeCells,
        source = graph.stats.source,
    }
end

function GtasaNavLogic.getNodeById(graph, nodeType, nodeId)
    if not GtasaNavLogic.isLoaded(graph) then
        return nil
    end
    if type(nodeType) == "number" and nodeId == nil then
        local directId = nodeType
        local found = graph.nodesById.vehicle[directId] or graph.nodesById.ped[directId]
        return cloneNode(found)
    end
    local normType = normalizeNodeType(nodeType)
    local id = tonumber(nodeId)
    if not normType or not id then
        return nil
    end
    return cloneNode(graph.nodesById[normType][id])
end

local function isBetterNearestCandidate(score, dz, nodeId, bestNode, bestScore, bestDz)
    if not bestNode then
        return true
    end
    if score < bestScore - 1e-6 then
        return true
    end
    if math.abs(score - bestScore) <= 1e-6 then
        if dz < bestDz - 1e-6 then
            return true
        end
        if math.abs(dz - bestDz) <= 1e-6 and nodeId < bestNode.id then
            return true
        end
    end
    return false
end

function GtasaNavLogic.findNearestNode(graph, nodeType, x, y, z, maxRadius)
    if not GtasaNavLogic.isLoaded(graph) then
        return nil
    end
    local normType = normalizeNodeType(nodeType)
    local qx = tonumber(x)
    local qy = tonumber(y)
    local qz = tonumber(z)
    if not normType or not isFiniteNumber(qx) or not isFiniteNumber(qy) then
        return nil
    end
    if z ~= nil and not isFiniteNumber(qz) then
        return nil
    end

    local radius = tonumber(maxRadius) or 300.0
    if not isFiniteNumber(radius) or radius < 0 then
        return nil
    end

    local minGX, minGY = GtasaNavLogic.coordToCell(qx - radius, qy - radius)
    local maxGX, maxGY = GtasaNavLogic.coordToCell(qx + radius, qy + radius)
    local typeGrid = graph.grid[normType]

    if qz == nil then
        local bestNode = nil
        local bestDist2D = radius + 1.0
        for gy = minGY, maxGY do
            local row = typeGrid[gy]
            for gx = minGX, maxGX do
                local cellNodes = row[gx]
                for i = 1, #cellNodes do
                    local node = cellNodes[i]
                    local d2 = dist2D(qx, qy, node.x, node.y)
                    if d2 <= radius then
                        if d2 < bestDist2D - 1e-6
                            or (math.abs(d2 - bestDist2D) <= 1e-6 and bestNode and node.id < bestNode.id) then
                            bestDist2D = d2
                            bestNode = node
                        end
                    end
                end
            end
        end
        return cloneNode(bestNode)
    end

    local bestBandNode = nil
    local bestBandScore = math.huge
    local bestBandDz = math.huge
    local bestAnyNode = nil
    local bestAnyScore = math.huge
    local bestAnyDz = math.huge

    for gy = minGY, maxGY do
        local row = typeGrid[gy]
        for gx = minGX, maxGX do
            local cellNodes = row[gx]
            for i = 1, #cellNodes do
                local node = cellNodes[i]
                local d2 = dist2D(qx, qy, node.x, node.y)
                if d2 <= radius then
                    local dz = math.abs((node.z or 0.0) - qz)
                    local score = d2 + (dz * NEAREST_Z_WEIGHT)
                    if dz <= NEAREST_Z_BAND
                        and isBetterNearestCandidate(score, dz, node.id, bestBandNode, bestBandScore, bestBandDz) then
                        bestBandNode = node
                        bestBandScore = score
                        bestBandDz = dz
                    end
                    if isBetterNearestCandidate(score, dz, node.id, bestAnyNode, bestAnyScore, bestAnyDz) then
                        bestAnyNode = node
                        bestAnyScore = score
                        bestAnyDz = dz
                    end
                end
            end
        end
    end

    return cloneNode(bestBandNode or bestAnyNode)
end

function GtasaNavLogic.getNodesInRing(graph, nodeType, x, y, _z, minRadius, maxRadius, limit)
    if not GtasaNavLogic.isLoaded(graph) then
        return {}
    end
    local normType = normalizeNodeType(nodeType)
    local qx = tonumber(x)
    local qy = tonumber(y)
    if not normType or not isFiniteNumber(qx) or not isFiniteNumber(qy) then
        return {}
    end

    local rawMin = tonumber(minRadius) or 0.0
    local rawMax = tonumber(maxRadius) or 0.0
    if not isFiniteNumber(rawMin) or not isFiniteNumber(rawMax) then
        return {}
    end
    local rMin = math.max(0.0, rawMin)
    local rMax = rawMax
    if rMax < rMin or rMax < 0.0 then
        return {}
    end

    local maxItems = nil
    if limit ~= nil then
        local limNum = tonumber(limit) or 0
        if not isFiniteNumber(limNum) then
            return {}
        end
        maxItems = math.floor(limNum)
        if maxItems <= 0 then
            return {}
        end
    end

    local minGX, minGY = GtasaNavLogic.coordToCell(qx - rMax, qy - rMax)
    local maxGX, maxGY = GtasaNavLogic.coordToCell(qx + rMax, qy + rMax)
    local typeGrid = graph.grid[normType]
    local candidates = {}
    local rMinSq = rMin * rMin
    local rMaxSq = rMax * rMax

    for gy = minGY, maxGY do
        local row = typeGrid[gy]
        for gx = minGX, maxGX do
            local cellNodes = row[gx]
            for i = 1, #cellNodes do
                local node = cellNodes[i]
                local dx = node.x - qx
                local dy = node.y - qy
                local distSq = dx * dx + dy * dy
                if distSq >= rMinSq and distSq <= rMaxSq then
                    candidates[#candidates + 1] = { node = node, distSq = distSq }
                end
            end
        end
    end

    table.sort(candidates, function(a, b)
        if a.distSq ~= b.distSq then
            return a.distSq < b.distSq
        end
        return a.node.id < b.node.id
    end)

    local count = #candidates
    if maxItems and maxItems < count then
        count = maxItems
    end

    local result = {}
    for i = 1, count do
        result[i] = cloneNode(candidates[i].node)
    end
    return result
end

local function attachEdgeMeta(outNode, curNode)
    if not outNode then
        return nil
    end
    local meta = curNode and curNode.edgeMeta and curNode.edgeMeta[outNode.id]
    if meta then
        outNode.edgeLanes = meta.lanes
        outNode.oneWay = meta.oneWay
        outNode.tl = meta.tl
    else
        outNode.edgeLanes = outNode.lanes
        outNode.oneWay = false
        outNode.tl = 0
    end
    return outNode
end

-- Uses official MTA:SA rz heading convention (getElementRotation):
-- 0 deg = North (0, +1), 90 deg = West (-1, 0), 180 deg = South (0, -1), 270 deg = East (+1, 0).
-- Formula: heading = (math.deg(math.atan2(-dx, dy)) + 360) % 360
function GtasaNavLogic.getNextNode(graph, nodeType, currentNodeId, prevNodeId, preferredHeading, opts)
    if not GtasaNavLogic.isLoaded(graph) then
        return nil
    end
    local normType = normalizeNodeType(nodeType)
    local curId = tonumber(currentNodeId)
    if not normType or not isFiniteNumber(curId) then
        return nil
    end

    local typeMap = graph.nodesById[normType]
    local curNode = typeMap[curId]
    if not curNode or #curNode.neighbors == 0 then
        return nil
    end

    local prevId = tonumber(prevNodeId)
    local allNeighbors = {}
    local nonPrevNeighbors = {}

    for i = 1, #curNode.neighbors do
        local nbrId = curNode.neighbors[i]
        local nbrNode = typeMap[nbrId]
        if nbrNode then
            table.insert(allNeighbors, nbrNode)
            if prevId == nil or nbrId ~= prevId then
                table.insert(nonPrevNeighbors, nbrNode)
            end
        end
    end

    if #allNeighbors == 0 then
        return nil
    end

    local pool = (#nonPrevNeighbors > 0) and nonPrevNeighbors or allNeighbors
    local excludeEmergency = (opts == true)
        or (type(opts) == "table" and (opts.excludeEmergency == true or opts.normalOnly == true))
    if excludeEmergency then
        local normalPool = {}
        for i = 1, #pool do
            if (pool[i].flags or 0) == 0 then
                normalPool[#normalPool + 1] = pool[i]
            end
        end
        if #normalPool > 0 then
            pool = normalPool
        end
    end

    local heading = tonumber(preferredHeading)

    if isFiniteNumber(heading) then
        local targetAngle = normalizeAngleDeg(heading)
        local bestAlignedNode = nil
        local bestAlignedDiff = math.huge
        local bestAnyNode = pool[1]
        local bestAnyDiff = math.huge
        for i = 1, #pool do
            local cand = pool[i]
            local dx = cand.x - curNode.x
            local dy = cand.y - curNode.y
            local bearing = (math.deg(math.atan2(-dx, dy)) + 360.0) % 360.0
            local diff = angleDiffDeg(bearing, targetAngle)
            if diff <= MAX_PREFERRED_TURN_DEG then
                if not bestAlignedNode
                    or diff < bestAlignedDiff - 1e-6
                    or (math.abs(diff - bestAlignedDiff) <= 1e-6 and cand.id < bestAlignedNode.id) then
                    bestAlignedDiff = diff
                    bestAlignedNode = cand
                end
            end
            if diff < bestAnyDiff - 1e-6
                or (math.abs(diff - bestAnyDiff) <= 1e-6 and cand.id < bestAnyNode.id) then
                bestAnyDiff = diff
                bestAnyNode = cand
            end
        end
        return attachEdgeMeta(cloneNode(bestAlignedNode or bestAnyNode), curNode)
    end

    return attachEdgeMeta(cloneNode(pool[1]), curNode)
end

local function reconstructPath(cameFrom, targetId)
    local rev = {}
    local curr = targetId
    while curr ~= nil do
        rev[#rev + 1] = curr
        curr = cameFrom[curr]
    end
    local path = {}
    for i = #rev, 1, -1 do
        path[#path + 1] = rev[i]
    end
    return path
end

function GtasaNavLogic.findPath(graph, nodeType, startNodeId, goalNodeId, maxSteps, allowWrongWay)
    if not GtasaNavLogic.isLoaded(graph) then
        return {}
    end
    local normType = normalizeNodeType(nodeType)
    local startId = tonumber(startNodeId)
    local goalId = tonumber(goalNodeId)
    if not normType or not isFiniteNumber(startId) or not isFiniteNumber(goalId) then
        return {}
    end

    local typeMap = graph.nodesById[normType]
    local startNode = typeMap[startId]
    local goalNode = typeMap[goalId]
    if not startNode or not goalNode then
        return {}
    end

    if startId == goalId then
        return { startId }
    end

    local stepLimit = DEFAULT_MAX_STEPS
    if maxSteps ~= nil then
        local rawSteps = tonumber(maxSteps) or 0
        if not isFiniteNumber(rawSteps) then
            return {}
        end
        stepLimit = math.floor(rawSteps)
    end
    if stepLimit <= 0 then
        return {}
    end

    local closed = {}
    local cameFrom = {}
    local startDist = dist2D(startNode.x, startNode.y, goalNode.x, goalNode.y)
    local gScore = { [startId] = 0.0 }
    local fScore = { [startId] = startDist }
    local bestPartialId = nil
    local bestPartialDist = startDist

    -- Indexed binary Min-Heap (O(log N) push, decrease-key, pop)
    local heap = { startId }
    local heapPos = { [startId] = 1 }
    local heapSize = 1

    local function heapLess(idA, idB)
        local fA = fScore[idA] or math.huge
        local fB = fScore[idB] or math.huge
        if fA ~= fB then
            return fA < fB
        end
        return idA < idB
    end

    local function heapSiftUp(idx)
        local id = heap[idx]
        while idx > 1 do
            local parentIdx = math.floor(idx / 2)
            local parentId = heap[parentIdx]
            if heapLess(id, parentId) then
                heap[idx] = parentId
                heapPos[parentId] = idx
                idx = parentIdx
            else
                break
            end
        end
        heap[idx] = id
        heapPos[id] = idx
    end

    local function heapSiftDown(idx)
        local id = heap[idx]
        while true do
            local left = idx * 2
            if left > heapSize then
                break
            end
            local smallest = left
            local right = left + 1
            if right <= heapSize and heapLess(heap[right], heap[left]) then
                smallest = right
            end
            local smallestId = heap[smallest]
            if heapLess(smallestId, id) then
                heap[idx] = smallestId
                heapPos[smallestId] = idx
                idx = smallest
            else
                break
            end
        end
        heap[idx] = id
        heapPos[id] = idx
    end

    local function heapPushOrDecrease(id)
        local pos = heapPos[id]
        if pos then
            heapSiftUp(pos)
        else
            heapSize = heapSize + 1
            heap[heapSize] = id
            heapPos[id] = heapSize
            heapSiftUp(heapSize)
        end
    end

    local function heapPop()
        local topId = heap[1]
        local lastId = heap[heapSize]
        heap[heapSize] = nil
        heapPos[topId] = nil
        heapSize = heapSize - 1
        if heapSize > 0 then
            heap[1] = lastId
            heapPos[lastId] = 1
            heapSiftDown(1)
        end
        return topId
    end

    local expansions = 0

    while heapSize > 0 do
        local bestId = heapPop()

        if bestId == goalId then
            return reconstructPath(cameFrom, goalId)
        end

        local curNode = typeMap[bestId]
        if bestId ~= startId and curNode then
            local hDist = dist2D(curNode.x, curNode.y, goalNode.x, goalNode.y)
            if hDist < bestPartialDist
                or (bestPartialId ~= nil and hDist == bestPartialDist and bestId < bestPartialId) then
                bestPartialDist = hDist
                bestPartialId = bestId
            end
        end

        closed[bestId] = true

        expansions = expansions + 1
        if expansions > stepLimit then
            break
        end

        local curG = gScore[bestId] or 0.0
        for i = 1, #curNode.neighbors do
            local nbrId = curNode.neighbors[i]
            if not closed[nbrId] then
                local nbrNode = typeMap[nbrId]
                if nbrNode then
                    local edgeDz = math.abs((nbrNode.z or 0.0) - (curNode.z or 0.0))
                    local zPenalty = (edgeDz > EDGE_Z_JUMP_THRESHOLD) and (edgeDz * EDGE_Z_JUMP_WEIGHT) or 0.0
                    local tentativeG = curG + dist2D(curNode.x, curNode.y, nbrNode.x, nbrNode.y) + zPenalty
                    local prevG = gScore[nbrId]
                    if prevG == nil or tentativeG < prevG - 1e-6 then
                        cameFrom[nbrId] = bestId
                        gScore[nbrId] = tentativeG
                        fScore[nbrId] = tentativeG + dist2D(nbrNode.x, nbrNode.y, goalNode.x, goalNode.y)
                        heapPushOrDecrease(nbrId)
                    end
                end
            end
        end
        if allowWrongWay == true and curNode.reverseNeighbors then
            for i = 1, #curNode.reverseNeighbors do
                local revId = curNode.reverseNeighbors[i]
                if not closed[revId] then
                    local revNode = typeMap[revId]
                    if revNode then
                        local edgeDz = math.abs((revNode.z or 0.0) - (curNode.z or 0.0))
                        local zPenalty = (edgeDz > EDGE_Z_JUMP_THRESHOLD) and (edgeDz * EDGE_Z_JUMP_WEIGHT) or 0.0
                        local stepDist = dist2D(curNode.x, curNode.y, revNode.x, revNode.y)
                        local tentativeG = curG + (stepDist * WRONG_WAY_COST_MULTIPLIER) + zPenalty
                        local prevG = gScore[revId]
                        if prevG == nil or tentativeG < prevG - 1e-6 then
                            cameFrom[revId] = bestId
                            gScore[revId] = tentativeG
                            fScore[revId] = tentativeG + dist2D(revNode.x, revNode.y, goalNode.x, goalNode.y)
                            heapPushOrDecrease(revId)
                        end
                    end
                end
            end
        end
    end

    if bestPartialId ~= nil and bestPartialId ~= startId and bestPartialDist < startDist then
        return reconstructPath(cameFrom, bestPartialId)
    end
    return {}
end

return GtasaNavLogic
