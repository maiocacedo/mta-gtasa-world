-- luacheck: globals GtasaPoolLogic GtasaMath
GtasaPoolLogic = GtasaPoolLogic or {}
local M = GtasaPoolLogic

local VALID_CATEGORIES = {
    traffic = true,
    peds = true,
    police = true,
}

local VALID_ENTITY_TYPES = {
    vehicle = "vehicles",
    ped = "peds",
}

local DEFAULT_Priorities = {
    traffic = 1,
    peds = 1,
    police = 10,
}

local function dist2D(x1, y1, x2, y2)
    if GtasaMath and type(GtasaMath.dist2D) == "function" then
        return GtasaMath.dist2D(x1, y1, x2, y2)
    end
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    return math.sqrt((dx * dx) + (dy * dy))
end

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function M.getSpatialClusters(playersPosList, radius)
    if type(playersPosList) ~= "table" then
        return {}
    end
    local r = tonumber(radius) or 200
    if not isFinite(r) or r <= 0 then
        r = 200
    end

    local clusters = {}
    for i = 1, #playersPosList do
        local entry = playersPosList[i]
        if type(entry) == "table" then
            local px = tonumber(entry.x)
            local py = tonumber(entry.y)
            local pz = tonumber(entry.z) or 0
            if isFinite(px) and isFinite(py) and isFinite(pz) then
                local matched = nil
                for cIdx = 1, #clusters do
                    local cl = clusters[cIdx]
                    if dist2D(px, py, cl.cx, cl.cy) <= r then
                        matched = cl
                        break
                    end
                    for pIdx = 1, #cl.players do
                        local member = cl.players[pIdx]
                        if dist2D(px, py, member.x, member.y) <= r then
                            matched = cl
                            break
                        end
                    end
                    if matched then
                        break
                    end
                end

                local record = {
                    id = entry.id ~= nil and entry.id or i,
                    player = entry.player,
                    x = px,
                    y = py,
                    z = pz,
                }

                if not matched then
                    local nextIdx = #clusters + 1
                    matched = {
                        id = "cluster_" .. tostring(nextIdx),
                        cx = px,
                        cy = py,
                        cz = pz,
                        players = { record },
                    }
                    clusters[nextIdx] = matched
                else
                    table.insert(matched.players, record)
                    local count = #matched.players
                    local sumX, sumY, sumZ = 0, 0, 0
                    for pIdx = 1, count do
                        local m = matched.players[pIdx]
                        sumX = sumX + m.x
                        sumY = sumY + m.y
                        sumZ = sumZ + m.z
                    end
                    matched.cx = sumX / count
                    matched.cy = sumY / count
                    matched.cz = sumZ / count
                end
            end
        end
    end

    return clusters
end

function M.createManager(opts)
    opts = opts or {}

    local maxVehicles = tonumber(opts.maxVehicles) or 70
    local maxPeds = tonumber(opts.maxPeds) or 100

    local catLimits = {
        vehicles = {
            traffic = 35,
            peds = 0,
            police = 12,
        },
        peds = {
            traffic = 35,
            peds = 35,
            police = 24,
        },
    }

    if type(opts.categoryLimits) == "table" then
        if type(opts.categoryLimits.vehicles) == "table" then
            for k, v in pairs(opts.categoryLimits.vehicles) do
                if catLimits.vehicles[k] ~= nil and type(v) == "number" then
                    catLimits.vehicles[k] = v
                end
            end
        end
        if type(opts.categoryLimits.peds) == "table" then
            for k, v in pairs(opts.categoryLimits.peds) do
                if catLimits.peds[k] ~= nil and type(v) == "number" then
                    catLimits.peds[k] = v
                end
            end
        end
    end

    local mgr = {}
    local seqCounter = 0

    -- byType[entityType][entityId] = { category, entityType, clusterId, entityId, priority, seq }
    local byType = {
        vehicle = {},
        ped = {},
    }

    -- clusterBuckets[clusterId][entityType] = array of reservation records
    local clusterBuckets = {}

    local function ensureClusterBucket(clusterId)
        local key = tostring(clusterId)
        if not clusterBuckets[key] then
            clusterBuckets[key] = {
                vehicle = {},
                ped = {},
            }
        end
        return clusterBuckets[key]
    end

    local function removeFromClusterList(list, entityId)
        for i = #list, 1, -1 do
            if list[i].entityId == entityId then
                table.remove(list, i)
                return true
            end
        end
        return false
    end

    local function countCategoryInList(list, category)
        local count = 0
        for i = 1, #list do
            if list[i].category == category then
                count = count + 1
            end
        end
        return count
    end

    function mgr.reserveSlot(category, entityType, clusterId, entityId, priority, owner)
        if type(category) ~= "string" or not VALID_CATEGORIES[category] then
            return false, {}
        end
        local pluralType = VALID_ENTITY_TYPES[entityType]
        if not pluralType then
            return false, {}
        end
        if clusterId == nil or clusterId == "" or entityId == nil or entityId == "" then
            return false, {}
        end

        local catMax = catLimits[pluralType][category] or 0
        if catMax <= 0 then
            return false, {}
        end

        local maxTotal = (pluralType == "vehicles") and maxVehicles or maxPeds
        if maxTotal <= 0 then
            return false, {}
        end

        local prio = tonumber(priority)
        if not isFinite(prio) then
            prio = DEFAULT_Priorities[category] or 1
        end

        local existing = byType[entityType][entityId]
        if existing then
            if existing.category == category then
                if owner ~= nil and existing.owner == nil then
                    existing.owner = owner
                end
                return true, {}
            end
            return false, {}
        end

        local bucket = ensureClusterBucket(clusterId)
        local list = bucket[entityType]
        local catCount = countCategoryInList(list, category)
        local evictedList = {}

        -- If own category is already at limit, check if there is a lower-priority entry in same category
        if catCount >= catMax then
            local victimIdx = nil
            local victimPrio = prio
            local victimSeq = math.huge
            for i = 1, #list do
                local item = list[i]
                if item.category == category and item.priority < prio then
                    if item.priority < victimPrio or (item.priority == victimPrio and item.seq < victimSeq) then
                        victimIdx = i
                        victimPrio = item.priority
                        victimSeq = item.seq
                    end
                end
            end
            if not victimIdx then
                return false, {}
            end
            local evicted = table.remove(list, victimIdx)
            byType[entityType][evicted.entityId] = nil
            table.insert(evictedList, {
                category = evicted.category,
                entityType = entityType,
                entityId = evicted.entityId,
            })
        else
            -- Evict lower-priority (FIFO) ONLY when the local cluster ceiling is reached (totalCount >= maxTotal)
            local totalCount = #list
            if totalCount >= maxTotal then
                local victimIdx = nil
                local victimPrio = prio
                local victimSeq = math.huge
                for i = 1, #list do
                    local item = list[i]
                    if item.priority < prio then
                        if item.priority < victimPrio or (item.priority == victimPrio and item.seq < victimSeq) then
                            victimIdx = i
                            victimPrio = item.priority
                            victimSeq = item.seq
                        end
                    end
                end

                if not victimIdx then
                    return false, {}
                end
                local evicted = table.remove(list, victimIdx)
                byType[entityType][evicted.entityId] = nil
                table.insert(evictedList, {
                    category = evicted.category,
                    entityType = entityType,
                    entityId = evicted.entityId,
                })
            end
        end

        seqCounter = seqCounter + 1
        local record = {
            category = category,
            entityType = entityType,
            clusterId = tostring(clusterId),
            entityId = entityId,
            priority = prio,
            seq = seqCounter,
            owner = owner,
        }
        table.insert(list, record)
        byType[entityType][entityId] = record
        return true, evictedList
    end

    function mgr.releaseSlot(category, entityType, entityId)
        if not VALID_ENTITY_TYPES[entityType] or entityId == nil then
            return false
        end
        local existing = byType[entityType][entityId]
        if not existing then
            return false
        end
        if category ~= nil and existing.category ~= category then
            return false
        end

        byType[entityType][entityId] = nil
        local bucket = clusterBuckets[existing.clusterId]
        if bucket and bucket[entityType] then
            removeFromClusterList(bucket[entityType], entityId)
        end
        return true
    end

    function mgr.releaseByOwner(owner)
        if owner == nil then
            return 0
        end
        local released = 0
        local entityTypes = { "vehicle", "ped" }
        for _, bucket in pairs(clusterBuckets) do
            for tIdx = 1, #entityTypes do
                local eType = entityTypes[tIdx]
                local list = bucket[eType]
                for i = #list, 1, -1 do
                    local rec = list[i]
                    if rec.owner == owner then
                        table.remove(list, i)
                        byType[eType][rec.entityId] = nil
                        released = released + 1
                    end
                end
            end
        end
        return released
    end

    function mgr.releaseByEntity(entityId)
        if entityId == nil then
            return false
        end
        local released = false
        local entityTypes = { "vehicle", "ped" }
        for tIdx = 1, #entityTypes do
            local eType = entityTypes[tIdx]
            local existing = byType[eType][entityId]
            if existing then
                byType[eType][entityId] = nil
                local bucket = clusterBuckets[existing.clusterId]
                if bucket and bucket[eType] then
                    removeFromClusterList(bucket[eType], entityId)
                end
                released = true
            end
        end
        return released
    end

    function mgr.getPoolUsage(clusterId)
        local vTraffic = 0
        local vPolice = 0
        local pTraffic = 0
        local pPeds = 0
        local pPolice = 0

        local function accumulateBucket(b)
            local vList = b.vehicle
            for i = 1, #vList do
                local cat = vList[i].category
                if cat == "traffic" then
                    vTraffic = vTraffic + 1
                elseif cat == "police" then
                    vPolice = vPolice + 1
                end
            end

            local pList = b.ped
            for i = 1, #pList do
                local cat = pList[i].category
                if cat == "traffic" then
                    pTraffic = pTraffic + 1
                elseif cat == "peds" then
                    pPeds = pPeds + 1
                elseif cat == "police" then
                    pPolice = pPolice + 1
                end
            end
        end

        if clusterId ~= nil and clusterId ~= "" then
            local bucket = clusterBuckets[tostring(clusterId)]
            if bucket then
                accumulateBucket(bucket)
            end
        else
            for _, bucket in pairs(clusterBuckets) do
                accumulateBucket(bucket)
            end
        end

        return {
            vehicles = {
                traffic = vTraffic,
                police = vPolice,
                total = vTraffic + vPolice,
                max = maxVehicles,
            },
            peds = {
                traffic = pTraffic,
                peds = pPeds,
                police = pPolice,
                total = pTraffic + pPeds + pPolice,
                max = maxPeds,
            },
        }
    end

    return mgr
end

return M
