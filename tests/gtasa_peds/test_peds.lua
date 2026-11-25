-- luacheck: globals root resourceRoot resource exports source sourceResource client eventName this
-- luacheck: globals getRootElement getResourceRootElement getThisResource getResourceFromName
-- luacheck: globals createElement createPed createVehicle warpPedIntoVehicle removePedFromVehicle
-- luacheck: globals destroyElement isElement
-- luacheck: globals getElementType getElementsByType getElementPosition setElementPosition getElementRotation
-- luacheck: globals setElementRotation getElementHealth setElementHealth getElementModel
-- luacheck: globals getElementVelocity setElementVelocity getElementInterior setElementInterior
-- luacheck: globals getElementDimension setElementDimension getElementData setElementData
-- luacheck: globals getElementSyncer setElementSyncer isPedDead killPed
-- luacheck: globals giveWeapon getPedWeapon getPedWeaponSlot setPedWeaponSlot
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerEvent triggerClientEvent triggerServerEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals localPlayer isElementSyncer setPedControlState setPedCameraRotation getPedCameraRotation
-- luacheck: globals processLineOfSight setPedAimTarget getCameraMatrix
-- luacheck: globals GtasaPedsData GtasaPedsLogic
-- luacheck: globals getActivePedCount isCivilianPed triggerPanicAt

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")

local describe = runner.describe
local it = runner.it
local beforeEach = runner.beforeEach

local assert_eq = runner.assert_eq
local assert_true = runner.assert_true
local assert_false = runner.assert_false
local assert_nil = runner.assert_nil
local assert_not_nil = runner.assert_not_nil
local assert_near = runner.assert_near

local PEDS_DIR = "resources/[gtasa-world]/gtasa_peds/"

local function loadPedsDataAndLogic()
    GtasaPedsData = nil
    GtasaPedsLogic = nil
    local data = dofile(PEDS_DIR .. "shared/g_peds_data.lua")
    local logic = dofile(PEDS_DIR .. "server/s_peds_logic.lua")
    return data, logic
end

local function makePedNodesRing(cx, cy, count, radius)
    local nodes = {}
    local r = radius or 150
    for i = 1, count do
        local angle = (2 * math.pi * (i - 1)) / count
        local nx = cx + math.cos(angle) * r
        local ny = cy + math.sin(angle) * r
        local nextId = 2000 + ((i % count) + 1)
        nodes[i] = {
            id = 2000 + i,
            type = "ped",
            x = nx,
            y = ny,
            z = 13.5,
            lanes = 1,
            speed = 1,
            flags = 0,
            neighbors = { nextId },
        }
    end
    return nodes
end

local function setupCoreAndNavMocks(opts)
    opts = opts or {}
    local config = {
        ped_density = opts.ped_density ~= nil and opts.ped_density or 1.0,
        angry_ped_chance = opts.angry_ped_chance ~= nil and opts.angry_ped_chance or 0.35,
        armed_ped_chance = opts.armed_ped_chance ~= nil and opts.armed_ped_chance or 0.0,
    }
    local pedNodes = opts.pedNodes or makePedNodesRing(2495, -1688, 40, 105)
    local nodesById = {}
    for i = 1, #pedNodes do
        nodesById[pedNodes[i].id] = pedNodes[i]
    end

    local reserved = {}
    local released = {}
    local maxPeds = opts.maxPeds or 35

    mock.registerExport("gtasa_core", "getConfig", function(key, defaultVal)
        if config[key] ~= nil then
            return config[key]
        end
        return defaultVal
    end)

    mock.registerExport("gtasa_core", "getRegionAt", function(x, y, _z)
        if opts.regionFn then
            return opts.regionFn(x, y)
        end
        return "LS"
    end)

    mock.registerExport("gtasa_core", "getSpatialClusters", function(players, _radius)
        local list = players or getElementsByType("player")
        if #list == 0 then
            return {}
        end
        local clusters = {}
        for i = 1, #list do
            local p = list[i]
            local px, py, pz = getElementPosition(p)
            local matched = nil
            for c = 1, #clusters do
                local cl = clusters[c]
                local dx = px - cl.cx
                local dy = py - cl.cy
                if math.sqrt(dx * dx + dy * dy) <= 200 then
                    matched = cl
                    break
                end
            end
            if not matched then
                table.insert(clusters, {
                    id = "cluster_" .. tostring(#clusters + 1),
                    cx = px,
                    cy = py,
                    cz = pz,
                    players = { { player = p, x = px, y = py, z = pz } },
                })
            else
                table.insert(matched.players, { player = p, x = px, y = py, z = pz })
            end
        end
        return clusters
    end)

    mock.registerExport("gtasa_core", "reserveSlot", function(category, entityType, clusterId, entityId, priority)
        if category ~= "peds" or entityType ~= "ped" then
            return false, {}
        end
        local count = 0
        for _, rec in pairs(reserved) do
            if rec.clusterId == clusterId then
                count = count + 1
            end
        end
        if count >= maxPeds then
            return false, {}
        end
        reserved[entityId] = {
            category = category,
            entityType = entityType,
            clusterId = clusterId,
            entityId = entityId,
            priority = priority,
        }
        return true, {}
    end)

    mock.registerExport("gtasa_core", "releaseSlot", function(category, entityType, entityId)
        table.insert(released, {
            category = category,
            entityType = entityType,
            entityId = entityId,
        })
        if reserved[entityId] then
            reserved[entityId] = nil
            return true
        end
        return false
    end)

    mock.registerExport("gtasa_nav", "getNodesInRing", function(nodeType, cx, cy, _cz, minR, maxR, limit)
        if nodeType ~= "ped" then
            return {}
        end
        local out = {}
        for i = 1, #pedNodes do
            local n = pedNodes[i]
            local dx = n.x - cx
            local dy = n.y - cy
            local d = math.sqrt(dx * dx + dy * dy)
            if d >= minR and d <= maxR then
                table.insert(out, n)
                if limit and #out >= limit then
                    break
                end
            end
        end
        return out
    end)

    mock.registerExport("gtasa_nav", "findNearestNode", function(nodeType, x, y, _z, maxR)
        if nodeType ~= "ped" then
            return nil
        end
        local best, bestD = nil, (maxR or 200) + 1
        for i = 1, #pedNodes do
            local n = pedNodes[i]
            local dx = n.x - x
            local dy = n.y - y
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= (maxR or 200) and d < bestD then
                best = n
                bestD = d
            end
        end
        return best
    end)

    mock.registerExport("gtasa_nav", "getNextNode", function(nodeType, curId, prevId)
        if nodeType ~= "ped" then
            return nil
        end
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

    return {
        config = config,
        reserved = reserved,
        released = released,
        pedNodes = pedNodes,
        setConfig = function(k, v)
            config[k] = v
            triggerEvent("gtasa:onConfigChanged", resourceRoot, k, v)
        end,
    }
end

local function loadPedsMain()
    loadPedsDataAndLogic()
    dofile(PEDS_DIR .. "server/s_main.lua")
end

local function findLastClientEvent(name, targetPed)
    local evts = mock.getClientEvents()
    for i = #evts, 1, -1 do
        local ev = evts[i]
        if ev.name == name then
            local pkt = ev.args and ev.args[1]
            if targetPed == nil or (type(pkt) == "table" and pkt.ped == targetPed) then
                return ev, pkt
            end
        end
    end
    return nil, nil
end

describe("gtasa_peds :: g_peds_data", function()
    local Data

    beforeEach(function()
        Data = loadPedsDataAndLogic()
    end)

    it("defines required constants and regional civilian skin lists", function()
        assert_eq(Data.SPAWN_MIN_RADIUS, 35)
        assert_eq(Data.SPAWN_MAX_RADIUS, 125)
        assert_eq(Data.DESPAWN_RADIUS, 155)
        assert_eq(Data.SPAWN_FOV_MIN_RADIUS, 85)
        assert_near(Data.SPAWN_FOV_COS, 0.57, 1e-6)
        assert_near(Data.SPAWN_Z_OFFSET, 0.85, 1e-6)
        assert_eq(Data.MAX_PEDS_PER_CLUSTER, 35)
        assert_eq(Data.MELEE_TIMEOUT_MS, 30000)
        assert_eq(Data.MELEE_MAX_DIST, 45)
        assert_eq(Data.MELEE_CLOSE_GUARD_DIST, 6)
        assert_eq(Data.PANIC_MIN_MS, 15000)
        assert_eq(Data.PANIC_MAX_MS, 25000)
        assert_near(Data.MELEE_RETALIATE_CHANCE, 0.80, 1e-6)
        assert_near(Data.RUNOVER_PANIC_RADIUS, 25.0, 1e-6)
        assert_near(Data.RUNOVER_MIN_SPEED_KMH, 20.0, 1e-6)
        assert_near(Data.RUNOVER_MIN_LOSS, 10.0, 1e-6)
        assert_near(Data.GUN_SHOOT_RANGE, 32.0, 1e-6)
        assert_near(Data.GUN_MAX_DIST, 65.0, 1e-6)
        assert_eq(Data.COMBAT_TIMEOUT_MS, 30000)
        assert_eq(Data.ARMED_DRAW_DELAY_MS, 900)
        assert_eq(Data.MAX_SIMULTANEOUS_GUN_PEDS_PER_TARGET, 2)
        assert_eq(Data.CIVILIAN_SPAWN_HEALTH, 65)
        assert_eq(Data.ARMED_SPAWN_HEALTH, 80)
        assert_eq(Data.MELEE_STAGGER_MS, 750)
        assert_eq(Data.MELEE_PUNCH_COOLDOWN_MS, 700)

        local regions = { "LS", "SF", "LV", "COUNTRYSIDE" }
        for i = 1, #regions do
            local r = regions[i]
            local list = Data.SKINS_BY_REGION[r]
            assert_not_nil(list, "skins list missing for region " .. r)
            assert_true(#list >= 5, "expected at least 5 civilian skins for " .. r)
            for j = 1, #list do
                assert_true(list[j] ~= 0 and (list[j] < 265 or list[j] > 288), "skin must not be CJ or police")
            end

            local armedList = Data.ARMED_SKINS_BY_REGION and Data.ARMED_SKINS_BY_REGION[r]
            assert_not_nil(armedList, "armed skins list missing for region " .. r)
            assert_true(#armedList >= 5, "expected at least 5 armed skins for " .. r)
            for j = 1, #armedList do
                local s = armedList[j]
                assert_true(s ~= 0 and s ~= 74 and s ~= 208 and (s < 280 or s > 288), "invalid armed skin " .. s)
            end
        end

        assert_not_nil(Data.ARMED_WEAPON_WEIGHTS)
        local weightSum = 0
        for i = 1, #Data.ARMED_WEAPON_WEIGHTS do
            weightSum = weightSum + Data.ARMED_WEAPON_WEIGHTS[i].weight
        end
        assert_near(weightSum, 1.0, 1e-6)
    end)

    it("computes ped gun spread and aim point with distance scaling", function()
        assert_near(Data.computePedGunSpread(0), 0.9, 1e-6)
        assert_near(Data.computePedGunSpread(-10), 0.9, 1e-6)
        assert_near(Data.computePedGunSpread(20), 1.7, 1e-6)

        local spread = Data.computePedGunSpread(25)
        local ax1, ay1, az1 = Data.computeGunAimPoint(100, 200, 10, 1, 1000, 25)
        local ax2, ay2, _ = Data.computeGunAimPoint(100, 200, 10, 2, 1600, 25)
        assert_true(math.abs(ax1 - 100) <= spread + 1e-4)
        assert_true(math.abs(ay1 - 200) <= spread + 1e-4)
        assert_true(math.abs(az1 - 10.45) <= spread + 1e-4)
        assert_true(ax1 ~= ax2 or ay1 ~= ay2, "aim point must vary across seed/time")
    end)

    it("computes MTA heading convention accurately", function()
        assert_near(Data.computeHeadingMTA(0, 1), 0, 1e-4)
        assert_near(Data.computeHeadingMTA(-1, 0), 90, 1e-4)
        assert_near(Data.computeHeadingMTA(0, -1), 180, 1e-4)
        assert_near(Data.computeHeadingMTA(1, 0), 270, 1e-4)
    end)
end)

describe("gtasa_peds :: s_peds_logic", function()
    local Logic

    beforeEach(function()
        local _, l = loadPedsDataAndLogic()
        Logic = l
    end)

    it("computes target ped count respecting density and clamp bounds", function()
        assert_eq(Logic.computeTargetCount(0.0), 0)
        assert_eq(Logic.computeTargetCount(0.5), 18)
        assert_eq(Logic.computeTargetCount(1.0), 35)
        assert_eq(Logic.computeTargetCount(-0.4), 0)
        assert_eq(Logic.computeTargetCount(2.0), 35)
    end)

    it("rolls temperament deterministically from angry_ped_chance", function()
        assert_eq(Logic.rollTemperament(0.35, 0.0), "angry")
        assert_eq(Logic.rollTemperament(0.35, 0.349), "angry")
        assert_eq(Logic.rollTemperament(0.35, 0.35), "calm")
        assert_eq(Logic.rollTemperament(0.35, 0.99), "calm")
        assert_eq(Logic.rollTemperament(0.0, 0.0), "calm")
        assert_eq(Logic.rollTemperament(1.0, 0.999), "angry")
    end)

    it("evaluates despawn hysteresis strictly > 155m from all players", function()
        local p1 = { x = 0, y = 0 }
        local p2 = { x = 300, y = 0 }

        assert_false(Logic.shouldDespawn(120, 0, { p1 }, 155))
        assert_false(Logic.shouldDespawn(155, 0, { p1 }, 155))
        assert_true(Logic.shouldDespawn(155.1, 0, { p1 }, 155))
        assert_false(Logic.shouldDespawn(155, 0, { p1 }))
        assert_true(Logic.shouldDespawn(155.1, 0, { p1 }))

        -- Far from p1 (240m), close to p2 (60m) -> must NOT despawn
        assert_false(Logic.shouldDespawn(240, 0, { p1, p2 }, 155))
        -- Far from both -> despawn
        assert_true(Logic.shouldDespawn(0, 160, { p1, p2 }, 155))
        -- Empty players -> despawn
        assert_true(Logic.shouldDespawn(0, 0, {}, 155))
    end)

    it("merges near and far spawn rings with deduplication, farAhead/near interleaving, and farRear last", function()
        assert_eq(#Logic.mergeSpawnRings(nil, nil, nil), 0)
        assert_eq(#Logic.mergeSpawnRings({}, {}, {}), 0)

        local nearNodes = {
            { id = 1, x = 0, y = -45 },
            { id = 2, x = 45, y = 0 },
            { id = 3, x = -45, y = 0 },
            { id = 10, x = 0, y = 85 }, -- duplicate ID with farNodes
        }
        local farNodes = {
            { id = 10, x = 0, y = 85 },   -- farAhead (dot >= 0)
            { id = 11, x = 100, y = 10 }, -- farAhead
            { id = 12, x = 0, y = -100 }, -- farRear (dot < 0)
            { id = 13, x = -90, y = -20 },-- farRear
            { id = 10, x = 0, y = 85 },   -- duplicate inside farNodes
            { id = 14, x = 0 / 0, y = 100 }, -- invalid non-finite
        }
        local players = { { x = 0, y = 0, fwdX = 0, fwdY = 1 } }

        local merged = Logic.mergeSpawnRings(nearNodes, farNodes, players)
        local ids = {}
        for i = 1, #merged do
            ids[i] = merged[i].id
        end
        -- farAhead = {10, 11}, near = {1, 2, 3} (10 deduplicated), farRear = {12, 13}
        -- Interleaved: 10, 1, 11, 2, 3, then farRear: 12, 13
        assert_eq(#ids, 7)
        assert_eq(ids[1], 10)
        assert_eq(ids[2], 1)
        assert_eq(ids[3], 11)
        assert_eq(ids[4], 2)
        assert_eq(ids[5], 3)
        assert_eq(ids[6], 12)
        assert_eq(ids[7], 13)

        -- Multi-player: node ahead of at least one player counts as farAhead
        local multiPlayers = {
            { x = 0, y = 0, fwdX = 0, fwdY = 1 },
            { x = 0, y = 0, fwdX = 0, fwdY = -1 },
        }
        local multiMerged = Logic.mergeSpawnRings({ { id = 1, x = 40, y = 0 } }, {
            { id = 12, x = 0, y = -100 },
        }, multiPlayers)
        assert_eq(#multiMerged, 2)
        assert_eq(multiMerged[1].id, 12)
        assert_eq(multiMerged[2].id, 1)

        -- No player forward vector -> all farNodes treated as farAhead
        local noFwdMerged = Logic.mergeSpawnRings({ { id = 1, x = 40, y = 0 } }, {
            { id = 12, x = 0, y = -100 },
            { id = 13, x = -90, y = -20 },
        }, { { x = 0, y = 0 } })
        assert_eq(#noFwdMerged, 3)
        assert_eq(noFwdMerged[1].id, 12)
        assert_eq(noFwdMerged[2].id, 1)
        assert_eq(noFwdMerged[3].id, 13)

        -- Deduplicates by table ref when id == nil
        local sharedRef = { x = 0, y = 90 }
        local refMerged = Logic.mergeSpawnRings({ sharedRef }, { sharedRef }, players)
        assert_eq(#refMerged, 1)
    end)

    it("filters spawn candidates against 35/85/125/0.57 frustum cone, multi-player coop, and fallback", function()
        assert_eq(#Logic.filterSpawnCandidates(nil, { { x = 0, y = 0 } }), 0)
        assert_eq(#Logic.filterSpawnCandidates({ { x = 100, y = 0 } }, {}), 0)

        local nodes = {
            { id = 1, x = 0, y = 25 },    -- too close (< 35m)
            { id = 2, x = 0, y = 140 },   -- too far (> 125m)
            { id = 3, x = 0, y = 60 },    -- in frontal cone < 85m (dot=1.0 > 0.57) -> rejected
            { id = 4, x = 40, y = 60 },   -- dist ~72.1 < 85, dot = 60/72.1 = 0.832 > 0.57 -> rejected
            { id = 5, x = 60, y = 0 },    -- right flank at 60m (dot=0 <= 0.57) -> kept
            { id = 6, x = -60, y = 0 },   -- left flank at 60m (dot=0 <= 0.57) -> kept
            { id = 7, x = 0, y = -45 },   -- rear at 45m (dot=-1 <= 0.57) -> kept
            { id = 8, x = 0, y = 95 },    -- frontal horizon at 95m (>= 85, <= 125) -> kept
            { id = 9, x = 50, y = 30 }, -- ~58.3m < 85m, dot ~0.514 <= 0.57 -> kept (outside cone)
        }
        local playerNorth = { { x = 0, y = 0, fwdX = 0, fwdY = 1 } }
        local filtered = Logic.filterSpawnCandidates(nodes, playerNorth)
        local ids = {}
        for i = 1, #filtered do
            ids[filtered[i].id] = true
        end
        assert_eq(#filtered, 5)
        assert_true(ids[5] and ids[6] and ids[7] and ids[8] and ids[9])
        assert_nil(ids[1])
        assert_nil(ids[2])
        assert_nil(ids[3])
        assert_nil(ids[4])

        -- Multi-player coop: rejects close frontal cone of ANY player
        local coopPlayers = {
            { x = 0, y = 0, fwdX = 0, fwdY = 1 },
            { x = 0, y = 100, fwdX = 0, fwdY = -1 }, -- looking south toward (0, 50)
        }
        local coopNodes = {
            { id = 20, x = 0, y = 50 },   -- 50m north of P1 (in P1 cone) and 50m south of P2 (in P2 cone) -> rejected
            { id = 21, x = 0, y = -45 },  -- 45m behind P1 (off P1 cone), 145m from P2 -> kept
            { id = 22, x = 70, y = 50 },  -- off P1 cone? dist ~86 (>= 85) from P1, ~86 from P2 -> kept
        }
        local coopFiltered = Logic.filterSpawnCandidates(coopNodes, coopPlayers)
        local coopIds = {}
        for i = 1, #coopFiltered do
            coopIds[coopFiltered[i].id] = true
        end
        assert_nil(coopIds[20])
        assert_true(coopIds[21] and coopIds[22])

        -- Fallback when all valid ring candidates are inside close frontal cone
        local onlyFrontNodes = {
            { id = 10, x = 0, y = 55 },
            { id = 11, x = 10, y = 65 },
        }
        local fallback = Logic.filterSpawnCandidates(onlyFrontNodes, playerNorth)
        assert_eq(#fallback, 2)

        -- Omitted fwdX/fwdY -> keeps all nodes in [35, 125]
        local noFov = Logic.filterSpawnCandidates(nodes, { { x = 0, y = 0 } })
        assert_eq(#noFov, 7)
    end)

    it("rolls subtype and picks armed weapons according to weighted distribution", function()
        assert_eq(Logic.rollSubtype(0.12, function() return 0.05 end), "armed")
        assert_eq(Logic.rollSubtype(0.12, function() return 0.12 end), "civilian")
        assert_eq(Logic.rollSubtype(0.0, function() return 0.0 end), "civilian")
        assert_eq(Logic.rollSubtype(1.0, function() return 0.99 end), "armed")

        local w1, f1 = Logic.pickArmedWeapon(function() return 0.10 end)
        assert_eq(w1, 4)
        assert_false(f1)

        local w2, f2 = Logic.pickArmedWeapon(function() return 0.30 end)
        assert_eq(w2, 5)
        assert_false(f2)

        local w3, f3 = Logic.pickArmedWeapon(function() return 0.60 end)
        assert_eq(w3, 22)
        assert_true(f3)

        local w4, f4 = Logic.pickArmedWeapon(function() return 0.80 end)
        assert_eq(w4, 28)
        assert_true(f4)

        local w5, f5 = Logic.pickArmedWeapon(function() return 0.90 end)
        assert_eq(w5, 32)
        assert_true(f5)

        local w6, f6 = Logic.pickArmedWeapon(function() return 0.97 end)
        assert_eq(w6, 25)
        assert_true(f6)
    end)

    it("decides damage reaction for melee 80%, runover, armed melee/firearm, and 2-shooter cap", function()
        local calmCiv = { subtype = "civilian", temperament = "calm", mode = "walk" }
        local angryCiv = { subtype = "civilian", temperament = "angry", mode = "walk" }
        local armedGun = { subtype = "armed", isFirearm = true, weaponId = 22, temperament = "calm" }
        local armedBlade = { subtype = "armed", isFirearm = false, weaponId = 4, temperament = "calm" }

        assert_nil(Logic.decideDamageReaction(nil, "player1", "melee"))
        assert_nil(Logic.decideDamageReaction(calmCiv, nil, "melee"))

        -- Armed firearm respects MAX_SIMULTANEOUS_GUN_PEDS_PER_TARGET = 2
        assert_eq(Logic.decideDamageReaction(armedGun, "p1", "melee", nil, 0), "fight_gun")
        assert_eq(Logic.decideDamageReaction(armedGun, "p1", "gunfire", nil, 1), "fight_gun")
        assert_eq(Logic.decideDamageReaction(armedGun, "p1", "melee", nil, 2), "fight_melee")
        assert_eq(Logic.decideDamageReaction(armedGun, "p1", "gunfire", nil, 2), "flee")

        -- Armed melee weapon (knife/bat) always enters fight_melee
        assert_eq(Logic.decideDamageReaction(armedBlade, "p1", "melee", nil, 0), "fight_melee")
        assert_eq(Logic.decideDamageReaction(armedBlade, "p1", "runover", nil, 3), "fight_melee")

        -- Civilian melee: 80% retaliate for calm, 100% for angry
        assert_eq(Logic.decideDamageReaction(calmCiv, "p1", "melee", function() return 0.79 end, 0), "fight_melee")
        assert_eq(Logic.decideDamageReaction(calmCiv, "p1", "melee", function() return 0.80 end, 0), "flee")
        assert_eq(Logic.decideDamageReaction(angryCiv, "p1", "melee", function() return 0.99 end, 0), "fight_melee")

        -- Civilian runover: angry 50% fight_melee / 50% flee; calm always flee
        assert_eq(Logic.decideDamageReaction(angryCiv, "p1", "runover", function() return 0.49 end, 0), "fight_melee")
        assert_eq(Logic.decideDamageReaction(angryCiv, "p1", "runover", function() return 0.50 end, 0), "flee")
        assert_eq(Logic.decideDamageReaction(calmCiv, "p1", "runover", function() return 0.10 end, 0), "flee")

        -- Civilian gunfire / explosion -> flee
        assert_eq(Logic.decideDamageReaction(calmCiv, "p1", "gunfire", function() return 0.0 end, 0), "flee")
        assert_eq(Logic.decideDamageReaction(calmCiv, "p1", "explosion", function() return 0.0 end, 0), "flee")
    end)

    it("detects combat termination conditions for fight_melee (45m) and fight_gun (65m)", function()
        local meleeState = { mode = "fight_melee", target = "p1", expiresAt = 35000 }
        local gunState = { mode = "fight_gun", target = "p1", expiresAt = 35000 }

        assert_false(Logic.shouldEndCombat(meleeState, true, 10, 10000))
        assert_false(Logic.shouldEndCombat(meleeState, true, 45, 34999))
        assert_true(Logic.shouldEndCombat(meleeState, false, 10, 10000))
        assert_true(Logic.shouldEndCombat(meleeState, true, 10, 35000))
        assert_true(Logic.shouldEndCombat(meleeState, true, 45.1, 10000))

        assert_false(Logic.shouldEndCombat(gunState, true, 55, 10000))
        assert_false(Logic.shouldEndCombat(gunState, true, 65, 34999))
        assert_true(Logic.shouldEndCombat(gunState, true, 65.1, 10000))
        assert_true(Logic.shouldEndCombat(gunState, false, 20, 10000))

        -- Backwards-compatible shouldEndMelee alias
        assert_false(Logic.shouldEndMelee(meleeState, 0, 0, 10, 0, true, 10000))
        assert_true(Logic.shouldEndMelee(meleeState, 0, 0, 45.1, 0, true, 10000))
    end)

    it("checks panic alert radius and keeps fight_gun / armed combat peds immune", function()
        local walkPed = { temperament = "calm", mode = "walk" }
        assert_true(Logic.shouldPanicOnAlert(walkPed, 10, 10, 15, 10, 45, nil))
        assert_false(Logic.shouldPanicOnAlert(walkPed, 100, 10, 15, 10, 45, nil))
        assert_true(Logic.shouldPanicOnAlert(walkPed, 15))
        assert_false(Logic.shouldPanicOnAlert(walkPed, 50))

        local angryMeleeClose = { temperament = "angry", mode = "fight_melee" }
        assert_false(Logic.shouldPanicOnAlert(angryMeleeClose, 10, 10, 15, 10, 45, 5.9))
        assert_true(Logic.shouldPanicOnAlert(angryMeleeClose, 10, 10, 15, 10, 45, 6.0))

        local gunPed = { subtype = "armed", mode = "fight_gun" }
        assert_false(Logic.shouldPanicOnAlert(gunPed, 5))
        assert_false(Logic.shouldPanicOnAlert(gunPed, 10, 10, 12, 10, 45, 20))
    end)
end)

describe("gtasa_peds :: server/s_main integration", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    it("spawns peds on 'ped' nodes in [35, 125] ring respecting ped_density 0.0, 0.5, 1.0", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        local env = setupCoreAndNavMocks({ ped_density = 0.0 })
        loadPedsMain()

        -- Density 0.0 -> 0 peds
        mock.advanceTime(1200)
        assert_eq(getActivePedCount(), 0)

        -- Density 0.5 -> 18 peds
        env.setConfig("ped_density", 0.5)
        mock.advanceTime(1200)
        assert_eq(getActivePedCount(), 18)

        -- Check all spawned peds are civilian, in [35, 125] ring, at node.z + 0.85, and reserved in gtasa_core
        local peds = getElementsByType("ped")
        assert_eq(#peds, 18)
        for i = 1, #peds do
            local ped = peds[i]
            assert_true(isCivilianPed(ped))
            assert_not_nil(env.reserved[ped])
            assert_eq(env.reserved[ped].category, "peds")
            assert_eq(env.reserved[ped].priority, 1)
            local px, py, pz = getElementPosition(ped)
            local dist = math.sqrt((px - 2495) ^ 2 + (py - (-1688)) ^ 2)
            assert_true(dist >= 35 - 1e-3 and dist <= 125 + 1e-3)
            assert_near(pz, 13.5 + 0.85, 1e-4)
        end

        -- Density 1.0 -> 35 peds (cluster cap)
        env.setConfig("ped_density", 1.0)
        mock.advanceTime(1200)
        assert_eq(getActivePedCount(), 35)
        assert_not_nil(player)
    end)

    it("keeps peds within 155m and despawns > 155m from all players releasing slots", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        local env = setupCoreAndNavMocks({
            ped_density = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 2, 105),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        assert_eq(getActivePedCount(), 2)
        local peds = getElementsByType("ped")
        local pedA, pedB = peds[1], peds[2]

        -- Disable new spawns so we isolate despawn hysteresis at 150m vs 160m
        env.setConfig("ped_density", 0.0)

        -- Move pedA to 150m from player -> must NOT despawn
        setElementPosition(pedA, 2495 + 150, -1688, 13.5)
        -- Move pedB to 160m from player -> MUST despawn
        setElementPosition(pedB, 2495 + 160, -1688, 13.5)

        mock.advanceTime(1200)
        assert_true(isElement(pedA))
        assert_true(isCivilianPed(pedA))
        assert_false(isElement(pedB))
        assert_false(isCivilianPed(pedB))
        assert_nil(env.reserved[pedB])
        assert_true(#env.released >= 1)
        assert_eq(getActivePedCount(), 1)
        assert_not_nil(player)
    end)

    it("handles angry ped fight_melee on non-fatal damage and ends on >45m, death, quit, or 30s timeout", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        local syncer = mock.createPlayer("Syncer", "SER_SYNC", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 1, 120),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local ped = getElementsByType("ped")[1]
        assert_not_nil(ped)
        mock.setElementSyncer(ped, syncer)
        setElementPosition(ped, 2495 + 10, -1688, 13.5)

        -- 1) Non-fatal hit -> enters fight_melee and notifies syncer
        mock.clearClientEvents()
        triggerEvent("onPedDamage", ped, player, 0, 3, 15)
        local _, pkt1 = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pkt1)
        assert_eq(pkt1.mode, "fight_melee")
        assert_eq(pkt1.target, player)

        -- 2) Timeout after 30s -> returns to walk
        mock.clearClientEvents()
        mock.advanceTime(30000)
        local _, pktTimeout = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktTimeout)
        assert_eq(pktTimeout.mode, "walk")

        -- 3) Re-engage and move attacker > 45m -> returns to walk on tick
        triggerEvent("onPedDamage", ped, player, 0, 3, 10)
        setElementPosition(player, 2495 + 70, -1688, 13.5)
        mock.clearClientEvents()
        mock.advanceTime(1200)
        local _, pktFar = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktFar)
        assert_eq(pktFar.mode, "walk")

        -- 4) Re-engage and kill attacker -> returns to walk on tick
        setElementPosition(player, 2495 + 12, -1688, 13.5)
        triggerEvent("onPedDamage", ped, player, 0, 3, 10)
        killPed(player)
        mock.clearClientEvents()
        mock.advanceTime(1200)
        local _, pktDead = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktDead)
        assert_eq(pktDead.mode, "walk")

        -- 5) Re-engage with another alive player and disconnect -> returns to walk immediately
        local player2 = mock.createPlayer("Sweet", "SER_SW", { pos = { 2495 + 13, -1688, 13.5 } })
        triggerEvent("onPedDamage", ped, player2, 0, 3, 10)
        mock.clearClientEvents()
        triggerEvent("onPlayerQuit", player2, "Quit")
        local _, pktQuit = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktQuit)
        assert_eq(pktQuit.mode, "walk")
    end)

    it("handles calm ped flee on non-fatal damage", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 0.0,
            pedNodes = makePedNodesRing(2495, -1688, 1, 120),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local ped = getElementsByType("ped")[1]
        mock.setElementSyncer(ped, player)
        setElementPosition(ped, 2495 + 10, -1688, 13.5)

        mock.clearClientEvents()
        triggerEvent("onPedDamage", ped, player, 0, 3, 15)
        local _, pkt = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pkt)
        assert_eq(pkt.mode, "flee")
        assert_near(pkt.threatX, 2495, 1e-4)
        assert_near(pkt.threatY, -1688, 1e-4)

        -- Flee expires after 20s
        mock.clearClientEvents()
        mock.advanceTime(20400)
        local _, pktWalk = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktWalk)
        assert_eq(pktWalk.mode, "walk")
    end)

    it("triggers panic in radius while preserving angry peds in close melee (< 6m)", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        local env = setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 3, 105),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local peds = getElementsByType("ped")
        assert_eq(#peds, 3)

        local pedMeleeClose = peds[1]
        local pedWalkNear = peds[2]
        local pedWalkFar = peds[3]

        for i = 1, 3 do
            mock.setElementSyncer(peds[i], player)
        end

        -- Close angry ped engaged in melee at 3m from attacker
        setElementPosition(pedMeleeClose, 2495 + 3, -1688, 13.5)
        triggerEvent("onPedDamage", pedMeleeClose, player, 0, 3, 10)

        -- Near walking ped at 20m from panic origin
        setElementPosition(pedWalkNear, 2495 + 20, -1688, 13.5)
        -- Far walking ped at 100m from panic origin
        setElementPosition(pedWalkFar, 2495 + 100, -1688, 13.5)

        mock.clearClientEvents()
        local affected = triggerPanicAt(2495, -1688, 13.5, 45)
        assert_eq(affected, 1)

        local _, pktClose = findLastClientEvent("gtasa:pedSyncState", pedMeleeClose)
        assert_nil(pktClose, "close melee angry ped (< 6m) must NOT panic")

        local _, pktNear = findLastClientEvent("gtasa:pedSyncState", pedWalkNear)
        assert_not_nil(pktNear)
        assert_eq(pktNear.mode, "flee")

        local _, pktFar = findLastClientEvent("gtasa:pedSyncState", pedWalkFar)
        assert_nil(pktFar, "ped outside panic radius must not be affected")
        assert_not_nil(env)
    end)

    it("processes reportGunfire using real server client position and per-player throttle", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 0.0,
            pedNodes = makePedNodesRing(2495, -1688, 2, 120),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local peds = getElementsByType("ped")
        local pedNear = peds[1]
        local pedSpoofTarget = peds[2]
        mock.setElementSyncer(pedNear, player)
        mock.setElementSyncer(pedSpoofTarget, player)

        setElementPosition(pedNear, 2495 + 15, -1688, 13.5)
        setElementPosition(pedSpoofTarget, 2495 + 150, -1688, 13.5)

        -- Client sends spoofed coordinates near pedSpoofTarget, server MUST ignore and use client's real position!
        mock.clearClientEvents()
        mock.triggerServerEvent(player, "gtasa:peds:reportGunfire", resourceRoot, 2495 + 150, -1688, 13.5)

        local _, pktNear = findLastClientEvent("gtasa:pedSyncState", pedNear)
        assert_not_nil(pktNear)
        assert_eq(pktNear.mode, "flee")

        local _, pktSpoof = findLastClientEvent("gtasa:pedSyncState", pedSpoofTarget)
        assert_nil(pktSpoof, "server must never trust client-spoofed gunfire coordinates")

        -- Immediate second report within 1500ms must be throttled
        setElementPosition(pedSpoofTarget, 2495 + 12, -1688, 13.5)
        mock.clearClientEvents()
        mock.triggerServerEvent(player, "gtasa:peds:reportGunfire", resourceRoot)
        local _, pktThrottled = findLastClientEvent("gtasa:pedSyncState", pedSpoofTarget)
        assert_nil(pktThrottled)

        -- After 1500ms throttle window, report works again
        mock.advanceTime(1500)
        mock.clearClientEvents()
        mock.triggerServerEvent(player, "gtasa:peds:reportGunfire", resourceRoot)
        local _, pktAfter = findLastClientEvent("gtasa:pedSyncState", pedSpoofTarget)
        assert_not_nil(pktAfter)
        assert_eq(pktAfter.mode, "flee")
    end)

    it("handles pool eviction for 'peds', syncer change (onElementStartSync), and waypoint authorization", function()
        local p1 = mock.createPlayer("P1", "SER_1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("P2", "SER_2", { pos = { 2495, -1688, 13.5 } })
        local env = setupCoreAndNavMocks({
            ped_density = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 3, 105),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local peds = getElementsByType("ped")
        assert_eq(#peds, 3)
        mock.setElementSyncer(peds[3], p1)

        -- Unauthorized waypoint request from p2 (not syncer) is ignored
        mock.clearClientEvents()
        mock.triggerServerEvent(p2, "gtasa:peds:requestWaypoints", resourceRoot, peds[3])
        assert_eq(#mock.getClientEvents(), 0)

        -- Authorized waypoint request from p1 succeeds
        mock.triggerServerEvent(p1, "gtasa:peds:requestWaypoints", resourceRoot, peds[3])
        local evWp, pktWp = findLastClientEvent("gtasa:pedSyncState", peds[3])
        assert_not_nil(evWp)
        assert_eq(evWp.target, p1)
        assert_true(#pktWp.waypoints >= 1)

        -- onElementStartSync sends state to new syncer p2
        mock.clearClientEvents()
        mock.setElementSyncer(peds[3], p2)
        triggerEvent("onElementStartSync", peds[3], p2)
        local evSync, pktSync = findLastClientEvent("gtasa:pedSyncState", peds[3])
        assert_not_nil(evSync)
        assert_eq(evSync.target, p2)
        assert_eq(pktSync.mode, "walk")

        -- Pool eviction for another category does not evict peds
        triggerEvent("gtasa:onPoolEvictRequest", resourceRoot, "traffic", { peds[1] })
        assert_eq(getActivePedCount(), 3)

        -- Pool eviction for "peds" despawns only the requested IDs and releases slots
        triggerEvent("gtasa:onPoolEvictRequest", resourceRoot, "peds", { peds[1], peds[2] })
        assert_false(isElement(peds[1]))
        assert_false(isElement(peds[2]))
        assert_true(isElement(peds[3]))
        assert_nil(env.reserved[peds[1]])
        assert_nil(env.reserved[peds[2]])
        assert_not_nil(env.reserved[peds[3]])
        assert_eq(getActivePedCount(), 1)

        -- onResourceStop cleans up remaining peds
        triggerEvent("onResourceStop", resourceRoot, resource)
        assert_eq(getActivePedCount(), 0)
        assert_false(isElement(peds[3]))
    end)

    it("B1: rebinds peds to current nearest cluster and prevents SF starvation when P1 leaves Grove", function()
        local groveNodes = makePedNodesRing(2495, -1688, 40, 105)
        local sfNodes = makePedNodesRing(-2000, 500, 40, 105)
        local allNodes = {}
        for i = 1, #groveNodes do
            table.insert(allNodes, groveNodes[i])
        end
        for i = 1, #sfNodes do
            local n = sfNodes[i]
            n.id = 4000 + i
            n.neighbors = { 4000 + ((i % #sfNodes) + 1) }
            table.insert(allNodes, n)
        end

        local p1 = mock.createPlayer("P1", "SER_P1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("P2", "SER_P2", { pos = { 2495 + 5, -1688, 13.5 } })
        local env = setupCoreAndNavMocks({
            ped_density = 1.0,
            pedNodes = allNodes,
        })
        loadPedsMain()

        -- Tick 1: P1 and P2 together in Grove -> cluster_1 gets 35 peds
        mock.advanceTime(1200)
        assert_eq(getActivePedCount(), 35)

        -- P1 moves >200m away to SF -> P1 is cluster_1 (SF), P2 is cluster_2 (Grove)
        setElementPosition(p1, -2000, 500, 13.5)
        mock.advanceTime(1200)

        local groveCount, sfCount = 0, 0
        local peds = getElementsByType("ped")
        for i = 1, #peds do
            local ped = peds[i]
            local px, py = getElementPosition(ped)
            local dGrove = math.sqrt((px - 2495) ^ 2 + (py - (-1688)) ^ 2)
            local dSF = math.sqrt((px - (-2000)) ^ 2 + (py - 500) ^ 2)
            if dGrove <= 155 then
                groveCount = groveCount + 1
                assert_not_nil(env.reserved[ped])
                assert_eq(env.reserved[ped].clusterId, "cluster_2")
            elseif dSF <= 155 then
                sfCount = sfCount + 1
                assert_not_nil(env.reserved[ped])
                assert_eq(env.reserved[ped].clusterId, "cluster_1")
            end
        end

        assert_eq(groveCount, 35)
        assert_eq(sfCount, 35)
        assert_eq(getActivePedCount(), 70)
        assert_not_nil(p2)
    end)

    it("B2: rejects spawn nodes < 35m from ANY player in multi-player cluster", function()
        local p1 = mock.createPlayer("P1", "SER_P1", { pos = { 0, 0, 13.5 } })
        local p2 = mock.createPlayer("P2", "SER_P2", { pos = { 120, 0, 13.5 } })

        -- Cluster centroid is (60, 0). Nodes at (10,0) and (110,0) are 50m from centroid
        -- but only 10m from P1/P2. Nodes at (60, +/-80..95) are >= 35m and <= 125m from BOTH players.
        local customNodes = {
            { id = 5001, type = "ped", x = 10, y = 0, z = 13.5, neighbors = { 5003 } },
            { id = 5002, type = "ped", x = 110, y = 0, z = 13.5, neighbors = { 5003 } },
            { id = 5003, type = "ped", x = 60, y = 80, z = 13.5, neighbors = { 5004 } },
            { id = 5004, type = "ped", x = 60, y = -80, z = 13.5, neighbors = { 5003 } },
            { id = 5005, type = "ped", x = 60, y = 95, z = 13.5, neighbors = { 5003 } },
            { id = 5006, type = "ped", x = 60, y = -95, z = 13.5, neighbors = { 5004 } },
        }

        setupCoreAndNavMocks({
            ped_density = 1.0,
            pedNodes = customNodes,
        })
        -- Use centroid-updating spatial cluster like real gtasa_core so (10,0)/(110,0) enter [35,125] of (60,0)
        mock.registerExport("gtasa_core", "getSpatialClusters", function()
            local p1x, p1y, p1z = getElementPosition(p1)
            local p2x, p2y, p2z = getElementPosition(p2)
            return {
                {
                    id = "cluster_1",
                    cx = (p1x + p2x) / 2,
                    cy = (p1y + p2y) / 2,
                    cz = (p1z + p2z) / 2,
                    players = {
                        { player = p1, x = p1x, y = p1y, z = p1z },
                        { player = p2, x = p2x, y = p2y, z = p2z },
                    },
                },
            }
        end)
        loadPedsMain()

        mock.advanceTime(1200)
        local peds = getElementsByType("ped")
        assert_eq(#peds, 4)

        local p1x, p1y = getElementPosition(p1)
        local p2x, p2y = getElementPosition(p2)
        for i = 1, #peds do
            local px, py = getElementPosition(peds[i])
            local d1 = math.sqrt((px - p1x) ^ 2 + (py - p1y) ^ 2)
            local d2 = math.sqrt((px - p2x) ^ 2 + (py - p2y) ^ 2)
            assert_true(d1 >= 35, "ped spawned < 35m from P1: " .. tostring(d1))
            assert_true(d2 >= 35, "ped spawned < 35m from P2: " .. tostring(d2))
        end
    end)

    it("M1: reacts to high-damage non-fatal hits when remaining health is 45 and loss is 55", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 1, 120),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local ped = getElementsByType("ped")[1]
        assert_not_nil(ped)
        mock.setElementSyncer(ped, player)
        setElementHealth(ped, 45)

        mock.clearClientEvents()
        triggerEvent("onPedDamage", ped, player, 0, 3, 55)
        local _, pkt = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pkt, "ped with health 45 after 55 loss must still react")
        assert_eq(pkt.mode, "fight_melee")
        assert_eq(pkt.target, player)
    end)

    it("M2: driverless vehicle attacker triggers flee without fight_melee or isPedDead(vehicle)", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 1, 120),
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local ped = getElementsByType("ped")[1]
        mock.setElementSyncer(ped, player)
        setElementPosition(ped, 2495 + 10, -1688, 13.5)

        local veh = createVehicle(400, 2495 + 25, -1688 + 5, 13.5)
        local origIsPedDead = _G.isPedDead
        local calledIsPedDeadOnVehicle = false
        _G.isPedDead = function(elem)
            if elem == veh then
                calledIsPedDeadOnVehicle = true
            end
            return origIsPedDead(elem)
        end

        mock.clearClientEvents()
        triggerEvent("onPedDamage", ped, veh, 0, 3, 20)
        local _, pkt = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pkt)
        assert_eq(pkt.mode, "flee")
        assert_nil(pkt.target)
        assert_near(pkt.threatX, 2495 + 25, 1e-4)
        assert_near(pkt.threatY, -1688 + 5, 1e-4)

        mock.advanceTime(1200)
        assert_false(calledIsPedDeadOnVehicle, "must never call isPedDead on a vehicle")

        -- Vehicle WITH a player driver engages fight_melee against the driver
        warpPedIntoVehicle(player, veh, 0)
        mock.clearClientEvents()
        triggerEvent("onPedDamage", ped, veh, 0, 3, 15)
        local _, pktDriver = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktDriver)
        assert_eq(pktDriver.mode, "fight_melee")
        assert_eq(pktDriver.target, player)
    end)

    it("M3: rebuilds waypoints from ped position on transitionToWalk and handlePlayerQuit", function()
        local syncer = mock.createPlayer("Syncer", "SER_SYNC", { pos = { 2495, -1688, 13.5 } })
        local attacker = mock.createPlayer("Attacker", "SER_ATK", { pos = { 2495 + 5, -1688, 13.5 } })
        -- Two disconnected pairs of nodes on opposite sides of Grove
        local nodes = {
            { id = 6001, type = "ped", x = 2495 + 100, y = -1688, z = 13.5, neighbors = { 6002 } },
            { id = 6002, type = "ped", x = 2495 + 120, y = -1688, z = 13.5, neighbors = { 6001 } },
            { id = 6003, type = "ped", x = 2495 - 100, y = -1688, z = 13.5, neighbors = { 6004 } },
            { id = 6004, type = "ped", x = 2495 - 120, y = -1688, z = 13.5, neighbors = { 6003 } },
        }
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            pedNodes = { nodes[1], nodes[2] },
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local ped = getElementsByType("ped")[1]
        mock.setElementSyncer(ped, syncer)

        -- Add west nodes and move ped to west side during melee
        mock.registerExport("gtasa_nav", "findNearestNode", function(_t, x, y)
            local best, bestD = nil, 200
            for i = 1, #nodes do
                local n = nodes[i]
                local d = math.sqrt((n.x - x) ^ 2 + (n.y - y) ^ 2)
                if d < bestD then
                    best = n
                    bestD = d
                end
            end
            return best
        end)
        mock.registerExport("gtasa_nav", "getNextNode", function(_t, curId)
            if curId == 6001 then
                return nodes[2]
            elseif curId == 6002 then
                return nodes[1]
            elseif curId == 6003 then
                return nodes[4]
            elseif curId == 6004 then
                return nodes[3]
            end
            return nil
        end)

        triggerEvent("onPedDamage", ped, attacker, 0, 3, 10)
        setElementPosition(ped, 2495 - 98, -1688, 13.5)

        -- Timeout -> transitionToWalk must rebuild waypoints around 6003/6004
        mock.clearClientEvents()
        mock.advanceTime(30000)
        local _, pktTimeout = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktTimeout)
        assert_eq(pktTimeout.mode, "walk")
        assert_true(#pktTimeout.waypoints >= 1)
        assert_true(pktTimeout.waypoints[1].id == 6003 or pktTimeout.waypoints[1].id == 6004)

        -- Re-engage and quit attacker while ped moved back to east side -> handlePlayerQuit rebuilds around 6001/6002
        triggerEvent("onPedDamage", ped, attacker, 0, 3, 10)
        setElementPosition(ped, 2495 + 98, -1688, 13.5)
        mock.clearClientEvents()
        triggerEvent("onPlayerQuit", attacker, "Quit")
        local _, pktQuit = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktQuit)
        assert_eq(pktQuit.mode, "walk")
        assert_true(#pktQuit.waypoints >= 1)
        assert_true(pktQuit.waypoints[1].id == 6001 or pktQuit.waypoints[1].id == 6002)
    end)

    it("M3-server: preserves prior waypoints when findNearestNode returns nil during transitionToWalk", function()
        local syncer = mock.createPlayer("Syncer", "SER_SYNC", { pos = { 2495, -1688, 13.5 } })
        local attacker = mock.createPlayer("Attacker", "SER_ATK", { pos = { 2495 + 5, -1688, 13.5 } })
        local nodes = {
            { id = 6101, type = "ped", x = 2495 + 100, y = -1688, z = 13.5, neighbors = { 6102 } },
            { id = 6102, type = "ped", x = 2495 + 120, y = -1688, z = 13.5, neighbors = { 6101 } },
        }
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            pedNodes = nodes,
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local ped = getElementsByType("ped")[1]
        assert_not_nil(ped)
        mock.setElementSyncer(ped, syncer)

        -- Capture initial waypoints sent on spawn/sync
        triggerEvent("onElementStartSync", ped, syncer)
        local _, pktInit = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktInit)
        assert_true(#pktInit.waypoints >= 1)
        local initialFirstId = pktInit.waypoints[1].id

        -- Enter melee and simulate findNearestNode returning nil when returning to walk
        triggerEvent("onPedDamage", ped, attacker, 0, 3, 10)
        mock.registerExport("gtasa_nav", "findNearestNode", function()
            return nil
        end)

        mock.clearClientEvents()
        mock.advanceTime(30000)
        local _, pktWalk = findLastClientEvent("gtasa:pedSyncState", ped)
        assert_not_nil(pktWalk)
        assert_eq(pktWalk.mode, "walk")
        assert_true(#pktWalk.waypoints >= 1, "previous waypoints must not be wiped when findNearestNode is nil")
        assert_eq(pktWalk.waypoints[1].id, initialFirstId)
    end)

    it("M4: accepts explosion origin <= 120m from client and rejects spoofed explosions > 120m", function()
        local p1 = mock.createPlayer("P1", "SER_P1", { pos = { 2495, -1688, 13.5 } })
        local p2 = mock.createPlayer("P2", "SER_P2", { pos = { 2495 + 500, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 0.0,
            pedNodes = {
                { id = 7001, type = "ped", x = 2495 + 100, y = -1688, z = 13.5, neighbors = { 7001 } },
                { id = 7002, type = "ped", x = 2495 + 600, y = -1688, z = 13.5, neighbors = { 7002 } },
            },
        })
        loadPedsMain()

        mock.advanceTime(1200)
        local peds = getElementsByType("ped")
        assert_eq(#peds, 2)
        local pedNearExpl, pedSpoofTarget
        for i = 1, #peds do
            local px = getElementPosition(peds[i])
            if px < 3000 then
                pedNearExpl = peds[i]
            else
                pedSpoofTarget = peds[i]
            end
        end
        assert_not_nil(pedNearExpl)
        assert_not_nil(pedSpoofTarget)

        mock.setElementSyncer(pedNearExpl, p1)
        mock.setElementSyncer(pedSpoofTarget, p2)
        setElementPosition(pedNearExpl, 2495 + 85, -1688, 13.5)
        setElementPosition(pedSpoofTarget, 2495 + 505, -1688, 13.5)

        -- Valid explosion at 80m from P1 (<= 120m): pedNearExpl is 5m from explosion (85m from P1) -> must panic!
        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:peds:reportGunfire", resourceRoot, "explosion", 2495 + 80, -1688, 13.5)
        local _, pktValid = findLastClientEvent("gtasa:pedSyncState", pedNearExpl)
        assert_not_nil(pktValid, "ped within 45m of valid explosion (<= 120m from player) must panic")
        assert_eq(pktValid.mode, "flee")
        assert_near(pktValid.threatX, 2495 + 80, 1e-4)

        -- Spoofed explosion at 500m from P1 (> 120m): falls back to P1 position, must NOT panic pedSpoofTarget!
        mock.advanceTime(1500)
        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:peds:reportGunfire", resourceRoot, "explosion", 2495 + 500, -1688, 13.5)
        local _, pktSpoof = findLastClientEvent("gtasa:pedSyncState", pedSpoofTarget)
        assert_nil(pktSpoof, "spoofed explosion > 120m from client must not affect remote peds")
    end)

    it("validates reportPedDamage (anti-spoof, distance, runover 25m panic, ped_assault, hostileTarget)", function()
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 1.0,
            armed_ped_chance = 0.0,
            pedNodes = makePedNodesRing(2495, -1688, 3, 105),
        })
        local crimes = {}
        mock.registerExport("gtasa_police", "addCrime", function(player, crimeType)
            table.insert(crimes, { player = player, crime = crimeType })
            return 1, true
        end)
        loadPedsMain()

        mock.advanceTime(1200)
        local peds = getElementsByType("ped")
        assert_eq(#peds, 3)
        local pedVictim, pedNear, pedFar = peds[1], peds[2], peds[3]
        for i = 1, 3 do
            mock.setElementSyncer(peds[i], p1)
        end

        -- 1) Rejects melee > 15m (pedVictim at 40m)
        setElementPosition(pedVictim, 2495 + 40, -1688, 13.5)
        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, pedVictim, "melee", 0, 15)
        local _, pktTooFar = findLastClientEvent("gtasa:pedSyncState", pedVictim)
        assert_nil(pktTooFar, "melee > 15m must be rejected")
        assert_eq(#crimes, 0)

        -- 2) Valid melee <= 15m sets gtasa:hostileTarget and reports ped_assault
        setElementPosition(pedVictim, 2495 + 5, -1688, 13.5)
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, pedVictim, "melee", 0, 15)
        local _, pktMelee = findLastClientEvent("gtasa:pedSyncState", pedVictim)
        assert_not_nil(pktMelee)
        assert_eq(pktMelee.mode, "fight_melee")
        assert_eq(getElementData(pedVictim, "gtasa:hostileTarget"), p1)
        assert_eq(#crimes, 1)
        assert_eq(crimes[1].crime, "ped_assault")

        -- Timeout clears gtasa:hostileTarget to false
        mock.advanceTime(30000)
        assert_eq(getElementData(pedVictim, "gtasa:hostileTarget"), false)

        -- 3) Runover requires player driving vehicle <= 25m, triggers 25m panic and ped_assault
        setElementPosition(pedVictim, 2495 + 10, -1688, 13.5)
        setElementPosition(pedNear, 2495 + 28, -1688, 13.5) -- 18m from pedVictim (<= 25m)
        setElementPosition(pedFar, 2495 + 50, -1688, 13.5) -- 40m from pedVictim (> 25m)

        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, pedVictim, "runover", 50, 20)
        local _, pktNoVeh = findLastClientEvent("gtasa:pedSyncState", pedVictim)
        assert_nil(pktNoVeh, "runover on foot must be rejected")

        local veh = createVehicle(411, 2495, -1688, 13.5)
        warpPedIntoVehicle(p1, veh, 0)
        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, pedVictim, "runover", 50, 20)

        local _, pktNearPanic = findLastClientEvent("gtasa:pedSyncState", pedNear)
        assert_not_nil(pktNearPanic, "ped within 25m of runover must panic")
        assert_eq(pktNearPanic.mode, "flee")

        local _, pktFarWalk = findLastClientEvent("gtasa:pedSyncState", pedFar)
        assert_nil(pktFarWalk, "ped > 25m from runover must not panic")
        assert_eq(#crimes, 2)
    end)

    it("spawns armed peds with hidden weapon, draws on damage, enforces 2-gun cap, and cleans up", function()
        local origRandom = math.random
        -- luacheck: push ignore 122
        math.random = function(m, n)
            if m == nil and n == nil then
                return 0.60 -- selects Colt 45 (22, firearm) in [0.45, 0.75)
            end
            return origRandom(m, n)
        end
        -- luacheck: pop

        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            angry_ped_chance = 0.0,
            armed_ped_chance = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 3, 105),
        })
        loadPedsMain()
        mock.advanceTime(1200)

        -- luacheck: push ignore 122
        math.random = origRandom
        -- luacheck: pop

        local peds = getElementsByType("ped")
        assert_eq(#peds, 3)
        for i = 1, 3 do
            mock.setElementSyncer(peds[i], p1)
            setElementPosition(peds[i], 2495 + (i * 3), -1688, 13.5)
            -- Weapon 22 given in slot 2, but holstered in slot 0 while walking
            assert_eq(getPedWeapon(peds[i], 2), 22)
            assert_eq(getPedWeaponSlot(peds[i]), 0)
        end

        -- First 2 armed peds enter fight_gun and draw weapon into slot 2
        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, peds[1], "melee", 0, 10)
        mock.advanceTime(150)
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, peds[2], "melee", 0, 10)
        mock.advanceTime(150)
        mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, peds[3], "melee", 0, 10)

        local _, pkt1 = findLastClientEvent("gtasa:pedSyncState", peds[1])
        local _, pkt2 = findLastClientEvent("gtasa:pedSyncState", peds[2])
        local _, pkt3 = findLastClientEvent("gtasa:pedSyncState", peds[3])
        assert_not_nil(pkt1)
        assert_eq(pkt1.mode, "fight_gun")
        assert_eq(pkt1.weaponId, 22)
        assert_not_nil(pkt1.combatStartedAt)
        assert_eq(getPedWeaponSlot(peds[1]), 2)
        assert_eq(getElementData(peds[1], "gtasa:hostileTarget"), p1)

        assert_not_nil(pkt2)
        assert_eq(pkt2.mode, "fight_gun")
        assert_eq(getPedWeaponSlot(peds[2]), 2)

        -- 3rd armed ped hits MAX_SIMULTANEOUS_GUN_PEDS_PER_TARGET = 2 cap -> enters fight_melee
        assert_not_nil(pkt3)
        assert_eq(pkt3.mode, "fight_melee")
        assert_eq(getElementData(peds[3], "gtasa:hostileTarget"), p1)

        -- Player quit resets fight_gun peds back to walk, holsters weapon, and clears hostileTarget
        local syncer2 = mock.createPlayer("Syncer2", "SER_S2", { pos = { 2495, -1688, 13.5 } })
        mock.setElementSyncer(peds[1], syncer2)
        mock.clearClientEvents()
        triggerEvent("onPlayerQuit", p1, "Quit")
        local _, pktQuit = findLastClientEvent("gtasa:pedSyncState", peds[1])
        assert_not_nil(pktQuit)
        assert_eq(pktQuit.mode, "walk")
        assert_eq(getPedWeaponSlot(peds[1]), 0)
        assert_eq(getElementData(peds[1], "gtasa:hostileTarget"), false)

        -- Killing an armed ped releases it from activePeds
        killPed(peds[2], syncer2, 24)
        assert_false(isCivilianPed(peds[2]))
    end)

    it("spawns civilian peds with 65 HP and armed peds with 80 HP", function()
        mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            armed_ped_chance = 0.0,
            pedNodes = makePedNodesRing(2495, -1688, 2, 120),
        })
        loadPedsMain()
        mock.advanceTime(1200)

        local civPeds = getElementsByType("ped")
        assert_eq(#civPeds, 2)
        for i = 1, #civPeds do
            assert_eq(getElementHealth(civPeds[i]), 65)
        end

        mock.reset()
        mock.installGlobals()
        mock.createPlayer("CJ2", "SER_CJ2", { pos = { 2495, -1688, 13.5 } })
        setupCoreAndNavMocks({
            ped_density = 1.0,
            armed_ped_chance = 1.0,
            pedNodes = makePedNodesRing(2495, -1688, 2, 120),
        })
        loadPedsMain()
        mock.advanceTime(1200)

        local armedPeds = getElementsByType("ped")
        assert_eq(#armedPeds, 2)
        for i = 1, #armedPeds do
            assert_eq(getElementHealth(armedPeds[i]), 80)
        end
    end)

    it("S2: gtasa:peds:updateCameraYaw steers spawns away from frontal cone and rotates spawn cursor", function()
        local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 0, 0, 13.5 } })
        -- 4 nodes at 60m (< 85m fovMinR): East, North, West, South
        local cardinalNodes = {
            { id = 8001, type = "ped", x = 60, y = 0, z = 13.5, neighbors = { 8002 } },
            { id = 8002, type = "ped", x = 0, y = 60, z = 13.5, neighbors = { 8003 } },
            { id = 8003, type = "ped", x = -60, y = 0, z = 13.5, neighbors = { 8004 } },
            { id = 8004, type = "ped", x = 0, y = -60, z = 13.5, neighbors = { 8001 } },
        }
        local env = setupCoreAndNavMocks({
            ped_density = 0.0,
            pedNodes = cardinalNodes,
        })
        loadPedsMain()

        -- Point camera East (+X) via updateCameraYaw
        mock.triggerServerEvent(player, "gtasa:peds:updateCameraYaw", resourceRoot, 1, 0)

        -- Set density so target = 2 peds (round(35 * 0.06) = 2)
        env.setConfig("ped_density", 0.06)
        mock.advanceTime(1200)

        local peds = getElementsByType("ped")
        assert_eq(#peds, 2)
        for i = 1, #peds do
            local px = getElementPosition(peds[i])
            assert_true(px < 30, "must not spawn in East frontal cone (< 85m); got x=" .. tostring(px))
        end

        -- Despawn existing and enable 1 ped at a time to verify rotating cursor picks different nodes
        env.setConfig("ped_density", 0.0)
        for i = 1, #peds do
            destroyElement(peds[i])
        end
        mock.advanceTime(1200)
        assert_eq(getActivePedCount(), 0)

        -- Point camera North (+Y) after > 200ms throttle; offFov nodes are East(60,0), West(-60,0), South(0,-60)
        mock.triggerServerEvent(player, "gtasa:peds:updateCameraYaw", resourceRoot, 0, 1)
        -- Spawn 1 ped (round(35 * 0.03) = 1)
        env.setConfig("ped_density", 0.03)
        mock.advanceTime(1200)
        local p1List = getElementsByType("ped")
        assert_eq(#p1List, 1)
        local x1, y1 = getElementPosition(p1List[1])

        -- Remove that ped and spawn 1 more on next tick: rotating cursor should advance to a different node
        destroyElement(p1List[1])
        mock.advanceTime(1200)
        local p2List = getElementsByType("ped")
        assert_eq(#p2List, 1)
        local x2, y2 = getElementPosition(p2List[1])
        assert_true(x1 ~= x2 or y1 ~= y2, "rotating spawnPickCursor must advance across candidates")
    end)

    it("T2: queries both near [35..85] and far [85..125] rings so frontal horizon populates with dense near ring",
        function()
            local player = mock.createPlayer("CJ", "SER_CJ", { pos = { 0, 0, 13.5 } })
            local denseNodes = {}
            local nextId = 9000
            -- 80 dense near nodes at 40..75m behind/flanking player (y <= 0)
            for i = 1, 80 do
                nextId = nextId + 1
                local r = 40 + ((i - 1) % 36)
                local angle = math.pi + (math.pi * ((i - 1) / 79))
                table.insert(denseNodes, {
                    id = nextId,
                    type = "ped",
                    x = math.cos(angle) * r,
                    y = math.sin(angle) * r,
                    z = 13.5,
                    neighbors = { nextId },
                })
            end
            -- 20 far frontal horizon nodes at 90..115m ahead of player (y > 0)
            for i = 1, 20 do
                nextId = nextId + 1
                local r = 90 + ((i - 1) % 25)
                local angle = (math.pi * 0.25) + (math.pi * 0.5 * ((i - 1) / 19))
                table.insert(denseNodes, {
                    id = nextId,
                    type = "ped",
                    x = math.cos(angle) * r,
                    y = math.sin(angle) * r,
                    z = 13.5,
                    neighbors = { nextId },
                })
            end

            setupCoreAndNavMocks({
                ped_density = 1.0,
                pedNodes = denseNodes,
            })

            -- Override getNodesInRing to sort ascending by distance and truncate at limit (like real gtasa_nav)
            local ringQueries = {}
            mock.registerExport("gtasa_nav", "getNodesInRing", function(nodeType, cx, cy, _cz, minR, maxR, limit)
                if nodeType ~= "ped" then
                    return {}
                end
                table.insert(ringQueries, { minR = minR, maxR = maxR, limit = limit })
                local matched = {}
                for i = 1, #denseNodes do
                    local n = denseNodes[i]
                    local dx = n.x - cx
                    local dy = n.y - cy
                    local d = math.sqrt((dx * dx) + (dy * dy))
                    if d >= minR and d <= maxR then
                        table.insert(matched, { node = n, d = d })
                    end
                end
                table.sort(matched, function(a, b)
                    return a.d < b.d
                end)
                local out = {}
                local cap = limit or #matched
                for i = 1, math.min(#matched, cap) do
                    out[i] = matched[i].node
                end
                return out
            end)

            loadPedsMain()
            mock.triggerServerEvent(player, "gtasa:peds:updateCameraYaw", resourceRoot, 0, 1)
            mock.advanceTime(1200)

            -- Must query BOTH near [35, 85] and far [85, 125] rings
            local sawNear, sawFar = false, false
            for i = 1, #ringQueries do
                local q = ringQueries[i]
                if q.minR == 35 and q.maxR == 85 then
                    sawNear = true
                elseif q.minR == 85 and q.maxR == 125 then
                    sawFar = true
                end
            end
            assert_true(sawNear, "must query near ring [35, 85]")
            assert_true(sawFar, "must query far horizon ring [85, 125]")

            local peds = getElementsByType("ped")
            assert_eq(#peds, 35)
            local nearCount, farAheadCount = 0, 0
            for i = 1, #peds do
                local px, py = getElementPosition(peds[i])
                local d = math.sqrt((px * px) + (py * py))
                if d < 85 then
                    nearCount = nearCount + 1
                elseif d >= 85 and py > 0 then
                    farAheadCount = farAheadCount + 1
                end
            end
            assert_true(nearCount > 0, "must populate near off-frustum ring")
            assert_true(farAheadCount > 0, "must populate frontal horizon ring ahead of player")
        end
    )
end)

describe("gtasa_peds :: client/c_peds_sync", function()
    local controlHistory
    local syncerMap

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        controlHistory = {}
        syncerMap = {}

        local lp = mock.createPlayer("Local", "SER_LOC", { pos = { 0, 0, 0 } })
        _G.localPlayer = lp
        _G.isElementSyncer = function(elem)
            return syncerMap[elem] == true
        end
        _G.setPedControlState = function(ped, ctrl, val)
            controlHistory[ped] = controlHistory[ped] or {}
            controlHistory[ped][ctrl] = val
            return true
        end
    end)

    it("controls only synced peds across walk, flee, and fight_melee and throttles gunfire", function()
        loadPedsDataAndLogic()
        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        local pedSynced = createPed(10, 10, 0, 0)
        local pedUnsynced = createPed(11, 20, 0, 0)
        local target = mock.createPlayer("Target", "SER_TGT", { pos = { 10, 1, 0 } })

        syncerMap[pedSynced] = true
        syncerMap[pedUnsynced] = false

        -- Receive walk state for both
        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = pedSynced,
            mode = "walk",
            waypoints = { { x = 10, y = 20, z = 0 } },
        })
        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = pedUnsynced,
            mode = "walk",
            waypoints = { { x = 20, y = 20, z = 0 } },
        })

        mock.advanceTime(160)
        assert_true(controlHistory[pedSynced] and controlHistory[pedSynced].forwards == true)
        assert_true(controlHistory[pedSynced].walk == true)
        assert_nil(controlHistory[pedUnsynced], "unsynced ped must not be controlled")

        -- Flee moves away from threat
        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = pedSynced,
            mode = "flee",
            threatX = 10,
            threatY = -10,
        })
        mock.advanceTime(160)
        assert_true(controlHistory[pedSynced].sprint == true)
        local _, _, rzFlee = getElementRotation(pedSynced)
        assert_near(rzFlee, 0, 1e-4) -- facing North (+Y), away from (10, -10)

        -- Fight melee at close range (< 2.2m) punches target
        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = pedSynced,
            mode = "fight_melee",
            target = target,
        })
        mock.advanceTime(160)
        assert_true(controlHistory[pedSynced].fire == true)

        -- Local gunfire notification is registered and throttled
        addEvent("gtasa:peds:reportGunfire", true)
        local gunfireCount = 0
        addEventHandler("gtasa:peds:reportGunfire", resourceRoot, function()
            gunfireCount = gunfireCount + 1
        end)
        triggerEvent("onClientPlayerWeaponFire", _G.localPlayer, 24, 10, 10, 0, 0, 0)
        triggerEvent("onClientPlayerWeaponFire", _G.localPlayer, 24, 9, 10, 0, 0, 0)
        assert_eq(gunfireCount, 1)

        mock.advanceTime(1500)
        triggerEvent("onClientExplosion", _G.localPlayer, 0, 0, 0, 0)
        assert_eq(gunfireCount, 2)
    end)

    it("M3-client: selects forward waypoint on walk handoff instead of regressing to wpIdx=1", function()
        loadPedsDataAndLogic()
        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        -- Ped is at (0, 25), already past wp1 (0,0) and wp2 (0,20), moving toward wp3 (0,40)
        local ped = createPed(10, 0, 25, 0)
        syncerMap[ped] = true

        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = ped,
            mode = "walk",
            waypoints = {
                { id = 1, x = 0, y = 0, z = 0 },
                { id = 2, x = 0, y = 20, z = 0 },
                { id = 3, x = 0, y = 40, z = 0 },
                { id = 4, x = 0, y = 60, z = 0 },
            },
        })

        mock.advanceTime(160)
        local _, _, rz = getElementRotation(ped)
        -- Heading to (0, 40) from (0, 25) is North = 0 deg (NOT 180 deg back to (0, 20) or (0, 0))
        assert_near(rz, 0, 1e-4)

        -- Reaching (0, 40) advances forward to (0, 60)
        setElementPosition(ped, 0, 39, 0)
        mock.advanceTime(120)
        local _, _, rzNext = getElementRotation(ped)
        assert_near(rzNext, 0, 1e-4)
    end)

    it("M4-client: sends explosion coordinates when <= 120m and drops explosions > 120m", function()
        loadPedsDataAndLogic()
        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        addEvent("gtasa:peds:reportGunfire", true)
        local captured = {}
        addEventHandler("gtasa:peds:reportGunfire", resourceRoot, function(kind, ex, ey, ez)
            table.insert(captured, { kind = kind, ex = ex, ey = ey, ez = ez })
        end)

        -- Valid explosion at 80m
        triggerEvent("onClientExplosion", _G.localPlayer, 80, 0, 5, 0)
        assert_eq(#captured, 1)
        assert_eq(captured[1].kind, "explosion")
        assert_eq(captured[1].ex, 80)
        assert_eq(captured[1].ey, 0)
        assert_eq(captured[1].ez, 5)

        -- Out-of-range explosion at 150m (> 120m) is ignored client-side
        mock.advanceTime(1500)
        triggerEvent("onClientExplosion", _G.localPlayer, 150, 0, 0, 0)
        assert_eq(#captured, 1)
    end)

    it("M3-client: clears controls and requests waypoints throttled when #wps == 0 in walk mode", function()
        loadPedsDataAndLogic()
        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        local ped = createPed(10, 0, 0, 0)
        syncerMap[ped] = true

        addEvent("gtasa:peds:requestWaypoints", true)
        local requests = {}
        addEventHandler("gtasa:peds:requestWaypoints", resourceRoot, function(reqPed)
            table.insert(requests, reqPed)
        end)

        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = ped,
            mode = "walk",
            waypoints = {},
        })

        -- First sync tick triggers requestWaypoints and clears controls
        mock.advanceTime(160)
        assert_eq(#requests, 1)
        assert_eq(requests[1], ped)
        assert_false(controlHistory[ped].forwards)
        assert_false(controlHistory[ped].walk)
        assert_false(controlHistory[ped].sprint)
        assert_false(controlHistory[ped].fire)

        -- Subsequent ticks within 1000ms cooldown are throttled.
        mock.advanceTime(160)
        assert_eq(#requests, 1)
        mock.advanceTime(800)
        assert_eq(#requests, 1)

        -- Once cooldown (>= 1000ms) elapses, the next sync tick requests again.
        mock.advanceTime(160)
        assert_eq(#requests, 2)
        assert_eq(requests[2], ped)
    end)

    it("computes clockwise ped camera rotation and guides walking without jittering element rotation", function()
        local Data = loadPedsDataAndLogic()
        assert_near(Data.computePedCameraRotation(0, 10), 0, 1e-4)
        assert_near(Data.computePedCameraRotation(10, 0), 90, 1e-4)
        assert_near(Data.computePedCameraRotation(0, -10), 180, 1e-4)
        assert_near(Data.computePedCameraRotation(-10, 0), 270, 1e-4)

        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        local ped = createPed(10, 0, 0, 0)
        syncerMap[ped] = true

        local setElemRotCalls = 0
        local origSetElemRot = _G.setElementRotation
        _G.setElementRotation = function(el, rx, ry, rz)
            if el == ped then
                setElemRotCalls = setElemRotCalls + 1
            end
            return origSetElemRot(el, rx, ry, rz)
        end

        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = ped,
            mode = "walk",
            waypoints = {
                { id = 1, x = 20, y = 0, z = 0 },
                { id = 2, x = 40, y = 0, z = 0 },
            },
        })

        -- Tick 1 initializes body rotation once and sets camera rotation East (90 deg)
        mock.advanceTime(160)
        assert_near(getPedCameraRotation(ped), 90, 1e-4)
        assert_eq(setElemRotCalls, 1)

        -- Subsequent walk ticks update camera rotation smoothly without re-snapping setElementRotation
        mock.advanceTime(160)
        mock.advanceTime(160)
        assert_near(getPedCameraRotation(ped), 90, 1e-4)
        assert_eq(setElemRotCalls, 1)
    end)

    it("reports onClientPedDamage on resourceRoot for melee, gunfire, and runover >=20km/h while filtering noise",
        function()
            loadPedsDataAndLogic()
            dofile(PEDS_DIR .. "client/c_peds_sync.lua")

            addEvent("gtasa:peds:reportPedDamage", true)
            local reports = {}
            addEventHandler("gtasa:peds:reportPedDamage", resourceRoot, function(ped, kind, weapon, loss)
                table.insert(reports, { ped = ped, kind = kind, weapon = weapon, loss = loss })
            end)

            local ped1 = createPed(10, 5, 0, 0)
            local ped2 = createPed(11, 8, 0, 0)
            local otherPlayer = mock.createPlayer("Other", "SER_OTH", { pos = { 5, 0, 0 } })

            -- 1) Ignore damage dealt by another player
            triggerEvent("onClientPedDamage", ped1, otherPlayer, 0, 3, 15)
            assert_eq(#reports, 0)

            -- 2) Melee hit by localPlayer (weapon 0 <= 15) -> "melee"
            triggerEvent("onClientPedDamage", ped1, _G.localPlayer, 0, 3, 12)
            assert_eq(#reports, 1)
            assert_eq(reports[1].ped, ped1)
            assert_eq(reports[1].kind, "melee")
            assert_eq(reports[1].weapon, 0)

            -- Throttle 300ms per ped blocks immediate duplicate on ped1, but allows ped2
            triggerEvent("onClientPedDamage", ped1, _G.localPlayer, 0, 3, 12)
            assert_eq(#reports, 1)

            -- 3) Gunfire by localPlayer on ped2 -> "gunfire"
            triggerEvent("onClientPedDamage", ped2, _G.localPlayer, 24, 3, 35)
            assert_eq(#reports, 2)
            assert_eq(reports[2].ped, ped2)
            assert_eq(reports[2].kind, "gunfire")
            assert_eq(reports[2].weapon, 24)

            -- 4) Runover by vehicle driven by localPlayer: < 20 km/h and loss < 10 is ignored
            mock.advanceTime(350)
            local veh = createVehicle(411, 5, 0, 0)
            warpPedIntoVehicle(_G.localPlayer, veh, 0)
            setElementVelocity(veh, 0.02, 0, 0) -- 3.6 km/h (< 20 km/h)
            triggerEvent("onClientPedDamage", ped1, veh, 50, 3, 4) -- loss 4 < 10
            assert_eq(#reports, 2, "low-speed bump (<20 km/h and loss <10) must be ignored")

            -- Speed >= 20 km/h (0.15 * 180 = 27 km/h) triggers "runover" even with small loss
            setElementVelocity(veh, 0.15, 0, 0)
            triggerEvent("onClientPedDamage", ped1, veh, 50, 3, 4)
            assert_eq(#reports, 3)
            assert_eq(reports[3].kind, "runover")
        end
    )

    it("controls fight_gun peds with LOS check, 900ms draw delay, aim spread, and SMG/pistol bursts", function()
        loadPedsDataAndLogic()
        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        local ped = createPed(102, 0, 0, 0)
        local target = mock.createPlayer("Target", "SER_TGT", { pos = { 0, 15, 0 } })
        syncerMap[ped] = true

        local losBlocked = true
        local losCalls = {}
        local wallElem = createElement("object")
        local hitVeh = nil
        mock.setProcessLineOfSightHandler(function(...)
            losCalls[#losCalls + 1] = {
                argc = select("#", ...),
                arg14 = select(14, ...),
                arg15 = select(15, ...),
            }
            if hitVeh ~= nil then
                return true, 0, 14, 0, hitVeh
            end
            if losBlocked then
                return true, 0, 7, 0, wallElem
            end
            return false
        end)

        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = ped,
            mode = "fight_gun",
            target = target,
            weaponId = 28, -- Uzi SMG (3 ticks ON / 2 ticks OFF)
            combatStartedAt = getTickCount(),
        })

        -- 1) LOS blocked: advances toward target without aiming or firing
        mock.advanceTime(160)
        assert_true(#losCalls >= 1)
        assert_eq(losCalls[1].argc, 15, "processLineOfSight must receive 8 booleans + ignoredElement at slot 15")
        assert_eq(type(losCalls[1].arg14), "boolean")
        assert_eq(losCalls[1].arg15, ped)
        assert_false(controlHistory[ped].aim_weapon)
        assert_false(controlHistory[ped].fire)
        assert_true(controlHistory[ped].forwards)
        assert_true(controlHistory[ped].sprint)

        -- 2) Clear LOS, still within 900ms draw delay (at 240ms): aims with spread, does NOT fire yet
        losBlocked = false
        mock.advanceTime(160)
        assert_true(controlHistory[ped].aim_weapon)
        assert_false(controlHistory[ped].fire)
        assert_not_nil(ped.aimTarget)

        -- 3) Advance past 900ms draw delay -> SMG fires 3 ticks ON, 2 ticks OFF
        mock.advanceTime(640) -- total 960ms >= 900ms (tick 1 after delay)
        assert_true(controlHistory[ped].aim_weapon)
        assert_true(controlHistory[ped].fire)

        mock.advanceTime(160) -- tick 2 ON
        assert_true(controlHistory[ped].fire)
        mock.advanceTime(160) -- tick 3 ON
        assert_true(controlHistory[ped].fire)
        mock.advanceTime(160) -- tick 4 OFF
        assert_false(controlHistory[ped].fire)
        mock.advanceTime(160) -- tick 5 OFF
        assert_false(controlHistory[ped].fire)
        mock.advanceTime(160) -- tick 6 ON
        assert_true(controlHistory[ped].fire)

        -- 4) Target inside a vehicle -> LOS ray hitting target's occupied vehicle MUST still allow firing
        local targetVeh = createVehicle(411, 0, 15, 0)
        warpPedIntoVehicle(target, targetVeh, 0)
        hitVeh = targetVeh
        mock.advanceTime(160) -- tick 7 ON
        assert_true(controlHistory[ped].aim_weapon, "armed ped must aim when LOS hits target's vehicle")
        assert_true(controlHistory[ped].fire, "armed ped must fire at driver inside vehicle (runover retaliation)")
        removePedFromVehicle(target)
        hitVeh = nil

        -- Semi-auto pistol (weapon 22) alternates fire pulse ON/OFF after draw delay
        local pedPistol = createPed(103, 0, 0, 0)
        syncerMap[pedPistol] = true
        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = pedPistol,
            mode = "fight_gun",
            target = target,
            weaponId = 22,
            combatStartedAt = getTickCount(),
        })
        mock.advanceTime(960) -- >= 900ms draw delay -> tick 1 ON
        assert_true(controlHistory[pedPistol].aim_weapon)
        assert_true(controlHistory[pedPistol].fire)
        mock.advanceTime(160) -- tick 2 OFF
        assert_false(controlHistory[pedPistol].fire)
        mock.advanceTime(160) -- tick 3 ON
        assert_true(controlHistory[pedPistol].fire)

        -- Despawn clears aim_weapon and fire
        triggerEvent("gtasa:pedSyncState", resourceRoot, { ped = ped, mode = "despawn" })
        assert_false(controlHistory[ped].aim_weapon)
        assert_false(controlHistory[ped].fire)
    end)

    it("staggers fight_melee ped for 750ms on hit and enforces 700ms punch cooldown without rotation snap", function()
        loadPedsDataAndLogic()
        dofile(PEDS_DIR .. "client/c_peds_sync.lua")

        local ped = createPed(10, 0, 0, 0)
        setElementHealth(ped, 65)
        local target = mock.createPlayer("Target", "SER_TGT", { pos = { 0, 1.5, 0 } })
        syncerMap[ped] = true

        local setElemRotCalls = 0
        local origSetElemRot = _G.setElementRotation
        _G.setElementRotation = function(el, rx, ry, rz)
            if el == ped then
                setElemRotCalls = setElemRotCalls + 1
            end
            return origSetElemRot(el, rx, ry, rz)
        end

        triggerEvent("gtasa:pedSyncState", resourceRoot, {
            ped = ped,
            mode = "fight_melee",
            target = target,
        })

        -- Tick 1 (t=120): immediate first punch + single initial body rotation
        mock.advanceTime(160)
        assert_true(controlHistory[ped].fire)
        assert_eq(setElemRotCalls, 1)

        -- Ticks 2..5 remain below the 700ms cooldown, no rot snap.
        for _ = 1, 4 do
            mock.advanceTime(160)
            assert_false(controlHistory[ped].fire)
            assert_eq(setElemRotCalls, 1)
        end

        -- Tick 7 (t=840 >= 820): second punch fires without snapping setElementRotation
        mock.advanceTime(160)
        assert_true(controlHistory[ped].fire)
        assert_eq(setElemRotCalls, 1)

        -- Hit at t=840 triggers 750ms stagger (until t=1590); target steps back to verify forwards/sprint stay false
        setElementPosition(target, 0, 5.0, 0)
        triggerEvent("onClientPedDamage", ped, _G.localPlayer, 0, 3, 12)

        -- Ticks at t=960, 1080, 1200, 1320, 1440, 1560 (all < 1590): staggered
        for _ = 1, 4 do
            mock.advanceTime(160)
            assert_false(controlHistory[ped].fire)
            assert_false(controlHistory[ped].forwards)
            assert_false(controlHistory[ped].sprint)
            assert_eq(setElemRotCalls, 1)
        end

        -- At t=1680 (>= 1590 and >= 840+700): stagger over, target in punch range -> resumes punching
        setElementPosition(target, 0, 1.5, 0)
        mock.advanceTime(160)
        assert_true(controlHistory[ped].fire)
        assert_eq(setElemRotCalls, 1)

        -- Fallback health drop without onClientPedDamage also triggers 750ms stagger (at t=1800 -> until t=2550)
        setElementPosition(target, 0, 5.0, 0)
        setElementHealth(ped, 40)
        for _ = 1, 4 do
            mock.advanceTime(160) -- remains within the 750ms stagger window
            assert_false(controlHistory[ped].fire)
            assert_false(controlHistory[ped].forwards)
        end

        -- At t=2640 (>= 2550): resumes combat
        setElementPosition(target, 0, 1.5, 0)
        mock.advanceTime(320)
        assert_true(controlHistory[ped].fire)
    end)

    it("S2-client: syncs camera forward vector on first tick, >=12deg turn after 250ms, and 4000ms keepalive",
        function()
            loadPedsDataAndLogic()

            local camLx, camLy = 0, 10
            _G.getCameraMatrix = function()
                return 0, 0, 2, camLx, camLy, 2
            end

            addEvent("gtasa:peds:updateCameraYaw", true)
            local yawEvents = {}
            addEventHandler("gtasa:peds:updateCameraYaw", resourceRoot, function(fx, fy)
                table.insert(yawEvents, { fx = fx, fy = fy })
            end)

            dofile(PEDS_DIR .. "client/c_peds_sync.lua")

            -- First tick sends initial camera look vector (North: 0, 1)
            mock.advanceTime(160)
            assert_eq(#yawEvents, 1)
            assert_near(yawEvents[1].fx, 0, 1e-4)
            assert_near(yawEvents[1].fy, 1, 1e-4)

            -- Large turn within 250ms cooldown (160ms) does NOT send yet
            camLx, camLy = 10, 0 -- East (90 deg turn)
            mock.advanceTime(160)
            assert_eq(#yawEvents, 1)

            -- After >= 250ms cooldown (320ms), >= 12 deg turn sends East (1, 0)
            mock.advanceTime(160)
            assert_eq(#yawEvents, 2)
            assert_near(yawEvents[2].fx, 1, 1e-4)
            assert_near(yawEvents[2].fy, 0, 1e-4)

            -- 13 deg turn after >= 250ms triggers send (dot < 0.9781)
            camLx = math.cos(math.rad(13))
            camLy = math.sin(math.rad(13))
            mock.advanceTime(320)
            assert_eq(#yawEvents, 3)

            -- Small turn (< 12 deg, ~5.7 deg) does not trigger early send before 4000ms keepalive
            local baseAngle = math.rad(18.7)
            camLx = math.cos(baseAngle)
            camLy = math.sin(baseAngle)
            mock.advanceTime(1600)
            assert_eq(#yawEvents, 3)

            -- Reaching >= 4000ms since last send triggers keepalive send
            mock.advanceTime(2560)
            assert_eq(#yawEvents, 4)

            _G.getCameraMatrix = nil
        end
    )
end)
