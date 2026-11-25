-- luacheck: globals describe it beforeEach afterEach assert_eq assert_neq assert_true assert_false
-- luacheck: globals assert_nil assert_not_nil assert_near assert_match
-- luacheck: globals root resourceRoot exports
-- luacheck: globals isElement getElementType getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementInterior getElementDimension getElementHealth setElementHealth
-- luacheck: globals getPlayerMoney setPlayerMoney getPlayerWantedLevel
-- luacheck: globals createVehicle destroyElement warpPedIntoVehicle removePedFromVehicle
-- luacheck: globals giveWeapon getPedWeapon getPedTotalAmmo killPed
-- luacheck: globals addEventHandler removeEventHandler triggerEvent
-- luacheck: globals dbConnect dbQuery dbPoll
-- Strict Lua 5.1.5 Cross-Resource E2E Integration Suite (6 isolated MTA VMs)

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
    mock.installGlobals()
end

local RESOURCE_BASE = "resources/[gtasa-world]/"

local RESOURCE_DEFS = {
    {
        name = "gtasa_core",
        entry = RESOURCE_BASE .. "gtasa_core/server/s_main.lua",
        exports = {
            "getConfig",
            "setConfig",
            "getAllConfig",
            "getSpatialClusters",
            "reserveSlot",
            "releaseSlot",
            "getPoolUsage",
            "getPlayerProfile",
            "savePlayerProfile",
            "adjustPlayerMoney",
            "chargeFee",
            "getRegionAt",
        },
    },
    {
        name = "gtasa_nav",
        preloads = {
            RESOURCE_BASE .. "gtasa_nav/server/s_fallback_graph.lua",
            RESOURCE_BASE .. "gtasa_nav/server/s_nav_logic.lua",
        },
        entry = RESOURCE_BASE .. "gtasa_nav/server/s_main.lua",
        exports = {
            "isLoaded",
            "getStats",
            "getNodeById",
            "findNearestNode",
            "getNodesInRing",
            "getNextNode",
            "findPath",
            "findPathCoords",
        },
    },
    {
        name = "gtasa_world",
        entry = RESOURCE_BASE .. "gtasa_world/server/s_main.lua",
        exports = {
            "getNearestHospital",
            "getNearestPoliceStation",
            "triggerBustedRespawn",
            "isEmergencyVehicle",
            "getStoreRobberyState",
        },
    },
    {
        name = "gtasa_traffic",
        entry = RESOURCE_BASE .. "gtasa_traffic/server/s_main.lua",
        exports = {
            "getActiveTrafficCount",
            "isTrafficVehicle",
            "isTrafficPed",
            "despawnTrafficEntity",
        },
    },
    {
        name = "gtasa_peds",
        entry = RESOURCE_BASE .. "gtasa_peds/server/s_main.lua",
        exports = {
            "getActivePedCount",
            "isCivilianPed",
            "triggerPanicAt",
        },
    },
    {
        name = "gtasa_police",
        entry = RESOURCE_BASE .. "gtasa_police/server/s_main.lua",
        exports = {
            "getWantedLevel",
            "setWantedLevel",
            "addCrime",
            "clearWantedLevel",
            "isPolicePed",
            "isPoliceVehicle",
            "getActivePoliceCount",
        },
    },
}

local function loadResourceVM(def, opts)
    local resEnv = {}
    setmetatable(resEnv, { __index = _G })

    resEnv.dofile = function(path)
        local sub = assert(loadfile(path))
        setfenv(sub, resEnv)
        local result = sub()
        if opts and opts.poolOpts and def.name == "gtasa_core"
            and path == (RESOURCE_BASE .. "gtasa_core/server/s_pool_logic.lua")
            and type(resEnv.GtasaPoolLogic) == "table" then
            local origCreate = resEnv.GtasaPoolLogic.createManager
            resEnv.GtasaPoolLogic.createManager = function(createOpts)
                return origCreate(createOpts or opts.poolOpts)
            end
        end
        return result
    end

    if type(def.preloads) == "table" then
        for i = 1, #def.preloads do
            resEnv.dofile(def.preloads[i])
        end
    end

    local chunk = assert(loadfile(def.entry))
    setfenv(chunk, resEnv)
    chunk()

    for i = 1, #def.exports do
        local fnName = def.exports[i]
        local fn = resEnv[fnName]
        assert(type(fn) == "function", "Missing export " .. def.name .. ":" .. fnName)
        mock.registerExport(def.name, fnName, fn)
    end

    return resEnv
end

local function loadWorldStack(opts)
    local vms = {}
    for i = 1, #RESOURCE_DEFS do
        local def = RESOURCE_DEFS[i]
        vms[def.name] = loadResourceVM(def, opts)
    end
    triggerEvent("onResourceStart", resourceRoot)
    return vms
end

local function dist2D(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    return math.sqrt((dx * dx) + (dy * dy))
end

local function findNearestMarkerAt(x, y, maxDist, interior)
    local markers = getElementsByType("marker")
    local best = nil
    local bestD = maxDist or 5.0
    for i = 1, #markers do
        local m = markers[i]
        if interior == nil or getElementInterior(m) == interior then
            local mx, my = getElementPosition(m)
            local d = dist2D(x, y, mx, my)
            if d <= bestD then
                bestD = d
                best = m
            end
        end
    end
    return best
end

local function findClerkPedAt(x, y, interior)
    local peds = getElementsByType("ped")
    local best = nil
    local bestD = 8.0
    for i = 1, #peds do
        local ped = peds[i]
        if getElementInterior(ped) == interior then
            local px, py = getElementPosition(ped)
            local d = dist2D(x, y, px, py)
            if d <= bestD then
                bestD = d
                best = ped
            end
        end
    end
    return best
end

local function findClientEventsByName(eventName)
    local out = {}
    local evs = mock.getClientEvents()
    for i = 1, #evs do
        if evs[i].name == eventName then
            out[#out + 1] = evs[i]
        end
    end
    return out
end

local function findChatMessageSince(startIndex, needle)
    local chatLog = mock.getChatLog()
    for i = (startIndex or 0) + 1, #chatLog do
        local text = chatLog[i].text
        if type(text) == "string" and string.find(text, needle, 1, true) then
            return text
        end
    end
    return nil
end

local function queryPlayerRow(accountKey)
    local db = dbConnect("sqlite", ":/gtasa_world.db")
    assert_not_nil(db, "expected SQLite mock connection")
    local qh = dbQuery(
        db,
        "SELECT x, y, z, interior, money, weapons_json FROM players WHERE account_key = ?",
        accountKey
    )
    assert_not_nil(qh, "expected valid dbQuery handle for players")
    local rows = dbPoll(qh, -1)
    assert_true(type(rows) == "table", "expected dbPoll rows table")
    return rows[1]
end

local function countAngryMeleeOnDamage(attacker)
    local angryTriggered = 0
    local tested = 0
    local allPeds = getElementsByType("ped")
    for i = 1, #allPeds do
        local ped = allPeds[i]
        if exports.gtasa_peds:isCivilianPed(ped) then
            tested = tested + 1
            mock.setElementSyncer(ped, attacker)
            mock.clearClientEvents()
            triggerEvent("onPedDamage", ped, attacker, 0, 3, 10)
            local evs = findClientEventsByName("gtasa:pedSyncState")
            for j = 1, #evs do
                local pkt = evs[j].args[1]
                if type(pkt) == "table" and pkt.ped == ped and pkt.mode == "fight_melee" then
                    angryTriggered = angryTriggered + 1
                end
            end
        end
    end
    return angryTriggered, tested
end

local function buildSyntheticGridGraph(centers)
    local lines = { "GTASANAV 1" }
    local nextVId = 1
    local nextPId = 10001
    for cIdx = 1, #centers do
        local c = centers[cIdx]
        local vIds = {}
        local pIds = {}
        for i = 1, 16 do
            vIds[i] = nextVId
            nextVId = nextVId + 1
            pIds[i] = nextPId
            nextPId = nextPId + 1
        end
        for i = 1, 16 do
            local angle = (i - 1) * (2 * math.pi / 16)
            local r = c.radius or 135
            local vx = c.x + math.cos(angle) * r
            local vy = c.y + math.sin(angle) * r
            local prevV = vIds[((i - 2) % 16) + 1]
            local nextV = vIds[(i % 16) + 1]
            lines[#lines + 1] = string.format(
                "V,%d,%.2f,%.2f,%.2f,2,1,0,%d;%d",
                vIds[i],
                vx,
                vy,
                c.z,
                prevV,
                nextV
            )

            local px = c.x + math.cos(angle) * 110
            local py = c.y + math.sin(angle) * 110
            local prevP = pIds[((i - 2) % 16) + 1]
            local nextP = pIds[(i % 16) + 1]
            lines[#lines + 1] = string.format(
                "P,%d,%.2f,%.2f,%.2f,1,1,0,%d;%d",
                pIds[i],
                px,
                py,
                c.z,
                prevP,
                nextP
            )
        end
    end
    return table.concat(lines, "\n")
end

describe("Cross-Resource E2E Integration (6 isolated VMs)", function()
    local origRandom = math.random

    beforeEach(function()
        -- luacheck: push ignore 122
        math.random = origRandom
        -- luacheck: pop
        mock.reset()
        mock.installGlobals()
        math.randomseed(12345)
    end)

    afterEach(function()
        -- luacheck: push ignore 122
        math.random = origRandom
        -- luacheck: pop
        triggerEvent("onResourceStop", resourceRoot)
        mock.reset()
    end)

    it("1) Coop restaurant robbery + vehicle accomplice + Pay 'n' Spray clears both players", function()
        loadWorldStack()

        local playerA = mock.createPlayer("Alice", "SER_A", { accountName = "alice_acc" })
        local playerB = mock.createPlayer("Bob", "SER_B", { accountName = "bob_acc" })
        triggerEvent("onPlayerJoin", playerA)
        triggerEvent("onPlayerJoin", playerB)

        assert_eq(getPlayerMoney(playerA), 500)
        assert_eq(exports.gtasa_police:getWantedLevel(playerA), 0)
        assert_eq(exports.gtasa_police:getWantedLevel(playerB), 0)

        -- Player A enters Burger Shot Temple (LS): enter = (1199.2, -918.1, 43.1), interior = 10
        local enterMarker = findNearestMarkerAt(1199.2, -918.1, 3.0, 0)
        assert_not_nil(enterMarker, "burgershot_ls enter marker should exist")
        setElementPosition(playerA, 1199.2, -918.1, 43.1)
        triggerEvent("onMarkerHit", enterMarker, playerA, true)
        assert_eq(getElementInterior(playerA), 10)

        -- Player A equips firearm, aims at clerk at counter (376.5, -67.4, 1001.5)
        giveWeapon(playerA, 24, 30, true)
        setElementPosition(playerA, 376.5, -67.4, 1001.5)
        mock.triggerServerEvent(playerA, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")

        -- Immediate 2 stars from gtasa_police via gtasa:onStoreRobberyStarted
        assert_eq(exports.gtasa_police:getWantedLevel(playerA), 2)
        assert_eq(getPlayerWantedLevel(playerA), 2)
        local st = exports.gtasa_world:getStoreRobberyState("burgershot_ls")
        assert_eq(st.state, "in_progress")

        -- Wait 6000ms for restaurant robbery payout ($250..$800)
        mock.advanceTime(6000)
        local moneyAfterRob = getPlayerMoney(playerA)
        assert_true(moneyAfterRob >= 750 and moneyAfterRob <= 1300, "payout should be in [$250, $800]")
        assert_eq(exports.gtasa_world:getStoreRobberyState("burgershot_ls").state, "cooldown")

        -- Exit Burger Shot back to exterior
        local exitMarker = findNearestMarkerAt(363.4, -74.6, 3.0, 10)
        assert_not_nil(exitMarker, "burgershot_ls exit marker should exist")
        setElementPosition(playerA, 363.4, -74.6, 1001.5)
        triggerEvent("onMarkerHit", exitMarker, playerA, true)
        assert_eq(getElementInterior(playerA), 0)

        -- Player A gets in driver seat, then Player B (0*) enters as passenger -> Accomplice 2*
        local veh = createVehicle(492, 2063.4, -1831.5, 13.5)
        warpPedIntoVehicle(playerA, veh, 0)
        triggerEvent("onPlayerVehicleEnter", playerA, veh, 0, nil)

        warpPedIntoVehicle(playerB, veh, 1)
        triggerEvent("onPlayerVehicleEnter", playerB, veh, 1, nil)

        assert_eq(exports.gtasa_police:getWantedLevel(playerB), 2)
        assert_eq(getPlayerWantedLevel(playerB), 2)

        -- Both enter Pay 'n' Spray Idlewood (2063.4, -1831.5, 13.5) in damaged vehicle
        setElementHealth(veh, 420)
        local pnsMarker = findNearestMarkerAt(2063.4, -1831.5, 3.0, 0)
        assert_not_nil(pnsMarker, "pns_idlewood marker should exist")
        triggerEvent("onMarkerHit", pnsMarker, veh, true)

        assert_eq(getPlayerMoney(playerA), moneyAfterRob - 100)
        assert_eq(getElementHealth(veh), 1000)
        assert_eq(exports.gtasa_police:getWantedLevel(playerA), 0)
        assert_eq(getPlayerWantedLevel(playerA), 0)
        assert_eq(exports.gtasa_police:getWantedLevel(playerB), 0)
        assert_eq(getPlayerWantedLevel(playerB), 0)
    end)

    it("2) Ammu-Nation robbery triggers armed clerk combat, 3 stars, and priority-10 pool eviction", function()
        loadWorldStack({
            poolOpts = {
                maxVehicles = 4,
                maxPeds = 8,
            },
        })

        local evictEvents = {}
        addEventHandler("gtasa:onPoolEvictRequest", root, function(cat, ids)
            evictEvents[#evictEvents + 1] = { category = cat, entityIds = ids }
        end)

        -- Anchor player fills Ganton cluster (2310, -1688, 13.5) with 4 traffic vehicles + 4 civ peds.
        -- Zero-star organic patrols are no longer spawned.
        local anchor = mock.createPlayer("Anchor", "SER_ANC", { pos = { 2310, -1688, 13.5 } })
        triggerEvent("onPlayerJoin", anchor)
        setElementPosition(anchor, 2310, -1688, 13.5)

        mock.advanceTime(2500)
        assert_eq(exports.gtasa_police:getActivePoliceCount(), 0)
        assert_eq(exports.gtasa_traffic:getActiveTrafficCount(), 4)
        assert_eq(exports.gtasa_peds:getActivePedCount(), 4)
        local preUsage = exports.gtasa_core:getPoolUsage("cluster_1")
        assert_eq(preUsage.vehicles.total, 4)
        assert_eq(preUsage.peds.total, 8)

        -- Robber enters Ammu-Nation Market (LS): enter = (1368.3, -1279.8, 13.5), interior = 1
        local robber = mock.createPlayer("Robber", "SER_ROB")
        triggerEvent("onPlayerJoin", robber)
        local enterMarker = findNearestMarkerAt(1368.3, -1279.8, 3.0, 0)
        assert_not_nil(enterMarker)
        setElementPosition(robber, 1368.3, -1279.8, 13.5)
        triggerEvent("onMarkerHit", enterMarker, robber, true)
        assert_eq(getElementInterior(robber), 1)

        giveWeapon(robber, 24, 50, true)
        setElementPosition(robber, 295.6, -38.1, 1001.5)
        mock.clearClientEvents()
        mock.triggerServerEvent(robber, "gtasa:world:aimAtClerk", resourceRoot, "ammu_ls")

        -- Clerk enters combat and police raises to 3 stars
        assert_eq(exports.gtasa_world:getStoreRobberyState("ammu_ls").state, "clerk_combat")
        local combatEvs = findClientEventsByName("gtasa:world:clerkCombat")
        assert_true(#combatEvs >= 1, "clerkCombat event should be sent")
        assert_eq(combatEvs[#combatEvs].args[3], true)
        assert_eq(exports.gtasa_police:getWantedLevel(robber), 3)

        -- Neutralize clerk and claim register ($600..$1500)
        local clerk = findClerkPedAt(295.6, -40.3, 1)
        assert_not_nil(clerk, "ammu_ls clerk ped should exist")
        killPed(clerk, robber, 24)
        assert_eq(exports.gtasa_world:getStoreRobberyState("ammu_ls").state, "register_open")

        local moneyBeforeClaim = getPlayerMoney(robber)
        mock.triggerServerEvent(robber, "gtasa:world:claimRegister", resourceRoot, "ammu_ls")
        local moneyAfterClaim = getPlayerMoney(robber)
        assert_true(
            moneyAfterClaim >= moneyBeforeClaim + 600 and moneyAfterClaim <= moneyBeforeClaim + 1500,
            "ammu register payout should be in [$600, $1500]"
        )

        -- Robber exits Ammu-Nation and enters Ganton cluster (2310, -1688, 13.5)
        mock.advanceTime(1600)
        local exitMarker = findNearestMarkerAt(285.8, -41.5, 3.0, 1)
        assert_not_nil(exitMarker)
        setElementPosition(robber, 285.8, -41.5, 1001.5)
        triggerEvent("onMarkerHit", exitMarker, robber, true)
        assert_eq(getElementInterior(robber), 0)

        setElementPosition(robber, 2315, -1688, 13.5)
        evictEvents = {}
        mock.advanceTime(500)

        -- Police reserved with priority 10, evicted civilian traffic/peds, and kept totals within ceiling
        assert_true(#evictEvents >= 1, "gtasa:onPoolEvictRequest must be emitted")
        local policeUnits = exports.gtasa_police:getActivePoliceCount()
        assert_true(policeUnits >= 1, "police unit should spawn in full cluster via eviction")

        local postUsage = exports.gtasa_core:getPoolUsage("cluster_1")
        assert_true(postUsage.vehicles.police >= 1)
        assert_true(postUsage.vehicles.total <= 4, "vehicles total must not exceed maxVehicles")
        assert_true(postUsage.peds.total <= 8, "peds total must not exceed maxPeds")
        assert_true(
            exports.gtasa_traffic:getActiveTrafficCount() < 2 or exports.gtasa_peds:getActivePedCount() < 2,
            "evicted civilian units must actually despawn"
        )
    end)

    it("3) Angry pedestrian and angry carjacked driver activate fight_melee and 1-star crime", function()
        loadWorldStack()

        local okPed = exports.gtasa_core:setConfig("angry_ped_chance", 1.0)
        local okArmed = exports.gtasa_core:setConfig("armed_ped_chance", 0.0)
        local okDrv = exports.gtasa_core:setConfig("angry_driver_chance", 1.0)
        assert_true(okPed)
        assert_true(okArmed)
        assert_true(okDrv)

        local player = mock.createPlayer("Brawler", "SER_BRL", { pos = { 2310, -1688, 13.5 } })
        triggerEvent("onPlayerJoin", player)
        setElementPosition(player, 2310, -1688, 13.5)
        mock.advanceTime(1500)

        local civPed = nil
        local trafficVeh = nil
        local trafficDriver = nil
        local allPeds = getElementsByType("ped")
        for i = 1, #allPeds do
            local p = allPeds[i]
            if not civPed and exports.gtasa_peds:isCivilianPed(p) then
                civPed = p
            elseif not trafficDriver and exports.gtasa_traffic:isTrafficPed(p) then
                trafficDriver = p
            end
        end
        local allVehs = getElementsByType("vehicle")
        for i = 1, #allVehs do
            local v = allVehs[i]
            if exports.gtasa_traffic:isTrafficVehicle(v) then
                trafficVeh = v
                break
            end
        end
        assert_not_nil(civPed, "expected spawned civilian ped")
        assert_not_nil(trafficVeh, "expected spawned traffic vehicle")
        assert_not_nil(trafficDriver, "expected spawned traffic driver")

        mock.setElementSyncer(civPed, player)
        mock.setElementSyncer(trafficDriver, player)
        setElementPosition(civPed, 2315, -1688, 13.5)

        -- Non-fatal melee hit on angry pedestrian via gtasa:peds:reportPedDamage
        mock.clearClientEvents()
        mock.triggerServerEvent(player, "gtasa:peds:reportPedDamage", resourceRoot, civPed, "melee", 0, 15)

        local pedSyncEvs = findClientEventsByName("gtasa:pedSyncState")
        local foundPedMelee = false
        for i = 1, #pedSyncEvs do
            local pkt = pedSyncEvs[i].args[1]
            if type(pkt) == "table" and pkt.ped == civPed and pkt.mode == "fight_melee" and pkt.target == player then
                foundPedMelee = true
            end
        end
        assert_true(foundPedMelee, "angry pedestrian must switch to fight_melee targeting attacker")
        assert_true(exports.gtasa_police:getWantedLevel(player) >= 1, "ped_assault must raise wanted level")

        exports.gtasa_police:clearWantedLevel(player, "test_reset")
        assert_eq(exports.gtasa_police:getWantedLevel(player), 0)

        -- Carjack angry traffic driver
        mock.clearClientEvents()
        triggerEvent("onVehicleEnter", trafficVeh, player, 0, trafficDriver)
        warpPedIntoVehicle(player, trafficVeh, 0)
        triggerEvent("onPlayerVehicleEnter", player, trafficVeh, 0, trafficDriver)

        assert_false(exports.gtasa_traffic:isTrafficVehicle(trafficVeh), "carjacked vehicle must be promoted")
        assert_eq(exports.gtasa_police:getWantedLevel(player), 1, "carjacking must trigger 1-star crime")

        local npcSyncEvs = findClientEventsByName("gtasa:npcSyncState")
        local foundDriverMelee = false
        for i = 1, #npcSyncEvs do
            local pkt = npcSyncEvs[i].args[1]
            if type(pkt) == "table" and pkt.ped == trafficDriver
                and pkt.mode == "fight_melee" and pkt.target == player then
                foundDriverMelee = true
            end
        end
        assert_true(foundDriverMelee, "angry carjacked driver must enter fight_melee targeting player")
    end)

    it("4) Police dismounts <22m instead of Busted, Wasted fee clamps at $0, and /salvar persists SQLite", function()
        -- luacheck: push globals getPedOccupiedVehicle
        loadWorldStack()

        local p1 = mock.createPlayer("CJ", "SER_CJ1", { accountName = "cj_coop" })
        triggerEvent("onPlayerJoin", p1)

        -- Police pursuit at 2*: cruiser < 22m from stopped/foot player dismounts server-side instead of Busted
        setPlayerMoney(p1, 50)
        setElementPosition(p1, 2495, -1688, 13.5)
        exports.gtasa_police:setWantedLevel(p1, 2, "test_dismount")
        mock.advanceTime(500)

        local cop = nil
        local copVeh = nil
        local allPeds = getElementsByType("ped")
        for i = 1, #allPeds do
            if exports.gtasa_police:isPolicePed(allPeds[i]) then
                cop = allPeds[i]
                copVeh = getPedOccupiedVehicle(cop)
                if isElement(copVeh) then
                    break
                end
            end
        end
        assert_not_nil(cop, "expected spawned police ped")
        assert_not_nil(copVeh, "expected police ped to spawn inside cruiser")

        setElementPosition(copVeh, 2505, -1688, 13.5) -- 10m from p1 (< 22m dismount range)
        setElementPosition(cop, 2505, -1688, 13.5)
        mock.setElementSyncer(cop, p1)
        mock.advanceTime(500)

        assert_eq(getPedOccupiedVehicle(cop), false, "police ped must dismount server-side when target is <22m on foot")
        assert_eq(exports.gtasa_police:getWantedLevel(p1), 2, "player must remain wanted in combat (no Busted)")

        -- Wasted with balance ($50) < $100 hospital fee -> clamped to $0 (never negative!), respawn at LS hospital
        giveWeapon(p1, 22, 50, true)
        setElementPosition(p1, 2495, -1688, 13.5)
        killPed(p1)
        mock.advanceTime(3000)

        assert_eq(exports.gtasa_police:getWantedLevel(p1), 0)
        assert_eq(getPlayerMoney(p1), 0, "hospital fee must never produce negative balance")
        assert_eq(getPedWeapon(p1, 2), 0, "weapons cleared on wasted when keep_weapons_on_wasted=false")
        local hx, hy = getElementPosition(p1)
        local nearestHosp = exports.gtasa_world:getNearestHospital(2495, -1688, 13.5)
        assert_true(dist2D(hx, hy, nearestHosp.x, nearestHosp.y) < 5.0, "player must respawn at nearest hospital")
        exports.gtasa_core:adjustPlayerMoney(p1, 400)
        -- luacheck: pop

        -- Buy Desert Eagle ($800) at Ammu-Nation LS
        exports.gtasa_core:adjustPlayerMoney(p1, 2000) -- $2400
        local ammuEnter = findNearestMarkerAt(1368.3, -1279.8, 3.0, 0)
        assert_not_nil(ammuEnter)
        setElementPosition(p1, 1368.3, -1279.8, 13.5)
        triggerEvent("onMarkerHit", ammuEnter, p1, true)
        setElementPosition(p1, 295.6, -38.1, 1001.5)
        mock.triggerServerEvent(p1, "gtasa:world:buyAmmu", resourceRoot, "deagle", "ammu_ls")

        assert_eq(getPlayerMoney(p1), 1600)
        assert_eq(getPedWeapon(p1, 2), 24)
        assert_eq(getPedTotalAmmo(p1, 2), 35)

        mock.advanceTime(1600)
        local ammuExit = findNearestMarkerAt(285.8, -41.5, 3.0, 1)
        assert_not_nil(ammuExit)
        setElementPosition(p1, 285.8, -41.5, 1001.5)
        triggerEvent("onMarkerHit", ammuExit, p1, true)
        assert_eq(getElementInterior(p1), 0)

        -- Negative control: /salvar outside safehouse must warn and leave SQLite position untouched
        local rowBeforeSalvar = queryPlayerRow("acc:cj_coop")
        assert_not_nil(rowBeforeSalvar, "expected SQLite row persisted by buyAmmu")
        assert_eq(rowBeforeSalvar.interior, 1)

        local chatBeforeFail = #mock.getChatLog()
        mock.executeCommand(p1, "salvar")
        local failMsg = findChatMessageSince(chatBeforeFail, "safehouse")
        assert_not_nil(failMsg, "expected /salvar outside safehouse to notify player")

        local rowAfterFail = queryPlayerRow("acc:cj_coop")
        assert_eq(rowAfterFail.interior, rowBeforeSalvar.interior)
        assert_near(rowAfterFail.x, rowBeforeSalvar.x, 1e-4)
        assert_near(rowAfterFail.y, rowBeforeSalvar.y, 1e-4)
        assert_near(rowAfterFail.z, rowBeforeSalvar.z, 1e-4)

        -- Enter Grove Street Safehouse and save with /salvar
        mock.advanceTime(1600)
        local shEnter = findNearestMarkerAt(2495.3, -1690.7, 3.0, 0)
        assert_not_nil(shEnter)
        setElementPosition(p1, 2495.3, -1690.7, 14.8)
        triggerEvent("onMarkerHit", shEnter, p1, true)
        assert_eq(getElementInterior(p1), 3)

        setElementPosition(p1, 2495.4, -1709.0, 1014.7)
        local chatBeforeSave = #mock.getChatLog()
        mock.executeCommand(p1, "salvar")
        local saveMsg = findChatMessageSince(chatBeforeSave, "Progresso salvo com sucesso na safehouse!")
        assert_not_nil(saveMsg, "expected /salvar inside safehouse to confirm save in chat")

        -- Verify directly in SQLite BEFORE onPlayerQuit that /salvar persisted safehouse state
        local rowAfterSave = queryPlayerRow("acc:cj_coop")
        assert_not_nil(rowAfterSave)
        assert_eq(rowAfterSave.interior, 3)
        assert_near(rowAfterSave.x, 2495.4, 1e-2)
        assert_near(rowAfterSave.y, -1709.0, 1e-2)
        assert_near(rowAfterSave.z, 1014.7, 1e-2)
        assert_eq(rowAfterSave.money, 1600)
        assert_match(rowAfterSave.weapons_json, '"id":24')
        assert_match(rowAfterSave.weapons_json, '"ammo":35')

        local savedX, savedY, savedZ = getElementPosition(p1)
        local savedInt = getElementInterior(p1)

        -- Quit and reconnect with same account -> exact SQLite state restored
        triggerEvent("onPlayerQuit", p1)
        destroyElement(p1)

        local p2 = mock.createPlayer("CJ", "SER_CJ1", { accountName = "cj_coop" })
        triggerEvent("onPlayerJoin", p2)

        assert_eq(getPlayerMoney(p2), 1600)
        assert_eq(getPedWeapon(p2, 2), 24)
        assert_eq(getPedTotalAmmo(p2, 2), 35)
        assert_eq(getElementInterior(p2), savedInt)
        local rx, ry, rz = getElementPosition(p2)
        assert_near(rx, savedX, 1e-2)
        assert_near(ry, savedY, 1e-2)
        assert_near(rz, savedZ, 1e-2)
    end)

    it("5) Runtime /gtasa set updates traffic_density and angry_ped_chance live and /gtasa status reports telemetry",
        function()
            local graphText = buildSyntheticGridGraph({
                { x = 2495, y = -1688, z = 13.5 },
                { x = -2000, y = 2000, z = 10.0 },
                { x = 0, y = 0, z = 10.0 },
            })
            mock.setVirtualFile("assets/nav_graph.dat", graphText)

            loadWorldStack()

            local guest = mock.createPlayer("Guest", "SER_GST", { pos = { 2495, -1688, 13.5 } })
            local admin = mock.createPlayer("Admin", "SER_ADM", {
                accountName = "admin1",
                aclGroup = "Admin",
                pos = { 2495, -1688, 13.5 },
            })
            triggerEvent("onPlayerJoin", guest)
            triggerEvent("onPlayerJoin", admin)

            -- Non-admin must be denied
            mock.executeCommand(guest, "gtasa", "set", "traffic_density", "0.1")
            assert_near(exports.gtasa_core:getConfig("traffic_density"), 1.0, 1e-6)

            -- Default density (1.0) fills all 16 ring nodes around cluster_1 with traffic.
            setElementPosition(guest, 2495, -1688, 13.5)
            setElementPosition(admin, 2495, -1688, 13.5)
            mock.advanceTime(2500)
            local initialTraffic = exports.gtasa_traffic:getActiveTrafficCount()
            assert_eq(initialTraffic, 16)
            assert_eq(exports.gtasa_police:getActivePoliceCount(), 0)

            -- Negative control: /gtasa set angry_ped_chance 0.0 -> fresh peds never enter fight_melee
            mock.executeCommand(admin, "gtasa", "set", "angry_ped_chance", "0.0")
            assert_near(exports.gtasa_core:getConfig("angry_ped_chance"), 0.0, 1e-6)
            setElementPosition(guest, -2000, 2000, 10.0)
            setElementPosition(admin, -2000, 2000, 10.0)
            mock.advanceTime(2500)

            local angryAtZero, testedAtZero = countAngryMeleeOnDamage(admin)
            assert_true(testedAtZero > 0, "expected fresh civilian peds spawned in cluster (-2000, 2000)")
            assert_eq(angryAtZero, 0, "angry_ped_chance=0.0 must produce zero fight_melee reactions")
            exports.gtasa_police:clearWantedLevel(admin)

            -- Discriminant control: /gtasa set traffic_density 0.25 and /gtasa set angry_ped_chance 0.8
            -- Stubbing 0-arg math.random() to 0.5 (>= default 0.35, < 0.8) guarantees default would
            -- roll "calm" while updated 0.8 via gtasa:onConfigChanged deterministically rolls "angry".
            mock.executeCommand(admin, "gtasa", "set", "traffic_density", "0.25")
            mock.executeCommand(admin, "gtasa", "set", "angry_ped_chance", "0.8")
            assert_near(exports.gtasa_core:getConfig("traffic_density"), 0.25, 1e-6)
            assert_near(exports.gtasa_core:getConfig("angry_ped_chance"), 0.8, 1e-6)

            -- Move players to third cluster (0, 0, 10) -> old distant traffic despawns (>190m),
            -- new traffic spawns capped at round(35 * 0.25) = 9, and fresh peds spawn with r = 0.5
            setElementPosition(guest, 0, 0, 10.0)
            setElementPosition(admin, 0, 0, 10.0)
            -- luacheck: push ignore 122
            math.random = function(m, n)
                if m == nil and n == nil then
                    return 0.5
                end
                return origRandom(m, n)
            end
            mock.advanceTime(2500)
            math.random = origRandom
            -- luacheck: pop

            assert_eq(exports.gtasa_traffic:getActiveTrafficCount(), 9)

            local angryAt08, testedAt08 = countAngryMeleeOnDamage(admin)
            assert_true(testedAt08 > 0, "expected fresh civilian peds spawned in cluster (0, 0)")
            assert_eq(
                angryAt08,
                testedAt08,
                "with r=0.5 (>= default 0.35, < 0.8), all fresh peds must enter fight_melee"
            )

            -- Admin runs /gtasa status and checks telemetry string
            mock.executeCommand(admin, "gtasa", "status")
            local chatLog = mock.getChatLog()
            local statusMsg = nil
            for i = #chatLog, 1, -1 do
                if string.find(chatLog[i].text, "[GTASA Status]", 1, true) then
                    statusMsg = chatLog[i].text
                    break
                end
            end
            assert_not_nil(statusMsg, "/gtasa status must emit telemetry message")
            assert_match(statusMsg, "Clusters: 1")
            assert_match(statusMsg, "Vehicles: 9/70")
            assert_match(statusMsg, "Nav: file")
        end
    )

    it("7) Runover via reportPedDamage triggers 1-star ped_assault & 25m panic; self-defense skips kill_civilian",
        function()
            loadWorldStack()

            exports.gtasa_core:setConfig("angry_ped_chance", 0.0)
            exports.gtasa_core:setConfig("armed_ped_chance", 0.0)

            local p1 = mock.createPlayer("Driver", "SER_DRV", { pos = { 2310, -1688, 13.5 } })
            triggerEvent("onPlayerJoin", p1)
            setElementPosition(p1, 2310, -1688, 13.5)
            mock.advanceTime(1500)

            local civPeds = {}
            local allPeds = getElementsByType("ped")
            for i = 1, #allPeds do
                if exports.gtasa_peds:isCivilianPed(allPeds[i]) then
                    civPeds[#civPeds + 1] = allPeds[i]
                end
            end
            assert_true(#civPeds >= 3, "expected at least 3 civilian peds")
            local victimPed = civPeds[1]
            local bystanderNear = civPeds[2]
            local bystanderFar = civPeds[3]

            mock.setElementSyncer(victimPed, p1)
            mock.setElementSyncer(bystanderNear, p1)
            mock.setElementSyncer(bystanderFar, p1)

            setElementPosition(victimPed, 2318, -1688, 13.5) -- 8m from p1
            setElementPosition(bystanderNear, 2335, -1688, 13.5) -- 17m from victimPed (<= 25m panic radius)
            setElementPosition(bystanderFar, 2360, -1688, 13.5) -- 42m from victimPed (> 25m panic radius)

            local car = createVehicle(411, 2310, -1688, 13.5)
            warpPedIntoVehicle(p1, car, 0)

            mock.clearClientEvents()
            mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, victimPed, "runover", 50, 25)

            assert_eq(exports.gtasa_police:getWantedLevel(p1), 1, "runover must trigger 1-star ped_assault")

            local syncEvs = findClientEventsByName("gtasa:pedSyncState")
            local nearPanicked = false
            local farPanicked = false
            for i = 1, #syncEvs do
                local pkt = syncEvs[i].args[1]
                if type(pkt) == "table" and pkt.ped == bystanderNear and pkt.mode == "flee" then
                    nearPanicked = true
                elseif type(pkt) == "table" and pkt.ped == bystanderFar and pkt.mode == "flee" then
                    farPanicked = true
                end
            end
            assert_true(nearPanicked, "civilian within 25m of runover must enter flee")
            assert_false(farPanicked, "civilian outside 25m of runover must not panic")

            -- Self-defense test: provoke an armed ped so gtasa:hostileTarget == p1, clear stars, then kill the ped
            removePedFromVehicle(p1)
            exports.gtasa_core:setConfig("armed_ped_chance", 1.0)
            setElementPosition(p1, 1544, -1672, 13.5)
            mock.advanceTime(2500)

            local armedPed = nil
            local freshPeds = getElementsByType("ped")
            for i = 1, #freshPeds do
                local p = freshPeds[i]
                if exports.gtasa_peds:isCivilianPed(p) then
                    armedPed = p
                    break
                end
            end
            assert_not_nil(armedPed, "expected spawned armed ped")
            mock.setElementSyncer(armedPed, p1)
            setElementPosition(armedPed, 1549, -1672, 13.5)

            mock.advanceTime(500)
            mock.triggerServerEvent(p1, "gtasa:peds:reportPedDamage", resourceRoot, armedPed, "melee", 0, 10)
            exports.gtasa_police:clearWantedLevel(p1, "test_self_defense")
            assert_eq(exports.gtasa_police:getWantedLevel(p1), 0)

            -- Killing the hostile armed ped in self-defense must NOT trigger kill_civilian (stays 0*)
            killPed(armedPed, p1, 24)
            assert_eq(exports.gtasa_police:getWantedLevel(p1), 0, "self-defense kill must not trigger kill_civilian")
        end
    )

    it("8) GTA IV 3-phase pursuit: LKP Search Zone (320m), COOLDOWN_SCOUT evasion patrol, full clearance & coop",
        function()
            local graphText = buildSyntheticGridGraph({
                { x = 2495, y = -1688, z = 13.5, radius = 120 },
                { x = 3100, y = -1688, z = 13.5, radius = 225 },
            })
            mock.setVirtualFile("assets/nav_graph.dat", graphText)
            loadWorldStack()

            local pA = mock.createPlayer("ActiveFugitive", "SER_G4A", { pos = { 2495, -1688, 13.5 } })
            local pB = mock.createPlayer("QuietEscaper", "SER_G4B", { pos = { 2500, -1688, 13.5 } })
            triggerEvent("onPlayerJoin", pA)
            triggerEvent("onPlayerJoin", pB)
            setElementPosition(pA, 2495, -1688, 13.5)
            setElementPosition(pB, 2500, -1688, 13.5)

            exports.gtasa_police:setWantedLevel(pA, 3, "e2e_gta4")
            exports.gtasa_police:setWantedLevel(pB, 3, "e2e_gta4")
            mock.advanceTime(500)
            assert_eq(exports.gtasa_police:getActivePoliceCount(), 4, "3* must spawn 4 units per official curve")

            local copA = nil
            for _, ped in ipairs(getElementsByType("ped")) do
                if exports.gtasa_police:isPolicePed(ped) then
                    copA = ped
                    break
                end
            end
            assert_not_nil(copA)
            setElementPosition(copA, 2515, -1688, 13.5)
            mock.setElementSyncer(copA, pA)

            -- Player B leaves the 320m Search Zone while Player A remains actively pursued
            setElementPosition(pB, 3100, -1688, 13.5)
            for _ = 1, 12 do
                mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
                mock.advanceTime(1000)
            end

            -- Verify Player B received COOLDOWN and spawned exactly 1 COOLDOWN_SCOUT unit near B (140..250m)
            local sawBCooldown = false
            for _, ev in ipairs(findClientEventsByName("gtasa:police:evadeStatus")) do
                if ev.target == pB and ev.args[1].phase == "COOLDOWN" then
                    sawBCooldown = true
                end
            end
            assert_true(sawBCooldown, "Player B exiting 320m Search Zone must enter COOLDOWN")

            local scoutsNearB = 0
            for _, veh in ipairs(getElementsByType("vehicle")) do
                if exports.gtasa_police:isPoliceVehicle(veh) then
                    local vx, vy = getElementPosition(veh)
                    local dB = dist2D(vx, vy, 3100, -1688)
                    if dB <= 260 then
                        scoutsNearB = scoutsNearB + 1
                        assert_true(dB >= 140 and dB <= 250, "COOLDOWN_SCOUT must spawn in 140..250m of Player B")
                    end
                end
            end
            assert_eq(scoutsNearB, 1, "Player B in COOLDOWN must get max 1 COOLDOWN_SCOUT patrol unit")

            for _ = 1, 42 do
                mock.triggerServerEvent(pA, "gtasa:police:reportLOS", resourceRoot, copA, pA, true)
                mock.advanceTime(1000)
            end
            assert_eq(exports.gtasa_police:getWantedLevel(pA), 3, "Player A stays at 3* in ACTIVE_PURSUIT")
            assert_eq(exports.gtasa_police:getWantedLevel(pB), 0, "Player B clears 3* -> 0* after COOLDOWN")
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
