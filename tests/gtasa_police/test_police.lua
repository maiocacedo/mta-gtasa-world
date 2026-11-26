-- luacheck: globals describe it beforeEach afterEach assert_eq assert_neq assert_true assert_false
-- luacheck: globals assert_nil assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource exports source client localPlayer
-- luacheck: globals createElement createPed createVehicle destroyElement isElement getElementType getElementsByType
-- luacheck: globals getProjectileType
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementInterior setElementInterior getElementDimension setElementDimension
-- luacheck: globals getElementVelocity setElementVelocity getElementModel setElementModel
-- luacheck: globals getElementSyncer setElementSyncer
-- luacheck: globals isPedDead killPed warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle
-- luacheck: globals getPedOccupiedVehicleSeat getVehicleOccupants getVehicleOccupant
-- luacheck: globals getPlayerWantedLevel setPlayerWantedLevel
-- luacheck: globals toggleVehicleRespawn getVehicleMaxPassengers
-- luacheck: globals getElementHealth setElementHealth isVehicleBlown getElementData setElementData
-- luacheck: globals giveWeapon takeAllWeapons getPedWeapon getPedWeaponSlot setPedWeaponSlot getPedTotalAmmo
-- luacheck: globals setPedDoingGangDriveby isPedDoingGangDriveby setVehicleTurretPosition getVehicleTurretPosition
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerEvent triggerClientEvent triggerServerEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals isElementSyncer setPedControlState setPedAnalogControlState setPedAimTarget
-- luacheck: globals isLineOfSightClear processLineOfSight
-- luacheck: globals GtasaPoliceData GtasaPoliceLogic GtasaPoolLogic GtasaPoliceClient
-- luacheck: globals setVehicleEngineState getPedControlState
-- luacheck: globals getWantedLevel setWantedLevel addCrime clearWantedLevel
-- luacheck: globals isPolicePed isPoliceVehicle getActivePoliceCount
-- Strict Lua 5.1.5 TDD Suite for gtasa_police

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
    mock.installGlobals()
end

local POLICE_DIR = "resources/[gtasa-world]/gtasa_police/"
local DATA_PATH = POLICE_DIR .. "shared/g_police_data.lua"
local LOGIC_PATH = POLICE_DIR .. "server/s_police_logic.lua"
local MAIN_PATH = POLICE_DIR .. "server/s_main.lua"
local CLIENT_PATH = POLICE_DIR .. "client/c_police_sync.lua"
local CORE_POOL_PATH = "resources/[gtasa-world]/gtasa_core/server/s_pool_logic.lua"

local function loadDataModule()
    GtasaPoliceData = nil
    return dofile(DATA_PATH)
end

local function loadLogicModule()
    local data = loadDataModule()
    GtasaPoliceLogic = nil
    local logic = dofile(LOGIC_PATH)
    return data, logic
end

local function buildRingGraph(cx, cy, count, radius)
    radius = radius or 120
    local nodesById = {}
    local ordered = {}
    -- Central anchor node near player for A* pathfinding
    local centerNode = {
        id = 999,
        type = "vehicle",
        x = cx,
        y = cy,
        z = 13.5,
        lanes = 2,
        speed = 2,
        flags = 0,
        neighbors = {},
    }
    nodesById[999] = centerNode
    ordered[#ordered + 1] = centerNode

    for i = 1, count do
        local angle = (i - 1) * (2 * math.pi / count)
        local nx = cx + math.cos(angle) * radius
        local ny = cy + math.sin(angle) * radius
        local nextId = (i % count) + 1
        local prevId = ((i - 2) % count) + 1
        local node = {
            id = i,
            type = "vehicle",
            x = nx,
            y = ny,
            z = 13.5,
            lanes = 2,
            speed = 2,
            flags = 0,
            neighbors = { nextId, prevId, 999 },
        }
        nodesById[i] = node
        ordered[#ordered + 1] = node
        centerNode.neighbors[#centerNode.neighbors + 1] = i
    end
    return nodesById, ordered
end

local function installMocks(opts)
    opts = opts or {}
    local cfg = {
        enable_army_rhino = (opts.enable_army_rhino ~= false),
    }

    local poolMgr = nil
    if opts.useRealPool then
        GtasaPoolLogic = nil
        local PoolLogic = dofile(CORE_POOL_PATH)
        poolMgr = PoolLogic.createManager({
            maxVehicles = opts.maxVehicles or 10,
            maxPeds = opts.maxPeds or 20,
        })
    end

    local reserveCalls = {}
    local releaseCalls = {}
    local evictEvents = {}
    local findPathCalls = {}
    local findPathCoordsCalls = {}
    local poolVehSlots = {}
    local poolPedSlots = {}

    local function countMap(t)
        local c = 0
        for _ in pairs(t) do
            c = c + 1
        end
        return c
    end

    mock.registerExport("gtasa_core", "getConfig", function(key, defaultVal)
        if cfg[key] ~= nil then
            return cfg[key]
        end
        return defaultVal
    end)

    mock.registerExport("gtasa_core", "getRegionAt", function(x, y, _z)
        if opts.forcedRegion then
            return opts.forcedRegion
        end
        if x <= -1100 and y >= -1200 and y <= 1600 then
            return "SF"
        end
        if x >= 800 and y >= 650 then
            return "LV"
        end
        if x >= 0 and x <= 3000 and y >= -2900 and y <= -600 then
            return "LS"
        end
        return "COUNTRYSIDE"
    end)

    mock.registerExport("gtasa_core", "getSpatialClusters", function(players, radius)
        local list = players or getElementsByType("player")
        local r = radius or 200
        local clusters = {}
        for i = 1, #list do
            local p = list[i]
            if isElement(p) then
                local px, py, pz = getElementPosition(p)
                local matched = nil
                for c = 1, #clusters do
                    local cl = clusters[c]
                    local dx = px - cl.cx
                    local dy = py - cl.cy
                    if math.sqrt(dx * dx + dy * dy) <= r then
                        matched = cl
                        break
                    end
                end
                local rec = { id = p, player = p, x = px, y = py, z = pz }
                if not matched then
                    clusters[#clusters + 1] = {
                        id = "cluster_" .. tostring(#clusters + 1),
                        cx = px,
                        cy = py,
                        cz = pz,
                        players = { rec },
                    }
                else
                    matched.players[#matched.players + 1] = rec
                    local sx, sy, sz = 0, 0, 0
                    for k = 1, #matched.players do
                        sx = sx + matched.players[k].x
                        sy = sy + matched.players[k].y
                        sz = sz + matched.players[k].z
                    end
                    matched.cx = sx / #matched.players
                    matched.cy = sy / #matched.players
                    matched.cz = sz / #matched.players
                end
            end
        end
        return clusters
    end)

    addEvent("gtasa:onPoolEvictRequest", false)
    addEventHandler("gtasa:onPoolEvictRequest", root, function(cat, ids)
        evictEvents[#evictEvents + 1] = { category = cat, entityIds = ids }
    end)

    mock.registerExport("gtasa_core", "reserveSlot", function(category, entityType, clusterId, entityId, priority)
        reserveCalls[#reserveCalls + 1] = {
            category = category,
            entityType = entityType,
            clusterId = clusterId,
            entityId = entityId,
            priority = priority,
        }
        if poolMgr then
            local granted, evictedList = poolMgr.reserveSlot(category, entityType, clusterId, entityId, priority)
            if granted and type(evictedList) == "table" and #evictedList > 0 then
                local byCat = {}
                for i = 1, #evictedList do
                    local ev = evictedList[i]
                    byCat[ev.category] = byCat[ev.category] or {}
                    table.insert(byCat[ev.category], ev.entityId)
                end
                for cat, ids in pairs(byCat) do
                    triggerEvent("gtasa:onPoolEvictRequest", resourceRoot, cat, ids)
                end
            end
            return granted, evictedList
        end
        if entityType == "vehicle" then
            poolVehSlots[entityId] = { category = category, clusterId = clusterId, priority = priority }
            return true, {}
        elseif entityType == "ped" then
            poolPedSlots[entityId] = { category = category, clusterId = clusterId, priority = priority }
            return true, {}
        end
        return false, {}
    end)

    mock.registerExport("gtasa_core", "releaseSlot", function(category, entityType, entityId)
        releaseCalls[#releaseCalls + 1] = {
            category = category,
            entityType = entityType,
            entityId = entityId,
        }
        if poolMgr then
            return poolMgr.releaseSlot(category, entityType, entityId)
        end
        if entityType == "vehicle" and poolVehSlots[entityId] then
            poolVehSlots[entityId] = nil
            return true
        elseif entityType == "ped" and poolPedSlots[entityId] then
            poolPedSlots[entityId] = nil
            return true
        end
        return false
    end)

    local centerX = opts.centerX or 2495
    local centerY = opts.centerY or -1688
    local nodesById, orderedNodes = buildRingGraph(centerX, centerY, opts.nodeCount or 24, opts.ringRadius or 120)

    if type(opts.extraRings) == "table" then
        local idBase = 2000
        for rIdx = 1, #opts.extraRings do
            local ring = opts.extraRings[rIdx]
            local count = ring.count or 16
            local rad = ring.radius or 120
            local cId = idBase + 999
            local centerNode = {
                id = cId,
                type = "vehicle",
                x = ring.cx,
                y = ring.cy,
                z = ring.cz or 13.5,
                lanes = 2,
                speed = 2,
                flags = 0,
                neighbors = {},
            }
            nodesById[cId] = centerNode
            orderedNodes[#orderedNodes + 1] = centerNode
            for i = 1, count do
                local angle = (i - 1) * (2 * math.pi / count)
                local nid = idBase + i
                local nextId = idBase + ((i % count) + 1)
                local prevId = idBase + (((i - 2) % count) + 1)
                local node = {
                    id = nid,
                    type = "vehicle",
                    x = ring.cx + math.cos(angle) * rad,
                    y = ring.cy + math.sin(angle) * rad,
                    z = ring.cz or 13.5,
                    lanes = 2,
                    speed = 2,
                    flags = 0,
                    neighbors = { nextId, prevId, cId },
                }
                nodesById[nid] = node
                orderedNodes[#orderedNodes + 1] = node
                centerNode.neighbors[#centerNode.neighbors + 1] = nid
            end
            idBase = idBase + 1000
        end
    end

    mock.registerExport("gtasa_nav", "getNodeById", function(_nodeType, nodeId)
        return nodesById[nodeId]
    end)

    mock.registerExport("gtasa_nav", "getNextNode", function(_nodeType, currentNodeId, prevNodeId, preferredHeading)
        local cur = nodesById[currentNodeId]
        if not cur or type(cur.neighbors) ~= "table" or #cur.neighbors == 0 then
            return nil
        end
        local pool = {}
        local all = {}
        for i = 1, #cur.neighbors do
            local nbr = nodesById[cur.neighbors[i]]
            if nbr then
                all[#all + 1] = nbr
                if prevNodeId == nil or nbr.id ~= prevNodeId then
                    pool[#pool + 1] = nbr
                end
            end
        end
        if #all == 0 then
            return nil
        end
        local list = (#pool > 0) and pool or all
        if type(preferredHeading) == "number" then
            local best = list[1]
            local bestDiff = math.huge
            for i = 1, #list do
                local cand = list[i]
                local bearing = (math.deg(math.atan2(-(cand.x - cur.x), cand.y - cur.y)) + 360) % 360
                local diff = math.abs(((bearing - preferredHeading + 180) % 360) - 180)
                if diff < bestDiff then
                    bestDiff = diff
                    best = cand
                end
            end
            return { id = best.id, x = best.x, y = best.y, z = best.z }
        end
        local picked = list[1]
        return { id = picked.id, x = picked.x, y = picked.y, z = picked.z }
    end)

    mock.registerExport("gtasa_nav", "getNodesInRing", function(_nodeType, x, y, _z, minR, maxR, limit)
        local out = {}
        for i = 1, #orderedNodes do
            local n = orderedNodes[i]
            local d = math.sqrt((n.x - x) ^ 2 + (n.y - y) ^ 2)
            if d >= minR and d <= maxR then
                out[#out + 1] = n
                if limit and #out >= limit then
                    break
                end
            end
        end
        return out
    end)

    mock.registerExport("gtasa_nav", "findNearestNode", function(_nodeType, x, y, _z, maxRadius)
        local best, bestD = nil, (maxRadius or 300) + 1
        for i = 1, #orderedNodes do
            local n = orderedNodes[i]
            local d = math.sqrt((n.x - x) ^ 2 + (n.y - y) ^ 2)
            if d < bestD then
                bestD = d
                best = n
            end
        end
        return best
    end)

    mock.registerExport("gtasa_nav", "findPath", function(nodeType, startId, goalId, maxSteps, allowWrongWay)
        findPathCalls[#findPathCalls + 1] = {
            nodeType = nodeType,
            startId = startId,
            goalId = goalId,
            maxSteps = maxSteps,
            allowWrongWay = allowWrongWay,
        }
        if nodesById[startId] and nodesById[goalId] then
            if startId == goalId then
                return { startId }
            end
            return { startId, goalId }
        end
        return {}
    end)

    local env = nil
    if not opts.legacyNavMock then
        mock.registerExport("gtasa_nav", "findPathCoords", function(nodeType, startId, goalId, maxSteps, allowWrongWay)
            findPathCoordsCalls[#findPathCoordsCalls + 1] = {
                nodeType = nodeType,
                startId = startId,
                goalId = goalId,
                maxSteps = maxSteps,
                allowWrongWay = allowWrongWay,
            }
            if nodesById[startId] and nodesById[goalId] then
                local sNode = nodesById[startId]
                if startId == goalId or (env and env.returnPartialPath == true) then
                    return { { id = sNode.id, x = sNode.x, y = sNode.y, z = sNode.z } }
                end
                local gNode = nodesById[goalId]
                return {
                    { id = sNode.id, x = sNode.x, y = sNode.y, z = sNode.z },
                    { id = gNode.id, x = gNode.x, y = gNode.y, z = gNode.z },
                }
            end
            return {}
        end)
    end

    env = {
        cfg = cfg,
        poolMgr = poolMgr,
        reserveCalls = reserveCalls,
        releaseCalls = releaseCalls,
        evictEvents = evictEvents,
        findPathCalls = findPathCalls,
        findPathCoordsCalls = findPathCoordsCalls,
        returnPartialPath = (opts.returnPartialPath == true),
        countVehSlots = function()
            if poolMgr then
                return poolMgr.getPoolUsage().vehicles.police
            end
            return countMap(poolVehSlots)
        end,
        countPedSlots = function()
            if poolMgr then
                return poolMgr.getPoolUsage().peds.police
            end
            return countMap(poolPedSlots)
        end,
    }
    return env
end

local function loadServerMain()
    GtasaPoliceData = nil
    GtasaPoliceLogic = nil
    dofile(DATA_PATH)
    dofile(LOGIC_PATH)
    dofile(MAIN_PATH)
end

-- ============================================================================
-- 1. Pure Logic & Shared Data Tests
-- ============================================================================
describe("gtasa_police :: shared data & pure logic", function()
    it("escalates crimes with minStars, counters, and respects per-crime cooldowns", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()

        -- 1-star crimes & cooldowns
        local stars, changed = Logic.addCrime(st, "p1", "public_shooting", 1000)
        assert_eq(stars, 1)
        assert_true(changed)

        -- Within 8000ms cooldown -> ignored
        local s2, c2 = Logic.addCrime(st, "p1", "public_shooting", 5000)
        assert_eq(s2, 1)
        assert_false(c2)

        -- Carjacking and ped_assault also give min 1 star
        local sCj, cCj = Logic.addCrime(st, "p2", "carjacking", 1000)
        assert_eq(sCj, 1)
        assert_true(cCj)
        local sPa, cPa = Logic.addCrime(st, "p3", "ped_assault", 1000)
        assert_eq(sPa, 1)
        assert_true(cPa)

        -- Store robberies: restaurant -> 2*, ammu_nation -> 3*
        local sRest, cRest = Logic.addCrime(st, "p4", "rob_restaurant", 1000)
        assert_eq(sRest, 2)
        assert_true(cRest)
        local sAmmu, cAmmu = Logic.addCrime(st, "p5", "rob_ammu_nation", 1000)
        assert_eq(sAmmu, 3)
        assert_true(cAmmu)

        -- kill_civilian: 1st & 2nd -> 2*, 3rd -> 3* (respecting 2000ms cooldown)
        local sc1 = Logic.addCrime(st, "p6", "kill_civilian", 1000)
        assert_eq(sc1, 2)
        local scCd, chCd = Logic.addCrime(st, "p6", "kill_civilian", 2000) -- still in 2s cooldown
        assert_eq(scCd, 2)
        assert_false(chCd)
        local sc2 = Logic.addCrime(st, "p6", "kill_civilian", 3500)
        assert_eq(sc2, 2)
        local sc3, ch3 = Logic.addCrime(st, "p6", "kill_civilian", 6000)
        assert_eq(sc3, 3)
        assert_true(ch3)

        -- explosion: 2*, then +1* if already >= 2* up to 4* (6000ms cooldown)
        local se1 = Logic.addCrime(st, "p7", "explosion", 1000)
        assert_eq(se1, 2)
        local se2, ce2 = Logic.addCrime(st, "p7", "explosion", 8000)
        assert_eq(se2, 3)
        assert_true(ce2)
        local se3 = Logic.addCrime(st, "p7", "explosion", 15000)
        assert_eq(se3, 4)
        local se4, ce4 = Logic.addCrime(st, "p7", "explosion", 22000)
        assert_eq(se4, 4)
        assert_false(ce4)
    end)

    it("escalates kill_police (+1* per 3 cops) and destroy_police_vehicle (+1* per 2 vehs) up to 6*", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()

        -- 1st & 2nd cop kills -> 3*
        local s1 = Logic.addCrime(st, "copkiller", "kill_police", 1000)
        assert_eq(s1, 3)
        local s2 = Logic.addCrime(st, "copkiller", "kill_police", 2500)
        assert_eq(s2, 3)
        -- 3rd cop kill -> 4*
        local s3, c3 = Logic.addCrime(st, "copkiller", "kill_police", 4000)
        assert_eq(s3, 4)
        assert_true(c3)
        -- 4th & 5th -> 4*, 6th -> 5*
        Logic.addCrime(st, "copkiller", "kill_police", 5500)
        Logic.addCrime(st, "copkiller", "kill_police", 7000)
        local s6 = Logic.addCrime(st, "copkiller", "kill_police", 8500)
        assert_eq(s6, 5)
        -- 7th, 8th, 9th -> 6*
        Logic.addCrime(st, "copkiller", "kill_police", 10000)
        Logic.addCrime(st, "copkiller", "kill_police", 11500)
        local s9 = Logic.addCrime(st, "copkiller", "kill_police", 13000)
        assert_eq(s9, 6)
        -- 12th stays capped at 6*
        Logic.addCrime(st, "copkiller", "kill_police", 14500)
        Logic.addCrime(st, "copkiller", "kill_police", 16000)
        local s12, c12 = Logic.addCrime(st, "copkiller", "kill_police", 17500)
        assert_eq(s12, 6)
        assert_false(c12)

        -- destroy_police_vehicle: 1->3*, 2->4*, 4->5*, 6->6*
        assert_eq(Logic.addCrime(st, "vehkiller", "destroy_police_vehicle", 1000), 3)
        assert_eq(Logic.addCrime(st, "vehkiller", "destroy_police_vehicle", 2500), 4)
        assert_eq(Logic.addCrime(st, "vehkiller", "destroy_police_vehicle", 4000), 4)
        assert_eq(Logic.addCrime(st, "vehkiller", "destroy_police_vehicle", 5500), 5)
        assert_eq(Logic.addCrime(st, "vehkiller", "destroy_police_vehicle", 7000), 5)
        assert_eq(Logic.addCrime(st, "vehkiller", "destroy_police_vehicle", 8500), 6)
    end)

    it("validates setWantedLevel integer range 0..6 and clears state at 0", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()

        local okBad1 = Logic.setWantedLevel(st, "p1", -1, 1000)
        assert_false(okBad1)
        local okBad2 = Logic.setWantedLevel(st, "p1", 7, 1000)
        assert_false(okBad2)
        local okBad3 = Logic.setWantedLevel(st, "p1", 2.5, 1000)
        assert_false(okBad3)

        local okGood, stars = Logic.setWantedLevel(st, "p1", 4, 1000)
        assert_true(okGood)
        assert_eq(stars, 4)
        assert_eq(Logic.getWantedLevel(st, "p1"), 4)

        local okClear, clearedStars = Logic.setWantedLevel(st, "p1", 0, 2000)
        assert_true(okClear)
        assert_eq(clearedStars, 0)
        assert_eq(Logic.getWantedLevel(st, "p1"), 0)
        assert_nil(st.players["p1"])
    end)

    it("computes vehicle speed km/h using official MTA factor 180", function()
        local _, Logic = loadLogicModule()
        assert_near(Logic.computeVehicleSpeedKmh(0, 0, 0), 0, 1e-6)
        assert_near(Logic.computeVehicleSpeedKmh(0.1, 0, 0), 18.0, 1e-6)
        assert_near(Logic.computeVehicleSpeedKmh(0.3, 0.4, 0), 90.0, 1e-6)
    end)

    it("returns accurate escalation profiles 1..6 across regions and enable_army_rhino toggle", function()
        local _, Logic = loadLogicModule()

        local p1LS = Logic.getEscalationProfile(1, "LS", true)
        assert_eq(p1LS.maxVehicles, 2)
        assert_eq(p1LS.pedsPerVeh, 2)
        assert_eq(p1LS.vehicleModels, { 596 })
        assert_eq(p1LS.pedSkin, 280)
        assert_eq(p1LS.weapons, { 3, 22 })

        local p1SF = Logic.getEscalationProfile(1, "SF", true)
        assert_eq(p1SF.vehicleModels, { 597 })
        assert_eq(p1SF.pedSkin, 281)

        local p1LV = Logic.getEscalationProfile(1, "LV", true)
        assert_eq(p1LV.vehicleModels, { 598 })
        assert_eq(p1LV.pedSkin, 282)

        local p1CS = Logic.getEscalationProfile(1, "COUNTRYSIDE", true)
        assert_eq(p1CS.vehicleModels, { 599 })
        assert_eq(p1CS.pedSkin, 283)

        local p2 = Logic.getEscalationProfile(2, "LS", true)
        assert_eq(p2.maxVehicles, 3)
        assert_eq(p2.weapons, { 22, 25 })

        local p3 = Logic.getEscalationProfile(3, "LS", true)
        assert_eq(p3.maxVehicles, 4)
        assert_true(p3.intercept)
        assert_eq(p3.weapons, { 25, 29 })

        local p4 = Logic.getEscalationProfile(4, "LS", true)
        assert_eq(p4.maxVehicles, 5)
        assert_eq(p4.pedSkin, 285)
        assert_eq(p4.vehicleModels, { 427, 596 })
        assert_eq(p4.weapons, { 29, 31 })

        local p5 = Logic.getEscalationProfile(5, "SF", true)
        assert_eq(p5.maxVehicles, 6)
        assert_eq(p5.pedSkin, 286)
        assert_eq(p5.vehicleModels, { 490 })
        assert_eq(p5.weapons, { 31, 29 })

        local p6WithRhino = Logic.getEscalationProfile(6, "LV", true)
        assert_eq(p6WithRhino.maxVehicles, 7)
        assert_eq(p6WithRhino.pedSkin, 287)
        assert_eq(p6WithRhino.weapons, { 29, 31 })
        assert_eq(p6WithRhino.vehicleModels, { 470, 433, 432 })

        local p6NoRhino = Logic.getEscalationProfile(6, "LV", false)
        assert_eq(p6NoRhino.maxVehicles, 7)
        assert_eq(p6NoRhino.vehicleModels, { 470, 433 })
    end)

    it("propagates accomplice wanted stars on vehicle enter and on occupant crime", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()

        Logic.setWantedLevel(st, "driverA", 3, 1000)
        local elevated, newStars = Logic.applyVehicleAccompliceOnEnter(st, "passB", { "driverA" }, 2000)
        assert_true(elevated)
        assert_eq(newStars, 3)
        assert_eq(Logic.getWantedLevel(st, "passB"), 3)

        -- Passenger commits crime bumping to 4* -> propagates to driverA and innocent passC
        Logic.setWantedLevel(st, "passB", 4, 3000)
        local affected = Logic.propagateCrimeToVehicleOccupants(st, "passB", { "driverA", "passB", "passC" }, 3000)
        assert_eq(#affected, 2)
        assert_eq(Logic.getWantedLevel(st, "driverA"), 4)
        assert_eq(Logic.getWantedLevel(st, "passC"), 4)
    end)

    it("normalizes angles to [-180, 180] and detects flipped vehicles accurately (355 deg upright, 200 deg flipped)",
        function()
            local Data = loadDataModule()
            assert_nil(Data.BUSTED_MAX_DIST)
            assert_nil(Data.BUSTED_DURATION_MS)
            assert_nil(Data.BAIL_PER_STAR)

            assert_near(Data.normalizeAngle180(0), 0, 1e-6)
            assert_near(Data.normalizeAngle180(355), -5, 1e-6)
            assert_near(Data.normalizeAngle180(200), -160, 1e-6)
            assert_near(Data.normalizeAngle180(-10), -10, 1e-6)

            -- rx=355 (-5 deg) is upright! rx=200 (-160 deg) is flipped!
            assert_false(Data.isVehicleFlipped(355, 2))
            assert_false(Data.isVehicleFlipped(10, 350))
            assert_true(Data.isVehicleFlipped(200, 0))
            assert_true(Data.isVehicleFlipped(0, 175))
            assert_true(Data.isVehicleFlipped(0, 240))
        end
    )

    it("computes dismount lateral/longitudinal transforms per seat (0..3) without overlapping vehicle hull", function()
        local Data = loadDataModule()
        -- Vehicle at (100, 200, 10) facing North (rz = 0: Fwd=(0,1), Right=(1,0)), target at (100, 220)
        local x0, y0, z0, h0 = Data.computeDismountTransform(100, 200, 10, 0, 0, 100, 220)
        local x1, y1, z1, h1 = Data.computeDismountTransform(100, 200, 10, 0, 1, 100, 220)
        local x2, y2, z2, _ = Data.computeDismountTransform(100, 200, 10, 0, 2, 100, 220)
        local x3, y3, z3, _ = Data.computeDismountTransform(100, 200, 10, 0, 3, 100, 220)

        -- Seat 0 (front-left): x = 100 - 1.9, y = 200 + 0.45, z = 10.30
        assert_near(x0, 98.1, 1e-4)
        assert_near(y0, 200.45, 1e-4)
        assert_near(z0, 10.30, 1e-4)
        assert_true(h0 >= 0 and h0 < 360)

        -- Seat 1 (front-right): x = 100 + 1.9, y = 200 + 0.45, z = 10.30
        assert_near(x1, 101.9, 1e-4)
        assert_near(y1, 200.45, 1e-4)
        assert_near(z1, 10.30, 1e-4)
        assert_true(h1 >= 0 and h1 < 360)

        -- Seat 2 (rear-left) & Seat 3 (rear-right): y = 200 - 0.85
        assert_near(x2, 98.1, 1e-4)
        assert_near(y2, 199.15, 1e-4)
        assert_near(z2, 10.30, 1e-4)
        assert_near(x3, 101.9, 1e-4)
        assert_near(y3, 199.15, 1e-4)
        assert_near(z3, 10.30, 1e-4)
    end)

    it("evaluates shouldUnitDismount and shouldUnitReboard for foot/slow/fast target, flipped cruiser, and Rhino",
        function()
            local _, Logic = loadLogicModule()

            -- Rhino (432) NEVER dismounts or reboards
            assert_false(Logic.shouldUnitDismount(432, 5.0, 0.0, false, 0.0, false))
            assert_false(Logic.shouldUnitDismount(432, 5.0, 0.0, false, 0.0, true))
            assert_false(Logic.shouldUnitReboard(432, 80.0, 1000, 10000))

            -- Flipped cruiser dismounts when speed < 5.0 km/h even if far from target
            assert_true(Logic.shouldUnitDismount(596, 90.0, 2.0, true, 80.0, true))
            assert_false(Logic.shouldUnitDismount(596, 90.0, 12.0, true, 80.0, true))

            -- Foot target <= 22m and cruiser speed <= 28 km/h -> dismounts
            assert_true(Logic.shouldUnitDismount(596, 18.0, 20.0, false, 0.0, false))
            assert_false(Logic.shouldUnitDismount(596, 25.0, 10.0, false, 0.0, false))
            assert_false(Logic.shouldUnitDismount(596, 15.0, 35.0, false, 0.0, false))

            -- Target in vehicle: dismounts only if targetSpeedKmh < 10.0 km/h
            assert_true(Logic.shouldUnitDismount(596, 16.0, 15.0, true, 6.0, false))
            assert_false(Logic.shouldUnitDismount(596, 16.0, 15.0, true, 14.0, false))

            -- Reboard: requires >= 4500ms cooldown AND dist > 42.0m
            assert_false(Logic.shouldUnitReboard(596, 60.0, 1000, 4000)) -- only 3000ms (< 4500ms)
            assert_false(Logic.shouldUnitReboard(596, 35.0, 1000, 6000)) -- dist <= 42m
            assert_true(Logic.shouldUnitReboard(596, 48.0, 1000, 5600))
        end
    )

    it("computes predictive pursuit lead (22..65m), close RAM (<=22m), and predictive PIT (<=14m)", function()
        local Data = loadDataModule()

        -- Lead point at 30m: target at (100, 130) moving North (vty = 0.2 -> 36 km/h)
        local leadX, leadY, leadMode = Data.computePursuitTargetPoint(100, 100, 0, 0, 0.25, 100, 130, 0, 0, 0.2)
        assert_eq(leadMode, "lead")
        assert_near(leadX, 100, 1e-4)
        assert_true(leadY > 131.0, "predictive lead point must project ahead of moving target")

        -- Close predictive RAM at 20m (<= 22m, target >= 8 km/h): projects ahead of moving target
        local ramX, ramY, ramMode = Data.computePursuitTargetPoint(100, 100, 0, 0, 0.3, 100, 120, 270, 0.2, 0)
        assert_eq(ramMode, "ram")
        assert_true(ramX > 100.5, "close RAM must project ahead of laterally moving target")
        assert_near(ramY, 120, 1e-4)

        -- Rear-quarter predictive PIT at <= 14m: cruiser at (101.5, 100) chasing target at (100, 108) both facing North
        local pitX, pitY, pitMode = Data.computePursuitTargetPoint(101.5, 100, 0, 0, 0.3, 100, 108, 0, 0, 0.25)
        assert_eq(pitMode, "pit")
        -- d ~ 8.14m, speedC = 54 km/h (15 m/s -> denom 18) -> dtLead 0.30s -> predY = 108 + 12.5*0.3 = 111.75
        -- Cruiser is on target's right side (+X), so PIT aims at rear (-0.9Y) and right (+0.25X)
        assert_near(pitX, 100.25, 1e-4)
        assert_near(pitY, 110.85, 1e-4)
    end)

    it("computes scaled spread, oscillating drive-by aim point, and simultaneous shooter cap (2..6)", function()
        local Data = loadDataModule()

        -- Spread: 0.8 + 0.04 * dist (x1.5 if targetInVeh)
        assert_near(Data.computeScaledSpread(10, false), 1.2, 1e-6)
        assert_near(Data.computeScaledSpread(10, true), 1.8, 1e-6)
        assert_near(Data.computeScaledSpread(25, false), 1.8, 1e-6)
        assert_near(Data.computeScaledSpread(25, true), 2.7, 1e-6)

        -- Shooter cap: min(6, max(2, stars + 1))
        assert_eq(Data.getMaxSimultaneousShooters(1), 2)
        assert_eq(Data.getMaxSimultaneousShooters(2), 3)
        assert_eq(Data.getMaxSimultaneousShooters(3), 4)
        assert_eq(Data.getMaxSimultaneousShooters(4), 5)
        assert_eq(Data.getMaxSimultaneousShooters(5), 6)
        assert_eq(Data.getMaxSimultaneousShooters(6), 6)

        -- Drive-by aim point oscillates around target proportionally to spreadRadius
        local ax1, ay1, az1 = Data.computeDrivebyAimPoint(100, 200, 10, 1, 500, 1.35)
        local ax2, ay2, _ = Data.computeDrivebyAimPoint(100, 200, 10, 1, 500, 2.70)
        assert_true(math.abs(ax1 - 100) <= 1.36 and math.abs(ay1 - 200) <= 1.36)
        assert_true(az1 >= 9.89 and az1 <= 10.81)
        assert_near(ax2 - 100, (ax1 - 100) * 2.0, 1e-4)
        assert_near(ay2 - 200, (ay1 - 200) * 2.0, 1e-4)
    end)

    it("computes Rhino turret yaw/pitch in radians with 0..360 tilt normalization, step clamping, and pitch bounds",
        function()
            local Data = loadDataModule()

            -- Target due West (90 deg MTA) of Rhino at (100, 100, 10) facing North (rz = 0), distance 30m:
            -- First tick from curYaw = 0 clamps to 18 deg (0.314159 rad) with aimErrorDeg = 72 deg
            local yaw1, pitch1, err1, dist1 = Data.computeRhinoTurretAngles(
                100, 100, 10,
                355, 0, 0, -- rx = 355 deg -> normalized to -5 deg (NOT +355!)
                70, 100, 10,
                0, 0, 18.0
            )
            assert_near(yaw1, math.rad(18.0), 1e-4)
            assert_near(err1, 72.0, 1e-4)
            assert_near(dist1, 30.0, 1e-4)
            -- Because rx = 355 -> -5 deg nose down, pitch compensation raises pitch (> 0, not clamped to -0.20!)
            assert_true(pitch1 > 0.0 and pitch1 <= 0.45)

            -- Extreme high/low targets clamp pitch within [-0.20, 0.45]
            local _, pitchHigh = Data.computeRhinoTurretAngles(100, 100, 10, 0, 0, 0, 100, 120, 50, 0, 0, 18.0)
            local _, pitchLow = Data.computeRhinoTurretAngles(100, 100, 50, 0, 0, 0, 100, 120, 10, 0, 0, 18.0)
            assert_near(pitchHigh, 0.45, 1e-4)
            assert_near(pitchLow, -0.20, 1e-4)
        end
    )

    it("computes police obstacle avoidance (lateral contour, 1350ms reverse after 1400ms stuck, ramming preserved)",
        function()
            local Data = loadDataModule()

            -- Center hit + right hit -> contour left (+0.85)
            local avLeft = Data.computePoliceObstacleAvoidance(0.0, 125.0, true, false, true, 60.0, 0, false, 0, false)
            assert_eq(avLeft.mode, "avoid")
            assert_near(avLeft.steer, 0.85, 1e-4)
            assert_near(avLeft.targetKmh, 48.0, 1e-4)

            -- Center hit + left hit -> contour right (-0.85)
            local avRight = Data.computePoliceObstacleAvoidance(0.0, 125.0, true, true, false, 60.0, 0, false, 0, false)
            assert_eq(avRight.mode, "avoid")
            assert_near(avRight.steer, -0.85, 1e-4)

            -- Stuck >= 1400ms at speed < 3.5 km/h -> triggers 1350ms reverse maneuver
            local avRev = Data.computePoliceObstacleAvoidance(0.2, 125.0, true, true, false, 1.0, 1450, false, 0, false)
            assert_eq(avRev.mode, "reverse")
            assert_true(avRev.startReverse)
            assert_near(avRev.steer, 0.9, 1e-4)

            -- Free center in close ramming -> preserves full baseSteer and baseTargetKmh without feeler deflection
            local avRam = Data.computePoliceObstacleAvoidance(0.1, 140.0, false, true, false, 110.0, 0, false, 0, true)
            assert_eq(avRam.mode, "drive")
            assert_near(avRam.steer, 0.1, 1e-4)
            assert_near(avRam.targetKmh, 140.0, 1e-4)
        end
    )

    it("[W2-2] exposes GTA IV hysteresis, search zone, cooldown, and perception constants", function()
        local Data = loadDataModule()
        assert_eq(Data.SPAWN_MIN_RADIUS, 90)
        assert_eq(Data.SPAWN_MAX_RADIUS, 170)
        assert_eq(Data.DESPAWN_RADIUS, 300)
        assert_eq(Data.COOLDOWN_DESPAWN_RADIUS, 420)
        assert_eq(Data.SEARCH_SPAWN_MIN_PLAYER_DIST, 110)
        assert_eq(Data.SEARCH_SPAWN_MAX_PLAYER_DIST, 250)
        assert_eq(Data.COOLDOWN_SCOUT_MAX_UNITS, 1)
        assert_eq(Data.COOLDOWN_SCOUT_MIN_DIST, 160)
        assert_eq(Data.COOLDOWN_SCOUT_MAX_DIST, 230)
        assert_eq(Data.COOLDOWN_SCOUT_MIN_PLAYER_DIST, 140)
        assert_eq(Data.COOLDOWN_SCOUT_MAX_PLAYER_DIST, 250)
        assert_eq(Data.SEARCH_ZONE_RADIUS, { [1] = 220, [2] = 260, [3] = 320, [4] = 380, [5] = 420, [6] = 450 })
        assert_eq(Data.SEARCH_TIMEOUT_MS, {
            [1] = 25000, [2] = 30000, [3] = 35000, [4] = 40000, [5] = 45000, [6] = 45000,
        })
        assert_eq(Data.COOLDOWN_MS, {
            [1] = 20000, [2] = 30000, [3] = 40000, [4] = 50000, [5] = 60000, [6] = 70000,
        })
        assert_eq(Data.ACTIVE_TO_SEARCH_MS, 3000)
        assert_eq(Data.ARRIVAL_GRACE_MS, 10000)
        assert_near(Data.LKP_EXTRAPOLATION_SEC, 2.5, 1e-6)
        assert_near(Data.LKP_EXTRAPOLATION_MAX_DIST, 45.0, 1e-6)
        assert_near(Data.SEARCH_NODE_REACH_DIST, 18.0, 1e-6)
        assert_near(Data.SEARCH_NODE_MIN_UNIT_SPACING, 40.0, 1e-6)
        assert_near(Data.VISION_CONE_HALF_ANGLE_DEG, 60.0, 1e-6)
        assert_near(Data.VISION_RANGE_NORMAL, 75.0, 1e-6)
        assert_near(Data.VISION_RANGE_STEALTH, 40.0, 1e-6)
        assert_near(Data.AUDIO_RANGE_QUIET, 16.0, 1e-6)
        assert_near(Data.AUDIO_RANGE_LOUD, 35.0, 1e-6)
        assert_near(Data.AWARENESS_GRACE_DIST, 25.0, 1e-6)
        assert_eq(Data.AWARENESS_GRACE_MS, 500)
        assert_near(Data.POLICE_DETECTION_RADIUS, 75.0, 1e-6)
        assert_near(Data.MAX_LOS_DISTANCE, 120.0, 1e-6)
    end)

    it("[W2-2] runs 3-phase GTA IV FSM (ACTIVE_PURSUIT -> SEARCH -> COOLDOWN -> ESCAPED full clearance)", function()
        local Data, Logic = loadLogicModule()
        local st = Logic.createState()

        -- 1) New crime / star rise sets ACTIVE_PURSUIT with 10s arrival grace and LKP
        Logic.setWantedLevel(st, "p1", 3, 1000, { x = 100, y = 200, z = 13.5, vx = 10, vy = 0 })
        local lkpX, lkpY, lkpZ, lkvX, lkvY = Logic.getLastKnownPosition(st, "p1")
        assert_near(lkpX, 100, 1e-4)
        assert_near(lkpY, 200, 1e-4)
        assert_near(lkpZ, 13.5, 1e-4)
        assert_near(lkvX, 10, 1e-4)
        assert_near(lkvY, 0, 1e-4)

        -- During 10s arrival grace (even without LOS), remains ACTIVE_PURSUIT
        local c0, s0, st0 = Logic.updatePursuitPhase(st, "p1", false, 100, 200, 10999)
        assert_false(c0)
        assert_eq(s0, 3)
        assert_eq(st0.phase, "ACTIVE_PURSUIT")

        -- Positive LOS resets lastSeenMs; losing LOS takes >3000ms after grace to enter SEARCH
        local _, _, stSight = Logic.updatePursuitPhase(st, "p1", true, 120, 200, 11000, 11000)
        assert_eq(stSight.phase, "ACTIVE_PURSUIT")
        local _, _, stWait3s = Logic.updatePursuitPhase(st, "p1", false, 120, 200, 14000)
        assert_eq(stWait3s.phase, "ACTIVE_PURSUIT", "exact 3000ms boundary stays ACTIVE_PURSUIT")

        local _, _, stSearch = Logic.updatePursuitPhase(st, "p1", false, 120, 200, 14001)
        assert_eq(stSearch.phase, "SEARCH")
        assert_near(stSearch.searchCenterX, 120, 1e-4)
        assert_near(stSearch.searchCenterY, 200, 1e-4)
        assert_eq(stSearch.searchRadius, Data.SEARCH_ZONE_RADIUS[3])
        assert_eq(stSearch.searchRadius, 320)
        assert_nil(stSearch.remainingDist, "orphan remainingDist field must be removed")

        -- 2) Exiting Search Zone (> 320m from LKP at x=120) without LOS transitions SEARCH -> COOLDOWN
        local cCd1, sCd1, stCd1 = Logic.updatePursuitPhase(st, "p1", false, 460, 200, 15001)
        assert_false(cCd1)
        assert_eq(sCd1, 3)
        assert_eq(stCd1.phase, "COOLDOWN")
        assert_eq(stCd1.remainingSec, 40)

        -- Re-entering old Search Zone in COOLDOWN without LOS must NOT revert to SEARCH
        local cCd2, sCd2, stCd2 = Logic.updatePursuitPhase(st, "p1", false, 125, 200, 35001)
        assert_false(cCd2)
        assert_eq(sCd2, 3)
        assert_eq(stCd2.phase, "COOLDOWN")
        assert_eq(stCd2.remainingSec, 20)

        -- Completing COOLDOWN_MS[3] (40s) clears ALL 3 stars at once (3* -> 0*, ESCAPED)
        local cleared, finalStars, stEsc = Logic.updatePursuitPhase(st, "p1", false, 125, 200, 55001)
        assert_true(cleared)
        assert_eq(finalStars, 0)
        assert_eq(stEsc.phase, "ESCAPED")
        assert_nil(st.players["p1"])

        -- 3) Staying inside Search Zone unseen until SEARCH_TIMEOUT_MS[1] (25s) transitions SEARCH -> COOLDOWN,
        --    and cooldownRate = 1.75 accelerates COOLDOWN_MS[1] (20s) cleanly
        Logic.setWantedLevel(st, "p2", 1, 1000, { x = 0, y = 0, z = 10, vx = 0, vy = 0 })
        local _, _, p2Search = Logic.updatePursuitPhase(st, "p2", false, 0, 0, 11000)
        assert_eq(p2Search.phase, "SEARCH")
        local _, _, p2StillSearch = Logic.updatePursuitPhase(st, "p2", false, 10, 0, 35999)
        assert_eq(p2StillSearch.phase, "SEARCH")
        local _, _, p2TimeoutCd = Logic.updatePursuitPhase(st, "p2", false, 10, 0, 36000)
        assert_eq(p2TimeoutCd.phase, "COOLDOWN")

        -- 10s at 1.75x = 17.5s effective (< 20s), then 2s at 1.75x = 21.0s >= 20s -> ESCAPED
        local cBoost1, sBoost1, stBoost1 = Logic.updatePursuitPhase(
            st, "p2", false, 10, 0, 46000, nil, { cooldownRate = 1.75, cooldownBoosted = true }
        )
        assert_false(cBoost1)
        assert_eq(sBoost1, 1)
        assert_true(stBoost1.cooldownBoosted)
        local cBoost2, sBoost2, stBoost2 = Logic.updatePursuitPhase(
            st, "p2", false, 10, 0, 48000, nil, { cooldownRate = 1.75, cooldownBoosted = true }
        )
        assert_true(cBoost2)
        assert_eq(sBoost2, 0)
        assert_eq(stBoost2.phase, "ESCAPED")

        -- 4) Coop isolation: Player A in ACTIVE_PURSUIT does not stop Player B from escaping COOLDOWN
        Logic.setWantedLevel(st, "coopA", 4, 1000, { x = 0, y = 0, z = 10 })
        Logic.setWantedLevel(st, "coopB", 4, 1000, { x = 0, y = 0, z = 10 })
        Logic.updatePursuitPhase(st, "coopA", true, 5, 0, 12000, 12000)
        Logic.updatePursuitPhase(st, "coopB", false, 0, 0, 12000) -- SEARCH
        Logic.updatePursuitPhase(st, "coopB", false, 400, 0, 13000) -- COOLDOWN (50s for 4*)
        local _, aStars, aStatus = Logic.updatePursuitPhase(st, "coopA", true, 10, 0, 63000, 63000)
        local bCleared, bStars, bStatus = Logic.updatePursuitPhase(st, "coopB", false, 400, 0, 63000)
        assert_eq(aStars, 4)
        assert_eq(aStatus.phase, "ACTIVE_PURSUIT")
        assert_true(bCleared)
        assert_eq(bStars, 0)
        assert_eq(bStatus.phase, "ESCAPED")

        -- 5) New crime refreshes LKP and re-enters ACTIVE_PURSUIT, resetting 10s grace ONLY when stars increase
        Logic.setWantedLevel(st, "p3", 2, 1000, { x = 0, y = 0, z = 10 })
        Logic.updatePursuitPhase(st, "p3", false, 0, 0, 11000) -- SEARCH (10s grace expired at 11000)
        Logic.updatePursuitPhase(st, "p3", false, 300, 0, 12000) -- COOLDOWN
        Logic.addCrime(st, "p3", "public_shooting", 15000, { x = 500, y = -200, z = 12, vx = 5, vy = -3 })
        local nx, ny, nz, nvx, nvy = Logic.getLastKnownPosition(st, "p3")
        assert_near(nx, 500, 1e-4)
        assert_near(ny, -200, 1e-4)
        assert_near(nz, 12, 1e-4)
        assert_near(nvx, 5, 1e-4)
        assert_near(nvy, -3, 1e-4)
        -- Within 3s ACTIVE_TO_SEARCH_MS (2.5s): ACTIVE_PURSUIT
        local _, _, afterSameStarShort = Logic.updatePursuitPhase(st, "p3", false, 500, -200, 17500)
        assert_eq(afterSameStarShort.phase, "ACTIVE_PURSUIT", "new crime must re-enter ACTIVE_PURSUIT")
        -- Past 3s ACTIVE_TO_SEARCH_MS (4s): must enter SEARCH because stars stayed at 2* (NO 10s grace reset!)
        local _, _, afterSameStarGrace = Logic.updatePursuitPhase(st, "p3", false, 500, -200, 19000)
        assert_eq(
            afterSameStarGrace.phase,
            "SEARCH",
            "crime keeping 2* after initial grace expired must NOT restart 10s arrival grace"
        )

        -- setWantedLevel with same stars (2 -> 2) also must NOT restart 10s grace
        Logic.setWantedLevel(st, "p3", 2, 20000, { x = 510, y = -200, z = 12 })
        local _, _, afterSetSame = Logic.updatePursuitPhase(st, "p3", false, 510, -200, 24000)
        assert_eq(afterSetSame.phase, "SEARCH", "setWantedLevel keeping 2* must NOT restart 10s arrival grace")

        -- Escalating crime (2* -> 3*) MUST restart the 10s arrival grace
        Logic.addCrime(st, "p3", "rob_ammu_nation", 25000, { x = 520, y = -200, z = 12 })
        local _, _, afterEscalated = Logic.updatePursuitPhase(st, "p3", false, 520, -200, 34000)
        assert_eq(afterEscalated.phase, "ACTIVE_PURSUIT", "escalating crime (2* -> 3*) must restart 10s grace")

        -- propagateCrimeToVehicleOccupants when occupant stays at same stars must NOT restart occupant's 10s grace
        Logic.setWantedLevel(st, "p4", 3, 1000, { x = 0, y = 0, z = 10 })
        Logic.updatePursuitPhase(st, "p4", false, 0, 0, 11000) -- grace expired
        Logic.propagateCrimeToVehicleOccupants(st, "p3", { "p3", "p4" }, 25000, { x = 520, y = -200, z = 12 })
        local _, _, occAfterSame = Logic.updatePursuitPhase(st, "p4", false, 520, -200, 29000)
        assert_eq(
            occAfterSame.phase,
            "SEARCH",
            "accomplice propagation keeping same stars (3*) must NOT restart 10s grace"
        )
    end)

    it("[W2-2] computes extrapolated LKP (clamped 45m), distributed search nodes (>40m), and phase spawn policies",
        function()
            local Data, Logic = loadLogicModule()
            assert_eq(Data.MAX_LOS_DISTANCE, 120.0, "general validation range must remain unchanged")
            assert_eq(Data.POLICE_DETECTION_RADIUS, 75.0)

            -- computeExtrapolatedLkp: LKP + clamp(LKV * 2.5s, max 45m)
            local ex1, ey1 = Logic.computeExtrapolatedLkp(100, 200, 10, 0)
            assert_near(ex1, 125.0, 1e-4)
            assert_near(ey1, 200.0, 1e-4)
            local ex2, ey2 = Logic.computeExtrapolatedLkp(100, 200, 30, 40) -- 50 m/s * 2.5 = 125m -> clamped to 45m
            assert_near(ex2, 100 + 45 * 0.6, 1e-4)
            assert_near(ey2, 200 + 45 * 0.8, 1e-4)
            local ex0, ey0 = Logic.computeExtrapolatedLkp(100, 200, 0, 0)
            assert_near(ex0, 100.0, 1e-4)
            assert_near(ey0, 200.0, 1e-4)

            -- pickDistributedSearchNode: least recently visited, > 40m from other units' targets
            local candidates = {
                { id = 1, x = 0, y = 0, z = 10 },
                { id = 2, x = 20, y = 0, z = 10 }, -- only 20m from node 1 (<= 40m)
                { id = 3, x = 60, y = 0, z = 10 }, -- 60m from node 1 (> 40m)
                { id = 4, x = 0, y = 80, z = 10 }, -- 80m from node 1 (> 40m)
            }
            local history = { [1] = 1000, [3] = 2000 } -- node 4 is unvisited, node 1 older than node 3
            local assigned = { { x = 0, y = 0 } }
            local pick1 = Logic.pickDistributedSearchNode(candidates, history, assigned, 5000)
            assert_not_nil(pick1)
            assert_eq(pick1.id, 4, "must pick unvisited node >40m from assigned target")

            -- Once node 4 is visited more recently than node 3, pick node 3 (>40m from node 1)
            history[4] = 4000
            local pick2 = Logic.pickDistributedSearchNode(candidates, history, assigned, 5000)
            assert_not_nil(pick2)
            assert_eq(pick2.id, 3, "must pick least recently visited node >40m from assigned target")

            -- Phase spawn policies with hysteresis
            local activePol = Logic.getPoliceSpawnPolicy("ACTIVE_PURSUIT", 5, 210)
            assert_true(activePol.allowSpawn)
            assert_eq(activePol.minRadius, 90)
            assert_eq(activePol.maxRadius, 170)
            assert_eq(activePol.minPlayerDistance, 90)
            assert_eq(activePol.anchor, "cluster")
            assert_eq(activePol.maxVehicles, 5)
            assert_eq(activePol.despawnRadius, 300)

            local searchPol = Logic.getPoliceSpawnPolicy("SEARCH", 5, 200)
            assert_true(searchPol.allowSpawn)
            assert_near(searchPol.minRadius, 150.0, 1e-4)
            assert_near(searchPol.maxRadius, 230.0, 1e-4)
            assert_eq(searchPol.minPlayerDistance, 110)
            assert_eq(searchPol.maxPlayerDistance, 250)
            assert_eq(searchPol.anchor, "lkp")
            assert_eq(searchPol.maxVehicles, 3)
            assert_eq(searchPol.despawnRadius, 420)
            assert_eq(Logic.getPoliceSpawnPolicy("SEARCH", 2, 220).maxVehicles, 2, "SEARCH cap floor is 2")

            -- pickSpawnNode enforces maxPlayerDistance (rejects far opposite-rim node >250m, picks <=250m node)
            local farAndNearCandidates = {
                { id = 10, x = -260, y = 0, z = 10 }, -- 494m from player at (234, 0) (> 250m)
                { id = 11, x = 0, y = 260, z = 10 },  -- ~350m from player at (234, 0) (> 250m)
                { id = 12, x = 180, y = 200, z = 10 }, -- ~207m from player at (234, 0) (110..250m)
            }
            local pickedWithMax = Logic.pickSpawnNode(
                farAndNearCandidates,
                {},
                { { x = 234, y = 0 } },
                110,
                14,
                1,
                nil,
                searchPol.maxPlayerDistance
            )
            assert_not_nil(pickedWithMax, "pickSpawnNode must find candidate within maxPlayerDistance")
            assert_eq(pickedWithMax.id, 12, "pickSpawnNode must reject opposite-rim nodes >250m from player")

            -- COOLDOWN_SCOUT spawn policy (max 1 evasion patrol ahead 160..230m, 140..250m from players, 420m despawn)
            local cooldownPol = Logic.getPoliceSpawnPolicy("COOLDOWN", 5, 320)
            assert_true(cooldownPol.allowSpawn)
            assert_true(cooldownPol.isCooldownScout)
            assert_eq(cooldownPol.maxVehicles, 1)
            assert_eq(cooldownPol.minRadius, 160)
            assert_eq(cooldownPol.maxRadius, 230)
            assert_eq(cooldownPol.minPlayerDistance, 140)
            assert_eq(cooldownPol.maxPlayerDistance, 250)
            assert_eq(cooldownPol.anchor, "ahead")
            assert_eq(cooldownPol.despawnRadius, 420)

            -- computeCooldownScoutAnchor: ~195m ahead using velocity (>10 km/h) or headingDeg (<=10 km/h)
            local axVel, ayVel = Logic.computeCooldownScoutAnchor(100, 200, 0.2, 0, 180) -- 36 km/h East (+X)
            assert_near(axVel, 295.0, 1e-3, "moving >10 km/h East must project ~195m East ignoring heading")
            assert_near(ayVel, 200.0, 1e-3)

            local axNorth, ayNorth = Logic.computeCooldownScoutAnchor(100, 200, 0.01, 0, 0) -- 1.8 km/h -> heading North
            assert_near(axNorth, 100.0, 1e-3, "slow/stopped <=10 km/h must use headingDeg (0 = North)")
            assert_near(ayNorth, 395.0, 1e-3)

            local axWest, ayWest = Logic.computeCooldownScoutAnchor(100, 200, 0, 0, 90) -- MTA 90 deg = West (-X)
            assert_near(axWest, -95.0, 1e-3, "MTA heading 90 deg must project ~195m West")
            assert_near(ayWest, 200.0, 1e-3)
        end
    )

    it("[W3-1] exposes Wave 3 constants, squad roles, interceptor projection, stealth & hidden cooldown helpers",
        function()
            local Data, Logic = loadLogicModule()

            -- 1) Wave 3 constants
            assert_near(Data.INTERCEPTOR_LEAD_SEC, 5.0, 1e-6)
            assert_near(Data.INTERCEPTOR_MAX_LEAD_DIST, 140.0, 1e-6)
            assert_near(Data.VEHICLE_SWAP_RECOGNITION_DIST, 25.0, 1e-6)
            assert_near(Data.HIDDEN_COOLDOWN_MAX_KMH, 10.0, 1e-6)
            assert_eq(Data.HIDDEN_COOLDOWN_DELAY_MS, 4000)
            assert_near(Data.HIDDEN_COOLDOWN_RATE, 1.75, 1e-6)

            -- 2) assignPoliceSquadRoles: ACTIVE_PURSUIT with 1 Rhino + 3 cruisers
            local squad4 = {
                { id = 10, model = 596, dist = 90.0 },
                { id = 11, model = 432, dist = 120.0 }, -- Rhino: always PURSUER
                { id = 12, model = 596, dist = 35.0 },  -- closest cruiser: PURSUER
                { id = 13, model = 596, dist = 60.0 },  -- next cruiser: INTERCEPTOR
            }
            local rolesActive = Logic.assignPoliceSquadRoles(squad4, "ACTIVE_PURSUIT")
            assert_eq(rolesActive[11], "PURSUER", "Rhino (432) must always be PURSUER in ACTIVE_PURSUIT")
            assert_eq(rolesActive[12], "PURSUER", "closest cruiser alongside Rhino must be PURSUER")
            assert_eq(rolesActive[13], "INTERCEPTOR", "2nd cruiser must be INTERCEPTOR")
            assert_eq(rolesActive[10], "INTERCEPTOR", "3rd cruiser must be INTERCEPTOR")

            -- 2 cruisers -> 1 PURSUER + 1 INTERCEPTOR
            local squad2 = {
                { id = 1, model = 596, dist = 50.0 },
                { id = 2, model = 596, dist = 25.0 },
            }
            local roles2 = Logic.assignPoliceSquadRoles(squad2, "ACTIVE_PURSUIT")
            assert_eq(roles2[2], "PURSUER")
            assert_eq(roles2[1], "INTERCEPTOR")

            -- 6 cruisers -> 2 PURSUER, 2 INTERCEPTOR, then alternating PURSUER / INTERCEPTOR
            local squad6 = {
                { id = 1, model = 596, dist = 10 },
                { id = 2, model = 596, dist = 20 },
                { id = 3, model = 596, dist = 30 },
                { id = 4, model = 596, dist = 40 },
                { id = 5, model = 596, dist = 50 },
                { id = 6, model = 596, dist = 60 },
            }
            local roles6 = Logic.assignPoliceSquadRoles(squad6, "ACTIVE_PURSUIT")
            assert_eq(roles6[1], "PURSUER")
            assert_eq(roles6[2], "PURSUER")
            assert_eq(roles6[3], "INTERCEPTOR")
            assert_eq(roles6[4], "INTERCEPTOR")
            assert_eq(roles6[5], "PURSUER")
            assert_eq(roles6[6], "INTERCEPTOR")

            -- SEARCH & COOLDOWN -> every unit (including Rhino) becomes SEARCHER
            local rolesSearch = Logic.assignPoliceSquadRoles(squad4, "SEARCH")
            local rolesCooldown = Logic.assignPoliceSquadRoles(squad4, "COOLDOWN")
            for _, u in ipairs(squad4) do
                assert_eq(rolesSearch[u.id], "SEARCHER", "SEARCH must assign SEARCHER to all units")
                assert_eq(rolesCooldown[u.id], "SEARCHER", "COOLDOWN must assign SEARCHER to all units")
            end

            -- 3) computeInterceptorPoint: targetPos + clamp(vel * 5s, max 140m)
            local ix1, iy1 = Logic.computeInterceptorPoint(100, 200, 20, 0) -- 20 m/s * 5s = 100m East
            assert_near(ix1, 200.0, 1e-4)
            assert_near(iy1, 200.0, 1e-4)
            local ix2, iy2 = Logic.computeInterceptorPoint(100, 200, 30, 40) -- 50 m/s * 5s = 250m -> clamped 140m
            assert_near(ix2, 100 + (140 * 0.6), 1e-4)
            assert_near(iy2, 200 + (140 * 0.8), 1e-4)
            local ix0, iy0 = Logic.computeInterceptorPoint(100, 200, 0, 0)
            assert_near(ix0, 100.0, 1e-4)
            assert_near(iy0, 200.0, 1e-4)

            -- 4) isPlayerInsideAnyPoliceCone (+-60 deg frontal cone, default 75m)
            local cops = { { x = 100, y = 100, rotZ = 0 } } -- facing North (0, +1)
            assert_true(Logic.isPlayerInsideAnyPoliceCone(100, 150, cops), "50m ahead must be inside cone")
            assert_false(Logic.isPlayerInsideAnyPoliceCone(100, 185, cops), "85m ahead (>75m) must be outside cone")
            assert_false(Logic.isPlayerInsideAnyPoliceCone(100, 70, cops), "30m behind must be outside cone")
            assert_false(Logic.isPlayerInsideAnyPoliceCone(140, 100, cops), "40m East (90 deg) must be outside cone")
            local copsWest = { { x = 100, y = 100, rotZ = 90 } } -- facing West (-1, 0) via MTA fwd = (-sin rz, cos rz)
            assert_true(
                Logic.isPlayerInsideAnyPoliceCone(50, 100, copsWest),
                "50m West ahead of rotZ=90 must be inside cone"
            )
            assert_false(
                Logic.isPlayerInsideAnyPoliceCone(150, 100, copsWest),
                "50m East behind rotZ=90 must be outside cone"
            )

            -- 5) Pure Vehicle Swap Stealth & Hidden Cooldown state transitions
            local st = Logic.createState()
            Logic.setWantedLevel(st, "p1", 2, 1000, { x = 0, y = 0, z = 10, vehicle = "carA" })
            assert_false(Logic.isVehicleSwapStealthActive(st, "p1"))

            -- Same vehicle out of LOS -> does NOT activate
            local sameAct, sameNote = Logic.tryActivateVehicleSwapStealth(st, "p1", "carA", false)
            assert_false(sameAct)
            assert_false(sameNote)

            -- Different vehicle while IN LOS -> does NOT activate and updates lastSeenVehicle
            local losAct, losNote = Logic.tryActivateVehicleSwapStealth(st, "p1", "carB", true)
            assert_false(losAct)
            assert_false(losNote)

            -- Swap to carC out of LOS -> activates + notifies once
            local act1, note1 = Logic.tryActivateVehicleSwapStealth(st, "p1", "carC", false)
            assert_true(act1)
            assert_true(note1)
            assert_true(Logic.isVehicleSwapStealthActive(st, "p1"))

            -- Second swap while already hidden -> stays active, NO duplicate notification
            local act2, note2 = Logic.tryActivateVehicleSwapStealth(st, "p1", "carD", false)
            assert_true(act2)
            assert_false(note2)

            -- New crime clears vehicleSwapStealth
            Logic.addCrime(st, "p1", "public_shooting", 5000, { x = 10, y = 10, z = 10, vehicle = "carD" })
            assert_false(Logic.isVehicleSwapStealthActive(st, "p1"))

            -- Hidden Cooldown 1.75x in COOLDOWN after > 4000ms at < 10 km/h outside cones
            Logic.setWantedLevel(st, "p2", 1, 1000, { x = 0, y = 0, z = 10 })
            Logic.updatePursuitPhase(st, "p2", false, 0, 0, 11000)   -- SEARCH (R = 220m)
            Logic.updatePursuitPhase(st, "p2", false, 260, 0, 12000) -- COOLDOWN (> 220m)
            local r0, b0 = Logic.updateHiddenCooldownState(st, "p2", false, false, 0.0, 12000)
            assert_near(r0, 1.0, 1e-6)
            assert_false(b0)
            local r4, b4 = Logic.updateHiddenCooldownState(st, "p2", false, false, 5.0, 16000)
            assert_near(r4, 1.0, 1e-6)
            assert_false(b4, "exact 4000ms boundary must not boost yet (> 4000ms)")
            local r5, b5 = Logic.updateHiddenCooldownState(st, "p2", false, false, 5.0, 16500)
            assert_near(r5, 1.75, 1e-6)
            assert_true(b5, "> 4000ms stopped outside cones must activate 1.75x hidden cooldown")
            -- Accelerating >= 10 km/h resets hidden timer & boost
            local rFast, bFast = Logic.updateHiddenCooldownState(st, "p2", false, false, 15.0, 17000)
            assert_near(rFast, 1.0, 1e-6)
            assert_false(bFast, "accelerating >= 10 km/h must disable cooldownBoosted")
        end
    )

    it("[S3] computes road slope pitch (uphill > 0, downhill < 0, clamped +-22, short -> 0) and spawn Z offset",
        function()
            local Data = loadDataModule()

            assert_near(Data.SPAWN_Z_OFFSET, 1.25, 1e-6)
            assert_near(Data.SPAWN_MAX_PITCH_DEG, 22.0, 1e-6)
            assert_eq(Data.GROUND_SINK_CHECK_INTERVAL_MS, 450)
            assert_eq(Data.GROUND_SINK_LIFT_COOLDOWN_MS, 600)
            assert_near(Data.GROUND_SINK_MIN_DEPTH, 0.30, 1e-6)
            assert_near(Data.GROUND_SINK_MAX_DEPTH, 2.80, 1e-6)
            assert_near(Data.GROUND_SINK_MIN_NORMAL_Z, 0.55, 1e-6)
            assert_near(Data.GROUND_SINK_PROBE_UP, 2.20, 1e-6)
            assert_near(Data.GROUND_SINK_PROBE_DOWN, 2.50, 1e-6)
            assert_near(Data.GROUND_SINK_CLEARANCE, 0.15, 1e-6)
            assert_near(Data.DEFAULT_VEH_BASE_DIST, 0.95, 1e-6)

            -- Uphill: dz = +4 over 20m horizontal -> positive pitch
            local pUp, dzUp = Data.computeRoadSlopePitch(0, 0, 10, 0, 20, 14)
            assert_near(pUp, math.deg(math.atan2(4, 20)), 1e-4)
            assert_true(pUp > 0)
            assert_near(dzUp, 4.0, 1e-6)

            -- Downhill: dz = -4 over 20m horizontal -> negative pitch
            local pDown, dzDown = Data.computeRoadSlopePitch(0, 0, 14, 0, 20, 10)
            assert_near(pDown, math.deg(math.atan2(-4, 20)), 1e-4)
            assert_true(pDown < 0)
            assert_near(dzDown, -4.0, 1e-6)

            -- Steep uphill / downhill clamped to +-22 deg (and custom maxPitchDeg)
            local pSteepUp, dzSteepUp = Data.computeRoadSlopePitch(0, 0, 0, 0, 5, 10)
            assert_near(pSteepUp, 22.0, 1e-4)
            assert_near(dzSteepUp, 10.0, 1e-6)

            local pSteepDown, dzSteepDown = Data.computeRoadSlopePitch(0, 0, 10, 0, 5, 0)
            assert_near(pSteepDown, -22.0, 1e-4)
            assert_near(dzSteepDown, -10.0, 1e-6)

            local pCustom = Data.computeRoadSlopePitch(0, 0, 0, 0, 5, 10, 15.0)
            assert_near(pCustom, 15.0, 1e-4)

            -- Short segment (< 2.0m horizontal) and non-finite inputs -> 0, 0
            local pShort, dzShort = Data.computeRoadSlopePitch(0, 0, 10, 1.0, 1.0, 15)
            assert_eq(pShort, 0)
            assert_eq(dzShort, 0)

            local pNan, dzNan = Data.computeRoadSlopePitch(0, 0, 0 / 0, 0, 20, 14)
            assert_eq(pNan, 0)
            assert_eq(dzNan, 0)

            -- Spawn Z offset scales with |slopeDz| up to +0.80
            assert_near(Data.computeSpawnZOffset(1.25, 0), 1.25, 1e-6)
            assert_near(Data.computeSpawnZOffset(1.25, 2.0), 1.75, 1e-6)
            assert_near(Data.computeSpawnZOffset(1.25, -2.0), 1.75, 1e-6)
            assert_near(Data.computeSpawnZOffset(1.25, 10.0), 2.05, 1e-6)
            assert_near(Data.computeSpawnZOffset(nil, nil), 1.25, 1e-6)
        end
    )
end)

-- ============================================================================
-- 2. Server Adapter Integration Tests (s_main.lua)
-- ============================================================================
describe("gtasa_police :: server adapter integration", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    afterEach(function()
        if resourceRoot and isElement(resourceRoot) then
            triggerEvent("onResourceStop", resourceRoot)
        end
    end)

    it("handles store robberies (restaurant 2*, ammu_nation 3*) via gtasa:onStoreRobberyStarted", function()
        installMocks()
        loadServerMain()

        local p1 = mock.createPlayer("Robber1", "SER1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("Robber2", "SER2", { pos = { 2495, -1688, 13.5 } })

        triggerEvent("gtasa:onStoreRobberyStarted", resourceRoot, p1, "bs_ls", "restaurant", 1200, -920, 43)
        assert_eq(getWantedLevel(p1), 2)
        assert_eq(getPlayerWantedLevel(p1), 2)

        triggerEvent("gtasa:onStoreRobberyStarted", resourceRoot, p2, "ammu_ls", "ammu_nation", 1368, -1279, 13.5)
        assert_eq(getWantedLevel(p2), 3)
        assert_eq(getPlayerWantedLevel(p2), 3)
    end)

    it("enforces accomplice rules on enter, drive-by crime, Pay 'n' Spray, and independent exit", function()
        installMocks()
        loadServerMain()

        local playerA = mock.createPlayer("DriverA", "SERA", { pos = { 2495, -1688, 13.5 } })
        local playerB = mock.createPlayer("PassB", "SERB", { pos = { 2496, -1688, 13.5 } })
        local car = createVehicle(411, 2495, -1688, 13.5)

        -- Player A has 3* and is driving the car
        setWantedLevel(playerA, 3, "test")
        warpPedIntoVehicle(playerA, car, 0)

        -- Player B (0*) enters as passenger -> immediately gets 3* + accomplice chat notification
        warpPedIntoVehicle(playerB, car, 1)
        triggerEvent("onPlayerVehicleEnter", playerB, car, 1, nil)
        assert_eq(getWantedLevel(playerB), 3)
        assert_eq(getPlayerWantedLevel(playerB), 3)

        local chatLog = mock.getChatLog()
        local foundAccompliceMsg = false
        for i = 1, #chatLog do
            if chatLog[i].visibleTo == playerB and string.find(string.lower(chatLog[i].text), "cumplice") then
                foundAccompliceMsg = true
                break
            end
        end
        assert_true(foundAccompliceMsg)

        -- Player B commits crimes from inside the car raising B to 4* -> Driver A also becomes 4*!
        addCrime(playerB, "kill_police")
        mock.advanceTime(1200)
        addCrime(playerB, "kill_police")
        mock.advanceTime(1200)
        addCrime(playerB, "kill_police")
        assert_eq(getWantedLevel(playerB), 4)
        assert_eq(getWantedLevel(playerA), 4)
        assert_eq(getPlayerWantedLevel(playerA), 4)

        -- Pay 'n' Spray clears BOTH occupants when both are inside
        triggerEvent("gtasa:onPayNSprayUsed", resourceRoot, car, playerA, { playerA, playerB })
        assert_eq(getWantedLevel(playerA), 0)
        assert_eq(getPlayerWantedLevel(playerA), 0)
        assert_eq(getWantedLevel(playerB), 0)
        assert_eq(getPlayerWantedLevel(playerB), 0)

        -- If Player B exits BEFORE Pay 'n' Spray, only Driver A is cleared and B keeps stars!
        setWantedLevel(playerA, 3, "test")
        setWantedLevel(playerB, 3, "test")
        removePedFromVehicle(playerB)
        triggerEvent("gtasa:onPayNSprayUsed", resourceRoot, car, playerA, { playerA })
        assert_eq(getWantedLevel(playerA), 0)
        assert_eq(getWantedLevel(playerB), 3)
    end)

    it("spawns regional/SWAT/FBI/Army forces, honors enable_army_rhino, and uses findPath at 3*+", function()
        local env = installMocks({ enable_army_rhino = false })
        loadServerMain()

        local p = mock.createPlayer("Fugitive", "SERF", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)

        local activeUnits, activePeds, activeVehs = getActivePoliceCount()
        assert_eq(activeUnits, 2)
        assert_eq(activeVehs, 2)
        assert_eq(activePeds, 4)

        -- Verify LSPD model 596 and skin 280 in LS, and priority 10 reservations
        local vehs = getElementsByType("vehicle")
        local polVehCount = 0
        for i = 1, #vehs do
            if isPoliceVehicle(vehs[i]) then
                polVehCount = polVehCount + 1
                assert_eq(getElementModel(vehs[i]), 596)
            end
        end
        assert_eq(polVehCount, 2)

        for i = 1, #env.reserveCalls do
            assert_eq(env.reserveCalls[i].category, "police")
            assert_eq(env.reserveCalls[i].priority, 10)
        end

        -- Escalate to 3* -> calls findPathCoords for interception
        -- Move player >300m away so idle units despawn cleanly before fresh escalation test
        clearWantedLevel(p, "reset")
        setElementPosition(p, 2950, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)

        setWantedLevel(p, 3, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 4)
        assert_true(#env.findPathCoordsCalls > 0)
        assert_true(env.findPathCoordsCalls[1].allowWrongWay == true)
        assert_eq(env.findPathCoordsCalls[1].maxSteps, GtasaPoliceData.INTERCEPT_MAX_STEPS)

        -- Verify primary active weapon at 3* is MP5 (29, slot 4)
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                assert_eq(getPedWeaponSlot(ped), 4)
                assert_eq(getPedWeapon(ped, 4), 29)
            end
        end

        -- Escalate to 6* with enable_army_rhino = false -> NO Rhino (432)
        clearWantedLevel(p, "reset")
        setElementPosition(p, 2950, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 6, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 7)

        local hasRhinoOff = false
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) and getElementModel(v) == 432 then
                hasRhinoOff = true
            end
        end
        assert_false(hasRhinoOff)

        -- Toggle enable_army_rhino = true via gtasa:onConfigChanged -> Rhino (432) included!
        triggerEvent("gtasa:onConfigChanged", resourceRoot, "enable_army_rhino", true)
        clearWantedLevel(p, "reset")
        setElementPosition(p, 2950, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 6, "test")
        mock.advanceTime(500)

        local hasRhinoOn = false
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) and getElementModel(v) == 432 then
                hasRhinoOn = true
            end
        end
        assert_true(hasRhinoOn)
        assert_eq(getActivePoliceCount(), 7)
    end)

    it("evicts lower-priority civilian slots in gtasa_core when police reserves with priority 10", function()
        local env = installMocks({
            useRealPool = true,
            maxVehicles = 4,
            maxPeds = 8,
        })
        loadServerMain()

        local p = mock.createPlayer("WantedPool", "SERP", { pos = { 2495, -1688, 13.5 } })

        -- Pre-fill cluster_1 vehicle and ped pools to max with priority 1 traffic/peds
        for i = 1, 4 do
            local okV = exports.gtasa_core:reserveSlot("traffic", "vehicle", "cluster_1", "civ_veh_" .. i, 1)
            assert_true(okV)
        end
        for i = 1, 8 do
            local okP = exports.gtasa_core:reserveSlot("peds", "ped", "cluster_1", "civ_ped_" .. i, 1)
            assert_true(okP)
        end

        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)

        assert_eq(getActivePoliceCount(), 2)
        assert_true(#env.evictEvents >= 2)
        assert_eq(env.poolMgr.getPoolUsage("cluster_1").vehicles.police, 2)
        assert_eq(env.poolMgr.getPoolUsage("cluster_1").peds.police, 4)
    end)

    it("dismounts police peds server-side (<22m foot/slow target or flipped cruiser) and reboards safely (>42m)",
        function()
            installMocks()
            loadServerMain()

            local p = mock.createPlayer("Suspect", "SERS", { pos = { 2495, -1688, 13.5 } })
            setWantedLevel(p, 2, "test")
            mock.advanceTime(500)

            -- Grab one spawned police cruiser and its occupants
            local cruiser = nil
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(veh) then
                    cruiser = veh
                    break
                end
            end
            assert_not_nil(cruiser)
            local cop0 = getVehicleOccupant(cruiser, 0)
            local cop1 = getVehicleOccupant(cruiser, 1)
            assert_not_nil(cop0)
            assert_not_nil(cop1)

            -- Position cruiser 12m from on-foot player with slow speed -> policeTick dismounts both cops!
            setElementPosition(cruiser, 2507.0, -1688.0, 13.5)
            setElementVelocity(cruiser, 0, 0, 0)
            mock.advanceTime(500)

            assert_false(isElement(getPedOccupiedVehicle(cop0)))
            assert_false(isElement(getPedOccupiedVehicle(cop1)))
            local c0x, c0y = getElementPosition(cop0)
            local c1x, c1y = getElementPosition(cop1)
            assert_true(math.abs(c0x - c1x) > 1.0 or math.abs(c0y - c1y) > 1.0, "dismounted cops must not overlap")
            assert_eq(getWantedLevel(p), 2)

            -- Player flees > 42m away; before 4500ms cooldown, cops stay on foot
            setElementPosition(p, 2565.0, -1688.0, 13.5)
            mock.advanceTime(2000)
            assert_false(isElement(getPedOccupiedVehicle(cop0)))

            -- If player starts entering the cruiser (onVehicleStartEnter), enterLockUntil blocks reboard for 3000ms
            mock.advanceTime(2000) -- 4000ms elapsed
            triggerEvent("onVehicleStartEnter", cruiser, p, 0, nil, 0)
            mock.advanceTime(1000) -- 5000ms elapsed (>= 4500ms cooldown, but within 3000ms enterLockUntil!)
            assert_false(isElement(getPedOccupiedVehicle(cop0)))

            -- After 3000ms enterLockUntil expires (and health > 250, upright), cops reboard cruiser!
            mock.advanceTime(2500)
            assert_eq(getPedOccupiedVehicle(cop0), cruiser)
            assert_eq(getPedOccupiedVehicle(cop1), cruiser)

            -- If cruiser flips upside down (rx = 200 -> -160 deg) at low speed, cops dismount immediately even >50m!
            setElementRotation(cruiser, 200, 0, 0)
            setElementVelocity(cruiser, 0, 0, 0)
            mock.advanceTime(500)
            assert_false(isElement(getPedOccupiedVehicle(cop0)))
            assert_false(isElement(getPedOccupiedVehicle(cop1)))

            -- And cops must NEVER reboard a flipped cruiser!
            mock.advanceTime(5000)
            assert_false(isElement(getPedOccupiedVehicle(cop0)))
        end
    )

    it("[W2-2] completes GTA IV ACTIVE_PURSUIT -> SEARCH -> COOLDOWN -> ESCAPED full clearance via server tick",
        function()
            installMocks()
            loadServerMain()

            local p = mock.createPlayer("Escaper", "SERE", { pos = { 2495, -1688, 13.5 } })
            setWantedLevel(p, 3, "test")
            mock.advanceTime(500)
            assert_eq(getActivePoliceCount(), 4)

            -- Grab a cop within valid LOS distance (<= 75m) to send LOS
            local cop = nil
            for _, ped in ipairs(getElementsByType("ped")) do
                if isPolicePed(ped) then
                    cop = ped
                    break
                end
            end
            setElementPosition(cop, 2520, -1688, 13.5)
            mock.setElementSyncer(cop, p)

            -- Advance past 10s arrival grace -> enters SEARCH; positive LOS snaps back to ACTIVE_PURSUIT
            mock.advanceTime(10000)
            local latestPhase = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    latestPhase = ev.args[1].phase
                end
            end
            assert_eq(latestPhase, "SEARCH")

            mock.clearClientEvents()
            mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
            mock.advanceTime(500)
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    latestPhase = ev.args[1].phase
                end
            end
            assert_eq(latestPhase, "ACTIVE_PURSUIT", "positive LOS must snap back to ACTIVE_PURSUIT")

            -- Wait > 3s after LOS expires -> enters SEARCH with 320m Search Zone around LKP (2495, -1688)
            mock.clearClientEvents()
            mock.advanceTime(3500)
            local searchPayload = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    searchPayload = ev.args[1]
                end
            end
            assert_not_nil(searchPayload)
            assert_eq(searchPayload.phase, "SEARCH")
            assert_eq(searchPayload.searchRadius, 320)
            assert_nil(searchPayload.remainingDist)

            -- Move player outside Search Zone (> 320m from LKP) -> enters COOLDOWN immediately on next tick
            setElementPosition(p, 2850, -1688, 13.5) -- 355m > 320m
            mock.clearClientEvents()
            mock.advanceTime(500)
            local cdPayload = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    cdPayload = ev.args[1]
                end
            end
            assert_not_nil(cdPayload)
            assert_eq(cdPayload.phase, "COOLDOWN")
            assert_eq(getWantedLevel(p), 3)

            -- Re-entering old Search Zone in COOLDOWN without LOS keeps COOLDOWN and clears ALL 3* -> 0* after 40s
            -- (moving at 18 km/h >= 10 km/h so normal 1.0x cooldown rate applies without Wave 3 hidden boost)
            setElementPosition(p, 2500, -1688, 13.5)
            setElementVelocity(p, 0.1, 0, 0)
            mock.advanceTime(39500)
            assert_eq(getWantedLevel(p), 3)
            mock.clearClientEvents()
            mock.advanceTime(1000)
            assert_eq(getWantedLevel(p), 0, "COOLDOWN completion must clear all 3* -> 0* at once")
            local escPayload = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    escPayload = ev.args[1]
                end
            end
            assert_not_nil(escPayload)
            assert_eq(escPayload.phase, "ESCAPED")
        end
    )

    it("cleans up slots and units on cop death, police vehicle explosion, Wasted, and player Quit", function()
        local env = installMocks()
        loadServerMain()

        local p = mock.createPlayer("Chaos", "SERC", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Kill a police ped -> raises wanted to 3* and releases ped slot
        local firstCop = nil
        local firstVeh = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                firstCop = ped
                break
            end
        end
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) then
                firstVeh = veh
                break
            end
        end
        assert_not_nil(firstCop)
        assert_not_nil(firstVeh)

        killPed(firstCop, p, 31)
        assert_eq(getWantedLevel(p), 3)
        assert_false(isPolicePed(firstCop))

        -- Explode police vehicle -> releases vehicle slot and registers crime
        triggerEvent("onVehicleExplode", firstVeh)
        assert_false(isPoliceVehicle(firstVeh))

        -- Wasted clears wanted level; when player respawns at hospital (>300m away), units despawn cleanly
        triggerEvent("gtasa:onPlayerWastedHandled", resourceRoot, p)
        assert_eq(getWantedLevel(p), 0)
        setElementPosition(p, 1178, -1323, 14.1) -- All Saints Hospital (>300m away)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)
        setElementPosition(p, 2495, -1688, 13.5)

        -- Quit while wanted cleans up completely with zero leaked slots or elements
        setWantedLevel(p, 2, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 3)

        triggerEvent("onPlayerQuit", p)
        assert_eq(getWantedLevel(p), 0)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)
    end)

    it("resends gtasa:policeSyncState on syncer change and validates public shot witnesses server-side", function()
        installMocks()
        loadServerMain()

        local p1 = mock.createPlayer("Shooter", "SERSH", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("NewSyncer", "SERNS", { pos = { 2505, -1688, 13.5 } })

        -- No ped nearby -> public shot ignored!
        mock.triggerServerEvent(p1, "gtasa:police:reportPublicShot", resourceRoot, false)
        assert_eq(getWantedLevel(p1), 0)

        -- Spawn a civilian witness within 65m -> public shot triggers 1*!
        mock.advanceTime(1200)
        createPed(20, 2510, -1688, 13.5)
        mock.triggerServerEvent(p1, "gtasa:police:reportPublicShot", resourceRoot, false)
        assert_eq(getWantedLevel(p1), 1)

        -- Advance to spawn police, then trigger onElementStartSync for a police ped
        mock.advanceTime(500)
        local cop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                cop = ped
                break
            end
        end
        assert_not_nil(cop)

        mock.clearClientEvents()
        mock.setElementSyncer(cop, p2)
        triggerEvent("onElementStartSync", cop, p2)

        local evts = mock.getClientEvents()
        local resent = false
        for i = 1, #evts do
            if evts[i].name == "gtasa:policeSyncState" and evts[i].target == p2 then
                resent = true
                break
            end
        end
        assert_true(resent)
    end)

    it("[B1] disables respawn on police vehicles and destroys exploded wrecks after 10s (and on stop)", function()
        local respawnCalls = {}
        _G.toggleVehicleRespawn = function(veh, flag)
            respawnCalls[#respawnCalls + 1] = { veh = veh, flag = flag }
            return true
        end

        local env = installMocks()
        loadServerMain()

        local p = mock.createPlayer("WreckTest", "SERB1", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)

        assert_true(#respawnCalls >= 2)
        for i = 1, #respawnCalls do
            assert_false(respawnCalls[i].flag)
        end

        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
            end
        end
        assert_true(#polVehs >= 2)

        local veh1 = polVehs[1]
        local veh2 = polVehs[2]

        -- Explode veh1 -> slot released immediately, wreck destroyed after 10000ms
        triggerEvent("onVehicleExplode", veh1)
        assert_false(isPoliceVehicle(veh1))
        assert_true(isElement(veh1)) -- wreck still exists before 10s
        mock.advanceTime(10000)
        assert_false(isElement(veh1))

        -- Explode veh2 -> stop resource before 10s -> pending wreck destroyed cleanly
        triggerEvent("onVehicleExplode", veh2)
        assert_true(isElement(veh2))
        triggerEvent("onResourceStop", resourceRoot)
        assert_false(isElement(veh2))
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)

        _G.toggleVehicleRespawn = nil
    end)

    it("keeps high-star clusters capped at seven units inside the original spawn ring", function()
        installMocks()
        loadServerMain()
        local wanted = mock.createPlayer("HighStarCount", "SERHSC", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(wanted, 6, "test_high_star_cap")
        mock.advanceTime(500)
        local units, peds, vehicles = getActivePoliceCount()
        assert_eq(units, 7)
        assert_eq(vehicles, 7)
        assert_eq(peds, 12, "the two Rhinos use one ped each while other police vehicles use two")
        local sawLastKnownPosition = false
        local sawRhinoShooterGrant = false
        for _, event in ipairs(mock.getClientEvents()) do
            if event.name == "gtasa:policeSyncState" then
                local payload = event.args[1]
                if payload and type(payload.lkpX) == "number" and type(payload.lkpY) == "number" then
                    sawLastKnownPosition = true
                end
                if payload and payload.vehicle and getElementModel(payload.vehicle) == 432
                    and payload.canShoot == true then
                    sawRhinoShooterGrant = true
                end
            end
        end
        assert_true(sawLastKnownPosition, "pursuit payload should include the target's last known position")
        assert_true(sawRhinoShooterGrant, "the Rhino should receive a server-authorized cannon shooter slot")

        local rhinoPed = nil
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) and getElementModel(veh) == 432 then
                rhinoPed = getVehicleOccupant(veh, 0)
                break
            end
        end
        assert_not_nil(rhinoPed, "6-star response should include a Rhino driver")
        takeAllWeapons(rhinoPed)
        mock.clearClientEvents()
        mock.advanceTime(500)
        local rhinoDenied = false
        for _, event in ipairs(mock.getClientEvents()) do
            if event.name == "gtasa:policeSyncState" then
                local payload = event.args[1]
                if payload and payload.ped == rhinoPed and payload.canShoot == false then
                    rhinoDenied = true
                end
            end
        end
        assert_false(rhinoDenied, "Rhino cannon authorization must not depend on an occupant firearm")
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) then
                local x, y = getElementPosition(veh)
                local dist = GtasaPoliceData.dist2D(x, y, 2495, -1688)
                assert_true(dist >= GtasaPoliceData.SPAWN_MIN_RADIUS)
                assert_true(dist <= GtasaPoliceData.SPAWN_MAX_RADIUS)
            end
        end
    end)

    it("[W2-2] spawns SEARCH units on LKP rim (110..250m, survives 3+ ticks) and enforces COOLDOWN 420m despawn",
        function()
            installMocks({
                extraRings = { { cx = 2495, cy = -1688, radius = 245, count = 24 } },
            })
            loadServerMain()

            local wanted = mock.createPlayer("SearchSpawn", "SEREVS", { pos = { 2495, -1688, 13.5 } })
            -- Sit on the eastern 245m rim node so spawn filter must respect >= 110m from innocent coop player
            local nearbyCoop = mock.createPlayer("NearbyCoop", "SEREVC", { pos = { 2740, -1688, 13.5 } })
            setWantedLevel(wanted, 3, "test_search_spawn")
            mock.advanceTime(500)

            local initialVehicles = {}
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(veh) then
                    initialVehicles[#initialVehicles + 1] = veh
                    local x, y = getElementPosition(veh)
                    local dist = GtasaPoliceData.dist2D(x, y, 2495, -1688)
                    assert_true(dist >= GtasaPoliceData.SPAWN_MIN_RADIUS)
                    assert_true(dist <= GtasaPoliceData.SPAWN_MAX_RADIUS)
                end
            end
            assert_eq(#initialVehicles, 4, "3* ACTIVE_PURSUIT spawns 4 units")

            -- Advance past 10s arrival grace -> enters SEARCH (LKP at 2495, -1688, R=320 -> rim 240..368m, <=250m)
            mock.advanceTime(10000)
            local sawSearch = false
            for _, event in ipairs(mock.getClientEvents()) do
                if event.name == "gtasa:police:evadeStatus" and event.target == wanted
                    and event.args[1].phase == "SEARCH" then
                    sawSearch = true
                end
            end
            assert_true(sawSearch, "after 10s arrival grace without LOS, target must enter SEARCH")

            -- Destroy 3 of 4 units so only 1 remains; SEARCH cap for 3* (4) is max(2, ceil(4*0.6)) = 3
            for i = 1, 3 do
                local occupants = getVehicleOccupants(initialVehicles[i])
                for _, copPed in pairs(occupants) do
                    killPed(copPed)
                end
                triggerEvent("onVehicleExplode", initialVehicles[i])
            end
            assert_eq(getActivePoliceCount(), 1)

            mock.advanceTime(500)
            local spawnedDuringSearch = {}
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(veh) and veh ~= initialVehicles[4] then
                    spawnedDuringSearch[#spawnedDuringSearch + 1] = veh
                    local x, y = getElementPosition(veh)
                    local wantedX, wantedY = getElementPosition(wanted)
                    local distLkp = GtasaPoliceData.dist2D(x, y, 2495, -1688)
                    local distWanted = GtasaPoliceData.dist2D(x, y, wantedX, wantedY)
                    local coopX, coopY = getElementPosition(nearbyCoop)
                    local coopDist = GtasaPoliceData.dist2D(x, y, coopX, coopY)
                    assert_true(distLkp >= 320 * 0.75 and distLkp <= 320 * 1.15, "SEARCH unit must spawn on LKP rim")
                    assert_true(
                        distWanted >= 110 and distWanted <= 250,
                        "SEARCH unit must spawn in 110..250m of wanted"
                    )
                    assert_true(coopDist >= 110, "SEARCH unit must keep >= 110m from every player")
                end
            end
            assert_eq(#spawnedDuringSearch, 2, "3* SEARCH cap (3) spawns 2 rim reinforcements")
            assert_eq(getActivePoliceCount(), 3)

            -- Critical hysteresis check: newly spawned SEARCH units MUST survive 3+ ticks without despawning!
            for _ = 1, 4 do
                mock.advanceTime(500)
            end
            assert_eq(getActivePoliceCount(), 3, "SEARCH rim units must survive 3+ ticks without despawning")
            for i = 1, #spawnedDuringSearch do
                assert_true(isPoliceVehicle(spawnedDuringSearch[i]), "SEARCH unit must remain alive across ticks")
            end

            -- Exit Search Zone -> enters COOLDOWN: place 1 surviving unit at 220m (<= 260m) and destroy the rest
            setElementPosition(wanted, 2850, -1688, 13.5) -- 355m > 320m -> COOLDOWN
            setElementPosition(nearbyCoop, 2855, -1688, 13.5)
            mock.advanceTime(500)
            local survivingVeh = spawnedDuringSearch[1]
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(veh) and veh ~= survivingVeh then
                    for _, copPed in pairs(getVehicleOccupants(veh)) do
                        killPed(copPed)
                    end
                    triggerEvent("onVehicleExplode", veh)
                end
            end
            -- Position surviving unit 220m west of wanted (<= 260m scout gate -> blocks any extra spawn!)
            setElementPosition(survivingVeh, 2630, -1688, 13.5)
            for _, copPed in pairs(getVehicleOccupants(survivingVeh)) do
                setElementPosition(copPed, 2630, -1688, 13.5)
            end
            assert_eq(getActivePoliceCount(), 1)

            -- Advance 3 ticks in COOLDOWN: ZERO extra spawns while 1 unit is within 260m!
            for _ = 1, 3 do
                mock.advanceTime(500)
            end
            assert_eq(getActivePoliceCount(), 1, "COOLDOWN must not spawn extra unit when >=1 unit is within 260m")
            assert_true(isPoliceVehicle(survivingVeh))

            -- Move surviving unit to 380m (<= 420m COOLDOWN_DESPAWN_RADIUS) -> survives despawn!
            setElementPosition(survivingVeh, 2470, -1688, 13.5)
            for _, copPed in pairs(getVehicleOccupants(survivingVeh)) do
                setElementPosition(copPed, 2470, -1688, 13.5)
            end
            mock.advanceTime(500)
            assert_true(isPoliceVehicle(survivingVeh), "unit at 380m must survive during COOLDOWN (despawn = 420m)")

            -- Move wanted beyond 420m (2470 -> 2905 = 435m > 420m) -> surviving unit finally despawns cleanly
            setElementPosition(wanted, 2905, -1688, 13.5)
            setElementPosition(nearbyCoop, 2905, -1688, 13.5)
            mock.advanceTime(500)
            assert_false(isPoliceVehicle(survivingVeh), "COOLDOWN unit beyond 420m must despawn")
        end
    )

    it("[W2-2 R1] prevents SEARCH spawn/despawn loop when player is ~0.9R from LKP at 4* (<=250m, survives 3+ ticks)",
        function()
            -- 4* SEARCH radius R = 380m (rim 285..437m). Ring at 380m around LKP (2495, -1688).
            installMocks({
                extraRings = { { cx = 2495, cy = -1688, radius = 380, count = 24 } },
            })
            loadServerMain()

            local wanted = mock.createPlayer("EdgeSearch", "SEREDG", { pos = { 2495, -1688, 13.5 } })
            setWantedLevel(wanted, 4, "test_search_edge")
            mock.advanceTime(500)

            -- Advance past 10s arrival grace -> enters SEARCH around LKP (2495, -1688) with R=380m
            mock.advanceTime(10000)
            local sawSearch = false
            for _, event in ipairs(mock.getClientEvents()) do
                if event.name == "gtasa:police:evadeStatus" and event.target == wanted
                    and event.args[1].phase == "SEARCH" then
                    sawSearch = true
                end
            end
            assert_true(sawSearch, "after 10s arrival grace without LOS, target must enter SEARCH")

            -- Move wanted to ~0.9R East of LKP (342m < 380m -> still in SEARCH; opposite West rim is 722m > 420m!)
            setElementPosition(wanted, 2495 + 342, -1688, 13.5)

            -- Destroy all existing units so SEARCH must spawn fresh rim units
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(veh) then
                    for _, copPed in pairs(getVehicleOccupants(veh)) do
                        killPed(copPed)
                    end
                    triggerEvent("onVehicleExplode", veh)
                end
            end
            assert_eq(getActivePoliceCount(), 0)

            -- Spawn tick: every new SEARCH unit MUST be <= 250m from the displaced player (and >= 110m)
            mock.advanceTime(500)
            local spawned = {}
            local wx, wy = getElementPosition(wanted)
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(veh) then
                    spawned[#spawned + 1] = veh
                    local vx, vy = getElementPosition(veh)
                    local distLkp = GtasaPoliceData.dist2D(vx, vy, 2495, -1688)
                    assert_true(
                        distLkp >= 0.75 * 380 and distLkp <= 1.15 * 380,
                        "SEARCH unit must spawn on LKP rim [0.75R, 1.15R] (got " .. tostring(distLkp) .. "m)"
                    )
                    local dPlayer = GtasaPoliceData.dist2D(vx, vy, wx, wy)
                    assert_true(dPlayer >= 110, "SEARCH unit must stay >= 110m from player")
                    assert_true(
                        dPlayer <= 250,
                        "SEARCH unit must stay <= 250m from displaced player (got " .. tostring(dPlayer) .. "m)"
                    )
                end
            end
            assert_true(#spawned >= 1, "SEARCH must spawn units on reachable rim near displaced player")
            local countAfterSpawn = #spawned

            -- Must survive 4 ticks (2000ms) with ZERO despawns!
            for _ = 1, 4 do
                mock.advanceTime(500)
            end
            assert_eq(getActivePoliceCount(), countAfterSpawn, "displaced-player SEARCH units must survive 3+ ticks")
            for i = 1, #spawned do
                assert_true(isPoliceVehicle(spawned[i]), "each spawned SEARCH unit must remain alive across ticks")
            end
        end
    )

    it("[W2-2] transitions ACTIVE_PURSUIT -> SEARCH after >3s without LOS (past 10s arrival grace)", function()
        installMocks()
        loadServerMain()

        local wanted = mock.createPlayer("LostLOSReport", "SERLOS", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(wanted, 1, "test_los_expiry")
        mock.advanceTime(500)

        local cop
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then cop = ped break end
        end
        assert_not_nil(cop)
        setElementPosition(cop, 2520, -1688, 13.5)
        mock.setElementSyncer(cop, wanted)

        -- Advance past 10s arrival grace, then report fresh LOS
        mock.advanceTime(10000)
        mock.triggerServerEvent(wanted, "gtasa:police:reportLOS", resourceRoot, cop, wanted, true)
        mock.advanceTime(500)

        -- At 2500ms after LOS (<= 3000ms), still ACTIVE_PURSUIT
        mock.clearClientEvents()
        mock.advanceTime(2000)
        local phaseAt2500 = nil
        for _, event in ipairs(mock.getClientEvents()) do
            if event.name == "gtasa:police:evadeStatus" and event.target == wanted then
                phaseAt2500 = event.args[1].phase
            end
        end
        assert_true(phaseAt2500 == nil or phaseAt2500 == "ACTIVE_PURSUIT")

        -- At 3500ms after LOS (> 3000ms), enters SEARCH
        mock.clearClientEvents()
        mock.advanceTime(1000)
        local latestPhase
        for _, event in ipairs(mock.getClientEvents()) do
            if event.name == "gtasa:police:evadeStatus" and event.target == wanted then
                latestPhase = event.args[1].phase
            end
        end
        assert_eq(latestPhase, "SEARCH", "must transition ACTIVE_PURSUIT -> SEARCH after >3s without LOS")
    end)

    it("keeps normal response focused on a visible coop target when another target is in SEARCH", function()
        installMocks()
        loadServerMain()

        local visible = mock.createPlayer("VisibleCoop", "SERMIXV", { pos = { 2495, -1688, 13.5 } })
        local searching = mock.createPlayer("SearchingCoop", "SERMIXE", { pos = { 2497, -1688, 13.5 } })
        setWantedLevel(visible, 1, "test_visible_cluster")
        setWantedLevel(searching, 3, "test_searching_cluster")
        mock.advanceTime(500)

        local vehicles = {}
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) then vehicles[#vehicles + 1] = veh end
        end
        assert_eq(#vehicles, 4)

        -- Advance past 10s arrival grace so both enter SEARCH, then sight only `visible`
        mock.advanceTime(10000)

        for i = 1, 3 do
            local occupants = getVehicleOccupants(vehicles[i])
            for _, copPed in pairs(occupants) do
                killPed(copPed)
            end
            triggerEvent("onVehicleExplode", vehicles[i])
        end
        local remaining = vehicles[4]
        local cop = getVehicleOccupant(remaining, 0)
        assert_not_nil(cop)
        setElementPosition(remaining, 2520, -1688, 13.5)
        setElementPosition(cop, 2520, -1688, 13.5)
        mock.setElementSyncer(remaining, visible)
        mock.setElementSyncer(cop, visible)
        mock.triggerServerEvent(visible, "gtasa:police:reportLOS", resourceRoot, cop, visible, true)
        mock.advanceTime(500)

        mock.clearClientEvents()
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2, "the visible 1-star target keeps its normal 2-unit response")

        local newTargets = {}
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) and veh ~= remaining then
                mock.setElementSyncer(veh, visible)
                triggerEvent("onElementStartSync", veh, visible)
            end
        end
        for _, event in ipairs(mock.getClientEvents()) do
            if event.name == "gtasa:policeSyncState" then
                local payload = event.args[1]
                if payload and payload.vehicle and isPoliceVehicle(payload.vehicle) then
                    newTargets[payload.vehicle] = payload.target
                end
            end
        end
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) and veh ~= remaining then
                assert_eq(newTargets[veh], visible, "new units should prefer the currently visible coop target")
            end
        end
    end)

    it("resends current evade status read-only (R1-09) without remainingDist (R1-12) on requestEvadeStatus", function()
        installMocks()
        loadServerMain()
        local wanted = mock.createPlayer("HudResync", "SERHUDR", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(wanted, 2, "test_hud_resync")
        mock.advanceTime(500)
        mock.clearClientEvents()

        mock.triggerServerEvent(wanted, "gtasa:police:requestEvadeStatus", resourceRoot)
        local statusEvent = nil
        for _, event in ipairs(mock.getClientEvents()) do
            if event.name == "gtasa:police:evadeStatus" then statusEvent = event end
        end
        assert_not_nil(statusEvent, "client resource start should request the cached wanted state again")
        assert_eq(statusEvent.target, wanted)
        assert_eq(statusEvent.args[1].stars, 2)
        assert_eq(statusEvent.args[1].phase, "ACTIVE_PURSUIT")
        assert_nil(statusEvent.args[1].remainingDist, "remainingDist must not be present in evadeStatus")
        assert_eq(statusEvent.args[1].cooldownBoosted, false)

        mock.clearClientEvents()
        mock.triggerServerEvent(wanted, "gtasa:police:requestEvadeStatus", resourceRoot)
        assert_eq(#mock.getClientEvents(), 0, "status resync requests must be throttled")
    end)

    it("adds a drive-by SMG to existing units when wanted level escalates to 3 stars", function()
        installMocks()
        loadServerMain()
        local wanted = mock.createPlayer("EscalatingTarget", "SEREGT", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(wanted, 2, "test_escalation")
        mock.advanceTime(500)
        local peds = {}
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then peds[#peds + 1] = ped end
        end
        assert_eq(#peds, 6)
        assert_eq(getPedWeapon(peds[1], 4), 0)

        setWantedLevel(wanted, 3, "test_escalation")
        mock.advanceTime(500)
        for i = 1, #peds do
            assert_eq(getPedWeapon(peds[i], 4), 29, "promoted cops need the supported drive-by SMG slot")
        end
    end)

    it("[B2] distributes targets round-robin, syncs multi-target, tracks accomplice LOS/decay and dismounts", function()
        installMocks()
        loadServerMain()

        local pA = mock.createPlayer("DriverCoop", "SERB2A", { pos = { 2495, -1688, 13.5 } })
        local pB = mock.createPlayer("AccompliceB", "SERB2B", { pos = { 2496, -1688, 13.5 } })
        local car = createVehicle(411, 2495, -1688, 13.5)
        warpPedIntoVehicle(pA, car, 0)
        warpPedIntoVehicle(pB, car, 1)

        setWantedLevel(pA, 3, "test")
        triggerEvent("onPlayerVehicleEnter", pB, car, 1, nil)
        assert_eq(getWantedLevel(pB), 3)

        mock.clearClientEvents()
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 4)

        -- Verify round-robin primary targets (both pA and pB assigned) AND targets list contains both
        local sawTargetA = false
        local sawTargetB = false
        local sawMultiTargets = false
        local evts = mock.getClientEvents()
        for i = 1, #evts do
            if evts[i].name == "gtasa:policeSyncState" then
                local payload = evts[i].args[1]
                if payload.target == pA then
                    sawTargetA = true
                elseif payload.target == pB then
                    sawTargetB = true
                end
                if type(payload.targets) == "table" and #payload.targets >= 2 then
                    local hasA, hasB = false, false
                    for k = 1, #payload.targets do
                        if payload.targets[k] == pA then
                            hasA = true
                        elseif payload.targets[k] == pB then
                            hasB = true
                        end
                    end
                    if hasA and hasB then
                        sawMultiTargets = true
                    end
                end
            end
        end
        assert_true(sawTargetA)
        assert_true(sawTargetB)
        assert_true(sawMultiTargets)

        -- Grab one cruiser and its cop, move next to stopped car (< 22m), report LOS for BOTH pA and pB
        local cruiser = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                cruiser = v
                break
            end
        end
        assert_not_nil(cruiser)
        local cop = getVehicleOccupant(cruiser, 0)
        assert_not_nil(cop)
        mock.setElementSyncer(cruiser, pA)

        -- Advance 30s, sighting both A and B via vehicle syncer -> resets both to ACTIVE_PURSUIT!
        setElementPosition(cruiser, 2525.0, -1688.0, 13.5)
        setElementPosition(cop, 2525.0, -1688.0, 13.5)
        mock.advanceTime(30000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pA, true)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pB, true)
        mock.advanceTime(60000) -- 90s total (> 85s full 3* escape), but sighting kept both at 3*!
        assert_eq(getWantedLevel(pA), 3)
        assert_eq(getWantedLevel(pB), 3)

        -- When car stops (< 10 km/h) and cruiser is < 22m away, cops dismount to engage (never Busted!)
        setElementVelocity(car, 0, 0, 0)
        setElementPosition(cruiser, 2505.0, -1688.0, 13.5)
        setElementVelocity(cruiser, 0, 0, 0)
        for _ = 1, 6 do
            mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pB, true)
            mock.advanceTime(500)
        end
        assert_false(isElement(getPedOccupiedVehicle(cop)), "cop must dismount near stopped car")
        assert_eq(getWantedLevel(pB), 3, "accomplice must remain wanted in combat (no Busted)")
    end)

    it("[B3] rebinds unit clusterId when coop wanted players separate >200m so neither starves", function()
        local env = installMocks({
            useRealPool = true,
            maxVehicles = 12,
            maxPeds = 24,
            centerX = 2495,
            centerY = -1688,
            extraRings = {
                { cx = 3100, cy = -1688, count = 16, radius = 120 },
            },
        })
        loadServerMain()

        local pA = mock.createPlayer("CoopA", "SERB3A", { pos = { 2495, -1688, 13.5 } })
        local pB = mock.createPlayer("CoopB", "SERB3B", { pos = { 2505, -1688, 13.5 } })
        setWantedLevel(pA, 1, "test")
        setWantedLevel(pB, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Separate B > 200m away (605m) and move one existing unit to follow B
        setElementPosition(pB, 3100, -1688, 13.5)
        local movedVeh = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                movedVeh = v
                setElementPosition(v, 3120, -1688, 13.5)
                local occs = getVehicleOccupants(v)
                for _, occ in pairs(occs) do
                    setElementPosition(occ, 3120, -1688, 13.5)
                end
                break
            end
        end
        assert_not_nil(movedVeh)

        mock.advanceTime(500)

        -- Both clusters should now have 2 units each (total 4 units), and cluster_2 must have police slots!
        assert_eq(getActivePoliceCount(), 4)
        local usageC1 = env.poolMgr.getPoolUsage("cluster_1")
        local usageC2 = env.poolMgr.getPoolUsage("cluster_2")
        assert_eq(usageC1.vehicles.police, 2)
        assert_eq(usageC2.vehicles.police, 2)
    end)

    it("[B4] rejects spoofed reportLOS for out-of-unit target, >120m distance, or different interior", function()
        installMocks({
            centerX = 2495,
            centerY = -1688,
            extraRings = {
                { cx = 3100, cy = -1688, count = 12, radius = 120 },
            },
        })
        loadServerMain()

        local pA = mock.createPlayer("TargetA", "SERB4A", { pos = { 2495, -1688, 13.5 } })
        local pFar = mock.createPlayer("TargetFar", "SERB4B", { pos = { 3100, -1688, 13.5 } })
        setWantedLevel(pA, 1, "test")
        setWantedLevel(pFar, 1, "test")
        mock.advanceTime(500)

        -- Find a cop near pA (not in pFar's cluster)
        local copA = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                local cx = getElementPosition(ped)
                if cx < 2700 then
                    copA = ped
                    break
                end
            end
        end
        assert_not_nil(copA)
        mock.setElementSyncer(copA, pA)

        -- 1) Target outside unit's eligibleTargets (pFar) -> rejected!
        -- Stationary 1* escapes after 10s grace + 25s SEARCH + 20s COOLDOWN = 55s
        mock.advanceTime(50000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pFar, true)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(pFar), 0) -- cleared because spoofed LOS was rejected!

        -- 2) Distance > 75m (155m) -> treated as false / rejected!
        setWantedLevel(pA, 1, "test")
        setElementPosition(copA, 2650, -1688, 13.5) -- 155m away (> 75m)
        mock.advanceTime(50000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(pA), 0) -- cleared because distant LOS was rejected!

        -- 3) Different interior -> treated as false / rejected!
        setWantedLevel(pA, 1, "test")
        setElementPosition(copA, 2497, -1688, 13.5) -- 2m away
        setElementInterior(pA, 1)
        mock.advanceTime(50000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(pA), 0) -- cleared because interior mismatch was rejected!
    end)

    it("[B5] unlinks stolen police vehicle on seat 0 enter and keeps unit anchored on foot cops", function()
        local env = installMocks()
        loadServerMain()

        local p = mock.createPlayer("CarThief", "SERB5", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)
        assert_eq(env.countVehSlots(), 2)

        local stolenVeh = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                stolenVeh = v
                break
            end
        end
        assert_not_nil(stolenVeh)

        -- Eject cop driver and player steals police cruiser (seat 0) while copPass is still in seat 1
        local copDriver = getVehicleOccupant(stolenVeh, 0)
        local copPass = getVehicleOccupant(stolenVeh, 1)
        assert_not_nil(copDriver)
        assert_not_nil(copPass)
        removePedFromVehicle(copDriver)
        warpPedIntoVehicle(p, stolenVeh, 0)
        triggerEvent("onPlayerVehicleEnter", p, stolenVeh, 0, copDriver)

        -- Immediately unlinked AND remaining cop passenger dismounted server-side!
        assert_false(isPoliceVehicle(stolenVeh))
        assert_false(isElement(getPedOccupiedVehicle(copPass)), "remaining cop passenger must dismount on theft")
        assert_eq(env.countVehSlots(), 1)
        assert_true(isPolicePed(copDriver))
        assert_true(isPolicePed(copPass))

        -- Player drives stolen cruiser > 300m away -> foot cops despawn cleanly!
        clearWantedLevel(p, "escape")
        setElementPosition(stolenVeh, 2950, -1688, 13.5)
        setElementPosition(p, 2950, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countPedSlots(), 0)
        -- Stolen vehicle is still occupied by player -> NOT destroyed
        assert_true(isElement(stolenVeh))

        -- Player exits stolen vehicle and walks > 300m away -> empty stolen vehicle despawns (no leak!)
        removePedFromVehicle(p)
        setElementPosition(p, 3300, -1688, 13.5)
        mock.advanceTime(500)
        assert_false(isElement(stolenVeh))
    end)

    it("[B1/B5] tracks passenger-occupied (seat 1) cruiser preserved by despawnUnit in stolenPoliceVehicles", function()
        installMocks()
        loadServerMain()

        local p = mock.createPlayer("Passenger", "SERB15", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
            end
        end
        assert_true(#polVehs >= 2)

        -- Player enters seat 1 (passenger) -> does NOT trigger seat-0 unlink
        local vehA = polVehs[1]
        local copPassA = getVehicleOccupant(vehA, 1)
        if copPassA then
            removePedFromVehicle(copPassA)
        end
        assert_true(warpPedIntoVehicle(p, vehA, 1))
        triggerEvent("onPlayerVehicleEnter", p, vehA, 1, copPassA)
        assert_true(isPoliceVehicle(vehA))

        -- Pool eviction triggers despawnUnit while passenger is in seat 1 -> vehA preserved & tracked!
        triggerEvent("gtasa:onPoolEvictRequest", resourceRoot, "police", { vehA })
        assert_false(isPoliceVehicle(vehA))
        assert_true(isElement(vehA))

        -- Passenger exits vehA and walks > 190m away -> cleanupStolenPoliceVehicles destroys vehA!
        removePedFromVehicle(p)
        setElementPosition(p, 3200, -1688, 13.5)
        mock.advanceTime(500)
        assert_false(isElement(vehA))

        -- Also verify wreck cleanup when preserved passenger vehicle explodes instead of being abandoned
        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        local vehB = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                vehB = v
                break
            end
        end
        assert_not_nil(vehB)
        local copPassB = getVehicleOccupant(vehB, 1)
        if copPassB then
            removePedFromVehicle(copPassB)
        end
        assert_true(warpPedIntoVehicle(p, vehB, 1))
        triggerEvent("onPlayerVehicleEnter", p, vehB, 1, copPassB)
        triggerEvent("gtasa:onPoolEvictRequest", resourceRoot, "police", { vehB })
        assert_true(isElement(vehB))
        triggerEvent("onVehicleExplode", vehB)
        mock.advanceTime(GtasaPoliceData.WRECK_CLEANUP_MS)
        assert_false(isElement(vehB))
    end)

    it("[B6] idles units within 300m after Pay 'n' Spray and despawns >300m or on last player quit", function()
        local env = installMocks()
        loadServerMain()

        local p = mock.createPlayer("Sprayer", "SERB6", { pos = { 2495, -1688, 13.5 } })
        local car = createVehicle(411, 2495, -1688, 13.5)
        warpPedIntoVehicle(p, car, 0)
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Move one cruiser to 50m from player
        local nearVeh = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                nearVeh = v
                setElementPosition(v, 2545, -1688, 13.5)
                local occs = getVehicleOccupants(v)
                for _, occ in pairs(occs) do
                    setElementPosition(occ, 2545, -1688, 13.5)
                end
                break
            end
        end
        assert_not_nil(nearVeh)

        -- Pay 'n' Spray clears wanted level -> cruiser at 50m MUST NOT pop-out; must enter "idle"!
        mock.clearClientEvents()
        triggerEvent("gtasa:onPayNSprayUsed", resourceRoot, car, p, { p })
        mock.advanceTime(500)
        assert_eq(getWantedLevel(p), 0)
        assert_true(getActivePoliceCount() >= 1)
        assert_true(isElement(nearVeh))

        local sawIdleMode = false
        local evts = mock.getClientEvents()
        for i = 1, #evts do
            if evts[i].name == "gtasa:policeSyncState" and evts[i].args[1].mode == "idle" then
                sawIdleMode = true
                break
            end
        end
        assert_true(sawIdleMode)

        -- Move player > 300m away from all cruisers -> all units despawn and release slots!
        setElementPosition(car, 3050, -1688, 13.5)
        setElementPosition(p, 3050, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)

        -- Last player quits while police are 50m away -> allPlayersPosList empty -> immediate despawn!
        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)
        triggerEvent("onPlayerQuit", p)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)
    end)

    it("[M1] attributes destroy_police_vehicle only on valid recent damage or nearby shot", function()
        installMocks()
        loadServerMain()

        local p = mock.createPlayer("FairBlame", "SERM1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("FairBlame2", "SERM1C", { pos = { 2500, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)

        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
            end
        end
        assert_true(#polVehs >= 2)

        -- Case 1: AI cruiser flips & explodes alone far from player (no damage/shot) -> stays 1*!
        triggerEvent("onVehicleExplode", polVehs[1])
        assert_eq(getWantedLevel(p), 1)

        -- Case 2: Spoofed reportVehicleDamage > 60m away is rejected!
        setElementPosition(polVehs[2], 2600, -1688, 13.5) -- 105m away
        mock.triggerServerEvent(p, "gtasa:police:reportVehicleDamage", resourceRoot, polVehs[2])
        triggerEvent("onVehicleExplode", polVehs[2])
        assert_eq(getWantedLevel(p), 1)

        -- Case 3: Spawn fresh units; interior mismatch is rejected, valid <60m damage raises wanted to 3*
        clearWantedLevel(p, "reset")
        setElementPosition(p, 3200, -1688, 13.5)
        setElementPosition(p2, 3200, -1688, 13.5)
        mock.advanceTime(500)
        setElementPosition(p, 2495, -1688, 13.5)
        setElementPosition(p2, 2500, -1688, 13.5)
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)

        local nearVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                nearVehs[#nearVehs + 1] = v
            end
        end
        assert_true(#nearVehs >= 2)

        setElementPosition(nearVehs[1], 2515, -1688, 13.5) -- 20m away (< 60m)
        setElementInterior(p, 1)
        mock.triggerServerEvent(p, "gtasa:police:reportVehicleDamage", resourceRoot, nearVehs[1])
        setElementInterior(p, 0)
        triggerEvent("onVehicleExplode", nearVehs[1])
        assert_eq(getWantedLevel(p), 1)

        -- Server-side 400ms throttle per (player, veh): p reports, then p2 reports, then p within 400ms is throttled
        setElementPosition(nearVehs[2], 2515, -1688, 13.5)
        mock.triggerServerEvent(p, "gtasa:police:reportVehicleDamage", resourceRoot, nearVehs[2])
        mock.advanceTime(100)
        mock.triggerServerEvent(p2, "gtasa:police:reportVehicleDamage", resourceRoot, nearVehs[2])
        mock.advanceTime(100) -- 200ms since p's first report (< 400ms) -> throttled!
        mock.triggerServerEvent(p, "gtasa:police:reportVehicleDamage", resourceRoot, nearVehs[2])
        triggerEvent("onVehicleExplode", nearVehs[2])
        assert_eq(getWantedLevel(p2), 3)
        assert_eq(getWantedLevel(p), 1)
    end)

    it("[M1b] does not fall back to blaming innocent nearby shooter when recent vehicle attacker died", function()
        installMocks()
        loadServerMain()

        local attacker = mock.createPlayer("DeadAttacker", "SERM1BA", { pos = { 2495, -1688, 13.5 } })
        local bystander = mock.createPlayer("InnocentShooter", "SERM1BB", { pos = { 2510, -1688, 13.5 } })
        setWantedLevel(attacker, 1, "test")
        mock.advanceTime(500)

        local targetVeh = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                targetVeh = v
                break
            end
        end
        assert_not_nil(targetVeh)
        setElementPosition(targetVeh, 2500, -1688, 13.5)

        -- Attacker damages the police vehicle, then dies (e.g. own explosion)
        mock.triggerServerEvent(attacker, "gtasa:police:reportVehicleDamage", resourceRoot, targetVeh)
        killPed(attacker)

        -- Innocent bystander fires a weapon nearby (< 60m) before the cruiser explodes
        mock.triggerServerEvent(bystander, "gtasa:police:reportPublicShot", resourceRoot, false)
        assert_eq(getWantedLevel(bystander), 0)

        -- Cruiser explodes within window -> must return nil without blaming bystander!
        triggerEvent("onVehicleExplode", targetVeh)
        assert_eq(getWantedLevel(bystander), 0)
    end)

    it("[M2] caps spawned peds to Rhino (432) 1-seat capacity and cleans up ped if warpPedIntoVehicle fails", function()
        local env = installMocks({ enable_army_rhino = true })
        loadServerMain()

        local p = mock.createPlayer("TankTarget", "SERM2", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 6, "test")
        mock.advanceTime(500)

        -- Find spawned Rhino(s) and verify each has exactly 1 occupant and zero stranded police peds outside
        local rhinoCount = 0
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) and getElementModel(v) == 432 then
                rhinoCount = rhinoCount + 1
                local occs = getVehicleOccupants(v)
                local occCount = 0
                for _ in pairs(occs) do
                    occCount = occCount + 1
                end
                assert_eq(occCount, 1)
            end
        end
        assert_true(rhinoCount >= 1)

        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                assert_true(isElement(getPedOccupiedVehicle(ped)))
            end
        end

        -- Test failed warpPedIntoVehicle -> ped destroyed and slot released immediately!
        clearWantedLevel(p, "reset")
        setElementPosition(p, 3050, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countPedSlots(), 0)

        local origWarp = _G.warpPedIntoVehicle
        _G.warpPedIntoVehicle = function(ped, veh, seat)
            if seat >= 1 then
                return false
            end
            return origWarp(ped, veh, seat)
        end

        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        _G.warpPedIntoVehicle = origWarp

        local units, peds, vehs = getActivePoliceCount()
        assert_eq(units, 2)
        assert_eq(vehs, 2)
        assert_eq(peds, 2) -- only seat 0 survived; seat 1 failed warp & was destroyed
        assert_eq(env.countPedSlots(), 2)
    end)

    it("[M3] ignores players inside interiors for street spawns and spawns LSPD after exiting to LS", function()
        installMocks({
            centerX = 2495,
            centerY = -1688,
            extraRings = {
                { cx = 285.8, cy = -41.5, count = 12, radius = 120 },
            },
        })
        loadServerMain()

        -- Player robs Ammu-Nation inside interior 1 at Countryside skybox coords (285.8, -41.5, 1001.5)
        local p = mock.createPlayer("InteriorRobber", "SERM3", { pos = { 285.8, -41.5, 1001.5 } })
        setElementInterior(p, 1, 285.8, -41.5, 1001.5)
        setWantedLevel(p, 3, "ammu_robbery")

        mock.advanceTime(1000)
        -- Stars preserved, ZERO Rangers spawned in Countryside!
        assert_eq(getWantedLevel(p), 3)
        assert_eq(getActivePoliceCount(), 0)

        -- Player exits to Los Santos (interior 0) -> LSPD (596) spawns normally!
        setElementInterior(p, 0, 2495, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 4)
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                assert_eq(getElementModel(v), 596)
            end
        end
    end)

    it("[M4] zeroes HUD wanted stars for all connected players on onResourceStop", function()
        installMocks()
        loadServerMain()

        local p1 = mock.createPlayer("HudPlayer1", "SERM4A", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("HudPlayer2", "SERM4B", { pos = { 2500, -1688, 13.5 } })
        setWantedLevel(p1, 3, "test")
        setWantedLevel(p2, 5, "test")
        assert_eq(getPlayerWantedLevel(p1), 3)
        assert_eq(getPlayerWantedLevel(p2), 5)

        triggerEvent("onResourceStop", resourceRoot)
        assert_eq(getPlayerWantedLevel(p1), 0)
        assert_eq(getPlayerWantedLevel(p2), 0)
    end)

    it("handles onElementStopSync release, reportPedAssault (2*), and gtasa:hostileTarget self-defense", function()
        installMocks()
        loadServerMain()

        local p1 = mock.createPlayer("Fighter", "SERF1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("OldSyncer", "SEROS", { pos = { 2500, -1688, 13.5 } })

        -- 1) Self-defense: killing an armed civilian who has gtasa:hostileTarget == p1 does NOT add kill_civilian
        local armedHostile = createPed(28, 2498, -1688, 13.5)
        setElementData(armedHostile, "gtasa:hostileTarget", p1)
        killPed(armedHostile, p1, 22)
        assert_eq(getWantedLevel(p1), 0)

        -- Killing an innocent civilian without gtasa:hostileTarget raises wanted to 2* (kill_civilian)
        local innocentCiv = createPed(20, 2499, -1688, 13.5)
        killPed(innocentCiv, p1, 22)
        assert_eq(getWantedLevel(p1), 2)
        clearWantedLevel(p1, "reset")

        -- 2) Spawn 1* police, then assault police ped via gtasa:police:reportPedAssault -> raises to 2*!
        setWantedLevel(p1, 1, "test")
        mock.advanceTime(500)

        local cruiser = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                cruiser = v
                break
            end
        end
        assert_not_nil(cruiser)
        local cop = getVehicleOccupant(cruiser, 0)
        assert_not_nil(cop)
        setElementPosition(cruiser, 2505, -1688, 13.5)
        setElementPosition(cop, 2505, -1688, 13.5)

        -- Spoofed reportPedAssault on non-police ped must be ignored
        local nonCop = createPed(21, 2502, -1688, 13.5)
        mock.triggerServerEvent(p1, "gtasa:police:reportPedAssault", resourceRoot, nonCop, 22)
        assert_eq(getWantedLevel(p1), 1)

        -- Valid reportPedAssault on police ped raises to 2* (police_assault) and records vehicleLastAttacker
        mock.triggerServerEvent(p1, "gtasa:police:reportPedAssault", resourceRoot, cop, 22)
        assert_eq(getWantedLevel(p1), 2)

        -- 3) onElementStopSync on police vehicle or ped sends mode = "release" to oldSyncer
        mock.clearClientEvents()
        triggerEvent("onElementStopSync", cruiser, p2)
        local evts = mock.getClientEvents()
        local sawRelease = false
        for i = 1, #evts do
            if evts[i].name == "gtasa:policeSyncState"
                and evts[i].target == p2
                and evts[i].args[1].mode == "release" then
                sawRelease = true
                break
            end
        end
        assert_true(sawRelease)
    end)

    it("enforces a global shooter budget across split Syncers and clears both owners", function()
        installMocks()
        loadServerMain()

        local target = mock.createPlayer("WantedCoop", "SERGS1", { pos = { 2495, -1688, 13.5 } })
        local syncerB = mock.createPlayer("CoopSyncer", "SERGS2", { pos = { 2510, -1688, 13.5 } })

        -- 2* keeps three cruisers (six peds) while the global shooter cap remains three.
        setWantedLevel(target, 2, "test")
        mock.clearClientEvents()
        mock.advanceTime(500)

        local units, pedCount, vehCount = getActivePoliceCount()
        assert_eq(units, 3)
        assert_eq(vehCount, 3)
        assert_eq(pedCount, 6)

        -- Collect initial canShoot state per ped from gtasa:policeSyncState
        local latestCanShoot = {}
        local evts = mock.getClientEvents()
        for i = 1, #evts do
            if evts[i].name == "gtasa:policeSyncState" then
                local pl = evts[i].args[1]
                if pl and pl.ped then
                    assert_eq(type(pl.canShoot), "boolean")
                    latestCanShoot[pl.ped] = pl.canShoot
                end
            end
        end

        local initialTrue, initialFalse = 0, 0
        for _, v in pairs(latestCanShoot) do
            if v == true then
                initialTrue = initialTrue + 1
            else
                initialFalse = initialFalse + 1
            end
        end
        assert_eq(initialTrue, 3, "2* cap must allow exactly 3 simultaneous shooters globally on spawn")
        assert_eq(initialFalse, 3, "remaining cops at 2* must receive canShoot = false")

        -- Split the nearest cruiser crew across two different Syncers.
        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
            end
        end
        assert_eq(#polVehs, 3)

        local veh1, veh2, veh3 = polVehs[1], polVehs[2], polVehs[3]
        -- Put the first crew CLOSE (15m -> dismount), then order remaining cruisers by distance.
        setElementPosition(veh1, 2510, -1688, 13.5)
        setElementVelocity(veh1, 0, 0, 0)
        setElementPosition(veh2, 2605, -1688, 13.5)
        setElementVelocity(veh2, 0, 0, 0)
        setElementPosition(veh3, 2625, -1688, 13.5)
        setElementVelocity(veh3, 0, 0, 0)

        local v1c0, v1c1 = getVehicleOccupant(veh1, 0), getVehicleOccupant(veh1, 1)
        local v2c0, v2c1 = getVehicleOccupant(veh2, 0), getVehicleOccupant(veh2, 1)
        local v3c0, v3c1 = getVehicleOccupant(veh3, 0), getVehicleOccupant(veh3, 1)

        -- Assign the second vehicle's passenger to a different ped Syncer.
        mock.setElementSyncer(veh1, target)
        mock.setElementSyncer(v1c0, target)
        mock.setElementSyncer(v1c1, target)
        mock.setElementSyncer(veh2, target)
        mock.setElementSyncer(v2c0, target)
        mock.setElementSyncer(v2c1, syncerB)
        mock.setElementSyncer(veh3, target)
        mock.setElementSyncer(v3c0, target)
        mock.setElementSyncer(v3c1, target)

        mock.clearClientEvents()
        mock.advanceTime(500)

        local updatedEvts = mock.getClientEvents()
        local sentToTarget, sentToSyncerB = false, false
        for i = 1, #updatedEvts do
            if updatedEvts[i].name == "gtasa:policeSyncState" then
                if updatedEvts[i].target == target then
                    sentToTarget = true
                elseif updatedEvts[i].target == syncerB then
                    sentToSyncerB = true
                end
                local pl = updatedEvts[i].args[1]
                if pl and pl.ped then
                    assert_eq(type(pl.canShoot), "boolean")
                    latestCanShoot[pl.ped] = pl.canShoot
                end
            end
        end

        local finalTrue, finalFalse = 0, 0
        for _, cop in ipairs({ v1c0, v1c1, v2c0, v2c1, v3c0, v3c1 }) do
            if latestCanShoot[cop] == true then
                finalTrue = finalTrue + 1
            else
                finalFalse = finalFalse + 1
            end
        end
        assert_eq(finalTrue, 3, "across 2 syncers, global cap must remain strictly 3 shooters at 2*")
        assert_eq(finalFalse, 3, "across 2 syncers, three cops must be denied shooter slots")
        -- Dismounted foot cops take two slots; the remaining slot goes to the passenger.
        assert_true(latestCanShoot[v1c0], "dismounted foot cop 0 near target must have canShoot = true")
        assert_true(latestCanShoot[v1c1], "dismounted foot cop 1 near target must have canShoot = true")
        assert_true(latestCanShoot[v2c1], "passenger synced on another client must get the third slot")
        assert_false(latestCanShoot[v2c0], "remaining cruiser driver must be denied")
        assert_false(latestCanShoot[v3c0] or latestCanShoot[v3c1], "farthest cruiser crew must be denied")
        assert_true(sentToTarget or sentToSyncerB)

        -- R2 split-syncer check: v2c1 has pedSyncer == syncerB and vehSyncer == target.
        -- Transitioning to idle MUST deliver gtasa:policeSyncState(mode="idle", canShoot=false) to BOTH syncers!
        mock.clearClientEvents()
        clearWantedLevel(target)
        local idleEvts = mock.getClientEvents()
        local sawV2c1IdleOnPedSyncer, sawV2c1IdleOnVehSyncer = false, false
        for i = 1, #idleEvts do
            if idleEvts[i].name == "gtasa:policeSyncState" then
                local pl = idleEvts[i].args[1]
                if pl and pl.ped == v2c1 and pl.mode == "idle" and pl.canShoot == false then
                    if idleEvts[i].target == syncerB then
                        sawV2c1IdleOnPedSyncer = true
                    elseif idleEvts[i].target == target then
                        sawV2c1IdleOnVehSyncer = true
                    end
                end
            end
        end
        assert_true(sawV2c1IdleOnPedSyncer, "split-syncer: ped syncer (syncerB) must receive idle state for v2c1")
        assert_true(sawV2c1IdleOnVehSyncer, "split-syncer: veh syncer (target) must ALSO receive idle state for v2c1")

        -- R3 handleElementStopSync: must NOT release surviving syncer in split-syncer or dismounted foot cops
        -- Case 1: v2c0 loses ped sync from target while target still syncs veh2 -> NO release to target
        mock.setElementSyncer(v2c0, syncerB)
        mock.setElementSyncer(veh2, target)
        mock.clearClientEvents()
        triggerEvent("onElementStopSync", v2c0, target)
        local stopPedEvts = mock.getClientEvents()
        assert_eq(#stopPedEvts, 0, "stopSync on ped must NOT send release while oldSyncer still syncs occupied veh")

        -- Case 2: veh2 loses vehicle sync from syncerB while syncerB still syncs v2c0 & v2c1 -> NO release for them
        mock.setElementSyncer(veh2, target)
        mock.clearClientEvents()
        triggerEvent("onElementStopSync", veh2, syncerB)
        local stopVehEvts = mock.getClientEvents()
        assert_eq(#stopVehEvts, 0, "stopSync on veh must NOT send release for peds still synced by oldSyncer")

        -- Case 3: veh1 (empty after dismount, v1c0/v1c1 on foot synced by target) stops sync on target -> NO release
        mock.setElementSyncer(veh1, syncerB)
        mock.clearClientEvents()
        triggerEvent("onElementStopSync", veh1, target)
        local stopEmptyVehEvts = mock.getClientEvents()
        assert_eq(#stopEmptyVehEvts, 0, "stopSync on empty cruiser must NOT release foot cops still synced by target")

        -- Case 4: when oldSyncer truly loses BOTH ped and vehicle sync -> DOES send release
        mock.setElementSyncer(v2c0, target)
        mock.setElementSyncer(veh2, target)
        mock.clearClientEvents()
        triggerEvent("onElementStopSync", v2c0, syncerB)
        local trueReleaseEvts = mock.getClientEvents()
        assert_eq(#trueReleaseEvts, 1)
        assert_eq(trueReleaseEvts[1].target, syncerB)
        assert_eq(trueReleaseEvts[1].args[1].ped, v2c0)
        assert_eq(trueReleaseEvts[1].args[1].mode, "release")
    end)

    it("[W1-3] uses findPathCoords, amortizes A* to <=3/tick, preserves unchanged routes, and validates stuck replan",
        function()
            local env = installMocks()
            loadServerMain()

            local wanted = mock.createPlayer("AmortTarget", "SERW13A", { pos = { 2495, -1688, 13.5 } })
            local nonSyncer = mock.createPlayer("SpoofClient", "SERW13B", { pos = { 2500, -1688, 13.5 } })

            -- 5* spawns 6 vehicles -> 6 initial findPathCoords calls (and 0 legacy findPath calls)
            setWantedLevel(wanted, 5, "test_w13_amort")
            mock.advanceTime(500)
            assert_eq(getActivePoliceCount(), 6)
            assert_eq(#env.findPathCoordsCalls, 6)
            assert_eq(#env.findPathCalls, 0)

            -- Clear counters, keep target stationary past INTERCEPT_REFRESH_MS (2000ms) -> 0 A* recalculations!
            for i = #env.findPathCoordsCalls, 1, -1 do
                env.findPathCoordsCalls[i] = nil
            end
            mock.clearClientEvents()
            mock.advanceTime(2500)
            assert_eq(#env.findPathCoordsCalls, 0, "stationary target (<=20m) must not recalculate A*")

            -- Move target > 20m away and report fresh LOS so units route to the new position
            local polVehs = {}
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) then
                    polVehs[#polVehs + 1] = v
                end
            end
            assert_eq(#polVehs, 6)
            local firstCop = getVehicleOccupant(polVehs[1], 0)
            assert_not_nil(firstCop)
            -- Place polVehs[1] 35m from wanted's new position (>22m dismount range, <=70m LOS range)
            setElementPosition(polVehs[1], 2505, -1688, 13.5)
            setElementPosition(firstCop, 2505, -1688, 13.5)
            mock.setElementSyncer(firstCop, wanted)
            mock.setElementSyncer(polVehs[1], wanted)
            setElementPosition(wanted, 2540, -1688, 13.5) -- moved 45m (> 20m)
            mock.triggerServerEvent(wanted, "gtasa:police:reportLOS", resourceRoot, firstCop, wanted, true)

            -- Single 500ms tick must cap A* refreshes at strictly 3 units!
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 3, "amortized A* must refresh at most 3 units per 500ms tick")
            assert_eq(env.findPathCoordsCalls[1].maxSteps, GtasaPoliceData.INTERCEPT_MAX_STEPS)

            -- Next 500ms tick refreshes the remaining 3 units via round-robin cursor!
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 6, "round-robin cursor must refresh the next 3 units on tick 2")

            -- Subsequent tick without further >20m movement makes 0 extra A* calls
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 6)

            -- reportStuckReplan validation: non-syncer spoof is rejected (0 A* calls)
            mock.triggerServerEvent(nonSyncer, "gtasa:police:reportStuckReplan", resourceRoot, firstCop)
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 6, "non-syncer reportStuckReplan must be rejected")

            -- Valid syncer reportStuckReplan forces immediate replan on next tick, then throttles for 4s
            mock.triggerServerEvent(wanted, "gtasa:police:reportStuckReplan", resourceRoot, firstCop)
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 7, "valid syncer reportStuckReplan must trigger replan")

            -- Duplicate within 4s throttle is ignored
            mock.triggerServerEvent(wanted, "gtasa:police:reportStuckReplan", resourceRoot, firstCop)
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 7, "reportStuckReplan must enforce 4s per-unit throttle")

            -- Off-screen stuck recycle: >120m from all players and out of LOS recycles safely on next tick
            local farVeh = polVehs[2]
            local farCop = getVehicleOccupant(farVeh, 0)
            assert_not_nil(farCop)
            setElementPosition(farVeh, 2675, -1688, 13.5) -- 135m from wanted, 175m from nonSyncer (> 120m, <= 190m)
            setElementPosition(farCop, 2675, -1688, 13.5)
            mock.setElementSyncer(farVeh, wanted)
            mock.advanceTime(2500) -- expire fresh LOS (> 2000ms)
            mock.triggerServerEvent(wanted, "gtasa:police:reportStuckReplan", resourceRoot, farCop)
            mock.advanceTime(500)
            assert_false(isPoliceVehicle(farVeh), "far off-screen stuck unit (>120m, no LOS) should recycle safely")
        end
    )

    it("[W1-3 R1] rejects dismounted vehicle-only syncer on reportLOS/reportStuckReplan and non-ped copPed",
        function()
            local env = installMocks()
            loadServerMain()

            local clientA = mock.createPlayer("FootSyncer", "SERW13FA", { pos = { 2495, -1688, 13.5 } })
            local clientB = mock.createPlayer("VehOnlySyncer", "SERW13FB", { pos = { 2500, -1688, 13.5 } })

            setWantedLevel(clientA, 1, "test_dismount_sec")
            mock.advanceTime(500)

            local cruiser = nil
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) then
                    cruiser = v
                    break
                end
            end
            assert_not_nil(cruiser)
            local cop = getVehicleOccupant(cruiser, 0)
            assert_not_nil(cop)

            -- Dismount cop so getPedOccupiedVehicle(cop) == nil; clientA syncs cop, clientB syncs only unit.vehicle
            removePedFromVehicle(cop)
            setElementPosition(cop, 2505, -1688, 13.5)
            setElementPosition(cruiser, 2540, -1688, 13.5)
            mock.setElementSyncer(cop, clientA)
            mock.setElementSyncer(cruiser, clientB)

            -- Keep clear counter for A* calls
            for i = #env.findPathCoordsCalls, 1, -1 do
                env.findPathCoordsCalls[i] = nil
            end

            -- clientB (syncing only unit.vehicle while cop is on foot) MUST be rejected for reportStuckReplan
            local debugBefore = #mock.getDebugLog()
            mock.triggerServerEvent(clientB, "gtasa:police:reportStuckReplan", resourceRoot, cop)
            mock.advanceTime(500)
            assert_eq(#env.findPathCoordsCalls, 0, "veh-only syncer of dismounted cop must not trigger stuck replan")
            local sawReplanReject = false
            local logs = mock.getDebugLog()
            for i = debugBefore + 1, #logs do
                if string.find(logs[i].text, "reportStuckReplan rejeitado", 1, true) then
                    sawReplanReject = true
                    break
                end
            end
            assert_true(sawReplanReject, "veh-only syncer of dismounted cop must log reportStuckReplan rejection")

            -- clientB MUST also be rejected for reportLOS (must not reset 55s 1* escape!)
            mock.advanceTime(50000)
            assert_eq(getWantedLevel(clientA), 1)
            local losLogBefore = #mock.getDebugLog()
            mock.triggerServerEvent(clientB, "gtasa:police:reportLOS", resourceRoot, cop, clientA, true)
            local sawLosReject = false
            logs = mock.getDebugLog()
            for i = losLogBefore + 1, #logs do
                if string.find(logs[i].text, "reportLOS rejeitado", 1, true) then
                    sawLosReject = true
                    break
                end
            end
            assert_true(sawLosReject, "veh-only syncer of dismounted cop must be rejected on reportLOS")

            -- Remaining 6s without valid LOS -> clears to 0* (proving clientB's spoofed LOS was ignored)
            mock.advanceTime(6000)
            assert_eq(getWantedLevel(clientA), 0, "spoofed LOS from veh-only syncer must not reset wanted escape")

            -- Finding 4: reportStuckReplan with a non-ped element (vehicle) must check policePeds BEFORE isPedDead
            local origIsPedDead = _G.isPedDead
            local nonPedCalls = 0
            _G.isPedDead = function(el)
                if isElement(el) and getElementType(el) ~= "ped" and getElementType(el) ~= "player" then
                    nonPedCalls = nonPedCalls + 1
                end
                return origIsPedDead(el)
            end
            mock.triggerServerEvent(clientB, "gtasa:police:reportStuckReplan", resourceRoot, cruiser)
            _G.isPedDead = origIsPedDead
            assert_eq(nonPedCalls, 0, "handleReportStuckReplan must check policePeds[copPed] before calling isPedDead")
        end
    )

    it("[W1-3 R1] replans partial A* paths periodically for stationary target and stops once complete", function()
        local env = installMocks({ returnPartialPath = true })
        loadServerMain()

        local wanted = mock.createPlayer("PartialTarget", "SERW13PP", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(wanted, 5, "test_partial_path") -- 6 vehicles
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 6)
        assert_eq(#env.findPathCoordsCalls, 6)

        -- Clear call counter; keep target completely stationary past INTERCEPT_REFRESH_MS (2000ms)
        for i = #env.findPathCoordsCalls, 1, -1 do
            env.findPathCoordsCalls[i] = nil
        end
        mock.advanceTime(1500) -- 1500ms < 2000ms -> 0 replans yet
        assert_eq(#env.findPathCoordsCalls, 0)

        -- At 2000ms elapsed: partial paths MUST replan, amortized to max 3 units/tick!
        mock.advanceTime(500)
        assert_eq(#env.findPathCoordsCalls, 3, "partial path units must replan at 2000ms (max 3/tick)")

        -- Next 500ms tick replans the remaining 3 partial-path units!
        mock.advanceTime(500)
        assert_eq(#env.findPathCoordsCalls, 6, "remaining 3 partial-path units must replan on next tick")

        -- Now A* returns complete paths ending at goalNode.id
        env.returnPartialPath = false
        for i = #env.findPathCoordsCalls, 1, -1 do
            env.findPathCoordsCalls[i] = nil
        end
        -- Wait for periodic refresh to complete all 6 units (2000ms + 500ms)
        mock.advanceTime(2500)
        assert_eq(#env.findPathCoordsCalls, 6, "all 6 units should complete their paths once full route is available")

        -- Once paths are complete (isPartialPath == false) and target stays stationary -> 0 further replans!
        for i = #env.findPathCoordsCalls, 1, -1 do
            env.findPathCoordsCalls[i] = nil
        end
        mock.advanceTime(3000)
        assert_eq(#env.findPathCoordsCalls, 0, "complete paths with stationary target must not keep replanning")
    end)

    it("[W2-2] refreshes LKP on crime (R1-15), keeps requestEvadeStatus read-only (R1-09), fixes POL-EXPL-1/2 & radar",
        function()
            local env = installMocks()
            env.cfg.police_radar_cones = true
            loadServerMain()

            local p = mock.createPlayer("ExplRadar", "SERW22A", { pos = { 2495, -1688, 13.5 } })
            local innocent = mock.createPlayer("Innocent", "SERW22B", { pos = { 2500, -1688, 13.5 } })

            -- 1) POL-EXPL-2: Separate shotThrottle and explosionThrottle
            -- Fire a gunshot (creates witness so 1* is triggered), then 200ms later report explosion!
            createPed(20, 2505, -1688, 13.5)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, false)
            assert_eq(getWantedLevel(p), 1)

            mock.advanceTime(200) -- within 1000ms shotThrottle, but explosionThrottle is independent!
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2510, -1688, 13.5, 2)
            assert_eq(getWantedLevel(p), 2, "explosion 200ms after gunshot must NOT be blocked by shotThrottle")

            -- Distant explosion (> 120m) is rejected
            mock.advanceTime(7000)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2700, -1688, 13.5, 2)
            assert_eq(getWantedLevel(p), 2, "explosion > 120m from player must be rejected")

            -- POL-EXPL-1: Passive vehicle explosion (type 4..7) without recent explosive fire is rejected,
            -- EVEN immediately after a normal bullet gunshot OR after another explosion (no chaining!)
            mock.advanceTime(7000) -- clear 6s explosion crime cooldown
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, false) -- normal bullet shot
            mock.advanceTime(200)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2510, -1688, 13.5, 4)
            assert_eq(
                getWantedLevel(p),
                2,
                "normal bullet shot must NOT unlock vehicle explosion (type 4..7)"
            )

            -- Explosion type 2 (RPG/grenade) must NOT chain-unlock a subsequent vehicle explosion (type 4)
            mock.advanceTime(2000)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2510, -1688, 13.5, 2)
            assert_eq(getWantedLevel(p), 3, "direct explosive (type 2) raises 2* -> 3*")
            mock.advanceTime(6500) -- clear 6s crime cooldown (still no explosive fire reported!)
            -- Even if tested right after type 2 with fresh cooldown: report explosive fire is required for type 4..7
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2510, -1688, 13.5, 4)
            assert_eq(getWantedLevel(p), 3, "vehicle explosion (type 4) without reportExplosiveFire must be rejected")

            -- Legacy reportPublicShot(false, true) must NOT write lastExplosiveFireAt (single writer)
            mock.advanceTime(1800)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, false, true)
            mock.advanceTime(200)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2510, -1688, 13.5, 4)
            assert_eq(
                getWantedLevel(p),
                3,
                "legacy reportPublicShot(false, true) must NOT unlock vehicle explosion (type 4)"
            )

            -- Explicit gtasa:police:reportExplosiveFire unlocks vehicle explosion (type 4) within 3000ms -> 4*!
            mock.triggerServerEvent(p, "gtasa:police:reportExplosiveFire", resourceRoot)
            mock.advanceTime(300)
            mock.triggerServerEvent(p, "gtasa:police:reportPublicShot", resourceRoot, true, 2510, -1688, 13.5, 4)
            assert_eq(getWantedLevel(p), 4, "reportExplosiveFire must unlock vehicle explosion (type 4) within 3s")

            -- Reset back to 2* for subsequent R1-15 test
            setWantedLevel(p, 2, "reset_for_r15")

            -- 2) R1-15: New crime updates LKP to new player position & resets COOLDOWN -> ACTIVE_PURSUIT
            mock.advanceTime(10500) -- enters SEARCH (2* R = 260m)
            setElementPosition(p, 2780, -1688, 13.5) -- exits 260m Search Zone (285m > 260m) -> COOLDOWN
            mock.advanceTime(500)
            setElementPosition(p, 2850, -1688, 13.5)
            addCrime(p, "rob_ammu_nation")
            assert_eq(getWantedLevel(p), 3)
            mock.clearClientEvents()
            mock.advanceTime(500)
            local sawNewLkp = false
            local sawActiveAfterCrime = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1].phase == "ACTIVE_PURSUIT" then
                    sawActiveAfterCrime = true
                end
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].lkpX
                    and math.abs(ev.args[1].lkpX - 2850) < 1.0 then
                    sawNewLkp = true
                end
            end
            assert_true(sawActiveAfterCrime, "new crime must reset phase to ACTIVE_PURSUIT")
            assert_true(sawNewLkp, "new crime must refresh LKP to new player coordinates (R1-15)")

            -- 3) R1-09: requestEvadeStatus is strictly read-only (does not mutate stars or phase)
            setElementPosition(p, 2495, -1688, 13.5)
            setWantedLevel(p, 1, "test_readonly")
            mock.advanceTime(500) -- caches ACTIVE_PURSUIT
            mock.advanceTime(10000) -- now in SEARCH (cached)
            -- Move player outside Search Zone BEFORE the next 500ms server tick:
            -- a mutating handler would advance FSM into COOLDOWN; a read-only handler must keep SEARCH!
            setElementPosition(p, 2750, -1688, 13.5)
            mock.advanceTime(100) -- < 500ms tick interval
            mock.clearClientEvents()
            mock.triggerServerEvent(p, "gtasa:police:requestEvadeStatus", resourceRoot)
            local resyncStatus = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    resyncStatus = ev.args[1]
                end
            end
            assert_not_nil(resyncStatus)
            assert_eq(resyncStatus.phase, "SEARCH", "read-only requestEvadeStatus must not mutate SEARCH -> COOLDOWN")
            assert_eq(resyncStatus.stars, 1)
            assert_nil(resyncStatus.remainingDist)

            -- 4) Tactical radarState sent ONLY to wanted players, with showCones synced via gtasa:onConfigChanged
            mock.clearClientEvents()
            mock.advanceTime(500)
            local wantedRadar, innocentRadar = nil, nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:radarState" then
                    if ev.target == p then wantedRadar = ev.args[1] end
                    if ev.target == innocent then innocentRadar = ev.args[1] end
                end
            end
            assert_not_nil(wantedRadar, "wanted player must receive gtasa:police:radarState")
            assert_nil(innocentRadar, "innocent 0* player must not receive gtasa:police:radarState")
            assert_true(wantedRadar.showCones == true)
            assert_true(type(wantedRadar.units) == "table" and #wantedRadar.units >= 1)

            mock.clearClientEvents()
            triggerEvent("gtasa:onConfigChanged", resourceRoot, "police_radar_cones", false)
            local conesOffRadar = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:radarState" and ev.target == p then
                    conesOffRadar = ev.args[1]
                end
            end
            assert_not_nil(conesOffRadar)
            assert_false(conesOffRadar.showCones)
        end
    )

    it("[W2-2] assigns distributed search nodes (>40m apart) in SEARCH and advances on <18m arrival", function()
        installMocks({
            centerX = 2495,
            centerY = -1688,
            ringRadius = 110,
            nodeCount = 16,
        })
        loadServerMain()

        local p = mock.createPlayer("SearchTarget", "SERW22S", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test_dist_sweep") -- 2 units
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Set distinct positions for both cruisers and enter SEARCH after 10s arrival grace
        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
                local cop = getVehicleOccupant(v, 0)
                mock.setElementSyncer(v, p)
                if cop then mock.setElementSyncer(cop, p) end
            end
        end
        assert_eq(#polVehs, 2)

        mock.clearClientEvents()
        mock.advanceTime(10000) -- enters SEARCH

        local assignedByVeh = {}
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:policeSyncState" then
                local pl = ev.args[1]
                if pl and pl.vehicle and type(pl.lkpX) == "number" and type(pl.lkpY) == "number" then
                    assignedByVeh[pl.vehicle] = { x = pl.lkpX, y = pl.lkpY }
                end
            end
        end
        local t1 = assignedByVeh[polVehs[1]]
        local t2 = assignedByVeh[polVehs[2]]
        assert_not_nil(t1, "unit 1 must receive a SEARCH target node")
        assert_not_nil(t2, "unit 2 must receive a SEARCH target node")
        local spacing = GtasaPoliceData.dist2D(t1.x, t1.y, t2.x, t2.y)
        assert_true(
            spacing > GtasaPoliceData.SEARCH_NODE_MIN_UNIT_SPACING,
            "2 SEARCH units must receive distinct nodes spaced > 40m apart (got " .. tostring(spacing) .. "m)"
        )

        -- Move unit 1 within < 18m of its assigned search node -> server must assign a NEW node > 40m from unit 2!
        setElementPosition(polVehs[1], t1.x + 5, t1.y, 13.5)
        for _, cop in pairs(getVehicleOccupants(polVehs[1])) do
            setElementPosition(cop, t1.x + 5, t1.y, 13.5)
        end
        mock.clearClientEvents()
        mock.advanceTime(500)

        local nextT1 = nil
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:policeSyncState" then
                local pl = ev.args[1]
                if pl and pl.vehicle == polVehs[1] and type(pl.lkpX) == "number" then
                    nextT1 = { x = pl.lkpX, y = pl.lkpY }
                end
            end
        end
        assert_not_nil(nextT1, "reaching < 18m of search node must assign a new search node")
        assert_true(
            GtasaPoliceData.dist2D(nextT1.x, nextT1.y, t1.x, t1.y) > 10.0,
            "new search node must differ from reached node"
        )
        assert_true(
            GtasaPoliceData.dist2D(nextT1.x, nextT1.y, t2.x, t2.y) > GtasaPoliceData.SEARCH_NODE_MIN_UNIT_SPACING,
            "new search node must stay > 40m away from unit 2's target"
        )
    end)

    it("[W2-2] isolates coop players: Player A in ACTIVE_PURSUIT does not block Player B escaping COOLDOWN", function()
        installMocks({
            centerX = 2495,
            centerY = -1688,
            extraRings = { { cx = 3100, cy = -1688, count = 16, radius = 120 } },
        })
        loadServerMain()

        local pA = mock.createPlayer("CoopActive", "SERW22CA", { pos = { 2495, -1688, 13.5 } })
        local pB = mock.createPlayer("CoopEscape", "SERW22CB", { pos = { 2500, -1688, 13.5 } })
        setWantedLevel(pA, 3, "test_coop_iso")
        setWantedLevel(pB, 3, "test_coop_iso")
        mock.advanceTime(500)

        -- Grab a cop near pA and keep reporting LOS ONLY on pA
        local copA = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                copA = ped
                break
            end
        end
        assert_not_nil(copA)
        setElementPosition(copA, 2515, -1688, 13.5)
        mock.setElementSyncer(copA, pA)

        -- Player B flees outside Search Zone (600m away), while Player A stays in sight of copA
        setElementPosition(pB, 3100, -1688, 13.5)
        for _ = 1, 52 do -- 52 * 1000ms = 52s (> 10s grace + 40s 3* COOLDOWN)
            mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
            mock.advanceTime(1000)
        end

        assert_eq(getWantedLevel(pA), 3, "Player A under continuous LOS must stay at 3*")
        assert_eq(getWantedLevel(pB), 0, "Player B outside Search Zone must complete COOLDOWN and escape 3* -> 0*")
    end)

    it("[W3-1] assigns PURSUER/INTERCEPTOR/SEARCHER roles and routes INTERCEPTOR to projected road node ahead",
        function()
            installMocks({
                centerX = 2495,
                centerY = -1688,
                ringRadius = 115,
                nodeCount = 16,
                extraRings = {
                    { cx = 2595, cy = -1688, count = 8, radius = 25 }, -- Road nodes ~100m East ahead of moving target
                },
            })
            loadServerMain()

            local p = mock.createPlayer("Speeder", "SERW31I", { pos = { 2495, -1688, 13.5 } })
            local car = createVehicle(411, 2495, -1688, 13.5, 0, 0, 270) -- Facing East
            setElementVelocity(car, 0.4, 0, 0) -- 72 km/h (20 m/s) East -> 5s lead = +100m East (2595, -1688)
            warpPedIntoVehicle(p, car, 0)

            mock.clearClientEvents()
            setWantedLevel(p, 3, "test_w3_roles") -- 4 units
            mock.advanceTime(500)
            assert_eq(getActivePoliceCount(), 4)

            -- Collect latest sync payloads by vehicle
            local byVeh = {}
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicle then
                    byVeh[ev.args[1].vehicle] = ev.args[1]
                end
            end

            local pursuerCount = 0
            local interceptorCount = 0
            local interceptorProjected = false
            for _, pl in pairs(byVeh) do
                if pl.role == "PURSUER" then
                    pursuerCount = pursuerCount + 1
                elseif pl.role == "INTERCEPTOR" then
                    interceptorCount = interceptorCount + 1
                    local wps = pl.waypoints
                    if type(wps) == "table" and #wps > 0 then
                        local lastWp = wps[#wps]
                        -- Projected node ~100m East (x > 2560) instead of current player x = 2495!
                        if lastWp.x > 2560 then
                            interceptorProjected = true
                        end
                    end
                end
            end
            assert_eq(pursuerCount, 2, "4 cruisers in ACTIVE_PURSUIT must assign 2 PURSUERs")
            assert_eq(interceptorCount, 2, "4 cruisers in ACTIVE_PURSUIT must assign 2 INTERCEPTORs")
            assert_true(
                interceptorProjected,
                "INTERCEPTOR must receive A* waypoints routed to road node projected ahead of velocity vector"
            )

            -- Enter SEARCH after 10s arrival grace -> all units switch to SEARCHER
            mock.clearClientEvents()
            mock.advanceTime(10000)
            local searchRoles = {}
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicle then
                    searchRoles[ev.args[1].vehicle] = ev.args[1].role
                end
            end
            local searcherCount = 0
            for _, role in pairs(searchRoles) do
                assert_eq(role, "SEARCHER", "SEARCH phase must assign SEARCHER to all active units")
                searcherCount = searcherCount + 1
            end
            assert_true(searcherCount >= 2, "SEARCH must sync SEARCHER role to active units")
        end
    )

    it("[W3-1] activates Vehicle Swap Stealth out of LOS (one-time notice) and clears on <=25m recognition or crime",
        function()
            installMocks()
            loadServerMain()

            local p = mock.createPlayer("Swapper", "SERW31S", { pos = { 2495, -1688, 13.5 } })
            local carA = createVehicle(411, 2495, -1688, 13.5)
            local carB = createVehicle(560, 2498, -1688, 13.5)
            local carC = createVehicle(415, 2501, -1688, 13.5)

            warpPedIntoVehicle(p, carA, 0)
            setWantedLevel(p, 2, "test_swap_stealth")
            mock.advanceTime(500)

            -- Grab a police ped and sync it to p
            local cop = nil
            for _, ped in ipairs(getElementsByType("ped")) do
                if isPolicePed(ped) then
                    cop = ped
                    break
                end
            end
            assert_not_nil(cop)
            mock.setElementSyncer(cop, p)

            -- Confirm player is seen in carA at 20m
            setElementPosition(cop, 2515, -1688, 13.5)
            mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
            mock.advanceTime(500)

            -- Break LOS (> 2000ms LOS_EXPIRE_MS)
            mock.advanceTime(2500)

            -- Re-entering SAME carA out of LOS must NOT activate vehicleSwapStealth
            removePedFromVehicle(p)
            warpPedIntoVehicle(p, carA, 0)
            local chatBeforeSame = #mock.getChatLog()
            triggerEvent("onPlayerVehicleEnter", p, carA, 0, nil)
            assert_eq(#mock.getChatLog(), chatBeforeSame, "re-entering same seen vehicle must not trigger swap notice")

            -- Swapping to NEW carB out of LOS activates vehicleSwapStealth + sends ONE-TIME chat notice!
            removePedFromVehicle(p)
            warpPedIntoVehicle(p, carB, 0)
            local chatBeforeSwap1 = #mock.getChatLog()
            mock.clearClientEvents()
            triggerEvent("onPlayerVehicleEnter", p, carB, 0, nil)

            local swapNoticeCount = 0
            local chatAfterSwap1 = mock.getChatLog()
            for i = chatBeforeSwap1 + 1, #chatAfterSwap1 do
                local msg = chatAfterSwap1[i]
                if msg.visibleTo == p and string.find(string.lower(msg.text), "trocado fora de visao") then
                    swapNoticeCount = swapNoticeCount + 1
                end
            end
            assert_eq(swapNoticeCount, 1, "swapping vehicle out of LOS must send one-time stealth chat notice")

            local sawSyncStealth = false
            local sawEvadeStealth = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicleSwapStealth == true then
                    sawSyncStealth = true
                elseif ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].vehicleSwapStealth == true then
                    sawEvadeStealth = true
                end
            end
            assert_true(sawSyncStealth, "vehicleSwapStealth=true must be synced to police Syncer")
            assert_true(sawEvadeStealth, "vehicleSwapStealth=true must be included in evadeStatus")

            -- Swapping while dismounting onto foot for a tick, entering carC, and returning to carB
            -- MUST keep vehicleSwapStealth=true and emit EXACTLY 1 chat notice total!
            removePedFromVehicle(p)
            mock.advanceTime(600)
            warpPedIntoVehicle(p, carC, 0)
            triggerEvent("onPlayerVehicleEnter", p, carC, 0, nil)
            removePedFromVehicle(p)
            warpPedIntoVehicle(p, carB, 0)
            triggerEvent("onPlayerVehicleEnter", p, carB, 0, nil)

            local totalSwapNotices = 0
            local chatAfterAllSwaps = mock.getChatLog()
            for i = chatBeforeSwap1 + 1, #chatAfterAllSwaps do
                local msg = chatAfterAllSwaps[i]
                if msg.visibleTo == p and string.find(string.lower(msg.text), "trocado fora de visao") then
                    totalSwapNotices = totalSwapNotices + 1
                end
            end
            assert_eq(totalSwapNotices, 1, "dismounting + swapping carC -> carB must keep exactly 1 chat notice")

            local function queryStealthFromEvadeStatus()
                mock.clearClientEvents()
                mock.triggerServerEvent(p, "gtasa:police:requestEvadeStatus", resourceRoot)
                local lastPayload = nil
                for _, ev in ipairs(mock.getClientEvents()) do
                    if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                        lastPayload = ev.args[1]
                    end
                end
                assert_not_nil(lastPayload, "requestEvadeStatus must return evadeStatus payload")
                return lastPayload.vehicleSwapStealth
            end

            assert_true(
                queryStealthFromEvadeStatus(),
                "vehicleSwapStealth must remain true after dismounting for 600ms, entering carC, and returning to carB"
            )

            -- Move back into carC (stealth still active, 0 extra notices) for 54m / 19m LOS checks
            removePedFromVehicle(p)
            warpPedIntoVehicle(p, carC, 0)
            mock.clearClientEvents()
            triggerEvent("onPlayerVehicleEnter", p, carC, 0, nil)
            local enterCarCEvade = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    enterCarCEvade = ev.args[1]
                end
            end
            assert_not_nil(enterCarCEvade)
            assert_true(enterCarCEvade.vehicleSwapStealth, "stealth must be true before 55m LOS test")

            -- Distant LOS report at 54m (> 40m stealth range) is rejected by server while vehicleSwapStealth active
            setElementPosition(cop, 2555, -1688, 13.5) -- 54m from carC at x=2501
            mock.advanceTime(600)
            mock.clearClientEvents()
            mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
            mock.advanceTime(500)
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p and ev.args[1] then
                    assert_true(ev.args[1].vehicleSwapStealth, "54m LOS must not clear stealth in evadeStatus")
                elseif ev.name == "gtasa:policeSyncState" and ev.args[1] then
                    assert_true(ev.args[1].vehicleSwapStealth, "54m LOS must not clear stealth in policeSyncState")
                end
            end
            assert_true(
                queryStealthFromEvadeStatus(),
                "vehicleSwapStealth must remain true after 54m LOS report (rejected by 40m stealth clamp)"
            )

            -- Close recognition at 19m (<= 25m) MUST transition vehicleSwapStealth true -> false!
            setElementPosition(cop, 2520, -1688, 13.5) -- 19m from carC
            mock.advanceTime(600)
            mock.clearClientEvents()
            mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
            mock.advanceTime(500)
            local sawClearedSync = false
            local sawClearedEvade = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicleSwapStealth == false then
                    sawClearedSync = true
                elseif ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].vehicleSwapStealth == false then
                    sawClearedEvade = true
                end
            end
            assert_true(
                sawClearedSync,
                "close LOS recognition (<=25m) must clear vehicleSwapStealth in policeSyncState"
            )
            assert_true(
                sawClearedEvade,
                "close LOS recognition (<=25m) must clear vehicleSwapStealth in evadeStatus"
            )

            -- Re-activate stealth out of LOS on carB, confirm true, then commit new crime -> clears true -> false!
            mock.advanceTime(2500)
            removePedFromVehicle(p)
            warpPedIntoVehicle(p, carB, 0)
            mock.clearClientEvents()
            triggerEvent("onPlayerVehicleEnter", p, carB, 0, nil)
            local reactivatedEvade = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    reactivatedEvade = ev.args[1]
                end
            end
            assert_not_nil(reactivatedEvade, "re-entering carB out of LOS must emit evadeStatus")
            assert_true(
                reactivatedEvade.vehicleSwapStealth,
                "vehicleSwapStealth must be reactivated on carB before crime"
            )

            mock.clearClientEvents()
            addCrime(p, "public_shooting")
            mock.advanceTime(500)
            local sawClearedOnCrime = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].vehicleSwapStealth == false then
                    sawClearedOnCrime = true
                end
            end
            assert_true(sawClearedOnCrime, "committing a new crime must clear vehicleSwapStealth")

            -- Re-activate stealth on carC and commit same crime WITHIN cooldown -> MUST still clear stealth!
            mock.advanceTime(1200)
            removePedFromVehicle(p)
            warpPedIntoVehicle(p, carC, 0)
            mock.clearClientEvents()
            triggerEvent("onPlayerVehicleEnter", p, carC, 0, nil)
            local stealthBeforeCooldownCrime = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p then
                    stealthBeforeCooldownCrime = ev.args[1]
                end
            end
            assert_not_nil(stealthBeforeCooldownCrime, "re-entering carC out of LOS must emit evadeStatus")
            assert_true(
                stealthBeforeCooldownCrime.vehicleSwapStealth,
                "stealth must be active on carC before cooldown crime"
            )

            mock.clearClientEvents()
            local _, cdChanged = addCrime(p, "public_shooting")
            assert_false(cdChanged, "second public_shooting within 8000ms must hit crime cooldown")
            mock.advanceTime(500)
            local sawClearedSyncOnCooldown = false
            local sawClearedEvadeOnCooldown = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicleSwapStealth == false then
                    sawClearedSyncOnCooldown = true
                elseif ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].vehicleSwapStealth == false then
                    sawClearedEvadeOnCooldown = true
                end
            end
            assert_true(
                sawClearedSyncOnCooldown,
                "crime during cooldown must still clear vehicleSwapStealth in policeSyncState"
            )
            assert_true(
                sawClearedEvadeOnCooldown,
                "crime during cooldown must still clear vehicleSwapStealth in evadeStatus"
            )
        end
    )

    it("[W3-1] accelerates COOLDOWN at 1.75x when stationary (<10 km/h) outside cones >4s and resets on speed/cone",
        function()
            installMocks({
                centerX = 2495,
                centerY = -1688,
                ringRadius = 115,
                nodeCount = 16,
            })
            loadServerMain()

            local p = mock.createPlayer("Hider", "SERW31H", { pos = { 2495, -1688, 13.5 } })
            local car = createVehicle(411, 2495, -1688, 13.5)
            warpPedIntoVehicle(p, car, 0)
            setWantedLevel(p, 1, "test_hidden_cd") -- COOLDOWN_MS[1] = 20000ms, SEARCH_ZONE_RADIUS[1] = 140m
            mock.advanceTime(500)

            -- Expire 10s arrival grace -> SEARCH, then exit 140m Search Zone -> COOLDOWN (outside all police cones)
            mock.advanceTime(10000)
            setElementPosition(car, 2750, -1688, 13.5)
            setElementPosition(p, 2750, -1688, 13.5)
            setElementVelocity(car, 0, 0, 0)
            mock.advanceTime(500) -- enters COOLDOWN and primes hiddenSinceMs

            -- Stay stationary for 4500ms (> 4000ms) -> cooldownBoosted must become true!
            mock.clearClientEvents()
            mock.advanceTime(4500)
            local sawBoosted = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].phase == "COOLDOWN"
                    and ev.args[1].cooldownBoosted == true then
                    sawBoosted = true
                end
            end
            assert_true(sawBoosted, "staying <10 km/h outside cones for >4s in COOLDOWN must set cooldownBoosted=true")

            -- Accelerate to > 15 km/h (0.15 * 180 = 27 km/h) -> cooldownBoosted MUST turn off immediately!
            setElementVelocity(car, 0.15, 0, 0)
            mock.clearClientEvents()
            mock.advanceTime(500)
            local sawBoostOff = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].phase == "COOLDOWN"
                    and ev.args[1].cooldownBoosted == false then
                    sawBoostOff = true
                end
            end
            assert_true(sawBoostOff, "accelerating > 15 km/h in COOLDOWN must disable cooldownBoosted")

            -- Entering a police unit's frontal vision cone while stationary must also disable cooldownBoosted!
            setElementVelocity(car, 0, 0, 0)
            mock.advanceTime(4500) -- re-activate boost
            local polVeh = nil
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) then
                    polVeh = v
                    break
                end
            end
            assert_not_nil(polVeh)
            setElementPosition(polVeh, 2750, -1738, 13.5) -- 50m South of player at (2750, -1688)
            setElementRotation(polVeh, 0, 0, 0)           -- Facing North directly at player (inside +-60 deg cone)
            mock.clearClientEvents()
            mock.advanceTime(500)
            local sawConeReset = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:police:evadeStatus" and ev.target == p
                    and ev.args[1] and ev.args[1].phase == "COOLDOWN"
                    and ev.args[1].cooldownBoosted == false then
                    sawConeReset = true
                end
            end
            assert_true(sawConeReset, "being inside a police unit's vision cone must disable cooldownBoosted")

            -- Fresh 1* COOLDOWN stayed stationary the entire time: finishes in ~1/1.75 after 4s (< 15s vs 20s)
            setElementPosition(polVeh, 2495, -1688, 13.5)
            setElementPosition(car, 2495, -1688, 13.5)
            setElementPosition(p, 2495, -1688, 13.5)
            setElementVelocity(car, 0, 0, 0)
            setWantedLevel(p, 1, "test_hidden_cd_fast")
            mock.advanceTime(10500) -- SEARCH
            setElementPosition(car, 2750, -1688, 13.5)
            setElementPosition(p, 2750, -1688, 13.5)
            mock.advanceTime(500) -- enters COOLDOWN (t_cd = 0)
            -- 4s at 1.0x (= 4000ms) + 9.5s at 1.75x (= 16625ms) = 20625ms >= 20000ms -> escaped by 13.5s..14s!
            mock.advanceTime(14000)
            assert_eq(
                getWantedLevel(p),
                0,
                "1* COOLDOWN (20s) hidden at 1.75x after 4s must finish within 14s (well under 20s)"
            )
        end
    )

    it("[P3] spawns max 1 COOLDOWN_SCOUT ahead (140..250m) with street patrol and renews waypoints at <22m",
        function()
            -- Main ring around initial LKP (2495, -1688), plus a 190m ring around COOLDOWN escape area (3200, -1688)
            installMocks({
                centerX = 2495,
                centerY = -1688,
                ringRadius = 115,
                nodeCount = 16,
                extraRings = {
                    { cx = 3200, cy = -1688, radius = 190, count = 24 },
                },
            })
            loadServerMain()

            local p = mock.createPlayer("ScoutEvader", "SERP3SC", { pos = { 2495, -1688, 13.5 } })
            local car = createVehicle(411, 2495, -1688, 13.5, 0, 0, 270) -- Facing East
            warpPedIntoVehicle(p, car, 0)
            setWantedLevel(p, 2, "test_cooldown_scout") -- 2* R = 260m
            mock.advanceTime(500)

            -- Enter SEARCH after 10s arrival grace
            mock.advanceTime(10000)

            -- Escape far East to (3200, -1688) moving East at 36 km/h (vx = 0.2) -> enters COOLDOWN,
            -- old units >420m away despawn, leaving 0 units within 260m -> spawns 1 COOLDOWN_SCOUT ahead!
            setElementPosition(car, 3200, -1688, 13.5)
            setElementPosition(p, 3200, -1688, 13.5)
            setElementVelocity(car, 0.2, 0, 0)
            setElementRotation(car, 0, 0, 270)
            mock.clearClientEvents()
            mock.advanceTime(500)

            assert_eq(
                getActivePoliceCount(),
                1,
                "COOLDOWN with 0 units within 260m must spawn exactly 1 COOLDOWN_SCOUT"
            )

            -- Subsequent ticks must NEVER spawn a 2nd scout while 1 unit is within 260m
            mock.advanceTime(500)
            mock.advanceTime(500)
            assert_eq(getActivePoliceCount(), 1, "COOLDOWN must not spawn a 2nd scout while 1 unit is within 260m")

            local scoutVeh = nil
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) then
                    scoutVeh = v
                    break
                end
            end
            assert_not_nil(scoutVeh, "expected spawned COOLDOWN_SCOUT vehicle")
            local sx, sy = getElementPosition(scoutVeh)
            local distToPlayer = GtasaPoliceData.dist2D(sx, sy, 3200, -1688)
            assert_true(
                distToPlayer >= 140 and distToPlayer <= 250,
                "COOLDOWN_SCOUT must spawn within 140..250m of player (got " .. tostring(distToPlayer) .. "m)"
            )
            local dotAhead = (sx - 3200) / distToPlayer -- Moving East (+1, 0)
            assert_true(dotAhead > 0.35, "COOLDOWN_SCOUT must spawn in frontal half-plane ahead of player")

            -- Inspect sync payload: role=SEARCHER, 4..6 patrol waypoints via getNextNode, never player's real position
            local scoutPayload = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicle == scoutVeh then
                    scoutPayload = ev.args[1]
                end
            end
            assert_not_nil(scoutPayload, "COOLDOWN_SCOUT must emit policeSyncState")
            assert_eq(scoutPayload.role, "SEARCHER")
            assert_eq(scoutPayload.pursuitPhase, "COOLDOWN")
            assert_true(
                type(scoutPayload.waypoints) == "table"
                    and #scoutPayload.waypoints >= 4
                    and #scoutPayload.waypoints <= 6,
                "COOLDOWN_SCOUT must receive 4..6 street patrol waypoints"
            )
            assert_true(
                GtasaPoliceData.dist2D(scoutPayload.lkpX, scoutPayload.lkpY, 3200, -1688) > 30.0,
                "COOLDOWN_SCOUT must NOT know or route to the player's real position"
            )
            for i = 1, #scoutPayload.waypoints do
                local wp = scoutPayload.waypoints[i]
                assert_true(
                    GtasaPoliceData.dist2D(wp.x, wp.y, 3200, -1688) > 30.0,
                    "COOLDOWN_SCOUT patrol waypoints must stay on nearby streets, not player coords"
                )
            end

            -- Move scout to < 22m (20m) from its searchTargetNode -> server immediately renews patrol waypoints!
            local oldGoalX, oldGoalY = scoutPayload.lkpX, scoutPayload.lkpY
            local scoutCop = getVehicleOccupant(scoutVeh, 0)
            mock.setElementSyncer(scoutVeh, p)
            if scoutCop then mock.setElementSyncer(scoutCop, p) end
            setElementPosition(scoutVeh, oldGoalX + 19.0, oldGoalY, 13.5)
            if scoutCop then setElementPosition(scoutCop, oldGoalX + 19.0, oldGoalY, 13.5) end
            mock.clearClientEvents()
            mock.advanceTime(500)

            local renewedPayload = nil
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" and ev.args[1] and ev.args[1].vehicle == scoutVeh then
                    renewedPayload = ev.args[1]
                end
            end
            assert_not_nil(renewedPayload, "approaching <22m of patrol end must immediately renew patrol route")
            assert_true(
                type(renewedPayload.waypoints) == "table" and #renewedPayload.waypoints >= 4,
                "renewed COOLDOWN patrol must provide fresh waypoints"
            )
            assert_true(
                GtasaPoliceData.dist2D(renewedPayload.lkpX, renewedPayload.lkpY, oldGoalX, oldGoalY) > 10.0,
                "renewed COOLDOWN patrol target must advance beyond reached node"
            )
        end
    )

    it("[S3] spawns police units on uphill road segments with positive pitch (rotX > 0) and slope Z clearance",
        function()
            installMocks()

            -- Override nav exports with an explicit uphill road segment in the spawn ring (120m North of player)
            local spawnNode = { id = 5001, type = "vehicle", x = 2495, y = -1568, z = 10.0 }
            local uphillNext = { id = 5002, type = "vehicle", x = 2495, y = -1588, z = 15.0 }
            local flatAnchor = { id = 5003, type = "vehicle", x = 2495, y = -1688, z = 15.0 }
            local byId = { [5001] = spawnNode, [5002] = uphillNext, [5003] = flatAnchor }

            mock.registerExport("gtasa_nav", "getNodeById", function(_t, id) return byId[id] end)
            mock.registerExport("gtasa_nav", "getNextNode", function(_t, curId)
                if curId == 5001 then
                    return { id = uphillNext.id, x = uphillNext.x, y = uphillNext.y, z = uphillNext.z }
                end
                return nil
            end)
            mock.registerExport("gtasa_nav", "getNodesInRing", function(_t, _x, _y, _z, _minR, _maxR)
                return { spawnNode }
            end)
            mock.registerExport("gtasa_nav", "findNearestNode", function() return flatAnchor end)
            mock.registerExport("gtasa_nav", "findPathCoords", function()
                return {
                    { id = spawnNode.id, x = spawnNode.x, y = spawnNode.y, z = spawnNode.z },
                    { id = uphillNext.id, x = uphillNext.x, y = uphillNext.y, z = uphillNext.z },
                }
            end)

            loadServerMain()

            local p = mock.createPlayer("HillFugitive", "SERS3H", { pos = { 2495, -1688, 15.0 } })
            setWantedLevel(p, 1, "test")
            mock.advanceTime(500)

            local spawnedVeh = nil
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) then
                    spawnedVeh = v
                    break
                end
            end
            assert_not_nil(spawnedVeh)

            local _, _, vz = getElementPosition(spawnedVeh)
            local rx, ry = getElementRotation(spawnedVeh)
            local expectedPitch = math.deg(math.atan2(5.0, 20.0))

            assert_true(rx > 0, "uphill road spawn must pitch nose up (rotX > 0)")
            assert_near(rx, expectedPitch, 1e-3)
            assert_near(ry, 0, 1e-4)
            assert_true(vz >= spawnNode.z + 1.25, "spawn Z must include base 1.25 clearance")
            assert_near(vz, spawnNode.z + 1.25 + 0.80, 1e-4)
        end
    )
end)

-- ============================================================================
-- 3. Client Syncer Controller Tests (c_police_sync.lua)
-- ============================================================================
describe("gtasa_police :: client Syncer controller", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    afterEach(function()
        if resourceRoot and isElement(resourceRoot) then
            triggerEvent("onClientResourceStop", resourceRoot)
        end
        _G.isElementSyncer = nil
        _G.setPedControlState = nil
        _G.setPedAnalogControlState = nil
        _G.setPedAimTarget = nil
        _G.isLineOfSightClear = nil
        _G.isVehicleOnGround = nil
        _G.getElementDistanceFromCentreOfMassToBaseOfModel = nil
        _G.localPlayer = nil
    end)

    it("controls Syncer-owned police peds, brakes near foot target, delays 800ms before burst fire, and reports LOS",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}
            local losReturn = true

            _G.localPlayer = mock.createPlayer("LocalSync", "SERL", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el)
                return syncerMap[el] == true
            end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.setPedAimTarget = function()
                return true
            end
            _G.isLineOfSightClear = function()
                return losReturn
            end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportVehicleDamage", true)
            addEvent("gtasa:police:reportPedAssault", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = mock.createPlayer("Target", "SERT", { pos = { 100, 110, 13.5 } })
            local copDriver = createPed(280, 100, 100, 13.5)
            local copNonSync = createPed(280, 100, 102, 13.5)
            local patrolVeh = createVehicle(596, 100, 100, 13.5)
            giveWeapon(copDriver, 25, 999, true)
            warpPedIntoVehicle(copDriver, patrolVeh, 0)

            -- Syncer is on patrolVeh (even if copDriver syncer is false) -> must still control copDriver!
            syncerMap[patrolVeh] = true
            syncerMap[copDriver] = false
            syncerMap[copNonSync] = false

            -- Cop in vehicle < 22m from foot target brakes hard (handbrake=true, enter_exit=false) for server dismount
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copDriver,
                vehicle = patrolVeh,
                target = suspect,
                stars = 2,
                mode = "chase",
                waypoints = {},
            })
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copNonSync,
                vehicle = nil,
                target = suspect,
                stars = 2,
                mode = "chase",
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(controls[copDriver] and controls[copDriver]["handbrake"] == true)
            assert_false(controls[copDriver]["enter_exit"] == true)
            assert_near(analogControls[copDriver]["brake_reverse"] or 0, 1.0, 1e-4)
            assert_nil(controls[copNonSync])

            -- Now cop is on foot at 10m with 2*: aims immediately, waits 800ms before 1st shot, then fires burst
            syncerMap[copDriver] = true
            removePedFromVehicle(copDriver)
            setElementPosition(copDriver, 100, 100, 13.5)
            mock.advanceTime(240) -- 240ms after dismount (< 800ms first-shot delay)
            assert_true(controls[copDriver]["aim_weapon"] == true)
            assert_false(controls[copDriver]["fire"] == true)

            mock.advanceTime(960) -- Covers the 800ms delay at the 200ms Syncer cadence.
            assert_true(controls[copDriver]["aim_weapon"] == true)
            assert_true(controls[copDriver]["fire"] == true)

            -- Verify LOS reported to server via gtasa:police:reportLOS
            local srvEvts = mock.getServerEvents()
            local losReports = 0
            for i = 1, #srvEvts do
                if srvEvts[i].name == "gtasa:police:reportLOS" then
                    losReports = losReports + 1
                end
            end
            assert_true(losReports >= 1)

            -- Mode "release" clears all controls immediately
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copDriver,
                mode = "release",
            })
            assert_false(controls[copDriver]["fire"] == true)
            assert_false(controls[copDriver]["aim_weapon"] == true)
        end
    )

    it("activates 3*+ gang drive-by, 6* Rhino cannon (5200ms cooldown, 14..68m, max 1/target), and 3D obstacle rays",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalSyncAdv", "SERLA", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el)
                return syncerMap[el] == true
            end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.isLineOfSightClear = function()
                return true
            end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportVehicleDamage", true)
            addEvent("gtasa:police:reportPedAssault", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) 3*+ Gang Drive-By on moving target vehicle at 25m
            local suspect = mock.createPlayer("DrivebyTarget", "SERDT", { pos = { 100, 125, 13.5 } })
            local suspectCar = createVehicle(411, 100, 125, 13.5)
            setElementVelocity(suspectCar, 0, 0.2, 0) -- 36 km/h
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local patrolVeh = createVehicle(596, 100, 100, 13.5)
            setElementRotation(patrolVeh, 0, 0, 0)
            local copDriver = createPed(280, 100, 100, 13.5)
            local copPass = createPed(280, 100, 100, 13.5)
            giveWeapon(copDriver, 29, 999, true) -- MP5 slot 4
            giveWeapon(copPass, 31, 999, true)   -- M4 slot 5
            warpPedIntoVehicle(copDriver, patrolVeh, 0)
            warpPedIntoVehicle(copPass, patrolVeh, 1)
            syncerMap[patrolVeh] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copDriver,
                vehicle = patrolVeh,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                waypoints = {},
            })
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copPass,
                vehicle = patrolVeh,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                waypoints = {},
            })

            -- Simulate moving patrol cruiser while testing 800ms drive-by burst delay (avoid 750ms stall FSM)
            mock.advanceTime(600)
            setElementPosition(patrolVeh, 100, 98, 13.5)
            mock.advanceTime(600) -- past 800ms first-shot delay
            assert_true(isPedDoingGangDriveby(copDriver))
            assert_true(controls[copDriver]["vehicle_fire"] == true)
            assert_false(isPedDoingGangDriveby(copPass), "rifle-only passenger must not enter native gang drive-by")
            assert_false(controls[copPass]["vehicle_fire"] == true)
            giveWeapon(copPass, 29, 999, true) -- Compatible SMG slot 4.
            setElementPosition(patrolVeh, 100, 100, 13.5)
            mock.advanceTime(500)
            setElementPosition(patrolVeh, 100, 98, 13.5)
            mock.advanceTime(500) -- Start the shot delay after the valid weapon is available.
            setElementPosition(patrolVeh, 100, 100, 13.5)
            assert_true(isPedDoingGangDriveby(copPass), "passenger should switch to its compatible SMG")
            assert_true(controls[copPass]["vehicle_fire"] == true)

            -- 2) Obstacle raycasts: ignores target's vehicle (ramming!), detects wall on center ray and contours left
            local rayHitElem = suspectCar
            mock.setProcessLineOfSightHandler(function(sx, _sy, _sz, ex)
                -- Only hit on the center ray (straight North: ex == sx), leaving side feelers clear to contour
                if math.abs(ex - sx) > 0.5 then
                    return false
                end
                return true, 100, 104.8, 13.8, rayHitElem, 0, -1, 0
            end)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            -- Target vehicle is ignored by obstacle ray -> steer stays 0 (straight ramming!)
            assert_near(analogControls[copDriver]["vehicle_left"] or 0, 0, 1e-4)

            -- Now obstacle is a building/wall (hitElem == nil, normalZ = 0 < 0.75) -> contours!
            rayHitElem = nil
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[copDriver]["vehicle_left"] or 0) > 0.5
                    or (analogControls[copDriver]["vehicle_right"] or 0) > 0.5
            )
            mock.setProcessLineOfSightHandler(nil)

            -- 3) 6* Rhino (432): rotates turret, fires 1-tick pulse with 5200ms cooldown, max 1 Rhino per target
            local rhino1 = createVehicle(432, 100, 100, 13.5, 0, 0, 0)
            local rhino2 = createVehicle(432, 104, 100, 13.5, 0, 0, 0)
            local tankCop1 = createPed(287, 100, 100, 13.5)
            local tankCop2 = createPed(287, 104, 100, 13.5)
            warpPedIntoVehicle(tankCop1, rhino1, 0)
            warpPedIntoVehicle(tankCop2, rhino2, 0)
            syncerMap[rhino1] = true
            syncerMap[rhino2] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = tankCop1,
                vehicle = rhino1,
                target = suspect,
                targets = { suspect },
                stars = 6,
                mode = "chase",
                waypoints = {},
            })
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = tankCop2,
                vehicle = rhino2,
                target = suspect,
                targets = { suspect },
                stars = 6,
                mode = "chase",
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local firedCount = (controls[tankCop1] and controls[tankCop1]["vehicle_fire"] and 1 or 0)
                + (controls[tankCop2] and controls[tankCop2]["vehicle_fire"] and 1 or 0)
            assert_eq(firedCount, 1, "at most 1 Rhino may fire at the same target on a single tick")
            local nativeFireAccepted = false
            for _, entry in ipairs(mock.getDebugLog()) do
                if string.find(entry.text, "Rhino vehicle_fire control accepted", 1, true) then
                    nativeFireAccepted = true
                end
            end
            assert_true(nativeFireAccepted, "Rhino diagnostics should expose the native vehicle_fire control result")

            -- Next tick (within 5200ms cooldown): rising-edge pulse drops back to false
            local firstShooter = (controls[tankCop1] and controls[tankCop1]["vehicle_fire"]) and tankCop1 or tankCop2
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_false(controls[firstShooter]["vehicle_fire"] == true)

            -- 4) onClientPedDamage on resourceRoot relays gtasa:police:reportPedAssault with 400ms throttle
            mock.clearServerEvents()
            triggerEvent("onClientPedDamage", copDriver, localPlayer, 24, 3, 25)
            triggerEvent("onClientPedDamage", copDriver, localPlayer, 24, 3, 25) -- throttled (<400ms)
            local assaultEvts = 0
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportPedAssault" and ev.args[1] == copDriver then
                    assaultEvts = assaultEvts + 1
                end
            end
            assert_eq(assaultEvts, 1)
        end
    )

    it("[B2/B6/M5] reports multi-target LOS, idles passively, and skips behind/close waypoints on refresh", function()
        local controls = {}
        local analogControls = {}
        local syncerMap = {}

        _G.localPlayer = mock.createPlayer("LocalSyncM5", "SERLM5", { pos = { 100, 100, 13.5 } })
        _G.isElementSyncer = function(el)
            return syncerMap[el] == true
        end
        _G.setPedControlState = function(ped, ctrl, val)
            controls[ped] = controls[ped] or {}
            controls[ped][ctrl] = val
        end
        _G.setPedAnalogControlState = function(ped, ctrl, val)
            analogControls[ped] = analogControls[ped] or {}
            analogControls[ped][ctrl] = val
        end
        _G.setPedAimTarget = function()
            return true
        end
        _G.isLineOfSightClear = function()
            return true
        end

        addEvent("gtasa:police:reportLOS", true)
        addEvent("gtasa:police:reportPublicShot", true)
        addEvent("gtasa:police:reportVehicleDamage", true)

        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local suspectA = mock.createPlayer("SuspectA", "SERSA", { pos = { 100, 260, 13.5 } })
        local suspectB = mock.createPlayer("SuspectB", "SERSB", { pos = { 102, 260, 13.5 } })
        local suspectCar = createVehicle(411, 100, 260, 13.5)
        warpPedIntoVehicle(suspectA, suspectCar, 0)
        warpPedIntoVehicle(suspectB, suspectCar, 1)

        local copDriver = createPed(280, 100, 100, 13.5)
        local patrolVeh = createVehicle(596, 100, 100, 13.5)
        setElementRotation(patrolVeh, 0, 0, 0) -- Facing North (0, +1)
        warpPedIntoVehicle(copDriver, patrolVeh, 0)
        syncerMap[copDriver] = true

        -- M5: Send waypoint refresh where wp1 is BEHIND the cruiser (y = 75, dot < 0),
        -- wp2 is within WAYPOINT_REACH_DIST (< 14m, y = 105), and wp3 is straight AHEAD (y = 180).
        -- Cruiser must skip wp1 & wp2 and steer straight ahead (zero U-turn!) toward wp3!
        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = copDriver,
            vehicle = patrolVeh,
            target = suspectA,
            targets = { suspectA, suspectB },
            stars = 3,
            mode = "chase",
            waypoints = {
                { id = 1, x = 100, y = 75, z = 13.5 },
                { id = 2, x = 100, y = 105, z = 13.5 },
                { id = 3, x = 100, y = 180, z = 13.5 },
            },
        })

        mock.advanceTime(600)
        -- Steering toward wp3 (100, 180) from (100, 100) facing North (0 deg) => steer == 0 (no U-turn!)
        assert_near(analogControls[copDriver]["vehicle_left"] or 0, 0, 1e-4)
        assert_near(analogControls[copDriver]["vehicle_right"] or 0, 0, 1e-4)
        assert_true((analogControls[copDriver]["accelerate"] or 0) > 0.5)

        -- B2: Verify client reported LOS for BOTH suspectA and suspectB!
        local srvEvts = mock.getServerEvents()
        local reportedA, reportedB = false, false
        for i = 1, #srvEvts do
            if srvEvts[i].name == "gtasa:police:reportLOS" then
                if srvEvts[i].args[2] == suspectA then
                    reportedA = true
                elseif srvEvts[i].args[2] == suspectB then
                    reportedB = true
                end
            end
        end
        assert_true(reportedA)
        assert_true(reportedB)

        -- At contact range, ignore a stale lateral route waypoint and drive
        -- straight at the suspect vehicle instead of peeling off for a PIT point.
        setElementPosition(suspectCar, 100, 120, 13.5)
        setElementPosition(suspectA, 100, 120, 13.5)
        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = copDriver,
            vehicle = patrolVeh,
            target = suspectA,
            targets = { suspectA, suspectB },
            stars = 3,
            mode = "chase",
            waypoints = { { id = 9, x = 140, y = 100, z = 13.5 } },
        })
        mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
        assert_near(analogControls[copDriver]["vehicle_left"] or 0, 0, 1e-4)
        assert_near(analogControls[copDriver]["vehicle_right"] or 0, 0, 1e-4)

        -- B6: Switch cop to "idle" mode -> clears combat controls, does NOT report LOS or fire
        mock.clearServerEvents()
        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = copDriver,
            vehicle = patrolVeh,
            target = nil,
            targets = {},
            stars = 0,
            mode = "idle",
            waypoints = {},
        })
        mock.advanceTime(600)
        assert_false(controls[copDriver]["fire"] == true)
        assert_false(controls[copDriver]["aim_weapon"] == true)
        assert_false(controls[copDriver]["enter_exit"] == true)
        assert_eq(#mock.getServerEvents(), 0)
    end)

    it("[M1a] relays localPlayer onClientVehicleDamage for vehicles with 400ms throttle", function()
        _G.localPlayer = mock.createPlayer("LocalDmg", "SERLD", { pos = { 100, 100, 13.5 } })
        _G.isElementSyncer = function()
            return false
        end

        addEvent("gtasa:police:reportLOS", true)
        addEvent("gtasa:police:reportPublicShot", true)
        addEvent("gtasa:police:reportVehicleDamage", true)

        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local otherPlayer = mock.createPlayer("OtherDmg", "SEROD", { pos = { 105, 100, 13.5 } })
        local copVeh = createVehicle(596, 110, 100, 13.5)
        local nonVehPed = createPed(280, 112, 100, 13.5)

        mock.clearServerEvents()

        -- Ignored when attacker ~= localPlayer or source is not a vehicle
        triggerEvent("onClientVehicleDamage", copVeh, otherPlayer, 31, 45)
        triggerEvent("onClientVehicleDamage", nonVehPed, localPlayer, 31, 45)
        assert_eq(#mock.getServerEvents(), 0)

        -- Relayed when attacker == localPlayer and source is a vehicle
        triggerEvent("onClientVehicleDamage", copVeh, localPlayer, 31, 45)
        local srvEvts = mock.getServerEvents()
        assert_eq(#srvEvts, 1)
        assert_eq(srvEvts[1].name, "gtasa:police:reportVehicleDamage")
        assert_eq(srvEvts[1].args[1], copVeh)

        -- Throttled within 400ms
        mock.advanceTime(200)
        triggerEvent("onClientVehicleDamage", copVeh, localPlayer, 31, 45)
        assert_eq(#mock.getServerEvents(), 1)

        -- Allowed again after >= 400ms
        mock.advanceTime(250)
        triggerEvent("onClientVehicleDamage", copVeh, localPlayer, 31, 45)
        assert_eq(#mock.getServerEvents(), 2)
    end)

    it("uses 1* melee against unarmed foot target, firearm against armed target, and enforces shooter cap", function()
        local controls = {}
        local syncerMap = {}

        _G.localPlayer = mock.createPlayer("LocalSyncCap", "SERLC", { pos = { 100, 100, 13.5 } })
        _G.isElementSyncer = function(el)
            return syncerMap[el] == true
        end
        _G.setPedControlState = function(ped, ctrl, val)
            controls[ped] = controls[ped] or {}
            controls[ped][ctrl] = val
        end
        _G.isLineOfSightClear = function()
            return true
        end

        addEvent("gtasa:police:reportLOS", true)
        addEvent("gtasa:police:reportPublicShot", true)
        addEvent("gtasa:police:reportVehicleDamage", true)
        addEvent("gtasa:police:reportPedAssault", true)

        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local suspect = mock.createPlayer("Suspect1Star", "SERS1", { pos = { 100, 112, 13.5 } })
        local cop1 = createPed(280, 100, 100, 13.5)
        local cop2 = createPed(280, 102, 100, 13.5)
        local cop3 = createPed(280, 96, 98, 13.5)
        for _, cop in ipairs({ cop1, cop2, cop3 }) do
            giveWeapon(cop, 3, 1, false)
            giveWeapon(cop, 22, 999, true)
            syncerMap[cop] = true
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = nil,
                target = suspect,
                targets = { suspect },
                stars = 1,
                mode = "chase",
                waypoints = {},
            })
        end

        -- 1) Unarmed foot target at 1* (12m > MELEE_RANGE): cops chase on foot without aiming firearm
        mock.advanceTime(960)
        assert_false(controls[cop1]["aim_weapon"] == true)
        assert_true(controls[cop1]["forwards"] == true)

        -- 2) Target draws a firearm (Pistol 22, slot 2): 1* cops switch to firearm, capped at 2 simultaneous shooters!
        giveWeapon(suspect, 22, 30, true)
        mock.advanceTime(960)
        local shootersCount = 0
        local flankersCount = 0
        for _, cop in ipairs({ cop1, cop2, cop3 }) do
            if controls[cop]["aim_weapon"] == true and controls[cop]["fire"] == true then
                shootersCount = shootersCount + 1
            elseif controls[cop]["forwards"] == true and not controls[cop]["fire"] then
                flankersCount = flankersCount + 1
            end
        end
        assert_eq(shootersCount, 2, "at 1*, max 2 simultaneous shooters may fire at the target")
        assert_eq(flankersCount, 1, "excess cop beyond shooter cap must flank/advance without firing")
    end)

    it("passes 8 booleans and veh as 15th argument to processLineOfSight in castSinglePoliceObstacleRay", function()
        local syncerMap = {}
        local rayCalls = {}

        _G.localPlayer = mock.createPlayer("LocalRay", "SERRAY", { pos = { 100, 100, 13.5 } })
        _G.isElementSyncer = function(el)
            return syncerMap[el] == true
        end
        _G.setPedControlState = function()
            return true
        end
        _G.setPedAnalogControlState = function()
            return true
        end
        _G.isLineOfSightClear = function()
            return true
        end

        mock.setProcessLineOfSightHandler(function(...)
            local argc = select("#", ...)
            local args = {}
            for i = 1, argc do
                args[i] = select(i, ...)
            end
            -- Ignore vertical downward ground-sink probe when counting Context Steering rays
            if argc >= 6
                and math.abs(args[1] - args[4]) < 1e-4
                and math.abs(args[2] - args[5]) < 1e-4
                and args[3] > args[6]
            then
                return false
            end
            rayCalls[#rayCalls + 1] = { argc = argc, args = args }
            return false
        end)

        addEvent("gtasa:police:reportLOS", true)
        addEvent("gtasa:police:reportPublicShot", true)
        addEvent("gtasa:police:reportVehicleDamage", true)
        addEvent("gtasa:police:reportPedAssault", true)

        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local suspect = mock.createPlayer("RayTarget", "SERRT", { pos = { 100, 160, 13.5 } })
        local patrolVeh = createVehicle(596, 100, 100, 13.5)
        local copDriver = createPed(280, 100, 100, 13.5)
        warpPedIntoVehicle(copDriver, patrolVeh, 0)
        syncerMap[patrolVeh] = true

        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = copDriver,
            vehicle = patrolVeh,
            target = suspect,
            targets = { suspect },
            stars = 2,
            mode = "chase",
            canShoot = true,
            waypoints = {},
        })

        mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
        mock.setProcessLineOfSightHandler(nil)

        assert_eq(#rayCalls, 7, "7-ray Context Steering near localPlayer must issue 7 processLineOfSight calls")
        for r = 1, #rayCalls do
            local call = rayCalls[r]
            assert_eq(call.argc, 15, "processLineOfSight must receive 6 coords + 8 booleans + ignoredElement = 15 args")
            for i = 1, 6 do
                assert_eq(type(call.args[i]), "number")
            end
            for i = 7, 14 do
                assert_eq(type(call.args[i]), "boolean", "argument " .. tostring(i) .. " must be boolean")
            end
            assert_false(call.args[14], "argument 14 (shootThroughStuff) must be false")
            assert_eq(call.args[15], patrolVeh, "argument 15 (ignoredElement) must be the police vehicle")
        end
    end)

    it("enforces server-authoritative state.canShoot == false on foot and drive-by while preserving 800ms delay",
        function()
            local controls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalAuthShoot", "SERAS", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el)
                return syncerMap[el] == true
            end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
            end
            _G.setPedAnalogControlState = function()
                return true
            end
            _G.setPedAimTarget = function()
                return true
            end
            _G.isLineOfSightClear = function()
                return true
            end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportVehicleDamage", true)
            addEvent("gtasa:police:reportPedAssault", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) Foot combat: copDenied (canShoot=false) must NOT fire; copAllowed (canShoot=true) fires after 800ms
            local suspect = mock.createPlayer("AuthTarget", "SERAT", { pos = { 100, 112, 13.5 } })
            local copDenied = createPed(280, 100, 100, 13.5)
            local copAllowed = createPed(280, 102, 100, 13.5)
            giveWeapon(copDenied, 25, 999, true)
            giveWeapon(copAllowed, 25, 999, true)
            syncerMap[copDenied] = true
            syncerMap[copAllowed] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copDenied,
                vehicle = nil,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                canShoot = false,
                waypoints = {},
            })
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copAllowed,
                vehicle = nil,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                canShoot = true,
                waypoints = {},
            })

            -- Before 800ms firstShotDelay: neither fires
            mock.advanceTime(360)
            assert_false(controls[copDenied]["fire"] == true)
            assert_false(controls[copAllowed]["fire"] == true)

            -- After 800ms: copAllowed fires, copDenied STILL must NOT fire (canShoot == false)
            mock.advanceTime(800)
            assert_true(controls[copAllowed]["fire"] == true)
            assert_false(controls[copDenied]["fire"] == true)

            -- 2) 3*+ Drive-by: passenger with canShoot == false must NOT pull vehicle_fire
            local suspectCar = createVehicle(411, 100, 125, 13.5)
            setElementVelocity(suspectCar, 0, 0.2, 0)
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local patrolVeh = createVehicle(596, 100, 100, 13.5)
            local passDenied = createPed(280, 100, 100, 13.5)
            giveWeapon(passDenied, 29, 999, true)
            warpPedIntoVehicle(passDenied, patrolVeh, 1)
            syncerMap[patrolVeh] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = passDenied,
                vehicle = patrolVeh,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                canShoot = false,
                waypoints = {},
            })

            mock.advanceTime(1080)
            assert_false(controls[passDenied]["vehicle_fire"] == true, "drive-by must not fire when canShoot == false")
        end
    )

    it("clamps local Syncer sight to the shared 70m police detection radius", function()
        local syncerMap = {}
        local controls = {}
        _G.localPlayer = mock.createPlayer("LocalSyncRadius", "SERRAD", { pos = { 100, 100, 13.5 } })
        _G.isElementSyncer = function(el) return syncerMap[el] == true end
        _G.setPedControlState = function(ped, ctrl, val)
            controls[ped] = controls[ped] or {}
            controls[ped][ctrl] = val
            return true
        end
        _G.isLineOfSightClear = function() return true end
        addEvent("gtasa:police:reportLOS", true)
        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local officer = createPed(280, 100, 100, 13.5)
        local suspect = mock.createPlayer("DistantSuspect", "SERFAR", { pos = { 180, 100, 13.5 } })
        syncerMap[officer] = true
        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = officer,
            target = suspect,
            targets = { suspect },
            stars = 2,
            mode = "chase_foot",
            waypoints = {},
        })
        mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)

        local farTargetLos = nil
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:police:reportLOS" and ev.args[2] == suspect then
                farTargetLos = ev.args[3]
            end
        end
        assert_false(farTargetLos == true, "clear raycast beyond 70m must not count as police sight")
        assert_false(controls[officer] and controls[officer].fire == true, "distant target must not be shot at")
    end)

    it("renders chase, search, evade, and short clear HUD messages only while needed", function()
        local drawnTexts = {}
        local drawnRects = {}
        local screenW, screenH = 1280, 720
        _G.localPlayer = mock.createPlayer("LocalEvadeHud", "SERHUD2", { pos = { 100, 100, 13.5 } })
        _G.guiGetScreenSize = function() return screenW, screenH end
        _G.tocolor = function(r, g, b, a) return r + g + b + (a or 255) end
        _G.dxDrawRectangle = function(x, y, w, h) drawnRects[#drawnRects + 1] = { x, y, w, h } return true end
        _G.dxDrawText = function(text) drawnTexts[#drawnTexts + 1] = text return true end

        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local function drawStatus(status)
            triggerEvent("gtasa:police:evadeStatus", resourceRoot, status)
            triggerEvent("onClientRender", root)
            return drawnTexts[#drawnTexts]
        end
        assert_eq(drawStatus({ stars = 2, phase = "chase" }), "PERSEGUICAO POLICIAL ATIVA: 2 ESTRELAS")
        assert_eq(drawStatus({ stars = 3, phase = "ACTIVE_PURSUIT" }), "PERSEGUICAO POLICIAL ATIVA: 3 ESTRELAS")
        assert_eq(
            drawStatus({ stars = 2, phase = "SEARCH", remainingSec = 24 }),
            "POLICIA PROCURANDO NA AREA: 24s (SAIA DO CIRCULO)"
        )
        assert_eq(
            drawStatus({ stars = 2, phase = "search", remainingSec = 19 }),
            "POLICIA PROCURANDO NA AREA: 19s (SAIA DO CIRCULO)"
        )
        assert_eq(drawStatus({ stars = 2, phase = "evading", remainingSec = 17 }), "DESPISTANDO A POLICIA: 17s")
        assert_eq(
            drawStatus({ stars = 2, phase = "COOLDOWN", remainingSec = 12, cooldownBoosted = true }),
            "DESPISTANDO A POLICIA: 12s (ESCONDIDO)"
        )
        assert_eq(drawStatus({ stars = 0, phase = "ESCAPED" }), "VOCE DESPISTOU A POLICIA")
        assert_eq(drawStatus({ stars = 0, phase = "clear" }), "VOCE DESPISTOU A POLICIA")
        assert_eq(#drawnRects, 16)
        assert_near(
            drawnRects[1][1] + drawnRects[1][3],
            1216.0,
            0.05,
            "banner right edge at 1280x720 should align to native wanted-star right edge (1216)"
        )
        assert_near(
            drawnRects[1][2],
            306.29,
            0.05,
            "banner at 1280x720 should sit 6px below native wanted stars (~300.29 + 6)"
        )
        assert_near(drawnRects[1][3], 294, 0.01)
        screenW, screenH = 1920, 1080
        drawStatus({ stars = 2, phase = "chase" })
        assert_near(drawnRects[17][1] + drawnRects[17][3], 1824.0, 0.05)
        assert_near(drawnRects[17][2], 459.44, 0.05)
        assert_near(drawnRects[17][3], 441, 0.01)
        drawStatus({ stars = 0, phase = "clear" })
        local beforeExpiry = #drawnTexts
        mock.advanceTime(2200)
        triggerEvent("onClientRender", root)
        assert_eq(#drawnTexts, beforeExpiry, "clear banner should unbind after its brief display")
    end)

    it("positions evade banner below native wanted stars via MTA 1.6 API, caches layout, and falls back safely",
        function()
            local drawnRects = {}
            local screenW, screenH = 1280, 720
            local propQueries = 0
            local fontAlignmentQueries = 0
            local apiPosX, apiPosY = 1216, 244
            local apiSizeW, apiSizeH = 1.2, 2.593
            local apiTextW, apiTextH = 20, 46.67
            local apiAlign = "left"

            _G.localPlayer = mock.createPlayer("LocalHudApi", "SERHAPI", { pos = { 100, 100, 13.5 } })
            _G.guiGetScreenSize = function() return screenW, screenH end
            _G.tocolor = function(r, g, b, a) return r + g + b + (a or 255) end
            _G.dxDrawRectangle = function(x, y, w, h) drawnRects[#drawnRects + 1] = { x, y, w, h } return true end
            _G.dxDrawText = function() return true end
            _G.getPlayerHudComponentProperty = function(comp, prop)
                if comp ~= "wanted" then return false end
                propQueries = propQueries + 1
                if prop == "position" then return apiPosX, apiPosY end
                if prop == "size" then return apiSizeW, apiSizeH end
                if prop == "textSize" then return apiTextW, apiTextH end
                if prop == "fontAlignment" then
                    fontAlignmentQueries = fontAlignmentQueries + 1
                    return apiAlign
                end
                return false
            end

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            triggerEvent("gtasa:police:evadeStatus", resourceRoot, { stars = 3, phase = "chase" })
            triggerEvent("onClientRender", root)
            -- Independent reference: sizeH=2.593 (CFont scaleY) -> 2.593 * 18 * 1.2 = 56.0088 > textH(46.67),
            -- so bottom = 244 + 56.0088 = 300.0088 and banner top = 300.0088 + 6 = 306.0088.
            assert_eq(
                fontAlignmentQueries,
                0,
                "client must not query global CFont fontAlignment property for wanted stars"
            )
            assert_near(drawnRects[1][1], 922.0, 0.05, "API left edge must stay right-aligned to posX=1216")
            assert_near(drawnRects[1][1] + drawnRects[1][3], 1216.0, 0.01, "API right edge must align with posX")
            assert_near(drawnRects[1][2], 306.01, 0.05, "API top must sit 6px below stars (~300.01 + 6)")
            assert_near(drawnRects[1][3], 294, 0.01)
            assert_near(drawnRects[1][4], 36, 0.01)

            -- Cached within 1s at same resolution: no extra API calls on subsequent frames
            local queriesAfterFirst = propQueries
            triggerEvent("onClientRender", root)
            assert_eq(propQueries, queriesAfterFirst, "banner layout must be cached between frames")

            -- Even if global fontAlignment returns "center" or "left" away from screen edge,
            -- banner right edge must stay anchored at posX (never shifted right by +60..120px).
            apiPosX, apiPosY = 1100, 244
            apiAlign = "center"
            mock.advanceTime(1000)
            triggerEvent("onClientRender", root)
            local centerAlignRect = drawnRects[#drawnRects - 1]
            assert_near(
                centerAlignRect[1] + centerAlignRect[3],
                1100.0,
                0.01,
                "global fontAlignment='center' must not shift banner right of posX"
            )
            apiAlign = "left"
            mock.advanceTime(1000)
            triggerEvent("onClientRender", root)
            local leftAlignRect = drawnRects[#drawnRects - 1]
            assert_near(
                leftAlignRect[1] + leftAlignRect[3],
                1100.0,
                0.01,
                "global fontAlignment='left' must not shift banner right of posX"
            )
            assert_eq(fontAlignmentQueries, 0, "fontAlignment must never be queried across cache refreshes")

            -- After 1000ms TTL, cache refreshes and picks up updated pixel-unit size (no textSize)
            apiPosX, apiPosY = 1200, 210
            apiSizeW, apiSizeH = 132, 34
            apiTextW, apiTextH = false, nil
            mock.advanceTime(1000)
            triggerEvent("onClientRender", root)
            assert_true(propQueries > queriesAfterFirst, "cache must refresh after 1s TTL")
            local latest = drawnRects[#drawnRects - 1]
            assert_near(latest[1] + latest[3], 1200.0, 0.01)
            assert_near(latest[2], 250.0, 0.01)

            -- Uninitialized API position (0, 0) before first native render falls back to 640x448 layout
            apiPosX, apiPosY = 0, 0
            mock.advanceTime(1000)
            triggerEvent("onClientRender", root)
            local fallbackRect = drawnRects[#drawnRects - 1]
            assert_near(fallbackRect[1] + fallbackRect[3], 1216.0, 0.05)
            assert_near(fallbackRect[2], 306.29, 0.05)

            -- Respects dxGetStatus().SettingHUDMatchAspectRatio == false on fallback
            _G.dxGetStatus = function()
                return { SettingHUDMatchAspectRatio = false, SettingAspectRatio = "16:9" }
            end
            mock.advanceTime(1000)
            triggerEvent("onClientRender", root)
            local unadjustedRect = drawnRects[#drawnRects - 1]
            assert_near(unadjustedRect[1] + unadjustedRect[3], 1216.0, 0.05)
            assert_near(unadjustedRect[2], 231.22, 0.05)
            assert_true(unadjustedRect[2] < fallbackRect[2], "unadjusted 4:3-scaled HUD sits higher than 16:9 matched")

            _G.dxGetStatus = nil
            _G.getPlayerHudComponentProperty = nil
        end
    )

    it("keeps evade banner below wanted stars, inside screen, and disjoint from native HUD across resolutions",
        function()
            local Data = loadDataModule()

            local function rectsIntersect(ax1, ay1, ax2, ay2, bx1, by1, bx2, by2)
                return ax1 < bx2 and ax2 > bx1 and ay1 < by2 and ay2 > by1
            end

            -- Independent GTA:SA 640x448 reference HUD geometry (weapon/clock/health/money/wanted stars)
            -- derived directly from native virtual coordinates (not from Data's own fallback helpers).
            local function referenceNativeHudRects(w, h, matchAspect)
                local scaleX = w / 640.0
                local scaleY = h / 448.0
                if matchAspect ~= false then
                    local aspectFactor = (w / h) / (4.0 / 3.0)
                    scaleY = scaleY * aspectFactor
                end
                local right = w - (32.0 * scaleX)
                local starsTop = 114.0 * scaleY
                local starsBottom = (114.0 + (1.21 * 1.2 * 18.0)) * scaleY
                local starsRect = {
                    left = right - (132.0 * scaleX),
                    top = starsTop,
                    right = right,
                    bottom = starsBottom,
                }
                local hudRect = {
                    left = right - (190.0 * scaleX),
                    top = 20.0 * scaleY,
                    right = right,
                    bottom = starsBottom,
                }
                return hudRect, starsRect
            end

            -- Pure API builder must keep wanted stars right-aligned at posX regardless of external fontAlignment
            local leftApiStars = Data.buildWantedStarsRectFromApi(1280, 720, 1100, 244, 1.2, 2.593, 20, 46.67, "left")
            local centerApiStars = Data.buildWantedStarsRectFromApi(
                1280, 720, 1100, 244, 1.2, 2.593, 20, 46.67, "center"
            )
            assert_near(leftApiStars.right, 1100.0, 0.01, "wanted stars API rect must ignore 'left' alignment")
            assert_near(centerApiStars.right, 1100.0, 0.01, "wanted stars API rect must ignore 'center' alignment")
            assert_near(leftApiStars.bottom, 300.01, 0.05)

            local cases = {
                {
                    w = 1280, h = 720, matchAspect = true,
                    starsRight = 1216.0, starsBottom = 300.29,
                    bannerX = 922.0, bannerY = 306.29, bannerW = 294.0, bannerH = 36.0,
                },
                {
                    w = 1280, h = 720, matchAspect = false,
                    starsRight = 1216.0, starsBottom = 225.22,
                    bannerX = 922.0, bannerY = 231.22, bannerW = 294.0, bannerH = 36.0,
                },
                {
                    w = 1920, h = 1080, matchAspect = true,
                    starsRight = 1824.0, starsBottom = 450.44,
                    bannerX = 1383.0, bannerY = 459.44, bannerW = 441.0, bannerH = 54.0,
                },
                {
                    w = 1920, h = 1080, matchAspect = false,
                    starsRight = 1824.0, starsBottom = 337.83,
                    bannerX = 1383.0, bannerY = 346.83, bannerW = 441.0, bannerH = 54.0,
                },
                {
                    w = 1024, h = 768, matchAspect = true,
                    starsRight = 972.8, starsBottom = 240.23,
                    bannerX = 659.2, bannerY = 246.63, bannerW = 313.6, bannerH = 38.4,
                },
                {
                    w = 1024, h = 768, matchAspect = false,
                    starsRight = 972.8, starsBottom = 240.23,
                    bannerX = 659.2, bannerY = 246.63, bannerW = 313.6, bannerH = 38.4,
                },
                {
                    w = 640, h = 480, matchAspect = true,
                    starsRight = 608.0, starsBottom = 150.15,
                    bannerX = 412.0, bannerY = 154.15, bannerW = 196.0, bannerH = 24.0,
                },
                {
                    w = 2560, h = 1080, matchAspect = true,
                    starsRight = 2432.0, starsBottom = 600.58,
                    bannerX = 1991.0, bannerY = 609.58, bannerW = 441.0, bannerH = 54.0,
                },
            }

            for i = 1, #cases do
                local c = cases[i]
                local scale = c.h / 720.0
                local refHud, refStars = referenceNativeHudRects(c.w, c.h, c.matchAspect)
                local stars = Data.computeNativeWantedStarsRect(c.w, c.h, c.matchAspect)
                local hud = Data.computeNativeTopRightHudRect(c.w, c.h, c.matchAspect)
                local bx, by, bw, bh, textScale = Data.computeEvadeBannerRect(c.w, c.h, nil, c.matchAspect)

                assert_true(textScale > 0, "textScale must be positive")
                assert_true(bx >= 0 and by >= 0, "banner top-left must stay inside screen")
                assert_true((bx + bw) <= c.w and (by + bh) <= c.h, "banner bottom-right must stay inside screen")

                -- Hardcoded reference anchors (fail if any HUD/banner constant regresses)
                assert_near(stars.right, c.starsRight, 0.05, "stars.right reference mismatch")
                assert_near(stars.bottom, c.starsBottom, 0.05, "stars.bottom reference mismatch")
                assert_near(hud.bottom, refHud.bottom, 0.05, "native top-right HUD bottom reference mismatch")
                assert_near(bx, c.bannerX, 0.05, "banner.x reference mismatch")
                assert_near(by, c.bannerY, 0.05, "banner.y reference mismatch")
                assert_near(bw, c.bannerW, 0.05, "banner.w reference mismatch")
                assert_near(bh, c.bannerH, 0.05, "banner.h reference mismatch")
                assert_true(
                    by >= (refStars.bottom + (6.0 * scale) - 0.01),
                    "banner top must be at least 6 scaled px below reference wanted stars"
                )
                assert_false(
                    rectsIntersect(bx, by, bx + bw, by + bh, refHud.left, refHud.top, refHud.right, refHud.bottom),
                    "banner must never intersect the independent native top-right HUD region"
                )
                assert_false(
                    rectsIntersect(
                        bx, by, bx + bw, by + bh, refStars.left, refStars.top, refStars.right, refStars.bottom
                    ),
                    "banner must never intersect the independent wanted stars box"
                )
            end

            -- Explicit starsRect via pure computeEvadeBannerRect API
            local apiStars = { left = 1084, top = 244, right = 1216, bottom = 300 }
            local ax, ay, aw, ah = Data.computeEvadeBannerRect(1280, 720, apiStars)
            assert_near(ax, 922.0, 0.01)
            assert_near(ax + aw, 1216.0, 0.01)
            assert_near(ay, 306.0, 0.01)
            assert_false(rectsIntersect(ax, ay, ax + aw, ay + ah, apiStars.left, apiStars.top, apiStars.right,
                apiStars.bottom))
        end
    )

    it("[W1-3] enforces Driveable LOS (|dz| > 4.5m viaduct stays in PATH_FOLLOW even at <38m with visual LOS)",
        function()
            local analogControls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalViaduct", "SERW13V", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.isLineOfSightClear = function() return true end
            mock.setProcessLineOfSightHandler(function() return false end)

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- Suspect is 20m North (< 38m) on a viaduct 8.5m above the cruiser (|dz| = 8.5 > 4.5m)
            local suspect = mock.createPlayer("ViaductSuspect", "SERW13VS", { pos = { 100, 120, 22.0 } })
            local suspectCar = createVehicle(411, 100, 120, 22.0)
            setElementVelocity(suspectCar, 0, 0.2, 0)
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local patrolVeh = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local copDriver = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(copDriver, patrolVeh, 0)
            syncerMap[patrolVeh] = true

            -- Waypoints route East (+X, which is RIGHT of North) toward the overpass ramp
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copDriver,
                vehicle = patrolVeh,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {
                    { id = 1, x = 140, y = 100, z = 13.5 },
                    { id = 2, x = 180, y = 100, z = 13.5 },
                },
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            -- Must stay in PATH_FOLLOW (steer RIGHT/East toward waypoint) instead of driving North under viaduct!
            assert_true(
                (analogControls[copDriver]["vehicle_right"] or 0) > 0.5,
                "with |tz - vz| > 4.5m, cruiser must stay in PATH_FOLLOW and steer right toward ramp waypoints"
            )

            -- Same elevation (dz = 0) with a wall blocking the right bumper ray still stays in PATH_FOLLOW
            setElementPosition(suspectCar, 100, 120, 13.5)
            setElementPosition(suspect, 100, 120, 13.5)
            mock.setProcessLineOfSightHandler(function(sx, _sy, _sz, ex, ey)
                -- Block the right bumper corridor ray (x ~ 100.95) heading toward y=120
                if sx > 100.4 and ex > 100.4 and ey >= 118.0 then
                    return true, 100.95, 110.0, 13.95, nil, 0, -1, 0
                end
                return false
            end)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[copDriver]["vehicle_right"] or 0) > 0.5,
                "blocked bumper corridor ray must prevent DIRECT_PURSUIT and keep PATH_FOLLOW"
            )

            -- Same elevation with clear corridor -> switches to DIRECT_PURSUIT straight North (smooths back to 0)
            mock.setProcessLineOfSightHandler(function() return false end)
            for _ = 1, 3 do
                mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            end
            assert_near(analogControls[copDriver]["vehicle_left"] or 0, 0, 1e-4)
            assert_near(analogControls[copDriver]["vehicle_right"] or 0, 0, 1e-4)
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[W1-3] prevents normal cruisers from ramming on-foot targets (25m) while Rhino (432) keeps direct ramming",
        function()
            local analogControls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalOnFoot", "SERW13OF", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.isLineOfSightClear = function() return true end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- On-foot suspect 25m North (outside <=22m hard dismount stop, inside <=35m brake band)
            local suspect = mock.createPlayer("FootSuspect", "SERW13FS", { pos = { 100, 125, 13.5 } })

            -- 1) Normal cruiser (596) moving at 65 km/h toward on-foot suspect at 25m
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0)
            setElementVelocity(cruiser, 0, 65.0 / 180.0, 0)
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            -- Center ray hits the on-foot suspect ped at 6m ahead
            mock.setProcessLineOfSightHandler(function(sx, _sy, _sz, ex, _ey, _ez, _b, _v, checkPeds)
                if math.abs(ex - sx) < 0.5 and checkPeds == true then
                    return true, 100, 106, 13.85, suspect, 0, -1, 0
                end
                return false
            end)

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            -- Cruiser MUST NOT activate 140 km/h ramming: approach speed at 25m (~50.4 km/h) < 65 km/h -> brakes!
            assert_near(analogControls[cop]["accelerate"] or 0, 0, 1e-4, "cruiser at 65 km/h / 25m must decelerate")
            assert_true((analogControls[cop]["brake_reverse"] or 0) > 0, "cruiser must brake approaching foot target")
            -- On-foot ped is NOT excluded from Danger Map -> cruiser steers away to avoid running ped over!
            assert_true(
                (analogControls[cop]["vehicle_left"] or 0) > 0.3
                    or (analogControls[cop]["vehicle_right"] or 0) > 0.3,
                "normal cruiser must include on-foot target in Danger Map and steer away"
            )

            -- 2) Rhino (432) in the exact same scenario (25m, 65 km/h, center ray hits suspect ped)
            local rhino = createVehicle(432, 100, 100, 13.5, 0, 0, 0)
            setElementVelocity(rhino, 0, 65.0 / 180.0, 0)
            local tankDriver = createPed(287, 100, 100, 13.5)
            warpPedIntoVehicle(tankDriver, rhino, 0)
            syncerMap[cruiser] = false
            syncerMap[rhino] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = tankDriver,
                vehicle = rhino,
                target = suspect,
                targets = { suspect },
                stars = 6,
                mode = "chase",
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            -- Rhino excludes on-foot target from rays and maintains direct ramming acceleration!
            assert_near(analogControls[tankDriver]["vehicle_left"] or 0, 0, 1e-4, "Rhino must ignore foot ped in rays")
            assert_near(analogControls[tankDriver]["vehicle_right"] or 0, 0, 1e-4, "Rhino must drive straight at ped")
            assert_near(analogControls[tankDriver]["accelerate"] or 0, 1.0, 1e-4, "Rhino must keep full throttle")
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[W1-3] runs K-Turn FSM in Syncer, preserves state across refreshes, gates rear ray, and reports replan",
        function()
            local analogControls = {}
            local syncerMap = {}
            local rearRayCount = 0
            local blockFront = true
            local rearHitDist = nil

            _G.localPlayer = mock.createPlayer("LocalKTurn", "SERW13KT", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.isLineOfSightClear = function() return true end

            mock.setProcessLineOfSightHandler(function(_sx, sy, _sz, _ex, ey)
                -- Facing North (rz = 0): forward rays have ey > sy, rear ray has ey < sy
                if ey < sy then
                    rearRayCount = rearRayCount + 1
                    if rearHitDist ~= nil then
                        return true, 100, sy - rearHitDist, 13.85, nil, 0, 1, 0
                    end
                    return false
                end
                if blockFront then
                    return true, 100, 102.6, 13.85, nil, 0, -1, 0
                end
                return false
            end)

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = mock.createPlayer("KTurnSuspect", "SERW13KS", { pos = { 100, 160, 13.5 } })
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0)
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            local syncPayload = {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {},
            }
            triggerEvent("gtasa:policeSyncState", resourceRoot, syncPayload)

            -- Tick 1: allFrontalBlocked -> enters STUCK_CHECK (NO rear ray cast yet!)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_eq(rearRayCount, 0, "rear ray must NOT be cast in DRIVE or STUCK_CHECK")

            -- Advance through UNSTUCK_CONFIRM_MS (500ms) -> enters REVERSE_COMMIT!
            mock.advanceTime(600)
            assert_near(analogControls[cop]["brake_reverse"] or 0, 1.0, 1e-4, "FSM must enter REVERSE_COMMIT")
            assert_near(analogControls[cop]["accelerate"] or 0, 0, 1e-4)

            -- Send a fresh gtasa:policeSyncState refresh while reversing -> unstuckFsm must be PRESERVED!
            triggerEvent("gtasa:policeSyncState", resourceRoot, syncPayload)
            rearRayCount = 0
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(rearRayCount >= 1, "rear ray MUST be cast during REVERSE_COMMIT")
            assert_near(
                analogControls[cop]["brake_reverse"] or 0,
                1.0,
                1e-4,
                "gtasa:policeSyncState refresh must preserve unstuckFsm in REVERSE_COMMIT"
            )

            -- Rear wall appears at 1.5m (< 2.5m) while front is STILL fully blocked -> aborts reverse into PIVOT_EXIT,
            -- and because cs.allBlocked == true, ray-guided PIVOT_EXIT brakes instead of ramming blind into the wall!
            rearHitDist = 1.5
            blockFront = true
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[cop]["accelerate"] or 0,
                0,
                1e-4,
                "PIVOT_EXIT with cs.allBlocked must brake instead of ramming blind into the wall"
            )
            assert_near(analogControls[cop]["brake_reverse"] or 0, 0, 1e-4, "stopped brake hold must not reverse")

            -- Once front clears during PIVOT_EXIT: accelerates smoothly and rear ray is NOT cast!
            blockFront = false
            rearHitDist = nil
            rearRayCount = 0
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(analogControls[cop]["accelerate"] or 0, 1.0, 1e-4, "clear PIVOT_EXIT must accelerate out")
            assert_eq(rearRayCount, 0, "rear ray must NOT be cast during PIVOT_EXIT")

            -- Frontal wall blocks again during PIVOT_EXIT -> 2nd REVERSE_COMMIT triggers reportStuckReplan!
            mock.clearServerEvents()
            blockFront = true
            rearHitDist = nil
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)

            local sawReplan = false
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportStuckReplan" and ev.args[1] == cop then
                    sawReplan = true
                    break
                end
            end
            assert_true(sawReplan, "2nd unstuck attempt within 12s must emit gtasa:police:reportStuckReplan")
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[W1-3 / Spec A2] keeps 7-ray fan <=100m even after 3+ clear ticks; uses 3-ray LOD only >100m without obstacles",
        function()
            local syncerMap = {}
            local tickRayCount = 0
            local obstaclePresent = true

            _G.localPlayer = mock.createPlayer("LocalLod", "SERW13LD", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function() return true end
            _G.isLineOfSightClear = function() return true end

            mock.setProcessLineOfSightHandler(function(sx, sy, sz, ex, ey, ez)
                -- Ignore vertical downward ground-sink probe when counting Context Steering LOD rays
                if math.abs(ex - sx) < 1e-4 and math.abs(ey - sy) < 1e-4 and sz > ez then
                    return false
                end
                tickRayCount = tickRayCount + 1
                if obstaclePresent and math.abs(ex - sx) < 0.5 then
                    return true, 100, 106, 13.85, nil, 0, -1, 0
                end
                return false
            end)

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = mock.createPlayer("LodSuspect", "SERW13LS", { pos = { 100, 160, 13.5 } })
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0)
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {},
            })

            -- 1) Near (<=100m) with obstacle -> 7 rays
            tickRayCount = 0
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_eq(tickRayCount, 7, "near (<=100m) with obstacle must use 7-ray Context Steering")

            -- 2) Clear straight for 5 ticks while still <=100m -> MUST KEEP full 7-ray fan (NO near-player blind LOD!)
            obstaclePresent = false
            for _ = 1, 5 do
                tickRayCount = 0
                mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
                assert_eq(tickRayCount, 7, "near (<=100m) cruiser must keep full 7-ray fan even after 3+ clear ticks")
            end

            -- 3) Distant (>100m from localPlayer) with clear road -> 3-ray LOD!
            setElementPosition(localPlayer, 100, 230, 13.5) -- 128m away (> 100m)
            setElementPosition(cruiser, 100, 102, 13.5) -- moving forward (>=1.5m) so Unstuck FSM stays in DRIVE
            setElementPosition(cop, 100, 102, 13.5)
            tickRayCount = 0
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_eq(tickRayCount, 3, "unit >100m from localPlayer without obstacles must use 3-ray LOD")

            -- 4) Obstacle reappears while distant -> expands back to 7 rays on the next tick!
            obstaclePresent = true
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS) -- detects obstacle on 3-ray scan
            tickRayCount = 0
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS) -- expands to 7 rays
            assert_eq(tickRayCount, 7, "obstacle detection must expand back to 7 rays even when distant")
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[W1-3 R1] validates Driveable LOS to directGoal (lead fallback to target, LKP keeps PATH_FOLLOW)",
        function()
            local analogControls = {}
            local syncerMap = {}
            local losClear = true

            _G.localPlayer = mock.createPlayer("LocalLeadLos", "SERW13LL", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.isLineOfSightClear = function() return losClear end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- Suspect vehicle 40m North (> 28m) moving fast East -> lead point projects East (x > 105, y = 140)
            local suspect = mock.createPlayer("LeadSuspect", "SERW13LS2", { pos = { 100, 140, 13.5 } })
            local suspectCar = createVehicle(411, 100, 140, 13.5, 0, 0, 270)
            setElementVelocity(suspectCar, 0.25, 0, 0) -- 45 km/h East
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            -- Waypoints route West (LEFT, vehicle_left > 0)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {
                    { id = 1, x = 60, y = 100, z = 13.5 },
                    { id = 2, x = 20, y = 100, z = 13.5 },
                },
            })

            -- 1) Lead point corridor (East, ex > 103) is blocked by a building, while (tx, ty) = (100, 140) is clear:
            -- Must fall back to (tx, ty) straight North (steer == 0), NOT steer East into building!
            mock.setProcessLineOfSightHandler(function(_sx, _sy, _sz, ex, ey)
                if ey >= 135 and ex > 103 then
                    return true, 104, 120, 13.95, nil, -1, 0, 0
                end
                return false
            end)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[cop]["vehicle_right"] or 0,
                0,
                1e-4,
                "blocked lead point must fall back to clear (tx, ty) straight North instead of steering into lead"
            )
            assert_near(analogControls[cop]["vehicle_left"] or 0, 0, 1e-4)

            -- 2) Both lead point AND (tx, ty) corridors are blocked -> stays in PATH_FOLLOW (steers West/left)
            mock.setProcessLineOfSightHandler(function(_sx, _sy, _sz, _ex, ey)
                if ey >= 135 then
                    return true, 100, 120, 13.95, nil, 0, -1, 0
                end
                return false
            end)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop]["vehicle_left"] or 0) > 0.5,
                "blocked lead and target corridors must keep PATH_FOLLOW"
            )

            -- 3) usingLkp (hasLOS = false with server-synced lkpX/lkpY, even within 22m recent-LOS window)
            -- must keep PATH_FOLLOW instead of cutting directly to LKP!
            setElementPosition(suspectCar, 100, 118, 13.5)
            setElementPosition(suspect, 100, 118, 13.5)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                lkpX = 100,
                lkpY = 118,
                lkpZ = 13.5,
                waypoints = {
                    { id = 1, x = 60, y = 100, z = 13.5 },
                    { id = 2, x = 20, y = 100, z = 13.5 },
                },
            })
            mock.setProcessLineOfSightHandler(function() return false end)
            losClear = false
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop]["vehicle_left"] or 0) > 0.5,
                "usingLkp without LOS must keep PATH_FOLLOW instead of cutting directly"
            )
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[W1-3 R1] uses 2 parallel chassis-width rays in canStringPullToWaypoint to prevent corner cutting",
        function()
            local analogControls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalStrPull", "SERW13SP", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
            end
            _G.isLineOfSightClear = function() return false end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- Distant suspect with no LOS -> stays in PATH_FOLLOW
            local suspect = mock.createPlayer("CornerSuspect", "SERW13CS", { pos = { 200, 200, 13.5 } })
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            -- wp1 is straight North at (100, 118); wp2 turns East at (140, 118).
            -- Building corner clips ONLY one lateral (+-0.95m) bumper ray to wp2 while the center line is clear!
            local distWp2 = math.sqrt((40 * 40) + (18 * 18))
            local perpX = 18.0 / distWp2
            local perpY = -40.0 / distWp2
            mock.setProcessLineOfSightHandler(function(sx, sy, _sz, ex, _ey)
                if ex > 135 then
                    local latOffset = math.abs(((sx - 100) * perpX) + ((sy - 100) * perpY))
                    if latOffset > 0.5 then
                        return true, 120, 109, 13.95, nil, 0, -1, 0
                    end
                end
                return false
            end)

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {
                    { id = 1, x = 100, y = 118, z = 13.5 },
                    { id = 2, x = 140, y = 118, z = 13.5 },
                },
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            -- Must NOT string-pull to wp2 (East); stays on wp1 straight North (steer ~ 0)!
            assert_near(
                analogControls[cop]["vehicle_right"] or 0,
                0,
                1e-4,
                "blocked lateral bumper ray must prevent string-pulling across building corner to wp2"
            )
            assert_near(analogControls[cop]["vehicle_left"] or 0, 0, 1e-4)
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[W2-3] enforces +-60 deg vision cone, stealth 40m range, 360 deg loud audio, and skips raycast behind cop",
        function()
            local syncerMap = {}
            local losRayCalls = 0
            local targetDucked = false

            _G.localPlayer = mock.createPlayer("LocalPerc", "SERW23P", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function() return true end
            _G.isPedDucked = function() return targetDucked end
            _G.isLineOfSightClear = function()
                losRayCalls = losRayCalls + 1
                return true
            end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- Pure helper check via GtasaPoliceClient.evaluatePolicePerception
            assert_eq(type(GtasaPoliceClient and GtasaPoliceClient.evaluatePolicePerception), "function")
            local behindOk = GtasaPoliceClient.evaluatePolicePerception(
                100, 100, 13.5, 0, 100, 70, 13.5, false, false, 30
            )
            assert_false(behindOk, "quiet target 30m behind (180 deg) must NOT be perceived")

            local dx20 = -math.sin(math.rad(20)) * 60
            local dy20 = math.cos(math.rad(20)) * 60
            local frontOk = GtasaPoliceClient.evaluatePolicePerception(
                100, 100, 13.5, 0, 100 + dx20, 100 + dy20, 13.5, false, false, 60
            )
            assert_true(frontOk, "normal target 60m ahead at 20 deg must be perceived")

            local stealthFarOk = GtasaPoliceClient.evaluatePolicePerception(
                100, 100, 13.5, 0, 100, 155, 13.5, true, false, 55
            )
            assert_false(stealthFarOk, "stealth target 55m ahead (>40m) must NOT be perceived")

            local loudBehindOk = GtasaPoliceClient.evaluatePolicePerception(
                100, 100, 13.5, 0, 100, 70, 13.5, false, true, 30
            )
            assert_true(loudBehindOk, "loud target 30m behind (<=35m audio) must be perceived")

            -- End-to-end Syncer raycast savings & detection checks
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North (0, +1)
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            local suspect = _G.localPlayer
            -- 1) Behind cop at 30m (180 deg), quiet -> NOT detected and ZERO isLineOfSightClear calls!
            setElementPosition(suspect, 100, 70, 13.5)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                waypoints = {},
            })
            losRayCalls = 0
            mock.clearServerEvents()
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_eq(losRayCalls, 0, "target behind cop (180 deg, 30m) must NOT invoke isLineOfSightClear")
            local lastLos = nil
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportLOS" then lastLos = ev.args[3] end
            end
            assert_false(lastLos == true)

            -- 2) Loud target behind cop at 30m (recent weapon fire) -> detected via 360 deg audio!
            triggerEvent("onClientPlayerWeaponFire", localPlayer, 24)
            losRayCalls = 0
            mock.clearServerEvents()
            mock.advanceTime(720) -- past 500ms awareness grace at 30m
            assert_true(losRayCalls >= 1, "loud target at 30m behind must pass audio check and verify LOS")
            lastLos = nil
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportLOS" then lastLos = ev.args[3] end
            end
            assert_true(lastLos == true, "loud target at 30m behind must report LOS=true after grace")

            -- 3) Stealth crouched target 55m ahead (>40m stealth range) -> NOT detected, 0 raycasts!
            mock.advanceTime(4000) -- expire recent loud shot window
            targetDucked = true
            setElementPosition(suspect, 100, 155, 13.5)
            losRayCalls = 0
            mock.clearServerEvents()
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_eq(losRayCalls, 0, "crouched stealth target at 55m ahead (>40m) must NOT invoke isLineOfSightClear")

            -- 4) Normal target 60m ahead at 20 deg -> detected after awareness grace!
            targetDucked = false
            setElementPosition(suspect, 100 + dx20, 100 + dy20, 13.5)
            mock.clearServerEvents()
            mock.advanceTime(720)
            lastLos = nil
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportLOS" then lastLos = ev.args[3] end
            end
            assert_true(lastLos == true, "normal target 60m ahead at 20 deg must be detected")
            _G.isPedDucked = nil
        end
    )

    it("[W2-3] enforces 0.5s awareness grace >25m and instant detection <=25m", function()
        local syncerMap = {}
        _G.localPlayer = mock.createPlayer("LocalGrace", "SERW23G", { pos = { 100, 145, 13.5 } })
        _G.isElementSyncer = function(el) return syncerMap[el] == true end
        _G.setPedControlState = function() return true end
        _G.setPedAnalogControlState = function() return true end
        _G.isLineOfSightClear = function() return true end

        addEvent("gtasa:police:reportLOS", true)
        addEvent("gtasa:police:reportPublicShot", true)
        addEvent("gtasa:police:reportStuckReplan", true)

        GtasaPoliceData = nil
        GtasaPoliceClient = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
        local cop = createPed(280, 100, 100, 13.5)
        warpPedIntoVehicle(cop, cruiser, 0)
        syncerMap[cruiser] = true

        local suspect = _G.localPlayer
        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = cop,
            vehicle = cruiser,
            target = suspect,
            targets = { suspect },
            stars = 2,
            mode = "chase",
            pursuitPhase = "SEARCH",
            waypoints = {},
        })

        -- 1) At 45m (>25m): 1st tick (0ms continuous) must NOT report LOS=true!
        mock.clearServerEvents()
        mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
        local firstReport = nil
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:police:reportLOS" then firstReport = ev.args[3] end
        end
        assert_false(firstReport == true, "target at 45m must NOT report LOS=true on 1st tick (0ms)")

        -- Still < 500ms continuous (at 360ms elapsed) -> still false
        mock.advanceTime(360)
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:police:reportLOS" then
                assert_false(ev.args[3] == true, "target at 45m must NOT report LOS=true before 500ms grace")
            end
        end

        -- Advance past >= 500ms continuous detection -> reports LOS=true!
        mock.clearServerEvents()
        mock.advanceTime(240)
        local afterGrace = nil
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:police:reportLOS" then afterGrace = ev.args[3] end
        end
        assert_true(afterGrace == true, "target at 45m must report LOS=true after >=500ms continuous sight")

        -- 2) New cop seeing target at 20m (<=25m): instant LOS=true on 1st tick!
        local copClose = createPed(280, 100, 125, 13.5)
        setElementRotation(copClose, 0, 0, 0) -- Facing North toward suspect at y=145 (20m)
        syncerMap[copClose] = true
        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = copClose,
            vehicle = nil,
            target = suspect,
            targets = { suspect },
            stars = 2,
            mode = "chase",
            pursuitPhase = "SEARCH",
            waypoints = {},
        })
        mock.clearServerEvents()
        mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
        local instantClose = nil
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:police:reportLOS" and ev.args[1] == copClose then
                instantClose = ev.args[3]
            end
        end
        assert_true(instantClose == true, "target at 20m (<=25m) must report LOS=true immediately on 1st tick")
    end)

    it("[W2-3 R1] keeps local hasLOS false during 0.5s awareness grace in SEARCH (45m Rhino & 32m drive-by)",
        function()
            local controls = {}
            local analogControls = {}
            local drivebyState = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalGraceLocal", "SERW23GL", { pos = { 100, 145, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
                return true
            end
            _G.setPedDoingGangDriveby = function(ped, state)
                drivebyState[ped] = (state == true)
                return true
            end
            _G.isPedDoingGangDriveby = function(ped)
                return drivebyState[ped] == true
            end
            _G.setPedAimTarget = function() return true end
            _G.getVehicleTurretPosition = function() return 0, 0 end
            _G.setVehicleTurretPosition = function() return true end
            _G.isLineOfSightClear = function() return true end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportExplosiveFire", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) Rhino in SEARCH facing North at (100, 100) with target 45m ahead at (100, 145)
            local suspect = _G.localPlayer
            local rhino = createVehicle(432, 100, 100, 13.5, 0, 0, 0)
            local tankDriver = createPed(287, 100, 100, 13.5)
            warpPedIntoVehicle(tankDriver, rhino, 0)
            syncerMap[rhino] = true

            -- 2) 3* cruiser passenger in SEARCH at (100, 113) (32m from suspect: >25m grace, <=38m drive-by)
            local cruiser = createVehicle(596, 100, 113, 13.5, 0, 0, 0)
            local copPass = createPed(280, 100, 113, 13.5)
            giveWeapon(copPass, 29, 999, true)
            warpPedIntoVehicle(copPass, cruiser, 1)
            syncerMap[cruiser] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = tankDriver,
                vehicle = rhino,
                target = suspect,
                targets = { suspect },
                stars = 6,
                mode = "chase",
                pursuitPhase = "SEARCH",
                canShoot = true,
                waypoints = {},
            })
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copPass,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "SEARCH",
                canShoot = true,
                waypoints = {},
            })

            -- Tick 1 (0ms continuous) and tick 4 (360ms < 500ms grace):
            -- Local hasLOS MUST remain false -> neither Rhino nor drive-by may engage during grace!
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_false(
                controls[tankDriver] and controls[tankDriver]["vehicle_fire"] == true,
                "Rhino at 45m in SEARCH must NOT fire on tick 1 (0ms of 500ms awareness grace)"
            )
            assert_false(
                drivebyState[copPass] == true,
                "3* cruiser passenger at 32m in SEARCH must NOT start drive-by during awareness grace"
            )

            mock.advanceTime(360) -- 360ms elapsed (< 500ms)
            assert_false(
                controls[tankDriver] and controls[tankDriver]["vehicle_fire"] == true,
                "Rhino at 45m in SEARCH must NOT fire before 500ms awareness grace completes"
            )
            assert_false(
                drivebyState[copPass] == true,
                "3* cruiser passenger at 32m in SEARCH must NOT start drive-by before 500ms grace"
            )

            -- Advance past 500ms continuous sight -> awareness confirmed, both engage!
            mock.advanceTime(240)
            assert_true(
                controls[tankDriver] and controls[tankDriver]["vehicle_fire"] == true,
                "Rhino at 45m in SEARCH must fire once 500ms awareness grace completes"
            )
            assert_true(
                drivebyState[copPass] == true,
                "3* cruiser passenger at 32m in SEARCH must enter drive-by once 500ms grace completes"
            )
            _G.setPedDoingGangDriveby = nil
            _G.isPedDoingGangDriveby = nil
            _G.getVehicleTurretPosition = nil
            _G.setVehicleTurretPosition = nil
        end
    )

    it(
        "[W2-3 R1] allows lateral 90 deg drive-by (30m) and Rhino cannon (50m) in ACTIVE_PURSUIT while blocking SEARCH",
        function()
            local controls = {}
            local drivebyState = {}
            local syncerMap = {}

            -- Target 30m East (90 deg lateral) from cruiser at (100, 100) facing North
            _G.localPlayer = mock.createPlayer("LateralTarget", "SERW23LAT", { pos = { 130, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function() return true end
            _G.setPedDoingGangDriveby = function(ped, state)
                drivebyState[ped] = (state == true)
                return true
            end
            _G.isPedDoingGangDriveby = function(ped)
                return drivebyState[ped] == true
            end
            _G.setPedAimTarget = function() return true end
            -- Rhino turret pre-aligned East (-90 deg = -pi/2)
            _G.getVehicleTurretPosition = function() return -math.pi * 0.5, 0 end
            _G.setVehicleTurretPosition = function() return true end
            _G.isLineOfSightClear = function() return true end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportExplosiveFire", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = _G.localPlayer
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local copPass = createPed(280, 100, 100, 13.5)
            giveWeapon(copPass, 29, 999, true) -- MP5
            warpPedIntoVehicle(copPass, cruiser, 1)
            syncerMap[cruiser] = true

            -- 1) ACTIVE_PURSUIT: 30m lateral (90 deg) quiet target -> MUST enter drive-by and fire after 800ms delay!
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copPass,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                canShoot = true,
                waypoints = {},
            })
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                drivebyState[copPass] == true,
                "3* cruiser passenger in ACTIVE_PURSUIT must engage drive-by on 30m lateral (90 deg) target"
            )
            mock.advanceTime(960) -- past 800ms FIRST_SHOT_DELAY_MS
            assert_true(
                controls[copPass] and controls[copPass]["vehicle_fire"] == true,
                "3* cruiser passenger in ACTIVE_PURSUIT must fire drive-by at 30m lateral (90 deg) target"
            )

            -- 2) SEARCH: same 30m lateral quiet target -> combat MUST stay blocked (unseen)!
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copPass,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "SEARCH",
                canShoot = true,
                waypoints = {},
            })
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_false(
                drivebyState[copPass] == true,
                "3* cruiser passenger in SEARCH must NOT fire at undetected 30m lateral target"
            )
            assert_false(controls[copPass] and controls[copPass]["vehicle_fire"] == true)

            -- 3) Rhino 360 deg turret at 50m lateral (90 deg) in ACTIVE_PURSUIT -> MUST fire cannon!
            setElementPosition(suspect, 150, 100, 13.5) -- 50m East
            local rhino = createVehicle(432, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local tankDriver = createPed(287, 100, 100, 13.5)
            warpPedIntoVehicle(tankDriver, rhino, 0)
            syncerMap[cruiser] = false
            syncerMap[rhino] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = tankDriver,
                vehicle = rhino,
                target = suspect,
                targets = { suspect },
                stars = 6,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                canShoot = true,
                waypoints = {},
            })
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                controls[tankDriver] and controls[tankDriver]["vehicle_fire"] == true,
                "Rhino in ACTIVE_PURSUIT must fire 360 deg turret at 50m lateral (90 deg) target"
            )

            _G.setPedDoingGangDriveby = nil
            _G.isPedDoingGangDriveby = nil
            _G.getVehicleTurretPosition = nil
            _G.setVehicleTurretPosition = nil
        end
    )

    it(
        "[W2-3 POL-EXPL-1/2] filters stray vehicle explosions, tracks projectile creation, and separates throttles",
        function()
            _G.localPlayer = mock.createPlayer("LocalExpl", "SERW23E", { pos = { 100, 100, 13.5 } })
            local otherPlayer = mock.createPlayer("OtherExpl", "SERW23EO", { pos = { 110, 100, 13.5 } })
            _G.isElementSyncer = function() return false end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportExplosiveFire", true)
            addEvent("gtasa:police:reportVehicleDamage", true)
            addEvent("gtasa:police:reportPedAssault", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) Stray vehicle explosion (type 4) without recent explosive fire -> ignored!
            mock.clearServerEvents()
            triggerEvent("onClientExplosion", localPlayer, 105, 100, 13.5, 4)
            assert_eq(
                #mock.getServerEvents(),
                0,
                "vehicle explosion (type 4) without recent explosive fire must be ignored"
            )

            -- 2) Normal bullet shot (Deagle weapon 24) does NOT unlock vehicle explosion (type 4)!
            mock.advanceTime(2000)
            mock.clearServerEvents()
            triggerEvent("onClientPlayerWeaponFire", localPlayer, 24)
            mock.advanceTime(200)
            triggerEvent("onClientExplosion", localPlayer, 110, 100, 13.5, 4)
            local sawBulletExpl = false
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportPublicShot" and ev.args[1] == true then
                    sawBulletExpl = true
                end
            end
            assert_false(sawBulletExpl, "normal bullet fire must NOT unlock vehicle explosion (type 4)")

            -- 3) Projectile created by ANOTHER player does NOT unlock localPlayer's vehicle explosion!
            mock.advanceTime(2000)
            mock.clearServerEvents()
            triggerEvent("onClientProjectileCreation", root, otherPlayer)
            mock.advanceTime(200)
            triggerEvent("onClientExplosion", localPlayer, 112, 100, 13.5, 4)
            assert_eq(#mock.getServerEvents(), 0, "other player's projectile must not unlock local vehicle explosion")

            -- 3b) Non-explosive projectile (Tear Gas type 17, Flare type 58) created by localPlayer
            --     must NOT emit reportExplosiveFire or unlock vehicle explosion (type 4)!
            mock.advanceTime(2000)
            mock.clearServerEvents()
            local tearGasProj = createElement("projectile")
            tearGasProj.projectileType = 17
            assert_eq(getProjectileType(tearGasProj), 17)
            triggerEvent("onClientProjectileCreation", tearGasProj, localPlayer)
            mock.advanceTime(200)
            triggerEvent("onClientExplosion", localPlayer, 113, 100, 13.5, 4)
            assert_eq(
                #mock.getServerEvents(),
                0,
                "tear gas projectile (type 17) must NOT emit reportExplosiveFire or unlock vehicle explosion"
            )

            local flareProj = createElement("projectile")
            setElementModel(flareProj, 58)
            assert_eq(getProjectileType(flareProj), 58)
            triggerEvent("onClientProjectileCreation", flareProj, localPlayer)
            assert_eq(#mock.getServerEvents(), 0, "flare projectile (type 58) must NOT emit reportExplosiveFire")

            -- 4) onClientProjectileCreation with RPG projectile (type 19) and creator = localPlayer
            --    emits reportExplosiveFire AND unlocks vehicle explosion (type 4) within 300ms!
            mock.advanceTime(2000)
            mock.clearServerEvents()
            triggerEvent("onClientPlayerWeaponFire", localPlayer, 24) -- gunshot right before projectile
            mock.advanceTime(100)
            local rpgProj = createElement("projectile")
            rpgProj.projectileType = 19
            assert_eq(getProjectileType(rpgProj), 19)
            triggerEvent("onClientProjectileCreation", rpgProj, localPlayer)
            mock.advanceTime(300)
            triggerEvent("onClientExplosion", localPlayer, 118, 102, 13.5, 4)

            local shotSent = false
            local explosiveFireSent = false
            local explEvent = nil
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportExplosiveFire" then
                    explosiveFireSent = true
                elseif ev.name == "gtasa:police:reportPublicShot" then
                    if ev.args[1] == false then
                        shotSent = true
                    elseif ev.args[1] == true then
                        explEvent = ev
                    end
                end
            end
            assert_true(shotSent, "gunshot must emit reportPublicShot(false)")
            assert_true(explosiveFireSent, "onClientProjectileCreation(localPlayer) must emit reportExplosiveFire")
            assert_not_nil(
                explEvent,
                "vehicle explosion 300ms after onClientProjectileCreation(localPlayer) must be reported"
            )
            assert_near(explEvent.args[2], 118, 1e-4)
            assert_near(explEvent.args[3], 102, 1e-4)
            assert_near(explEvent.args[4], 13.5, 1e-4)

            -- 5) Cleanup: after onClientResourceStop, onClientProjectileCreation handler must be removed!
            triggerEvent("onClientResourceStop", resourceRoot)
            mock.clearServerEvents()
            mock.advanceTime(2000)
            triggerEvent("onClientProjectileCreation", root, localPlayer)
            assert_eq(
                #mock.getServerEvents(),
                0,
                "stopClientSync must remove onClientProjectileCreation handler"
            )
        end
    )

    it("[W3-1] keeps INTERCEPTOR on intercept waypoints >=35m even with clear LOS, and converges <35m", function()
        local analogControls = {}
        local syncerMap = {}

        _G.localPlayer = mock.createPlayer("LocalInterc", "SERW31CI", { pos = { 100, 160, 13.5 } })
        _G.isElementSyncer = function(el) return syncerMap[el] == true end
        _G.setPedControlState = function() return true end
        _G.setPedAnalogControlState = function(ped, ctrl, val)
            analogControls[ped] = analogControls[ped] or {}
            analogControls[ped][ctrl] = val
        end
        _G.isLineOfSightClear = function() return true end
        mock.setProcessLineOfSightHandler(function() return false end) -- 100% clear Driveable LOS!

        addEvent("gtasa:police:reportLOS", true)
        addEvent("gtasa:police:reportStuckReplan", true)

        GtasaPoliceData = nil
        GtasaPoliceClient = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        -- Cruiser facing North at (100, 100), suspect 60m North at (100, 160) with full Driveable LOS.
        -- Intercept waypoints route West (LEFT, vehicle_left > 0) to cut off parallel street!
        local suspect = _G.localPlayer
        local suspectCar = createVehicle(411, 100, 160, 13.5, 0, 0, 0)
        warpPedIntoVehicle(suspect, suspectCar, 0)

        local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0)
        local cop = createPed(280, 100, 100, 13.5)
        warpPedIntoVehicle(cop, cruiser, 0)
        syncerMap[cruiser] = true

        triggerEvent("gtasa:policeSyncState", resourceRoot, {
            ped = cop,
            vehicle = cruiser,
            target = suspect,
            targets = { suspect },
            stars = 3,
            mode = "chase",
            pursuitPhase = "ACTIVE_PURSUIT",
            role = "INTERCEPTOR",
            waypoints = {
                { id = 1, x = 60, y = 100, z = 13.5 },
                { id = 2, x = 20, y = 140, z = 13.5 },
            },
        })

        -- At 60m (>= 35m): INTERCEPTOR must follow waypoints West (vehicle_left > 0.5), NOT chase straight North!
        mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
        assert_true(
            (analogControls[cop]["vehicle_left"] or 0) > 0.5,
            "INTERCEPTOR at 60m (>=35m) must keep following intercept waypoints instead of direct pursuit"
        )

        -- Move suspect to 25m North (< 35m) with clear Driveable LOS -> INTERCEPTOR converges directly North!
        setElementPosition(suspectCar, 100, 125, 13.5)
        setElementPosition(suspect, 100, 125, 13.5)
        for _ = 1, 3 do
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
        end
        assert_near(
            analogControls[cop]["vehicle_left"] or 0,
            0,
            1e-4,
            "INTERCEPTOR within <35m with Driveable LOS must converge directly onto target"
        )
        assert_near(analogControls[cop]["vehicle_right"] or 0, 0, 1e-4)
        mock.setProcessLineOfSightHandler(nil)
    end)

    it("[W3-1] enforces Vehicle Swap Stealth 40m frontal range and <=25m instant vs 0.5s grace recognition in Syncer",
        function()
            local syncerMap = {}
            local losRayCalls = 0

            _G.localPlayer = mock.createPlayer("LocalSwap", "SERW31CS", { pos = { 100, 155, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function() return true end
            _G.isLineOfSightClear = function()
                losRayCalls = losRayCalls + 1
                return true
            end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = _G.localPlayer
            local swappedCar = createVehicle(560, 100, 155, 13.5)
            warpPedIntoVehicle(suspect, swappedCar, 0)

            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            -- 1) At 55m ahead (> 40m stealth range) with vehicleSwapStealth=true -> NOT detected, 0 raycasts!
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                vehicleSwapStealth = true,
                targetStealthByPlayer = { [suspect] = true },
                waypoints = {},
            })
            losRayCalls = 0
            mock.clearServerEvents()
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_eq(losRayCalls, 0, "vehicleSwapStealth at 55m (>40m) must skip raycast and not detect")

            -- 2) At 32m ahead (25..40m) -> requires 0.5s Awareness Grace before reporting LOS=true
            setElementPosition(swappedCar, 100, 132, 13.5)
            setElementPosition(suspect, 100, 132, 13.5)
            mock.clearServerEvents()
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportLOS" then
                    assert_false(ev.args[3] == true, "vehicleSwapStealth at 32m must NOT confirm on 1st tick")
                end
            end
            mock.clearServerEvents()
            mock.advanceTime(600) -- past 500ms Awareness Grace
            local recognized32m = false
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportLOS" and ev.args[3] == true then
                    recognized32m = true
                end
            end
            assert_true(recognized32m, "vehicleSwapStealth at 32m must confirm recognition after 0.5s grace")

            -- 3) Coop isolation: innocent/non-stealth player B at 55m IS detected while stealth player A at 55m is NOT
            local suspectB = mock.createPlayer("CoopNonStealth", "SERW31CB", { pos = { 100, 155, 13.5 } })
            setElementPosition(swappedCar, 100, 155, 13.5)
            setElementPosition(suspect, 100, 155, 13.5)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect, suspectB },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                vehicleSwapStealth = true,
                targetStealthByPlayer = { [suspect] = true, [suspectB] = false },
                waypoints = {},
            })
            mock.clearServerEvents()
            mock.advanceTime(720) -- past 500ms grace
            local sawA, sawB = false, false
            for _, ev in ipairs(mock.getServerEvents()) do
                if ev.name == "gtasa:police:reportLOS" and ev.args[3] == true then
                    if ev.args[2] == suspect then sawA = true end
                    if ev.args[2] == suspectB then sawB = true end
                end
            end
            assert_false(sawA, "stealth player A at 55m must remain undetected")
            assert_true(sawB, "non-stealth coop player B at 55m must still be detected normally")
        end
    )

    it("[P3] keeps 9m waypoint reach (no corner cutting), holds handbrake without reverse <=2.5 km/h, rolls at LKP",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}
            local losClear = false

            _G.localPlayer = mock.createPlayer("LocalP3", "SERP3CL", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
                return true
            end
            _G.isLineOfSightClear = function() return losClear end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) WAYPOINT_REACH_DIST = 9.0 + no premature waypointIndex overwrite before 9m:
            -- Cruiser at (100, 100) facing North, wp1 at (100, 111) (11m >= 9m, < 14m), wp2 at (140, 111) (East).
            -- Building blocks string-pull to wp2. Cruiser MUST keep wp1 and steer North (not cut corner East!).
            local suspect = mock.createPlayer("P3Target", "SERP3T", { pos = { 300, 300, 13.5 } })
            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0)
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            mock.setProcessLineOfSightHandler(function(_sx, _sy, _sz, ex)
                if ex > 125 then
                    return true, 115, 105, 13.95, nil, 0, -1, 0 -- blocks string-pull to wp2
                end
                return false
            end)

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                lkpX = 140,
                lkpY = 111,
                lkpZ = 13.5,
                waypoints = {
                    { id = 1, x = 100, y = 111, z = 13.5 },
                    { id = 2, x = 140, y = 111, z = 13.5 },
                },
            })

            setElementVelocity(cruiser, 0, 0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[cop]["vehicle_right"] or 0,
                0,
                1e-4,
                "wp1 at 11m (>=9m) must NOT be skipped prematurely (no corner cutting)"
            )
            assert_near(analogControls[cop]["vehicle_left"] or 0, 0, 1e-4)

            -- Advance to (100, 104) -> 7m from wp1 (< 9m): skips wp1 and smoothly turns East (vehicle_right)!
            setElementPosition(cruiser, 100, 104, 13.5)
            setElementPosition(cop, 100, 104, 13.5)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[cop]["vehicle_right"] or 0,
                GtasaPoliceData.CONTEXT_STEER_SLEW_NORMAL,
                1e-4,
                "first tick into East turn must apply smoothSteer normal slew"
            )
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop]["vehicle_right"] or 0) > 0.5,
                "wp1 at 7m (<9m) must advance to wp2 and turn East"
            )

            -- 2) Brake hold without accidental reverse when speedKmh <= 2.5 vs braking when speedKmh > 2.5:
            -- All rays blocked -> cs.allBlocked == true -> driveMode == "brake", targetKmh == 0.0
            mock.setProcessLineOfSightHandler(function()
                return true, 100, 104.5, 13.85, nil, 0, -1, 0
            end)
            setElementVelocity(cruiser, 0, 0, 0) -- 0 km/h (<= 2.5)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(controls[cop]["handbrake"] == true, "stopped brake hold (<=2.5 km/h) must engage handbrake")
            assert_near(
                analogControls[cop]["brake_reverse"] or 0,
                0,
                1e-4,
                "stopped brake hold (<=2.5 km/h) must NEVER press brake_reverse > 0"
            )
            assert_near(analogControls[cop]["accelerate"] or 0, 0, 1e-4)

            -- Same brake condition while moving at 36 km/h (> 2.5 km/h) -> applies brake_reverse = 0.8 (no handbrake)
            setElementVelocity(cruiser, 0, 0.2, 0) -- 36 km/h
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_false(controls[cop]["handbrake"] == true, "moving brake (>2.5 km/h) should not lock handbrake")
            assert_near(
                analogControls[cop]["brake_reverse"] or 0,
                0.8,
                1e-4,
                "moving brake (>2.5 km/h) must apply brake_reverse = 0.8"
            )

            -- 3) Anti-stall at LKP: usingLkp, not hasWaypoints, distToNav < 12 -> roll slowly forward (<25 km/h)
            mock.setProcessLineOfSightHandler(function() return false end)
            local cruiser2 = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            local cop2 = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop2, cruiser2, 0)
            syncerMap[cruiser] = false
            syncerMap[cruiser2] = true
            setElementVelocity(cruiser2, 0, 0.05, 0) -- 9 km/h (< 25 km/h)

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop2,
                vehicle = cruiser2,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                lkpX = 100,
                lkpY = 95, -- 5m behind (< 12m distToNav)
                lkpZ = 13.5,
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop2]["accelerate"] or 0) > 0.2,
                "usingLkp without waypoints at <12m must keep rolling slowly forward while speed < 25 km/h"
            )
            assert_near(analogControls[cop2]["brake_reverse"] or 0, 0, 1e-4)
            assert_false(controls[cop2]["handbrake"] == true)
            assert_near(analogControls[cop2]["vehicle_left"] or 0, 0, 1e-4)
            assert_near(analogControls[cop2]["vehicle_right"] or 0, 0, 1e-4)
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[S3] recovers embedded police vehicle onto ground while ignoring ceilings, bridges, "
        .. "normal ground, flipped cars, and honoring 600ms cooldown",
        function()
            local syncerMap = {}
            _G.localPlayer = mock.createPlayer("LocalS3", "SERS3CL", { pos = { 100, 100, 10.0 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function() return true end
            _G.isLineOfSightClear = function() return false end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = mock.createPlayer("S3Target", "SERS3T", { pos = { 200, 200, 10.0 } })
            local cruiser = createVehicle(596, 100, 100, 10.0, 0, 0, 0)
            local cop = createPed(280, 100, 100, 10.0)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true
            setElementVelocity(cruiser, 0, 0.1, -0.25)

            local probeCfg = { hit = true, hz = 10.20, nz = 0.92, calls = 0 }
            mock.setProcessLineOfSightHandler(function(sx, sy, sz, ex, ey, ez)
                if math.abs(sx - ex) < 1e-4 and math.abs(sy - ey) < 1e-4 and sz > ez then
                    probeCfg.calls = probeCfg.calls + 1
                    if probeCfg.hit then
                        return true, sx, sy, probeCfg.hz, nil, 0, 0, probeCfg.nz
                    end
                    return false
                end
                return false
            end)

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                waypoints = {},
            })

            -- 1) First sync runs immediately: sinkDepth = 1.15 -> lifts to 11.30 and zeroes negative velZ
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS) -- t = 120
            local _, _, vz1 = getElementPosition(cruiser)
            local _, _, velZ1 = getElementVelocity(cruiser)
            assert_eq(probeCfg.calls, 1)
            assert_near(vz1, 11.30, 1e-4)
            assert_near(velZ1, 0.0, 1e-4)

            -- 2) 600ms cooldown enforced even after 450ms check interval elapses:
            -- Re-embed at z = 10.0; advance 480ms (t = 600, elapsed = 480ms >= 450ms check, < 600ms cooldown)
            setElementPosition(cruiser, 100, 100, 10.0)
            mock.advanceTime(480) -- t = 600
            local _, _, vzCooldown = getElementPosition(cruiser)
            assert_eq(probeCfg.calls, 2, "450ms check interval should run at +480ms")
            assert_near(vzCooldown, 10.0, 1e-4, "600ms lift cooldown must prevent re-lifting at +480ms")

            -- Advance another 480ms (t = 1080, elapsed since lift = 960ms >= 600ms) -> lifts again
            mock.advanceTime(480) -- t = 1080
            local _, _, vzAfterCd = getElementPosition(cruiser)
            assert_near(vzAfterCd, 11.30, 1e-4)

            -- 3) Ignores ceiling hits (nz < 0)
            setElementPosition(cruiser, 100, 100, 10.0)
            probeCfg.hz = 10.50
            probeCfg.nz = -1.0
            mock.advanceTime(720) -- past both 450ms check and 600ms cooldown
            local _, _, vzCeil = getElementPosition(cruiser)
            assert_near(vzCeil, 10.0, 1e-4, "ceiling normal (nz < 0) must be ignored")

            -- 4) Ignores bridges overhead (sinkDepth > 2.80)
            probeCfg.hz = 12.00 -- wheelZ = 9.05 -> sinkDepth = 2.95 > 2.80
            probeCfg.nz = 1.0
            mock.advanceTime(720)
            local _, _, vzBridge = getElementPosition(cruiser)
            assert_near(vzBridge, 10.0, 1e-4, "bridge above car (sinkDepth > 2.80) must be ignored")

            -- 5) Ignores normal ground (sinkDepth <= 0.30)
            probeCfg.hz = 9.30 -- wheelZ = 9.05 -> sinkDepth = 0.25 <= 0.30
            probeCfg.nz = 1.0
            mock.advanceTime(720)
            local _, _, vzNormal = getElementPosition(cruiser)
            assert_near(vzNormal, 10.0, 1e-4, "normal ground (sinkDepth <= 0.30) must not lift")

            -- 6) Ignores flipped cars (upZ < 0.5)
            setElementRotation(cruiser, 180, 0, 0)
            probeCfg.hz = 10.50
            probeCfg.nz = 1.0
            mock.advanceTime(720)
            local _, _, vzFlipped = getElementPosition(cruiser)
            assert_near(vzFlipped, 10.0, 1e-4, "flipped vehicle (upZ < 0.5) must not lift")

            -- 7) Honors getElementDistanceFromCentreOfMassToBaseOfModel when available
            setElementRotation(cruiser, 0, 0, 0)
            _G.getElementDistanceFromCentreOfMassToBaseOfModel = function() return 1.20 end
            probeCfg.hz = 10.20 -- wheelZ = 10.0 - 1.20 = 8.80 -> sinkDepth = 1.40 -> newZ = 10.20 + 1.20 + 0.15 = 11.55
            probeCfg.nz = 1.0
            mock.advanceTime(720)
            local _, _, vzCustomBase = getElementPosition(cruiser)
            assert_near(vzCustomBase, 11.55, 1e-4)

            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[P4] aims predictive RAM/PIT <=28m, boosts straight chase, coasts +8 km/h, "
        .. "brakes on-foot, and blocks sharp corner string-pull",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalP4", "SERP4CL", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
                return true
            end
            _G.isLineOfSightClear = function() return true end
            mock.setProcessLineOfSightHandler(function() return false end)

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) Predictive RAM at <= 28m (must NOT bypass computePursuitTargetPoint!):
            -- Target car 20m North moving East (0.25 -> 45 km/h). RAM aims ahead (+X), so cruiser steers RIGHT!
            local suspect = mock.createPlayer("P4Suspect", "SERP4S", { pos = { 100, 120, 13.5 } })
            local suspectCar = createVehicle(411, 100, 120, 13.5, 0, 0, 270)
            setElementVelocity(suspectCar, 0.25, 0, 0) -- 45 km/h East
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            setElementVelocity(cruiser, 0, 0.35, 0) -- 63 km/h North
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop]["vehicle_right"] or 0) > 0.15,
                "at <=28m against moving vehicle, updateVehiclePursuit must use predictive RAM lead and steer right"
            )
            assert_near(analogControls[cop]["accelerate"] or 0, 1.0, 1e-4)

            -- 2) Pursuit boost velocity on clean straight pursuit (>18m, >=35 km/h, absDiff<=18, upright, no obstacle)
            setElementPosition(suspectCar, 100, 145, 13.5)
            setElementPosition(suspect, 100, 145, 13.5)
            setElementRotation(suspectCar, 0, 0, 0)
            setElementVelocity(suspectCar, 0, 0.90, 0) -- 162 km/h North
            setElementPosition(cruiser, 100, 100, 13.5)
            setElementPosition(cop, 100, 100, 13.5)
            setElementRotation(cruiser, 0, 0, 0)
            setElementVelocity(cruiser, 0, 80.0 / 180.0, 0) -- 80 km/h North
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local _, boostedVy = getElementVelocity(cruiser)
            assert_true(
                (boostedVy * 180.0) > 81.5,
                "straight unobstructed cruiser chasing fast car must receive pursuit boost velocity"
            )

            -- 3) Coast within +8 km/h of target speed instead of slamming brakes:
            -- Using LKP cruiseAwaitSearch (targetKmh = 25.0) at 30 km/h (+5 km/h <= +8 km/h margin) -> COAST!
            local cruiserCoast = createVehicle(596, 200, 200, 13.5, 0, 0, 0)
            setElementVelocity(cruiserCoast, 0, 30.0 / 180.0, 0) -- 30 km/h (> 25, <= 25 + 8)
            local copCoast = createPed(280, 200, 200, 13.5)
            warpPedIntoVehicle(copCoast, cruiserCoast, 0)
            syncerMap[cruiser] = false
            syncerMap[cruiserCoast] = true
            _G.isLineOfSightClear = function() return false end

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copCoast,
                vehicle = cruiserCoast,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                lkpX = 200,
                lkpY = 195, -- 5m away (< 12m -> cruiseAwaitSearch, baseTargetKmh = 25)
                lkpZ = 13.5,
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[copCoast]["accelerate"] or 0,
                0,
                1e-4,
                "within +8 km/h coast band must release throttle"
            )
            assert_near(
                analogControls[copCoast]["brake_reverse"] or 0,
                0,
                1e-4,
                "within +8 km/h coast band must NOT slam brakes"
            )

            -- Genuine overspeed (45 km/h > 25 + 8 = 33 km/h) -> applies proportional brake_reverse in [0.35, 1.0]
            setElementVelocity(cruiserCoast, 0, 45.0 / 180.0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(analogControls[copCoast]["accelerate"] or 0, 0, 1e-4)
            assert_true(
                (analogControls[copCoast]["brake_reverse"] or 0) >= 0.35,
                "overspeed > +8 km/h above targetKmh must apply proportional braking"
            )

            -- 4) On-foot safety preserved: even +2 km/h over on-foot approach targetKmh STILL brakes (NO coast!)
            local footSuspect = mock.createPlayer("P4FootSuspect", "SERP4FS", { pos = { 300, 325, 13.5 } })
            local cruiserFoot = createVehicle(596, 300, 300, 13.5, 0, 0, 0)
            -- At 25m on-foot target, approach speed is ~60.77 km/h; drive at 63 km/h (+2.2 km/h < +8 km/h)
            setElementVelocity(cruiserFoot, 0, 63.0 / 180.0, 0)
            local copFoot = createPed(280, 300, 300, 13.5)
            warpPedIntoVehicle(copFoot, cruiserFoot, 0)
            syncerMap[cruiserCoast] = false
            syncerMap[cruiserFoot] = true
            _G.isLineOfSightClear = function() return true end

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copFoot,
                vehicle = cruiserFoot,
                target = footSuspect,
                targets = { footSuspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                waypoints = {},
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(analogControls[copFoot]["accelerate"] or 0, 0, 1e-4)
            assert_true(
                (analogControls[copFoot]["brake_reverse"] or 0) >= 0.35,
                "protectOnFootTarget must ALWAYS brake instead of coasting when above approach speed"
            )

            -- 5) Sharp corner string-pull guard: clear rays still refuse to skip 90-deg corner > 10m away
            local cruiserCorner = createVehicle(596, 400, 400, 13.5, 0, 0, 0)
            setElementVelocity(cruiserCorner, 0, 40.0 / 180.0, 0)
            local copCorner = createPed(280, 400, 400, 13.5)
            warpPedIntoVehicle(copCorner, cruiserCorner, 0)
            syncerMap[cruiserFoot] = false
            syncerMap[cruiserCorner] = true
            _G.isLineOfSightClear = function() return false end

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copCorner,
                vehicle = cruiserCorner,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                lkpX = 440,
                lkpY = 418,
                lkpZ = 13.5,
                waypoints = {
                    { id = 1, x = 400, y = 418, z = 13.5 }, -- 18m ahead (> 10m)
                    { id = 2, x = 440, y = 418, z = 13.5 }, -- 90 deg East turn
                },
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[copCorner]["vehicle_right"] or 0,
                0,
                1e-4,
                "clear rays must STILL NOT string-pull or cut a 90-deg corner >10m ahead"
            )
            assert_near(analogControls[copCorner]["vehicle_left"] or 0, 0, 1e-4)

            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[P4-Fix B1/B2] skips boost on corners, airborne, sideways/reverse, PIVOT_EXIT, and caps on-foot pivot speed",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}
            local onGroundFlag = true

            _G.localPlayer = mock.createPlayer("LocalP4Fix", "SERP4FIX", { pos = { 100, 100, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.isVehicleOnGround = function() return onGroundFlag end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
                return true
            end
            _G.isLineOfSightClear = function() return true end
            mock.setProcessLineOfSightHandler(function() return false end)

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) B1: Waypoint path approaching a 90-deg corner (cornerSpeedCapKmh < 180) MUST NOT boost!
            -- Place suspect far away in INTERCEPTOR mode (>= 35m) so useWaypoints = true even with clear LOS.
            local suspect = mock.createPlayer("P4FixSuspect", "SERP4FS1", { pos = { 100, 180, 13.5 } })
            local suspectCar = createVehicle(411, 100, 180, 13.5, 0, 0, 0)
            setElementVelocity(suspectCar, 0, 0.90, 0) -- 162 km/h
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local cruiser = createVehicle(596, 100, 100, 13.5, 0, 0, 0) -- Facing North
            setElementVelocity(cruiser, 0, 80.0 / 180.0, 0) -- 80 km/h North (below corner cap ~119.5 at 32m)
            local cop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                role = "INTERCEPTOR",
                waypoints = {
                    { id = 1, x = 100, y = 132, z = 13.5 }, -- 32m ahead -> 90-deg turn, cap ~ 119.5 (< 180)
                    { id = 2, x = 160, y = 132, z = 13.5 },
                },
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local _, cornerVy = getElementVelocity(cruiser)
            assert_near(
                cornerVy * 180.0,
                80.0,
                1e-3,
                "B1: Syncer must NOT apply pursuit boost when approaching a corner (cornerSpeedCapKmh < 180)"
            )

            -- Straight waypoint path (cornerSpeedCapKmh == 185 >= 180) DOES allow boost!
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                role = "INTERCEPTOR",
                waypoints = {
                    { id = 1, x = 100, y = 140, z = 13.5 },
                    { id = 2, x = 100, y = 200, z = 13.5 },
                },
            })
            setElementVelocity(cruiser, 0, 80.0 / 180.0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local _, straightWpVy = getElementVelocity(cruiser)
            assert_true(
                (straightWpVy * 180.0) > 81.5,
                "B1: straight waypoint highway catch-up (cornerSpeedCapKmh >= 180) must still allow boost"
            )

            -- 2) B2: Airborne check (isVehicleOnGround == false) MUST skip boost!
            onGroundFlag = false
            setElementPosition(suspectCar, 100, 145, 13.5)
            setElementPosition(suspect, 100, 145, 13.5)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                role = "PURSUER",
                waypoints = {},
            })
            setElementVelocity(cruiser, 0, 80.0 / 180.0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local _, airVy = getElementVelocity(cruiser)
            assert_near(
                airVy * 180.0,
                80.0,
                1e-3,
                "B2: Syncer must skip boost when isVehicleOnGround returns false"
            )

            -- 3) B2: Grounded cruiser sliding sideways or moving in reverse MUST NOT boost!
            onGroundFlag = true
            setElementVelocity(cruiser, 80.0 / 180.0, 0, 0) -- sideways East while nose faces North
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local sideVx, sideVy = getElementVelocity(cruiser)
            assert_near(sideVx * 180.0, 80.0, 1e-3, "B2: sideways velocity must NOT be boosted")
            assert_near(sideVy * 180.0, 0.0, 1e-3)

            setElementVelocity(cruiser, 0, -80.0 / 180.0, 0) -- reverse South while nose faces North
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local _, revVy = getElementVelocity(cruiser)
            assert_near(revVy * 180.0, -80.0, 1e-3, "B2: reverse velocity must NOT be boosted")

            -- 3b) B2: PIVOT_EXIT chasing a vehicle at 40 km/h (< 55 km/h pivot target) MUST NOT boost!
            local cruiserPivotVeh = createVehicle(596, 500, 500, 13.5, 0, 0, 0)
            local copPivotVeh = createPed(280, 500, 500, 13.5)
            warpPedIntoVehicle(copPivotVeh, cruiserPivotVeh, 0)
            setElementPosition(suspectCar, 500, 560, 13.5)
            setElementPosition(suspect, 500, 560, 13.5)
            syncerMap[cruiser] = false
            syncerMap[cruiserPivotVeh] = true
            local blockPivotVeh = true
            mock.setProcessLineOfSightHandler(function(_sx, _sy, _sz, _ex, ey)
                if blockPivotVeh and ey > 500 then
                    return true, 500, 502.5, 13.85, nil, 0, -1, 0
                end
                return false
            end)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copPivotVeh,
                vehicle = cruiserPivotVeh,
                target = suspect,
                targets = { suspect },
                stars = 3,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                waypoints = {},
            })
            setElementVelocity(cruiserPivotVeh, 0, 0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS) -- STUCK_CHECK
            mock.advanceTime(600) -- REVERSE_COMMIT
            blockPivotVeh = false
            setElementPosition(cruiserPivotVeh, 500, 496.0, 13.5) -- backed up 4m -> transitions to PIVOT_EXIT
            setElementPosition(copPivotVeh, 500, 496.0, 13.5)
            setElementVelocity(cruiserPivotVeh, 0, 40.0 / 180.0, 0) -- 40 km/h (< 55 pivot speed, > 35 boost min)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            local _, pivotVehVy = getElementVelocity(cruiserPivotVeh)
            assert_near(
                pivotVehVy * 180.0,
                40.0,
                1e-3,
                "B2: Syncer must NOT boost during PIVOT_EXIT even when chasing a vehicle"
            )
            syncerMap[cruiserPivotVeh] = false

            -- 4) B2 polish: On-foot suspect near a cruiser in PIVOT_EXIT must cap pivot speed (no 55 km/h ram!)
            local footSuspect = mock.createPlayer("P4FixFoot", "SERP4FF", { pos = { 300, 310, 13.5 } })
            local cruiserPivot = createVehicle(596, 300, 300, 13.5, 0, 0, 0)
            local copPivot = createPed(280, 300, 300, 13.5)
            warpPedIntoVehicle(copPivot, cruiserPivot, 0)
            syncerMap[cruiser] = false
            syncerMap[cruiserPivot] = true

            -- Place suspect 30m away initially so cruiser isn't in immediate dismount stop; trigger frontal block
            -- to enter REVERSE_COMMIT, then move suspect to 24m (outside 22m dismount, inside 35m approach curve)
            -- or verify PIVOT_EXIT respects computeOnFootApproachSpeed!
            setElementPosition(footSuspect, 300, 326, 13.5) -- 26m (> 22m dismount, < 35m brake curve -> ~53 km/h?)
            -- Even clearer: move suspect to 23m -> computeOnFootApproachSpeed(23, 55) ~ 30 km/h (< 55 km/h)
            setElementPosition(footSuspect, 300, 323, 13.5)
            local blockFront = true
            mock.setProcessLineOfSightHandler(function(_sx, _sy, _sz, _ex, ey)
                if blockFront and ey > 300 then
                    return true, 300, 302.5, 13.85, nil, 0, -1, 0
                end
                return false
            end)
            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = copPivot,
                vehicle = cruiserPivot,
                target = footSuspect,
                targets = { footSuspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                waypoints = {},
            })
            setElementVelocity(cruiserPivot, 0, 0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS) -- STUCK_CHECK
            mock.advanceTime(600) -- past 500ms confirm -> REVERSE_COMMIT

            -- Back up 4.0m so FSM transitions to PIVOT_EXIT (frontClear >= 8.0m & revDist >= 2.6m),
            -- clear frontal obstacle, set speed = 30.5 km/h
            -- (below UNSTUCK_PIVOT_KMH=32, but ABOVE computeOnFootApproachSpeed(23, 32) ~ 28.31 km/h!)
            blockFront = false
            setElementPosition(cruiserPivot, 300, 296.0, 13.5) -- 27m from suspect (y=323); move suspect to y=319 (23m)
            setElementPosition(copPivot, 300, 296.0, 13.5)
            setElementPosition(footSuspect, 300, 319.0, 13.5) -- 23m away (> 22m dismount!)
            setElementVelocity(cruiserPivot, 0, 30.5 / 180.0, 0) -- 30.5 km/h: < 32 pivot speed, > 28.31 on-foot cap!
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[copPivot]["accelerate"] or 0,
                0,
                1e-4,
                "B2 polish: PIVOT_EXIT with protectOnFootTarget must cap speed via computeOnFootApproachSpeed"
            )
            assert_true(
                (analogControls[copPivot]["brake_reverse"] or 0) >= 0.35,
                "B2 polish: PIVOT_EXIT exceeding on-foot approach cap must brake instead of accelerating to 32 km/h"
            )

            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[Spec A2] ray-guides PIVOT_EXIT away from close frontal walls (<5.0m) and brakes on allBlocked",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalA2Pivot", "SERA2PV", { pos = { 400, 400, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function(ped, ctrl, val)
                controls[ped] = controls[ped] or {}
                controls[ped][ctrl] = val
                return true
            end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
                return true
            end
            _G.isLineOfSightClear = function() return true end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            local suspect = mock.createPlayer("A2PivotSuspect", "SERA2PS", { pos = { 400, 460, 13.5 } })
            local suspectCar = createVehicle(411, 400, 460, 13.5, 0, 0, 0)
            warpPedIntoVehicle(suspect, suspectCar, 0)

            local cruiser = createVehicle(596, 400, 400, 13.5, 0, 0, 0) -- Facing North
            local cop = createPed(280, 400, 400, 13.5)
            warpPedIntoVehicle(cop, cruiser, 0)
            syncerMap[cruiser] = true

            local scenario = "all_blocked"
            local rearHitDist = nil
            mock.setProcessLineOfSightHandler(function(sx, sy, sz, ex, ey, ez)
                -- Ignore vertical ground-sink probe
                if math.abs(ex - sx) < 1e-4 and math.abs(ey - sy) < 1e-4 and sz > ez then
                    return false
                end
                -- Rear ray (facing North: ey < sy)
                if ey < sy then
                    if rearHitDist ~= nil then
                        return true, sx, sy - rearHitDist, sz, nil, 0, 1, 0
                    end
                    return false
                end
                if scenario == "all_blocked" then
                    return true, sx, sy + 0.6, sz, nil, 0, -1, 0
                elseif scenario == "close_front_left_open" then
                    -- Block center (0 deg) and right (-18..-78 => ex > sx) at 3.5m (< 5.0m), leave left clear!
                    if (ex - sx) >= -0.3 then
                        return true, sx, sy + 1.4, sz, nil, 0, -1, 0
                    end
                    return false
                end
                return false
            end)

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop,
                vehicle = cruiser,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {},
            })

            -- Enter STUCK_CHECK -> REVERSE_COMMIT
            setElementVelocity(cruiser, 0, 0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            mock.advanceTime(600)
            assert_near(analogControls[cop]["brake_reverse"] or 0, 1.0, 1e-4, "must enter REVERSE_COMMIT")

            -- 1) Abort reverse via rear wall while ALL forward rays are still blocked -> PIVOT_EXIT must BRAKE!
            rearHitDist = 1.5
            scenario = "all_blocked"
            setElementVelocity(cruiser, 0, 20.0 / 180.0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(analogControls[cop]["accelerate"] or 0, 0, 1e-4, "allBlocked PIVOT_EXIT must NOT accelerate")
            assert_near(analogControls[cop]["brake_reverse"] or 0, 0.8, 1e-4, "moving allBlocked PIVOT_EXIT must brake")

            -- 2) Start a fresh cruiser to test PIVOT_EXIT with a close frontal wall (<5.0m) and open LEFT side:
            local cruiser2 = createVehicle(596, 420, 400, 13.5, 0, 0, 0)
            local cop2 = createPed(280, 420, 400, 13.5)
            warpPedIntoVehicle(cop2, cruiser2, 0)
            syncerMap[cruiser] = false
            syncerMap[cruiser2] = true
            rearHitDist = nil
            scenario = "all_blocked"

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop2,
                vehicle = cruiser2,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                waypoints = {},
            })
            setElementVelocity(cruiser2, 0, 0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS) -- STUCK_CHECK
            mock.advanceTime(600) -- REVERSE_COMMIT

            -- Transition into PIVOT_EXIT (backed up 5.2m) while wall is 3.5m (< 5.0m) on center+right, LEFT is open!
            scenario = "close_front_left_open"
            setElementPosition(cruiser2, 420, 394.8, 13.5)
            setElementPosition(cop2, 420, 394.8, 13.5)
            -- Speed = 25 km/h (< 32 km/h full pivot, but > scaled pivot ~11.2 km/h because frontClearRatio ~ 0.24)
            setElementVelocity(cruiser2, 0, 25.0 / 180.0, 0)
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop2]["vehicle_left"] or 0) > 0.5,
                "PIVOT_EXIT with <5.0m frontal wall must steer via cs.steer toward open left side"
            )
            assert_near(
                analogControls[cop2]["accelerate"] or 0,
                0,
                1e-4,
                "PIVOT_EXIT with <5.0m frontal wall must scale targetKmh down by frontClearRatio"
            )
            mock.setProcessLineOfSightHandler(nil)
        end
    )

    it("[Spec A2-Fix B1/B3] skips passed wp1 on sync refresh, flips steer on side obstacle, and clears opposite first",
        function()
            local analogControls = {}
            local steerCallLog = {}
            local syncerMap = {}

            _G.localPlayer = mock.createPlayer("LocalA2Fix", "SERA2FX", { pos = { 100, 112, 13.5 } })
            _G.isElementSyncer = function(el) return syncerMap[el] == true end
            _G.setPedControlState = function() return true end
            _G.setPedAnalogControlState = function(ped, ctrl, val)
                analogControls[ped] = analogControls[ped] or {}
                analogControls[ped][ctrl] = val
                if ctrl == "vehicle_left" or ctrl == "vehicle_right" then
                    steerCallLog[ped] = steerCallLog[ped] or {}
                    steerCallLog[ped][#steerCallLog[ped] + 1] = { ctrl = ctrl, val = val }
                end
                return true
            end
            _G.isLineOfSightClear = function() return false end
            mock.setProcessLineOfSightHandler(function() return false end)

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportStuckReplan", true)

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) B1: Cruiser at (100, 112) facing North on wp1=(100,100) -> wp2=(100,150)
            -- Even though wp1 is closer (12m < 38m), segment progress > 0 must advance to wp2 (no backward U-turn!)
            local suspect = mock.createPlayer("A2FixSuspect", "SERA2FS", { pos = { 100, 260, 13.5 } })
            local cruiser1 = createVehicle(596, 100, 112, 13.5, 0, 0, 0) -- Facing North
            local cop1 = createPed(280, 100, 112, 13.5)
            warpPedIntoVehicle(cop1, cruiser1, 0)
            syncerMap[cruiser1] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop1,
                vehicle = cruiser1,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "SEARCH",
                lkpX = 100,
                lkpY = 150,
                lkpZ = 13.5,
                waypoints = {
                    { id = 1, x = 100, y = 100, z = 13.5 },
                    { id = 2, x = 100, y = 150, z = 13.5 },
                },
            })

            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_near(
                analogControls[cop1]["vehicle_left"] or 0,
                0,
                1e-4,
                "B1: cruiser already past wp1 along wp1->wp2 must drive straight toward wp2 (no left U-turn)"
            )
            assert_near(
                analogControls[cop1]["vehicle_right"] or 0,
                0,
                1e-4,
                "B1: cruiser already past wp1 along wp1->wp2 must drive straight toward wp2 (no right U-turn)"
            )
            assert_near(analogControls[cop1]["accelerate"] or 0, 1.0, 1e-4)

            -- 2) B3 + clear-opposite-first ordering:
            -- Tick 1: Cruiser steers LEFT (> 0.5) toward suspect car at NW; must zero vehicle_right BEFORE vehicle_left
            local suspectCar = createVehicle(411, 60, 240, 13.5, 0, 0, 0)
            warpPedIntoVehicle(suspect, suspectCar, 0)
            setElementPosition(suspect, 60, 240, 13.5)
            local cruiser2 = createVehicle(596, 100, 200, 13.5, 0, 0, 0) -- Facing North
            local cop2 = createPed(280, 100, 200, 13.5)
            warpPedIntoVehicle(cop2, cruiser2, 0)
            syncerMap[cruiser1] = false
            syncerMap[cruiser2] = true
            _G.isLineOfSightClear = function() return true end

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = cop2,
                vehicle = cruiser2,
                target = suspect,
                targets = { suspect },
                stars = 2,
                mode = "chase",
                pursuitPhase = "ACTIVE_PURSUIT",
                waypoints = {},
            })

            steerCallLog[cop2] = {}
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true((analogControls[cop2]["vehicle_left"] or 0) > 0.5, "tick 1 must establish left steer > 0.5")
            assert_near(analogControls[cop2]["vehicle_right"] or 0, 0, 1e-4)
            assert_eq(#steerCallLog[cop2], 2, "must emit exactly 2 steering calls per tick")
            assert_eq(steerCallLog[cop2][1].ctrl, "vehicle_right", "left steer must zero vehicle_right FIRST")
            assert_near(steerCallLog[cop2][1].val, 0, 1e-4)
            assert_eq(steerCallLog[cop2][2].ctrl, "vehicle_left", "left steer must set vehicle_left SECOND")
            assert_true(steerCallLog[cop2][2].val > 0.5)

            -- Tick 2: Target straight ahead, side obstacle blocks ONLY left rays (+18/+42/+78) leaving 0 deg CLEAR!
            -- Syncer must pass maxFrontalDanger so smoothSteer flips immediately RIGHT on the very first tick!
            setElementPosition(suspectCar, 100, 240, 13.5)
            setElementPosition(suspect, 100, 240, 13.5)
            mock.setProcessLineOfSightHandler(function(sx, sy, sz, ex, _ey, ez)
                if math.abs(ex - sx) < 1e-4 and sz > ez then
                    return false -- ignore vertical ground-sink probe
                end
                if ex < 99.5 then
                    return true, sx, sy + 0.5, sz, nil, 1, 0, 0
                end
                return false
            end)

            steerCallLog[cop2] = {}
            mock.advanceTime(GtasaPoliceData.SYNC_TICK_MS)
            assert_true(
                (analogControls[cop2]["vehicle_right"] or 0) > 0.4,
                "B3: side obstacle on +18/+42 with clear 0 deg must flip steer RIGHT on the very first tick"
            )
            assert_near(analogControls[cop2]["vehicle_left"] or 0, 0, 1e-4)
            assert_eq(#steerCallLog[cop2], 2)
            assert_eq(steerCallLog[cop2][1].ctrl, "vehicle_left", "right steer must zero vehicle_left FIRST")
            assert_near(steerCallLog[cop2][1].val, 0, 1e-4)
            assert_eq(steerCallLog[cop2][2].ctrl, "vehicle_right", "right steer must set vehicle_right SECOND")
            assert_true(steerCallLog[cop2][2].val > 0.4)

            mock.setProcessLineOfSightHandler(nil)
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
