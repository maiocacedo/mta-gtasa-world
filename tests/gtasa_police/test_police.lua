-- luacheck: globals describe it beforeEach afterEach assert_eq assert_neq assert_true assert_false
-- luacheck: globals assert_nil assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource exports source client localPlayer
-- luacheck: globals createPed createVehicle destroyElement isElement getElementType getElementsByType
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementInterior setElementInterior getElementDimension setElementDimension
-- luacheck: globals getElementVelocity setElementVelocity getElementModel getElementSyncer setElementSyncer
-- luacheck: globals isPedDead killPed warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle
-- luacheck: globals getPedOccupiedVehicleSeat getVehicleOccupants getVehicleOccupant
-- luacheck: globals getPlayerWantedLevel setPlayerWantedLevel
-- luacheck: globals toggleVehicleRespawn getVehicleMaxPassengers
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerEvent triggerClientEvent triggerServerEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals isElementSyncer setPedControlState setPedAnalogControlState setPedAimTarget isLineOfSightClear
-- luacheck: globals GtasaPoliceData GtasaPoliceLogic GtasaPoolLogic
-- luacheck: globals getWantedLevel setWantedLevel addCrime clearWantedLevel
-- luacheck: globals isPolicePed isPoliceVehicle getActivePoliceCount
-- Strict Lua 5.1.5 TDD Suite for gtasa_police

local mock = require("tests.harness.mta_mock")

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
    local bustedCalls = {}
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

    mock.registerExport("gtasa_nav", "findPath", function(nodeType, startId, goalId, maxSteps)
        findPathCalls[#findPathCalls + 1] = {
            nodeType = nodeType,
            startId = startId,
            goalId = goalId,
            maxSteps = maxSteps,
        }
        if nodesById[startId] and nodesById[goalId] then
            if startId == goalId then
                return { startId }
            end
            return { startId, goalId }
        end
        return {}
    end)

    mock.registerExport("gtasa_world", "triggerBustedRespawn", function(player, bailAmount)
        bustedCalls[#bustedCalls + 1] = {
            player = player,
            bailAmount = bailAmount,
        }
        return true
    end)

    return {
        cfg = cfg,
        poolMgr = poolMgr,
        reserveCalls = reserveCalls,
        releaseCalls = releaseCalls,
        evictEvents = evictEvents,
        findPathCalls = findPathCalls,
        bustedCalls = bustedCalls,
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
        assert_eq(p1LS.decayMs, 45000)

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
        assert_eq(p2.decayMs, 75000)

        local p3 = Logic.getEscalationProfile(3, "LS", true)
        assert_eq(p3.maxVehicles, 4)
        assert_true(p3.intercept)
        assert_eq(p3.weapons, { 25, 29 })
        assert_eq(p3.decayMs, 150000)

        local p4 = Logic.getEscalationProfile(4, "LS", true)
        assert_eq(p4.maxVehicles, 6)
        assert_eq(p4.pedSkin, 285)
        assert_eq(p4.vehicleModels, { 427, 596 })
        assert_eq(p4.weapons, { 29, 31 })
        assert_eq(p4.decayMs, 150000)

        local p5 = Logic.getEscalationProfile(5, "SF", true)
        assert_eq(p5.maxVehicles, 8)
        assert_eq(p5.pedSkin, 286)
        assert_eq(p5.vehicleModels, { 490 })
        assert_eq(p5.weapons, { 31, 29 })

        local p6WithRhino = Logic.getEscalationProfile(6, "LV", true)
        assert_eq(p6WithRhino.maxVehicles, 12)
        assert_eq(p6WithRhino.pedSkin, 287)
        assert_eq(p6WithRhino.weapons, { 31 })
        assert_eq(p6WithRhino.vehicleModels, { 470, 433, 432 })

        local p6NoRhino = Logic.getEscalationProfile(6, "LV", false)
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

    it("handles Busted accumulation, bail calculation, and resets on speed/distance/LOS break", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()
        Logic.setWantedLevel(st, "p1", 3, 1000)

        -- 4 ticks of 500ms = 2000ms (not yet busted)
        for _ = 1, 4 do
            local trig, bail = Logic.updateBustedProgress(st, "p1", 2.0, 2.5, true, 500)
            assert_false(trig)
            assert_eq(bail, 0)
        end

        -- Speed >= 5.0 km/h resets timer!
        local trigFast = Logic.updateBustedProgress(st, "p1", 5.1, 2.0, true, 500)
        assert_false(trigFast)
        assert_eq(st.players["p1"].bustedProgressMs, 0)

        -- Distance >= 3.5m resets timer!
        Logic.updateBustedProgress(st, "p1", 1.0, 2.0, true, 1500)
        assert_eq(st.players["p1"].bustedProgressMs, 1500)
        Logic.updateBustedProgress(st, "p1", 1.0, 3.6, true, 500)
        assert_eq(st.players["p1"].bustedProgressMs, 0)

        -- LOS false resets timer!
        Logic.updateBustedProgress(st, "p1", 1.0, 2.0, true, 2000)
        Logic.updateBustedProgress(st, "p1", 1.0, 2.0, false, 500)
        assert_eq(st.players["p1"].bustedProgressMs, 0)

        -- Continuous 2500ms triggers Busted with bail = 3 * 100 = 300
        Logic.updateBustedProgress(st, "p1", 0.0, 2.0, true, 2000)
        local trigOk, bailAmt = Logic.updateBustedProgress(st, "p1", 4.9, 3.4, true, 500)
        assert_true(trigOk)
        assert_eq(bailAmt, 300)
    end)

    it("decays stars after 45s (1*), 75s (2*), 150s (3*+) without LOS and resets on sighting", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()

        -- 1* -> 45s
        Logic.setWantedLevel(st, "p1", 1, 1000)
        local d1, s1 = Logic.updateEscapeDecay(st, "p1", false, 45999)
        assert_false(d1)
        assert_eq(s1, 1)
        -- Sighting resets timer
        Logic.updateEscapeDecay(st, "p1", true, 45999)
        local dStill, sStill = Logic.updateEscapeDecay(st, "p1", false, 90000)
        assert_false(dStill)
        assert_eq(sStill, 1)
        -- 45000ms after sighting -> decays to 0
        local dDone, sDone = Logic.updateEscapeDecay(st, "p1", false, 91000)
        assert_true(dDone)
        assert_eq(sDone, 0)

        -- 2* -> 75s -> 1*
        Logic.setWantedLevel(st, "p2", 2, 1000)
        local d2a = Logic.updateEscapeDecay(st, "p2", false, 75000)
        assert_false(d2a)
        local d2b, s2b = Logic.updateEscapeDecay(st, "p2", false, 76000)
        assert_true(d2b)
        assert_eq(s2b, 1)

        -- 3* -> 150s -> 2*
        Logic.setWantedLevel(st, "p3", 3, 1000)
        local d3a = Logic.updateEscapeDecay(st, "p3", false, 150000)
        assert_false(d3a)
        local d3b, s3b = Logic.updateEscapeDecay(st, "p3", false, 151000)
        assert_true(d3b)
        assert_eq(s3b, 2)
    end)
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

        -- Escalate to 3* -> calls findPath for interception
        -- Move player >190m away so idle units despawn cleanly before fresh escalation test
        clearWantedLevel(p, "reset")
        setElementPosition(p, 2900, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)

        setWantedLevel(p, 3, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 4)
        assert_true(#env.findPathCalls > 0)

        -- Escalate to 6* with enable_army_rhino = false -> NO Rhino (432)
        clearWantedLevel(p, "reset")
        setElementPosition(p, 2900, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 6, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 12)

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
        setElementPosition(p, 2900, -1688, 13.5)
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

    it("triggers Busted after 2500ms of close slow LOS and resets on acceleration or distance", function()
        local env = installMocks()
        loadServerMain()

        local p = mock.createPlayer("Suspect", "SERS", { pos = { 2495, -1688, 13.5 } })
        local bystander = mock.createPlayer("Spoofer", "SERSP", { pos = { 2500, -1688, 13.5 } })
        setWantedLevel(p, 2, "test")
        mock.advanceTime(500)

        -- Grab one spawned police ped, move close to suspect, set syncer
        local cop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                cop = ped
                break
            end
        end
        assert_not_nil(cop)
        removePedFromVehicle(cop)
        setElementPosition(cop, 2497.0, -1688.0, 13.5) -- 2.0m away (< 3.5m)
        mock.setElementSyncer(cop, p)

        -- Spoofed report from non-syncer MUST be rejected
        mock.triggerServerEvent(bystander, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
        mock.advanceTime(2500)
        assert_eq(#env.bustedCalls, 0)
        assert_eq(getWantedLevel(p), 2)

        -- Real syncer reports LOS for 2000ms (4 ticks), then player accelerates >= 5 km/h -> resets!
        for _ = 1, 4 do
            mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
            mock.advanceTime(500)
        end
        assert_eq(#env.bustedCalls, 0)
        setElementVelocity(p, 0.05, 0, 0) -- 0.05 * 180 = 9.0 km/h (>= 5 km/h)
        mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
        mock.advanceTime(500)
        assert_eq(#env.bustedCalls, 0)

        -- Now player stops (< 5 km/h) and stays within 3.5m with LOS for 2500ms -> BUSTED!
        setElementVelocity(p, 0, 0, 0)
        for _ = 1, 5 do
            mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
            mock.advanceTime(500)
        end
        assert_eq(#env.bustedCalls, 1)
        assert_eq(env.bustedCalls[1].player, p)
        assert_eq(env.bustedCalls[1].bailAmount, 200)
        assert_eq(getWantedLevel(p), 0)
        assert_eq(getPlayerWantedLevel(p), 0)
    end)

    it("decays stars via server tick (45s/75s/150s) and resets decay timer on Syncer LOS sighting", function()
        installMocks()
        loadServerMain()

        local p = mock.createPlayer("Escaper", "SERE", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Grab a cop within valid LOS distance (<= 120m) to send LOS at 40s (before 45s decay)
        local cop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                cop = ped
                break
            end
        end
        setElementPosition(cop, 2520, -1688, 13.5)
        mock.setElementSyncer(cop, p)

        mock.advanceTime(40000)
        assert_eq(getWantedLevel(p), 1)
        mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)

        -- Another 40s passes without LOS -> still 1* because sighting reset clock!
        mock.advanceTime(40000)
        assert_eq(getWantedLevel(p), 1)

        -- Remaining 6s without LOS -> decays to 0* (units go idle while within 190m, then despawn >190m!)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(p), 0)
        setElementPosition(p, 2900, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)

        -- 2* decays to 1* after 75s without LOS; 3* decays to 2* after 150s without LOS
        setWantedLevel(p, 2, "test")
        mock.advanceTime(74000)
        assert_eq(getWantedLevel(p), 2)
        mock.advanceTime(1500)
        assert_eq(getWantedLevel(p), 1)

        setWantedLevel(p, 3, "test")
        mock.advanceTime(149000)
        assert_eq(getWantedLevel(p), 3)
        mock.advanceTime(1500)
        assert_eq(getWantedLevel(p), 2)
    end)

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

        -- Wasted clears wanted level; when player respawns at hospital (>190m away), units despawn cleanly
        triggerEvent("gtasa:onPlayerWastedHandled", resourceRoot, p)
        assert_eq(getWantedLevel(p), 0)
        setElementPosition(p, 1178, -1323, 14.1) -- All Saints Hospital (>190m away)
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

    it("[B2] distributes targets round-robin, syncs multi-target, tracks accomplice LOS/Busted/decay", function()
        local env = installMocks()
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

        -- Grab one cop, position next to car (< 3.5m), report LOS for BOTH pA and pB (same tick!)
        local cop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                cop = ped
                break
            end
        end
        assert_not_nil(cop)
        removePedFromVehicle(cop)
        setElementPosition(cop, 2497.0, -1688.0, 13.5)
        mock.setElementSyncer(cop, pA)

        -- Advance 100s, periodically sighting B (with A also sighted at same tick) -> B does NOT decay at 150s!
        mock.advanceTime(100000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pA, true)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pB, true)
        mock.advanceTime(60000) -- 160s total since start, but only 60s since last LOS for B
        assert_eq(getWantedLevel(pB), 3)

        -- Keep car stopped (< 5 km/h) with cop < 3.5m reporting LOS for B for 2500ms -> B gets Busted!
        setElementVelocity(car, 0, 0, 0)
        for _ = 1, 5 do
            mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pB, true)
            mock.advanceTime(500)
        end
        local bBusted = false
        for i = 1, #env.bustedCalls do
            if env.bustedCalls[i].player == pB then
                bBusted = true
                assert_eq(env.bustedCalls[i].bailAmount, 300)
                break
            end
        end
        assert_true(bBusted)
        assert_eq(getWantedLevel(pB), 0)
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
        mock.advanceTime(40000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pFar, true)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(pFar), 0) -- decayed because spoofed LOS was rejected!

        -- 2) Distance > 120m -> treated as false / rejected!
        setWantedLevel(pA, 1, "test")
        setElementPosition(copA, 2650, -1688, 13.5) -- 155m away (> 120m)
        mock.advanceTime(40000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(pA), 0) -- decayed because >120m LOS was rejected!

        -- 3) Different interior -> treated as false / rejected!
        setWantedLevel(pA, 1, "test")
        setElementPosition(copA, 2497, -1688, 13.5) -- 2m away
        setElementInterior(pA, 1)
        mock.advanceTime(40000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
        mock.advanceTime(6000)
        assert_eq(getWantedLevel(pA), 0) -- decayed because interior mismatch was rejected!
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

        -- Eject cop driver and player steals police cruiser (seat 0)
        local copDriver = getVehicleOccupant(stolenVeh, 0)
        assert_not_nil(copDriver)
        removePedFromVehicle(copDriver)
        warpPedIntoVehicle(p, stolenVeh, 0)
        triggerEvent("onPlayerVehicleEnter", p, stolenVeh, 0, copDriver)

        -- Immediately unlinked: not police vehicle, vehicle slot released
        assert_false(isPoliceVehicle(stolenVeh))
        assert_eq(env.countVehSlots(), 1)
        assert_true(isPolicePed(copDriver))

        -- Player drives stolen cruiser > 190m away -> foot cops despawn cleanly!
        clearWantedLevel(p, "escape")
        setElementPosition(stolenVeh, 2900, -1688, 13.5)
        setElementPosition(p, 2900, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countPedSlots(), 0)
        -- Stolen vehicle is still occupied by player -> NOT destroyed
        assert_true(isElement(stolenVeh))

        -- Player exits stolen vehicle and walks > 190m away -> empty stolen vehicle despawns (no leak!)
        removePedFromVehicle(p)
        setElementPosition(p, 3200, -1688, 13.5)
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

    it("[B6] idles units within 190m after Pay 'n' Spray and despawns >190m or on last player quit", function()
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

        -- Move player > 190m away from all cruisers -> all units despawn and release slots!
        setElementPosition(car, 3000, -1688, 13.5)
        setElementPosition(p, 3000, -1688, 13.5)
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
        setElementPosition(p, 2900, -1688, 13.5)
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
        _G.localPlayer = nil
    end)

    it("controls Syncer-owned police peds, dismounts near foot target, aims/fires at 2*+, and reports LOS", function()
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

        GtasaPoliceData = nil
        dofile(DATA_PATH)
        dofile(CLIENT_PATH)

        local suspect = mock.createPlayer("Target", "SERT", { pos = { 100, 110, 13.5 } })
        local copDriver = createPed(280, 100, 100, 13.5)
        local copNonSync = createPed(280, 100, 102, 13.5)
        local patrolVeh = createVehicle(596, 100, 100, 13.5)
        warpPedIntoVehicle(copDriver, patrolVeh, 0)

        syncerMap[copDriver] = true
        syncerMap[copNonSync] = false

        -- Cop in vehicle < 22m from foot target should trigger enter_exit to dismount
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

        mock.advanceTime(120)
        assert_true(controls[copDriver] and controls[copDriver]["enter_exit"] == true)
        assert_nil(controls[copNonSync])

        -- Now cop is on foot at 10m with 2* -> aims and fires!
        removePedFromVehicle(copDriver)
        setElementPosition(copDriver, 100, 100, 13.5)
        mock.advanceTime(600)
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
    end)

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
end)
