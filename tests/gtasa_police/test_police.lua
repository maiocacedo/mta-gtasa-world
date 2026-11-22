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
-- luacheck: globals getElementHealth setElementHealth isVehicleBlown getElementData setElementData
-- luacheck: globals giveWeapon getPedWeapon getPedWeaponSlot setPedWeaponSlot getPedTotalAmmo
-- luacheck: globals setPedDoingGangDriveby isPedDoingGangDriveby setVehicleTurretPosition getVehicleTurretPosition
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerEvent triggerClientEvent triggerServerEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals isElementSyncer setPedControlState setPedAnalogControlState setPedAimTarget
-- luacheck: globals isLineOfSightClear processLineOfSight
-- luacheck: globals GtasaPoliceData GtasaPoliceLogic GtasaPoolLogic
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
    local nodesById, orderedNodes = buildRingGraph(centerX, centerY, opts.nodeCount or 24, opts.ringRadius or 200)

    if type(opts.extraRings) == "table" then
        local idBase = 2000
        for rIdx = 1, #opts.extraRings do
            local ring = opts.extraRings[rIdx]
            local count = ring.count or 16
            local rad = ring.radius or 200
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

    mock.registerExport("gtasa_nav", "getNextNode", function(_nodeType, curId, prevId, _preferredHeading)
        local cur = nodesById[curId]
        if not cur or type(cur.neighbors) ~= "table" then
            return nil
        end
        for i = 1, #cur.neighbors do
            local nid = cur.neighbors[i]
            if nid ~= prevId and nid ~= 999 and nodesById[nid] then
                return nodesById[nid]
            end
        end
        for i = 1, #cur.neighbors do
            local nid = cur.neighbors[i]
            if nodesById[nid] then
                return nodesById[nid]
            end
        end
        return nil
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

    return {
        cfg = cfg,
        poolMgr = poolMgr,
        reserveCalls = reserveCalls,
        releaseCalls = releaseCalls,
        evictEvents = evictEvents,
        findPathCalls = findPathCalls,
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
        assert_eq(p3.maxVehicles, 8)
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
        assert_eq(p6WithRhino.weapons, { 29, 31 })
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

    it("computes predictive pursuit lead point (16..55m) and rear-quarter PIT target (<=12m)", function()
        local Data = loadDataModule()

        -- Lead point at 30m: target at (100, 130) moving North (vty = 0.2 -> 36 km/h)
        local leadX, leadY = Data.computePursuitTargetPoint(100, 100, 0, 0, 0.25, 100, 130, 0, 0, 0.2)
        assert_near(leadX, 100, 1e-4)
        assert_true(leadY > 131.0, "predictive lead point must project ahead of moving target")

        -- Rear-quarter PIT at <= 12m: cruiser at (101.5, 100) chasing target at (100, 108) both facing North (rz=0)
        local pitX, pitY = Data.computePursuitTargetPoint(101.5, 100, 0, 0, 0.3, 100, 108, 0, 0, 0.25)
        -- Cruiser is on target's right side (+X), so PIT aims at rear (-1.6Y) and right (+0.65X)
        assert_near(pitX, 100.65, 1e-4)
        assert_near(pitY, 106.4, 1e-4)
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

    it("scales search radius (160..450m), evade time (0.5x vehicle swap), and enforces Search Zone escape", function()
        local Data, Logic = loadLogicModule()

        -- Verify updated radii and constants
        assert_eq(Data.SPAWN_MIN_RADIUS, 160)
        assert_eq(Data.SPAWN_MAX_RADIUS, 270)
        assert_eq(Data.DESPAWN_RADIUS, 320)
        assert_eq(Data.CLUSTER_RADIUS, 300)
        assert_eq(Data.REINFORCEMENT_COOLDOWN_MS, 8000)
        assert_eq(Data.SPAWN_LOS_PAUSE_MS, 4000)
        assert_eq(Data.PATROL_MAX_PER_REGION, 5)
        assert_eq(Data.PATROL_SPAWN_MIN_RADIUS, 120)
        assert_eq(Data.PATROL_SPAWN_MAX_RADIUS, 240)
        assert_eq(Data.PATROL_DESPAWN_RADIUS, 500)
        assert_near(Data.CLEAR_DESPAWN_DIST, 120.0, 1e-6)
        assert_near(Data.EVADE_NEAR_COP_DIST, 120.0, 1e-6)

        -- Search radius scales strictly 1..6
        assert_eq(Data.getSearchRadius(1), 160)
        assert_eq(Data.getSearchRadius(2), 210)
        assert_eq(Data.getSearchRadius(3), 260)
        assert_eq(Data.getSearchRadius(4), 320)
        assert_eq(Data.getSearchRadius(5), 380)
        assert_eq(Data.getSearchRadius(6), 450)

        -- Evade times and 0.5x bonus on vehicle swap
        assert_eq(Data.getEvadeTimeMs(1, false), 18000)
        assert_eq(Data.getEvadeTimeMs(1, true), 9000)
        assert_eq(Data.getEvadeTimeMs(2, false), 25000)
        assert_eq(Data.getEvadeTimeMs(2, true), 12500)
        assert_eq(Data.getEvadeTimeMs(3, false), 35000)
        assert_eq(Data.getEvadeTimeMs(3, true), 17500)
        assert_eq(Data.getEvadeTimeMs(6, false), 65000)
        assert_eq(Data.getEvadeTimeMs(6, true), 32500)

        local st = Logic.createState()
        Logic.setWantedLevel(st, "p1", 3, 1000)
        Logic.updateLastKnownPosition(st, "p1", 1000, 1000, 13.5, 1000, "car_A")

        -- 1) Staying inside Search Zone (< 260m from LKP) NEVER evades, even after 120s!
        local decIn, sIn, stIn = Logic.updateEscapeDecay(st, "p1", false, 121000, 1100, 1000, 200, "car_A")
        assert_false(decIn)
        assert_eq(sIn, 3)
        assert_eq(stIn.phase, "search")
        assert_eq(stIn.remainingDist, 160)

        -- 2) Outside Search Zone (> 260m) BUT with cop < 120m away STILL does NOT advance evade!
        local decNear, sNear, stNear = Logic.updateEscapeDecay(st, "p1", false, 160000, 1300, 1000, 90, "car_A")
        assert_false(decNear)
        assert_eq(sNear, 3)
        assert_eq(stNear.phase, "search")
        assert_eq(stNear.remainingDist, 90, "outside LKP radius, show nearest cop distance")

        -- 3) Outside Search Zone AND no cop < 120m: same vehicle takes full 35000ms, then clears ALL 3 stars at once!
        local decMid, sMid, stMid = Logic.updateEscapeDecay(st, "p1", false, 180000, 1300, 1000, 200, "car_A")
        assert_false(decMid)
        assert_eq(sMid, 3)
        assert_eq(stMid.phase, "evading")
        assert_false(stMid.vehicleSwapped)
        assert_eq(stMid.remainingSec, 15)

        local decDone, sDone, stDone = Logic.updateEscapeDecay(st, "p1", false, 195000, 1300, 1000, 200, "car_A")
        assert_true(decDone)
        assert_eq(sDone, 0)
        assert_eq(stDone.phase, "escaped")
        assert_nil(st.players["p1"])

        -- 4) Vehicle swap outside Search Zone halves evade time (3* -> 17500ms instead of 35000ms)
        Logic.setWantedLevel(st, "p2", 3, 1000)
        Logic.updateLastKnownPosition(st, "p2", 1000, 1000, 13.5, 1000, "car_A")
        -- Leave Search Zone in car_B at t=11000 (dt=10000ms) -> swapped = true, remaining = 8s
        local decSw1, sSw1, stSw1 = Logic.updateEscapeDecay(st, "p2", false, 11000, 1300, 1000, 200, "car_B")
        assert_false(decSw1)
        assert_eq(sSw1, 3)
        assert_eq(stSw1.phase, "evading")
        assert_true(stSw1.vehicleSwapped)
        assert_eq(stSw1.remainingSec, 8)
        -- 7500ms more -> 17500ms total -> fully escaped!
        local decSw2, sSw2, stSw2 = Logic.updateEscapeDecay(st, "p2", false, 18500, 1300, 1000, 200, "car_B")
        assert_true(decSw2)
        assert_eq(sSw2, 0)
        assert_eq(stSw2.phase, "escaped")

        -- 5) Entering a car out of sight after being seen on foot also grants vehicleSwapped = true
        Logic.setWantedLevel(st, "p3", 1, 1000)
        Logic.updateLastKnownPosition(st, "p3", 1000, 1000, 13.5, 1000, nil)
        local decFoot, sFoot, stFoot = Logic.updateEscapeDecay(st, "p3", false, 10000, 1200, 1000, 200, "car_C")
        assert_true(decFoot) -- 9000ms == 0.5 * 18000ms!
        assert_eq(sFoot, 0)
        assert_true(stFoot.vehicleSwapped)

        -- 6) Regaining LOS updates LKP, resets vehicleSwapped and evadeElapsedMs, and returns phase="chase"
        Logic.setWantedLevel(st, "p4", 2, 1000)
        Logic.updateLastKnownPosition(st, "p4", 1000, 1000, 13.5, 1000, "car_A")
        Logic.updateEscapeDecay(st, "p4", false, 11000, 1250, 1000, 200, "car_B")
        local decLos, sLos, stLos = Logic.updateEscapeDecay(st, "p4", true, 12000, 1250, 1000, 30, "car_B")
        assert_false(decLos)
        assert_eq(sLos, 2)
        assert_eq(stLos.phase, "chase")
        assert_false(stLos.vehicleSwapped)
        assert_near(st.players["p4"].lastKnownX, 1250, 1e-4)

        -- 7) shouldPauseReinforcements pauses after >= 4000ms without LOS
        assert_false(Logic.shouldPauseReinforcements(st, "p4", 15999))
        assert_true(Logic.shouldPauseReinforcements(st, "p4", 16000))
    end)

    it("pauses elapsed evade time while a wanted player is inside an interior", function()
        local _, Logic = loadLogicModule()
        local st = Logic.createState()
        Logic.setWantedLevel(st, "p1", 1, 1000)
        Logic.updateLastKnownPosition(st, "p1", 1000, 1000, 13.5, 1000, "car_A")

        local decayed = Logic.updateEscapeDecay(st, "p1", false, 3000, 1300, 1000, 200, "car_A")
        assert_false(decayed)
        assert_eq(st.players["p1"].evadeElapsedMs, 2000)

        Logic.pauseEscapeDecay(st, "p1", 4000)
        Logic.pauseEscapeDecay(st, "p1", 24000)
        local decayedAfterExit, stars, status = Logic.updateEscapeDecay(
            st,
            "p1",
            false,
            25000,
            1300,
            1000,
            200,
            "car_A"
        )
        assert_false(decayedAfterExit, "time in an interior must not count toward escape")
        assert_eq(stars, 1)
        assert_eq(status.phase, "evading")
        assert_eq(status.remainingSec, 15, "only the 1s outside interval should be added")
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
        -- Move player >320m away from all nodes so idle units despawn cleanly before fresh escalation test
        clearWantedLevel(p, "reset")
        setElementPosition(p, 3200, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        setElementPosition(p, 2495, -1688, 13.5)

        setWantedLevel(p, 3, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 8)
        assert_true(#env.findPathCalls > 0)
        assert_true(env.findPathCalls[1].allowWrongWay == true)

        -- Verify primary active weapon at 3* is MP5 (29, slot 4)
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                assert_eq(getPedWeaponSlot(ped), 4)
                assert_eq(getPedWeapon(ped, 4), 29)
            end
        end

        -- Escalate to 6* with enable_army_rhino = false -> NO Rhino (432)
        clearWantedLevel(p, "reset")
        setElementPosition(p, 3200, -1688, 13.5)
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
        setElementPosition(p, 3200, -1688, 13.5)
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

    it("enforces Search Zone escape, LKP reset on LOS, vehicle swap halving, and evadeStatus HUD events", function()
        installMocks()
        loadServerMain()

        local p = mock.createPlayer("Escaper", "SERE", { pos = { 2495, -1688, 13.5 } })
        local carA = createVehicle(411, 2495, -1688, 13.5)
        local carB = createVehicle(415, 2950, -1688, 13.5)
        warpPedIntoVehicle(p, carA, 0)

        setWantedLevel(p, 1, "test")
        mock.clearClientEvents()
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Grab a cop within valid LOS distance (<= 120m)
        local cop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                cop = ped
                break
            end
        end
        setElementPosition(cop, 2520, -1688, 13.5)
        mock.setElementSyncer(cop, p)

        -- Staying inside Search Zone (< 160m from LKP 2495,-1688) does NOT evade even after 30s!
        mock.advanceTime(30000)
        assert_eq(getWantedLevel(p), 1)

        local sawSearchHud = false
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:police:evadeStatus" and ev.target == p and ev.args[1].phase == "search" then
                sawSearchHud = true
                break
            end
        end
        assert_true(sawSearchHud, "player inside Search Zone without LOS must receive phase='search' HUD update")

        -- Report LOS -> updates LKP & sends phase='chase'
        mock.clearClientEvents()
        mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, cop, p, true)
        mock.advanceTime(500)
        assert_eq(getWantedLevel(p), 1)
        local sawChaseHud = false
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:police:evadeStatus" and ev.target == p and ev.args[1].phase == "chase" then
                sawChaseHud = true
                break
            end
        end
        assert_true(sawChaseHud, "fresh LOS sighting must emit phase='chase' HUD update")

        -- Move outside Search Zone (> 160m from LKP & > 120m from all cops), keeping carA -> evades in 18s!
        setElementPosition(carA, 3200, -1688, 13.5)
        setElementPosition(p, 3200, -1688, 13.5)
        mock.clearClientEvents()
        mock.advanceTime(10000) -- 10s elapsed (after 2s LOS expire -> ~8s evading)
        assert_eq(getWantedLevel(p), 1)
        local sawEvadingHud = false
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:police:evadeStatus" and ev.target == p and ev.args[1].phase == "evading" then
                sawEvadingHud = true
                break
            end
        end
        assert_true(sawEvadingHud, "outside Search Zone without LOS must emit phase='evading'")

        mock.advanceTime(12000) -- past 18s -> all stars cleared & HUD cleared!
        assert_eq(getWantedLevel(p), 0)
        assert_eq(getActivePoliceCount(), 0) -- > 120m clear despawn!

        -- 2* with vehicle swap (carA -> carB) outside Search Zone evades in 12.5s (0.5x of 25s)!
        setElementPosition(carA, 2495, -1688, 13.5)
        setElementPosition(p, 2495, -1688, 13.5)
        setWantedLevel(p, 2, "test")
        mock.advanceTime(500)
        -- Swap to carB far outside 210m Search Zone (> 450m away)
        warpPedIntoVehicle(p, carB, 0)
        setElementPosition(carB, 3200, -1688, 13.5)
        setElementPosition(p, 3200, -1688, 13.5)
        mock.advanceTime(11000)
        assert_eq(getWantedLevel(p), 2)
        mock.advanceTime(2500) -- 13.5s total (>= 12.5s swapped evade time, < 25s normal time)
        assert_eq(getWantedLevel(p), 0)
    end)

    it("preserves wanted levels and exterior LKPs while players are inside interiors", function()
        installMocks()
        loadServerMain()

        local p1 = mock.createPlayer("InteriorWanted", "SERINT1", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p1, 1, "interior_entry")
        mock.advanceTime(500)

        -- Hiding in an interior must pause, not consume, the exterior escape timer.
        setElementInterior(p1, 1)
        setElementPosition(p1, 285.8, -41.5, 1001.5)
        local indoorCop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) then
                indoorCop = ped
                break
            end
        end
        assert_not_nil(indoorCop)
        setElementInterior(indoorCop, 1)
        setElementPosition(indoorCop, 286.8, -41.5, 1001.5)
        mock.setElementSyncer(indoorCop, p1)
        mock.triggerServerEvent(p1, "gtasa:police:reportLOS", resourceRoot, indoorCop, p1, true)
        mock.advanceTime(20000)
        assert_eq(getWantedLevel(p1), 1, "interior coordinates must not clear exterior wanted stars")

        -- Returning at the original LKP must still be inside the search zone.
        setElementInterior(p1, 0)
        setElementPosition(p1, 2495, -1688, 13.5)
        mock.clearClientEvents()
        mock.advanceTime(500)
        local p1Evaded = false
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:police:evadeStatus" and ev.target == p1
                and ev.args[1].phase == "evading" then
                p1Evaded = true
            end
        end
        assert_false(p1Evaded, "the interior visit must not replace the exterior LKP")

        -- Wanted status first acquired indoors has no valid street LKP until exit.
        local p2 = mock.createPlayer("RobberyInterior", "SERINT2", { pos = { 285.8, -41.5, 1001.5 } })
        setElementInterior(p2, 1)
        setWantedLevel(p2, 6, "interior_robbery")
        mock.advanceTime(20000)
        assert_eq(getWantedLevel(p2), 6, "interior robbery stars must not decay against an invalid LKP")

        setElementInterior(p2, 0)
        setElementPosition(p2, 2495, -1688, 13.5)
        mock.clearClientEvents()
        mock.advanceTime(500)
        local p2Phase = nil
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:police:evadeStatus" and ev.target == p2 then
                p2Phase = ev.args[1].phase
            end
        end
        assert_eq(p2Phase, "search", "the first exterior LKP must initialize on exit")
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

        -- Advance 100s, sighting both A and B via vehicle syncer -> neither decays at 150s!
        setElementPosition(cruiser, 2525.0, -1688.0, 13.5)
        setElementPosition(cop, 2525.0, -1688.0, 13.5)
        mock.advanceTime(100000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pA, true)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, cop, pB, true)
        mock.advanceTime(60000) -- 160s total since start, but only 60s since last LOS for A and B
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

    it("[B3] rebinds unit clusterId when coop wanted players separate >300m so neither starves", function()
        local env = installMocks({
            useRealPool = true,
            maxVehicles = 12,
            maxPeds = 24,
            centerX = 2495,
            centerY = -1688,
            extraRings = {
                { cx = 3100, cy = -1688, count = 16, radius = 200 },
            },
        })
        loadServerMain()

        local pA = mock.createPlayer("CoopA", "SERB3A", { pos = { 2495, -1688, 13.5 } })
        local pB = mock.createPlayer("CoopB", "SERB3B", { pos = { 2505, -1688, 13.5 } })
        setWantedLevel(pA, 1, "test")
        setWantedLevel(pB, 1, "test")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 2)

        -- Separate B > 300m away (605m) and move one existing unit to follow B
        setElementPosition(pB, 3100, -1688, 13.5)
        local movedVeh = nil
        local copA = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                if not movedVeh then
                    movedVeh = v
                    setElementPosition(v, 3120, -1688, 13.5)
                    local occs = getVehicleOccupants(v)
                    for _, occ in pairs(occs) do
                        setElementPosition(occ, 3120, -1688, 13.5)
                    end
                else
                    setElementPosition(v, 2515, -1688, 13.5)
                    copA = getVehicleOccupant(v, 0)
                    if copA then
                        setElementPosition(copA, 2515, -1688, 13.5)
                    end
                end
            end
        end
        assert_not_nil(movedVeh)
        assert_not_nil(copA)
        mock.setElementSyncer(copA, pA)

        -- Keep LOS fresh on pA while 8s reinforcement cooldown elapses for cluster_1
        mock.advanceTime(500)
        for _ = 1, 8 do
            mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
            mock.advanceTime(1000)
        end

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
                { cx = 3100, cy = -1688, count = 12, radius = 200 },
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
                if cx < 2750 then
                    copA = ped
                    break
                end
            end
        end
        assert_not_nil(copA)
        mock.setElementSyncer(copA, pA)

        -- 1) Target outside unit's eligibleTargets (pFar) -> spoofed LOS rejected, pFar evades outside Search Zone!
        setElementPosition(pFar, 3600, -1688, 13.5) -- > 160m from LKP (3100) and > 120m from cops
        mock.advanceTime(12000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pFar, true)
        mock.advanceTime(7000)
        assert_eq(getWantedLevel(pFar), 0)

        -- 2) Distance > 120m -> treated as false / rejected!
        setWantedLevel(pA, 1, "test")
        setElementPosition(pA, 2900, -1688, 13.5) -- > 160m from LKP (2495) and > 120m from cops
        setElementPosition(copA, 2700, -1688, 13.5) -- 200m away (> 120m)
        mock.advanceTime(12000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
        mock.advanceTime(7000)
        assert_eq(getWantedLevel(pA), 0)

        -- 3) Different interior -> treated as false / rejected!
        setElementPosition(pA, 2495, -1688, 13.5)
        setWantedLevel(pA, 1, "test")
        setElementPosition(copA, 2897, -1688, 13.5)
        setElementPosition(pA, 2900, -1688, 13.5) -- > 160m from LKP (2495)
        setElementInterior(pA, 1)
        mock.advanceTime(12000)
        mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
        mock.advanceTime(7000)
        assert_eq(getWantedLevel(pA), 1, "a rejected interior LOS report must not clear wanted stars indoors")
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

        -- Player drives stolen cruiser > 320m away -> foot cops despawn cleanly!
        clearWantedLevel(p, "escape")
        setElementPosition(stolenVeh, 3200, -1688, 13.5)
        setElementPosition(p, 3200, -1688, 13.5)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 0)
        assert_eq(env.countPedSlots(), 0)
        -- Stolen vehicle is still occupied by player -> NOT destroyed
        assert_true(isElement(stolenVeh))

        -- Player exits stolen vehicle and walks > 320m away -> empty stolen vehicle despawns (no leak!)
        removePedFromVehicle(p)
        setElementPosition(p, 3600, -1688, 13.5)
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
        clearWantedLevel(p, "reset_b5")
        mock.advanceTime(500)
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

        -- Move player > 320m away from all cruisers -> all units despawn and release slots!
        setElementPosition(car, 3200, -1688, 13.5)
        setElementPosition(p, 3200, -1688, 13.5)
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
        setElementPosition(p, 3200, -1688, 13.5)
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
                { cx = 285.8, cy = -41.5, count = 12, radius = 200 },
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

    it("enforces global server-side shooter cap across multiple coop syncers and resends on change", function()
        installMocks()
        loadServerMain()

        local target = mock.createPlayer("WantedCoop", "SERGS1", { pos = { 2495, -1688, 13.5 } })
        local syncerB = mock.createPlayer("CoopSyncer", "SERGS2", { pos = { 2510, -1688, 13.5 } })

        -- 2* spawns 3 cruisers x 2 cops = 6 police peds (global shooter cap = 3)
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
        assert_eq(initialFalse, 3, "remaining 3 cops at 2* must receive canShoot = false")

        -- Split the 3 cruisers (6 cops) across 2 different syncers (target and syncerB)
        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
            end
        end
        assert_eq(#polVehs, 3)

        local veh1, veh2, veh3 = polVehs[1], polVehs[2], polVehs[3]
        -- Put veh3 FAR (110m), veh2 MID (60m), veh1 CLOSE (15m -> will dismount on foot!)
        setElementPosition(veh1, 2510, -1688, 13.5)
        setElementVelocity(veh1, 0, 0, 0)
        setElementPosition(veh2, 2555, -1688, 13.5)
        setElementVelocity(veh2, 0, 0, 0)
        setElementPosition(veh3, 2605, -1688, 13.5)
        setElementVelocity(veh3, 0, 0, 0)

        local v1c0, v1c1 = getVehicleOccupant(veh1, 0), getVehicleOccupant(veh1, 1)
        local v2c0, v2c1 = getVehicleOccupant(veh2, 0), getVehicleOccupant(veh2, 1)
        local v3c0, v3c1 = getVehicleOccupant(veh3, 0), getVehicleOccupant(veh3, 1)

        -- Assign syncers: veh1 + veh2 driver synced by target; veh2 passenger + veh3 synced by syncerB
        mock.setElementSyncer(veh1, target)
        mock.setElementSyncer(v1c0, target)
        mock.setElementSyncer(v1c1, target)
        mock.setElementSyncer(veh2, target)
        mock.setElementSyncer(v2c0, target)
        mock.setElementSyncer(v2c1, syncerB)
        mock.setElementSyncer(veh3, syncerB)
        mock.setElementSyncer(v3c0, syncerB)
        mock.setElementSyncer(v3c1, syncerB)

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
        assert_eq(finalFalse, 3, "across 2 syncers, remaining 3 cops must have canShoot = false")
        -- Dismounted foot cops (veh1) must be prioritized as shooters, while farthest veh3 cops must not shoot
        assert_true(latestCanShoot[v1c0], "dismounted foot cop 0 near target must have canShoot = true")
        assert_true(latestCanShoot[v1c1], "dismounted foot cop 1 near target must have canShoot = true")
        assert_false(latestCanShoot[v3c0], "farthest cruiser driver must have canShoot = false")
        assert_false(latestCanShoot[v3c1], "farthest cruiser passenger must have canShoot = false")
        assert_true(sentToTarget or sentToSyncerB)

        -- Move veh3 closer than veh2 (30m vs 60m) -> server must detect canShoot change and resend sync state!
        setElementPosition(veh3, 2525, -1688, 13.5)
        mock.clearClientEvents()
        mock.advanceTime(500)

        local swapEvts = mock.getClientEvents()
        local sawSyncerBUpdate = false
        for i = 1, #swapEvts do
            if swapEvts[i].name == "gtasa:policeSyncState" then
                local pl = swapEvts[i].args[1]
                if swapEvts[i].target == syncerB then
                    sawSyncerBUpdate = true
                end
                if pl and pl.ped then
                    latestCanShoot[pl.ped] = pl.canShoot
                end
            end
        end
        assert_true(sawSyncerBUpdate, "server must resend gtasa:policeSyncState to syncerB when canShoot changes")

        local swapTrue = 0
        for _, cop in ipairs({ v1c0, v1c1, v2c0, v2c1, v3c0, v3c1 }) do
            if latestCanShoot[cop] == true then
                swapTrue = swapTrue + 1
            end
        end
        assert_eq(swapTrue, 3, "total shooters after priority swap must stay capped at 3")
        assert_true(latestCanShoot[v3c1] or latestCanShoot[v3c0], "closer veh3 cop must take the 3rd shooter slot")
        assert_false(latestCanShoot[v2c0] and latestCanShoot[v2c1], "farther veh2 must lose shooter slot")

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

    it("spawns organic 0* patrols (sirens off), promotes them on crime, and clears reinforcements >120m on evade",
        function()
            local sirensState = {}
            _G.setVehicleSirensOn = function(veh, flag)
                sirensState[veh] = (flag == true)
                return true
            end

            installMocks()
            loadServerMain()

            local p = mock.createPlayer("PatrolObs", "SERPAT", { pos = { 2495, -1688, 13.5 } })
            mock.clearClientEvents()
            mock.advanceTime(500)

            -- 0* region maintains five organic patrol cruisers (sirens OFF, waypoints set)
            assert_eq(getActivePoliceCount(), 5)
            local patrolVehs = {}
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) then
                    patrolVehs[#patrolVehs + 1] = v
                    assert_false(sirensState[v], "organic 0* patrol must spawn with sirens OFF")
                end
            end
            assert_eq(#patrolVehs, 5)

            local sawPatrolMode = false
            local sawPatrolWaypoints = false
            for _, ev in ipairs(mock.getClientEvents()) do
                if ev.name == "gtasa:policeSyncState" then
                    local pl = ev.args[1]
                    if pl and pl.mode == "patrol" then
                        sawPatrolMode = true
                        if type(pl.waypoints) == "table" and #pl.waypoints > 0 then
                            sawPatrolWaypoints = true
                        end
                    end
                end
            end
            assert_true(sawPatrolMode, "organic 0* police must sync with mode='patrol'")
            assert_true(sawPatrolWaypoints, "organic 0* patrol must receive street waypoints")

            -- Crime occurs (3*): 5 patrols join the chase and 3 reinforcements reach the 8-car cap.
            mock.clearClientEvents()
            setWantedLevel(p, 3, "test_patrol_promote")
            mock.advanceTime(500)

            assert_eq(getActivePoliceCount(), 8)
            for _, v in ipairs(patrolVehs) do
                assert_true(sirensState[v], "promoted patrol must activate sirens ON")
            end

            -- Identify reinforcement vehicles (non-patrol)
            local patrolSet = {}
            for i = 1, #patrolVehs do
                patrolSet[patrolVehs[i]] = true
            end
            local reinfVehs = {}
            for _, v in ipairs(getElementsByType("vehicle")) do
                if isPoliceVehicle(v) and not patrolSet[v] then
                    reinfVehs[#reinfVehs + 1] = v
                    assert_true(sirensState[v], "reinforcement must spawn with sirens ON")
                end
            end
            assert_eq(#reinfVehs, 3)

            -- Position reinforcements at 140m (> CLEAR_DESPAWN_DIST 120m, < DESPAWN_RADIUS 320m) and clear stars
            for i = 1, #reinfVehs do
                setElementPosition(reinfVehs[i], 2495 + 140, -1688 + (i * 5), 13.5)
            end
            clearWantedLevel(p, "escaped")
            mock.advanceTime(500)

            -- Reinforcements > 120m despawn cleanly; organic patrols return to patrol with sirens OFF!
            for _, rv in ipairs(reinfVehs) do
                assert_false(isElement(rv), "reinforcement > 120m must despawn cleanly on 0*")
            end
            for _, pv in ipairs(patrolVehs) do
                assert_true(isElement(pv), "organic patrol within 500m remains patrolling")
                assert_false(sirensState[pv], "organic patrol turns sirens OFF when cluster returns to 0*")
            end

            _G.setVehicleSirensOn = nil
        end
    )

    it("releases patrol units and regional quota when an unpromoted police cruiser is destroyed", function()
        local env = installMocks({ useRealPool = true, maxVehicles = 10, maxPeds = 20 })
        loadServerMain()

        mock.createPlayer("PatrolWreck", "SERWRK", { pos = { 2495, -1688, 13.5 } })
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 5)
        assert_eq(env.countVehSlots(), 5)
        assert_eq(env.countPedSlots(), 10)

        local patrolVehs = {}
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) then
                patrolVehs[#patrolVehs + 1] = veh
            end
        end
        assert_eq(#patrolVehs, 5)

        -- Both element destruction and explosion must clean up surviving on-foot peds.
        destroyElement(patrolVehs[1])
        local unitCount, pedCount, vehCount = getActivePoliceCount()
        assert_eq(unitCount, 4, "a destroyed patrol car must remove its patrol unit")
        assert_eq(pedCount, 8, "surviving patrol peds must not leak after vehicle destruction")
        assert_eq(vehCount, 4)
        assert_eq(env.countVehSlots(), 4)
        assert_eq(env.countPedSlots(), 8)

        triggerEvent("onVehicleExplode", patrolVehs[2])
        assert_eq(getActivePoliceCount(), 3, "an exploded patrol removes only its own unit")
        assert_eq(env.countVehSlots(), 3)
        assert_eq(env.countPedSlots(), 6)

        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 5, "the vacated regional slots must be available to new patrols")
        assert_eq(env.countVehSlots(), 5)
        assert_eq(env.countPedSlots(), 10)
    end)

    it("keeps an emptied patrol cruiser near players and despawns it after they leave", function()
        installMocks()
        loadServerMain()

        local player = mock.createPlayer("PatrolCarjack", "SERPCJ", { pos = { 2495, -1688, 13.5 } })
        mock.advanceTime(500)

        local cruiser = nil
        for _, veh in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(veh) then
                cruiser = veh
                break
            end
        end
        assert_not_nil(cruiser)

        local nearbyPlayer = mock.createPlayer("PatrolCarjackNearby", "SERPCN", {
            pos = { 2495, -1688, 13.5 },
        })
        setElementPosition(nearbyPlayer, getElementPosition(cruiser))

        local occupants = getVehicleOccupants(cruiser)
        local deadCount = 0
        for _, cop in pairs(occupants) do
            killPed(cop, player, 22, 9)
            deadCount = deadCount + 1
        end
        assert_eq(deadCount, 2)
        clearWantedLevel(player, "carjack_test")
        mock.advanceTime(500)
        assert_true(isElement(cruiser), "the empty patrol cruiser remains available while a player is nearby")

        setElementPosition(player, 3300, -1688, 13.5)
        mock.advanceTime(500)
        assert_true(isElement(cruiser), "one player leaving must not despawn the cruiser while another is nearby")

        setElementPosition(nearbyPlayer, 3300, -1688, 13.5)
        mock.advanceTime(500)
        assert_false(isElement(cruiser), "the empty patrol cruiser despawns after players leave the 500m radius")
    end)

    it("pauses reinforcements after >=4s without LOS, applies 8s cooldown, and sends LKP in sync payload", function()
        installMocks()
        loadServerMain()

        local p = mock.createPlayer("Stealth", "SERSTL", { pos = { 2495, -1688, 13.5 } })
        setWantedLevel(p, 3, "test_pause")
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 8)

        -- Destroy 2 police units while player has NO LOS for 5s (>= 4s SPAWN_LOS_PAUSE_MS)
        local polVehs = {}
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) then
                polVehs[#polVehs + 1] = v
            end
        end
        for i = 1, 2 do
            local occs = getVehicleOccupants(polVehs[i])
            for _, occ in pairs(occs) do
                killPed(occ)
            end
            destroyElement(polVehs[i])
        end
        assert_eq(getActivePoliceCount(), 6)

        -- Advance 9s without any LOS report: despite 8s cooldown passing, LOS pause (>= 4s) blocks new spawns!
        mock.clearClientEvents()
        mock.advanceTime(9000)
        assert_eq(getActivePoliceCount(), 6, "reinforcements must pause when all targets lack LOS >= 4s")

        -- Verify LKP coordinates are transmitted to chasing units while target has no LOS
        local sawLkpPayload = false
        for _, ev in ipairs(mock.getClientEvents()) do
            if ev.name == "gtasa:policeSyncState" then
                local pl = ev.args[1]
                if pl and type(pl.lkpX) == "number" and type(pl.lkpY) == "number" then
                    sawLkpPayload = true
                    break
                end
            end
        end
        assert_true(sawLkpPayload, "sync payload must include lkpX/lkpY when target is out of LOS")

        -- Now report fresh LOS -> pause lifts and reinforcements replenish back up to 8!
        local liveCop = nil
        for _, ped in ipairs(getElementsByType("ped")) do
            if isPolicePed(ped) and not isPedDead(ped) then
                liveCop = ped
                break
            end
        end
        assert_not_nil(liveCop)
        setElementPosition(liveCop, 2520, -1688, 13.5)
        mock.setElementSyncer(liveCop, p)
        mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, liveCop, p, true)
        mock.advanceTime(500)
        assert_eq(getActivePoliceCount(), 8, "fresh LOS lifts pause and allows reinforcements to resume")

        -- Immediately destroy 1 unit again (< 8000ms cooldown) with fresh LOS -> cooldown blocks instant replacement!
        local extraVeh = nil
        for _, v in ipairs(getElementsByType("vehicle")) do
            if isPoliceVehicle(v) and getPedOccupiedVehicle(liveCop) ~= v then
                extraVeh = v
                break
            end
        end
        assert_not_nil(extraVeh)
        for _, occ in pairs(getVehicleOccupants(extraVeh)) do
            killPed(occ)
        end
        destroyElement(extraVeh)
        assert_eq(getActivePoliceCount(), 7)

        mock.advanceTime(1000)
        mock.triggerServerEvent(p, "gtasa:police:reportLOS", resourceRoot, liveCop, p, true)
        mock.advanceTime(1000)
        assert_eq(getActivePoliceCount(), 7, "8s reinforcement cooldown must block instant replacement")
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

            mock.advanceTime(120)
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

            mock.advanceTime(720) -- 960ms total (>= 800ms, within 480ms ON burst window)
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

            mock.advanceTime(960) -- past 800ms first-shot delay
            assert_true(isPedDoingGangDriveby(copPass))
            assert_true(isPedDoingGangDriveby(copDriver))
            assert_true(controls[copPass]["vehicle_fire"] == true)
            assert_true(controls[copDriver]["vehicle_fire"] == true)

            -- 2) Obstacle raycasts: ignores target's vehicle (ramming!), detects wall on center ray and contours left
            local rayHitElem = suspectCar
            mock.setProcessLineOfSightHandler(function(sx, _sy, _sz, ex)
                -- Only hit on the center ray (straight North: ex == sx), leaving side feelers clear to contour
                if math.abs(ex - sx) > 0.5 then
                    return false
                end
                return true, 100, 106, 13.8, rayHitElem, 0, -1, 0
            end)
            mock.advanceTime(120)
            -- Target vehicle is ignored by obstacle ray -> steer stays 0 (straight ramming!)
            assert_near(analogControls[copDriver]["vehicle_left"] or 0, 0, 1e-4)

            -- Now obstacle is a building/wall (hitElem == nil, normalZ = 0 < 0.75) -> contours!
            rayHitElem = nil
            mock.advanceTime(120)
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

            mock.advanceTime(120)
            local firedCount = (controls[tankCop1] and controls[tankCop1]["vehicle_fire"] and 1 or 0)
                + (controls[tankCop2] and controls[tankCop2]["vehicle_fire"] and 1 or 0)
            assert_eq(firedCount, 1, "at most 1 Rhino may fire at the same target on a single tick")

            -- Next tick (within 5200ms cooldown): rising-edge pulse drops back to false
            local firstShooter = (controls[tankCop1] and controls[tankCop1]["vehicle_fire"]) and tankCop1 or tankCop2
            mock.advanceTime(120)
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

        mock.advanceTime(120)
        mock.setProcessLineOfSightHandler(nil)

        assert_eq(#rayCalls, 3, "3-ray obstacle detection must issue 3 processLineOfSight calls")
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
            mock.advanceTime(600)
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

    it("drives patrol smoothly at <=42 km/h without firing, renders evade HUD on demand, and staggers 1* melee",
        function()
            local controls = {}
            local analogControls = {}
            local syncerMap = {}
            local rotCalls = 0
            local drawRectCalls = 0
            local drawnTexts = {}

            local origSetElemRot = _G.setElementRotation
            _G.setElementRotation = function(elem, rx, ry, rz)
                if getElementType(elem) == "ped" then
                    rotCalls = rotCalls + 1
                end
                return origSetElemRot(elem, rx, ry, rz)
            end
            _G.guiGetScreenSize = function()
                return 1280, 720
            end
            _G.tocolor = function(r, g, b, a)
                return ((a or 255) * 16777216) + ((r or 0) * 65536) + ((g or 0) * 256) + (b or 0)
            end
            _G.dxDrawRectangle = function()
                drawRectCalls = drawRectCalls + 1
                return true
            end
            _G.dxDrawText = function(txt)
                drawnTexts[#drawnTexts + 1] = txt
                return true
            end

            _G.localPlayer = mock.createPlayer("LocalHud", "SERHUD", { pos = { 100, 100, 13.5 } })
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
            _G.isLineOfSightClear = function()
                return true
            end

            addEvent("gtasa:police:reportLOS", true)
            addEvent("gtasa:police:reportPublicShot", true)
            addEvent("gtasa:police:reportVehicleDamage", true)
            addEvent("gtasa:police:reportPedAssault", true)
            addEvent("gtasa:police:requestPatrolWaypoints", true)

            GtasaPoliceData = nil
            dofile(DATA_PATH)
            dofile(CLIENT_PATH)

            -- 1) On-demand HUD: at 0*, onClientRender draws NOTHING
            triggerEvent("onClientRender", root)
            assert_eq(drawRectCalls, 0, "evade HUD must NOT render when 0*")

            -- Receive phase="search" -> binds onClientRender and draws search message
            triggerEvent("gtasa:police:evadeStatus", resourceRoot, {
                stars = 2,
                phase = "search",
                remainingDist = 95,
                remainingSec = 25,
                searchRadius = 210,
                vehicleSwapped = false,
            })
            triggerEvent("onClientRender", root)
            assert_true(drawRectCalls > 0)
            assert_eq(drawnTexts[#drawnTexts], "SAIA DA AREA DE BUSCA (95m)")

            -- Receive phase="evading" with vehicleSwapped -> draws countdown + [CARRO NOVO]
            triggerEvent("gtasa:police:evadeStatus", resourceRoot, {
                stars = 2,
                phase = "evading",
                remainingDist = 0,
                remainingSec = 11,
                searchRadius = 210,
                vehicleSwapped = true,
            })
            triggerEvent("onClientRender", root)
            assert_eq(drawnTexts[#drawnTexts], "DESPISTANDO... (11s) [CARRO NOVO]")

            -- Clear status (0*) -> unbinds onClientRender cleanly
            drawRectCalls = 0
            triggerEvent("gtasa:police:evadeStatus", resourceRoot, { stars = 0, phase = "clear" })
            triggerEvent("onClientRender", root)
            assert_eq(drawRectCalls, 0, "evade HUD must unbind onClientRender at 0*")

            -- Re-enable HUD and trigger onClientPlayerWasted -> also unbinds onClientRender!
            triggerEvent("gtasa:police:evadeStatus", resourceRoot, {
                stars = 1,
                phase = "chase",
                remainingDist = 0,
                remainingSec = 18,
                searchRadius = 160,
                vehicleSwapped = false,
            })
            triggerEvent("onClientRender", root)
            assert_true(drawRectCalls > 0)
            drawRectCalls = 0
            triggerEvent("onClientPlayerWasted", localPlayer)
            triggerEvent("onClientRender", root)
            assert_eq(drawRectCalls, 0, "evade HUD must unbind onClientRender on wasted")

            -- 2) Mode "patrol": drives at <= 42 km/h following waypoints without firing or reporting LOS
            local patrolVeh = createVehicle(596, 100, 100, 13.5, 0, 0, 0)
            local patrolCop = createPed(280, 100, 100, 13.5)
            warpPedIntoVehicle(patrolCop, patrolVeh, 0)
            syncerMap[patrolVeh] = true
            mock.clearServerEvents()

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = patrolCop,
                vehicle = patrolVeh,
                target = nil,
                targets = {},
                stars = 0,
                mode = "patrol",
                canShoot = false,
                waypoints = {
                    { id = 1, x = 100, y = 180, z = 13.5 },
                },
            })
            mock.advanceTime(120)
            assert_true((analogControls[patrolCop]["accelerate"] or 0) > 0.2)
            assert_false(controls[patrolCop]["vehicle_fire"] == true)
            -- Speed over 42 km/h brakes gently
            setElementVelocity(patrolVeh, 0, 0.3, 0) -- 54 km/h > 42 km/h
            mock.advanceTime(120)
            assert_near(analogControls[patrolCop]["accelerate"] or 0, 0, 1e-4)

            -- 3) 1* Melee: 650ms human cadence + 700ms stagger on onClientPedDamage with zero setElementRotation snap
            local suspect = mock.createPlayer("MeleeTarget", "SERMT", { pos = { 100, 101.8, 13.5 } })
            local meleeCop = createPed(280, 100, 100, 13.5)
            giveWeapon(meleeCop, 3, 1, true)
            syncerMap[meleeCop] = true

            triggerEvent("gtasa:policeSyncState", resourceRoot, {
                ped = meleeCop,
                vehicle = nil,
                target = suspect,
                targets = { suspect },
                stars = 1,
                mode = "chase",
                canShoot = false,
                waypoints = {},
            })

            rotCalls = 0
            -- 1st tick: swings (fire = true) and sets 650ms cooldown
            mock.advanceTime(120)
            assert_true(controls[meleeCop]["fire"] == true, "melee cop swings on first opportunity")
            assert_eq(rotCalls, 0, "melee must use setPedCameraRotation instead of setElementRotation snap")

            -- Next 5 ticks (600ms < 650ms since tick 1 at 120ms): fire must stay false (human cadence!)
            for _ = 1, 5 do
                mock.advanceTime(120)
                assert_false(controls[meleeCop]["fire"] == true, "melee must respect 650ms cooldown")
            end

            -- After >= 650ms (720ms elapsed since 120ms): swings again!
            mock.advanceTime(120)
            assert_true(controls[meleeCop]["fire"] == true, "melee swings again after 650ms cooldown")

            -- Hit cop via onClientPedDamage -> 700ms stagger: releases fire/forwards/sprint & zero setElementRotation!
            triggerEvent("onClientPedDamage", meleeCop, localPlayer, 0, 3, 10)
            mock.advanceTime(360) -- inside 700ms stagger window
            assert_false(controls[meleeCop]["fire"] == true, "staggered cop must release fire")
            assert_false(controls[meleeCop]["forwards"] == true, "staggered cop must release forwards")
            assert_false(controls[meleeCop]["sprint"] == true, "staggered cop must release sprint")
            assert_eq(rotCalls, 0, "staggered cop must not call setElementRotation")

            -- Clean up temporary globals
            _G.setElementRotation = origSetElemRot
            _G.guiGetScreenSize = nil
            _G.tocolor = nil
            _G.dxDrawRectangle = nil
            _G.dxDrawText = nil
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
