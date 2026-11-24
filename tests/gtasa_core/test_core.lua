-- luacheck: globals root resourceRoot resource exports source sourceResource client eventName this os localPlayer
-- luacheck: globals getRootElement getResourceRootElement getThisResource getResourceFromName getResourceName
-- luacheck: globals getResourceState addPedClothes removePedClothes getPedClothes
-- luacheck: globals createElement createPed createVehicle createMarker createBlip destroyElement isElement
-- luacheck: globals getElementType getElementsByType getElementPosition setElementPosition getElementRotation
-- luacheck: globals setElementRotation getElementVelocity setElementVelocity getElementInterior setElementInterior
-- luacheck: globals getElementDimension setElementDimension getElementHealth setElementHealth getPedArmor setPedArmor
-- luacheck: globals getElementModel setElementModel getElementData setElementData removeElementData getElementSyncer
-- luacheck: globals setElementSyncer isElementInWater isPedDead killPed warpPedIntoVehicle removePedFromVehicle
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat getVehicleOccupants getVehicleOccupant
-- luacheck: globals fixVehicle setVehicleColor getVehicleColor setVehicleDamageProof getPlayerName getPlayerSerial
-- luacheck: globals getPlayerMoney setPlayerMoney givePlayerMoney takePlayerMoney getPlayerWantedLevel
-- luacheck: globals setPlayerWantedLevel giveWeapon takeWeapon takeAllWeapons getPedWeapon getPedTotalAmmo
-- luacheck: globals getPedWeaponSlot setPedWeaponSlot spawnPlayer fadeCamera setCameraTarget setPedAnimation
-- luacheck: globals getPedStat setPedStat getPedGravity setPedGravity
-- luacheck: globals getPlayerAccount getAccountName isGuestAccount aclGetGroup isObjectInACLGroup
-- luacheck: globals hasObjectPermissionTo addEvent addEventHandler removeEventHandler cancelEvent wasEventCancelled
-- luacheck: globals triggerEvent triggerClientEvent triggerServerEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals addCommandHandler removeCommandHandler outputChatBox outputDebugString setTime getTime
-- luacheck: globals setWeather getWeather setMinuteDuration getMinuteDuration get set fileExists fileOpen
-- luacheck: globals fileGetSize fileRead fileIsEOF fileClose dbConnect dbExec dbQuery dbPoll dbFree call
-- luacheck: globals GtasaMath GtasaConfigSchema GtasaCombatLogic GtasaPoolLogic GtasaProfileLogic GtasaCommandsLogic
-- luacheck: globals getConfig setConfig getAllConfig getSpatialClusters reserveSlot releaseSlot getPoolUsage
-- luacheck: globals getPlayerProfile savePlayerProfile adjustPlayerMoney chargeFee getRegionAt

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
local assert_match = runner.assert_match

local CORE_DIR = "resources/[gtasa-world]/gtasa_core/"

local function loadCoreModules()
    GtasaMath = nil
    GtasaConfigSchema = nil
    GtasaCombatLogic = nil
    GtasaPoolLogic = nil
    GtasaProfileLogic = nil
    GtasaCommandsLogic = nil

    local mMath = dofile(CORE_DIR .. "shared/g_math.lua")
    local mSchema = dofile(CORE_DIR .. "shared/g_config_schema.lua")
    local mCombat = dofile(CORE_DIR .. "shared/g_combat_logic.lua")
    local mPool = dofile(CORE_DIR .. "server/s_pool_logic.lua")
    local mProfile = dofile(CORE_DIR .. "server/s_profile_logic.lua")
    local mCommands = dofile(CORE_DIR .. "server/s_commands_logic.lua")
    return mMath, mSchema, mPool, mProfile, mCommands, mCombat
end

local function loadCoreMain()
    loadCoreModules()
    dofile(CORE_DIR .. "server/s_main.lua")
end

describe("gtasa_core :: g_math", function()
    local Math

    beforeEach(function()
        Math = dofile(CORE_DIR .. "shared/g_math.lua")
    end)

    it("computes dist2D and dist3D accurately", function()
        assert_near(Math.dist2D(0, 0, 3, 4), 5.0, 1e-6)
        assert_near(Math.dist2D(-10, -10, -7, -6), 5.0, 1e-6)
        assert_near(Math.dist3D(0, 0, 0, 3, 4, 12), 13.0, 1e-6)
    end)

    it("clamps values and normalizes angles", function()
        assert_eq(Math.clamp(5, 0, 10), 5)
        assert_eq(Math.clamp(-3, 0, 10), 0)
        assert_eq(Math.clamp(25, 0, 10), 10)
        assert_eq(Math.clamp(5, 10, 0), 5)

        assert_near(Math.normalizeAngleDeg(0), 0, 1e-6)
        assert_near(Math.normalizeAngleDeg(360), 0, 1e-6)
        assert_near(Math.normalizeAngleDeg(-90), 270, 1e-6)
        assert_near(Math.normalizeAngleDeg(450), 90, 1e-6)

        assert_near(Math.angleDiffDeg(350, 10), 20, 1e-6)
        assert_near(Math.angleDiffDeg(10, 350), -20, 1e-6)
        assert_near(Math.angleDiffDeg(0, 90), 90, 1e-6)
        assert_near(Math.angleDiffDeg(90, 0), -90, 1e-6)
    end)

    it("classifies San Andreas regions (LS, SF, LV, COUNTRYSIDE)", function()
        -- Los Santos city landmarks
        assert_eq(Math.getRegionAt(2495, -1688, 13), "LS", "Grove Street is LS")
        assert_eq(Math.getRegionAt(1553, -1675, 13), "LS", "Pershing Square is LS")
        assert_eq(Math.getRegionAt(1400, -800, 30), "LS", "Downtown/Mulholland is LS")
        assert_eq(Math.getRegionAt(350, -2050, 8), "LS", "Santa Maria Beach is LS")
        assert_eq(Math.getRegionAt(1950, -2400, 13), "LS", "LS Airport is LS")

        -- Red County towns must be COUNTRYSIDE, not LS
        assert_eq(Math.getRegionAt(200, -200, 10), "COUNTRYSIDE", "Blueberry is COUNTRYSIDE")
        assert_eq(Math.getRegionAt(650, -550, 15), "COUNTRYSIDE", "Dillimore is COUNTRYSIDE")
        assert_eq(Math.getRegionAt(1300, 250, 20), "COUNTRYSIDE", "Montgomery is COUNTRYSIDE")
        assert_eq(Math.getRegionAt(2300, 50, 26), "COUNTRYSIDE", "Palomino Creek is COUNTRYSIDE")

        -- Other cities and countryside
        assert_eq(Math.getRegionAt(-2000, 200, 30), "SF", "San Fierro coordinates")
        assert_eq(Math.getRegionAt(2000, 1500, 10), "LV", "Las Venturas coordinates")
        assert_eq(Math.getRegionAt(-500, -1000, 25), "COUNTRYSIDE", "Countryside coordinates")
    end)
end)

describe("gtasa_core :: g_config_schema", function()
    local Schema

    beforeEach(function()
        Schema = dofile(CORE_DIR .. "shared/g_config_schema.lua")
    end)

    it("validates and parses all 12 runtime parameters with defaults and bounds", function()
        assert_eq(#Schema.KEYS, 12)
        local defaults = Schema.getDefaults()
        assert_eq(defaults.traffic_density, 1.0)
        assert_eq(defaults.ped_density, 1.0)
        assert_eq(defaults.angry_ped_chance, 0.35)
        assert_eq(defaults.angry_driver_chance, 0.30)
        assert_eq(defaults.keep_weapons_on_wasted, false)
        assert_eq(defaults.friendly_fire, true)
        assert_eq(defaults.enable_army_rhino, true)
        assert_eq(defaults.minute_duration_ms, 60000)
        assert_eq(defaults.robbery_cooldown_sec, 300)
        assert_eq(defaults.armed_ped_chance, 0.12)
        assert_eq(defaults.ragdoll_knockback, true)
        assert_eq(defaults.police_radar_cones, true)

        local ok, val = Schema.validateAndParse("traffic_density", "0.5")
        assert_true(ok)
        assert_near(val, 0.5, 1e-6)

        ok, val = Schema.validateAndParse("ped_density", 0.0)
        assert_true(ok)
        assert_near(val, 0.0, 1e-6)

        ok, val = Schema.validateAndParse("angry_ped_chance", "1.0")
        assert_true(ok)
        assert_near(val, 1.0, 1e-6)

        ok, val = Schema.validateAndParse("angry_driver_chance", 0.25)
        assert_true(ok)
        assert_near(val, 0.25, 1e-6)

        ok, val = Schema.validateAndParse("keep_weapons_on_wasted", "true")
        assert_true(ok)
        assert_eq(val, true)

        ok, val = Schema.validateAndParse("friendly_fire", "false")
        assert_true(ok)
        assert_eq(val, false)

        ok, val = Schema.validateAndParse("enable_army_rhino", false)
        assert_true(ok)
        assert_eq(val, false)

        ok, val = Schema.validateAndParse("minute_duration_ms", "15000")
        assert_true(ok)
        assert_eq(val, 15000)

        ok, val = Schema.validateAndParse("robbery_cooldown_sec", "120")
        assert_true(ok)
        assert_eq(val, 120)

        ok, val = Schema.validateAndParse("armed_ped_chance", "0.25")
        assert_true(ok)
        assert_near(val, 0.25, 1e-6)

        ok, val = Schema.validateAndParse("ragdoll_knockback", "false")
        assert_true(ok)
        assert_eq(val, false)

        ok, val = Schema.validateAndParse("police_radar_cones", true)
        assert_true(ok)
        assert_eq(val, true)

        ok, val = Schema.validateAndParse("police_radar_cones", false)
        assert_true(ok)
        assert_eq(val, false)

        ok, val = Schema.validateAndParse("police_radar_cones", "true")
        assert_true(ok)
        assert_eq(val, true)

        ok, val = Schema.validateAndParse("police_radar_cones", "false")
        assert_true(ok)
        assert_eq(val, false)
    end)

    it("rejects unknown keys, out-of-range numbers, NaN, inf, and invalid types", function()
        local ok, val, err = Schema.validateAndParse("unknown_key", 1)
        assert_false(ok)
        assert_nil(val)
        assert_not_nil(err)

        ok = Schema.validateAndParse("__proto__", "1")
        assert_false(ok)

        ok = Schema.validateAndParse("traffic_density", -0.1)
        assert_false(ok)

        ok = Schema.validateAndParse("traffic_density", 1.1)
        assert_false(ok)

        ok = Schema.validateAndParse("traffic_density", 0 / 0)
        assert_false(ok)

        ok = Schema.validateAndParse("traffic_density", math.huge)
        assert_false(ok)

        ok = Schema.validateAndParse("traffic_density", "nan")
        assert_false(ok)

        ok = Schema.validateAndParse("traffic_density", "abc")
        assert_false(ok)

        ok = Schema.validateAndParse("minute_duration_ms", 500)
        assert_false(ok)

        ok = Schema.validateAndParse("minute_duration_ms", 60001)
        assert_false(ok)

        ok = Schema.validateAndParse("robbery_cooldown_sec", 29)
        assert_false(ok)

        ok = Schema.validateAndParse("robbery_cooldown_sec", 1801)
        assert_false(ok)

        ok = Schema.validateAndParse("friendly_fire", "maybe")
        assert_false(ok)

        ok = Schema.validateAndParse("police_radar_cones", "maybe")
        assert_false(ok)

        ok = Schema.validateAndParse("police_radar_cones", 123)
        assert_false(ok)
    end)
end)

describe("gtasa_core :: s_pool_logic", function()
    local Pool

    beforeEach(function()
        dofile(CORE_DIR .. "shared/g_math.lua")
        Pool = dofile(CORE_DIR .. "server/s_pool_logic.lua")
    end)

    it("groups nearby players (<= 200m) into the same cluster and distant players separately", function()
        local players = {
            { id = "p1", x = 2495.0, y = -1688.0, z = 13.5 },
            { id = "p2", x = 2535.0, y = -1658.0, z = 13.5 }, -- 50m away from p1
            { id = "p3", x = 3000.0, y = -1688.0, z = 13.5 }, -- > 500m away
        }

        local clusters = Pool.getSpatialClusters(players, 200)
        assert_eq(#clusters, 2)
        assert_eq(clusters[1].id, "cluster_1")
        assert_eq(#clusters[1].players, 2)
        assert_near(clusters[1].cx, 2515.0, 1e-4)
        assert_near(clusters[1].cy, -1673.0, 1e-4)

        assert_eq(clusters[2].id, "cluster_2")
        assert_eq(#clusters[2].players, 1)
        assert_near(clusters[2].cx, 3000.0, 1e-4)
    end)

    it("enforces category limits and idempotency on reserveSlot and releaseSlot", function()
        local mgr = Pool.createManager()

        -- Invalid category or entityType
        local ok, evicted = mgr.reserveSlot("invalid", "vehicle", "cluster_1", "v1", 1)
        assert_false(ok)
        assert_eq(evicted, {})

        ok, evicted = mgr.reserveSlot("peds", "vehicle", "cluster_1", "v1", 1)
        assert_false(ok, "peds category has 0 vehicle quota")
        assert_eq(evicted, {})

        -- Reserve traffic vehicles up to 35
        for i = 1, 35 do
            ok, evicted = mgr.reserveSlot("traffic", "vehicle", "cluster_1", "tveh_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end

        -- Idempotent re-reservation of existing entityId in same category/type
        ok, evicted = mgr.reserveSlot("traffic", "vehicle", "cluster_1", "tveh_1", 1)
        assert_true(ok)
        assert_eq(#evicted, 0)

        -- 36th traffic vehicle must be rejected (category limit 35 reached at priority 1)
        ok, evicted = mgr.reserveSlot("traffic", "vehicle", "cluster_1", "tveh_36", 1)
        assert_false(ok)
        assert_eq(#evicted, 0)

        local usage = mgr.getPoolUsage("cluster_1")
        assert_eq(usage.vehicles.traffic, 35)
        assert_eq(usage.vehicles.police, 0)
        assert_eq(usage.vehicles.total, 35)
        assert_eq(usage.vehicles.max, 70)

        -- Release is idempotent
        assert_true(mgr.releaseSlot("traffic", "vehicle", "tveh_1"))
        assert_false(mgr.releaseSlot("traffic", "vehicle", "tveh_1"))

        usage = mgr.getPoolUsage("cluster_1")
        assert_eq(usage.vehicles.traffic, 34)
        assert_eq(usage.vehicles.total, 34)
    end)

    it("allows traffic (35) and police (12) vehicles and peds (35+35+24) to coexist without eviction", function()
        local mgr = Pool.createManager()

        for i = 1, 35 do
            local ok, evicted = mgr.reserveSlot("traffic", "vehicle", "cluster_1", "tveh_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end
        for i = 1, 12 do
            local ok, evicted = mgr.reserveSlot("police", "vehicle", "cluster_1", "pveh_" .. i, 10)
            assert_true(ok)
            assert_eq(#evicted, 0, "police must not evict traffic when totalCount < maxVehicles")
        end

        for i = 1, 35 do
            local ok, evicted = mgr.reserveSlot("traffic", "ped", "cluster_1", "tped_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end
        for i = 1, 35 do
            local ok, evicted = mgr.reserveSlot("peds", "ped", "cluster_1", "cped_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end
        for i = 1, 24 do
            local ok, evicted = mgr.reserveSlot("police", "ped", "cluster_1", "pped_" .. i, 10)
            assert_true(ok)
            assert_eq(#evicted, 0, "police peds must not evict civilians when totalCount < maxPeds")
        end

        local usage = mgr.getPoolUsage("cluster_1")
        assert_eq(usage.vehicles.traffic, 35)
        assert_eq(usage.vehicles.police, 12)
        assert_eq(usage.vehicles.total, 47)
        assert_eq(usage.peds.traffic, 35)
        assert_eq(usage.peds.peds, 35)
        assert_eq(usage.peds.police, 24)
        assert_eq(usage.peds.total, 94)
    end)

    it("evicts oldest low-priority (FIFO) slots ONLY when totalCount >= maxTotal", function()
        local mgr = Pool.createManager({ maxPeds = 70, maxVehicles = 40 })

        -- Vehicles: 35 traffic + 5 police = 40 (reaches maxVehicles=40 without evicting)
        for i = 1, 35 do
            local ok, evicted = mgr.reserveSlot("traffic", "vehicle", "cluster_1", "tveh_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end
        for i = 1, 5 do
            local ok, evicted = mgr.reserveSlot("police", "vehicle", "cluster_1", "pveh_" .. i, 10)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end

        -- 6th police vehicle hits totalCount >= maxVehicles (40) -> evicts oldest low-priority ("tveh_1")
        local vOk, vEvicted = mgr.reserveSlot("police", "vehicle", "cluster_1", "pveh_6", 10)
        assert_true(vOk)
        assert_eq(#vEvicted, 1)
        assert_eq(vEvicted[1], {
            category = "traffic",
            entityType = "vehicle",
            entityId = "tveh_1",
        })

        -- Fill civilian ped pools up to maxPeds=70: 35 traffic peds + 35 sidewalk peds
        for i = 1, 35 do
            local ok, evicted = mgr.reserveSlot("traffic", "ped", "cluster_1", "tped_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end
        for i = 1, 35 do
            local ok, evicted = mgr.reserveSlot("peds", "ped", "cluster_1", "cped_" .. i, 1)
            assert_true(ok)
            assert_eq(#evicted, 0)
        end

        local usageBefore = mgr.getPoolUsage("cluster_1")
        assert_eq(usageBefore.peds.traffic, 35)
        assert_eq(usageBefore.peds.peds, 35)
        assert_eq(usageBefore.peds.total, 70)
        assert_eq(usageBefore.peds.max, 70)

        -- Now police (priority 10) requests a ped slot at totalCount >= maxPeds -> evicts oldest ("tped_1")
        local ok, evicted = mgr.reserveSlot("police", "ped", "cluster_1", "cop_1", 10)
        assert_true(ok)
        assert_eq(#evicted, 1)
        assert_eq(evicted[1], {
            category = "traffic",
            entityType = "ped",
            entityId = "tped_1",
        })

        local usageAfter = mgr.getPoolUsage("cluster_1")
        assert_eq(usageAfter.peds.traffic, 34)
        assert_eq(usageAfter.peds.peds, 35)
        assert_eq(usageAfter.peds.police, 1)
        assert_eq(usageAfter.peds.total, 70)
    end)

    it("supports releaseByOwner and releaseByEntity for automatic cleanup", function()
        local mgr = Pool.createManager()
        local ownerTraffic = { name = "gtasa_traffic" }
        local ownerPolice = { name = "gtasa_police" }

        assert_true(mgr.reserveSlot("traffic", "vehicle", "cluster_1", "v1", 1, ownerTraffic))
        assert_true(mgr.reserveSlot("traffic", "ped", "cluster_1", "p1", 1, ownerTraffic))
        assert_true(mgr.reserveSlot("police", "vehicle", "cluster_1", "pv1", 10, ownerPolice))
        assert_true(mgr.reserveSlot("police", "ped", "cluster_1", "pp1", 10, ownerPolice))

        local releasedCount = mgr.releaseByOwner(ownerTraffic)
        assert_eq(releasedCount, 2)

        local usage = mgr.getPoolUsage("cluster_1")
        assert_eq(usage.vehicles.traffic, 0)
        assert_eq(usage.peds.traffic, 0)
        assert_eq(usage.vehicles.police, 1)
        assert_eq(usage.peds.police, 1)

        assert_true(mgr.releaseByEntity("pv1"))
        assert_false(mgr.releaseByEntity("pv1"))
        assert_true(mgr.releaseByEntity("pp1"))

        usage = mgr.getPoolUsage("cluster_1")
        assert_eq(usage.vehicles.total, 0)
        assert_eq(usage.peds.total, 0)
    end)
end)

describe("gtasa_core :: s_profile_logic", function()
    local Profile

    beforeEach(function()
        Profile = dofile(CORE_DIR .. "server/s_profile_logic.lua")
    end)

    it("creates default profile at Grove Street with $500, health 100, armor 0, skin 0", function()
        local p = Profile.createDefaultProfile("acc_cj", "CJ")
        assert_eq(p.account_key, "acc_cj")
        assert_eq(p.last_nick, "CJ")
        assert_near(p.x, 2495.3, 1e-4)
        assert_near(p.y, -1688.2, 1e-4)
        assert_near(p.z, 13.5, 1e-4)
        assert_eq(p.rot, 0)
        assert_eq(p.interior, 0)
        assert_eq(p.dimension, 0)
        assert_eq(p.money, 500)
        assert_eq(p.health, 100)
        assert_eq(p.armor, 0)
        assert_eq(p.skin, 0)
        assert_eq(p.weapons, {})
        assert_eq(p.deaths, 0)
        assert_eq(p.arrests, 0)
        assert_eq(p.crimes, 0)
    end)

    it("serializes and deserializes weapons_json deterministically and tolerates corrupted strings", function()
        local weapons = {
            { id = 24, ammo = 50 },
            { id = 31, ammo = 200 },
        }
        local jsonStr = Profile.encodeWeaponsJson(weapons)
        assert_eq(jsonStr, '[{"id":24,"ammo":50},{"id":31,"ammo":200}]')

        local decoded = Profile.decodeWeaponsJson(jsonStr)
        assert_eq(decoded, weapons)

        assert_eq(Profile.decodeWeaponsJson(""), {})
        assert_eq(Profile.decodeWeaponsJson(nil), {})
        assert_eq(Profile.decodeWeaponsJson("corrupted_json{"), {})
        assert_eq(Profile.decodeWeaponsJson("[{\"id\":24"), {})
    end)

    it("computes money adjustments and fees without allowing negative balances", function()
        local ok, bal = Profile.computeMoneyAdjustment(500, 250)
        assert_true(ok)
        assert_eq(bal, 750)

        ok, bal = Profile.computeMoneyAdjustment(500, -500)
        assert_true(ok)
        assert_eq(bal, 0)

        ok, bal = Profile.computeMoneyAdjustment(500, -501)
        assert_false(ok)
        assert_eq(bal, 500)

        ok, bal = Profile.computeMoneyAdjustment(500, 0 / 0)
        assert_false(ok)
        assert_eq(bal, 500)

        -- Upper cap MAX_MONEY = 99999999 and rejection of absurd deltas
        assert_eq(Profile.MAX_MONEY, 99999999)
        ok, bal = Profile.computeMoneyAdjustment(99999900, 500)
        assert_true(ok)
        assert_eq(bal, 99999999)

        ok, bal = Profile.computeMoneyAdjustment(500, 1e300)
        assert_false(ok)
        assert_eq(bal, 500)

        ok, bal = Profile.computeMoneyAdjustment(500, -1e300)
        assert_false(ok)
        assert_eq(bal, 500)

        local charged, newBal = Profile.computeFee(500, 100)
        assert_eq(charged, 100)
        assert_eq(newBal, 400)

        charged, newBal = Profile.computeFee(60, 100)
        assert_eq(charged, 60)
        assert_eq(newBal, 0)

        charged, newBal = Profile.computeFee(500, -50)
        assert_eq(charged, 0)
        assert_eq(newBal, 500)
    end)

    it("builds 19 SQLite save parameters (including clothes_json and stats_json) and converts DB row back", function()
        local p = Profile.createDefaultProfile("SERIAL_123", "Sweet")
        assert_eq(p.stats, {})
        assert_eq(p.stats_json, "{}")
        p.money = 1200
        p.skin = 270
        p.weapons = { { id = 24, ammo = 50 } }
        p.clothes = { [0] = { tex = "tshirtwhite", mod = "tshirt" } }
        p.stats = { [23] = 1000, [24] = 1000 }
        p.deaths = 2
        p.arrests = 1
        p.crimes = 5

        local params = Profile.buildSaveParams("SERIAL_123", "Sweet", p, 1700000000)
        assert_eq(#params, 19)
        assert_eq(params[1], "SERIAL_123")
        assert_eq(params[2], "Sweet")
        assert_near(params[3], 2495.3, 1e-4)
        assert_near(params[4], -1688.2, 1e-4)
        assert_near(params[5], 13.5, 1e-4)
        assert_eq(params[9], 1200)
        assert_eq(params[12], 270)
        assert_eq(params[13], '[{"id":24,"ammo":50}]')
        assert_eq(params[14], 2)
        assert_eq(params[15], 1)
        assert_eq(params[16], 5)
        assert_eq(params[17], 1700000000)
        assert_eq(params[18], '{"0":{"tex":"tshirtwhite","mod":"tshirt"}}')
        assert_eq(params[19], '{"23":1000,"24":1000}')

        local row = {
            account_key = params[1],
            last_nick = params[2],
            x = params[3],
            y = params[4],
            z = params[5],
            rot = params[6],
            interior = params[7],
            dimension = params[8],
            money = params[9],
            health = params[10],
            armor = params[11],
            skin = params[12],
            weapons_json = params[13],
            deaths = params[14],
            arrests = params[15],
            crimes = params[16],
            updated_at = params[17],
            clothes_json = params[18],
            stats_json = params[19],
        }
        local loaded = Profile.rowToProfile(row)
        assert_eq(loaded.account_key, "SERIAL_123")
        assert_eq(loaded.money, 1200)
        assert_eq(loaded.skin, 270)
        assert_eq(loaded.weapons, { { id = 24, ammo = 50 } })
        assert_eq(loaded.clothes[0], { tex = "tshirtwhite", mod = "tshirt" })
        assert_eq(loaded.stats[23], 1000)
        assert_eq(loaded.stats[24], 1000)
        assert_eq(loaded.deaths, 2)
        assert_eq(loaded.arrests, 1)
        assert_eq(loaded.crimes, 5)
    end)

    it("encodes and decodes CJ clothes_json safely while rejecting malformed inputs", function()
        local encoded = Profile.encodeClothesJson({
            [0] = { tex = "vest", mod = "vest" },
            [16] = { tex = "capgreen", mod = "cap" },
            [99] = { tex = "bad", mod = "slot" },
        })
        assert_eq(encoded, '{"0":{"tex":"vest","mod":"vest"},"16":{"tex":"capgreen","mod":"cap"}}')
        local decoded = Profile.decodeClothesJson(encoded)
        assert_eq(decoded[0], { tex = "vest", mod = "vest" })
        assert_eq(decoded[16], { tex = "capgreen", mod = "cap" })
        assert_nil(decoded[99])
        assert_eq(Profile.decodeClothesJson("{}"), {})
        assert_eq(Profile.decodeClothesJson("corrupted"), {})
    end)

    it("encodes and decodes stats_json with numerical key order, 20-stat whitelist, and 0..1000 clamping", function()
        assert_eq(Profile.encodeStatsJson(nil), "{}")
        assert_eq(Profile.encodeStatsJson({}), "{}")
        local encoded = Profile.encodeStatsJson({
            [225] = 800,
            [21] = -25,
            [23] = 1500,
            [69] = 1000,
            [999] = 500,
        })
        assert_eq(encoded, '{"21":0,"23":1000,"69":1000,"225":800}')

        local decoded = Profile.decodeStatsJson(encoded)
        assert_eq(decoded[21], 0)
        assert_eq(decoded[23], 1000)
        assert_eq(decoded[69], 1000)
        assert_eq(decoded[225], 800)
        assert_nil(decoded[999])

        local filtered = Profile.decodeStatsJson('{"24":1000,"999":500,"23":1500,"21":-5}')
        assert_eq(filtered[24], 1000)
        assert_nil(filtered[999])
        assert_nil(filtered[23])
        assert_nil(filtered[21])
        assert_eq(Profile.decodeStatsJson("{}"), {})
        assert_eq(Profile.decodeStatsJson("corrupted_json"), {})
    end)
end)

describe("gtasa_core :: s_commands_logic", function()
    local Commands

    beforeEach(function()
        Commands = dofile(CORE_DIR .. "server/s_commands_logic.lua")
    end)

    it("denies /gtasa subcommands when isAdmin is false and allows /ajuda for everyone", function()
        local ok, msg = Commands.executeGtasaCommand({ isAdmin = false }, "status")
        assert_false(ok)
        assert_eq(msg, "Permissao negada (Admin requerido).")

        local helpOk, helpMsg = Commands.executeAjudaCommand()
        assert_true(helpOk)
        assert_match(helpMsg, "/salvar")
    end)

    it("dispatches status, get, set, wanted, weather, time, givemoney, and saveall for Admin", function()
        local store = {
            traffic_density = 1.0,
            keep_weapons_on_wasted = false,
        }
        local actions = {}
        local ctx = {
            isAdmin = true,
            getConfig = function(k)
                return store[k]
            end,
            setConfig = function(k, v)
                if k ~= "traffic_density" then
                    return false, "Parametro desconhecido"
                end
                store[k] = tonumber(v)
                return true
            end,
            getAllConfig = function()
                return {
                    traffic_density = {
                        value = store.traffic_density,
                        type = "number",
                        min = 0.0,
                        max = 1.0,
                        default = 1.0,
                    },
                    keep_weapons_on_wasted = {
                        value = store.keep_weapons_on_wasted,
                        type = "boolean",
                        default = false,
                    },
                }
            end,
            getClusters = function()
                return { { id = "cluster_1" } }
            end,
            getPoolUsage = function()
                return {
                    vehicles = { traffic = 10, police = 2, total = 12, max = 70 },
                    peds = { traffic = 10, peds = 15, police = 4, total = 29, max = 100 },
                }
            end,
            onWanted = function(targetName, stars)
                actions.wanted = { target = targetName, stars = stars }
                return true, "Wanted OK"
            end,
            onWeather = function(wId)
                actions.weather = wId
                return true, "Weather OK"
            end,
            onTime = function(h, m)
                actions.time = { h = h, m = m }
                return true, "Time OK"
            end,
            onGiveMoney = function(targetName, amount)
                actions.givemoney = { target = targetName, amount = amount }
                return true, "Money OK"
            end,
            onSaveAll = function()
                actions.saveall = true
                return true, "Saveall OK"
            end,
        }

        local ok, msg = Commands.executeGtasaCommand(ctx, "status")
        assert_true(ok)
        assert_match(msg, "12/70")
        assert_match(msg, "29/100")

        ok, msg = Commands.executeGtasaCommand(ctx, "set", "traffic_density", "0.5")
        assert_true(ok)
        assert_match(msg, "0.5")
        assert_near(store.traffic_density, 0.5, 1e-6)

        ok, msg = Commands.executeGtasaCommand(ctx, "get", "traffic_density")
        assert_true(ok)
        assert_match(msg, "0.5")

        -- M1: boolean false must NOT be treated as unknown parameter
        local val
        ok, msg, val = Commands.executeGtasaCommand(ctx, "get", "keep_weapons_on_wasted")
        assert_true(ok)
        assert_eq(val, false)
        assert_match(msg, "keep_weapons_on_wasted = false")

        -- M5: get all formats structured schema entries
        ok, msg = Commands.executeGtasaCommand(ctx, "get")
        assert_true(ok)
        assert_match(msg, "traffic_density=0.5")
        assert_match(msg, "keep_weapons_on_wasted=false")

        ok = Commands.executeGtasaCommand(ctx, "set", "chave_invalida", "1")
        assert_false(ok)

        ok = Commands.executeGtasaCommand(ctx, "wanted", "CJ", "4")
        assert_true(ok)
        assert_eq(actions.wanted, { target = "CJ", stars = 4 })

        ok = Commands.executeGtasaCommand(ctx, "weather", "12")
        assert_true(ok)
        assert_eq(actions.weather, 12)

        ok = Commands.executeGtasaCommand(ctx, "time", "21", "30")
        assert_true(ok)
        assert_eq(actions.time, { h = 21, m = 30 })

        ok = Commands.executeGtasaCommand(ctx, "givemoney", "CJ", "1000")
        assert_true(ok)
        assert_eq(actions.givemoney, { target = "CJ", amount = 1000 })

        -- M7: reject absurd givemoney amounts like 1e300
        actions.givemoney = nil
        ok = Commands.executeGtasaCommand(ctx, "givemoney", "CJ", "1e300")
        assert_false(ok)
        assert_nil(actions.givemoney)

        ok = Commands.executeGtasaCommand(ctx, "givemoney", "CJ", "-1e300")
        assert_false(ok)
        assert_nil(actions.givemoney)

        ok = Commands.executeGtasaCommand(ctx, "saveall")
        assert_true(ok)
        assert_true(actions.saveall)
    end)
end)

describe("gtasa_core :: s_main integration (MTA mock)", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        _G.sourceResource = nil
        _G.getResourceState = nil
    end)

    it("loads settings, persists SQLite profiles across join/quit, and handles money/fees", function()
        loadCoreMain()

        -- M5: getAllConfig returns value + schema bounds/metadata
        local allCfg = getAllConfig()
        assert_eq(allCfg.traffic_density.value, 1.0)
        assert_eq(allCfg.traffic_density.type, "number")
        assert_eq(allCfg.traffic_density.min, 0.0)
        assert_eq(allCfg.traffic_density.max, 1.0)
        assert_eq(allCfg.traffic_density.default, 1.0)
        assert_eq(allCfg.keep_weapons_on_wasted.value, false)
        assert_eq(allCfg.keep_weapons_on_wasted.type, "boolean")
        assert_eq(allCfg.keep_weapons_on_wasted.default, false)

        local p1 = mock.createPlayer("Carl", "SERIAL_CARL", { accountName = "carl_acc" })
        local loadedEvents = {}
        -- M6: gtasa:onPlayerProfileLoaded(player, profile) with defensive copy
        addEventHandler("gtasa:onPlayerProfileLoaded", root, function(playerArg, profile)
            table.insert(loadedEvents, { source = source, player = playerArg, profile = profile })
            if type(profile) == "table" then
                profile.money = 999999
                profile.deaths = 777
            end
        end)

        triggerEvent("onPlayerJoin", p1)
        assert_eq(#loadedEvents, 1)
        assert_eq(loadedEvents[1].source, p1)
        assert_eq(loadedEvents[1].player, p1)
        assert_eq(getPlayerMoney(p1), 500)
        local internalCheck = getPlayerProfile(p1)
        assert_eq(internalCheck.money, 500, "mutating event profile copy must not mutate activeProfiles")
        assert_eq(internalCheck.deaths, 0, "mutating event profile copy must not mutate activeProfiles")
        local x, y, z = getElementPosition(p1)
        assert_near(x, 2495.3, 1e-4)
        assert_near(y, -1688.2, 1e-4)
        assert_near(z, 13.5, 1e-4)

        -- Adjust money, give weapon, change skin & position
        local ok, newBal = adjustPlayerMoney(p1, 450)
        assert_true(ok)
        assert_eq(newBal, 950)
        assert_eq(getPlayerMoney(p1), 950)

        local failOk, unchangedBal = adjustPlayerMoney(p1, -2000)
        assert_false(failOk)
        assert_eq(unchangedBal, 950)

        local charged, afterFee = chargeFee(p1, 150)
        assert_eq(charged, 150)
        assert_eq(afterFee, 800)

        setElementPosition(p1, 1500.5, -1200.25, 20.0)
        setElementModel(p1, 270)
        setPedArmor(p1, 75)
        giveWeapon(p1, 24, 60, true)

        -- Quit triggers automatic SQLite save
        triggerEvent("onPlayerQuit", p1)
        destroyElement(p1)

        -- Reconnect with same account -> loads saved profile from SQLite
        local p1Reconnect = mock.createPlayer("Carl", "SERIAL_CARL", { accountName = "carl_acc" })
        triggerEvent("onPlayerJoin", p1Reconnect)

        assert_eq(getPlayerMoney(p1Reconnect), 800)
        assert_eq(getElementModel(p1Reconnect), 270)
        assert_eq(getPedArmor(p1Reconnect), 75)
        local rx, ry, rz = getElementPosition(p1Reconnect)
        assert_near(rx, 1500.5, 1e-4)
        assert_near(ry, -1200.25, 1e-4)
        assert_near(rz, 20.0, 1e-4)
        assert_eq(getPedWeapon(p1Reconnect, 2), 24)
        assert_eq(getPedTotalAmmo(p1Reconnect, 2), 60)
    end)

    it("survives SQLite failure non-fatally with mock.setDbFailMode(true)", function()
        mock.setDbFailMode(true)
        loadCoreMain()

        local guest = mock.createPlayer("GuestRider", "SERIAL_GUEST_99")
        triggerEvent("onPlayerJoin", guest)

        assert_eq(getPlayerMoney(guest), 500)
        local profile = getPlayerProfile(guest)
        assert_not_nil(profile)
        assert_eq(profile.money, 500)

        assert_true(adjustPlayerMoney(guest, 300))
        assert_true(savePlayerProfile(guest))
    end)

    it("emits gtasa:onPoolEvictRequest on priority eviction without breaking 35+12 coexistence", function()
        loadCoreMain()

        local evictEvents = {}
        addEventHandler("gtasa:onPoolEvictRequest", root, function(cat, ids)
            table.insert(evictEvents, { category = cat, ids = ids })
        end)

        for i = 1, 35 do
            local granted, evicted = reserveSlot("traffic", "vehicle", "cluster_1", "veh_" .. i, 1)
            assert_true(granted)
            assert_eq(#evicted, 0)
        end

        -- B2: traffic (35) + police (12) must coexist without evicting when totalCount < maxVehicles (70)
        for i = 1, 12 do
            local granted, evicted = reserveSlot("police", "vehicle", "cluster_1", "cop_veh_" .. i, 10)
            assert_true(granted)
            assert_eq(#evicted, 0)
        end
        assert_eq(#evictEvents, 0)

        -- Same-category higher-priority reservation when traffic quota (35/35) is full evicts FIFO ("veh_1")
        local granted, evicted = reserveSlot("traffic", "vehicle", "cluster_1", "vip_veh_1", 5)
        assert_true(granted)
        assert_eq(#evicted, 1)
        assert_eq(#evictEvents, 1)
        assert_eq(evictEvents[1].category, "traffic")
        assert_eq(evictEvents[1].ids, { "veh_1" })
    end)

    it("handles B1 guest join -> progress -> onPlayerLogin -> onPlayerLogout -> reconnect", function()
        loadCoreMain()

        -- 1. Join as guest (serial identity)
        local p = mock.createPlayer("Rider", "SERIAL_B1")
        triggerEvent("onPlayerJoin", p)
        assert_eq(getPlayerMoney(p), 500)

        -- Progress as guest
        assert_true(adjustPlayerMoney(p, 700))
        setElementPosition(p, 1800.0, -1400.0, 14.0)
        setElementModel(p, 28)
        giveWeapon(p, 24, 50, true)

        -- 2. Login into brand-new account -> saves serial profile and migrates progress to account
        local guestAcc = getPlayerAccount(p)
        mock.setPlayerAccount(p, "rider_acc")
        local userAcc = getPlayerAccount(p)
        triggerEvent("onPlayerLogin", p, guestAcc, userAcc)

        local profAfterLogin = getPlayerProfile(p)
        assert_eq(profAfterLogin.account_key, "acc:rider_acc")
        assert_eq(getPlayerMoney(p), 1200)
        local lx, ly = getElementPosition(p)
        assert_near(lx, 1800.0, 1e-4)
        assert_near(ly, -1400.0, 1e-4)

        -- Earn more while logged in
        assert_true(adjustPlayerMoney(p, 300))
        assert_eq(getPlayerMoney(p), 1500)

        -- 3. Logout -> saves account profile ($1500) and reloads serial profile ($1200)
        mock.setPlayerAccount(p, nil)
        local newGuestAcc = getPlayerAccount(p)
        triggerEvent("onPlayerLogout", p, userAcc, newGuestAcc)

        assert_eq(getPlayerProfile(p).account_key, "serial:SERIAL_B1")
        assert_eq(getPlayerMoney(p), 1200)

        -- Quit and reconnect as guest, then login into existing rider_acc -> restores $1500
        triggerEvent("onPlayerQuit", p)
        destroyElement(p)

        local p2 = mock.createPlayer("Rider", "SERIAL_B1")
        triggerEvent("onPlayerJoin", p2)
        assert_eq(getPlayerMoney(p2), 1200)

        local gAcc2 = getPlayerAccount(p2)
        mock.setPlayerAccount(p2, "rider_acc")
        triggerEvent("onPlayerLogin", p2, gAcc2, getPlayerAccount(p2))
        assert_eq(getPlayerProfile(p2).account_key, "acc:rider_acc")
        assert_eq(getPlayerMoney(p2), 1500)
        assert_eq(getElementModel(p2), 28)
        assert_eq(getPedWeapon(p2, 2), 24)
        assert_eq(getPedTotalAmmo(p2, 2), 50)
    end)

    it("preserves connected player profiles and DB counters across B3 restart gtasa_core", function()
        loadCoreMain()

        local p = mock.createPlayer("Sweet", "SERIAL_SWEET", { accountName = "sweet_acc" })
        triggerEvent("onPlayerJoin", p)
        assert_true(adjustPlayerMoney(p, 600))
        setElementPosition(p, 1600.0, -1500.0, 15.0)
        assert_true(savePlayerProfile(p))

        -- Quit first, then seed real counters in SQLite (deaths/arrests/crimes)
        triggerEvent("onPlayerQuit", p)
        local conn = dbConnect("sqlite", ":/gtasa_world.db")
        assert_true(
            dbExec(
                conn,
                "UPDATE players SET deaths = ?, arrests = ?, crimes = ? WHERE account_key = ?",
                4,
                2,
                9,
                "acc:sweet_acc"
            )
        )

        -- Rejoin to load counters cleanly, then move player before restart
        triggerEvent("onPlayerJoin", p)
        assert_eq(getPlayerProfile(p).deaths, 4)
        assert_eq(getPlayerProfile(p).arrests, 2)
        assert_eq(getPlayerProfile(p).crimes, 9)

        setElementPosition(p, 1777.0, -1333.0, 18.0)

        -- Resource stop saves all connected players
        triggerEvent("onResourceStop", resourceRoot, resource)

        -- Simulate restart gtasa_core (fresh in-memory module state, same connected player & SQLite)
        loadCoreMain()
        triggerEvent("onResourceStart", resourceRoot, resource)

        -- Player must NOT be teleported/respawned back to Grove Street
        local px, py, pz = getElementPosition(p)
        assert_near(px, 1777.0, 1e-4)
        assert_near(py, -1333.0, 1e-4)
        assert_near(pz, 18.0, 1e-4)

        local reloaded = getPlayerProfile(p)
        assert_not_nil(reloaded)
        assert_eq(reloaded.account_key, "acc:sweet_acc")
        assert_eq(reloaded.money, 1100)
        assert_eq(reloaded.deaths, 4)
        assert_eq(reloaded.arrests, 2)
        assert_eq(reloaded.crimes, 9)
    end)

    it("releases pool slots automatically on B4 onResourceStop and onElementDestroy", function()
        loadCoreMain()

        local trafficRes = { _type = "resource_handle", name = "gtasa_traffic" }
        local policeRes = { _type = "resource_handle", name = "gtasa_police" }

        _G.sourceResource = trafficRes
        for i = 1, 35 do
            assert_true(reserveSlot("traffic", "vehicle", "cluster_1", "tveh_" .. i, 1))
        end
        _G.sourceResource = policeRes
        local copVeh = createVehicle(596, 1500, -1600, 13)
        local copPed = createPed(280, 1502, -1600, 13)
        assert_true(reserveSlot("police", "vehicle", "cluster_1", copVeh, 10))
        assert_true(reserveSlot("police", "ped", "cluster_1", copPed, 10))
        _G.sourceResource = nil

        local usageBefore = getPoolUsage("cluster_1")
        assert_eq(usageBefore.vehicles.traffic, 35)
        assert_eq(usageBefore.vehicles.police, 1)
        assert_eq(usageBefore.peds.police, 1)

        -- Stopping gtasa_traffic frees all 35 traffic slots without touching police slots
        triggerEvent("onResourceStop", root, trafficRes)
        local usageAfterStop = getPoolUsage("cluster_1")
        assert_eq(usageAfterStop.vehicles.traffic, 0)
        assert_eq(usageAfterStop.vehicles.police, 1)
        assert_eq(usageAfterStop.peds.police, 1)

        -- Destroying MTA elements frees their slots automatically via onElementDestroy
        destroyElement(copVeh)
        destroyElement(copPed)
        local usageAfterDestroy = getPoolUsage("cluster_1")
        assert_eq(usageAfterDestroy.vehicles.police, 0)
        assert_eq(usageAfterDestroy.peds.police, 0)
    end)

    it("protects SQLite data against M2 overwrite after transient DB read failure", function()
        loadCoreMain()

        -- Save real player progress to SQLite
        local p1 = mock.createPlayer("BigSmoke", "SERIAL_SMOKE", { accountName = "smoke_acc" })
        triggerEvent("onPlayerJoin", p1)
        assert_true(adjustPlayerMoney(p1, 4500))
        setElementModel(p1, 269)
        setElementPosition(p1, 2000.0, -1500.0, 14.0)
        triggerEvent("onPlayerQuit", p1)
        destroyElement(p1)

        -- Simulate fresh core instance (no memory cache) encountering transient DB read failure
        triggerEvent("onResourceStop", resourceRoot, resource)
        loadCoreMain()
        mock.setDbFailMode(true)
        local p2 = mock.createPlayer("BigSmoke", "SERIAL_SMOKE", { accountName = "smoke_acc" })
        triggerEvent("onPlayerJoin", p2)
        assert_eq(getPlayerMoney(p2), 500, "fallback default during transient DB failure")

        -- DB recovers before quit/save -> must NOT overwrite real $5000 row with $500 default
        mock.setDbFailMode(false)
        assert_false(savePlayerProfile(p2))
        triggerEvent("onPlayerQuit", p2)
        destroyElement(p2)

        -- Reconnect with healthy DB -> original progress is intact
        local p3 = mock.createPlayer("BigSmoke", "SERIAL_SMOKE", { accountName = "smoke_acc" })
        triggerEvent("onPlayerJoin", p3)
        assert_eq(getPlayerMoney(p3), 5000)
        assert_eq(getElementModel(p3), 269)
        local rx, ry = getElementPosition(p3)
        assert_near(rx, 2000.0, 1e-4)
        assert_near(ry, -1500.0, 1e-4)
    end)

    it("checks M3 getResourceState(res) == 'running' before calling optional exports", function()
        loadCoreMain()

        local policeCalls = 0
        local navCalls = 0
        mock.registerExport("gtasa_police", "setWantedLevel", function(target, stars)
            policeCalls = policeCalls + 1
            setPlayerWantedLevel(target, stars)
            return true
        end)
        mock.registerExport("gtasa_nav", "getStats", function()
            navCalls = navCalls + 1
            return { source = "file" }
        end)

        local admin = mock.createPlayer("AdminM3", "SERIAL_AM3", { accountName = "am3", aclGroup = "Admin" })
        local target = mock.createPlayer("TargetM3", "SERIAL_TM3")

        -- When optional resources are NOT running ("loaded"), fallback must be used
        _G.getResourceState = function()
            return "loaded"
        end
        mock.executeCommand(admin, "gtasa", "wanted", "TargetM3", "4")
        assert_eq(policeCalls, 0)
        assert_eq(getPlayerWantedLevel(target), 4)

        mock.executeCommand(admin, "gtasa", "status")
        assert_eq(navCalls, 0)
        local chatLog = mock.getChatLog()
        assert_match(chatLog[#chatLog].text, "Nav: n/a")

        -- When optional resources ARE "running", exports must be called
        _G.getResourceState = function()
            return "running"
        end
        mock.executeCommand(admin, "gtasa", "wanted", "TargetM3", "5")
        assert_eq(policeCalls, 1)
        assert_eq(getPlayerWantedLevel(target), 5)

        mock.executeCommand(admin, "gtasa", "status")
        assert_eq(navCalls, 1)
        chatLog = mock.getChatLog()
        assert_match(chatLog[#chatLog].text, "Nav: file")
    end)

    it("enforces ACL Admin check on /gtasa and emits gtasa:onConfigChanged on /gtasa set", function()
        loadCoreMain()

        local normalPlayer = mock.createPlayer("NormalGuy", "SERIAL_NORM")
        local adminPlayer = mock.createPlayer("AdminGuy", "SERIAL_ADM", {
            accountName = "admin_acc",
            aclGroup = "Admin",
        })

        local configEvents = {}
        addEventHandler("gtasa:onConfigChanged", root, function(key, newVal)
            table.insert(configEvents, { key = key, value = newVal })
        end)

        -- Non-admin denied
        mock.executeCommand(normalPlayer, "gtasa", "set", "traffic_density", "0.25")
        assert_near(getConfig("traffic_density"), 1.0, 1e-6)
        assert_eq(#configEvents, 0)

        -- Admin allowed
        mock.executeCommand(adminPlayer, "gtasa", "set", "traffic_density", "0.25")
        assert_near(getConfig("traffic_density"), 0.25, 1e-6)
        assert_eq(#configEvents, 1)
        assert_eq(configEvents[1].key, "traffic_density")
        assert_near(configEvents[1].value, 0.25, 1e-6)

        -- Invalid key via command does not break state
        mock.executeCommand(adminPlayer, "gtasa", "set", "chave_invalida", "1")
        assert_eq(#configEvents, 1)

        -- /ajuda works for normal player
        local chatBefore = #mock.getChatLog()
        mock.executeCommand(normalPlayer, "ajuda")
        assert_true(#mock.getChatLog() > chatBefore)

        -- Admin commands: status, get, weather, time, givemoney, wanted, saveall
        triggerEvent("onPlayerJoin", normalPlayer)
        mock.executeCommand(adminPlayer, "gtasa", "status")
        mock.executeCommand(adminPlayer, "gtasa", "get")
        mock.executeCommand(adminPlayer, "gtasa", "get", "keep_weapons_on_wasted")
        local lastLog = mock.getChatLog()
        assert_match(lastLog[#lastLog].text, "keep_weapons_on_wasted = false")
        mock.executeCommand(adminPlayer, "gtasa", "weather", "7")
        assert_eq(getWeather(), 7)
        mock.executeCommand(adminPlayer, "gtasa", "time", "18", "45")
        local h, m = getTime()
        assert_eq(h, 18)
        assert_eq(m, 45)
        mock.executeCommand(adminPlayer, "gtasa", "givemoney", "NormalGuy", "250")
        assert_eq(getPlayerMoney(normalPlayer), 750)
        mock.executeCommand(adminPlayer, "gtasa", "wanted", "NormalGuy", "3")
        assert_eq(getPlayerWantedLevel(normalPlayer), 3)
        mock.executeCommand(adminPlayer, "gtasa", "saveall")

        -- Verify exports table and 120000ms autosave timer
        assert_eq(exports.gtasa_core:getRegionAt(2495, -1688, 13), "LS")
        assert_eq(#exports.gtasa_core:getSpatialClusters(), 2)
        setElementPosition(normalPlayer, 2100.0, 1400.0, 11.0)
        mock.advanceTime(120000)
        destroyElement(normalPlayer)

        local reconnected = mock.createPlayer("NormalGuy", "SERIAL_NORM")
        triggerEvent("onPlayerJoin", reconnected)
        local nx, ny = getElementPosition(reconnected)
        assert_near(nx, 2100.0, 1e-4)
        assert_near(ny, 1400.0, 1e-4)
        assert_eq(getPlayerMoney(reconnected), 750)
    end)

    it("persists boolean false setting across gtasa_core reload (M1)", function()
        loadCoreMain()
        assert_eq(getConfig("friendly_fire"), true)

        local ok, err = setConfig("friendly_fire", false)
        assert_true(ok)
        assert_nil(err)
        assert_eq(getConfig("friendly_fire"), false)
        assert_eq(get("gtasa_core.friendly_fire"), "false")

        -- Simulate restart gtasa_core
        triggerEvent("onResourceStop", resourceRoot, resource)
        loadCoreMain()
        triggerEvent("onResourceStart", resourceRoot, resource)

        assert_eq(getConfig("friendly_fire"), false)
    end)

    it("isolates acc: and serial: namespaces when account name equals another player's serial (M2)", function()
        loadCoreMain()

        -- Guest joins with serial "COLLIDE_ID_999" and earns $900
        local guest = mock.createPlayer("GuestOne", "COLLIDE_ID_999")
        triggerEvent("onPlayerJoin", guest)
        assert_eq(getPlayerProfile(guest).account_key, "serial:COLLIDE_ID_999")
        assert_true(adjustPlayerMoney(guest, 400))
        assert_eq(getPlayerMoney(guest), 900)
        triggerEvent("onPlayerQuit", guest)
        destroyElement(guest)

        -- Another player logs in with accountName == "COLLIDE_ID_999" and different serial
        local registered = mock.createPlayer("AccOwner", "OTHER_SERIAL_111", { accountName = "COLLIDE_ID_999" })
        triggerEvent("onPlayerJoin", registered)
        local regProfile = getPlayerProfile(registered)
        assert_eq(regProfile.account_key, "acc:COLLIDE_ID_999")
        assert_eq(getPlayerMoney(registered), 500, "account must not collide with guest serial row")

        assert_true(adjustPlayerMoney(registered, 1000))
        assert_eq(getPlayerMoney(registered), 1500)
        triggerEvent("onPlayerQuit", registered)
        destroyElement(registered)

        -- Guest reconnects -> original $900 serial profile is untouched
        local guestAgain = mock.createPlayer("GuestOne", "COLLIDE_ID_999")
        triggerEvent("onPlayerJoin", guestAgain)
        assert_eq(getPlayerProfile(guestAgain).account_key, "serial:COLLIDE_ID_999")
        assert_eq(getPlayerMoney(guestAgain), 900)
    end)

    it("persists and restores CJ clothes across SQLite reconnect", function()
        loadCoreMain()

        local cj = mock.createPlayer("CJStyle", "SER_CJ_CLOTHES", { model = 0 })
        triggerEvent("onPlayerJoin", cj)
        addPedClothes(cj, "tshirtwhite", "tshirt", 0)
        addPedClothes(cj, "capgreen", "cap", 16)
        assert_true(savePlayerProfile(cj))
        triggerEvent("onPlayerQuit", cj)
        destroyElement(cj)

        local cjBack = mock.createPlayer("CJStyle", "SER_CJ_CLOTHES", { model = 0 })
        triggerEvent("onPlayerJoin", cjBack)
        local tex0, mod0 = getPedClothes(cjBack, 0)
        local tex16, mod16 = getPedClothes(cjBack, 16)
        assert_eq(tex0, "tshirtwhite")
        assert_eq(mod0, "tshirt")
        assert_eq(tex16, "capgreen")
        assert_eq(mod16, "cap")
    end)

    it("migrates legacy players table idempotently (init 2x) and persists stats_json + 200 HP round-trip", function()
        -- Seed a legacy 17-column players table (missing clothes_json and stats_json)
        local conn = dbConnect("sqlite", ":/gtasa_world.db")
        assert_true(
            dbExec(
                conn,
                "CREATE TABLE players ("
                    .. "account_key TEXT PRIMARY KEY, last_nick TEXT, x REAL, y REAL, z REAL, rot REAL, "
                    .. "interior INTEGER, dimension INTEGER, money INTEGER, health REAL, armor REAL, "
                    .. "skin INTEGER, weapons_json TEXT, deaths INTEGER, arrests INTEGER, crimes INTEGER, "
                    .. "updated_at INTEGER)"
            )
        )

        -- Run init 2x to verify idempotent schema migration
        loadCoreMain()
        triggerEvent("onResourceStop", resourceRoot, resource)
        loadCoreMain()

        local qh = dbQuery(conn, "PRAGMA table_info(players)")
        local cols = dbPoll(qh, -1)
        assert_eq(#cols, 19)
        assert_eq(cols[18].name, "clothes_json")
        assert_eq(cols[19].name, "stats_json")

        -- Novice join must NOT overwrite default stat 24 (569)
        local p = mock.createPlayer("BuffCJ", "SER_BUFF_CJ", { accountName = "buff_cj" })
        triggerEvent("onPlayerJoin", p)
        assert_eq(getPedStat(p, 24), 569)
        assert_eq(getElementHealth(p), 100)

        -- Upgrade stats (stat 24 = 1000 allows 200 HP)
        assert_true(setPedStat(p, 24, 1000))
        assert_true(setPedStat(p, 23, 1000))
        assert_true(setPedStat(p, 69, 1000))
        assert_true(setElementHealth(p, 200))
        assert_eq(getElementHealth(p), 200)

        triggerEvent("onPlayerQuit", p)
        destroyElement(p)

        -- Reconnect: applyProfileToPlayer must apply setPedStat BEFORE setElementHealth so 200 HP is restored
        local pBack = mock.createPlayer("BuffCJ", "SER_BUFF_CJ", { accountName = "buff_cj" })
        triggerEvent("onPlayerJoin", pBack)
        assert_eq(getPedStat(pBack, 24), 1000)
        assert_eq(getPedStat(pBack, 23), 1000)
        assert_eq(getPedStat(pBack, 69), 1000)
        assert_eq(getElementHealth(pBack), 200)
    end)

    it("verifies async ALTER TABLE via PRAGMA and marks dbTableReady = false when columns stay missing", function()
        -- Seed a legacy 17-column players table (missing clothes_json and stats_json)
        local conn = dbConnect("sqlite", ":/gtasa_world.db")
        assert_true(
            dbExec(
                conn,
                "CREATE TABLE players ("
                    .. "account_key TEXT PRIMARY KEY, last_nick TEXT, x REAL, y REAL, z REAL, rot REAL, "
                    .. "interior INTEGER, dimension INTEGER, money INTEGER, health REAL, armor REAL, "
                    .. "skin INTEGER, weapons_json TEXT, deaths INTEGER, arrests INTEGER, crimes INTEGER, "
                    .. "updated_at INTEGER)"
            )
        )

        local origDbExec = _G.dbExec
        local origOutputDebugString = _G.outputDebugString
        local debugLogs = {}
        local upsertCalls = 0
        _G.outputDebugString = function(msg, level)
            table.insert(debugLogs, { msg = tostring(msg), level = level })
            return origOutputDebugString(msg, level)
        end
        _G.dbExec = function(c, sql, ...)
            if type(sql) == "string" and string.find(sql, "ALTER TABLE players ADD COLUMN", 1, true) then
                -- Simulate MTA 1.6 async dbExec returning true while SQLite ALTER fails silently
                return true
            end
            if type(sql) == "string" and string.find(sql, "INSERT OR REPLACE INTO players", 1, true) then
                upsertCalls = upsertCalls + 1
            end
            return origDbExec(c, sql, ...)
        end

        loadCoreMain()

        local foundClothesErr = false
        local foundStatsErr = false
        for i = 1, #debugLogs do
            if debugLogs[i].level == 1 then
                if string.find(debugLogs[i].msg, "clothes_json", 1, true) then
                    foundClothesErr = true
                end
                if string.find(debugLogs[i].msg, "stats_json", 1, true) then
                    foundStatsErr = true
                end
            end
        end
        assert_true(foundClothesErr, "must log level-1 error when clothes_json remains missing after ALTER")
        assert_true(foundStatsErr, "must log level-1 error when stats_json remains missing after ALTER")

        local p = mock.createPlayer("LegacyAsync", "SER_ASYNC_FAIL")
        triggerEvent("onPlayerJoin", p)
        assert_true(savePlayerProfile(p))
        assert_eq(upsertCalls, 0, "ensureDbTable() must return false when migration failed, avoiding broken UPSERT")

        _G.dbExec = origDbExec
        _G.outputDebugString = origOutputDebugString
    end)

    it("resets whitelist stats to native GTA:SA defaults on logout/login identity switch without leaking", function()
        loadCoreMain()

        -- 1. Join as guest (stats = {}, stat 24 = 569, stat 23 = 0)
        local p = mock.createPlayer("StatSwitch", "SER_STAT_SWITCH")
        triggerEvent("onPlayerJoin", p)
        assert_eq(getPedStat(p, 24), 569)
        assert_eq(getPedStat(p, 23), 0)

        -- 2. Create existing account 'empty_acc' with stats = {} by logging in clean, then logging out
        local guestAcc = getPlayerAccount(p)
        mock.setPlayerAccount(p, "empty_acc")
        local emptyAcc = getPlayerAccount(p)
        triggerEvent("onPlayerLogin", p, guestAcc, emptyAcc)
        assert_true(savePlayerProfile(p))
        mock.setPlayerAccount(p, nil)
        triggerEvent("onPlayerLogout", p, emptyAcc, getPlayerAccount(p))

        -- 3. Login into brand-new account 'buff_acc' and raise stats to 1000
        mock.setPlayerAccount(p, "buff_acc")
        local buffAcc = getPlayerAccount(p)
        triggerEvent("onPlayerLogin", p, getPlayerAccount(p), buffAcc)
        assert_true(setPedStat(p, 24, 1000))
        assert_true(setPedStat(p, 23, 1000))
        assert_true(setPedStat(p, 69, 1000))
        assert_true(setElementHealth(p, 200))
        assert_eq(getElementHealth(p), 200)

        -- 4. Logout from buff_acc -> guest has stats = {}; stats MUST reset to 24->569, 23->0, 69->0 (no leak!)
        mock.setPlayerAccount(p, nil)
        local guestAfterLogout = getPlayerAccount(p)
        triggerEvent("onPlayerLogout", p, buffAcc, guestAfterLogout)
        assert_eq(getPlayerProfile(p).account_key, "serial:SER_STAT_SWITCH")
        assert_eq(getPedStat(p, 24), 569)
        assert_eq(getPedStat(p, 23), 0)
        assert_eq(getPedStat(p, 69), 0)
        assert_eq(getElementHealth(p), 100)
        assert_true(savePlayerProfile(p))
        assert_nil(getPlayerProfile(p).stats[24])
        assert_nil(getPlayerProfile(p).stats[23])

        -- 5. Raise guest stats and login into existing 'empty_acc' (stats = {}) -> must also reset cleanly
        assert_true(setPedStat(p, 24, 1000))
        assert_true(setPedStat(p, 23, 1000))
        mock.setPlayerAccount(p, "empty_acc")
        triggerEvent("onPlayerLogin", p, guestAfterLogout, getPlayerAccount(p))
        assert_eq(getPlayerProfile(p).account_key, "acc:empty_acc")
        assert_eq(getPedStat(p, 24), 569)
        assert_eq(getPedStat(p, 23), 0)
        assert_eq(getElementHealth(p), 100)
    end)

    it("provides all Wave 1-3 MTA 1.6 mock harness functions cleanly", function()
        local ped = createPed(105, 10, 20, 30)
        assert_true(setPedAnimation(ped, "ROB_BANK", "SHP_HandsUp_Scr", -1, false, false, false, true, 100, true))
        assert_not_nil(ped.animation)
        assert_eq(ped.animation.block, "ROB_BANK")
        assert_eq(ped.animation.anim, "SHP_HandsUp_Scr")
        assert_eq(ped.animation.time, -1)
        assert_eq(ped.animation.loop, false)
        assert_eq(ped.animation.updatePosition, false)
        assert_eq(ped.animation.interruptable, false)
        assert_eq(ped.animation.freezeLastFrame, true)
        assert_eq(ped.animation.blendTime, 100)
        assert_eq(ped.animation.retainPedState, true)
        assert_true(setPedAnimation(ped, "PED", "walk_civi"))
        assert_eq(ped.animation.time, -1)
        assert_eq(ped.animation.loop, true)
        assert_eq(ped.animation.updatePosition, true)
        assert_eq(ped.animation.interruptable, true)
        assert_eq(ped.animation.freezeLastFrame, true)
        assert_eq(ped.animation.blendTime, 250)
        assert_eq(ped.animation.retainPedState, false)
        assert_true(setPedAnimation(ped, false))
        assert_nil(ped.animation)

        assert_near(getPedGravity(ped), 0.008, 1e-6)
        assert_true(setPedGravity(ped, 0.002))
        assert_near(getPedGravity(ped), 0.002, 1e-6)

        local bx, by, bz = _G.getPedBonePosition(ped, 8)
        assert_near(bx, 10, 1e-6)
        assert_near(by, 20, 1e-6)
        assert_near(bz, 30.65, 1e-6)

        assert_true(_G.setPedDoingGangDriveby(ped, true))
        assert_true(_G.isPedDoingGangDriveby(ped))
        assert_true(_G.setPedControlState(ped, "vehicle_fire", true))
        assert_true(_G.getPedControlState(ped, "vehicle_fire"))
        assert_true(_G.setPedAnalogControlState(ped, "accelerate", 0.75))
        assert_near(_G.getPedAnalogControlState(ped, "accelerate"), 0.75, 1e-6)
        assert_true(_G.setPedAimTarget(ped, 1, 2, 3))

        local veh = createVehicle(432, 0, 0, 10)
        assert_eq(_G.getVehicleMaxPassengers(veh), 0)
        assert_true(_G.setVehicleTurretPosition(veh, 0.5, 0.1))
        local tx, ty = _G.getVehicleTurretPosition(veh)
        assert_near(tx, 0.5, 1e-6)
        assert_near(ty, 0.1, 1e-6)

        assert_true(_G.setElementAngularVelocity(veh, 0.1, 0.2, 0.3))
        local avx, avy, avz = _G.getElementAngularVelocity(veh)
        assert_near(avx, 0.1, 1e-6)
        assert_near(avy, 0.2, 1e-6)
        assert_near(avz, 0.3, 1e-6)

        assert_true(_G.setElementFrozen(veh, true))
        assert_true(_G.isElementFrozen(veh))
        assert_false(_G.isVehicleBlown(veh))
        assert_true(_G.setElementCollisionsEnabled(veh, false))
        local mat = _G.getElementMatrix(veh)
        assert_eq(#mat, 4)

        assert_true(_G.addVehicleUpgrade(veh, 1010))
        assert_eq(#_G.getVehicleUpgrades(veh), 1)
        assert_eq(_G.getVehicleUpgradeSlotName(1010), "Nitro")
        assert_true(#_G.getVehicleCompatibleUpgrades(veh) > 0)
        assert_true(_G.removeVehicleUpgrade(veh, 1010))
        assert_eq(#_G.getVehicleUpgrades(veh), 0)

        assert_true(_G.setVehicleHeadLightColor(veh, 100, 150, 200))
        local hr, hg, hb = _G.getVehicleHeadLightColor(veh)
        assert_eq(hr, 100)
        assert_eq(hg, 150)
        assert_eq(hb, 200)
        assert_eq(_G.getVehiclePaintjob(veh), 3)
        assert_true(_G.setVehiclePaintjob(veh, 1))
        assert_eq(_G.getVehiclePaintjob(veh), 1)
        assert_true(_G.setVehiclePlateText(veh, "GROVE4LF99"))
        assert_eq(_G.getVehiclePlateText(veh), "GROVE4LF")
        assert_eq(_G.getVehicleOverrideLights(veh), 0)
        assert_true(_G.setVehicleOverrideLights(veh, 2))
        assert_eq(_G.getVehicleOverrideLights(veh), 2)
        assert_true(_G.getVehicleEngineState(veh))
        assert_true(_G.setVehicleEngineState(veh, false))
        assert_false(_G.getVehicleEngineState(veh))
        assert_false(_G.isVehicleLocked(veh))
        assert_true(_G.setVehicleLocked(veh, true))
        assert_true(_G.isVehicleLocked(veh))

        assert_true(_G.isLineOfSightClear(0, 0, 0, 10, 10, 10))
        mock.setLineOfSightHandler(function() return false end)
        assert_false(_G.isLineOfSightClear(0, 0, 0, 10, 10, 10))
        assert_false(_G.processLineOfSight(0, 0, 0, 10, 10, 10))
        mock.setProcessLineOfSightHandler(function() return true, 5, 5, 5 end)
        assert_true(_G.processLineOfSight(0, 0, 0, 10, 10, 10))
        assert_eq(_G.getTrafficLightState(), 0)
        assert_true(_G.setTrafficLightState(4))
        assert_eq(_G.getTrafficLightState(), 4)

        local snd = _G.playSFX3D("pain_a", 1, 90, 10, 20, 30, false)
        assert_true(isElement(snd))
        assert_true(setElementInterior(snd, 10))
        assert_eq(getElementInterior(snd), 10)
        assert_true(_G.setSoundMaxDistance(snd, 30))
        assert_true(_G.setSoundVolume(snd, 0.8))
        assert_true(_G.engineSetModelLODDistance(18450, 300))

        local pCam = mock.createPlayer("CamP", "SER_CAM")
        assert_true(_G.setCameraInterior(pCam, 5))
        assert_eq(_G.getCameraInterior(pCam), 5)
    end)

    it("fails closed for remote NPC headshots without server-verifiable bodypart evidence", function()
        loadCoreMain()

        local shooter = mock.createPlayer("EvidenceCJ", "SER_EVIDENCE_1", { pos = { 100, 100, 10 } })
        local ped = createPed(10, 110, 100, 10)
        setElementSyncer(ped, shooter)

        -- A current syncer and a positive client loss are not proof of a head hit.
        local accepted = mock.triggerServerEvent(
            shooter,
            "gtasa:core:reportHeadshot",
            resourceRoot,
            ped,
            shooter,
            22,
            10
        )
        assert_false(accepted, "a forged positive-loss report from the current syncer must be rejected")
        assert_false(isPedDead(ped))
        assert_eq(getElementHealth(ped), 100)

        -- These server events do not expose a verified ped hit/bodypart pair to core.
        triggerEvent("onPlayerWeaponFire", shooter, 22, 110, 100, 11.45, nil, 100, 100, 11.45)
        setElementHealth(ped, 90)
        triggerEvent("onPedDamage", ped, 10)
        accepted = mock.triggerServerEvent(
            shooter,
            "gtasa:core:reportHeadshot",
            resourceRoot,
            ped,
            shooter,
            22,
            10
        )
        assert_false(accepted, "a nearby shot and ped loss still do not prove a headshot")
        assert_false(isPedDead(ped))
        assert_eq(getElementHealth(ped), 90, "only the native damage remains applied")
    end)

    it("ignores client knockback reports", function()
        loadCoreMain()

        local shooter = mock.createPlayer("EvidenceCJ", "SER_EVIDENCE_1", { pos = { 100, 100, 10 } })
        local forgedKnockback = createPed(10, 112, 100, 10)
        setElementVelocity(forgedKnockback, 0, 0, 0)
        mock.triggerServerEvent(shooter, "gtasa:core:reportKnockback", resourceRoot, forgedKnockback, "shotgun", 25)
        local vx, vy, vz = getElementVelocity(forgedKnockback)
        assert_near(vx + vy + vz, 0, 1e-6, "client-only knockback report must not move a ped")
    end)

    it("applies +50% (max 50) headshot bonus on onPlayerDamage when friendly_fire is true", function()
        loadCoreMain()

        local attacker = mock.createPlayer("AttackerP", "SER_ATT_1")
        local victim = mock.createPlayer("VictimP", "SER_VIC_1")
        local playerWasted = {}
        addEventHandler("onPlayerWasted", root, function(_ammo, killer, weapon, bodypart)
            table.insert(playerWasted, {
                victim = source,
                killer = killer,
                weapon = weapon,
                bodypart = bodypart,
            })
        end)

        -- friendly_fire is true by default: bodypart 9 + firearm applies +50% of loss (capped at 50)
        setElementHealth(victim, 80)
        triggerEvent("onPlayerDamage", victim, attacker, 24, 9, 40) -- +20 extra -> 60 HP
        assert_false(isPedDead(victim))
        assert_near(getElementHealth(victim), 60, 1e-6)

        -- Bonus is capped at 50 even for huge loss (e.g. 120 -> extra 50 -> 10 HP)
        triggerEvent("onPlayerDamage", victim, attacker, 34, 9, 120)
        assert_false(isPedDead(victim))
        assert_near(getElementHealth(victim), 10, 1e-6)

        -- Non-headshot bodypart does not apply bonus
        triggerEvent("onPlayerDamage", victim, attacker, 24, 3, 40)
        assert_near(getElementHealth(victim), 10, 1e-6)

        -- Godmode protects victim from headshot bonus
        setElementData(victim, "gtasa:godmode", true)
        triggerEvent("onPlayerDamage", victim, attacker, 24, 9, 40)
        assert_false(isPedDead(victim))
        assert_near(getElementHealth(victim), 10, 1e-6)
        setElementData(victim, "gtasa:godmode", false)

        -- friendly_fire = false disables player headshot bonus
        assert_true(setConfig("friendly_fire", false))
        triggerEvent("onPlayerDamage", victim, attacker, 24, 9, 40)
        assert_false(isPedDead(victim))
        assert_near(getElementHealth(victim), 10, 1e-6)

        -- Re-enable friendly_fire -> lethal headshot bonus calls killPed(victim, attacker, 24, 9)
        assert_true(setConfig("friendly_fire", true))
        triggerEvent("onPlayerDamage", victim, attacker, 24, 9, 30) -- extra 15 >= 10 HP -> killPed
        assert_true(isPedDead(victim))
        assert_eq(#playerWasted, 1)
        assert_eq(playerWasted[1].victim, victim)
        assert_eq(playerWasted[1].killer, attacker)
        assert_eq(playerWasted[1].weapon, 24)
        assert_eq(playerWasted[1].bodypart, 9)
    end)

    it("applies knockback only from server-verified ped deaths and honors the toggle", function()
        loadCoreMain()

        assert_true(getConfig("ragdoll_knockback"))
        assert_true(getElementData(resourceRoot, "gtasa:ragdollKnockback"))

        local player = mock.createPlayer("KnockCJ", "SER_KB_1", { pos = { 100, 100, 10 } })
        local syncer = mock.createPlayer("SyncerCJ", "SER_KB_2", { pos = { 102, 100, 10 } })
        local ped = createPed(10, 110, 100, 10) -- +X from player
        setElementSyncer(ped, syncer)
        -- A client knockback report is ignored.
        mock.clearClientEvents()
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, ped, "shotgun", 25)
        local vx, vy, vz = getElementVelocity(ped)
        assert_near(vx + vy + vz, 0, 1e-6)

        -- onPedWasted supplies the actual killer and weapon; only this event applies the impulse.
        killPed(ped, player, 25, 3)
        vx, vy, vz = getElementVelocity(ped)
        assert_near(vx, 0.26, 1e-4)
        assert_near(vy, 0.0, 1e-4)
        assert_near(vz, 0.18, 1e-4)

        local cEvents = mock.getClientEvents()
        assert_eq(#cEvents, 1)
        assert_eq(cEvents[1].target, syncer)
        assert_eq(cEvents[1].name, "gtasa:core:applyKnockback")
        assert_eq(cEvents[1].args[1], ped)
        assert_near(cEvents[1].args[2], 0.26, 1e-4)

        -- A repeated client report cannot add another impulse.
        setElementVelocity(ped, 0, 0, 0)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, ped, "shotgun", 25)
        vx, vy, vz = getElementVelocity(ped)
        assert_near(vx + vy + vz, 0, 1e-6, "client reports must not apply knockback")

        -- A server-verified explosion kill is also attributed through onPedWasted.
        local explosionPed = createPed(10, 110, 100, 10)
        setElementSyncer(explosionPed, syncer)
        killPed(explosionPed, player, 35, 3)
        vx, vy, vz = getElementVelocity(explosionPed)
        assert_near(vx, 0.36, 1e-4)
        assert_near(vy, 0.0, 1e-4)
        assert_near(vz, 0.28, 1e-4)

        -- Anti-spoof: wrong weapon for shotgun/explosion rejected
        mock.advanceTime(300)
        setElementVelocity(ped, 0, 0, 0)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, ped, "shotgun", 22)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, ped, "explosion", 22)
        vx, vy, vz = getElementVelocity(ped)
        assert_near(vx + vy + vz, 0, 1e-6, "incompatible weapon must be rejected")

        -- Anti-spoof: >160m, different interior, different dimension rejected
        local farPed = createPed(10, 270, 100, 10)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, farPed, "shotgun", 25)
        local fx, fy, fz = getElementVelocity(farPed)
        assert_near(fx + fy + fz, 0, 1e-6, "knockback beyond 160m must be rejected")

        local intPed = createPed(10, 105, 100, 10)
        setElementInterior(intPed, 2)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, intPed, "shotgun", 25)
        local ix, iy, iz = getElementVelocity(intPed)
        assert_near(ix + iy + iz, 0, 1e-6, "knockback across different interior must be rejected")

        local dimPed = createPed(10, 105, 100, 10)
        setElementDimension(dimPed, 4)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, dimPed, "shotgun", 25)
        local dx, dy, dz = getElementVelocity(dimPed)
        assert_near(dx + dy + dz, 0, 1e-6, "knockback across different dimension must be rejected")

        -- Runover reports fail closed because MTA has no server-side ped-damage attribution event.
        mock.advanceTime(300)
        setElementVelocity(ped, 0, 0, 0)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, ped, "runover", 49)
        vx, vy, vz = getElementVelocity(ped)
        assert_near(vx + vy + vz, 0, 1e-6, "runover without vehicle must be rejected")

        local runoverPed = createPed(10, 102, 100, 10)
        mock.advanceTime(100)
        local car = createVehicle(411, 100, 100, 10)
        warpPedIntoVehicle(player, car, 1) -- passenger seat
        setElementVelocity(car, 0.5, 0, 0) -- 90 km/h
        mock.advanceTime(100)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, runoverPed, "runover", 49)
        vx, vy, vz = getElementVelocity(runoverPed)
        assert_near(vx + vy + vz, 0, 1e-6, "runover from passenger seat must be rejected")

        warpPedIntoVehicle(player, car, 0) -- driver seat
        setElementVelocity(car, 0.05, 0, 0) -- 9 km/h (< 20 km/h)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, runoverPed, "runover", 49)
        vx, vy, vz = getElementVelocity(runoverPed)
        assert_near(vx + vy + vz, 0, 1e-6, "runover below 20 km/h must be rejected")

        setElementVelocity(car, 0.5, 0, 0) -- 90 km/h
        setElementHealth(runoverPed, 100)
        local otherDriver = mock.createPlayer("OtherDriver", "SER_KB_3", { pos = { 90, 100, 10 } })
        setElementSyncer(runoverPed, otherDriver)
        setElementHealth(runoverPed, 90)
        triggerEvent("onPedDamage", runoverPed, 10)
        assert_near(getElementHealth(runoverPed), 90, 1e-6)
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, runoverPed, "runover", 49)
        vx, vy, vz = getElementVelocity(runoverPed)
        assert_near(
            vx + vy + vz,
            0,
            1e-6,
            "another player's observed hit must not authorize this driver's runover report"
        )
        assert_nil(ped.animation, "dead ped knockback does not start an animation")

        -- A server-verified high-caliber head kill gets the heavy impulse.
        local hsPed = createPed(10, 100, 110, 10) -- +Y from player
        setElementSyncer(hsPed, syncer)
        mock.clearClientEvents()
        killPed(hsPed, player, 24, 9)
        assert_true(isPedDead(hsPed))
        local hvx, hvy, hvz = getElementVelocity(hsPed)
        assert_near(hvx, 0.0, 1e-4)
        assert_near(hvy, 0.18, 1e-4)
        assert_near(hvz, 0.12, 1e-4)

        -- Disabling ragdoll_knockback updates elementData and suppresses knockback completely
        assert_true(setConfig("ragdoll_knockback", false))
        assert_false(getElementData(resourceRoot, "gtasa:ragdollKnockback"))
        mock.advanceTime(300)
        setElementVelocity(ped, 0, 0, 0)
        setPedAnimation(ped, false)
        mock.clearClientEvents()
        mock.triggerServerEvent(player, "gtasa:core:reportKnockback", resourceRoot, ped, "shotgun", 25)
        vx, vy, vz = getElementVelocity(ped)
        assert_near(vx + vy + vz, 0, 1e-6, "disabled ragdoll_knockback must not apply velocity")
        assert_nil(ped.animation, "disabled ragdoll_knockback must not apply animation")
        assert_eq(#mock.getClientEvents(), 0, "disabled ragdoll_knockback must not trigger client event")

        local hsPedOff = createPed(10, 100, 112, 10)
        killPed(hsPedOff, player, 24, 9)
        assert_true(isPedDead(hsPedOff))
        local ovx, ovy, ovz = getElementVelocity(hsPedOff)
        assert_near(ovx + ovy + ovz, 0, 1e-6, "disabled ragdoll_knockback must not apply headshot_heavy")
    end)
end)

describe("gtasa_core :: g_combat_logic", function()
    local Combat

    beforeEach(function()
        GtasaCombatLogic = nil
        Combat = dofile(CORE_DIR .. "shared/g_combat_logic.lua")
    end)

    it("defines headshot constants and validates firearm weapon IDs (integer 22..38)", function()
        assert_eq(Combat.HEAD_BODYPART, 9)
        assert_near(Combat.HEADSHOT_MAX_DIST, 160.0, 1e-6)
        assert_eq(Combat.HEADSHOT_THROTTLE_MS, 150)
        assert_true(Combat.HEAVY_POLICE_SKINS[285])
        assert_true(Combat.HEAVY_POLICE_SKINS[287])
        assert_nil(Combat.HEAVY_POLICE_SKINS[280])

        assert_true(Combat.isHeadshotFirearm(22))
        assert_true(Combat.isHeadshotFirearm(24))
        assert_true(Combat.isHeadshotFirearm(28))
        assert_true(Combat.isHeadshotFirearm(31))
        assert_true(Combat.isHeadshotFirearm(34))
        assert_true(Combat.isHeadshotFirearm(38))

        assert_false(Combat.isHeadshotFirearm(0))
        assert_false(Combat.isHeadshotFirearm(4))
        assert_false(Combat.isHeadshotFirearm(21))
        assert_false(Combat.isHeadshotFirearm(39))
        assert_false(Combat.isHeadshotFirearm(24.5))
        assert_false(Combat.isHeadshotFirearm(nil))
        assert_false(Combat.isHeadshotFirearm("24"))
        assert_false(Combat.isHeadshotFirearm(0 / 0))
        assert_false(Combat.isHeadshotFirearm(math.huge))
    end)

    it("computes headshot outcomes for civilians, regular police, and heavy police (SWAT/Army)", function()
        -- Non-firearm returns false, unchanged health
        local kill, nextHp = Combat.computeHeadshotOutcome(80, 20, 4, false, 10)
        assert_false(kill)
        assert_eq(nextHp, 80)

        -- Civilians die instantly from ANY firearm (pistol 22, SMG 28)
        kill, nextHp = Combat.computeHeadshotOutcome(100, 10, 22, false, 10)
        assert_true(kill)
        assert_eq(nextHp, 0)

        kill, nextHp = Combat.computeHeadshotOutcome(100, 8, 28, false, 10)
        assert_true(kill)
        assert_eq(nextHp, 0)

        -- Regular police (280): high-caliber (Deagle 24, AK 30, Sniper 34) is 1-hit kill
        kill, nextHp = Combat.computeHeadshotOutcome(100, 20, 24, true, 280)
        assert_true(kill)
        assert_eq(nextHp, 0)

        kill, nextHp = Combat.computeHeadshotOutcome(100, 25, 30, true, 280)
        assert_true(kill)
        assert_eq(nextHp, 0)

        -- Regular police (280): light firearm (9mm 22) deals max(65, loss * 1.8)
        kill, nextHp = Combat.computeHeadshotOutcome(100, 15, 22, true, 280)
        assert_false(kill)
        assert_near(nextHp, 35, 1e-6)

        kill, nextHp = Combat.computeHeadshotOutcome(60, 15, 22, true, 280)
        assert_true(kill)
        assert_eq(nextHp, 0)

        -- Heavy police SWAT (285) / Army (287): light firearm deals max(45, loss * 1.2)
        kill, nextHp = Combat.computeHeadshotOutcome(100, 15, 22, true, 285)
        assert_false(kill)
        assert_near(nextHp, 55, 1e-6)

        kill, nextHp = Combat.computeHeadshotOutcome(40, 15, 22, true, 285)
        assert_true(kill)
        assert_eq(nextHp, 0)

        -- Heavy police Army (287): high-caliber deals max(60, loss * 1.5)
        kill, nextHp = Combat.computeHeadshotOutcome(100, 25, 30, true, 287)
        assert_false(kill)
        assert_near(nextHp, 40, 1e-6)

        kill, nextHp = Combat.computeHeadshotOutcome(100, 50, 34, true, 287)
        assert_false(kill)
        assert_near(nextHp, 25, 1e-6)

        kill, nextHp = Combat.computeHeadshotOutcome(50, 25, 30, true, 287)
        assert_true(kill)
        assert_eq(nextHp, 0)
    end)

    it("classifies knockback kinds and computes directional impulses with clamping and fallback", function()
        assert_near(Combat.KNOCKBACK_MIN_RUNOVER_KMH, 25.0, 1e-6)
        assert_eq(Combat.KNOCKBACK_THROTTLE_MS, 250)
        assert_true(Combat.SHOTGUN_WEAPONS[25])
        assert_true(Combat.SHOTGUN_WEAPONS[26])
        assert_true(Combat.SHOTGUN_WEAPONS[27])
        assert_true(Combat.EXPLOSION_WEAPONS[16])
        assert_true(Combat.EXPLOSION_WEAPONS[35])
        assert_true(Combat.EXPLOSION_WEAPONS[36])
        assert_true(Combat.EXPLOSION_WEAPONS[37])
        assert_true(Combat.EXPLOSION_WEAPONS[39])
        assert_true(Combat.EXPLOSION_WEAPONS[51])

        assert_eq(Combat.classifyKnockbackKind(49, true, 25.0), "runover")
        assert_eq(Combat.classifyKnockbackKind(49, true, 80.0), "runover")
        assert_nil(Combat.classifyKnockbackKind(49, true, 24.9))
        assert_eq(Combat.classifyKnockbackKind(16, false, 0), "explosion")
        assert_eq(Combat.classifyKnockbackKind(35, false, 0), "explosion")
        assert_eq(Combat.classifyKnockbackKind(51, false, 0), "explosion")
        assert_eq(Combat.classifyKnockbackKind(25, false, 0), "shotgun")
        assert_eq(Combat.classifyKnockbackKind(27, false, 0), "shotgun")
        assert_nil(Combat.classifyKnockbackKind(22, false, 0))
        assert_nil(Combat.classifyKnockbackKind(31, false, 0))

        -- Runover < 20 km/h -> nil; >= 20 km/h clamps h in [0.16, 0.45] and vz in [0.16, 0.30]
        assert_nil(Combat.computeKnockbackImpulse("runover", 49, 0, 0, 5, 0, 19.9))
        local impSlow = Combat.computeKnockbackImpulse("runover", 49, 0, 0, 10, 0, 20.0)
        assert_not_nil(impSlow)
        assert_near(impSlow.vx, 0.16, 1e-6)
        assert_near(impSlow.vy, 0.0, 1e-6)
        assert_near(impSlow.vz, 0.172, 1e-6)
        assert_eq(impSlow.animBlock, "PED")
        assert_eq(impSlow.animName, "FALL_back")

        local impFast = Combat.computeKnockbackImpulse("runover", 49, 0, 0, 0, -10, 200.0)
        assert_not_nil(impFast)
        assert_near(impFast.vx, 0.0, 1e-6)
        assert_near(impFast.vy, -0.45, 1e-6)
        assert_near(impFast.vz, 0.30, 1e-6)

        -- Zero-distance fallback -> unit vector (0, 1)
        local impZero = Combat.computeKnockbackImpulse("shotgun", 25, 5, 5, 5, 5, 0)
        assert_not_nil(impZero)
        assert_near(impZero.vx, 0.0, 1e-6)
        assert_near(impZero.vy, 0.26, 1e-6)
        assert_near(impZero.vz, 0.18, 1e-6)
        assert_eq(impZero.animBlock, "PED")
        assert_eq(impZero.animName, "KO_shot_front")

        local impExp = Combat.computeKnockbackImpulse("explosion", 35, 0, 0, 3, 4, 0)
        assert_not_nil(impExp)
        assert_near(impExp.vx, 0.6 * 0.36, 1e-6)
        assert_near(impExp.vy, 0.8 * 0.36, 1e-6)
        assert_near(impExp.vz, 0.28, 1e-6)
        assert_eq(impExp.animBlock, "PED")
        assert_eq(impExp.animName, "KO_shot_front")

        -- headshot_heavy requires HIGH_CALIBER_WEAPONS
        assert_nil(Combat.computeKnockbackImpulse("headshot_heavy", 22, 0, 0, 10, 0, 0))
        local impHs = Combat.computeKnockbackImpulse("headshot_heavy", 24, 0, 0, 10, 0, 0)
        assert_not_nil(impHs)
        assert_near(impHs.vx, 0.18, 1e-6)
        assert_near(impHs.vy, 0.0, 1e-6)
        assert_near(impHs.vz, 0.12, 1e-6)
        assert_eq(impHs.animBlock, "PED")
        assert_eq(impHs.animName, "KO_shot_face")

        assert_nil(Combat.computeKnockbackImpulse("unknown", 25, 0, 0, 10, 0, 0))
    end)
end)

describe("gtasa_core :: c_headshot client", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        GtasaCombatLogic = nil
        _G.localPlayer = mock.createPlayer("LocalCJ", "SER_LOCAL_HS")
        dofile(CORE_DIR .. "shared/g_combat_logic.lua")
    end)

    it("does not report NPC headshots without server-verifiable damage evidence", function()
        local sent = {}
        _G.triggerServerEvent = function(evtName, srcElem, ...)
            table.insert(sent, { name = evtName, source = srcElem, args = { ... } })
            return true
        end

        dofile(CORE_DIR .. "client/c_headshot.lua")

        local otherPlayer = mock.createPlayer("OtherP", "SER_OTHER_HS")
        local ped = createPed(10, 10, 10, 5)
        setElementSyncer(ped, localPlayer)
        triggerEvent("onClientPedDamage", ped, localPlayer, 22, 9, 18)
        triggerEvent("onClientPedDamage", ped, otherPlayer, 22, 9, 18)
        assert_eq(#sent, 0, "client damage details cannot prove a server-side headshot")

        triggerEvent("onClientResourceStop", resourceRoot)
        triggerEvent("onClientPedDamage", ped, localPlayer, 24, 9, 35)
        assert_eq(#sent, 0)
    end)

    it("never reports client-authored knockback and applies server knockback to the syncer",
        function()
            local sent = {}
            _G.triggerServerEvent = function(evtName, srcElem, ...)
                table.insert(sent, {
                    name = evtName,
                    source = srcElem,
                    args = { ... },
                })
                return true
            end

            setElementData(resourceRoot, "gtasa:ragdollKnockback", true)
            dofile(CORE_DIR .. "client/c_headshot.lua")

            local ped1 = createPed(10, 10, 10, 5)
            local ped2 = createPed(12, 12, 10, 5)
            local otherPlayer = mock.createPlayer("OtherDriver", "SER_OTHER_KB")
            local car = createVehicle(411, 8, 10, 5)
            warpPedIntoVehicle(localPlayer, car, 0)

            -- Damage callbacks are client-only and never authorize server knockback.
            triggerEvent("onClientPedDamage", ped1, localPlayer, 25, 3, 30)
            assert_eq(#sent, 0)

            -- Immediate duplicate within 250ms throttled
            triggerEvent("onClientPedDamage", ped1, localPlayer, 25, 3, 30)
            assert_eq(#sent, 0)

            -- Runover reports are not sent because the server cannot verify attribution.
            setElementVelocity(car, 0.1, 0, 0) -- 18 km/h
            triggerEvent("onClientPedDamage", ped2, car, 49, 3, 15)
            assert_eq(#sent, 0)

            -- A fast vehicle does not change the fail-closed behavior.
            setElementVelocity(car, 0.2, 0, 0) -- 36 km/h
            triggerEvent("onClientPedDamage", ped2, car, 49, 3, 25)
            assert_eq(#sent, 0)

            -- Vehicle driven by another player ignored
            local otherCar = createVehicle(411, 8, 12, 5)
            warpPedIntoVehicle(otherPlayer, otherCar, 0)
            setElementVelocity(otherCar, 0.4, 0, 0)
            mock.advanceTime(300)
            triggerEvent("onClientPedDamage", ped2, otherCar, 49, 3, 25)
            assert_eq(#sent, 0)

            -- Disabled via gtasa:ragdollKnockback == false -> ignores shotgun knockback
            setElementData(resourceRoot, "gtasa:ragdollKnockback", false)
            mock.advanceTime(300)
            triggerEvent("onClientPedDamage", ped1, localPlayer, 25, 3, 30)
            triggerEvent("onClientPedDamage", ped2, car, 49, 3, 25)
            assert_eq(#sent, 0, "client damage must not send reportKnockback")

            -- applyKnockback listener applies velocity + animation when localPlayer is syncer
            setElementSyncer(ped1, localPlayer)
            triggerEvent("gtasa:core:applyKnockback", resourceRoot, ped1, 0.25, 0.0, 0.18, "PED", "KO_shot_front")
            local vx, vy, vz = getElementVelocity(ped1)
            assert_near(vx, 0.25, 1e-4)
            assert_near(vy, 0.0, 1e-4)
            assert_near(vz, 0.18, 1e-4)
            assert_not_nil(ped1.animation)
            assert_eq(ped1.animation.block, "PED")
            assert_eq(ped1.animation.anim, "KO_shot_front")

            -- Non-syncer ignores applyKnockback
            setElementSyncer(ped2, otherPlayer)
            setElementVelocity(ped2, 0, 0, 0)
            triggerEvent("gtasa:core:applyKnockback", resourceRoot, ped2, 0.30, 0.10, 0.20, "PED", "FALL_back")
            local vx2, vy2, vz2 = getElementVelocity(ped2)
            assert_near(vx2 + vy2 + vz2, 0, 1e-6)

            triggerEvent("onClientResourceStop", resourceRoot)
        end
    )
end)
