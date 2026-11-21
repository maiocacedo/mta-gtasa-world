-- luacheck: globals describe it beforeEach assert_eq assert_true assert_false assert_nil assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource triggerEvent getElementsByType isElement getElementModel
-- luacheck: globals getElementPosition setElementPosition getElementHealth getPedArmor getElementData
-- luacheck: globals getPedOccupiedVehicle getPlayerMoney getPlayerWantedLevel getPedWeapon getPedClothes
-- luacheck: globals isVehicleDamageProof getGravity getGameSpeed getWeather getTime isPedWearingJetpack
-- luacheck: globals GtasaFreeroamData GtasaFreeroamLogic

local mock = require("tests.harness.mta_mock")
local FR_DIR = "resources/[gtasa-world]/gtasa_freeroam/"

local function loadFreeroamPure()
    _G.GtasaFreeroamData = nil
    _G.GtasaFreeroamLogic = nil
    local Data = dofile(FR_DIR .. "shared/g_freeroam_data.lua")
    local Logic = dofile(FR_DIR .. "server/s_freeroam_logic.lua")
    return Data, Logic
end

local function loadFreeroamServer()
    local saves = {}
    local configs = {
        traffic_density = 1.0,
        ped_density = 1.0,
        friendly_fire = true,
        keep_weapons_on_wasted = false,
        enable_army_rhino = true,
    }
    local wantedCalls = {}

    mock.registerExport("gtasa_core", "savePlayerProfile", function(player)
        table.insert(saves, player)
        return true
    end)
    mock.registerExport("gtasa_core", "adjustPlayerMoney", function(player, delta)
        local cur = getPlayerMoney(player) or 0
        local nextBal = math.max(0, cur + math.floor(tonumber(delta) or 0))
        _G.setPlayerMoney(player, nextBal)
        return true, nextBal
    end)
    mock.registerExport("gtasa_core", "getAllConfig", function()
        local out = {}
        for k, v in pairs(configs) do
            out[k] = { value = v }
        end
        return out
    end)
    mock.registerExport("gtasa_core", "setConfig", function(key, value)
        configs[key] = value
        return true, nil
    end)
    mock.registerExport("gtasa_core", "getPoolUsage", function()
        return { total = 12, maxTotal = 96, traffic_veh = 5, ped = 5, police_veh = 2 }
    end)
    mock.registerExport("gtasa_core", "getSpatialClusters", function()
        return { { id = "cluster_1" } }
    end)
    mock.registerExport("gtasa_police", "setWantedLevel", function(player, stars, reason)
        table.insert(wantedCalls, { player = player, stars = stars, reason = reason })
        _G.setPlayerWantedLevel(player, stars)
        return true
    end)

    _G.GtasaFreeroamData = nil
    _G.GtasaFreeroamLogic = nil
    dofile(FR_DIR .. "server/s_main.lua")

    return {
        saves = saves,
        configs = configs,
        wantedCalls = wantedCalls,
    }
end

describe("gtasa_freeroam :: pure validators and FIFO vehicle tracker", function()
    local Logic

    beforeEach(function()
        local _, l = loadFreeroamPure()
        Logic = l
    end)

    it("validates vehicles, skins, weapons, gravity, game speed, and CJ-only clothes", function()
        assert_true(Logic.validateVehicleModel(411))
        assert_false(Logic.validateVehicleModel(399))
        assert_false(Logic.validateVehicleModel(612))

        assert_true(Logic.validateSkinId(0))
        assert_true(Logic.validateSkinId(270))
        assert_false(Logic.validateSkinId(74))
        assert_false(Logic.validateSkinId(400))

        local okW, w = Logic.validateWeaponGrant(31, 500)
        assert_true(okW)
        assert_eq(w.id, 31)
        assert_eq(w.ammo, 500)
        assert_false(Logic.validateWeaponGrant(999, 100))

        assert_true(Logic.validateGravity(0.002))
        assert_false(Logic.validateGravity(0.5))
        assert_true(Logic.validateGameSpeed(1.5))
        assert_false(Logic.validateGameSpeed(10.0))

        local okC, errC = Logic.validateClothesAction("shirt_grove_green", 105)
        assert_false(okC)
        assert_eq(errC, "cj_only")
        local okC2 = Logic.validateClothesAction("shirt_grove_green", 0)
        assert_true(okC2)
    end)

    it("enforces FIFO eviction at MAX_VEHICLES_PER_PLAYER = 3", function()
        local tracker = Logic.createVehicleTracker(3)
        assert_nil(tracker.track("p1", "v1"))
        assert_nil(tracker.track("p1", "v2"))
        assert_nil(tracker.track("p1", "v3"))
        assert_eq(tracker.getCount("p1"), 3)
        local evicted = tracker.track("p1", "v4")
        assert_eq(evicted, "v1")
        assert_eq(tracker.getCount("p1"), 3)
    end)
end)

describe("gtasa_freeroam :: server s_main integration (MTA mock)", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    it("spawns up to 3 vehicles per player with FIFO cleanup and repairs/flips/proofs vehicle", function()
        loadFreeroamServer()
        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { 2495, -1688, 13.5 } })

        mock.triggerServerEvent(p1, "gtasa:fr:spawnVehicle", resourceRoot, 411)
        local v1 = getPedOccupiedVehicle(p1)
        assert_not_nil(v1)
        assert_eq(getElementModel(v1), 411)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:spawnVehicle", resourceRoot, 522)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:spawnVehicle", resourceRoot, 487)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:spawnVehicle", resourceRoot, 432)

        assert_false(isElement(v1), "Oldest 1st vehicle must be evicted when spawning 4th")
        assert_eq(#getElementsByType("vehicle"), 3)

        local curVeh = getPedOccupiedVehicle(p1)
        _G.setElementHealth(curVeh, 350)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "repair")
        assert_eq(getElementHealth(curVeh), 1000)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
        assert_true(isVehicleDamageProof(curVeh))

        -- Quit cleans up all player's spawned vehicles
        triggerEvent("onPlayerQuit", p1, "Quit")
        assert_eq(#getElementsByType("vehicle"), 0)
    end)

    it("handles skins, CJ clothes, weapons, jetpack, teleports, world controls, and chaos for any player", function()
        local env = loadFreeroamServer()
        local p1 = mock.createPlayer("Friend1", "SER_F1", { pos = { 0, 0, 10 }, money = 500, model = 105 })
        local p2 = mock.createPlayer("Friend2", "SER_F2", { pos = { 2000, 1000, 15 } })

        -- Clothes denied while skin == 105
        mock.triggerServerEvent(p1, "gtasa:fr:cjClothes", resourceRoot, "hat_cap_green")
        assert_false(getPedClothes(p1, 16))

        -- Switch to CJ (0) and equip clothes
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setSkin", resourceRoot, 0)
        assert_eq(getElementModel(p1), 0)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:cjClothes", resourceRoot, "hat_cap_green")
        local tex16 = getPedClothes(p1, 16)
        assert_eq(tex16, "tex_16_8")

        -- Heal, Jetpack, Money, Weapons
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:playerAction", resourceRoot, "heal")
        assert_eq(getPedArmor(p1), 100)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:playerAction", resourceRoot, "jetpack")
        assert_true(isPedWearingJetpack(p1))
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:playerAction", resourceRoot, "give_money", 10000)
        assert_eq(getPlayerMoney(p1), 10500)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:giveWeapon", resourceRoot, 31, 500)
        assert_eq(getPedWeapon(p1, 5), 31)

        -- Teleport to friend
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:teleportPlayer", resourceRoot, "Friend2")
        local px, py = getElementPosition(p1)
        assert_near(px, 2002, 1.0)
        assert_near(py, 1002, 1.0)

        -- Wanted, Weather, Time, Config, Chaos (all open to regular friends)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setWanted", resourceRoot, 4)
        assert_eq(getPlayerWantedLevel(p1), 4)
        assert_eq(#env.wantedCalls, 1)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setWeather", resourceRoot, 8)
        assert_eq(getWeather(), 8)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setTime", resourceRoot, 23, 0)
        local h, m = getTime()
        assert_eq(h, 23)
        assert_eq(m, 0)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setConfig", resourceRoot, "traffic_density", 0.5)
        assert_near(env.configs.traffic_density, 0.5, 1e-4)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "gravity", 0.002)
        assert_near(getGravity(), 0.002, 1e-5)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "game_speed", 1.5)
        assert_near(getGameSpeed(), 1.5, 1e-5)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "godmode", true)
        assert_true(getElementData(p1, "gtasa:godmode"))
        assert_not_nil(p2)
    end)
end)
