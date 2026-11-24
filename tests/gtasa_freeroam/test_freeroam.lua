-- luacheck: globals describe it beforeEach afterEach assert_eq assert_true assert_false assert_nil
-- luacheck: globals assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource triggerEvent getElementsByType isElement createElement getElementModel
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementVelocity setElementVelocity getElementAngularVelocity setElementAngularVelocity
-- luacheck: globals getElementInterior getElementDimension isElementFrozen getPedGravity
-- luacheck: globals getElementHealth getPedArmor getElementData setElementData
-- luacheck: globals getPlayerMoney getPlayerWantedLevel getPedWeapon getPedClothes getPedStat setPedStat
-- luacheck: globals isVehicleDamageProof getGravity getGameSpeed getWeather getTime isPedWearingJetpack
-- luacheck: globals getVehicleColor setVehicleColor getVehicleHeadLightColor getVehicleUpgrades
-- luacheck: globals getVehiclePaintjob getVehiclePlateText getVehicleOverrideLights getVehicleEngineState
-- luacheck: globals isVehicleLocked getPedOccupiedVehicle warpPedIntoVehicle createVehicle destroyElement
-- luacheck: globals removePedFromVehicle setElementInterior setPedWearingJetpack wasEventCancelled
-- luacheck: globals isPedDoingGangDriveby getPedWeaponSlot getPedCameraRotation setPedControlState killPed
-- luacheck: globals getBlurLevel setBlurLevel setPedAnimation getPedAnimation
-- luacheck: globals GtasaFreeroamData GtasaFreeroamLogic GtasaFreeroamClient exports os

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
    mock.installGlobals()
end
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
        armed_ped_chance = 0.12,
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
    local elementDataHandlers = {}
    local origAddEventHandler = _G.addEventHandler
    _G.addEventHandler = function(evtName, attachedTo, fn, getPropagated)
        if evtName == "onElementDataChange" then
            table.insert(elementDataHandlers, fn)
        end
        return origAddEventHandler(evtName, attachedTo, fn, getPropagated)
    end
    dofile(FR_DIR .. "server/s_main.lua")
    _G.addEventHandler = origAddEventHandler

    return {
        saves = saves,
        configs = configs,
        wantedCalls = wantedCalls,
        elementDataHandlers = elementDataHandlers,
    }
end

describe("gtasa_freeroam :: pure validators and FIFO vehicle tracker", function()
    local Data, Logic

    beforeEach(function()
        local d, l = loadFreeroamPure()
        Data = d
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

    it("allows armed_ped_chance and ragdoll_knockback in ALLOWED_CONFIG_KEYS and exposes 3 stunt presets", function()
        assert_true(Logic.validateConfigKey("armed_ped_chance"))
        assert_true(Logic.validateConfigKey("ragdoll_knockback"))
        assert_true(Data.ALLOWED_CONFIG_KEYS.ragdoll_knockback)

        local vm = Data.TELEPORTS_BY_ID["stunt_verdant_megaramp"]
        local sm = Data.TELEPORTS_BY_ID["stunt_santa_maria_park"]
        local mc = Data.TELEPORTS_BY_ID["stunt_chiliad_skyramp"]
        assert_not_nil(vm)
        assert_not_nil(sm)
        assert_not_nil(mc)

        assert_eq(vm.rot, 90)
        assert_true(vm.awaitGround)
        assert_near(vm.deckZ, 77.27, 1e-3)
        assert_eq(#vm.pads, 3)

        assert_eq(sm.rot, 180)
        assert_true(sm.awaitGround)
        assert_near(sm.deckZ, 6.85, 1e-3)
        assert_eq(#sm.pads, 3)

        assert_eq(mc.rot, 270)
        assert_true(mc.awaitGround)
        assert_near(mc.deckZ, 482.72, 1e-3)
        assert_eq(#mc.pads, 3)

        assert_not_nil(Data.MAP_POI_CATEGORIES)
        assert_eq(#Data.MAP_POI_CATEGORIES, 8)
        assert_not_nil(Data.FALLBACK_MAP_POIS)
        assert_true(#Data.FALLBACK_MAP_POIS >= 3)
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

    it("exposes all 311 valid MTA 1.6 skins categorized and validates skin IDs", function()
        assert_not_nil(Data.SKIN_CATEGORIES)
        assert_eq(#Data.SKIN_CATEGORIES, 8)
        assert_eq(Data.SKIN_CATEGORIES[1], "Todas")
        assert_eq(#Data.SKINS, 311)
        assert_not_nil(Data.SKINS_BY_ID)

        local validCats = {}
        for i = 2, #Data.SKIN_CATEGORIES do
            validCats[Data.SKIN_CATEGORIES[i]] = true
        end

        for id = 0, 312 do
            if id == 74 or id == 208 then
                assert_nil(Data.SKINS_BY_ID[id])
                assert_false(Logic.validateSkinId(id))
            else
                local entry = Data.SKINS_BY_ID[id]
                assert_not_nil(entry, "Missing valid skin ID " .. tostring(id))
                assert_eq(entry.id, id)
                assert_true(type(entry.name) == "string" and #entry.name > 0)
                assert_true(validCats[entry.cat] == true, "Invalid category for skin " .. tostring(id))
                local ok, validId = Logic.validateSkinId(id)
                assert_true(ok)
                assert_eq(validId, id)
            end
        end

        assert_true(Logic.validateSkinId(0))
        assert_true(Logic.validateSkinId(5))
        assert_true(Logic.validateSkinId(270))
        assert_true(Logic.validateSkinId(312))
        assert_false(Logic.validateSkinId(74))
        assert_false(Logic.validateSkinId(208))
        assert_false(Logic.validateSkinId(-1))
        assert_false(Logic.validateSkinId(313))
    end)

    it("validates vehicle RGB colors, upgrades, paintjobs, license plates, and catalogs", function()
        assert_not_nil(Data.VEHICLE_COLORS)
        assert_eq(#Data.VEHICLE_COLORS, 12)
        assert_not_nil(Data.UNIVERSAL_WHEELS)
        assert_eq(#Data.UNIVERSAL_WHEELS, 17)
        assert_not_nil(Data.UNIVERSAL_WHEELS_BY_ID)
        assert_not_nil(Data.UNIVERSAL_WHEELS_BY_ID[1079])
        assert_not_nil(Data.NITRO_UPGRADES)
        assert_eq(#Data.NITRO_UPGRADES, 3)
        assert_not_nil(Data.UTILITY_UPGRADES)
        assert_eq(#Data.UTILITY_UPGRADES, 2)

        local okRgb, r, g, b = Logic.validateVehicleColorRGB(255, 0, 128)
        assert_true(okRgb)
        assert_eq(r, 255)
        assert_eq(g, 0)
        assert_eq(b, 128)

        local okClamp, cr, cg, cb = Logic.validateVehicleColorRGB(-10, 300, 12.9)
        assert_true(okClamp)
        assert_eq(cr, 0)
        assert_eq(cg, 255)
        assert_eq(cb, 12)

        assert_false(Logic.validateVehicleColorRGB("abc", 0, 0))
        assert_false(Logic.validateVehicleColorRGB(0 / 0, 10, 20))

        local okUpg, upgId = Logic.validateVehicleUpgrade(1079)
        assert_true(okUpg)
        assert_eq(upgId, 1079)
        assert_true(Logic.validateVehicleUpgrade(1000))
        assert_true(Logic.validateVehicleUpgrade(1193))
        assert_false(Logic.validateVehicleUpgrade(999))
        assert_false(Logic.validateVehicleUpgrade(1194))
        assert_false(Logic.validateVehicleUpgrade(1010.5))

        for pj = 0, 3 do
            local okPj, valPj = Logic.validatePaintjob(pj)
            assert_true(okPj)
            assert_eq(valPj, pj)
        end
        assert_false(Logic.validatePaintjob(-1))
        assert_false(Logic.validatePaintjob(4))

        local okPlate, plateTxt = Logic.validatePlateText("  grove 4l ")
        assert_true(okPlate)
        assert_eq(plateTxt, "GROVE 4L")

        local okPlate2, plateTxt2 = Logic.validatePlateText("cj-1992")
        assert_true(okPlate2)
        assert_eq(plateTxt2, "CJ-1992")

        assert_false(Logic.validatePlateText(""))
        assert_false(Logic.validatePlateText("   "))
        assert_false(Logic.validatePlateText("123456789"))
        assert_false(Logic.validatePlateText("CJ@1992"))
    end)

    it("validates 20 player stats with stat 24 clamped to [569, 1000], 4 presets, and max health formula", function()
        assert_not_nil(Data.PLAYER_STATS)
        assert_eq(#Data.PLAYER_STATS, 20)
        assert_not_nil(Data.PLAYER_STATS_BY_ID)
        assert_not_nil(Data.PLAYER_STATS_BY_ID[24])
        assert_eq(Data.PLAYER_STATS_BY_ID[24].min, 569)
        assert_eq(Data.PLAYER_STATS_BY_ID[24].max, 1000)
        assert_eq(Data.PLAYER_STATS_BY_ID[24].default, 569)

        assert_not_nil(Data.STAT_PRESETS)
        assert_eq(#Data.STAT_PRESETS, 4)
        assert_not_nil(Data.STAT_PRESETS_BY_ID)
        assert_not_nil(Data.STAT_PRESETS_BY_ID["cj_muscular"])
        assert_not_nil(Data.STAT_PRESETS_BY_ID["cj_fat"])
        assert_not_nil(Data.STAT_PRESETS_BY_ID["cj_skinny"])
        assert_not_nil(Data.STAT_PRESETS_BY_ID["all_hitman"])

        local okS1, id1, val1 = Logic.validatePedStat(23, 1000)
        assert_true(okS1)
        assert_eq(id1, 23)
        assert_eq(val1, 1000)

        local okS2, id2, val2 = Logic.validatePedStat(21, -50)
        assert_true(okS2)
        assert_eq(id2, 21)
        assert_eq(val2, 0)

        -- Lente 1 [I12]: stat 24 (MAX_HEALTH) must clamp to [569, 1000]
        local okS24Low, id24Low, val24Low = Logic.validatePedStat(24, 0)
        assert_true(okS24Low)
        assert_eq(id24Low, 24)
        assert_eq(val24Low, 569)

        local okS24High, id24High, val24High = Logic.validatePedStat(24, 1500)
        assert_true(okS24High)
        assert_eq(id24High, 24)
        assert_eq(val24High, 1000)

        assert_false(Logic.validatePedStat(999, 500))
        assert_false(Logic.validatePedStat(23, "not_a_num"))

        assert_eq(Logic.computeMaxHealthForStat(0), 100)
        assert_eq(Logic.computeMaxHealthForStat(569), 100)
        assert_eq(Logic.computeMaxHealthForStat(1000), 200)

        local okPre, pre = Logic.validateStatPreset("cj_muscular")
        assert_true(okPre)
        assert_eq(pre.id, "cj_muscular")
        assert_true(pre.heal)
        assert_false(Logic.validateStatPreset("unknown_preset"))
    end)

    it("provides pure drive-by, speedometer, and first-person vehicle pitch helpers", function()
        -- Drive-by weapon rules (driver vs passenger, excluding 27)
        assert_true(Data.isWeaponAllowedForDriveby(28, 0))
        assert_true(Data.isWeaponAllowedForDriveby(29, 0))
        assert_true(Data.isWeaponAllowedForDriveby(22, 0))
        assert_false(Data.isWeaponAllowedForDriveby(31, 0))
        assert_false(Data.isWeaponAllowedForDriveby(25, 0))
        assert_false(Data.isWeaponAllowedForDriveby(27, 0))

        assert_true(Data.isWeaponAllowedForDriveby(31, 1))
        assert_true(Data.isWeaponAllowedForDriveby(25, 1))
        assert_true(Data.isWeaponAllowedForDriveby(26, 1))
        assert_true(Data.isWeaponAllowedForDriveby(33, 1))
        assert_false(Data.isWeaponAllowedForDriveby(27, 1), "SPAZ-12 (27) must be excluded from drive-by")
        assert_false(Data.isWeaponAllowedForDriveby(34, 1))
        assert_false(Data.isWeaponAllowedForDriveby(38, 1))

        assert_eq(Data.DRIVEBY_SHOT_DELAY_MS[22], 300)
        assert_eq(Data.DRIVEBY_SHOT_DELAY_MS[23], 300)
        assert_eq(Data.DRIVEBY_SHOT_DELAY_MS[24], 800)
        assert_eq(Data.DRIVEBY_SHOT_DELAY_MS[26], 700)

        -- Drive-by blocked vehicles (typo 570472 fixed into 570 and 472)
        assert_true(Data.isVehicleBlockedForDriveby(432))
        assert_true(Data.isVehicleBlockedForDriveby(601))
        assert_true(Data.isVehicleBlockedForDriveby(570))
        assert_true(Data.isVehicleBlockedForDriveby(472))
        assert_true(Data.isVehicleBlockedForDriveby(481))
        assert_true(Data.isVehicleBlockedForDriveby(431))
        assert_true(Data.isVehicleBlockedForDriveby(520))
        assert_false(Data.isVehicleBlockedForDriveby(411))
        assert_false(Data.isVehicleBlockedForDriveby(522))

        -- First-person blocked turret/fixed-gun vehicles
        assert_not_nil(Data.FP_BLOCKED_VEHICLES)
        assert_true(Data.FP_BLOCKED_VEHICLES[432])
        assert_true(Data.FP_BLOCKED_VEHICLES[601])
        assert_true(Data.FP_BLOCKED_VEHICLES[407])
        assert_true(Data.FP_BLOCKED_VEHICLES[425])
        assert_true(Data.FP_BLOCKED_VEHICLES[520])
        assert_true(Data.FP_BLOCKED_VEHICLES[447])
        assert_true(Data.FP_BLOCKED_VEHICLES[476])

        -- Speedometer & vehicle health ratio
        assert_eq(Data.computeSpeedKmh(0, 0, 0), 0)
        assert_eq(Data.computeSpeedKmh(1, 0, 0), 180)
        assert_eq(Data.computeSpeedKmh(0.3, 0.4, 0), 90)
        assert_near(Data.computeVehicleHealthRatio(1000), 1.0, 1e-6)
        assert_near(Data.computeVehicleHealthRatio(625), 0.5, 1e-6)
        assert_near(Data.computeVehicleHealthRatio(250), 0.0, 1e-6)
        assert_near(Data.computeVehicleHealthRatio(100), 0.0, 1e-6)
        assert_near(Data.computeVehicleHealthRatio(1500), 1.0, 1e-6)

        -- Angle normalization and first-person vehicle pitch (vrx = 355 -> -5, no clamp lock!)
        assert_near(Data.normalizeAngle180(0), 0, 1e-6)
        assert_near(Data.normalizeAngle180(355), -5, 1e-6)
        assert_near(Data.normalizeAngle180(185), -175, 1e-6)
        assert_near(Data.computeFirstPersonVehiclePitch(0, 355), -5, 1e-6)
        assert_near(Data.computeFirstPersonVehiclePitch(10, 355), 5, 1e-6)
        assert_near(Data.computeFirstPersonVehiclePitch(40, 40), 65, 1e-6)
        assert_near(Data.computeFirstPersonVehiclePitch(-40, 340), -55, 1e-6)

        -- First-person dynamic FOV & motion blur helpers
        assert_near(Data.FP_BASE_FOV, 72.0, 1e-6)
        assert_near(Data.FP_VEH_BASE_FOV, 78.0, 1e-6)
        assert_near(Data.FP_AIM_FOV, 54.0, 1e-6)
        assert_near(Data.FP_MAX_SPEED_FOV, 100.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(0, false, false), 72.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(120, false, false), 72.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(0, false, true), 54.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(200, true, true), 54.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(40, true, false), 78.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(130, true, false), 89.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(220, true, false), 100.0, 1e-6)
        assert_near(Data.computeFirstPersonFov(300, true, false), 100.0, 1e-6)

        assert_nil(Data.computeFirstPersonBlur(0, false))
        assert_nil(Data.computeFirstPersonBlur(200, false))
        assert_eq(Data.computeFirstPersonBlur(0, true), 0)
        assert_eq(Data.computeFirstPersonBlur(70, true), 0)
        assert_eq(Data.computeFirstPersonBlur(145, true), 36)
        assert_eq(Data.computeFirstPersonBlur(220, true), 72)
        assert_eq(Data.computeFirstPersonBlur(320, true), 72)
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
        mock.triggerServerEvent(p1, "gtasa:fr:setConfig", resourceRoot, "armed_ped_chance", 0.35)
        assert_near(env.configs.armed_ped_chance, 0.35, 1e-4)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setConfig", resourceRoot, "ragdoll_knockback", false)
        assert_false(env.configs.ragdoll_knockback)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "gravity", 0.002)
        assert_near(getGravity(), 0.002, 1e-5)
        assert_near(getPedGravity(p1), 0.002, 1e-5)
        assert_near(getPedGravity(p2), 0.002, 1e-5)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "game_speed", 1.5)
        assert_near(getGameSpeed(), 1.5, 1e-5)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "godmode", true)
        assert_true(getElementData(p1, "gtasa:godmode"))
        assert_not_nil(p2)
    end)

    it("rotates on stunt teleports, cycles round-robin pads, and freezes until groundReady or timeout", function()
        loadFreeroamServer()
        local p1 = mock.createPlayer("Stunter1", "SER_S1", { pos = { 2495, -1686, 13.8 } })
        local p2 = mock.createPlayer("Stunter2", "SER_S2", { pos = { 2498, -1686, 13.8 } })
        local p3 = mock.createPlayer("Stunter3", "SER_S3", { pos = { 2501, -1686, 13.8 } })

        local veh = createVehicle(411, 2495, -1686, 13.8, 12, -8, 15)
        warpPedIntoVehicle(p1, veh, 0)
        setElementVelocity(veh, 1.2, -0.5, 0.3)
        setElementAngularVelocity(veh, 0.1, 0.2, 0.3)

        mock.clearClientEvents()
        mock.triggerServerEvent(p1, "gtasa:fr:teleportPreset", resourceRoot, "stunt_verdant_megaramp")

        -- Pad 1 selected with rotZ = 90, velocity cleared, and vehicle frozen awaiting ground
        local vx, vy, vz = getElementPosition(veh)
        assert_near(vx, 368.0, 1e-3)
        assert_near(vy, 2504.0, 1e-3)
        assert_near(vz, 79.2, 1e-3)
        local rx, ry, rz = getElementRotation(veh)
        assert_near(rx, 0, 1e-3)
        assert_near(ry, 0, 1e-3)
        assert_near(rz, 90, 1e-3)
        local lvx, lvy, lvz = getElementVelocity(veh)
        assert_near(lvx + lvy + lvz, 0, 1e-5)
        local avx, avy, avz = getElementAngularVelocity(veh)
        assert_near(avx + avy + avz, 0, 1e-5)
        assert_true(isElementFrozen(veh))

        local cEvents = mock.getClientEvents()
        local awaitEvt = nil
        for i = 1, #cEvents do
            if cEvents[i].name == "gtasa:fr:awaitGround" and cEvents[i].target == p1 then
                awaitEvt = cEvents[i]
                break
            end
        end
        assert_not_nil(awaitEvt)
        local token1 = awaitEvt.args[1]
        assert_near(awaitEvt.args[4], 77.27, 1e-2)

        -- Invalid token must be rejected and keep vehicle frozen
        mock.triggerServerEvent(p1, "gtasa:fr:groundReady", resourceRoot, token1 + 999)
        assert_true(isElementFrozen(veh))

        -- Matching token unfreezes immediately
        mock.triggerServerEvent(p1, "gtasa:fr:groundReady", resourceRoot, token1)
        assert_false(isElementFrozen(veh))

        -- 2nd and 3rd teleports to the same stunt use pad 2 and pad 3 (round-robin)
        mock.triggerServerEvent(p2, "gtasa:fr:teleportPreset", resourceRoot, "stunt_verdant_megaramp")
        local _, p2y, _ = getElementPosition(p2)
        assert_near(p2y, 2511.5, 1e-3)
        assert_true(isElementFrozen(p2))
        local _, _, p2rz = getElementRotation(p2)
        assert_near(p2rz, 90, 1e-3)

        mock.triggerServerEvent(p3, "gtasa:fr:teleportPreset", resourceRoot, "stunt_verdant_megaramp")
        local _, p3y, _ = getElementPosition(p3)
        assert_near(p3y, 2496.5, 1e-3)
        assert_true(isElementFrozen(p3))

        -- 5000ms safety timer unfreezes p2 and p3 even if client never sends groundReady
        mock.advanceTime(5000)
        assert_false(isElementFrozen(p2))
        assert_false(isElementFrozen(p3))

        -- 4th teleport wraps back to pad 1
        mock.advanceTime(300)
        mock.triggerServerEvent(p2, "gtasa:fr:teleportPreset", resourceRoot, "stunt_verdant_megaramp")
        local _, p2yWrap, _ = getElementPosition(p2)
        assert_near(p2yWrap, 2504.0, 1e-3)
    end)

    it("dismounts driver before teleporting to a friend inside an interior (targetInt > 0)", function()
        loadFreeroamServer()
        local driver = mock.createPlayer("Driver", "SER_D1", { pos = { 100, 100, 10 } })
        local insideFriend = mock.createPlayer("Shopper", "SER_D2", {
            pos = { 295.0, -38.0, 1001.5 },
            interior = 1,
            dimension = 0,
        })
        local veh = createVehicle(415, 100, 100, 10)
        warpPedIntoVehicle(driver, veh, 0)

        mock.triggerServerEvent(driver, "gtasa:fr:teleportPlayer", resourceRoot, "Shopper")

        assert_false(getPedOccupiedVehicle(driver), "Driver must be removed from vehicle when entering interior")
        assert_eq(getElementInterior(driver), 1)
        assert_eq(getElementInterior(veh), 0, "Vehicle must remain outside in interior 0")
        assert_not_nil(insideFriend)
    end)

    it("reapplies gravity on spawn/join, syncs onPlayerResourceStart, and blocks spoofed data events", function()
        local env = loadFreeroamServer()
        local p1 = mock.createPlayer("GravPlayer", "SER_GP1", { pos = { 0, 0, 10 } })

        mock.triggerServerEvent(p1, "gtasa:fr:setChaos", resourceRoot, "gravity", 0.002)
        assert_near(getPedGravity(p1), 0.002, 1e-5)

        -- Simulate player death & respawn resetting ped gravity until onPlayerSpawn fires
        _G.setPedGravity(p1, 0.008)
        triggerEvent("onPlayerSpawn", p1, 0, 0, 10, 0, 0, 0, 0)
        assert_near(getPedGravity(p1), 0.002, 1e-5)

        -- Simulate new player joining while lunar gravity is active (no premature syncGravity on join)
        local pJoin = mock.createPlayer("LateJoiner", "SER_GP2", { pos = { 0, 0, 10 } })
        mock.clearClientEvents()
        triggerEvent("onPlayerJoin", pJoin)
        assert_near(getPedGravity(pJoin), 0.002, 1e-5)
        local joinEvents = mock.getClientEvents()
        for i = 1, #joinEvents do
            assert_false(
                joinEvents[i].name == "gtasa:fr:syncGravity" and joinEvents[i].target == pJoin,
                "onPlayerJoin must not prematurely triggerClientEvent syncGravity before client resource starts"
            )
        end

        -- Sync happens once client resource starts for that player
        mock.clearClientEvents()
        triggerEvent("onPlayerResourceStart", pJoin, resource)
        local resStartEvents = mock.getClientEvents()
        local foundSync = false
        for i = 1, #resStartEvents do
            if resStartEvents[i].name == "gtasa:fr:syncGravity" and resStartEvents[i].target == pJoin then
                assert_near(resStartEvents[i].args[1], 0.002, 1e-5)
                foundSync = true
            end
        end
        assert_true(foundSync, "onPlayerResourceStart must send gtasa:fr:syncGravity to the joining player")

        -- Spoofed remote triggerServerEvent("onElementDataChange", ...) must NOT be accepted or run handler
        setElementData(p1, "gtasa:godmode", false)
        setElementData(p1, "gtasa:godmode", true)
        local spoofedOk = mock.triggerServerEvent(p1, "onElementDataChange", p1, "gtasa:godmode", false, true)
        assert_false(spoofedOk, "onElementDataChange must NOT be registered as a remote event")
        assert_true(getElementData(p1, "gtasa:godmode"), "Spoofed remote onElementDataChange must not trigger handler")

        -- Server-side change (client == nil) must NOT be reverted
        triggerEvent("onElementDataChange", p1, "gtasa:godmode", false, true)
        assert_true(getElementData(p1, "gtasa:godmode"))

        -- Simulate real engine onElementDataChange with _G.client = p1 (preserves _G.client across triggerEvent)
        local origTriggerEvent = _G.triggerEvent
        _G.triggerEvent = function(evtName, baseElem, ...)
            if evtName == "onElementDataChange" and _G.client ~= nil then
                local savedSource, savedEvent = _G.source, _G.eventName
                _G.source = baseElem
                _G.eventName = evtName
                for i = 1, #env.elementDataHandlers do
                    env.elementDataHandlers[i](...)
                end
                _G.source = savedSource
                _G.eventName = savedEvent
                return true
            end
            return origTriggerEvent(evtName, baseElem, ...)
        end

        _G.client = p1
        triggerEvent("onElementDataChange", p1, "gtasa:godmode", false, true)
        _G.client = nil
        assert_false(getElementData(p1, "gtasa:godmode"))

        setElementData(resourceRoot, "gtasa:gravity", 0.05)
        _G.client = p1
        triggerEvent("onElementDataChange", resourceRoot, "gtasa:gravity", 0.002, 0.05)
        _G.client = nil
        _G.triggerEvent = origTriggerEvent
        assert_near(getElementData(resourceRoot, "gtasa:gravity"), 0.002, 1e-5)
    end)

    it("rejects passengers, active police vehicles, and unpromoted traffic vehicles in handleVehicleAction", function()
        loadFreeroamServer()
        local driver = mock.createPlayer("Driver", "SER_DRV", { pos = { 10, 10, 10 } })
        local passenger = mock.createPlayer("Passenger", "SER_PAS", { pos = { 12, 10, 10 } })
        local veh = createVehicle(411, 10, 10, 10)
        setVehicleColor(veh, 10, 20, 30, 40, 50, 60)
        warpPedIntoVehicle(driver, veh, 0)
        warpPedIntoVehicle(passenger, veh, 1)

        -- Passenger (seat == 1) must be rejected
        mock.triggerServerEvent(passenger, "gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 1, 255, 0, 0)
        local r1 = getVehicleColor(veh, true)
        assert_eq(r1, 10, "Passenger must not be able to modify vehicle color")

        mock.advanceTime(300)
        mock.triggerServerEvent(passenger, "gtasa:fr:vehicleAction", resourceRoot, "toggle_lock")
        assert_false(isVehicleLocked(veh), "Passenger must not be able to lock vehicle")

        -- Active police vehicle must be rejected even for driver (seat == 0)
        local policeVeh = createVehicle(596, 20, 20, 10)
        setVehicleColor(policeVeh, 0, 0, 0, 255, 255, 255)
        mock.registerExport("gtasa_police", "isPoliceVehicle", function(v)
            return v == policeVeh
        end)
        warpPedIntoVehicle(driver, policeVeh, 0)
        mock.advanceTime(300)
        mock.triggerServerEvent(driver, "gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 1, 255, 0, 255)
        local pr1 = getVehicleColor(policeVeh, true)
        assert_eq(pr1, 0, "Active police vehicle must be rejected by getDriverVehicle")

        -- Active traffic vehicle must be rejected even for driver (seat == 0)
        local trafficVeh = createVehicle(405, 30, 30, 10)
        setVehicleColor(trafficVeh, 50, 60, 70, 80, 90, 100)
        mock.registerExport("gtasa_traffic", "isTrafficVehicle", function(v)
            return v == trafficVeh
        end)
        warpPedIntoVehicle(driver, trafficVeh, 0)
        mock.advanceTime(300)
        mock.triggerServerEvent(driver, "gtasa:fr:vehicleAction", resourceRoot, "plate", "HACKED")
        assert_eq(getVehiclePlateText(trafficVeh), "GTASA", "Active traffic vehicle must be rejected")
    end)

    it("applies workshop actions: RGB colors, headlights, compatible upgrades, paintjobs, plates, utilities", function()
        loadFreeroamServer()
        local p1 = mock.createPlayer("Mechanic", "SER_MEC", { pos = { 100, 200, 10 } })
        local veh = createVehicle(560, 100, 200, 10) -- Sultan
        setVehicleColor(veh, 10, 20, 30, 40, 50, 60)
        warpPedIntoVehicle(p1, veh, 0)

        -- Paint primary RGB (slot 1) preserving secondary
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 1, 200, 10, 20)
        local r1, g1, b1, r2, g2, b2 = getVehicleColor(veh, true)
        assert_eq(r1, 200)
        assert_eq(g1, 10)
        assert_eq(b1, 20)
        assert_eq(r2, 40)
        assert_eq(g2, 50)
        assert_eq(b2, 60)

        -- Paint secondary RGB (slot 2) preserving primary
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 2, 15, 225, 95)
        r1, g1, b1, r2, g2, b2 = getVehicleColor(veh, true)
        assert_eq(r1, 200)
        assert_eq(g1, 10)
        assert_eq(b1, 20)
        assert_eq(r2, 15)
        assert_eq(g2, 225)
        assert_eq(b2, 95)

        -- Headlight RGB
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "headlight_rgb", 80, 160, 255)
        local hr, hg, hb = getVehicleHeadLightColor(veh)
        assert_eq(hr, 80)
        assert_eq(hg, 160)
        assert_eq(hb, 255)

        -- Add compatible upgrade & universal wheel, reject incompatible upgrade
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", 1079)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", 1010)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", 1140) -- not in compatible
        local upgs = getVehicleUpgrades(veh)
        assert_eq(#upgs, 2)
        assert_eq(upgs[1], 1010)
        assert_eq(upgs[2], 1079)

        -- Remove single upgrade
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "remove_upgrade", 1010)
        upgs = getVehicleUpgrades(veh)
        assert_eq(#upgs, 1)
        assert_eq(upgs[1], 1079)

        -- Paintjob 0..2 sets primary color to white (255,255,255) preserving secondary
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "paintjob", 1)
        assert_eq(getVehiclePaintjob(veh), 1)
        r1, g1, b1, r2, g2, b2 = getVehicleColor(veh, true)
        assert_eq(r1, 255)
        assert_eq(g1, 255)
        assert_eq(b1, 255)
        assert_eq(r2, 15)
        assert_eq(g2, 225)
        assert_eq(b2, 95)

        -- Clear upgrades removes all upgrades and resets paintjob to 3
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "clear_upgrades")
        assert_eq(#getVehicleUpgrades(veh), 0)
        assert_eq(getVehiclePaintjob(veh), 3)

        -- Custom plate
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "plate", "grove 4l")
        assert_eq(getVehiclePlateText(veh), "GROVE 4L")

        -- Toggles: lights (2 -> 1 -> 2), engine (true -> false -> true), lock (false -> true -> false)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_lights")
        assert_eq(getVehicleOverrideLights(veh), 2)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_lights")
        assert_eq(getVehicleOverrideLights(veh), 1)

        assert_true(getVehicleEngineState(veh))
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_engine")
        assert_false(getVehicleEngineState(veh))
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_engine")
        assert_true(getVehicleEngineState(veh))

        assert_false(isVehicleLocked(veh))
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_lock")
        assert_true(isVehicleLocked(veh))
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:vehicleAction", resourceRoot, "toggle_lock")
        assert_false(isVehicleLocked(veh))
    end)

    it("handles setStat, applyStatPreset (cj_muscular -> 200 HP, all_hitman) and 200 HP heal", function()
        loadFreeroamServer()
        local p1 = mock.createPlayer("StatPlayer", "SER_STP", { pos = { 0, 0, 10 } })

        -- Individual stat update + stat 24 clamp [569, 1000]
        mock.triggerServerEvent(p1, "gtasa:fr:setStat", resourceRoot, 23, 750)
        assert_eq(getPedStat(p1, 23), 750)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setStat", resourceRoot, 24, 100)
        assert_eq(getPedStat(p1, 24), 569)
        assert_eq(getElementHealth(p1), 100)

        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setStat", resourceRoot, 24, 1000)
        assert_eq(getPedStat(p1, 24), 1000)
        assert_eq(getElementHealth(p1), 200)

        -- Heal action respects stat 24 == 1000 (restores up to 200 HP)
        _G.setElementHealth(p1, 45)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:playerAction", resourceRoot, "heal")
        assert_eq(getElementHealth(p1), 200)
        assert_eq(getPedArmor(p1), 100)

        -- Preset: cj_fat
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:applyStatPreset", resourceRoot, "cj_fat")
        assert_eq(getPedStat(p1, 21), 1000)
        assert_eq(getPedStat(p1, 23), 0)

        -- Preset: cj_muscular -> 200 HP
        _G.setPedStat(p1, 24, 569)
        _G.setElementHealth(p1, 80)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:applyStatPreset", resourceRoot, "cj_muscular")
        assert_eq(getPedStat(p1, 23), 1000)
        assert_eq(getPedStat(p1, 21), 0)
        assert_eq(getPedStat(p1, 22), 1000)
        assert_eq(getPedStat(p1, 24), 1000)
        assert_eq(getElementHealth(p1), 200)

        -- Preset: all_hitman -> weapon skills 69..79 == 1000 and driving/flying/bike/cycling == 1000
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:applyStatPreset", resourceRoot, "all_hitman")
        for skillId = 69, 79 do
            assert_eq(getPedStat(p1, skillId), 1000)
        end
        assert_eq(getPedStat(p1, 160), 1000)
        assert_eq(getPedStat(p1, 223), 1000)
        assert_eq(getPedStat(p1, 225), 1000)
        assert_eq(getPedStat(p1, 229), 1000)
        assert_eq(getPedStat(p1, 230), 1000)
        assert_eq(getElementHealth(p1), 200)
    end)

    it("handles Superman server sync, jetpack removal, vehicle/stealth protections, and cleanup", function()
        loadFreeroamServer()
        local p1 = mock.createPlayer("Clark", "SER_SUP1", { pos = { 100, 100, 20 } })
        local p2 = mock.createPlayer("Lois", "SER_SUP2", { pos = { 105, 100, 20 } })
        local veh = createVehicle(411, 102, 100, 20)

        -- Equip jetpack first; enabling Superman must strip jetpack and set gtasa:superman == true
        setPedWearingJetpack(p1, true)
        assert_true(isPedWearingJetpack(p1))
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_true(getElementData(p1, "gtasa:superman"))
        assert_false(isPedWearingJetpack(p1), "Activating Superman must remove active jetpack")

        -- onVehicleStartEnter must cancel entry while Superman is active
        triggerEvent("onVehicleStartEnter", veh, p1, 0)
        assert_true(wasEventCancelled(), "onVehicleStartEnter must cancel when player is in Superman mode")

        -- onPlayerVehicleEnter fallback must eject player and clear superman
        warpPedIntoVehicle(p1, veh, 0)
        triggerEvent("onPlayerVehicleEnter", p1, veh, 0)
        assert_false(getPedOccupiedVehicle(p1), "onPlayerVehicleEnter fallback must remove Superman from vehicle")
        assert_false(getElementData(p1, "gtasa:superman"))

        -- Re-enable Superman and verify onPlayerStealthKill cancels for both attacker and target
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_true(getElementData(p1, "gtasa:superman"))
        triggerEvent("onPlayerStealthKill", p1, p2)
        assert_true(wasEventCancelled(), "Stealth kill by Superman must be cancelled")
        triggerEvent("onPlayerStealthKill", p2, p1)
        assert_true(wasEventCancelled(), "Stealth kill targeting Superman must be cancelled")

        -- handleSpawnVehicle must disable Superman before warping into vehicle
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:spawnVehicle", resourceRoot, 522)
        assert_false(getElementData(p1, "gtasa:superman"))
        assert_not_nil(getPedOccupiedVehicle(p1))

        -- Reject enabling Superman while in vehicle
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_false(getElementData(p1, "gtasa:superman"), "Cannot activate Superman inside vehicle")

        -- Reject enabling Superman while in interior ~= 0
        _G.removePedFromVehicle(p1)
        setElementInterior(p1, 1)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_false(getElementData(p1, "gtasa:superman"), "Cannot activate Superman in interior ~= 0")

        -- onPlayerWasted clears Superman
        setElementInterior(p1, 0)
        mock.advanceTime(300)
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_true(getElementData(p1, "gtasa:superman"))
        killPed(p1)
        assert_false(getElementData(p1, "gtasa:superman"), "onPlayerWasted must clear Superman state")
    end)

    it("allows turning Superman OFF immediately without 250ms rate-limit while still limiting ON", function()
        loadFreeroamServer()
        local p1 = mock.createPlayer("FastClark", "SER_SUP_FAST", { pos = { 100, 100, 20 } })

        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_true(getElementData(p1, "gtasa:superman"))

        -- Immediate OFF (+50ms < 250ms) MUST NOT be dropped by rate-limit
        mock.advanceTime(50)
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, false)
        assert_false(
            getElementData(p1, "gtasa:superman"),
            "Turning Superman OFF within 50ms must never be blocked by 250ms cooldown"
        )

        -- Turning ON again immediately (+50ms < 250ms from first ON) MUST still be rate-limited
        mock.advanceTime(50)
        mock.triggerServerEvent(p1, "gtasa:fr:setSuperman", resourceRoot, true)
        assert_false(
            getElementData(p1, "gtasa:superman"),
            "Turning Superman ON within 250ms must still respect rate-limit"
        )
    end)

    it("protects vehicles occupied by a coop friend during FIFO eviction, destroy_mine, and onPlayerQuit", function()
        loadFreeroamServer()
        local pA = mock.createPlayer("OwnerA", "SER_OA", { pos = { 100, 100, 15 } })
        local pB = mock.createPlayer("FriendB", "SER_FB", { pos = { 105, 100, 15 } })

        -- 1) FIFO eviction (4th spawn): FriendB sits inside v1 -> v1 must survive as orphan
        mock.triggerServerEvent(pA, "gtasa:fr:spawnVehicle", resourceRoot, 411)
        local v1 = getPedOccupiedVehicle(pA)
        mock.advanceTime(300)
        mock.triggerServerEvent(pA, "gtasa:fr:spawnVehicle", resourceRoot, 522)
        local v2 = getPedOccupiedVehicle(pA)
        warpPedIntoVehicle(pB, v1, 0)
        mock.advanceTime(300)
        mock.triggerServerEvent(pA, "gtasa:fr:spawnVehicle", resourceRoot, 487)
        local v3 = getPedOccupiedVehicle(pA)
        mock.advanceTime(300)
        mock.triggerServerEvent(pA, "gtasa:fr:spawnVehicle", resourceRoot, 415)
        local v4 = getPedOccupiedVehicle(pA)

        assert_true(isElement(v1), "FIFO eviction must NOT destroy vehicle occupied by coop friend B")
        assert_eq(getPedOccupiedVehicle(pB), v1)
        assert_true(isElement(v2))
        assert_true(isElement(v3))
        assert_true(isElement(v4))

        -- 2) destroy_mine: FriendB moves into v2; OwnerA sits alone in v4 -> v2 survives,
        -- v3 & v4 destroyed, and OwnerA is removed via removePedFromVehicle before destroyElement(v4)
        warpPedIntoVehicle(pB, v2, 1)
        local callOrder = {}
        local origRemove = _G.removePedFromVehicle
        local origDestroy = _G.destroyElement
        _G.removePedFromVehicle = function(ped)
            if ped == pA then
                table.insert(callOrder, "remove")
            end
            return origRemove(ped)
        end
        _G.destroyElement = function(el)
            if el == v4 then
                table.insert(callOrder, "destroy_v4")
            end
            return origDestroy(el)
        end

        mock.advanceTime(300)
        mock.triggerServerEvent(pA, "gtasa:fr:vehicleAction", resourceRoot, "destroy_mine")
        _G.removePedFromVehicle = origRemove
        _G.destroyElement = origDestroy

        assert_true(isElement(v2), "destroy_mine must NOT destroy vehicle with coop friend B inside")
        assert_eq(getPedOccupiedVehicle(pB), v2)
        assert_false(isElement(v3), "Empty vehicle v3 must be destroyed by destroy_mine")
        assert_false(isElement(v4), "Vehicle v4 with only owner A inside must be destroyed by destroy_mine")
        assert_eq(callOrder[1], "remove", "Owner must be removed via removePedFromVehicle before destroyElement")
        assert_eq(callOrder[2], "destroy_v4")

        -- 3) onPlayerQuit: OwnerA spawns v5, FriendB sits as passenger -> v5 must survive OwnerA quitting
        mock.advanceTime(300)
        mock.triggerServerEvent(pA, "gtasa:fr:spawnVehicle", resourceRoot, 560)
        local v5 = getPedOccupiedVehicle(pA)
        warpPedIntoVehicle(pB, v5, 1)
        triggerEvent("onPlayerQuit", pA, "Quit")
        destroyElement(pA)
        assert_true(isElement(v5), "onPlayerQuit must NOT destroy vehicle with coop friend B inside")
        assert_eq(getPedOccupiedVehicle(pB), v5)

        -- 4) Orphaned vehicle cleanup: once empty and no players within 190m, periodic sweep cleans it
        removePedFromVehicle(pB)
        setElementPosition(pB, 2000, 2000, 15)
        mock.advanceTime(20000)
        assert_false(isElement(v1), "Empty orphaned vehicle far from all players must be cleaned up")
        assert_false(isElement(v2), "Empty orphaned vehicle far from all players must be cleaned up")
        assert_false(isElement(v5), "Empty orphaned vehicle far from all players must be cleaned up")
    end)

    it("teleports on-foot without freezing, adds +1.0m Z clearance, and lands safely on groundReady(groundZ)",
        function()
            loadFreeroamServer()
            local p1 = mock.createPlayer("Walker", "SER_TP1", { pos = { 2495, -1686, 13.8 } })
            setPedAnimation(p1, "ped", "run_player")

            -- Common long-distance teleport on foot (> 250m, awaitGround == false)
            mock.clearClientEvents()
            mock.triggerServerEvent(p1, "gtasa:fr:teleportPreset", resourceRoot, "sf_airport")
            local px, py, pz = getElementPosition(p1)
            assert_near(px, -1545.0, 1e-3)
            assert_near(py, -441.5, 1e-3)
            assert_near(pz, 7.2, 1e-3, "On-foot exterior teleport must add +1.0m Z clearance (6.2 + 1.0)")
            assert_false(isElementFrozen(p1), "Common on-foot teleport must NOT freeze the player")
            assert_nil(p1.animation, "On-foot teleport must clear residual ped animation")
            local evts = mock.getClientEvents()
            for i = 1, #evts do
                assert_false(
                    evts[i].name == "gtasa:fr:awaitGround",
                    "Common on-foot teleport must NOT trigger awaitGround"
                )
            end

            -- Stunt teleport on foot (awaitGround == true): freezes and lands at resolved groundZ + 1.05
            mock.advanceTime(300)
            mock.clearClientEvents()
            setPedAnimation(p1, "ped", "run_player")
            mock.triggerServerEvent(p1, "gtasa:fr:teleportPreset", resourceRoot, "stunt_verdant_megaramp")
            assert_true(isElementFrozen(p1), "Stunt teleport on foot must freeze awaiting custom deck collision")
            local awaitEvt = nil
            evts = mock.getClientEvents()
            for i = 1, #evts do
                if evts[i].name == "gtasa:fr:awaitGround" and evts[i].target == p1 then
                    awaitEvt = evts[i]
                    break
                end
            end
            assert_not_nil(awaitEvt)
            local tok = awaitEvt.args[1]

            mock.triggerServerEvent(p1, "gtasa:fr:groundReady", resourceRoot, tok, 77.27)
            assert_false(isElementFrozen(p1))
            local lx, ly, lz = getElementPosition(p1)
            assert_near(lx, 368.0, 1e-3)
            assert_near(ly, 2504.0, 1e-3)
            assert_near(lz, 78.32, 1e-3, "On-foot groundReady must land at groundZ + 1.05")
            local _, _, vz = getElementVelocity(p1)
            assert_near(vz, 0.02, 1e-4)
            assert_nil(p1.animation)

            -- Long-distance vehicle teleport (> 250m, awaitGround == false) STILL freezes and lands at groundZ + 1.1
            local veh = createVehicle(411, 368.0, 2504.0, 78.5)
            warpPedIntoVehicle(p1, veh, 0)
            mock.advanceTime(300)
            mock.clearClientEvents()
            mock.triggerServerEvent(p1, "gtasa:fr:teleportPreset", resourceRoot, "ls_airport")
            assert_true(isElementFrozen(veh), "Long-distance vehicle teleport must freeze awaiting ground")
            local vehAwait = nil
            evts = mock.getClientEvents()
            for i = 1, #evts do
                if evts[i].name == "gtasa:fr:awaitGround" and evts[i].target == p1 then
                    vehAwait = evts[i]
                    break
                end
            end
            assert_not_nil(vehAwait)
            mock.triggerServerEvent(p1, "gtasa:fr:groundReady", resourceRoot, vehAwait.args[1], 13.55)
            assert_false(isElementFrozen(veh))
            local _, _, vlz = getElementPosition(veh)
            assert_near(vlz, 14.65, 1e-3, "Vehicle groundReady must land at groundZ + 1.1")
        end
    )
end)

describe("gtasa_freeroam :: client UI & map GPS (MTA mock)", function()
    local savedGlobals
    local savedKeys = {
        "localPlayer", "showCursor", "guiSetInputMode", "guiGetScreenSize",
        "guiCreateWindow", "guiWindowSetSizable", "guiSetVisible", "guiGetVisible",
        "guiCreateTabPanel", "guiCreateTab", "guiCreateEdit", "guiGetText", "guiSetText",
        "guiCreateGridList", "guiGridListAddColumn", "guiGridListClear", "guiGridListAddRow",
        "guiGridListSetItemText", "guiGridListSetItemData", "guiGridListGetSelectedItem",
        "guiGridListGetItemData", "guiGridListGetItemText", "guiCreateButton", "guiCreateLabel",
        "guiCreateCheckBox", "guiCheckBoxSetSelected", "guiCheckBoxGetSelected",
        "guiCreateComboBox", "guiComboBoxAddItem", "guiComboBoxSetSelected",
        "guiComboBoxGetSelected", "guiComboBoxGetItemText", "guiSetFont",
        "dxDrawRectangle", "dxDrawImage", "dxDrawText", "dxDrawLine", "tocolor",
        "bindKey", "toggleControl", "setPlayerHudComponentVisible",
        "getKeyState", "getAnalogControlState", "getCursorPosition", "isCursorShowing",
        "fileExists", "isPedInVehicle", "getCameraMatrix", "setCameraMatrix", "setCameraTarget",
        "getCameraViewMode", "setCameraViewMode", "isPlayerHudComponentVisible",
        "setGravity", "setBlurLevel", "getVehicleName",
        "getPedSimplestTask", "getPedAnimation", "getElementDistanceFromCentreOfMassToBaseOfModel",
        "isElementStreamedIn", "getSlotFromWeapon",
        "GtasaFreeroamData", "GtasaFreeroamClient",
    }

    local function installClientMocks()
        savedGlobals = {}
        for i = 1, #savedKeys do
            local k = savedKeys[i]
            savedGlobals[k] = _G[k]
        end

        local cursorCalls = {}
        local boundKeys = {}
        local boundKeyLists = {}
        local hudCalls = {}
        local controlToggles = {}
        local keyStates = {}
        local analogStates = {}
        local cameraMatrices = {}
        local cameraViewMode = { vehicle = 2, ped = 3 }
        local cameraViewCalls = {}
        local hudVisible = { crosshair = true }
        local dxRectCalls = {}
        local dxLineCalls = {}
        local blurCalls = {}
        local gravityCalls = 0
        local cursorState = { visible = false, toggleControls = false }

        _G.localPlayer = mock.createPlayer("ClientTester", "SER_CT1", { pos = { 2495, -1686, 13.8 } })
        local origSetGravity = _G.setGravity
        _G.setGravity = function(g)
            gravityCalls = gravityCalls + 1
            return origSetGravity(g)
        end
        local origSetBlurLevel = _G.setBlurLevel
        _G.setBlurLevel = function(lvl)
            table.insert(blurCalls, lvl)
            return origSetBlurLevel(lvl)
        end
        _G.showCursor = function(visible, toggleControls)
            cursorState.visible = (visible == true)
            cursorState.toggleControls = (toggleControls == true)
            table.insert(cursorCalls, {
                visible = visible,
                toggleControls = toggleControls,
            })
            return true
        end
        _G.isCursorShowing = function()
            return cursorState.visible
        end
        _G.getCursorPosition = function()
            return 0.5, 0.5
        end
        _G.guiSetInputMode = function() end
        _G.guiGetScreenSize = function()
            return 1280, 720
        end

        local function newGuiElem(kind, text)
            local el = createElement(kind)
            el._visible = true
            el._text = text or ""
            el._selected = false
            el._items = {}
            el._selIdx = 0
            el._rows = {}
            el._selRow = -1
            return el
        end

        _G.guiCreateWindow = function(_, _, _, _, title)
            return newGuiElem("gui-window", title)
        end
        _G.guiWindowSetSizable = function() end
        _G.guiSetVisible = function(el, vis)
            if el then
                el._visible = (vis == true)
            end
            return true
        end
        _G.guiGetVisible = function(el)
            return el and el._visible == true or false
        end
        _G.guiCreateTabPanel = function()
            return newGuiElem("gui-tabpanel")
        end
        _G.guiCreateTab = function(title)
            return newGuiElem("gui-tab", title)
        end
        _G.guiCreateEdit = function(_, _, _, _, text)
            return newGuiElem("gui-edit", text)
        end
        _G.guiGetText = function(el)
            return el and el._text or ""
        end
        _G.guiSetText = function(el, txt)
            if el then
                el._text = tostring(txt or "")
            end
            return true
        end
        _G.guiCreateGridList = function()
            return newGuiElem("gui-gridlist")
        end
        _G.guiGridListAddColumn = function()
            return 1
        end
        _G.guiGridListClear = function(el)
            if el then
                el._rows = {}
            end
        end
        _G.guiGridListAddRow = function(el)
            table.insert(el._rows, { cols = {}, data = {} })
            return #el._rows - 1
        end
        _G.guiGridListSetItemText = function(el, row, col, txt)
            if el._rows[row + 1] then
                el._rows[row + 1].cols[col] = txt
            end
        end
        _G.guiGridListSetItemData = function(el, row, col, data)
            if el._rows[row + 1] then
                el._rows[row + 1].data[col] = data
            end
        end
        _G.guiGridListGetSelectedItem = function(el)
            return el and el._selRow or -1
        end
        _G.guiGridListGetItemData = function(el, row, col)
            return el._rows[row + 1] and el._rows[row + 1].data[col]
        end
        _G.guiGridListGetItemText = function(el, row, col)
            return el._rows[row + 1] and el._rows[row + 1].cols[col] or ""
        end
        _G.guiCreateButton = function(_, _, _, _, text)
            return newGuiElem("gui-button", text)
        end
        _G.guiCreateLabel = function(_, _, _, _, text)
            return newGuiElem("gui-label", text)
        end
        _G.guiCreateCheckBox = function(_, _, _, _, text, sel)
            local el = newGuiElem("gui-checkbox", text)
            el._selected = (sel == true)
            return el
        end
        _G.guiCheckBoxSetSelected = function(el, sel)
            if el then
                el._selected = (sel == true)
            end
        end
        _G.guiCheckBoxGetSelected = function(el)
            return el and el._selected == true or false
        end
        _G.guiCreateComboBox = function(_, _, _, _, text)
            return newGuiElem("gui-combobox", text)
        end
        _G.guiComboBoxAddItem = function(el, item)
            table.insert(el._items, item)
            return #el._items - 1
        end
        _G.guiComboBoxSetSelected = function(el, idx)
            if el then
                el._selIdx = idx
            end
        end
        _G.guiComboBoxGetSelected = function(el)
            return el and el._selIdx or 0
        end
        _G.guiComboBoxGetItemText = function(el, idx)
            return el._items[idx + 1] or ""
        end
        _G.guiSetFont = function() end
        _G.dxDrawRectangle = function(x, y, w, h, col)
            table.insert(dxRectCalls, { x = x, y = y, w = w, h = h, col = col })
        end
        _G.dxDrawImage = function() end
        _G.dxDrawText = function() end
        _G.dxDrawLine = function(x1, y1, x2, y2, color, width)
            table.insert(dxLineCalls, {
                x1 = x1, y1 = y1, x2 = x2, y2 = y2,
                color = color, width = width,
            })
        end
        _G.tocolor = function(r, g, b, a)
            return (a or 255) * 16777216 + (r or 0) * 65536 + (g or 0) * 256 + (b or 0)
        end
        _G.bindKey = function(key, keyState, fn)
            local k = key .. ":" .. keyState
            boundKeyLists[k] = boundKeyLists[k] or {}
            table.insert(boundKeyLists[k], fn)
            boundKeys[k] = function(...)
                for i = 1, #boundKeyLists[k] do
                    boundKeyLists[k][i](...)
                end
            end
            return true
        end
        _G.toggleControl = function(ctrl, enabled)
            controlToggles[ctrl] = enabled
            return true
        end
        _G.setPlayerHudComponentVisible = function(comp, vis)
            hudCalls[comp] = vis
            hudVisible[comp] = (vis == true)
            return true
        end
        _G.isPlayerHudComponentVisible = function(comp)
            return hudVisible[comp] ~= false
        end
        _G.getKeyState = function(k)
            return keyStates[k] == true
        end
        _G.getAnalogControlState = function(ctrl)
            return analogStates[ctrl] or 0
        end
        _G.fileExists = function()
            return false
        end
        _G.isPedInVehicle = function(ped)
            return isElement(getPedOccupiedVehicle(ped))
        end
        _G.getCameraMatrix = function()
            return 0, 0, 20, 0, 10, 20, 0, 70
        end
        _G.setCameraMatrix = function(x, y, z, lx, ly, lz, roll, fov)
            table.insert(cameraMatrices, {
                x = x,
                y = y,
                z = z,
                lx = lx,
                ly = ly,
                lz = lz,
                roll = roll,
                fov = fov,
            })
            return true
        end
        _G.setCameraTarget = function(target)
            _G.localPlayer.cameraTarget = target
            return true
        end
        _G.getCameraViewMode = function()
            return cameraViewMode.vehicle, cameraViewMode.ped
        end
        _G.setCameraViewMode = function(vehicleMode, pedMode)
            cameraViewMode.vehicle = vehicleMode
            if pedMode ~= nil then
                cameraViewMode.ped = pedMode
            end
            table.insert(cameraViewCalls, { vehicle = vehicleMode, ped = pedMode })
            return true
        end
        _G.getVehicleName = function(veh)
            return "Veh_" .. tostring(getElementModel(veh))
        end
        _G.getPedSimplestTask = function(ped)
            return ped._simplestTask or "TASK_SIMPLE_PLAYER_ON_FOOT"
        end
        _G.getPedAnimation = function(ped)
            if ped and ped.animation then
                return ped.animation.block, ped.animation.anim
            end
            return false, false
        end
        _G.getElementDistanceFromCentreOfMassToBaseOfModel = function()
            return 1.0
        end
        _G.isElementStreamedIn = function()
            return true
        end
        _G.getSlotFromWeapon = function(wid)
            local map = {
                [22] = 2, [23] = 2, [24] = 2,
                [25] = 3, [26] = 3, [27] = 3,
                [28] = 4, [29] = 4, [32] = 4,
                [30] = 5, [31] = 5, [33] = 6, [34] = 6,
            }
            return map[wid] or 0
        end

        _G.GtasaFreeroamData = nil
        _G.GtasaFreeroamClient = nil
        dofile(FR_DIR .. "shared/g_freeroam_data.lua")
        dofile(FR_DIR .. "client/c_freeroam_ui.lua")
        dofile(FR_DIR .. "client/c_map_gps.lua")
        dofile(FR_DIR .. "client/c_qol_hud.lua")
        dofile(FR_DIR .. "client/c_superman.lua")
        dofile(FR_DIR .. "client/c_firstperson.lua")
        dofile(FR_DIR .. "client/c_driveby.lua")

        return {
            cursorCalls = cursorCalls,
            boundKeys = boundKeys,
            hudCalls = hudCalls,
            controlToggles = controlToggles,
            keyStates = keyStates,
            analogStates = analogStates,
            cameraMatrices = cameraMatrices,
            cameraViewMode = cameraViewMode,
            cameraViewCalls = cameraViewCalls,
            hudVisible = hudVisible,
            dxRectCalls = dxRectCalls,
            dxLineCalls = dxLineCalls,
            blurCalls = blurCalls,
            getGravityCalls = function()
                return gravityCalls
            end,
        }
    end

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    afterEach(function()
        if savedGlobals then
            for i = 1, #savedKeys do
                local k = savedKeys[i]
                _G[k] = savedGlobals[k]
            end
            savedGlobals = nil
        end
    end)

    it("initializes worldGravity from resourceRoot elementData for late-joiners onClientResourceStart", function()
        installClientMocks()
        setElementData(resourceRoot, "gtasa:gravity", 0.002)
        triggerEvent("onClientResourceStart", resourceRoot)
        assert_near(GtasaFreeroamClient.worldGravity, 0.002, 1e-6)
    end)

    it("calls showCursor(true, false) for map-only and showCursor(true, true) for F1 menu", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        GtasaFreeroamClient.toggleMap(true)
        assert_true(GtasaFreeroamClient.isMapOpen())
        assert_false(GtasaFreeroamClient.isMenuOpen())
        local lastCall = env.cursorCalls[#env.cursorCalls]
        assert_not_nil(lastCall)
        assert_true(lastCall.visible)
        assert_false(lastCall.toggleControls, "Map-only mode must pass toggleControls = false so driving keeps working")

        GtasaFreeroamClient.toggleMap(false)
        lastCall = env.cursorCalls[#env.cursorCalls]
        assert_false(lastCall.visible)
        assert_false(lastCall.toggleControls)

        -- Open F1 menu
        env.boundKeys["F1:down"]()
        assert_true(GtasaFreeroamClient.isMenuOpen())
        lastCall = env.cursorCalls[#env.cursorCalls]
        assert_true(lastCall.visible)
        assert_true(lastCall.toggleControls, "F1 menu must keep toggleControls = true")

        -- Close F1 menu
        env.boundKeys["F1:down"]()
        assert_false(GtasaFreeroamClient.isMenuOpen())
        lastCall = env.cursorCalls[#env.cursorCalls]
        assert_false(lastCall.visible)
        assert_false(lastCall.toggleControls)
    end)

    it("queries getWorldMapPOIs only on toggleMap open and never inside onClientRender or hover", function()
        installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        local exportCalls = 0
        mock.registerExport("gtasa_world", "getWorldMapPOIs", function()
            exportCalls = exportCalls + 1
            error("gtasa_world unavailable")
        end)

        GtasaFreeroamClient.toggleMap(true)
        assert_eq(exportCalls, 1, "toggleMap(true) should attempt export once on open")

        for _ = 1, 5 do
            triggerEvent("onClientRender", root)
        end
        triggerEvent("onClientClick", root, "left", "down", 400, 300)
        assert_eq(exportCalls, 1, "onClientRender and click/hover must never call exports.gtasa_world:getWorldMapPOIs")
    end)

    it("exposes dedicated Oficina and Stats tabs in gamepad menu and builds F1 workshop & stats sub-tabs", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        local tabNames = GtasaFreeroamClient.getPadTabNames()
        assert_not_nil(tabNames)
        assert_eq(#tabNames, 7)
        assert_eq(tabNames[2], "Oficina")
        assert_eq(tabNames[4], "Stats")

        -- Open F1 window and verify no errors when building 4 vehicle sub-tabs, 311 skins, and stats grid
        env.boundKeys["F1:down"]()
        assert_true(GtasaFreeroamClient.isMenuOpen())

        -- Open F2 pad menu and cycle through all 7 tabs cleanly
        env.boundKeys["F2:down"]()
        assert_true(GtasaFreeroamClient.isPadMenuOpen())
        for _ = 1, 7 do
            env.boundKeys["arrow_r:down"]()
        end
        env.boundKeys["F2:down"]()
        assert_false(GtasaFreeroamClient.isPadMenuOpen())
    end)

    it("manages speedometer on demand and toggles vehicle_name HUD component", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        local veh = createVehicle(411, 0, 0, 10)
        warpPedIntoVehicle(_G.localPlayer, veh, 0)
        setElementVelocity(veh, 0.5, 0, 0)

        triggerEvent("onClientPlayerVehicleEnter", _G.localPlayer, veh, 0)
        assert_true(GtasaFreeroamClient.isSpeedometerActive())
        assert_false(env.hudCalls["vehicle_name"])

        triggerEvent("onClientRender", root)

        triggerEvent("onClientPlayerVehicleExit", _G.localPlayer, veh, 0)
        assert_false(GtasaFreeroamClient.isSpeedometerActive())
        assert_true(env.hudCalls["vehicle_name"])
    end)

    it("runs Superman without setGravity, cancels only fall damage, and defaults double-jump OFF", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        assert_false(GtasaFreeroamClient.isSupermanDoubleJumpEnabled())
        assert_false(GtasaFreeroamClient.isSupermanActive())

        -- Toggle Superman ON, advance past takeoff delay, render several frames hovering
        GtasaFreeroamClient.toggleSuperman(true)
        mock.advanceTime(800)
        assert_true(GtasaFreeroamClient.isSupermanActive())
        assert_eq(GtasaFreeroamClient.getCameraOwner(), "superman")

        setElementVelocity(_G.localPlayer, 0.5, 0.0, -0.3)
        triggerEvent("onClientRender", root)
        local _, _, vz = getElementVelocity(_G.localPlayer)
        assert_near(vz, 0.0, 1e-6, "Hover must zero vz per-frame without calling setGravity(0)")
        assert_eq(env.getGravityCalls(), 0, "Superman must NEVER call setGravity!")

        -- Fall damage (weapon 54) is cancelled; gunfire (weapon 31) is NOT cancelled
        triggerEvent("onClientPlayerDamage", _G.localPlayer, nil, 54, 3, 25)
        assert_true(wasEventCancelled(), "Fall damage (weapon 54) must be cancelled while flying")
        triggerEvent("onClientPlayerDamage", _G.localPlayer, nil, 31, 3, 25)
        assert_false(wasEventCancelled(), "Police/player gunfire must NOT be cancelled by Superman")

        GtasaFreeroamClient.toggleSuperman(false)
        assert_false(GtasaFreeroamClient.isSupermanActive())
        assert_eq(env.getGravityCalls(), 0)
    end)

    it("runs first-person camera F3 with arbiter suspension and normalized vehicle pitch", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        env.boundKeys["F3:down"]()
        assert_true(GtasaFreeroamClient.isFirstPersonEnabled())
        assert_eq(GtasaFreeroamClient.getCameraOwner(), "firstperson")

        -- On foot with right stick analog input via special_control_right
        env.analogStates["special_control_right"] = 0.5
        triggerEvent("onClientPreRender", root, 100)
        assert_true(#env.cameraMatrices >= 1)
        env.analogStates["special_control_right"] = 0

        -- Suspend when Map opens (Camera Arbiter: map > firstperson)
        local countBefore = #env.cameraMatrices
        GtasaFreeroamClient.toggleMap(true)
        assert_eq(GtasaFreeroamClient.getCameraOwner(), "map")
        triggerEvent("onClientPreRender", root, 16)
        assert_eq(#env.cameraMatrices, countBefore, "First-person must suspend while map is open")
        assert_eq(_G.localPlayer.cameraTarget, _G.localPlayer)
        GtasaFreeroamClient.toggleMap(false)

        -- Suspend in blocked turret vehicle (Rhino 432)
        local rhino = createVehicle(432, 0, 0, 10)
        warpPedIntoVehicle(_G.localPlayer, rhino, 0)
        countBefore = #env.cameraMatrices
        triggerEvent("onClientPreRender", root, 16)
        assert_eq(#env.cameraMatrices, countBefore, "First-person must suspend inside Rhino (432)")

        -- Clean shutdown restores camera target
        triggerEvent("onClientResourceStop", resourceRoot)
        assert_false(GtasaFreeroamClient.isFirstPersonEnabled())
        assert_eq(_G.localPlayer.cameraTarget, _G.localPlayer)
    end)

    it("handles player drive-by with radio locks, LB-up combo safety, and instant-eject cleanup", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        local car = createVehicle(411, 0, 0, 10)
        warpPedIntoVehicle(_G.localPlayer, car, 0)
        _G.giveWeapon(_G.localPlayer, 28, 200, false) -- Micro Uzi (slot 4)
        _G.giveWeapon(_G.localPlayer, 27, 50, false) -- SPAZ-12 (must be excluded)
        triggerEvent("onClientPlayerVehicleEnter", _G.localPlayer, car, 0)

        -- Toggle ON via 'x'
        env.boundKeys["x:down"]()
        assert_true(isPedDoingGangDriveby(_G.localPlayer))
        assert_eq(getPedWeaponSlot(_G.localPlayer), 4)
        assert_eq(GtasaFreeroamClient.getCameraOwner(), "driveby")
        assert_false(env.controlToggles["radio_next"], "radio_next must be locked during drive-by")
        assert_false(env.controlToggles["radio_previous"], "radio_previous must be locked during drive-by")
        assert_false(env.controlToggles["vehicle_look_left"])
        assert_false(env.controlToggles["vehicle_look_right"])
        assert_false(env.controlToggles["vehicle_secondary_fire"])

        -- onClientVehicleStartExit must immediately disable drive-by and unlock radio
        triggerEvent("onClientVehicleStartExit", car, _G.localPlayer, 0)
        assert_false(isPedDoingGangDriveby(_G.localPlayer))
        assert_eq(getPedWeaponSlot(_G.localPlayer), 0)
        assert_true(env.controlToggles["radio_next"])
        assert_true(env.controlToggles["radio_previous"])

        -- Re-enter vehicle and test LB+RB combo safety (joy5 up must NOT trigger drive-by after combo)
        triggerEvent("onClientPlayerVehicleEnter", _G.localPlayer, car, 0)
        env.keyStates["joy5"] = true
        env.boundKeys["joy5:down"]()
        env.keyStates["joy6"] = true
        env.boundKeys["joy6:down"]()
        assert_true(GtasaFreeroamClient.lbComboUsed)
        assert_true(GtasaFreeroamClient.isPadMenuOpen())
        -- Close pad menu, release joy5 while joy6 still held -> must NOT trigger drive-by
        env.boundKeys["F2:down"]()
        assert_false(GtasaFreeroamClient.isPadMenuOpen())
        env.keyStates["joy5"] = false
        env.boundKeys["joy5:up"]()
        assert_false(isPedDoingGangDriveby(_G.localPlayer))
        env.keyStates["joy6"] = false

        -- Reverse order RB+LB also marks lbComboUsed and does NOT trigger drive-by on joy5 up
        mock.advanceTime(500)
        env.keyStates["joy6"] = true
        env.boundKeys["joy6:down"]()
        env.keyStates["joy5"] = true
        env.boundKeys["joy5:down"]()
        assert_true(GtasaFreeroamClient.lbComboUsed)
        assert_true(GtasaFreeroamClient.isPadMenuOpen())
        env.boundKeys["F2:down"]()
        env.keyStates["joy6"] = false
        env.keyStates["joy5"] = false
        env.boundKeys["joy5:up"]()
        assert_false(isPedDoingGangDriveby(_G.localPlayer))

        -- Clean tap of joy5 (< 400ms, no combo) MUST toggle drive-by ON
        mock.advanceTime(500)
        env.keyStates["joy5"] = true
        env.boundKeys["joy5:down"]()
        mock.advanceTime(120)
        env.keyStates["joy5"] = false
        env.boundKeys["joy5:up"]()
        assert_true(isPedDoingGangDriveby(_G.localPlayer))
    end)

    it("debounces map confirm on open, locks foot/steer controls, and syncs local-only uiOverlayOpen", function()
        local env = installClientMocks()
        local elemDataCalls = {}
        local origSetElemData = _G.setElementData
        _G.setElementData = function(elem, key, val, sync)
            table.insert(elemDataCalls, { elem = elem, key = key, val = val, sync = sync })
            return origSetElemData(elem, key, val, sync)
        end

        triggerEvent("onClientResourceStart", resourceRoot)

        -- Set an active GPS waypoint far from player before opening map from F2 trainer
        GtasaFreeroamClient.setWaypoint(1500, -1200, "Aeroporto LS")
        local wpBefore = GtasaFreeroamClient.getWaypoint()
        assert_not_nil(wpBefore)
        assert_near(wpBefore.x, 1500, 1e-3)

        -- Open F2 trainer on foot -> foot movement locked + local-only gtasa:uiOverlayOpen == true
        env.boundKeys["F2:down"]()
        assert_true(GtasaFreeroamClient.isPadMenuOpen())
        assert_false(env.controlToggles["forwards"], "F2 on foot must lock forwards")
        assert_false(env.controlToggles["backwards"], "F2 on foot must lock backwards")
        assert_false(env.controlToggles["left"], "F2 on foot must lock left")
        assert_false(env.controlToggles["right"], "F2 on foot must lock right")
        assert_true(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))

        -- Navigate to Tab 5 (Teleporte, index 1 = "[MAPA] Abrir Mapa Interativo") and confirm via Enter
        for _ = 1, 4 do
            env.boundKeys["arrow_r:down"]()
        end
        env.boundKeys["enter:down"]()

        -- Map is now open, F2 is closed, and SAME-KEYSTROKE Enter MUST NOT overwrite/erase GPS!
        assert_true(GtasaFreeroamClient.isMapOpen())
        assert_false(GtasaFreeroamClient.isPadMenuOpen())
        local wpAfterOpen = GtasaFreeroamClient.getWaypoint()
        assert_not_nil(wpAfterOpen, "Same-keystroke Enter opening map must NOT erase active GPS")
        assert_near(wpAfterOpen.x, 1500, 1e-3, "Same-keystroke Enter must NOT overwrite GPS coordinates")
        assert_eq(wpAfterOpen.label, "Aeroporto LS")

        -- Pressing joy1 within < 180ms of map opening must also be ignored
        mock.advanceTime(80)
        env.boundKeys["joy1:down"]()
        assert_near(GtasaFreeroamClient.getWaypoint().x, 1500, 1e-3)

        -- On foot with map open -> forwards/backwards/left/right must be locked
        assert_false(env.controlToggles["forwards"], "Map on foot must lock forwards")
        assert_false(env.controlToggles["backwards"], "Map on foot must lock backwards")
        assert_false(env.controlToggles["left"], "Map on foot must lock left")
        assert_false(env.controlToggles["right"], "Map on foot must lock right")

        -- After >= 180ms debounce, pressing Enter marks waypoint at crosshair
        mock.advanceTime(120)
        env.boundKeys["enter:down"]()
        assert_near(GtasaFreeroamClient.getWaypoint().x, 2495, 2.0)

        -- Entering vehicle with map open dynamically unlocks foot controls; delete must NOT clear GPS in car
        local car = createVehicle(411, 2495, -1686, 13.8)
        warpPedIntoVehicle(_G.localPlayer, car, 0)
        triggerEvent("onClientPlayerVehicleEnter", _G.localPlayer, car, 0)
        assert_true(env.controlToggles["forwards"], "Entering vehicle with map open must unlock forwards")
        assert_true(env.controlToggles["left"], "Entering vehicle with map open must unlock left")

        GtasaFreeroamClient.setWaypoint(-1000, 800, "San Fierro")
        env.boundKeys["delete:down"]()
        assert_not_nil(GtasaFreeroamClient.getWaypoint(), "delete key must not clear GPS while in vehicle")
        env.boundKeys["joy3:down"]()
        assert_nil(GtasaFreeroamClient.getWaypoint(), "joy3 (X) must clear GPS in vehicle")

        -- Close map -> gtasa:uiOverlayOpen becomes false (sync == false)
        GtasaFreeroamClient.toggleMap(false)
        assert_false(GtasaFreeroamClient.isMapOpen())
        assert_false(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))

        -- F2 inside vehicle must lock vehicle steering controls and restore them on close
        env.boundKeys["F2:down"]()
        assert_true(GtasaFreeroamClient.isPadMenuOpen())
        assert_false(env.controlToggles["vehicle_left"], "F2 in vehicle must lock vehicle_left")
        assert_false(env.controlToggles["vehicle_right"], "F2 in vehicle must lock vehicle_right")
        assert_false(env.controlToggles["steer_forward"], "F2 in vehicle must lock steer_forward")
        assert_false(env.controlToggles["steer_back"], "F2 in vehicle must lock steer_back")
        env.boundKeys["F2:down"]()
        assert_true(env.controlToggles["vehicle_left"])
        assert_true(env.controlToggles["vehicle_right"])
        assert_true(env.controlToggles["steer_forward"])
        assert_true(env.controlToggles["steer_back"])

        -- Verify every gtasa:uiOverlayOpen setElementData call passed sync == false (client-local only)
        local overlayWrites = 0
        for i = 1, #elemDataCalls do
            if elemDataCalls[i].key == "gtasa:uiOverlayOpen" then
                overlayWrites = overlayWrites + 1
                assert_eq(elemDataCalls[i].elem, _G.localPlayer)
                assert_false(elemDataCalls[i].sync, "gtasa:uiOverlayOpen MUST be client-local (sync = false)")
            end
        end
        assert_true(overlayWrites >= 2, "Expected gtasa:uiOverlayOpen transitions to be recorded")

        -- Resource stop clears gtasa:uiOverlayOpen to false
        env.boundKeys["F1:down"]()
        assert_true(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))
        triggerEvent("onClientResourceStop", resourceRoot)
        assert_false(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))
        _G.setElementData = origSetElemData
    end)

    it("R2: handles vehicle exit overrideInVeh=false, F1 closing F2, Wasted cleanup, and world enter_exit lock",
        function()
            local env = installClientMocks()
            triggerEvent("onClientResourceStart", resourceRoot)

            -- 1) Map open in vehicle -> onClientPlayerVehicleExit (overrideInVeh == false) locks foot controls
            local car = createVehicle(411, 2495, -1686, 13.8)
            warpPedIntoVehicle(_G.localPlayer, car, 0)
            GtasaFreeroamClient.toggleMap(true)
            assert_true(GtasaFreeroamClient.isMapOpen())
            assert_true(env.controlToggles["forwards"] ~= false, "In vehicle map must not lock forwards")

            -- Fire vehicle exit EVEN while ped still references car (explicit overrideInVeh=false must win!)
            triggerEvent("onClientPlayerVehicleExit", _G.localPlayer, car, 0)
            assert_false(env.controlToggles["forwards"], "overrideInVeh=false on map must lock forwards")
            assert_false(env.controlToggles["left"], "overrideInVeh=false on map must lock left")
            removePedFromVehicle(_G.localPlayer)

            -- 2) onClientPlayerWasted closes Map, releases locks, and clears gtasa:uiOverlayOpen
            triggerEvent("onClientPlayerWasted", _G.localPlayer)
            assert_false(GtasaFreeroamClient.isMapOpen(), "Wasted must close Map")
            assert_true(env.controlToggles["forwards"], "Wasted closing Map must unlock forwards")
            assert_false(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))

            -- 3) Opening F1 while F2 is open closes F2 and unlocks F2 controls
            env.boundKeys["F2:down"]()
            assert_true(GtasaFreeroamClient.isPadMenuOpen())
            assert_false(env.controlToggles["forwards"])
            env.boundKeys["F1:down"]()
            assert_true(GtasaFreeroamClient.isMenuOpen())
            assert_false(GtasaFreeroamClient.isPadMenuOpen(), "Opening F1 must close F2")
            assert_true(env.controlToggles["forwards"], "Closing F2 via F1 must unlock foot controls")

            -- Wasted closes F1 and clears gtasa:uiOverlayOpen
            triggerEvent("onClientPlayerWasted", _G.localPlayer)
            assert_false(GtasaFreeroamClient.isMenuOpen(), "Wasted must close F1")
            assert_false(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))

            -- Wasted closes F2 and unlocks controls
            env.boundKeys["F2:down"]()
            assert_true(GtasaFreeroamClient.isPadMenuOpen())
            triggerEvent("onClientPlayerWasted", _G.localPlayer)
            assert_false(GtasaFreeroamClient.isPadMenuOpen(), "Wasted must close F2")
            assert_true(env.controlToggles["forwards"])
            assert_false(getElementData(_G.localPlayer, "gtasa:uiOverlayOpen"))

            -- 4) Cross-resource enter_exit lock: closing F2 does NOT unlock enter_exit if gtasa_world holds it
            setElementData(_G.localPlayer, "gtasa:worldEnterExitLocked", true, false)
            env.boundKeys["F2:down"]()
            assert_false(env.controlToggles["enter_exit"])
            assert_true(getElementData(_G.localPlayer, "gtasa:freeroamEnterExitLocked"))
            env.boundKeys["F2:down"]()
            assert_false(getElementData(_G.localPlayer, "gtasa:freeroamEnterExitLocked"))
            assert_false(
                env.controlToggles["enter_exit"],
                "Closing F2 must NOT unlock enter_exit while gtasa_world menu holds it"
            )
            setElementData(_G.localPlayer, "gtasa:worldEnterExitLocked", false, false)
        end
    )

    it("cleans up drive-by via 250ms watchdog when vehicle is destroyed with player inside", function()
        local env = installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        local car = createVehicle(411, 0, 0, 10)
        warpPedIntoVehicle(_G.localPlayer, car, 0)
        _G.giveWeapon(_G.localPlayer, 28, 200, false)
        triggerEvent("onClientPlayerVehicleEnter", _G.localPlayer, car, 0)

        env.boundKeys["x:down"]()
        assert_true(GtasaFreeroamClient.isDrivebyActive())
        assert_true(isPedDoingGangDriveby(_G.localPlayer))
        assert_eq(GtasaFreeroamClient.getCameraOwner(), "driveby")
        assert_false(env.controlToggles["radio_next"])
        assert_false(env.controlToggles["vehicle_look_left"])

        -- Destroy vehicle directly WITHOUT firing onClientPlayerVehicleExit / onClientVehicleStartExit
        destroyElement(car)
        assert_false(getPedOccupiedVehicle(_G.localPlayer))

        -- Watchdog fires at 250ms and releases drivebyActive, locks, and camera owner
        mock.advanceTime(250)
        assert_false(GtasaFreeroamClient.isDrivebyActive(), "Watchdog must disable drivebyActive when vehicle vanishes")
        assert_false(isPedDoingGangDriveby(_G.localPlayer))
        assert_nil(GtasaFreeroamClient.getCameraOwner(), "Watchdog must release driveby camera owner")
        assert_true(env.controlToggles["radio_next"], "Watchdog must release radio_next lock")
        assert_true(env.controlToggles["radio_previous"], "Watchdog must release radio_previous lock")
        assert_true(env.controlToggles["vehicle_look_left"], "Watchdog must release vehicle_look_left lock")
        assert_true(env.controlToggles["vehicle_look_right"], "Watchdog must release vehicle_look_right lock")
        assert_true(env.controlToggles["vehicle_secondary_fire"], "Watchdog must release vehicle_secondary_fire lock")
    end)

    it("keeps first-person active while aiming/firing on foot, suspends for scopes/drive-by, and keeps driving FOV",
        function()
            local env = installClientMocks()
            triggerEvent("onClientResourceStart", resourceRoot)

            setBlurLevel(36)
            -- Custom camera hides the native crosshair and draws its own small reticle.
            _G.giveWeapon(_G.localPlayer, 31, 200, true)
            env.boundKeys["F3:down"]()
            triggerEvent("onClientPreRender", root, 50)
            assert_eq(#env.cameraMatrices, 1)
            assert_false(env.hudVisible.crosshair, "custom fixed camera must hide the unaligned native crosshair")
            local linesBeforeReticle = #env.dxLineCalls
            local rectsBeforeReticle = #env.dxRectCalls
            triggerEvent("onClientRender", root)
            assert_eq(#env.dxLineCalls - linesBeforeReticle, 8, "first-person reticle must draw four outlined ticks")
            assert_true(#env.dxRectCalls - rectsBeforeReticle >= 1,
                "first-person reticle must draw a center dot")

            -- On-foot aiming with non-scoped weapon stays in first-person with smooth zoom and custom reticle.
            setPedControlState(_G.localPlayer, "aim_weapon", true)
            local matricesBeforeAim = #env.cameraMatrices
            for _ = 1, 20 do
                triggerEvent("onClientPreRender", root, 50)
            end
            assert_eq(#env.cameraMatrices, matricesBeforeAim + 20, "non-scoped aiming must stay in first-person")
            assert_near(env.cameraMatrices[#env.cameraMatrices].fov, 54.0, 1.0,
                "aiming on foot must smoothly zoom FOV toward FP_AIM_FOV")
            assert_false(env.hudVisible.crosshair, "native crosshair must remain hidden while aiming in first-person")
            assert_nil(_G.localPlayer.aimTarget, "local aim must not rely on unsupported setPedAimTarget")
            linesBeforeReticle = #env.dxLineCalls
            triggerEvent("onClientRender", root)
            assert_eq(#env.dxLineCalls - linesBeforeReticle, 8,
                "first-person aiming must continue drawing custom reticle")
            local linesWithReticle = #env.dxLineCalls

            setPedControlState(_G.localPlayer, "aim_weapon", false)
            triggerEvent("onClientPreRender", root, 50)
            assert_eq(#env.cameraMatrices, matricesBeforeAim + 21)
            assert_false(env.hudVisible.crosshair)
            setPedControlState(_G.localPlayer, "fire", true)
            triggerEvent("onClientPreRender", root, 50)
            assert_eq(#env.cameraMatrices, matricesBeforeAim + 22, "firing without aim must stay in first-person")
            setPedControlState(_G.localPlayer, "fire", false)
            triggerEvent("onClientPreRender", root, 50)
            assert_eq(#env.cameraMatrices, matricesBeforeAim + 23)
            assert_false(env.hudVisible.crosshair)

            -- Sniper, launchers, and camera retain their native viewfinder/scope cameras.
            for _, weaponId in ipairs({ 34, 35, 36, 43 }) do
                _G.giveWeapon(_G.localPlayer, weaponId, 50, true)
                local countBeforeScope = #env.cameraMatrices
                triggerEvent("onClientPreRender", root, 16)
                assert_eq(#env.cameraMatrices, countBeforeScope,
                    "Scoped weapon " .. weaponId .. " must suspend first-person")
                assert_eq(_G.localPlayer.cameraTarget, _G.localPlayer,
                    "Scoped weapon " .. weaponId .. " must retain native camera targeting")
                assert_true(env.hudVisible.crosshair,
                    "Scoped weapon " .. weaponId .. " must restore the saved native crosshair state")
                triggerEvent("onClientRender", root)
                assert_eq(#env.dxLineCalls, linesWithReticle,
                    "Scoped weapon " .. weaponId .. " must suppress the custom reticle")
            end

            -- Enter car at high speed (220 km/h -> vx = 220/180): dynamic FOV -> 100 and blur -> 72 (throttled)
            local car = createVehicle(411, 2495, -1686, 13.8)
            warpPedIntoVehicle(_G.localPlayer, car, 0)
            _G.giveWeapon(_G.localPlayer, 28, 200, false)
            setElementVelocity(car, 220.0 / 180.0, 0, 0)
            triggerEvent("onClientPlayerVehicleEnter", _G.localPlayer, car, 0)

            local blurCallsBefore = #env.blurCalls
            for _ = 1, 25 do
                triggerEvent("onClientPreRender", root, 50)
            end
            local fastCam = env.cameraMatrices[#env.cameraMatrices]
            assert_near(fastCam.fov, 100.0, 1.0, "High speed in vehicle must smoothly widen FOV to 100")
            assert_eq(getBlurLevel(), 72, "High speed (>=220 km/h) must set blur level to 72")
            assert_eq(#env.blurCalls - blurCallsBefore, 1, "setBlurLevel must only fire when integer level changes")

            -- Drive-By uses MTA's native bumper view, then restores the user's saved view mode.
            env.boundKeys["x:down"]()
            assert_true(isPedDoingGangDriveby(_G.localPlayer))
            assert_eq(GtasaFreeroamClient.getCameraOwner(), "driveby")
            local camBeforeDb = #env.cameraMatrices
            local viewCallsBeforeDb = #env.cameraViewCalls
            triggerEvent("onClientPreRender", root, 50)
            assert_eq(#env.cameraMatrices, camBeforeDb, "Drive-By must not use the detached fixed camera")
            assert_eq(env.cameraViewMode.vehicle, 0, "Drive-By must switch to native bumper view mode 0")
            assert_eq(env.cameraViewMode.ped, 3, "native bumper override must preserve pedestrian view mode")
            assert_true(#env.cameraViewCalls > viewCallsBeforeDb)
            assert_eq(_G.localPlayer.cameraTarget, _G.localPlayer)
            assert_true(env.hudVisible.crosshair, "native Drive-By must use the native reticle")
            assert_eq(getBlurLevel(), 36, "Drive-By must restore native blur level")

            -- Ending Drive-By returns to the custom camera and prior vehicle view mode.
            env.boundKeys["x:down"]()
            triggerEvent("onClientPreRender", root, 50)
            assert_eq(env.cameraViewMode.vehicle, 2)
            assert_eq(env.cameraViewMode.ped, 3)
            assert_eq(#env.cameraMatrices, camBeforeDb + 1)
            assert_false(env.hudVisible.crosshair)
            assert_eq(getBlurLevel(), 72)

            -- Disable F3 restores native HUD, blur, and camera.
            env.boundKeys["F3:down"]()
            assert_false(GtasaFreeroamClient.isFirstPersonEnabled())
            assert_eq(getBlurLevel(), 36, "Turning off F3 must restore saved blur level")
            assert_true(env.hudVisible.crosshair, "Turning off F3 must restore crosshair visibility")
            assert_eq(_G.localPlayer.cameraTarget, _G.localPlayer)
        end)

    it("resolves handleAwaitGround immediately for any solid hit (even 5m below deckZ) and sends hz", function()
        installClientMocks()
        triggerEvent("onClientResourceStart", resourceRoot)

        -- Allow remote groundReady event in mock so triggerServerEvent records it
        _G.addEvent("gtasa:fr:groundReady", true)

        local capturedLos = nil
        mock.setProcessLineOfSightHandler(function(...)
            capturedLos = { argc = select("#", ...), args = { ... } }
            return true, 368.0, 2504.0, 72.27 -- 5.0m below deckZ (77.27), outside old +-1.2m tolerance
        end)

        mock.clearServerEvents()
        triggerEvent("gtasa:fr:awaitGround", resourceRoot, 7, 368.0, 2504.0, 77.27)
        mock.advanceTime(50)

        assert_not_nil(capturedLos)
        assert_eq(capturedLos.argc, 15, "handleAwaitGround must pass 8 booleans + localPlayer at slot 15")
        assert_near(capturedLos.args[3], 87.27, 1e-3, "Raycast must start at targetDeckZ + 10.0")
        assert_near(capturedLos.args[6], 47.27, 1e-3, "Raycast must reach down to targetDeckZ - 30.0")
        assert_eq(capturedLos.args[15], _G.localPlayer)

        local sEvents = mock.getServerEvents()
        local found = nil
        for i = 1, #sEvents do
            if sEvents[i].name == "gtasa:fr:groundReady" then
                found = sEvents[i]
                break
            end
        end
        assert_not_nil(found, "handleAwaitGround must send groundReady immediately on solid hit")
        assert_eq(found.args[1], 7)
        assert_near(found.args[2], 72.27, 1e-3, "handleAwaitGround must forward resolved groundZ (hz) to server")

        -- Timeout path when no ground hit: sends groundReady at 2500ms without hz
        mock.setProcessLineOfSightHandler(function()
            return false
        end)
        mock.clearServerEvents()
        triggerEvent("gtasa:fr:awaitGround", resourceRoot, 8, 100.0, 200.0, 50.0)
        mock.advanceTime(2400)
        assert_eq(#mock.getServerEvents(), 0, "Must not time out before 2500ms")
        mock.advanceTime(150)
        sEvents = mock.getServerEvents()
        assert_eq(#sEvents, 1, "Must time out and send groundReady at 2500ms")
        assert_eq(sEvents[1].name, "gtasa:fr:groundReady")
        assert_eq(sEvents[1].args[1], 8)
        assert_nil(sEvents[1].args[2])
    end)

    it("exposes ragdoll_knockback toggle in F1 Chaos tab checkbox and F2 pad Chaos tab", function()
        local env = installClientMocks()
        local createdCheckboxes = {}
        local origCreateCheckBox = _G.guiCreateCheckBox
        _G.guiCreateCheckBox = function(x, y, w, h, text, sel, rel, parent)
            local cb = origCreateCheckBox(x, y, w, h, text, sel, rel, parent)
            createdCheckboxes[text] = cb
            return cb
        end
        local drawnTexts = {}
        _G.dxDrawText = function(txt)
            table.insert(drawnTexts, tostring(txt or ""))
        end

        triggerEvent("onClientResourceStart", resourceRoot)
        _G.addEvent("gtasa:fr:setConfig", true)
        _G.addEvent("gtasa:fr:requestStatus", true)

        -- Open F1 menu and check Chaos tab checkbox
        env.boundKeys["F1:down"]()
        local kbCheck = createdCheckboxes["Fisica Knockback / Impacto (NPCs)"]
        assert_not_nil(kbCheck, "F1 Chaos tab must create ragdoll_knockback checkbox")
        assert_true(_G.guiCheckBoxGetSelected(kbCheck), "ragdoll_knockback checkbox must default to true")

        -- Status update from server syncs checkbox state
        triggerEvent("gtasa:fr:statusData", resourceRoot, { config = { ragdoll_knockback = false } })
        assert_false(_G.guiCheckBoxGetSelected(kbCheck))

        -- Clicking checkbox sends gtasa:fr:setConfig("ragdoll_knockback", selected)
        mock.clearServerEvents()
        _G.guiCheckBoxSetSelected(kbCheck, true)
        triggerEvent("onClientGUIClick", kbCheck)
        local sEvents = mock.getServerEvents()
        assert_eq(#sEvents, 1)
        assert_eq(sEvents[1].name, "gtasa:fr:setConfig")
        assert_eq(sEvents[1].args[1], "ragdoll_knockback")
        assert_eq(sEvents[1].args[2], true)

        -- Open F2 pad menu, navigate to Tab 7 (Caos / Extras), find and trigger Knockback toggle
        env.boundKeys["F2:down"]()
        for _ = 1, 6 do
            env.boundKeys["arrow_r:down"]()
        end
        drawnTexts = {}
        triggerEvent("onClientRender", root)
        local kbIndex = nil
        local rowIdx = 0
        for i = 1, #drawnTexts do
            local t = drawnTexts[i]
            if string.sub(t, 1, 1) == "[" and not string.find(t, "D-Pad/Stick", 1, true) then
                rowIdx = rowIdx + 1
                if string.find(t, "[TOGGLE] Fisica Knockback:", 1, true) then
                    kbIndex = rowIdx
                    assert_eq(t, "[TOGGLE] Fisica Knockback: OFF")
                    break
                end
            end
        end
        assert_not_nil(kbIndex, "F2 Chaos tab must render [TOGGLE] Fisica Knockback: ON/OFF item")

        -- Move selection to kbIndex and press enter -> toggles OFF -> ON (true)
        for _ = 1, kbIndex - 1 do
            env.boundKeys["arrow_d:down"]()
        end
        mock.clearServerEvents()
        env.boundKeys["enter:down"]()
        sEvents = mock.getServerEvents()
        assert_eq(#sEvents, 1)
        assert_eq(sEvents[1].name, "gtasa:fr:setConfig")
        assert_eq(sEvents[1].args[1], "ragdoll_knockback")
        assert_eq(sEvents[1].args[2], true)

        -- Pressing enter again toggles ON -> OFF (false)
        mock.clearServerEvents()
        env.boundKeys["enter:down"]()
        sEvents = mock.getServerEvents()
        assert_eq(#sEvents, 1)
        assert_eq(sEvents[1].name, "gtasa:fr:setConfig")
        assert_eq(sEvents[1].args[1], "ragdoll_knockback")
        assert_eq(sEvents[1].args[2], false)
    end)
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
