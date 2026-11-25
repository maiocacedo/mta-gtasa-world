-- luacheck: globals describe it beforeEach afterEach assert_eq assert_neq assert_true assert_false
-- luacheck: globals assert_nil assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource exports source client localPlayer
-- luacheck: globals createPed createVehicle destroyElement isElement getElementType getElementsByType
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementHealth setElementHealth
-- luacheck: globals getElementVelocity setElementVelocity getElementSyncer setElementSyncer
-- luacheck: globals isPedDead killPed warpPedIntoVehicle removePedFromVehicle getPedOccupiedVehicle
-- luacheck: globals getTrafficLightState setTrafficLightState
-- luacheck: globals addEvent addEventHandler triggerEvent triggerClientEvent triggerServerEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals GtasaTrafficData GtasaTrafficLogic
-- luacheck: globals getActiveTrafficCount isTrafficVehicle isTrafficPed despawnTrafficEntity
-- Strict Lua 5.1.5 TDD Suite for gtasa_traffic

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
end

local TRAFFIC_DIR = "resources/[gtasa-world]/gtasa_traffic/"
local DATA_PATH = TRAFFIC_DIR .. "shared/g_traffic_data.lua"
local LOGIC_PATH = TRAFFIC_DIR .. "server/s_traffic_logic.lua"
local MAIN_PATH = TRAFFIC_DIR .. "server/s_main.lua"
local CLIENT_PATH = TRAFFIC_DIR .. "client/c_traffic_sync.lua"

local function loadDataModule()
    GtasaTrafficData = nil
    return dofile(DATA_PATH)
end

local function loadLogicModule()
    local data = loadDataModule()
    GtasaTrafficLogic = nil
    local logic = dofile(LOGIC_PATH)
    return data, logic
end

-- Helper to create a connected grid of vehicle nodes in the organic spawn ring around (cx, cy)
local function buildRingGraph(cx, cy, count, radius)
    radius = radius or 140
    local nodesById = {}
    local ordered = {}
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
            speed = (i % 3 == 0) and 2 or 1,
            flags = 0,
            neighbors = { nextId, prevId },
        }
        nodesById[i] = node
        ordered[i] = node
    end
    return nodesById, ordered
end

local function installCoreAndNavMocks(opts)
    opts = opts or {}
    local cfg = {
        traffic_density = opts.traffic_density ~= nil and opts.traffic_density or 1.0,
        angry_driver_chance = opts.angry_driver_chance ~= nil and opts.angry_driver_chance or 0.30,
    }
    local poolVehSlots = {}
    local poolPedSlots = {}
    local reserveCalls = {}
    local releaseCalls = {}
    local ringCalls = {}
    local maxVehSlots = opts.maxVehSlots or 35
    local maxPedSlots = opts.maxPedSlots or 35

    local function countClusterSlots(tbl, clusterId)
        local c = 0
        local key = clusterId ~= nil and tostring(clusterId) or nil
        for _, rec in pairs(tbl) do
            if key == nil or tostring(rec.clusterId) == key then
                c = c + 1
            end
        end
        return c
    end

    local function countMap(tbl)
        local c = 0
        for _ in pairs(tbl) do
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

    mock.registerExport("gtasa_core", "reserveSlot", function(category, entityType, clusterId, entityId, priority)
        table.insert(reserveCalls, {
            category = category,
            entityType = entityType,
            clusterId = clusterId,
            entityId = entityId,
            priority = priority,
        })
        if entityType == "vehicle" then
            if poolVehSlots[entityId] then
                return true, {}
            end
            if countClusterSlots(poolVehSlots, clusterId) >= maxVehSlots then
                return false, {}
            end
            poolVehSlots[entityId] = { category = category, clusterId = clusterId, priority = priority }
            return true, {}
        elseif entityType == "ped" then
            if poolPedSlots[entityId] then
                return true, {}
            end
            if countClusterSlots(poolPedSlots, clusterId) >= maxPedSlots then
                return false, {}
            end
            poolPedSlots[entityId] = { category = category, clusterId = clusterId, priority = priority }
            return true, {}
        end
        return false, {}
    end)

    mock.registerExport("gtasa_core", "getPoolUsage", function(clusterId)
        local vCount = countClusterSlots(poolVehSlots, clusterId)
        local pCount = countClusterSlots(poolPedSlots, clusterId)
        return {
            vehicles = {
                traffic = vCount,
                police = 0,
                total = vCount,
                max = maxVehSlots,
            },
            peds = {
                traffic = pCount,
                peds = 0,
                police = 0,
                total = pCount,
                max = maxPedSlots,
            },
        }
    end)

    mock.registerExport("gtasa_core", "releaseSlot", function(category, entityType, entityId)
        table.insert(releaseCalls, {
            category = category,
            entityType = entityType,
            entityId = entityId,
        })
        if entityType == "vehicle" and poolVehSlots[entityId] then
            poolVehSlots[entityId] = nil
            return true
        elseif entityType == "ped" and poolPedSlots[entityId] then
            poolPedSlots[entityId] = nil
            return true
        end
        return false
    end)

    local nodesById = opts.nodesById
    local orderedNodes = opts.orderedNodes
    if not nodesById then
        nodesById, orderedNodes = buildRingGraph(2495, -1688, opts.nodeCount or 24, opts.ringRadius or 140)
    end

    mock.registerExport("gtasa_nav", "getNodeById", function(_nodeType, nodeId)
        return nodesById[nodeId]
    end)

    mock.registerExport("gtasa_nav", "getNodesInRing", function(nodeType, x, y, z, minR, maxR, limit)
        table.insert(ringCalls, {
            nodeType = nodeType,
            x = x,
            y = y,
            z = z,
            minR = minR,
            maxR = maxR,
            limit = limit,
        })
        local out = {}
        for i = 1, #orderedNodes do
            local n = orderedNodes[i]
            local dx = n.x - x
            local dy = n.y - y
            local d = math.sqrt(dx * dx + dy * dy)
            if d >= minR and d <= maxR then
                out[#out + 1] = n
                if limit and #out >= limit then
                    break
                end
            end
        end
        return out
    end)

    mock.registerExport("gtasa_nav", "getNextNode", function(_nodeType, curId, prevId, _preferredHeading)
        local cur = nodesById[curId]
        if not cur or not cur.neighbors or #cur.neighbors == 0 then
            return nil
        end
        for i = 1, #cur.neighbors do
            local nid = cur.neighbors[i]
            if nid ~= prevId and nodesById[nid] then
                return nodesById[nid]
            end
        end
        return nodesById[cur.neighbors[1]]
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

    return {
        cfg = cfg,
        poolVehSlots = poolVehSlots,
        poolPedSlots = poolPedSlots,
        reserveCalls = reserveCalls,
        releaseCalls = releaseCalls,
        ringCalls = ringCalls,
        countVehSlots = function()
            return countMap(poolVehSlots)
        end,
        countPedSlots = function()
            return countMap(poolPedSlots)
        end,
    }
end

local function loadTrafficServer()
    loadLogicModule()
    dofile(MAIN_PATH)
    triggerEvent("onResourceStart", resourceRoot, resource)
end

local function findClientEventsByName(name)
    local all = mock.getClientEvents()
    local out = {}
    for i = 1, #all do
        if all[i].name == name then
            out[#out + 1] = all[i]
        end
    end
    return out
end

-- ============================================================================
-- 1. Pure Shared Data & MTA Steering Helpers
-- ============================================================================
describe("gtasa_traffic :: g_traffic_data", function()
    local Data

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        Data = loadDataModule()
    end)

    it("defines mandatory constants and regional vehicle/skin pools", function()
        assert_eq(Data.SPAWN_MIN_RADIUS, 55)
        assert_eq(Data.SPAWN_MAX_RADIUS, 165)
        assert_eq(Data.DESPAWN_RADIUS, 195)
        assert_eq(Data.SPAWN_FOV_MIN_RADIUS, 115)
        assert_near(Data.SPAWN_FOV_COS, 0.57, 1e-4)
        assert_near(Data.SPAWN_Z_OFFSET, 1.25, 1e-4)
        assert_near(Data.SPAWN_MAX_PITCH_DEG, 22.0, 1e-4)
        assert_near(Data.SPAWN_ROLLING_SPEED_KMH, 36.0, 1e-4)
        assert_eq(Data.GROUND_SINK_CHECK_INTERVAL_MS, 450)
        assert_eq(Data.GROUND_SINK_LIFT_COOLDOWN_MS, 600)
        assert_near(Data.GROUND_SINK_MIN_DEPTH, 0.30, 1e-4)
        assert_near(Data.GROUND_SINK_MAX_DEPTH, 2.80, 1e-4)
        assert_near(Data.GROUND_SINK_MIN_NORMAL_Z, 0.55, 1e-4)
        assert_near(Data.GROUND_SINK_PROBE_UP, 2.20, 1e-4)
        assert_near(Data.GROUND_SINK_PROBE_DOWN, 2.50, 1e-4)
        assert_near(Data.GROUND_SINK_CLEARANCE, 0.15, 1e-4)
        assert_near(Data.DEFAULT_VEH_BASE_DIST, 0.95, 1e-4)
        assert_eq(Data.MAX_TRAFFIC_PER_CLUSTER, 35)
        assert_eq(Data.ANGRY_TIMEOUT_MS, 30000)
        assert_eq(Data.ANGRY_MAX_DIST, 45)
        assert_eq(Data.DRIVER_SPAWN_HEALTH, 70)
        assert_eq(Data.MELEE_STAGGER_MS, 750)
        assert_eq(Data.MELEE_PUNCH_COOLDOWN_MS, 700)

        local regions = { "LS", "SF", "LV", "COUNTRYSIDE" }
        for i = 1, #regions do
            local r = regions[i]
            local vehs = Data.getRegionVehicles(r)
            local skins = Data.getRegionSkins(r)
            assert_true(type(vehs) == "table" and #vehs > 0, "region vehicles non-empty: " .. r)
            assert_true(type(skins) == "table" and #skins > 0, "region skins non-empty: " .. r)
        end
    end)

    it("computes MTA heading convention (0=North, 90=West, 180=South, 270=East)", function()
        assert_near(Data.computeHeadingMTA(0, 10), 0, 1e-4)
        assert_near(Data.computeHeadingMTA(-10, 0), 90, 1e-4)
        assert_near(Data.computeHeadingMTA(0, -10), 180, 1e-4)
        assert_near(Data.computeHeadingMTA(10, 0), 270, 1e-4)
        assert_near(Data.computeHeadingMTA(-10, 10), 45, 1e-4)
        assert_near(Data.computeHeadingMTA(10, 10), 315, 1e-4)
    end)

    it("computes shortest signed angleDiffDeg in [-180, 180]", function()
        assert_near(Data.angleDiffDeg(350, 10), 20, 1e-4)
        assert_near(Data.angleDiffDeg(10, 350), -20, 1e-4)
        assert_near(Data.angleDiffDeg(0, 90), 90, 1e-4)
        assert_near(Data.angleDiffDeg(0, 270), -90, 1e-4)
        assert_near(Data.angleDiffDeg(90, 90), 0, 1e-4)
    end)

    it("computes steer sign (positive=left, negative=right) and slows down in sharp curves", function()
        -- Straight ahead (North)
        local steer0, spd0, dist0 = Data.computeSteerAndSpeed(0, 0, 0, 0, 50, 60)
        assert_near(steer0, 0, 1e-4)
        assert_near(spd0, 60, 1e-4)
        assert_near(dist0, 50, 1e-4)

        -- Slight curve (20 deg left -> <= 25 deg, no speed reduction)
        local gx = -math.sin(math.rad(20)) * 50
        local gy = math.cos(math.rad(20)) * 50
        local steerSmall, spdSmall = Data.computeSteerAndSpeed(0, 0, 0, gx, gy, 60)
        assert_true(steerSmall > 0 and steerSmall < 1, "gentle left turn produces positive steer < 1")
        assert_near(spdSmall, 60, 1e-3)

        -- Sharp left turn (facing North 0 deg, target West (-50, 0) -> 90 deg)
        local steerLeft, spdLeft, distLeft = Data.computeSteerAndSpeed(0, 0, 0, -50, 0, 60)
        assert_true(steerLeft > 0.5 and steerLeft <= 1.0, "left turn steer positive in MTA")
        assert_true(spdLeft < 60 and spdLeft >= 20, "sharp left turn reduces speed")
        assert_near(distLeft, 50, 1e-4)

        -- Sharp right turn (facing North 0 deg, target East (+50, 0) -> 270 deg)
        local steerRight, spdRight = Data.computeSteerAndSpeed(0, 0, 0, 50, 0, 60)
        assert_true(steerRight < -0.5 and steerRight >= -1.0, "right turn steer negative in MTA")
        assert_near(spdRight, spdLeft, 1e-4)

        -- Hairpin / U-turn (180 deg) slows down to ~35% of base speed
        local _, spdUturn = Data.computeSteerAndSpeed(0, 0, 0, 0, -50, 100)
        assert_near(spdUturn, 35, 1.0)
    end)

    it("T5: defines Wave 2 traffic constants and computes right-hand lane offsets across topologies", function()
        assert_near(Data.TRAFFIC_LIGHT_STOP_MIN_DIST, 6.0, 1e-4)
        assert_near(Data.TRAFFIC_LIGHT_STOP_MAX_DIST, 18.0, 1e-4)
        assert_eq(Data.TRAFFIC_LIGHT_MAX_WAIT_MS, 15000)
        assert_near(Data.GROUND_NORMAL_Z_THRESHOLD, 0.75, 1e-4)
        assert_eq(Data.UNSTUCK_REVERSE_DURATION_MS, 1800)
        assert_eq(Data.UNSTUCK_STUCK_MS, 1400)
        assert_eq(Data.OVERTAKE_WAIT_MS, 2500)
        assert_eq(Data.HARD_STUCK_DESPAWN_MS, 10000)
        assert_near(Data.HARD_STUCK_RADIUS, 4.0, 1e-4)

        -- 1-lane one-way ramp: 0.0m offset
        assert_near(Data.computeLaneOffsetMeters(1, true), 0.0, 1e-4)
        assert_near(Data.computeLaneOffsetMeters(1, 1), 0.0, 1e-4)
        -- 2+ lane one-way divided highway: +2.0m offset
        assert_near(Data.computeLaneOffsetMeters(2, true), 2.0, 1e-4)
        assert_near(Data.computeLaneOffsetMeters(3, 1), 2.0, 1e-4)
        -- Two-way road: 1 lane -> 2.25m, 2+ lanes -> 2.75m
        assert_near(Data.computeLaneOffsetMeters(1, false), 2.25, 1e-4)
        assert_near(Data.computeLaneOffsetMeters(1, 0), 2.25, 1e-4)
        assert_near(Data.computeLaneOffsetMeters(nil, nil), 2.25, 1e-4)
        assert_near(Data.computeLaneOffsetMeters(2, false), 2.75, 1e-4)
        assert_near(Data.computeLaneOffsetMeters(3, false), 2.75, 1e-4)

        -- North (0,0)->(0,100) two-way 1 lane -> East (+X = +2.25)
        local nx, ny = Data.computeRightLanePoint(0, 0, 0, 100, 1, false)
        assert_near(nx, 2.25, 1e-4)
        assert_near(ny, 100.0, 1e-4)

        -- South (0,100)->(0,0) two-way 1 lane -> West (-X = -2.25) -> 4.50m separation
        local sx, sy = Data.computeRightLanePoint(0, 100, 0, 0, 1, false)
        assert_near(sx, -2.25, 1e-4)
        assert_near(sy, 0.0, 1e-4)

        -- East (0,0)->(100,0) one-way 2 lanes -> South (-Y = -2.0)
        local ex, ey = Data.computeRightLanePoint(0, 0, 100, 0, 2, true)
        assert_near(ex, 100.0, 1e-4)
        assert_near(ey, -2.0, 1e-4)

        -- West (100,0)->(0,0) one-way 1 lane ramp -> 0.0m offset
        local wx, wy = Data.computeRightLanePoint(100, 0, 0, 0, 1, true)
        assert_near(wx, 0.0, 1e-4)
        assert_near(wy, 0.0, 1e-4)

        -- Degenerate zero-length segment returns (bx, by)
        local dx, dy = Data.computeRightLanePoint(15, 25, 15, 25, 2, false)
        assert_near(dx, 15.0, 1e-4)
        assert_near(dy, 25.0, 1e-4)
    end)

    it("T5: evaluates shouldStopForTrafficLight against exact MTA 0..9 state table", function()
        -- Invalid phase or outside [6.0, 18.0] or waitMs >= 15000 -> false
        assert_false(Data.shouldStopForTrafficLight(2, 0, 10.0, 0))
        assert_false(Data.shouldStopForTrafficLight(2, nil, 10.0, 0))
        assert_false(Data.shouldStopForTrafficLight(2, 1, 5.9, 0))
        assert_false(Data.shouldStopForTrafficLight(2, 1, 18.1, 0))
        assert_false(Data.shouldStopForTrafficLight(2, 1, 10.0, 15000))

        -- Phase 1 (N-S): STOP in {1, 2, 3, 4, 6, 7}, GO in {0, 5, 8, 9}
        local nsStop = { [1] = true, [2] = true, [3] = true, [4] = true, [6] = true, [7] = true }
        for st = 0, 9 do
            local expected = nsStop[st] == true
            assert_eq(
                Data.shouldStopForTrafficLight(st, 1, 12.0, 1000),
                expected,
                "N-S lightState " .. tostring(st)
            )
        end

        -- Phase 2 (E-W): STOP in {0, 1, 2, 4, 6, 8}, GO in {3, 5, 7, 9}
        local ewStop = { [0] = true, [1] = true, [2] = true, [4] = true, [6] = true, [8] = true }
        for st = 0, 9 do
            local expected = ewStop[st] == true
            assert_eq(
                Data.shouldStopForTrafficLight(st, 2, 12.0, 1000),
                expected,
                "E-W lightState " .. tostring(st)
            )
        end
    end)

    it("T5: queues behind traffic without sidewalk swerving and overtakes only on 2+ lanes after 2.5s", function()
        -- Traffic ahead on 1-lane or 2-lane road with stuckMs < 2500 -> MUST brake in lane, never swerve
        local q1 = Data.computeObstacleAvoidance(0.1, 60, true, false, false, 25, 1000, false, 0, "traffic", 2)
        assert_eq(q1.mode, "brake")
        assert_eq(q1.targetKmh, 0)
        assert_near(q1.steer, 0.1, 1e-4)

        -- Traffic ahead on 1-lane road even after 3000ms -> still brakes (no room to overtake)
        local qOneLane = Data.computeObstacleAvoidance(0, 60, true, false, false, 0, 3000, false, 0, "traffic", 1)
        assert_eq(qOneLane.mode, "brake")
        assert_eq(qOneLane.targetKmh, 0)

        -- Traffic ahead on 2-lane road after 2500ms with left clear -> controlled overtake (steer=0.45, <=24 km/h)
        local ov = Data.computeObstacleAvoidance(0, 60, true, false, true, 0, 2500, false, 0, "traffic", 2)
        assert_eq(ov.mode, "avoid")
        assert_near(ov.steer, 0.45, 1e-4)
        assert_near(ov.targetKmh, 24.0, 1e-4)

        -- Side hits without centerHit NEVER brake -> gentle +-0.35 correction at full target speed
        local sideL = Data.computeObstacleAvoidance(0, 65, false, true, false, 50, 0, false, 0, nil, 1)
        assert_eq(sideL.mode, "drive")
        assert_near(sideL.targetKmh, 65.0, 1e-4)
        assert_near(sideL.steer, -0.35, 1e-4)

        local sideR = Data.computeObstacleAvoidance(0, 65, false, false, true, 50, 0, false, 0, nil, 1)
        assert_eq(sideR.mode, "drive")
        assert_near(sideR.targetKmh, 65.0, 1e-4)
        assert_near(sideR.steer, 0.35, 1e-4)

        -- Static/abandoned obstacle ("object"/"building"): moderate contour +-0.65 at <=22 km/h when speed >= 5
        local objAvoid = Data.computeObstacleAvoidance(0, 60, true, false, true, 15, 0, false, 0, "object", 1)
        assert_eq(objAvoid.mode, "avoid")
        assert_near(objAvoid.steer, 0.65, 1e-4)
        assert_near(objAvoid.targetKmh, 22.0, 1e-4)

        -- Static obstacle when stuck >= 1400ms and speed < 3.0 -> initiates reverse
        local objRev = Data.computeObstacleAvoidance(0, 60, true, false, false, 1.5, 1400, false, 0, "building", 1)
        assert_eq(objRev.mode, "reverse")
        assert_true(objRev.startReverse)
        assert_near(math.abs(objRev.reverseSteer), 0.85, 1e-4)
    end)

    it("S1: computes road slope pitch (uphill>0, downhill<0, clamped +-22, short->0) and spawnZ offset", function()
        -- Uphill: +5m over 20m horizontal -> atan2(5, 20) ~ +14.036 deg
        local upPitch, upDz = Data.computeRoadSlopePitch(0, 0, 10, 20, 0, 15)
        assert_true(upPitch > 0)
        assert_near(upPitch, math.deg(math.atan2(5, 20)), 1e-3)
        assert_near(upDz, 5.0, 1e-4)

        -- Downhill: -5m over 20m horizontal -> -14.036 deg
        local dnPitch, dnDz = Data.computeRoadSlopePitch(0, 0, 15, 20, 0, 10)
        assert_true(dnPitch < 0)
        assert_near(dnPitch, -math.deg(math.atan2(5, 20)), 1e-3)
        assert_near(dnDz, -5.0, 1e-4)

        -- Steep uphill (45 deg) clamped to +22.0; steep downhill clamped to -22.0
        local steepUp, steepUpDz = Data.computeRoadSlopePitch(0, 0, 0, 10, 0, 10)
        assert_near(steepUp, 22.0, 1e-4)
        assert_near(steepUpDz, 10.0, 1e-4)

        local steepDn, steepDnDz = Data.computeRoadSlopePitch(0, 0, 10, 10, 0, 0)
        assert_near(steepDn, -22.0, 1e-4)
        assert_near(steepDnDz, -10.0, 1e-4)

        -- Custom maxPitchDeg
        local customPitch = Data.computeRoadSlopePitch(0, 0, 0, 10, 0, 10, 15.0)
        assert_near(customPitch, 15.0, 1e-4)

        -- Short horizontal segment (< 2.0m) -> 0, 0
        local shortPitch, shortDz = Data.computeRoadSlopePitch(0, 0, 0, 1.0, 1.0, 5.0)
        assert_eq(shortPitch, 0)
        assert_eq(shortDz, 0)

        -- Non-finite input -> 0, 0
        local nanPitch, nanDz = Data.computeRoadSlopePitch(0, 0, 0 / 0, 20, 0, 10)
        assert_eq(nanPitch, 0)
        assert_eq(nanDz, 0)

        -- computeSpawnZOffset: base + min(0.80, |dz| * 0.25)
        assert_near(Data.computeSpawnZOffset(nil, 0), 1.25, 1e-4)
        assert_near(Data.computeSpawnZOffset(1.25, 2.0), 1.75, 1e-4)
        assert_near(Data.computeSpawnZOffset(1.25, -2.0), 1.75, 1e-4)
        assert_near(Data.computeSpawnZOffset(1.25, 10.0), 2.05, 1e-4)
    end)
end)

-- ============================================================================
-- 2. Pure Server Logic Helpers
-- ============================================================================
describe("gtasa_traffic :: s_traffic_logic", function()
    local Logic

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        local _, logic = loadLogicModule()
        Logic = logic
    end)

    it("computes cluster target counts from traffic_density", function()
        assert_eq(Logic.computeTargetCount(0.0), 0)
        assert_eq(Logic.computeTargetCount(0.5), 18)
        assert_eq(Logic.computeTargetCount(1.0), 35)
        assert_eq(Logic.computeTargetCount(-0.5), 0)
        assert_eq(Logic.computeTargetCount(2.5), 35)
    end)

    it("enforces >190m hysteresis despawn rule across all players", function()
        assert_true(Logic.shouldDespawn(0, 0, {}, 190))
        assert_false(Logic.shouldDespawn(150, 0, { { x = 0, y = 0 } }, 190))
        assert_false(Logic.shouldDespawn(190, 0, { { x = 0, y = 0 } }, 190))
        assert_true(Logic.shouldDespawn(191, 0, { { x = 0, y = 0 } }, 190))

        -- 2 players: one far (>190m), one within 190m -> must NOT despawn
        assert_false(Logic.shouldDespawn(100, 0, { { x = 500, y = 0 }, { x = 0, y = 0 } }, 190))
        -- 2 players: both >190m -> MUST despawn
        assert_true(Logic.shouldDespawn(100, 0, { { x = 500, y = 0 }, { x = -200, y = 0 } }, 190))
    end)

    it("picks spawn node respecting minimum separation from existing vehicles", function()
        local candidates = {
            { id = 1, x = 100, y = 0, z = 10 },
            { id = 2, x = 108, y = 0, z = 10 },
            { id = 3, x = 130, y = 0, z = 10 },
        }
        local active = {
            { x = 102, y = 0 },
        }
        local picked = Logic.pickSpawnNode(candidates, active, 14)
        assert_not_nil(picked)
        assert_eq(picked.id, 3)

        local none = Logic.pickSpawnNode({ candidates[1], candidates[2] }, active, 14)
        assert_nil(none)
    end)

    it("builds a 3-5 waypoint slice using navApi.getNextNode without backtracking", function()
        local nodesById = buildRingGraph(0, 0, 8, 100)
        local navApi = {
            getNodeById = function(_t, id)
                return nodesById[id]
            end,
            getNextNode = function(_t, curId, prevId, _heading)
                local cur = nodesById[curId]
                if not cur then
                    return nil
                end
                for i = 1, #cur.neighbors do
                    if cur.neighbors[i] ~= prevId then
                        return nodesById[cur.neighbors[i]]
                    end
                end
                return nil
            end,
        }
        local slice = Logic.buildWaypointSlice(navApi, 1, 8, nil, 4)
        assert_eq(#slice, 4)
        assert_eq(slice[1].id, 2)
        assert_eq(slice[2].id, 3)
        assert_eq(slice[3].id, 4)
        assert_eq(slice[4].id, 5)
        assert_not_nil(slice[1].x)
        assert_not_nil(slice[1].speed)
    end)

    it("decides carjack reaction and evaluates angry melee termination conditions", function()
        assert_eq(Logic.decideCarjackReaction(1.0, 0.99), "fight_melee")
        assert_eq(Logic.decideCarjackReaction(0.0, 0.0), "flee")
        assert_eq(Logic.decideCarjackReaction(0.3, 0.25), "fight_melee")
        assert_eq(Logic.decideCarjackReaction(0.3, 0.30), "flee")

        local angryState = { expiresAt = 35000 }
        -- Alive, within 45m, before timeout -> keep fighting
        assert_false(Logic.shouldEndAngryMelee(angryState, 0, 0, 20, 0, true, 10000))
        -- Target dead -> end
        assert_true(Logic.shouldEndAngryMelee(angryState, 0, 0, 10, 0, false, 10000))
        -- Timeout reached (30s) -> end
        assert_true(Logic.shouldEndAngryMelee(angryState, 0, 0, 10, 0, true, 35000))
        -- Distance > 45m -> end
        assert_true(Logic.shouldEndAngryMelee(angryState, 0, 0, 46, 0, true, 10000))
        -- Boundary distance == 45m -> still fighting
        assert_false(Logic.shouldEndAngryMelee(angryState, 0, 0, 45, 0, true, 10000))
    end)

    it("M1: filters spawn candidates to >= minRadius from ALL players and <= maxRadius from at least one", function()
        local players = {
            { x = 0, y = 0 },
            { x = 180, y = 0 },
        }
        local candidates = {
            { id = 1, x = 10, y = 0, z = 10 },   -- 10m from P1 -> reject
            { id = 2, x = 170, y = 0, z = 10 },  -- 10m from P2 -> reject
            { id = 3, x = 90, y = 90, z = 10 },  -- ~127m from both -> accept
            { id = 4, x = 90, y = 180, z = 10 }, -- ~201m from both (>190m) -> reject
        }
        local filtered = Logic.filterSpawnCandidates(candidates, players, 80, 190)
        assert_eq(#filtered, 1)
        assert_eq(filtered[1].id, 3)
    end)

    it("T5: buildWaypointSlice applies right-lane offset and propagates nodeId, lanes, oneWay, and tl", function()
        local nodesById = {
            [1] = { id = 1, x = 0, y = 0, z = 10, lanes = 1, speed = 1 },
            [2] = { id = 2, x = 0, y = 100, z = 11, lanes = 1, edgeLanes = 1, oneWay = false, tl = 1, speed = 2 },
            [3] = { id = 3, x = 100, y = 100, z = 12, lanes = 2, edgeLanes = 2, oneWay = true, tl = 2, speed = 3 },
        }
        local navApi = {
            getNodeById = function(_t, id)
                return nodesById[id]
            end,
            getNextNode = function(_t, curId)
                if curId == 1 then
                    return nodesById[2]
                elseif curId == 2 then
                    return nodesById[3]
                end
                return nil
            end,
        }
        local slice = Logic.buildWaypointSlice(navApi, 1, nil, nil, 2)
        assert_eq(#slice, 2)
        -- Step 1->2: North (0,0)->(0,100), two-way 1 lane -> +2.25m East
        assert_eq(slice[1].id, 2)
        assert_eq(slice[1].nodeId, 2)
        assert_near(slice[1].x, 2.25, 1e-4)
        assert_near(slice[1].y, 100.0, 1e-4)
        assert_eq(slice[1].lanes, 1)
        assert_false(slice[1].oneWay)
        assert_eq(slice[1].tl, 1)

        -- Step 2->3: East (0,100)->(100,100), one-way 2 lanes -> -2.0m South
        assert_eq(slice[2].id, 3)
        assert_eq(slice[2].nodeId, 3)
        assert_near(slice[2].x, 100.0, 1e-4)
        assert_near(slice[2].y, 98.0, 1e-4)
        assert_eq(slice[2].lanes, 2)
        assert_true(slice[2].oneWay)
        assert_eq(slice[2].tl, 2)
    end)

    it("P2: excludes flags=1 nodes from civilian spawn and passes excludeEmergency in buildWaypointSlice", function()
        local players = { { x = 0, y = 0 } }
        local mixedCandidates = {
            { id = 1, x = 100, y = 0, z = 10, flags = 1 },
            { id = 2, x = 110, y = 0, z = 10, flags = 0 },
            { id = 3, x = 120, y = 0, z = 10, flags = 1 },
            { id = 4, x = 130, y = 0, z = 10 }, -- nil flags treated as 0
        }
        local filtered = Logic.filterSpawnCandidates(mixedCandidates, players, 80, 190)
        assert_eq(#filtered, 2)
        assert_eq(filtered[1].id, 2)
        assert_eq(filtered[2].id, 4)

        -- Fallback when all valid-distance candidates have flags ~= 0
        local onlyEmerg = {
            { id = 10, x = 100, y = 0, z = 10, flags = 1 },
            { id = 11, x = 110, y = 0, z = 10, flags = 1 },
        }
        local fallbackFiltered = Logic.filterSpawnCandidates(onlyEmerg, players, 80, 190)
        assert_eq(#fallbackFiltered, 2)

        -- pickSpawnNode prefers flags==0 over flags==1 when both are unblocked
        local picked = Logic.pickSpawnNode(mixedCandidates, {}, 14, 1)
        assert_not_nil(picked)
        assert_eq(picked.id, 2)

        -- pickSpawnNode falls back to flags==1 if all normal candidates are blocked
        local pickedFallback = Logic.pickSpawnNode(
            {
                { id = 21, x = 100, y = 0, z = 10, flags = 1 },
                { id = 22, x = 120, y = 0, z = 10, flags = 0 },
            },
            { { x = 121, y = 0 } },
            14,
            1
        )
        assert_not_nil(pickedFallback)
        assert_eq(pickedFallback.id, 21)

        -- buildWaypointSlice passes { excludeEmergency = true } to navApi.getNextNode
        local seenOpts = {}
        local navApi = {
            getNodeById = function(_t, id)
                return { id = id, x = id * 50, y = 0, z = 10, lanes = 2, speed = 1, flags = 0 }
            end,
            getNextNode = function(_t, curId, _prevId, _heading, opts)
                seenOpts[#seenOpts + 1] = opts
                return { id = curId + 1, x = (curId + 1) * 50, y = 0, z = 10, lanes = 2, speed = 1, flags = 0 }
            end,
        }
        local slice = Logic.buildWaypointSlice(navApi, 1, nil, 270, 3)
        assert_eq(#slice, 3)
        assert_eq(#seenOpts, 3)
        assert_true(type(seenOpts[1]) == "table" and seenOpts[1].excludeEmergency == true)
    end)

    it("S1: filterSpawnCandidates rejects <115m frontal cone, keeps flanks/rear & 115..165m, falls back", function()
        -- Player at (0,0) looking North (0, +1)
        local players = { { x = 0, y = 0, fwdX = 0, fwdY = 1 } }
        local candidates = {
            { id = 1, x = 0, y = 90, z = 10, flags = 0 },    -- 90m straight ahead (<115m in FOV, dot=1>0.57) -> reject
            { id = 2, x = 90, y = 0, z = 10, flags = 0 },    -- 90m East flank (dot=0<=0.57) -> keep
            { id = 3, x = 0, y = -65, z = 10, flags = 0 },   -- 65m South rear (dot=-1<=0.57) -> keep
            { id = 4, x = 0, y = 140, z = 10, flags = 0 },   -- 140m frontal horizon (115..165m) -> keep
            { id = 5, x = 0, y = 50, z = 10, flags = 0 },    -- 50m (<55m) -> always reject
            { id = 6, x = 0, y = 175, z = 10, flags = 0 },   -- 175m (>165m) -> always reject
        }
        local filtered = Logic.filterSpawnCandidates(candidates, players, 55, 165, 115, 0.57)
        assert_eq(#filtered, 3)
        assert_eq(filtered[1].id, 2)
        assert_eq(filtered[2].id, 3)
        assert_eq(filtered[3].id, 4)

        -- Graceful fallback when ALL valid-distance candidates are inside frontal cone
        local onlyFront = {
            { id = 10, x = 0, y = 90, z = 10, flags = 1 },
            { id = 11, x = 10, y = 100, z = 10, flags = 0 },
        }
        local fb = Logic.filterSpawnCandidates(onlyFront, players, 55, 165, 115, 0.57)
        assert_eq(#fb, 1)
        assert_eq(fb[1].id, 11)

        -- Emergency off-FOV still preferred over normal in-FOV
        local emergOffVsNormIn = {
            { id = 20, x = 0, y = 90, z = 10, flags = 0 },
            { id = 21, x = 0, y = -90, z = 10, flags = 1 },
        }
        local pref = Logic.filterSpawnCandidates(emergOffVsNormIn, players, 55, 165, 115, 0.57)
        assert_eq(#pref, 1)
        assert_eq(pref[1].id, 21)

        -- Default fallbacks: shouldDespawn defaults to 195m, filterSpawnCandidates defaults to 55/165/115/0.57
        assert_false(Logic.shouldDespawn(195, 0, { { x = 0, y = 0 } }))
        assert_true(Logic.shouldDespawn(196, 0, { { x = 0, y = 0 } }))
        local defFiltered = Logic.filterSpawnCandidates(candidates, players)
        assert_eq(#defFiltered, 3)
        assert_eq(defFiltered[1].id, 2)
        assert_eq(defFiltered[2].id, 3)
        assert_eq(defFiltered[3].id, 4)
    end)

    it("T1: filterSpawnCandidates enforces 55 deg cone (cos=0.57), near behind, far horizon, and coop", function()
        -- Single player at (0,0) facing North (0, 1)
        local p1Only = { { x = 0, y = 0, fwdX = 0, fwdY = 1 } }
        local singleCandidates = {
            -- 50 deg off North at 80m -> cos(50) ~ 0.6428 > 0.57 -> inside frontal cone -> reject
            { id = 1, x = 80 * math.sin(math.rad(50)), y = 80 * math.cos(math.rad(50)), z = 10, flags = 0 },
            -- 60 deg off North at 80m -> cos(60) = 0.50 <= 0.57 -> off-frustum flank -> accept
            { id = 2, x = 80 * math.sin(math.rad(60)), y = 80 * math.cos(math.rad(60)), z = 10, flags = 0 },
            -- 65m directly behind -> dot = -1 <= 0.57 -> accept
            { id = 3, x = 0, y = -65, z = 10, flags = 0 },
            -- 114m directly ahead -> < 115m inside cone -> reject
            { id = 4, x = 0, y = 114, z = 10, flags = 0 },
            -- 115m directly ahead -> >= 115m frontal horizon -> accept
            { id = 5, x = 0, y = 115, z = 10, flags = 0 },
            -- 165m directly ahead -> <= 165m frontal horizon -> accept
            { id = 6, x = 0, y = 165, z = 10, flags = 0 },
        }
        local res1 = Logic.filterSpawnCandidates(singleCandidates, p1Only)
        assert_eq(#res1, 4)
        assert_eq(res1[1].id, 2)
        assert_eq(res1[2].id, 3)
        assert_eq(res1[3].id, 5)
        assert_eq(res1[4].id, 6)

        -- Multi-player coop: P1 at (0,0) looks North, P2 at (100,0) looks South (0,-1).
        -- Candidate at (100, -80) is behind P1, but 80m directly ahead of P2 (< 115m) -> MUST be rejected!
        local coopPlayers = {
            { x = 0, y = 0, fwdX = 0, fwdY = 1 },
            { x = 100, y = 0, fwdX = 0, fwdY = -1 },
        }
        local coopCandidates = {
            { id = 10, x = 100, y = -80, z = 10, flags = 0 }, -- in P2 close frontal cone -> reject
            { id = 11, x = 0, y = 80, z = 10, flags = 0 },    -- in P1 close frontal cone -> reject
            { id = 12, x = -80, y = 0, z = 10, flags = 0 },   -- 80m West of P1 (off-FOV), 180m from P2 -> accept
        }
        local resCoop = Logic.filterSpawnCandidates(coopCandidates, coopPlayers)
        assert_eq(#resCoop, 1)
        assert_eq(resCoop[1].id, 12)
    end)

    it("T1: mergeSpawnRings deduplicates IDs, interleaves farAhead with nearNodes, puts farRear last", function()
        local players = { { x = 0, y = 0, fwdX = 0, fwdY = 1 } }
        local sharedNode = { id = 10, x = 0, y = 115, z = 10 }
        local anonNode = { x = -70, y = 0, z = 10 }
        local nearNodes = {
            { id = 1, x = 0, y = -70, z = 10 },
            { id = 2, x = 75, y = 0, z = 10 },
            { id = 1, x = 0, y = -70, z = 10 }, -- duplicate ID inside nearNodes
            sharedNode,                         -- shared with farNodes (ahead)
            anonNode,                           -- nil id object identity dedup
            anonNode,                           -- duplicate object reference
            "invalid_entry",                    -- non-table skipped
            { id = 999, x = 0 / 0, y = 10 },    -- non-finite x skipped
        }
        local farNodes = {
            sharedNode,                          -- ahead (dot = +1), shared ID=10
            { id = 20, x = 20, y = 130, z = 10 }, -- ahead (dot > 0)
            { id = 30, x = 0, y = -140, z = 10 }, -- rear (dot < 0)
            { id = 21, x = -30, y = 140, z = 10 }, -- ahead (dot > 0)
            { id = 31, x = 10, y = -150, z = 10 }, -- rear (dot < 0)
            { id = 20, x = 20, y = 130, z = 10 }, -- duplicate ID inside farNodes
        }

        local merged = Logic.mergeSpawnRings(nearNodes, farNodes, players)
        -- farAhead = {10, 20, 21}, nearUnique = {1, 2, anonNode}, farRear = {30, 31}
        -- Interleaved: 10, 1, 20, 2, 21, anonNode, then farRear: 30, 31
        assert_eq(#merged, 8)
        assert_eq(merged[1].id, 10)
        assert_eq(merged[2].id, 1)
        assert_eq(merged[3].id, 20)
        assert_eq(merged[4].id, 2)
        assert_eq(merged[5].id, 21)
        assert_eq(merged[6], anonNode)
        assert_eq(merged[7].id, 30)
        assert_eq(merged[8].id, 31)

        -- No player forward vectors -> all farNodes treated as farAhead and interleaved with nearNodes
        local mergedNoFwd = Logic.mergeSpawnRings(
            { { id = 1, x = 0, y = -70 } },
            { { id = 30, x = 0, y = -140 }, { id = 31, x = 0, y = -150 } },
            { { x = 0, y = 0 } }
        )
        assert_eq(#mergedNoFwd, 3)
        assert_eq(mergedNoFwd[1].id, 30)
        assert_eq(mergedNoFwd[2].id, 1)
        assert_eq(mergedNoFwd[3].id, 31)

        -- Handles nil / empty rings gracefully
        assert_eq(#Logic.mergeSpawnRings(nil, nil, players), 0)
        assert_eq(#Logic.mergeSpawnRings({}, nil, players), 0)
        local onlyFar = Logic.mergeSpawnRings(nil, { { id = 50, x = 0, y = 130 } }, players)
        assert_eq(#onlyFar, 1)
        assert_eq(onlyFar[1].id, 50)
        local onlyNear = Logic.mergeSpawnRings({ { id = 51, x = 0, y = -70 } }, {}, nil)
        assert_eq(#onlyNear, 1)
        assert_eq(onlyNear[1].id, 51)
    end)
end)

-- ============================================================================
-- 3. Server Lifecycle: Spawn Ring, Density, Hysteresis, Carjacking, Eviction, Syncer
-- ============================================================================
describe("gtasa_traffic :: server s_main", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    it("spawns traffic in two rings (55-115m + 115-165m), reserves slots (prio 1), and sends sync state", function()
        local env = installCoreAndNavMocks({ traffic_density = 1.0, nodeCount = 6, ringRadius = 140 })
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()

        mock.advanceTime(1000)

        assert_true(#env.ringCalls >= 2, "must query gtasa_nav:getNodesInRing for both near and far rings")
        assert_eq(env.ringCalls[1].nodeType, "vehicle")
        assert_eq(env.ringCalls[1].minR, 55)
        assert_eq(env.ringCalls[1].maxR, 115)
        assert_eq(env.ringCalls[2].nodeType, "vehicle")
        assert_eq(env.ringCalls[2].minR, 115)
        assert_eq(env.ringCalls[2].maxR, 165)

        local active = getActiveTrafficCount()
        assert_true(active > 0 and active <= 6, "should spawn traffic units from ring nodes")
        assert_eq(env.countVehSlots(), active)
        assert_eq(env.countPedSlots(), active)

        -- Verify priority 1 and category "traffic" on reservations
        assert_true(#env.reserveCalls >= 2)
        assert_eq(env.reserveCalls[1].category, "traffic")
        assert_eq(env.reserveCalls[1].priority, 1)

        -- Every spawned vehicle has a traffic driver ped in seat 0
        local vehs = getElementsByType("vehicle")
        assert_eq(#vehs, active)
        for i = 1, #vehs do
            local v = vehs[i]
            assert_true(isTrafficVehicle(v))
            local driver = getPedOccupiedVehicle(getElementsByType("ped")[i])
            assert_not_nil(driver)
            local vx, vy = getElementPosition(v)
            local dist = math.sqrt((vx - 2495) ^ 2 + (vy - (-1688)) ^ 2)
            assert_true(dist >= 55 and dist <= 165, "spawned vehicle must be inside [55, 165] ring")
        end

        local peds = getElementsByType("ped")
        assert_eq(#peds, active)
        for i = 1, #peds do
            assert_true(isTrafficPed(peds[i]))
            assert_true(isTrafficVehicle(getPedOccupiedVehicle(peds[i])))
        end

        -- Initial gtasa:npcSyncState sent to player/syncer
        local syncEvts = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#syncEvts, active)
        assert_eq(syncEvts[1].target, p1)
        assert_eq(syncEvts[1].args[1].mode, "cruise")
        assert_true(type(syncEvts[1].args[1].waypoints) == "table" and #syncEvts[1].args[1].waypoints >= 3)
    end)

    it("respects traffic_density 0.0, 0.5, 1.0 and live gtasa:onConfigChanged updates", function()
        -- Case 0.0: zero spawns
        installCoreAndNavMocks({ traffic_density = 0.0, nodeCount = 25, ringRadius = 140 })
        mock.createPlayer("P0", "SER_0", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(2000)
        assert_eq(getActiveTrafficCount(), 0)

        -- Case 0.5: capped at 18
        mock.reset()
        mock.installGlobals()
        installCoreAndNavMocks({ traffic_density = 0.5, nodeCount = 25, ringRadius = 140 })
        mock.createPlayer("P1", "SER_1", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 18)

        -- Live config change to 1.0 allows filling remaining quota up to 25 available nodes
        triggerEvent("gtasa:onConfigChanged", root, "traffic_density", 1.0)
        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 25)
    end)

    it("maintains vehicles at 170m and despawns >195m from ALL players releasing slots", function()
        -- Place single node strictly at (2495 + 150, -1688) East (off-FOV) so distance math is exact
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2645, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 2 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2685, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 3, 1 },
            },
            [3] = {
                id = 3, type = "vehicle", x = 2725, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 4, 2 },
            },
            [4] = {
                id = 4, type = "vehicle", x = 2765, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 3 },
            },
        }
        local ordered = { nodesById[1] }
        local env = installCoreAndNavMocks({
            traffic_density = 1.0,
            nodesById = nodesById,
            orderedNodes = ordered,
        })
        local p1 = mock.createPlayer("P1", "SER_1", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()

        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 1)
        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]

        -- Move player so distance to vehicle (2645, -1688) is 170m (<= 195m) -> MUST keep
        setElementPosition(p1, 2475, -1688, 13.5)
        mock.advanceTime(1000)
        assert_true(isElement(veh))
        assert_true(isElement(ped))
        assert_eq(getActiveTrafficCount(), 1)

        -- Add second player nearby (100m away) while P1 moves >400m away -> MUST keep
        local p2 = mock.createPlayer("P2", "SER_2", { pos = { 2545, -1688, 13.5 } })
        setElementPosition(p1, 2200, -1688, 13.5)
        mock.advanceTime(1000)
        assert_true(isElement(veh))
        assert_true(isElement(ped))

        -- Move P2 >195m away as well (205m) -> MUST despawn & release both slots
        setElementPosition(p2, 2440, -1688, 13.5)
        mock.advanceTime(1000)
        assert_false(isElement(veh))
        assert_false(isElement(ped))
        assert_false(isTrafficVehicle(veh))
        assert_false(isTrafficPed(ped))
        assert_eq(getActiveTrafficCount(), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)
    end)

    it("promotes carjacked vehicle and triggers angry driver fight_melee with 30s/45m/death termination", function()
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2645, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 2 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2685, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 1 },
            },
        }
        local env = installCoreAndNavMocks({
            traffic_density = 1.0,
            angry_driver_chance = 1.0,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()

        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 1)
        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        setElementSyncer(ped, p1)
        setElementPosition(p1, 2645, -1688, 13.5)
        mock.clearClientEvents()

        -- Simulate carjacking in seat 0
        removePedFromVehicle(ped)
        warpPedIntoVehicle(p1, veh, 0)
        triggerEvent("onVehicleEnter", veh, p1, 0, ped)

        -- Vehicle promoted: removed from traffic tracking & vehicle slot released, NOT destroyed
        assert_true(isElement(veh))
        assert_false(isTrafficVehicle(veh))
        assert_eq(env.countVehSlots(), 0)
        assert_eq(getActiveTrafficCount(), 0)

        -- Ex-driver ped enters fight_melee targeting p1
        assert_true(isElement(ped))
        assert_true(isTrafficPed(ped))
        assert_eq(env.countPedSlots(), 1)
        local syncEvts = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#syncEvts, 1)
        assert_eq(syncEvts[1].target, p1)
        assert_eq(syncEvts[1].args[1].mode, "fight_melee")
        assert_eq(syncEvts[1].args[1].target, p1)

        -- Even if player moves away from ped, promoted vehicle is NEVER despawned by traffic!
        mock.clearClientEvents()
        setElementPosition(p1, 2695, -1688, 13.5) -- 50m away (> 45m)
        mock.advanceTime(1000)
        local afterDistEvts = findClientEventsByName("gtasa:npcSyncState")
        assert_true(#afterDistEvts >= 1, "angry melee must end when target exceeds 45m")
        assert_eq(afterDistEvts[#afterDistEvts].args[1].mode, "flee")
        assert_true(isElement(veh), "promoted vehicle must remain intact")
    end)

    it("ends angry driver fight_melee on 30s timeout and on target death", function()
        -- Sub-case A: 30s timeout
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2645, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 2 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2685, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 1 },
            },
        }
        installCoreAndNavMocks({
            traffic_density = 1.0,
            angry_driver_chance = 1.0,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        setElementSyncer(ped, p1)
        setElementPosition(p1, 2645, -1688, 13.5)
        removePedFromVehicle(ped)
        warpPedIntoVehicle(p1, veh, 0)
        triggerEvent("onVehicleEnter", veh, p1, 0, ped)

        mock.clearClientEvents()
        mock.advanceTime(29000)
        -- Still fighting before 30s
        local beforeTimeout = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#beforeTimeout, 0)

        mock.advanceTime(1000) -- reaches 30s
        local atTimeout = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#atTimeout, 1)
        assert_eq(atTimeout[1].args[1].mode, "flee")

        -- Sub-case B: target dies
        mock.reset()
        mock.installGlobals()
        installCoreAndNavMocks({
            traffic_density = 1.0,
            angry_driver_chance = 1.0,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        local p2 = mock.createPlayer("CJ2", "SER_CJ2", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)
        local veh2 = getElementsByType("vehicle")[1]
        local ped2 = getElementsByType("ped")[1]
        setElementSyncer(ped2, p2)
        setElementPosition(p2, 2645, -1688, 13.5)
        removePedFromVehicle(ped2)
        warpPedIntoVehicle(p2, veh2, 0)
        triggerEvent("onVehicleEnter", veh2, p2, 0, ped2)

        mock.clearClientEvents()
        killPed(p2)
        mock.advanceTime(1000)
        local afterDeath = findClientEventsByName("gtasa:npcSyncState")
        assert_true(#afterDeath >= 1)
        assert_eq(afterDeath[#afterDeath].args[1].mode, "flee")
    end)

    it("triggers flee reaction on carjacking when angry_driver_chance is 0.0", function()
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2645, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 2 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2685, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 1 },
            },
        }
        installCoreAndNavMocks({
            traffic_density = 1.0,
            angry_driver_chance = 0.0,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        setElementSyncer(ped, p1)
        setElementPosition(p1, 2645, -1688, 13.5)
        mock.clearClientEvents()

        removePedFromVehicle(ped)
        warpPedIntoVehicle(p1, veh, 0)
        triggerEvent("onVehicleEnter", veh, p1, 0, ped)

        local syncEvts = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#syncEvts, 1)
        assert_eq(syncEvts[1].args[1].mode, "flee")
        assert_false(isTrafficVehicle(veh))
    end)

    it("handles gtasa:onPoolEvictRequest('traffic', ids) without leaking orphan peds", function()
        local env = installCoreAndNavMocks({ traffic_density = 1.0, nodeCount = 4, ringRadius = 140 })
        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 4)
        local vehs = getElementsByType("vehicle")
        local targetVeh = vehs[1]
        local survivorVeh = vehs[2]
        local targetPed = nil
        local peds = getElementsByType("ped")
        for i = 1, #peds do
            if getPedOccupiedVehicle(peds[i]) == targetVeh then
                targetPed = peds[i]
                break
            end
        end
        assert_not_nil(targetPed)

        -- Ignore other category evictions
        triggerEvent("gtasa:onPoolEvictRequest", root, "peds", { survivorVeh })
        assert_true(isElement(survivorVeh))

        -- Evict targetVeh -> both targetVeh AND targetPed must be destroyed and slots released
        triggerEvent("gtasa:onPoolEvictRequest", root, "traffic", { targetVeh })
        assert_false(isElement(targetVeh))
        assert_false(isElement(targetPed))
        assert_true(isElement(survivorVeh))
        assert_eq(getActiveTrafficCount(), 3)
        assert_eq(env.countVehSlots(), 3)
        assert_eq(env.countPedSlots(), 3)
    end)

    it("resends gtasa:npcSyncState on onElementStartSync and validates syncer on requestWaypoints", function()
        installCoreAndNavMocks({ traffic_density = 1.0, nodeCount = 6, ringRadius = 140 })
        local p1 = mock.createPlayer("P1", "SER_1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("P2", "SER_2", { pos = { 2500, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        local ped = getElementsByType("ped")[1]
        mock.clearClientEvents()

        -- Syncer handoff to p2
        setElementSyncer(ped, p2)
        triggerEvent("onElementStartSync", ped, p2)

        local handoffEvts = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#handoffEvts, 1)
        assert_eq(handoffEvts[1].target, p2)
        assert_eq(handoffEvts[1].args[1].ped, ped)
        assert_eq(handoffEvts[1].args[1].mode, "cruise")
        assert_true(#handoffEvts[1].args[1].waypoints >= 3)

        -- Spoofed requestWaypoints from non-syncer p1 must be rejected
        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:traffic:requestWaypoints", resourceRoot, ped)
        assert_eq(#findClientEventsByName("gtasa:npcSyncState"), 0)

        -- Valid requestWaypoints from syncer p2 must refresh waypoints
        mock.triggerServerEvent(p2, "gtasa:traffic:requestWaypoints", resourceRoot, ped)
        local wpEvts = findClientEventsByName("gtasa:npcSyncState")
        assert_eq(#wpEvts, 1)
        assert_eq(wpEvts[1].target, p2)
        assert_true(#wpEvts[1].args[1].waypoints >= 3)
    end)

    it("cleans up all entities, slots, and timers on onResourceStop", function()
        local env = installCoreAndNavMocks({ traffic_density = 1.0, nodeCount = 5, ringRadius = 140 })
        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 5)
        triggerEvent("onResourceStop", resourceRoot, resource)

        assert_eq(getActiveTrafficCount(), 0)
        assert_eq(#getElementsByType("vehicle"), 0)
        assert_eq(#getElementsByType("ped"), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)

        -- Advancing time after stop must NOT spawn anything (timer killed)
        mock.advanceTime(5000)
        assert_eq(getActiveTrafficCount(), 0)
    end)

    it("cleans up paired ped and slots on external destroyElement and despawnTrafficEntity", function()
        local env = installCoreAndNavMocks({ traffic_density = 1.0, nodeCount = 2, ringRadius = 140 })
        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 2)
        local vehs = getElementsByType("vehicle")
        local veh1 = vehs[1]
        local veh2 = vehs[2]

        -- External destruction of veh1 must destroy its paired driver ped and release both slots
        destroyElement(veh1)
        assert_eq(getActiveTrafficCount(), 1)
        assert_eq(#getElementsByType("ped"), 1)
        assert_eq(env.countVehSlots(), 1)
        assert_eq(env.countPedSlots(), 1)

        -- Explicit export despawnTrafficEntity on veh2 removes remaining unit cleanly
        assert_true(despawnTrafficEntity(veh2))
        assert_false(despawnTrafficEntity(veh2))
        assert_eq(getActiveTrafficCount(), 0)
        assert_eq(#getElementsByType("ped"), 0)
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)
    end)

    it("M1: rejects spawn nodes < 55m from ANY player in multi-player cluster and rebinds coop clusters", function()
        -- Sub-case A: 2 players at (0,0) and (180,0) share centroid (90,0)
        local p1 = mock.createPlayer("P1", "SER_P1", { pos = { 0, 0, 13.5 } })
        local p2 = mock.createPlayer("P2", "SER_P2", { pos = { 180, 0, 13.5 } })
        local nodesById = {
            [1] = { id = 1, type = "vehicle", x = 10, y = 0, z = 13.5, speed = 1, neighbors = { 3 } },
            [2] = { id = 2, type = "vehicle", x = 170, y = 0, z = 13.5, speed = 1, neighbors = { 3 } },
            [3] = { id = 3, type = "vehicle", x = 90, y = 105, z = 13.5, speed = 1, neighbors = { 4 } },
            [4] = { id = 4, type = "vehicle", x = 90, y = -105, z = 13.5, speed = 1, neighbors = { 3 } },
            [5] = { id = 5, type = "vehicle", x = 90, y = 125, z = 13.5, speed = 1, neighbors = { 3 } },
            [6] = { id = 6, type = "vehicle", x = 90, y = -125, z = 13.5, speed = 1, neighbors = { 4 } },
        }
        local ordered = { nodesById[1], nodesById[2], nodesById[3], nodesById[4], nodesById[5], nodesById[6] }
        installCoreAndNavMocks({
            traffic_density = 1.0,
            nodesById = nodesById,
            orderedNodes = ordered,
        })
        -- Use centroid-updating cluster like real gtasa_core
        mock.registerExport("gtasa_core", "getSpatialClusters", function()
            local x1, y1, z1 = getElementPosition(p1)
            local x2, y2, z2 = getElementPosition(p2)
            return {
                {
                    id = "cluster_1",
                    cx = (x1 + x2) / 2,
                    cy = (y1 + y2) / 2,
                    cz = (z1 + z2) / 2,
                    players = {
                        { player = p1, x = x1, y = y1, z = z1 },
                        { player = p2, x = x2, y = y2, z = z2 },
                    },
                },
            }
        end)
        loadTrafficServer()
        mock.advanceTime(1000)

        local vehs = getElementsByType("vehicle")
        assert_eq(#vehs, 4)
        for i = 1, #vehs do
            local vx, vy = getElementPosition(vehs[i])
            local d1 = math.sqrt((vx - 0) ^ 2 + (vy - 0) ^ 2)
            local d2 = math.sqrt((vx - 180) ^ 2 + (vy - 0) ^ 2)
            assert_true(d1 >= 55, "vehicle spawned < 55m from P1: " .. tostring(d1))
            assert_true(d2 >= 55, "vehicle spawned < 55m from P2: " .. tostring(d2))
        end

        -- Sub-case B: coop cluster split (>200m) rebinds unit.clusterId in gtasa_core
        mock.reset()
        mock.installGlobals()
        local _, groveOrdered = buildRingGraph(2495, -1688, 40, 140)
        local _, sfOrdered = buildRingGraph(-2000, 500, 40, 140)
        local combinedById = {}
        local combinedOrdered = {}
        for i = 1, #groveOrdered do
            combinedById[groveOrdered[i].id] = groveOrdered[i]
            combinedOrdered[#combinedOrdered + 1] = groveOrdered[i]
        end
        for i = 1, #sfOrdered do
            local n = sfOrdered[i]
            n.id = 5000 + i
            n.neighbors = { 5000 + ((i % #sfOrdered) + 1), 5000 + (((i - 2) % #sfOrdered) + 1) }
            combinedById[n.id] = n
            combinedOrdered[#combinedOrdered + 1] = n
        end
        local gp1 = mock.createPlayer("GP1", "SER_GP1", { pos = { 2495, -1688, 13.5 } })
        mock.createPlayer("GP2", "SER_GP2", { pos = { 2500, -1688, 13.5 } })
        local env2 = installCoreAndNavMocks({
            traffic_density = 1.0,
            nodesById = combinedById,
            orderedNodes = combinedOrdered,
        })
        loadTrafficServer()
        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 35)

        -- GP1 teleports to SF (>200m away) -> cluster_1 is SF, cluster_2 is Grove
        setElementPosition(gp1, -2000, 500, 13.5)
        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 70)
        local allVehs = getElementsByType("vehicle")
        for i = 1, #allVehs do
            local v = allVehs[i]
            local vx, vy = getElementPosition(v)
            local dGrove = math.sqrt((vx - 2495) ^ 2 + (vy - (-1688)) ^ 2)
            if dGrove <= 195 then
                assert_eq(env2.poolVehSlots[v].clusterId, "cluster_2")
            else
                assert_eq(env2.poolVehSlots[v].clusterId, "cluster_1")
            end
        end
    end)

    it("M2: keeps occupied promoted vehicle alive and destroys abandoned promoted vehicle >195m", function()
        local nodesById = {
            [1] = { id = 1, type = "vehicle", x = 2645, y = -1688, z = 13.5, speed = 1, neighbors = { 2 } },
            [2] = { id = 2, type = "vehicle", x = 2685, y = -1688, z = 13.5, speed = 1, neighbors = { 1 } },
        }
        installCoreAndNavMocks({
            traffic_density = 1.0,
            angry_driver_chance = 0.0,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        setElementPosition(p1, 2645, -1688, 13.5)
        removePedFromVehicle(ped)
        warpPedIntoVehicle(p1, veh, 0)
        triggerEvent("onVehicleEnter", veh, p1, 0, ped)

        -- Occupied promoted vehicle remains alive across ticks
        mock.advanceTime(2000)
        assert_true(isElement(veh), "occupied promoted vehicle must stay alive")

        -- Player exits while nearby (<= 195m) -> still alive
        removePedFromVehicle(p1)
        mock.advanceTime(1000)
        assert_true(isElement(veh), "abandoned promoted vehicle within 195m must stay alive")

        -- Player moves > 195m away -> empty promoted vehicle must be destroyed on next tick
        setElementPosition(p1, 2950, -1688, 13.5)
        mock.advanceTime(1000)
        assert_false(isElement(veh), "abandoned promoted vehicle >195m must be destroyed")
    end)

    it("M3: counts active ex-drivers toward cluster quota and avoids createVehicle/createPed churn", function()
        -- 6x6 southern grid (off-FOV, dist in [65, 151]m, max pair dist 113m <= 195m) so all 35 units stay in range
        local nodesById = {}
        local ordered = {}
        local nid = 0
        for row = 1, 6 do
            for col = 1, 6 do
                nid = nid + 1
                local nx = 2495 + (col - 3.5) * 16
                local ny = -1688 - 65 - (row - 1) * 16
                local nextId = (nid % 36) + 1
                local prevId = ((nid - 2) % 36) + 1
                local node = {
                    id = nid,
                    type = "vehicle",
                    x = nx,
                    y = ny,
                    z = 13.5,
                    lanes = 2,
                    speed = 1,
                    flags = 0,
                    neighbors = { nextId, prevId },
                }
                nodesById[nid] = node
                ordered[nid] = node
            end
        end
        local env = installCoreAndNavMocks({
            traffic_density = 1.0,
            angry_driver_chance = 1.0,
            nodesById = nodesById,
            orderedNodes = ordered,
        })
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 35)
        assert_eq(env.countVehSlots(), 35)
        assert_eq(env.countPedSlots(), 35)

        -- Carjack 1 vehicle: 34 vehicles + 1 angry ex-driver (35 ped slots still reserved)
        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        local vx, vy, vz = getElementPosition(veh)
        setElementPosition(p1, vx, vy, vz)
        removePedFromVehicle(ped)
        warpPedIntoVehicle(p1, veh, 0)
        triggerEvent("onVehicleEnter", veh, p1, 0, ped)

        assert_eq(getActiveTrafficCount(), 34)
        assert_eq(env.countPedSlots(), 35)

        -- Spy on createVehicle / createPed across multiple ticks -> MUST be 0 calls (no churn)
        local origCreateVehicle = _G.createVehicle
        local origCreatePed = _G.createPed
        local createVehCalls = 0
        local createPedCalls = 0
        _G.createVehicle = function(...)
            createVehCalls = createVehCalls + 1
            return origCreateVehicle(...)
        end
        _G.createPed = function(...)
            createPedCalls = createPedCalls + 1
            return origCreatePed(...)
        end

        mock.advanceTime(3000)
        _G.createVehicle = origCreateVehicle
        _G.createPed = origCreatePed

        assert_eq(createVehCalls, 0, "must not call createVehicle when ex-driver holds 35th quota slot")
        assert_eq(createPedCalls, 0, "must not call createPed when ex-driver holds 35th quota slot")

        -- Also verify pool ceiling below MAX_TRAFFIC_PER_CLUSTER (e.g. maxPedSlots = 5) causes zero churn
        mock.reset()
        mock.installGlobals()
        local n2, o2 = buildRingGraph(2495, -1688, 20, 140)
        installCoreAndNavMocks({
            traffic_density = 1.0,
            maxVehSlots = 10,
            maxPedSlots = 5,
            nodesById = n2,
            orderedNodes = o2,
        })
        mock.createPlayer("CJ2", "SER_CJ2", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)
        assert_eq(getActiveTrafficCount(), 5)

        local origCreateVeh2 = _G.createVehicle
        local origCreatePed2 = _G.createPed
        local churnVehCalls = 0
        local churnPedCalls = 0
        _G.createVehicle = function(...)
            churnVehCalls = churnVehCalls + 1
            return origCreateVeh2(...)
        end
        _G.createPed = function(...)
            churnPedCalls = churnPedCalls + 1
            return origCreatePed2(...)
        end

        mock.advanceTime(3000)
        _G.createVehicle = origCreateVeh2
        _G.createPed = origCreatePed2

        assert_eq(churnVehCalls, 0, "must check getPoolUsage and skip createVehicle when ped pool is at max")
        assert_eq(churnPedCalls, 0, "must check getPoolUsage and skip createPed when ped pool is at max")
    end)

    it("T5: spawns vehicle shifted to right lane and validates gtasa:traffic:reportStuck with 10s probe", function()
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2495, y = -1838, z = 13.5,
                lanes = 1, edgeLanes = 1, oneWay = false, speed = 1, flags = 0, neighbors = { 2 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2495, y = -1798, z = 13.5,
                lanes = 1, edgeLanes = 1, oneWay = false, speed = 1, flags = 0, neighbors = { 1 },
            },
        }
        local env = installCoreAndNavMocks({
            traffic_density = 1.0,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        local p1 = mock.createPlayer("Syncer", "SER_S1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("Other", "SER_S2", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 1)
        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        assert_true(isTrafficVehicle(veh))

        -- Node 1 (2495, -1838) -> Node 2 (2495, -1798) is due North; 1-lane two-way right offset = +2.25m East
        local vx, vy = getElementPosition(veh)
        assert_near(vx, 2495 + 2.25, 1e-3)
        assert_near(vy, -1838, 1e-3)

        -- Set p1 as syncer of vehicle (even if ped syncer is nil) at 100m distance (<= 120m)
        setElementSyncer(veh, p1)
        setElementPosition(p1, 2495, -1938, 13.5)

        -- 1) Non-syncer p2 reportStuck must be rejected (no probe created)
        mock.triggerServerEvent(p2, "gtasa:traffic:reportStuck", resourceRoot, ped)
        assert_true(isElement(veh))

        -- 2) Player passenger in seat 1 -> reportStuck MUST be rejected (protects passenger player!)
        warpPedIntoVehicle(p2, veh, 1)
        mock.triggerServerEvent(p1, "gtasa:traffic:reportStuck", resourceRoot, ped)
        removePedFromVehicle(p2)

        -- 3) Distance > 120m -> rejected
        setElementPosition(p1, 2495, -1970, 13.5) -- > 130m away
        mock.triggerServerEvent(p1, "gtasa:traffic:reportStuck", resourceRoot, ped)
        setElementPosition(p1, 2495, -1938, 13.5) -- back to 100m

        -- 4) First valid reportStuck records server probe and does NOT despawn yet
        mock.triggerServerEvent(p1, "gtasa:traffic:reportStuck", resourceRoot, ped)
        assert_true(isElement(veh), "1st reportStuck must only record probe, not despawn")

        -- 5) Second report after 5000ms (< 10000ms) -> still alive
        mock.advanceTime(5000)
        mock.triggerServerEvent(p1, "gtasa:traffic:reportStuck", resourceRoot, ped)
        assert_true(isElement(veh), "reportStuck before 10s probe window must not despawn")

        -- 6) If vehicle moves >= 4.0m on server before 10s, probe resets and does NOT despawn at 10s!
        setElementPosition(veh, vx, vy + 5.0, 13.5)
        mock.advanceTime(5500)
        mock.triggerServerEvent(p1, "gtasa:traffic:reportStuck", resourceRoot, ped)
        assert_true(isElement(veh), "movement >= 4m must reset stuckProbe instead of despawning")

        -- 7) Now stays still (< 4.0m) for >= 10000ms -> corroborated reportStuck despawns unit & releases slots
        mock.advanceTime(10500)
        mock.triggerServerEvent(p1, "gtasa:traffic:reportStuck", resourceRoot, ped)
        assert_false(isElement(veh), "corroborated 10s stuck vehicle must be despawned")
        assert_false(isElement(ped), "paired ped must be despawned")
        assert_eq(env.countVehSlots(), 0)
        assert_eq(env.countPedSlots(), 0)
    end)

    it("R1: preserves traffic vehicle in promotedVehicles on despawnUnit when a player is passenger", function()
        local nodesById = {
            [910] = {
                id = 910, type = "vehicle", x = 2495, y = -1838, z = 13.5,
                lanes = 1, edgeLanes = 1, oneWay = false, speed = 1, flags = 0, neighbors = { 911 },
            },
            [911] = {
                id = 911, type = "vehicle", x = 2495, y = -1790, z = 13.5,
                lanes = 1, edgeLanes = 1, oneWay = false, speed = 1, flags = 0, neighbors = { 910 },
            },
        }
        installCoreAndNavMocks({
            traffic_density = 0.05,
            nodesById = nodesById,
            orderedNodes = { nodesById[910] },
        })
        local p1 = mock.createPlayer("DriverFriend", "SER_DF", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("Passenger", "SER_PAX", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()

        mock.advanceTime(1000)
        local veh = getElementsByType("vehicle")[1]
        local ped = getElementsByType("ped")[1]
        assert_not_nil(veh)
        assert_not_nil(ped)

        -- Player p2 enters passenger seat (seat 1): vehicle stays a traffic unit
        warpPedIntoVehicle(p2, veh, 1)
        triggerEvent("onVehicleEnter", veh, p2, 1)
        assert_true(isTrafficVehicle(veh))

        -- Pool eviction triggers despawnUnit: ped is destroyed, but vehicle MUST survive with p2 inside!
        triggerEvent("gtasa:onPoolEvictRequest", root, "traffic", { veh })
        assert_false(isElement(ped), "NPC driver ped must be despawned on pool eviction")
        assert_true(isElement(veh), "vehicle with player passenger MUST NOT be destroyed on despawnUnit")
        assert_false(isTrafficVehicle(veh), "preserved vehicle must be unlinked from active trafficVehicles")

        -- Once p2 leaves and all players move > 195m away, promoted cleanup destroys the abandoned vehicle
        removePedFromVehicle(p2)
        setElementPosition(p1, 2495, -2150, 13.5)
        setElementPosition(p2, 2495, -2150, 13.5)
        mock.advanceTime(1000)
        assert_false(isElement(veh), "abandoned preserved vehicle >195m away must be cleaned up")
    end)

    it("spawns traffic driver peds with 70 HP", function()
        installCoreAndNavMocks({ traffic_density = 1.0, nodeCount = 4, ringRadius = 140 })
        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        local peds = getElementsByType("ped")
        assert_true(#peds >= 1)
        for i = 1, #peds do
            assert_eq(getElementHealth(peds[i]), 70)
        end
    end)

    it("P2: spawns civilian traffic on flags==0 nodes when available and forwards excludeEmergency opts", function()
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2630, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 1, neighbors = { 3 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2650, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 3 },
            },
            [3] = {
                id = 3, type = "vehicle", x = 2690, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 2 },
            },
        }
        installCoreAndNavMocks({
            traffic_density = 0.05,
            nodesById = nodesById,
            orderedNodes = { nodesById[1], nodesById[2] },
        })
        local seenGetNextOpts = {}
        mock.registerExport("gtasa_nav", "getNextNode", function(_nodeType, curId, prevId, _heading, opts)
            seenGetNextOpts[#seenGetNextOpts + 1] = opts
            local cur = nodesById[curId]
            if not cur or not cur.neighbors then
                return nil
            end
            for i = 1, #cur.neighbors do
                local nid = cur.neighbors[i]
                if nid ~= prevId and nodesById[nid] then
                    return nodesById[nid]
                end
            end
            return nodesById[cur.neighbors[1]]
        end)

        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 1)
        local veh = getElementsByType("vehicle")[1]
        local vx, _ = getElementPosition(veh)
        -- Must spawn at node 2 (x = 2650, flags = 0), NOT node 1 (x = 2630, flags = 1)
        assert_near(vx, 2650, 3.0)
        assert_true(#seenGetNextOpts >= 1)
        assert_true(type(seenGetNextOpts[1]) == "table" and seenGetNextOpts[1].excludeEmergency == true)
    end)

    it("S1: spawnTrafficUnit applies uphill pitch rotX>0, elevated Z, rolling velocity, and camera FOV", function()
        local nodesById = {
            [1] = {
                id = 1, type = "vehicle", x = 2645, y = -1688, z = 10.0,
                lanes = 2, edgeLanes = 2, oneWay = false, speed = 1, flags = 0, neighbors = { 2 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2665, y = -1688, z = 12.0,
                lanes = 2, edgeLanes = 2, oneWay = false, speed = 1, flags = 0, neighbors = { 1 },
            },
        }
        installCoreAndNavMocks({
            traffic_density = 0.05,
            nodesById = nodesById,
            orderedNodes = { nodesById[1] },
        })
        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 1)
        local veh = getElementsByType("vehicle")[1]
        local _, _, vz = getElementPosition(veh)
        local rx, ry, rz = getElementRotation(veh)
        local velX, velY, velZ = getElementVelocity(veh)

        -- Uphill +2.0m over 20m -> positive rotX ~ 5.71 deg, elevated Z = 10.0 + 1.25 + 0.50 = 11.75
        assert_true(rx > 0, "uphill road must spawn vehicle with positive rotX pitch")
        assert_near(rx, math.deg(math.atan2(2.0, 20.0)), 0.1)
        assert_near(ry, 0, 1e-4)
        assert_near(rz, 270, 1.0)
        assert_true(vz >= 10.0 + 1.25, "spawn Z must include at least 1.25m offset")
        assert_near(vz, 11.75, 1e-3)

        -- Rolling start along Eastbound uphill (+X, +Z) at 36 km/h (0.20 GTA units)
        assert_true(velX > 0.15, "rolling start must set forward velocity along heading")
        assert_near(velY, 0, 0.02)
        assert_true(velZ > 0.01, "rolling start uphill must include positive Z velocity component")

        -- Camera yaw FOV test: player looks East (+1, 0) via gtasa:traffic:updateCameraYaw
        mock.reset()
        mock.installGlobals()
        local fovNodes = {
            [1] = {
                id = 1, type = "vehicle", x = 2585, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 3 },
            },
            [2] = {
                id = 2, type = "vehicle", x = 2405, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 4 },
            },
            [3] = {
                id = 3, type = "vehicle", x = 2625, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 1 },
            },
            [4] = {
                id = 4, type = "vehicle", x = 2365, y = -1688, z = 13.5,
                lanes = 2, speed = 1, flags = 0, neighbors = { 2 },
            },
        }
        installCoreAndNavMocks({
            traffic_density = 0.03,
            nodesById = fovNodes,
            orderedNodes = { fovNodes[1], fovNodes[2] },
        })
        local pCam = mock.createPlayer("CamP", "SER_CAM", { pos = { 2495, -1688, 13.5 } })
        loadTrafficServer()
        mock.triggerServerEvent(pCam, "gtasa:traffic:updateCameraYaw", resourceRoot, 1.0, 0.0)
        -- Immediate rapid update (< 200ms) attempting to flip to West must be rate-limited & ignored
        mock.triggerServerEvent(pCam, "gtasa:traffic:updateCameraYaw", resourceRoot, -1.0, 0.0)
        mock.advanceTime(1000)

        assert_eq(getActiveTrafficCount(), 1)
        local spawnedVeh = getElementsByType("vehicle")[1]
        local svx = getElementPosition(spawnedVeh)
        -- East node (2585) is in frontal cone at 90m (<115m), so server MUST pick West node (2405) behind camera!
        assert_near(svx, 2405, 4.0)
    end)

    it("T1: trafficTick queries near (55..115) & far (115..165) rings so frontal horizon spawns",
        function()
            local nodesById = {}
            local ordered = {}
            -- 80 dense near nodes at 65..100m (mostly South/rear/flanks) -> would starve single-ring limit=64!
            for i = 1, 80 do
                local angle = math.pi + ((i - 1) / 80) * math.pi -- South half-circle (behind North-facing player)
                local r = 65 + (i % 7) * 5
                local node = {
                    id = i,
                    type = "vehicle",
                    x = 2495 + math.cos(angle) * r,
                    y = -1688 + math.sin(angle) * r,
                    z = 13.5,
                    lanes = 2,
                    speed = 1,
                    flags = 0,
                    neighbors = { ((i % 80) + 1) },
                }
                nodesById[i] = node
                ordered[#ordered + 1] = node
            end
            -- 4 frontal horizon nodes straight ahead North at 130..155m (inside 115..165m far ring)
            for j = 1, 4 do
                local id = 200 + j
                local node = {
                    id = id,
                    type = "vehicle",
                    x = 2495 + (j - 2.5) * 20,
                    y = -1688 + 140,
                    z = 13.5,
                    lanes = 2,
                    speed = 1,
                    flags = 0,
                    neighbors = { 200 + ((j % 4) + 1) },
                }
                nodesById[id] = node
                ordered[#ordered + 1] = node
            end

            local env = installCoreAndNavMocks({
                traffic_density = 0.25, -- target = 9
                nodesById = nodesById,
                orderedNodes = ordered,
            })
            local p1 = mock.createPlayer("HorizonP", "SER_HP", { pos = { 2495, -1688, 13.5 } })
            loadTrafficServer()
            -- Face North (0, 1)
            mock.triggerServerEvent(p1, "gtasa:traffic:updateCameraYaw", resourceRoot, 0.0, 1.0)
            mock.advanceTime(1000)

            assert_eq(#env.ringCalls, 2, "trafficTick must issue exactly two ring queries per cluster")
            assert_eq(env.ringCalls[1].minR, 55)
            assert_eq(env.ringCalls[1].maxR, 115)
            assert_eq(env.ringCalls[1].limit, 64)
            assert_eq(env.ringCalls[2].minR, 115)
            assert_eq(env.ringCalls[2].maxR, 165)
            assert_eq(env.ringCalls[2].limit, 64)

            local frontalCount = 0
            local nearOffFovCount = 0
            local vehs = getElementsByType("vehicle")
            assert_eq(#vehs, 9)
            for i = 1, #vehs do
                local vx, vy = getElementPosition(vehs[i])
                local d = math.sqrt((vx - 2495) ^ 2 + (vy - (-1688)) ^ 2)
                if d >= 115 and vy > -1688 + 100 then
                    frontalCount = frontalCount + 1
                elseif d >= 55 and d <= 115 then
                    nearOffFovCount = nearOffFovCount + 1
                end
            end
            assert_true(frontalCount >= 2, "frontal horizon (115..165m) must spawn even with 80 dense near nodes")
            assert_true(nearOffFovCount >= 2, "near off-frustum (55..115m) must also spawn alongside horizon")
        end
    )
end)

-- ============================================================================
-- 4. Client Syncer Controller (c_traffic_sync.lua)
-- ============================================================================
describe("gtasa_traffic :: client c_traffic_sync", function()
    local controls
    local analogControls
    local losHit
    local syncerMap

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        controls = {}
        analogControls = {}
        losHit = false
        syncerMap = {}

        -- Client-side API shims for c_traffic_sync.lua
        _G.isElementSyncer = function(el)
            return syncerMap[el] == true
        end
        _G.setPedControlState = function(ped, ctrl, state)
            controls[ped] = controls[ped] or {}
            controls[ped][ctrl] = state
            return true
        end
        _G.setPedAnalogControlState = function(ped, ctrl, val)
            analogControls[ped] = analogControls[ped] or {}
            analogControls[ped][ctrl] = val
            return true
        end
        _G.processLineOfSight = function()
            return losHit
        end

        -- Register server event so client triggerServerEvent is recorded
        addEvent("gtasa:traffic:requestWaypoints", true)
        addEvent("gtasa:traffic:reportStuck", true)
        addEvent("gtasa:traffic:updateCameraYaw", true)

        loadDataModule()
        dofile(CLIENT_PATH)
    end)

    it("ignores non-synced peds and drives synced peds with obstacle braking and waypoint refresh", function()
        local veh = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(ped, veh, 0)
        setElementVelocity(veh, 0, 0.1, 0) -- ~18 km/h North

        local payload = {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, x = -40, y = 40, z = 10, speed = 1 }, -- Left-front (45 deg)
                { id = 2, x = -80, y = 40, z = 10, speed = 1 },
            },
        }
        triggerEvent("gtasa:npcSyncState", resourceRoot, payload)

        -- Not syncer -> must NOT touch controls
        syncerMap[ped] = false
        mock.advanceTime(100)
        assert_nil(analogControls[ped])

        -- Become syncer -> steers left and accelerates
        syncerMap[ped] = true
        mock.advanceTime(100)
        assert_not_nil(analogControls[ped])
        assert_true((analogControls[ped].vehicle_left or 0) > 0, "must steer left toward (-40, 40)")
        assert_true((analogControls[ped].accelerate or 0) > 0, "must accelerate toward target speed")

        -- Near penultimate waypoint (within 2 waypoints) -> requests waypoint refresh
        local srvEvts = mock.getServerEvents()
        assert_true(#srvEvts >= 1 and srvEvts[1].name == "gtasa:traffic:requestWaypoints")

        -- Obstacle ahead -> must brake and stop accelerating
        losHit = true
        mock.advanceTime(100)
        assert_eq(analogControls[ped].accelerate, 0)
        assert_true((analogControls[ped].brake_reverse or 0) > 0)
    end)

    it("executes fight_melee and flee states on foot for synced ex-drivers", function()
        local ped = createPed(7, 0, 0, 10, 0)
        local target = mock.createPlayer("Victim", "SER_V", { pos = { 0, 1.5, 10 } })
        syncerMap[ped] = true

        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            mode = "fight_melee",
            target = target,
            waypoints = {},
        })
        mock.advanceTime(150)
        assert_true(controls[ped] ~= nil and controls[ped].fire == true, "should punch target within melee range")

        -- Switch to flee away from threat at (0, 10) -> should head South (180 deg) and sprint
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            mode = "flee",
            threatX = 0,
            threatY = 10,
            waypoints = {},
        })
        mock.advanceTime(150)
        assert_true(controls[ped].forwards == true)
        assert_true(controls[ped].sprint == true)
        assert_false(controls[ped].fire)
        local _, _, rz = getElementRotation(ped)
        assert_near(rz, 180, 1.0)
    end)

    it("B1: enables checkBuildings with +0.35*Up low ray, filters ground normalZ>=0.75 only on terrain", function()
        local losCalls = {}
        local mockHitElem = nil
        local mockNormalZ = 0.0
        _G.processLineOfSight = function(
            sx, sy, sz, ex, ey, ez,
            chkBld, chkVeh, chkPlr, chkObj,
            chkDum, seeThru, ignCam, shootThru, ignEl
        )
            if chkVeh == false and chkPlr == false then
                return false
            end
            table.insert(losCalls, {
                sx = sx, sy = sy, sz = sz,
                ex = ex, ey = ey, ez = ez,
                checkBuildings = chkBld,
                checkVehicles = chkVeh,
                checkPlayers = chkPlr,
                checkObjects = chkObj,
                checkDummies = chkDum,
                seeThroughStuff = seeThru,
                ignoreSomeObjectsForCamera = ignCam,
                shootThroughStuff = shootThru,
                ignoredElement = ignEl,
            })
            if not losHit then
                return false
            end
            return true, ex, ey, ez, mockHitElem, 0, 0, mockNormalZ
        end

        local veh = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(ped, veh, 0)
        syncerMap[ped] = true

        -- Mock getElementMatrix for an uphill SF ramp (Forward: {0, 0.8, 0.6}, Up: {0, -0.6, 0.8})
        _G.getElementMatrix = function(el)
            if el == veh then
                return {
                    { 1, 0, 0, 0 },
                    { 0, 0.8, 0.6, 0 },
                    { 0, -0.6, 0.8, 0 },
                    { 0, 0, 10, 1 },
                }
            end
            return false
        end

        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, x = 0, y = 50, z = 10, speed = 1 },
            },
        })

        -- 1) Terrain slope hit (hitElem == nil, normalZ = 0.80 >= 0.75) -> ignored, keeps accelerating!
        setElementVelocity(veh, 0, 0.05, 0) -- 9 km/h
        losHit = true
        mockHitElem = nil
        mockNormalZ = 0.80
        mock.advanceTime(150)

        assert_true(#losCalls >= 3)
        local centerCall = losCalls[1]
        assert_true(centerCall.checkBuildings, "checkBuildings must be true to detect walls and barriers")
        assert_true(centerCall.checkVehicles)
        assert_true(centerCall.checkPlayers)
        assert_true(centerCall.checkObjects)
        assert_eq(centerCall.ignoredElement, veh)
        -- Base Z = 10 + 0.35 * 0.8 = 10.28; startZ = 10.28 + 2.8 * 0.6 = 11.96 (no +0.06 pitch bias!)
        assert_near(centerCall.sz, 10 + (0.35 * 0.8) + (2.8 * 0.6), 1e-3)
        assert_true(centerCall.ez > centerCall.sz, "forward ray follows matrix forward pitch")
        assert_true((analogControls[ped].accelerate or 0) > 0, "slope terrain with normalZ>=0.75 must be ignored")

        -- 2) Vehicle hit even with high normalZ (0.95 on hood/roof) -> MUST NOT be ignored!
        local otherVeh = createVehicle(411, 0, 8, 10, 0, 0, 0)
        local otherDriver = createPed(14, 0, 8, 10, 0)
        warpPedIntoVehicle(otherDriver, otherVeh, 0)
        setElementVelocity(otherVeh, 0, 0.05, 0)
        mockHitElem = otherVeh
        mockNormalZ = 0.95
        mock.advanceTime(150)
        assert_eq(analogControls[ped].accelerate, 0, "vehicle hit with normalZ=0.95 must NOT be ignored")
        assert_true((analogControls[ped].brake_reverse or 0) > 0)
        assert_false(controls[ped].handbrake)

        -- 3) Stopped / nearly stopped (<= 3 km/h) with wall ahead -> brake_reverse == 0, handbrake == true
        mockHitElem = nil
        mockNormalZ = 0.0
        setElementVelocity(veh, 0, 0.01, 0) -- 1.8 km/h (<= 3)
        mock.advanceTime(150)
        assert_eq(analogControls[ped].accelerate, 0)
        assert_eq(analogControls[ped].brake_reverse, 0, "must NEVER engage brake_reverse when speedKmh <= 3")
        assert_true(controls[ped].handbrake, "must hold handbrake when stopped for obstacle")
    end)

    it("T5: stops at red lights, contours abandoned cars, and reports hard-stuck", function()
        local veh = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(ped, veh, 0)
        syncerMap[ped] = true
        _G.localPlayer = mock.createPlayer("Local", "SER_LOC", { pos = { 0, -100, 10 } }) -- 100m away (> 45m)

        -- 1) Traffic light N-S (tl = 1) at 12m distance with red lightState = 2 -> stops and freezes stuck/anchor
        setTrafficLightState(2)
        setElementVelocity(veh, 0, 0, 0)
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 12, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 1 },
                { id = 2, nodeId = 2, x = 0, y = 50, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
            },
        })

        -- Advance 12 seconds at red light -> must hold handbrake, NEVER reverse, NEVER fire reportStuck!
        for _ = 1, 80 do
            mock.advanceTime(150)
        end
        assert_eq(analogControls[ped].accelerate, 0)
        assert_eq(analogControls[ped].brake_reverse, 0)
        assert_true(controls[ped].handbrake)
        local stuckEvtsAtLight = {}
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:traffic:reportStuck" then
                stuckEvtsAtLight[#stuckEvtsAtLight + 1] = ev
            end
        end
        assert_eq(#stuckEvtsAtLight, 0, "waiting at red traffic light must never trigger reportStuck")

        -- Light turns green (state 0) -> vehicle accelerates immediately
        setTrafficLightState(0)
        mock.advanceTime(150)
        assert_true((analogControls[ped].accelerate or 0) > 0, "must accelerate when N-S light turns green")

        -- 2) Abandoned vehicle (no driver in seat 0) in center ray only -> classified as "object", contours on 1 lane
        local abandonedVeh = createVehicle(401, 0, 8, 10, 0, 0, 0)
        local rayIdx = 0
        _G.processLineOfSight = function(_sx, _sy, _sz, ex, ey, ez, _cb, cv, cp)
            if cv == false and cp == false then
                return false
            end
            rayIdx = (rayIdx % 3) + 1
            if rayIdx == 1 then
                -- Center ray hits abandoned car
                return true, ex, ey, ez, abandonedVeh, 0, -1, 0
            end
            return false
        end
        setElementVelocity(veh, 0, 0.1, 0) -- 18 km/h
        mock.advanceTime(150)
        assert_true(
            (analogControls[ped].vehicle_left or 0) > 0.5 or (analogControls[ped].vehicle_right or 0) > 0.5,
            "abandoned vehicle without driver must be contoured as object even on 1-lane road"
        )

        -- 3) Hard-stuck against wall for >= 10s while > 45m from localPlayer -> alternates reverse & sends reportStuck
        _G.processLineOfSight = function(_sx, _sy, _sz, ex, ey, ez)
            return true, ex, ey, ez, nil, 0, -1, 0
        end
        setElementVelocity(veh, 0, 0, 0)
        mock.clearServerEvents()
        for _ = 1, 70 do
            mock.advanceTime(150)
        end
        local reportCount = 0
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:traffic:reportStuck" then
                reportCount = reportCount + 1
            end
        end
        assert_true(reportCount >= 1, "must reportStuck to server after >= 10s trapped within 4m")
    end)

    it("steers around obstacles using 3-ray feelers and reverses out when stuck >= 2.2s", function()
        local Data = dofile(TRAFFIC_DIR .. "shared/g_traffic_data.lua")

        -- Center blocked, left clear, right blocked -> swerve left (+0.85) at reduced speed
        local leftAvoid = Data.computeObstacleAvoidance(0, 60, true, false, true, 30, 0, false, 0)
        assert_eq(leftAvoid.mode, "avoid")
        assert_true(leftAvoid.steer > 0.5)
        assert_true(leftAvoid.targetKmh <= 28.0)

        -- Center blocked, left blocked, right clear -> swerve right (-0.85)
        local rightAvoid = Data.computeObstacleAvoidance(0, 60, true, true, false, 30, 0, false, 0)
        assert_eq(rightAvoid.mode, "avoid")
        assert_true(rightAvoid.steer < -0.5)
        assert_true(rightAvoid.targetKmh <= 28.0)

        -- All 3 blocked & moving -> brake; once stuck >= 2200ms at low speed -> reverse recovery
        local brakeDec = Data.computeObstacleAvoidance(0, 60, true, true, true, 20, 500, false, 0)
        assert_eq(brakeDec.mode, "brake")
        assert_false(brakeDec.startReverse)

        local revDec = Data.computeObstacleAvoidance(0, 60, true, true, true, 0.5, 2300, false, 0)
        assert_eq(revDec.mode, "reverse")
        assert_true(revDec.startReverse)
        assert_true(math.abs(revDec.reverseSteer) > 0.5)
    end)

    it("staggers ex-driver fight_melee for 750ms on hit and enforces 700ms punch cooldown without rot snap", function()
        local ped = createPed(7, 0, 0, 10, 0)
        setElementHealth(ped, 70)
        local target = mock.createPlayer("Victim", "SER_V", { pos = { 0, 1.0, 10 } })
        syncerMap[ped] = true

        local setElemRotCalls = 0
        local origSetElemRot = _G.setElementRotation
        _G.setElementRotation = function(el, rx, ry, rz)
            if el == ped then
                setElemRotCalls = setElemRotCalls + 1
            end
            return origSetElemRot(el, rx, ry, rz)
        end

        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            mode = "fight_melee",
            target = target,
            waypoints = {},
        })

        -- Tick 1 (t=100): immediate first punch + single initial rotation
        mock.advanceTime(150)
        assert_true(controls[ped].fire)
        assert_eq(setElemRotCalls, 1)

        -- Ticks before the 700ms cooldown expires: fire false, no rotation snap.
        for _ = 1, 4 do
            mock.advanceTime(150)
            assert_false(controls[ped].fire)
            assert_eq(setElemRotCalls, 1)
        end

        -- The next tick after the 700ms cooldown: second punch fires without rotation snap
        mock.advanceTime(150)
        assert_true(controls[ped].fire)
        assert_eq(setElemRotCalls, 1)

        -- Hit triggers a 750ms stagger.
        setElementPosition(target, 0, 6.0, 10)
        triggerEvent("onClientPedDamage", ped, target, 0, 3, 15)

        -- Keep the next four ticks inside the stagger window.
        for _ = 1, 4 do
            mock.advanceTime(150)
            assert_false(controls[ped].fire)
            assert_false(controls[ped].forwards)
            assert_false(controls[ped].sprint)
            assert_eq(setElemRotCalls, 1)
        end

        -- Move the target back into range before the stagger expires.
        setElementPosition(target, 0, 1.0, 10)
        mock.advanceTime(150)
        assert_true(controls[ped].fire)
        assert_eq(setElemRotCalls, 1)

        -- Fallback health drop without onClientPedDamage triggers another 750ms stagger.
        setElementPosition(target, 0, 6.0, 10)
        setElementHealth(ped, 45)
        for _ = 1, 4 do
            mock.advanceTime(150) -- remains within the 750ms stagger window
            assert_false(controls[ped].fire)
            assert_false(controls[ped].forwards)
        end

        -- At the next sync tick after the stagger: resumes combat.
        setElementPosition(target, 0, 1.0, 10)
        mock.advanceTime(300)
        assert_true(controls[ped].fire)
    end)

    it("P2: recovery skips red light/queue, triggers on >2s static block, caps at 2, and cleans up", function()
        -- Helper to count processLineOfSight calls grouped by ignoredElement (vehicle) per tick
        local raysByVeh = {}
        local rayHandler = nil
        _G.processLineOfSight = function(sx, sy, sz, ex, ey, ez, cb, cv, cp, co, cd, st, ic, sht, ignEl)
            if cv == false and cp == false then
                return false
            end
            if ignEl ~= nil then
                raysByVeh[ignEl] = (raysByVeh[ignEl] or 0) + 1
            end
            if rayHandler then
                return rayHandler(sx, sy, sz, ex, ey, ez, ignEl, cb, cv, cp, co, cd, st, ic, sht)
            end
            return false
        end

        -- 1) Red light + red-light queue: Car A stopped at red light, Car B queued behind Car A
        local vehA = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local pedA = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(pedA, vehA, 0)
        syncerMap[pedA] = true

        local vehB = createVehicle(405, 0, -10, 10, 0, 0, 0)
        local pedB = createPed(14, 0, -10, 10, 0)
        warpPedIntoVehicle(pedB, vehB, 0)
        syncerMap[pedB] = true

        setTrafficLightState(2) -- N-S red
        setElementVelocity(vehA, 0, 0, 0)
        setElementVelocity(vehB, 0, 0, 0)
        rayHandler = function(_sx, _sy, _sz, ex, ey, ez, ignEl)
            if ignEl == vehB then
                -- Center ray of Car B hits Car A stopped at the light
                return true, ex, ey, ez, vehA, 0, -1, 0
            end
            return false
        end

        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = pedA,
            vehicle = vehA,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 12, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 1 },
                { id = 2, nodeId = 2, x = 0, y = 50, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
            },
        })
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = pedB,
            vehicle = vehB,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 12, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 1 },
                { id = 2, nodeId = 2, x = 0, y = 50, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
            },
        })

        -- Wait 6s (40 ticks) at red light -> NEITHER Car A nor queued Car B activates 5-ray recovery or reverses
        for _ = 1, 40 do
            raysByVeh = {}
            mock.advanceTime(150)
            assert_true((raysByVeh[vehA] or 0) == 0, "car stopped at red light must not cast recovery rays")
            assert_true(
                (raysByVeh[vehB] or 0) <= 3,
                "car queued behind red light must stay on <=3 rays, never 5-ray recovery"
            )
        end
        assert_eq(analogControls[pedA].brake_reverse, 0)
        assert_true(controls[pedA].handbrake)
        assert_eq(analogControls[pedB].brake_reverse, 0, "queued car at red light must never reverse")
        assert_true(controls[pedB].handbrake)

        -- Destroy Car A & B cleanly before next scenario
        destroyElement(pedA)
        destroyElement(vehA)
        destroyElement(pedB)
        destroyElement(vehB)

        -- 2) Static obstacle block > 2000ms + Hard Cap of 2 concurrent recovery vehicles + syncer loss cleanup
        setTrafficLightState(0) -- green
        local v1 = createVehicle(405, 100, 0, 10, 0, 0, 0)
        local p1 = createPed(7, 100, 0, 10, 0)
        warpPedIntoVehicle(p1, v1, 0)
        syncerMap[p1] = true

        local v2 = createVehicle(405, 200, 0, 10, 0, 0, 0)
        local p2 = createPed(7, 200, 0, 10, 0)
        warpPedIntoVehicle(p2, v2, 0)
        syncerMap[p2] = true

        local v3 = createVehicle(405, 300, 0, 10, 0, 0, 0)
        local p3 = createPed(7, 300, 0, 10, 0)
        warpPedIntoVehicle(p3, v3, 0)
        syncerMap[p3] = true

        setElementVelocity(v1, 0, 0, 0)
        setElementVelocity(v2, 0, 0, 0)
        setElementVelocity(v3, 0, 0, 0)

        -- Static wall hit 4m ahead on frontal rays; rear ray (ey < sy) is clear
        rayHandler = function(sx, sy, _sz, _ex, ey, ez)
            if ey < sy then
                return false -- rear clear
            end
            return true, sx, sy + 2.0, ez, nil, 0, -1, 0
        end

        local function sendCruise(ped, veh, x)
            triggerEvent("gtasa:npcSyncState", resourceRoot, {
                ped = ped,
                vehicle = veh,
                mode = "cruise",
                waypoints = {
                    { id = 1, nodeId = 1, x = x, y = 60, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
                },
            })
        end
        sendCruise(p1, v1, 100)
        sendCruise(p2, v2, 200)
        sendCruise(p3, v3, 300)

        -- After 10 ticks (1500ms < 2000ms): NO vehicle should have 5-ray recovery active
        for _ = 1, 10 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true((raysByVeh[v1] or 0) <= 3, "v1 must not enter 5-ray recovery before 2000ms")
        assert_true((raysByVeh[v2] or 0) <= 3, "v2 must not enter 5-ray recovery before 2000ms")
        assert_true((raysByVeh[v3] or 0) <= 3, "v3 must not enter 5-ray recovery before 2000ms")

        -- Past 2000ms (6 ticks = 900ms, total 2400ms): EXACTLY 2 cars in 5-ray recovery, 3rd stays <= 3
        for _ = 1, 6 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        local recoveringCount = 0
        local recoveringPeds = {}
        local nonRecoveringVeh = nil
        local pairsList = { { p1, v1 }, { p2, v2 }, { p3, v3 } }
        for i = 1, #pairsList do
            local pr = pairsList[i]
            local count = raysByVeh[pr[2]] or 0
            if count >= 5 then
                recoveringCount = recoveringCount + 1
                recoveringPeds[#recoveringPeds + 1] = pr[1]
            else
                nonRecoveringVeh = pr[2]
            end
        end
        assert_eq(recoveringCount, 2, "MAX_CONCURRENT_RECOVERY must cap simultaneous recovering vehicles at 2")
        assert_not_nil(nonRecoveringVeh)
        assert_true(
            (raysByVeh[nonRecoveringVeh] or 0) <= 3,
            "3rd vehicle must remain on <=3 ray mode while cap is full"
        )

        -- Lose syncer on one recovering ped -> frees its recovery slot so the 3rd vehicle can enter recovery!
        syncerMap[recoveringPeds[1]] = false
        raysByVeh = {}
        mock.advanceTime(150)
        assert_true(
            (raysByVeh[nonRecoveringVeh] or 0) >= 5,
            "3rd vehicle must acquire freed recovery slot after syncer loss cleanup"
        )

        -- Rear obstacle < 2.0m during reverse aborts reverse immediately into forward recovery
        local nonRecoveringPed = nil
        for i = 1, #pairsList do
            if pairsList[i][2] == nonRecoveringVeh then
                nonRecoveringPed = pairsList[i][1]
                break
            end
        end
        rayHandler = function(sx, sy, _sz, _ex, ey, ez)
            if ey < sy then
                return true, sx, sy - 1.0, ez, nil, 0, 1, 0 -- rear wall 1m behind bumper (< 2.0m)
            end
            return true, sx, sy + 2.0, ez, nil, 0, -1, 0
        end
        mock.advanceTime(150)
        assert_true(
            (analogControls[nonRecoveringPed].accelerate or 0) > 0,
            "rear obstacle <2.0m must abort recovery reverse into forward phase"
        )

        -- Displacing a recovering vehicle >= 8.0m with clear front exits recovery back to <= 3 rays
        rayHandler = function()
            return false
        end
        local nrx, _, nrz = getElementPosition(nonRecoveringVeh)
        setElementPosition(nonRecoveringVeh, nrx, 10.0, nrz) -- 10m displacement >= 8.0m
        setElementVelocity(nonRecoveringVeh, 0, 0.1, 0)
        raysByVeh = {}
        mock.advanceTime(150)
        -- First clear tick detects >= 8.0m displacement and exits recovery; next tick runs standard 3-ray cruise
        raysByVeh = {}
        mock.advanceTime(150)
        assert_true(
            (raysByVeh[nonRecoveringVeh] or 0) <= 3,
            "vehicle displaced >= 8.0m clear must exit recovery back to 3-ray cruise"
        )
    end)

    it("P2: triggers recovery for non-light vehicle after >4500ms and for flee vehicle after >1200ms", function()
        local raysByVeh = {}
        local blockerVeh = createVehicle(411, 0, 8, 10, 0, 0, 0)
        local blockerDriver = createPed(14, 0, 8, 10, 0)
        warpPedIntoVehicle(blockerDriver, blockerVeh, 0)
        setElementVelocity(blockerVeh, 0, 0, 0)

        local veh = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(ped, veh, 0)
        syncerMap[ped] = true
        setElementVelocity(veh, 0, 0, 0)

        _G.processLineOfSight = function(sx, sy, _sz, _ex, ey, ez, _cb, cv, cp, _co, _cd, _st, _ic, _sht, ignEl)
            if cv == false and cp == false then
                return false
            end
            if ignEl ~= nil then
                raysByVeh[ignEl] = (raysByVeh[ignEl] or 0) + 1
            end
            if ey < sy then
                return false
            end
            return true, sx, sy + 2.0, ez, blockerVeh, 0, -1, 0
        end

        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 80, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
            },
        })

        -- At 3600ms (24 ticks, < 4500ms): must NOT activate 5-ray recovery for stopped occupied vehicle ahead
        for _ = 1, 24 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true((raysByVeh[veh] or 0) <= 3, "must NOT enter 5-ray recovery before 4500ms behind occupied vehicle")

        -- After > 4500ms (10 more ticks = 1500ms, total 5100ms): MUST activate 5-ray recovery!
        for _ = 1, 10 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true(
            (raysByVeh[veh] or 0) >= 5,
            "must enter 5-ray recovery after >4500ms behind non-light stopped vehicle"
        )

        -- Switch mode to flee (in vehicle): resets old slot and triggers recovery after >1200ms stuck
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "flee",
            threatX = 0,
            threatY = -10,
            waypoints = {},
        })
        -- First 6 ticks (900ms < 1200ms): <= 3 rays
        for _ = 1, 6 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true((raysByVeh[veh] or 0) <= 3, "flee vehicle must not enter recovery before 1200ms")

        -- Next 5 ticks (+750ms -> 1650ms > 1200ms): >= 5 rays
        for _ = 1, 5 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true((raysByVeh[veh] or 0) >= 5, "flee vehicle stuck >1200ms must enter 5-ray recovery")
    end)

    it("P2: treats stopped vehicle with remote/player driver ahead as red-light queue up to 90m", function()
        local raysByVeh = {}
        local remoteDriver = mock.createPlayer("RemoteDriver", "SER_REM", { pos = { 0, 8, 10 } })
        local remoteVeh = createVehicle(411, 0, 8, 10, 0, 0, 0)
        warpPedIntoVehicle(remoteDriver, remoteVeh, 0)
        setElementVelocity(remoteVeh, 0, 0, 0)

        local veh = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(ped, veh, 0)
        syncerMap[ped] = true
        setElementVelocity(veh, 0, 0, 0)

        _G.processLineOfSight = function(sx, sy, _sz, _ex, ey, ez, _cb, cv, cp, _co, _cd, _st, _ic, _sht, ignEl)
            if cv == false and cp == false then
                return false
            end
            if ignEl ~= nil then
                raysByVeh[ignEl] = (raysByVeh[ignEl] or 0) + 1
            end
            if ey < sy then
                return false
            end
            return true, sx, sy + 2.0, ez, remoteVeh, 0, -1, 0
        end

        setTrafficLightState(2) -- N-S red
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 25, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
                { id = 2, nodeId = 2, x = 0, y = 45, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
                { id = 3, nodeId = 3, x = 0, y = 65, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 1 },
            },
        })

        -- Wait 6.0s (> 4500ms) behind remote/player car with red light ~65m ahead: must NOT trigger 5-ray recovery
        for _ = 1, 40 do
            raysByVeh = {}
            mock.advanceTime(150)
            assert_true(
                (raysByVeh[veh] or 0) <= 3,
                "car queued behind remote/player vehicle with red light at ~65m must never activate 5-ray recovery"
            )
        end
        assert_eq(analogControls[ped].accelerate, 0)
        assert_eq(analogControls[ped].brake_reverse, 0)
        assert_true(controls[ped].handbrake)

        -- Once light turns green (state 0), remaining blocked > 4500ms activates 5-ray recovery
        setTrafficLightState(0)
        for _ = 1, 34 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true(
            (raysByVeh[veh] or 0) >= 5,
            "after red light turns green, vehicle still blocked >4500ms must enter 5-ray recovery"
        )
    end)

    it("P2: evaluates only the first signalized waypoint within 90m in isVehicleBlockedAtLight", function()
        local raysByVeh = {}
        local remoteDriver = mock.createPlayer("RemoteDriver2", "SER_REM2", { pos = { 0, 8, 10 } })
        local remoteVeh = createVehicle(411, 0, 8, 10, 0, 0, 0)
        warpPedIntoVehicle(remoteDriver, remoteVeh, 0)
        setElementVelocity(remoteVeh, 0, 0, 0)

        local veh = createVehicle(405, 0, 0, 10, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10, 0)
        warpPedIntoVehicle(ped, veh, 0)
        syncerMap[ped] = true
        setElementVelocity(veh, 0, 0, 0)

        _G.processLineOfSight = function(sx, sy, _sz, _ex, ey, ez, _cb, cv, cp, _co, _cd, _st, _ic, _sht, ignEl)
            if cv == false and cp == false then
                return false
            end
            if ignEl ~= nil then
                raysByVeh[ignEl] = (raysByVeh[ignEl] or 0) + 1
            end
            if ey < sy then
                return false
            end
            return true, sx, sy + 2.0, ez, remoteVeh, 0, -1, 0
        end

        -- State 0: N/S (tl=1) is GREEN, E/W (tl=2) is RED
        setTrafficLightState(0)
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 40, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 1 },
                { id = 2, nodeId = 2, x = 0, y = 70, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 2 },
            },
        })

        -- Wait 4.5s (30 * 150ms): <= 4500ms, still <= 3 rays
        for _ = 1, 30 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true(
            (raysByVeh[veh] or 0) <= 3,
            "must NOT enter 5-ray recovery at <= 4500ms behind remote/player vehicle"
        )

        -- Wait past > 4500ms (+4 * 150ms = 5100ms): first signal (tl=1 at 40m) is green,
        -- so must NOT block on second (tl=2 at 70m)
        for _ = 1, 4 do
            raysByVeh = {}
            mock.advanceTime(150)
        end
        assert_true(
            (raysByVeh[veh] or 0) >= 5,
            "when first signalized waypoint (tl=1 at ~40m) is green, "
                .. "must enter 5-ray recovery after >4500ms despite red tl=2 at ~70m"
        )
    end)

    it("S1: ground-sink lifts embedded car, skips ceiling/bridge/normal/flipped, honors 600ms & cam yaw", function()
        local veh = createVehicle(405, 0, 0, 10.0, 0, 0, 0)
        local ped = createPed(7, 0, 0, 10.0, 0)
        warpPedIntoVehicle(ped, veh, 0)
        syncerMap[ped] = true

        _G.getElementDistanceFromCentreOfMassToBaseOfModel = function(el)
            if el == veh then
                return 0.95
            end
            return 0.95
        end

        local mockUpZ = 1.0
        _G.getElementMatrix = function(el)
            if el == veh then
                return {
                    { 1, 0, 0, 0 },
                    { 0, 1, 0, 0 },
                    { 0, 0, mockUpZ, 0 },
                    { 0, 0, 10.0, 1 },
                }
            end
            return false
        end

        local camLookX, camLookY = 0, 10
        _G.getCameraMatrix = function()
            return 0, 0, 12, camLookX, camLookY, 12
        end

        local probeHit = true
        local probeHz = 9.80 -- wheelZ = 10.0 - 0.95 = 9.05 -> sinkDepth = 0.75 (>0.30, <=2.80)
        local probeNz = 0.90
        _G.processLineOfSight = function(_sx, _sy, _sz, _ex, _ey, _ez, _cb, cv, cp)
            if cv == false and cp == false then
                if not probeHit then
                    return false
                end
                return true, 0, 0, probeHz, nil, 0, 0, probeNz
            end
            return false
        end

        setElementVelocity(veh, 0, 0.1, -0.25)
        triggerEvent("gtasa:npcSyncState", resourceRoot, {
            ped = ped,
            vehicle = veh,
            mode = "cruise",
            waypoints = {
                { id = 1, nodeId = 1, x = 0, y = 80, z = 10, speed = 1, lanes = 1, oneWay = false, tl = 0 },
            },
        })

        -- Tick 1 (t=150): first ground check lifts embedded car to hz + 0.95 + 0.15 = 10.90 and zeroes velZ < 0
        mock.advanceTime(150)
        local _, _, liftedZ = getElementPosition(veh)
        local _, _, velZAfter = getElementVelocity(veh)
        assert_near(liftedZ, 9.80 + 0.95 + 0.15, 1e-4)
        assert_near(velZAfter, 0, 1e-4)

        -- Camera yaw sent on tick 1 with unit North (0, 1)
        local camEvts1 = {}
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:traffic:updateCameraYaw" then
                camEvts1[#camEvts1 + 1] = ev
            end
        end
        assert_eq(#camEvts1, 1)
        assert_near(camEvts1[1].args[1], 0, 1e-4)
        assert_near(camEvts1[1].args[2], 1, 1e-4)

        -- Cooldown check (600ms): re-embed car at t=600 (450ms after lift at t=150 -> check runs, lift blocked!)
        setElementPosition(veh, 0, 0, 10.0)
        mock.advanceTime(450) -- t=600 (450ms since lift < 600ms cooldown)
        local _, _, cooldownZ = getElementPosition(veh)
        assert_near(cooldownZ, 10.0, 1e-4, "must honor 600ms lift cooldown")

        -- At t=1050 (next check 450ms later, 900ms since lift >= 600ms): lifts cleanly
        mock.advanceTime(450)
        local _, _, afterCdZ = getElementPosition(veh)
        assert_near(afterCdZ, 10.90, 1e-4, "must lift once 600ms cooldown expires")

        -- Ceiling hit (nz = -0.9 < 0.55) -> ignored
        setElementPosition(veh, 0, 0, 10.0)
        probeHz = 9.80
        probeNz = -0.90
        mock.advanceTime(600)
        local _, _, ceilZ = getElementPosition(veh)
        assert_near(ceilZ, 10.0, 1e-4, "must ignore ceiling hit with nz < 0.55")

        -- Bridge / overpass above (sinkDepth = 3.5 > 2.80) -> ignored
        probeHz = 12.55 -- wheelZ = 9.05 -> sinkDepth = 3.50
        probeNz = 0.95
        mock.advanceTime(600)
        local _, _, bridgeZ = getElementPosition(veh)
        assert_near(bridgeZ, 10.0, 1e-4, "must ignore overhead bridge with sinkDepth > 2.80")

        -- Normal road (sinkDepth = 0.15 <= 0.30) -> ignored
        probeHz = 9.20 -- wheelZ = 9.05 -> sinkDepth = 0.15
        probeNz = 0.95
        mock.advanceTime(600)
        local _, _, normalZ = getElementPosition(veh)
        assert_near(normalZ, 10.0, 1e-4, "must ignore normal road with sinkDepth <= 0.30")

        -- Flipped car (upZ = -0.8 < 0.5) -> ignored even with valid sinkDepth
        probeHz = 9.80
        probeNz = 0.95
        mockUpZ = -0.8
        mock.advanceTime(600)
        local _, _, flippedZ = getElementPosition(veh)
        assert_near(flippedZ, 10.0, 1e-4, "must never lift flipped vehicle (upZ < 0.5)")

        -- Camera yaw rotated 90 deg East after >= 250ms sends updated yaw
        mock.clearServerEvents()
        camLookX, camLookY = 10, 0
        mock.advanceTime(300)
        local camEvts2 = {}
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:traffic:updateCameraYaw" then
                camEvts2[#camEvts2 + 1] = ev
            end
        end
        assert_eq(#camEvts2, 1, "camera rotation >= 12 deg after >= 250ms must send updateCameraYaw")
        assert_near(camEvts2[1].args[1], 1, 1e-4)
        assert_near(camEvts2[1].args[2], 0, 1e-4)

        -- Small rotation of 13 deg (>= 12 deg threshold, dot < 0.9781) after 300ms (>= 250ms) also sends updated yaw
        mock.clearServerEvents()
        camLookX, camLookY = 10 * math.cos(math.rad(13)), 10 * math.sin(math.rad(13))
        mock.advanceTime(300)
        local camEvts3 = {}
        for _, ev in ipairs(mock.getServerEvents()) do
            if ev.name == "gtasa:traffic:updateCameraYaw" then
                camEvts3[#camEvts3 + 1] = ev
            end
        end
        assert_eq(#camEvts3, 1, "camera rotation of 13 deg (>= 12 deg) after >= 250ms must send updateCameraYaw")
    end)
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    print(string.format("\nPassed: %d, Failed: %d", summary.passed, summary.failed))
    if summary.failed > 0 then
        os.exit(1)
    end
end
