-- luacheck: globals root resourceRoot resource exports source sourceResource client eventName this os
-- luacheck: globals getRootElement getResourceRootElement getThisResource getResourceFromName getResourceName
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
-- luacheck: globals isGarageOpen addPedClothes removePedClothes getPedClothes
-- luacheck: globals getPedWeaponSlot setPedWeaponSlot spawnPlayer fadeCamera setCameraTarget setPedAnimation
-- luacheck: globals addEvent addEventHandler removeEventHandler cancelEvent wasEventCancelled
-- luacheck: globals triggerEvent triggerClientEvent triggerServerEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals addCommandHandler removeCommandHandler outputChatBox outputDebugString setTime getTime
-- luacheck: globals setWeather getWeather setMinuteDuration getMinuteDuration
-- luacheck: globals GtasaWorldData GtasaWorldLogic GtasaRobberyLogic
-- luacheck: globals getNearestHospital getNearestPoliceStation triggerBustedRespawn
-- luacheck: globals isEmergencyVehicle getStoreRobberyState getWorldMapPOIs
-- luacheck: globals localPlayer bindKey guiGetScreenSize dxDrawRectangle dxDrawText tocolor
-- luacheck: globals getScreenFromWorldPosition playSFX3D setSoundMaxDistance setSoundVolume
-- luacheck: globals getSoundMaxDistance getSoundVolume engineSetModelLODDistance

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")

local describe = runner.describe
local it = runner.it
local beforeEach = runner.beforeEach

local assert_eq = runner.assert_eq
local assert_true = runner.assert_true
local assert_false = runner.assert_false
local assert_not_nil = runner.assert_not_nil
local assert_near = runner.assert_near

local WORLD_DIR = "resources/[gtasa-world]/gtasa_world/"

local function loadWorldPureModules()
    GtasaWorldData = nil
    GtasaWorldLogic = nil
    GtasaRobberyLogic = nil

    local mData = dofile(WORLD_DIR .. "shared/g_world_data.lua")
    local mLogic = dofile(WORLD_DIR .. "server/s_world_logic.lua")
    local mRobbery = dofile(WORLD_DIR .. "server/s_robbery_logic.lua")
    return mData, mLogic, mRobbery
end

local function installCoreExportsStub(overrides)
    overrides = overrides or {}
    local cfg = {
        minute_duration_ms = 60000,
        keep_weapons_on_wasted = false,
        robbery_cooldown_sec = 300,
        friendly_fire = true,
    }
    if overrides.config then
        for k, v in pairs(overrides.config) do
            cfg[k] = v
        end
    end

    local tracker = {
        config = cfg,
        saves = {},
        fees = {},
        adjustments = {},
    }

    mock.registerExport("gtasa_core", "getConfig", function(key, defaultValue)
        if cfg[key] ~= nil then
            return cfg[key]
        end
        return defaultValue
    end)

    mock.registerExport("gtasa_core", "adjustPlayerMoney", function(player, delta)
        table.insert(tracker.adjustments, { player = player, delta = delta })
        local cur = getPlayerMoney(player) or 0
        local nextBal = cur + math.floor(delta)
        if nextBal < 0 then
            return false, cur
        end
        setPlayerMoney(player, nextBal)
        return true, nextBal
    end)

    mock.registerExport("gtasa_core", "chargeFee", function(player, amount)
        local cur = getPlayerMoney(player) or 0
        local req = math.max(0, math.floor(tonumber(amount) or 0))
        local charged = math.min(cur, req)
        local newBal = cur - charged
        setPlayerMoney(player, newBal)
        table.insert(tracker.fees, { player = player, requested = req, charged = charged, newBalance = newBal })
        return charged, newBal
    end)

    mock.registerExport("gtasa_core", "savePlayerProfile", function(player)
        table.insert(tracker.saves, player)
        return true
    end)

    mock.registerExport("gtasa_core", "getRegionAt", function(x, y)
        if x >= 0 and x <= 3000 and y >= -2900 and y <= -600 then
            return "LS"
        end
        if x <= -1100 and y >= -1200 and y <= 1600 then
            return "SF"
        end
        if x >= 800 and y >= 650 then
            return "LV"
        end
        return "COUNTRYSIDE"
    end)

    return tracker
end

local function loadWorldMain(overrides)
    local coreTracker = installCoreExportsStub(overrides)
    loadWorldPureModules()
    dofile(WORLD_DIR .. "server/s_main.lua")
    triggerEvent("onResourceStart", resourceRoot, resource)
    return coreTracker
end

local function findMarkerNear(x, y, z, interior, maxDist)
    maxDist = maxDist or 2.5
    local markers = getElementsByType("marker")
    for i = 1, #markers do
        local m = markers[i]
        if getElementInterior(m) == interior then
            local mx, my, mz = getElementPosition(m)
            local dx, dy, dz = mx - x, my - y, mz - z
            if math.sqrt(dx * dx + dy * dy + dz * dz) <= maxDist then
                return m
            end
        end
    end
    return nil
end

local function findClerkPedForStore(storeId)
    local peds = getElementsByType("ped")
    for i = 1, #peds do
        local p = peds[i]
        if getElementData(p, "gtasa:clerkStoreId") == storeId then
            return p
        end
    end
    return nil
end

describe("gtasa_world :: g_world_data & s_world_logic", function()
    local Data, Logic

    beforeEach(function()
        Data, Logic = loadWorldPureModules()
    end)

    it("finds nearest hospital and police station across LS, SF, LV, and countryside", function()
        local hLs = Logic.findNearestPoint(Data.HOSPITALS, 1200, -1350, 14)
        assert_eq(hLs.id, "ls_all_saints")

        local hCounty = Logic.findNearestPoint(Data.HOSPITALS, 2050, -1410, 17)
        assert_eq(hCounty.id, "ls_county_general")

        local hSf = Logic.findNearestPoint(Data.HOSPITALS, -2600, 600, 14)
        assert_eq(hSf.id, "sf_medical")

        local hLv = Logic.findNearestPoint(Data.HOSPITALS, 1650, 1800, 11)
        assert_eq(hLv.id, "lv_hospital")

        local hAp = Logic.findNearestPoint(Data.HOSPITALS, -2180, -2320, 30)
        assert_eq(hAp.id, "angel_pine_medical")

        local hFc = Logic.findNearestPoint(Data.HOSPITALS, -300, 1060, 20)
        assert_eq(hFc.id, "fort_carson_medical")

        local pLs = Logic.findNearestPoint(Data.POLICE_STATIONS, 1500, -1650, 15)
        assert_eq(pLs.id, "lspd_pershing")

        local pSf = Logic.findNearestPoint(Data.POLICE_STATIONS, -1620, 700, 14)
        assert_eq(pSf.id, "sfpd_downtown")

        local pLv = Logic.findNearestPoint(Data.POLICE_STATIONS, 2280, 2410, 11)
        assert_eq(pLv.id, "lvpd_roca")

        local pDill = Logic.findNearestPoint(Data.POLICE_STATIONS, 630, -560, 17)
        assert_eq(pDill.id, "dillimore_sheriff")
    end)

    it("classifies emergency vehicles accurately via isEmergencyVehicle", function()
        local emergencyIds = { 407, 416, 427, 432, 433, 470, 490, 523, 528, 544, 596, 597, 598, 599, 601 }
        for i = 1, #emergencyIds do
            assert_true(Logic.isEmergencyVehicle(emergencyIds[i]), "Expected emergency model " .. emergencyIds[i])
        end

        local civilIds = { 411, 429, 481, 492, 522, 560, 400 }
        for i = 1, #civilIds do
            assert_false(Logic.isEmergencyVehicle(civilIds[i]), "Expected civil model " .. civilIds[i])
        end

        assert_false(Logic.isEmergencyVehicle(nil))
        assert_false(Logic.isEmergencyVehicle("596_invalid"))
    end)

    it("validates Ammu-Nation and Fast-Food purchases strictly against server whitelists and proximity", function()
        local ammu = Data.INTERIORS_BY_ID.ammu_ls
        assert_not_nil(ammu)

        local ok, item = Logic.validateAmmuPurchase(
            "deagle",
            ammu.interior,
            ammu.counter.x + 1.0,
            ammu.counter.y,
            ammu.counter.z,
            ammu
        )
        assert_true(ok)
        assert_eq(item.weapon, 24)
        assert_eq(item.ammo, 35)
        assert_eq(item.price, 800)

        -- Unknown item rejected
        local badOk, badErr = Logic.validateAmmuPurchase(
            "minigun_hack",
            ammu.interior,
            ammu.counter.x,
            ammu.counter.y,
            ammu.counter.z,
            ammu
        )
        assert_false(badOk)
        assert_eq(badErr, "invalid_item")

        -- Wrong interior rejected
        badOk, badErr = Logic.validateAmmuPurchase(
            "pistol_9mm",
            0,
            ammu.counter.x,
            ammu.counter.y,
            ammu.counter.z,
            ammu
        )
        assert_false(badOk)
        assert_eq(badErr, "wrong_interior")

        -- Too far from counter (> 6m) rejected
        badOk, badErr = Logic.validateAmmuPurchase(
            "pistol_9mm",
            ammu.interior,
            ammu.counter.x + 10.0,
            ammu.counter.y,
            ammu.counter.z,
            ammu
        )
        assert_false(badOk)
        assert_eq(badErr, "too_far")

        -- Fast-Food validation + health cap
        local burger = Data.INTERIORS_BY_ID.burgershot_ls
        assert_not_nil(burger)
        local fOk, fItem = Logic.validateFoodPurchase(
            "medium_meal",
            burger.interior,
            burger.counter.x,
            burger.counter.y,
            burger.counter.z,
            burger
        )
        assert_true(fOk)
        assert_eq(fItem.heal, 50)
        assert_eq(fItem.price, 10)
        assert_eq(Logic.computeHealedHealth(70, fItem.heal), 100)
        assert_eq(Logic.computeHealedHealth(20, 25), 45)
    end)

    it("validates Pay 'n' Spray, safehouse skins, teleport cooldown, weather, and clock", function()
        local ok, cost = Logic.validatePayNSpray(492, true, 500)
        assert_true(ok)
        assert_eq(cost, 100)

        local okNoVeh, errNoVeh = Logic.validatePayNSpray(nil, false, 500)
        assert_false(okNoVeh)
        assert_eq(errNoVeh, "no_vehicle")

        local okCop, errCop = Logic.validatePayNSpray(596, true, 500)
        assert_false(okCop)
        assert_eq(errCop, "emergency_vehicle")

        local okPoor, errPoor = Logic.validatePayNSpray(492, true, 50)
        assert_false(okPoor)
        assert_eq(errPoor, "insufficient_funds")

        -- Safehouse skin whitelist
        local sh = Data.INTERIORS_BY_ID.safehouse_ls
        assert_not_nil(sh)
        local sOk, skin = Logic.validateSkinChange(
            105,
            sh.interior,
            sh.wardrobe.x,
            sh.wardrobe.y,
            sh.wardrobe.z,
            sh
        )
        assert_true(sOk)
        assert_eq(skin, 105)

        local sBad, sErr = Logic.validateSkinChange(
            999,
            sh.interior,
            sh.wardrobe.x,
            sh.wardrobe.y,
            sh.wardrobe.z,
            sh
        )
        assert_false(sBad)
        assert_eq(sErr, "invalid_skin")

        -- Teleport anti-loop cooldown (1500ms)
        assert_true(Logic.canTeleportInterior(nil, 1000, 1500))
        assert_false(Logic.canTeleportInterior(1000, 2499, 1500))
        assert_true(Logic.canTeleportInterior(1000, 2500, 1500))

        -- Weather & clock
        local nextW = Logic.pickNextWeather("LS", 0, function() return 0.5 end)
        assert_not_nil(nextW)
        assert_true(nextW ~= 0)

        local h, m = Logic.advanceClock(23, 50, 25)
        assert_eq(h, 0)
        assert_eq(m, 15)

        -- Firearm weapon whitelist (M1: accepts 22..38, rejects melee/flowers/parachute)
        assert_false(Data.isFirearmWeapon(0))
        assert_false(Data.isFirearmWeapon(1))
        assert_false(Data.isFirearmWeapon(14))
        assert_false(Data.isFirearmWeapon(46))
        assert_false(Data.isFirearmWeapon(nil))
        assert_true(Data.isFirearmWeapon(22))
        assert_true(Data.isFirearmWeapon(25))
        assert_true(Data.isFirearmWeapon(31))
        assert_true(Data.isFirearmWeapon(38))
    end)
end)

describe("gtasa_world :: s_robbery_logic state machine", function()
    local Robbery

    beforeEach(function()
        local _, _, mRobbery = loadWorldPureModules()
        Robbery = mRobbery
    end)

    it("runs full restaurant robbery lifecycle: start, complete ($250-$800), cooldown, and expiry", function()
        local mgr = Robbery.createManager()

        -- Rejects unknown store and unarmed player
        local badStore = mgr.startRobbery("nonexistent_store", "restaurant", "p1", true, 1000, 300)
        assert_false(badStore.ok)
        assert_eq(badStore.reason, "unknown_store")

        local unarmed = mgr.startRobbery("burgershot_ls", "restaurant", "p1", false, 1000, 300)
        assert_false(unarmed.ok)
        assert_eq(unarmed.reason, "no_weapon")

        -- Start restaurant robbery
        local res = mgr.startRobbery("burgershot_ls", "restaurant", "p1", true, 1000, 300)
        assert_true(res.ok)
        assert_eq(res.mode, "surrender")
        assert_eq(res.wantedStars, 2)
        assert_eq(res.durationMs, 6000)

        -- Cannot start second robbery while in_progress
        local dup = mgr.startRobbery("burgershot_ls", "restaurant", "p2", true, 2000, 300)
        assert_false(dup.ok)
        assert_eq(dup.reason, "already_in_progress")

        -- Too early to complete
        local earlyOk = mgr.completeRestaurantRobbery("burgershot_ls", "p1", 6999, 300, function() return 0.5 end)
        assert_false(earlyOk)

        -- Complete at 7000ms
        local compOk, payout = mgr.completeRestaurantRobbery(
            "burgershot_ls",
            "p1",
            7000,
            300,
            function() return 0.5 end
        )
        assert_true(compOk)
        assert_true(payout >= 250 and payout <= 800)

        -- Cooldown active
        local st = mgr.getStoreState("burgershot_ls", 17000)
        assert_eq(st.state, "cooldown")
        assert_eq(st.cooldownRemainingSec, 290)

        local duringCd = mgr.startRobbery("burgershot_ls", "restaurant", "p2", true, 17000, 300)
        assert_false(duringCd.ok)
        assert_eq(duringCd.reason, "cooldown")

        -- After cooldown (7000 + 300000 = 307000)
        local stAfter = mgr.getStoreState("burgershot_ls", 307000)
        assert_eq(stAfter.state, "idle")
        assert_eq(stAfter.cooldownRemainingSec, 0)
    end)

    it("cancels restaurant robbery on leave and grants reduced payout ($100-$250) on clerk kill", function()
        local mgr = Robbery.createManager()

        local r1 = mgr.startRobbery("cluckinbell_ls", "restaurant", "p1", true, 1000, 120)
        assert_true(r1.ok)
        assert_true(mgr.cancelRobbery("cluckinbell_ls", "p1", 3000))
        assert_eq(mgr.getStoreState("cluckinbell_ls", 3000).state, "idle")

        -- Restart and kill clerk
        local r2 = mgr.startRobbery("cluckinbell_ls", "restaurant", "p1", true, 5000, 120)
        assert_true(r2.ok)
        local killRes = mgr.onClerkKilled("cluckinbell_ls", "p1", 7000, 120, function() return 0.5 end)
        assert_true(killRes.ok)
        assert_eq(killRes.mode, "reduced_payout")
        assert_true(killRes.payout >= 100 and killRes.payout <= 250)
        assert_eq(mgr.getStoreState("cluckinbell_ls", 8000).state, "cooldown")
    end)

    it("handles Ammu-Nation combat robbery, 20s register window ($600-$1500), and expiration", function()
        local mgr = Robbery.createManager()

        local r = mgr.startRobbery("ammu_ls", "ammu_nation", "p1", true, 1000, 300)
        assert_true(r.ok)
        assert_eq(r.mode, "combat")
        assert_eq(r.wantedStars, 3)
        assert_eq(mgr.getStoreState("ammu_ls", 2000).state, "clerk_combat")

        -- Neutralize clerk -> register_open for 20000ms
        local killRes = mgr.onClerkKilled("ammu_ls", "p1", 5000, 300)
        assert_true(killRes.ok)
        assert_eq(killRes.mode, "register_open")
        assert_eq(killRes.expiresAt, 25000)

        -- Claim within 20s -> $600-$1500 and enters cooldown
        local claimOk, payout = mgr.claimAmmuRegister("ammu_ls", "p1", 20000, 300, function() return 0.5 end)
        assert_true(claimOk)
        assert_true(payout >= 600 and payout <= 1500)
        assert_eq(mgr.getStoreState("ammu_ls", 21000).state, "cooldown")

        -- Second Ammu-Nation: let 20s window expire without claiming
        local rSf = mgr.startRobbery("ammu_sf", "ammu_nation", "p2", true, 1000, 300)
        assert_true(rSf.ok)
        mgr.onClerkKilled("ammu_sf", "p2", 5000, 300)
        local lateOk = mgr.claimAmmuRegister("ammu_sf", "p2", 25001, 300, function() return 0.5 end)
        assert_false(lateOk)
        assert_eq(mgr.getStoreState("ammu_sf", 25001).state, "cooldown")

        -- M5: clerk_combat expires back to idle after COMBAT_TIMEOUT_MS (60000ms)
        local rLv = mgr.startRobbery("ammu_lv", "ammu_nation", "p3", true, 1000, 300)
        assert_true(rLv.ok)
        assert_eq(mgr.getStoreState("ammu_lv", 60999).state, "clerk_combat")
        local stExpired = mgr.getStoreState("ammu_lv", 61000)
        assert_eq(stExpired.state, "idle")
        assert_eq(stExpired.robber, nil)
    end)
end)

describe("gtasa_world :: s_main integration (MTA mock)", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    it("exposes all 5 exported functions cleanly", function()
        loadWorldMain()

        local hosp = getNearestHospital(-2600, 620, 14)
        assert_eq(hosp.id, "sf_medical")

        local pd = getNearestPoliceStation(2300, 2400, 10)
        assert_eq(pd.id, "lvpd_roca")

        assert_true(isEmergencyVehicle(596))
        assert_false(isEmergencyVehicle(411))

        local st = getStoreRobberyState("ammu_ls")
        assert_not_nil(st)
        assert_eq(st.state, "idle")
    end)

    it("handles Ammu-Nation and Fast-Food purchases with anti-spoof and server-fixed prices", function()
        local core = loadWorldMain()
        local ammu = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local burger = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls

        local p1 = mock.createPlayer("CJ", "SER_CJ", {
            money = 1000,
            pos = { ammu.counter.x, ammu.counter.y, ammu.counter.z },
            interior = ammu.interior,
        })
        local attacker = mock.createPlayer("Hacker", "SER_HACK", {
            money = 1000,
            pos = { ammu.counter.x, ammu.counter.y, ammu.counter.z },
            interior = ammu.interior,
        })

        -- Spoofed event (client ~= source when source is another player) must be rejected
        mock.triggerServerEvent(attacker, "gtasa:world:buyAmmu", p1, "pistol_9mm", "ammu_ls", 1)
        assert_eq(getPlayerMoney(p1), 1000)
        assert_eq(getPlayerMoney(attacker), 1000)
        assert_eq(getPedWeapon(p1, 2), 0)
        assert_eq(getPedWeapon(attacker, 2), 0)

        -- Valid purchase (even if client tries to pass fake price=1, server charges 200)
        mock.triggerServerEvent(p1, "gtasa:world:buyAmmu", resourceRoot, "pistol_9mm", "ammu_ls", 1)
        assert_eq(getPlayerMoney(p1), 800)
        assert_eq(getPedWeapon(p1, 2), 22)
        assert_eq(getPedTotalAmmo(p1, 2), 68)
        assert_eq(#core.saves, 1)

        -- Buy armor ($400) after 500ms rate-limit window
        mock.advanceTime(500)
        mock.triggerServerEvent(p1, "gtasa:world:buyAmmu", resourceRoot, "armor", "ammu_ls")
        assert_eq(getPlayerMoney(p1), 400)
        assert_eq(getPedArmor(p1), 100)

        -- Insufficient funds for M4 ($2800)
        mock.advanceTime(500)
        mock.triggerServerEvent(p1, "gtasa:world:buyAmmu", resourceRoot, "m4", "ammu_ls")
        assert_eq(getPlayerMoney(p1), 400)
        assert_eq(getPedWeapon(p1, 5), 0)

        -- Too far from counter -> rejected
        mock.advanceTime(500)
        setElementPosition(p1, ammu.counter.x + 20, ammu.counter.y, ammu.counter.z)
        mock.triggerServerEvent(p1, "gtasa:world:buyAmmu", resourceRoot, "pistol_9mm", "ammu_ls")
        assert_eq(getPlayerMoney(p1), 400)

        -- Fast-Food restores HP capped at 100
        setElementInterior(p1, burger.interior, burger.counter.x, burger.counter.y, burger.counter.z)
        setElementHealth(p1, 60)
        mock.triggerServerEvent(p1, "gtasa:world:buyFood", resourceRoot, "medium_meal", "burgershot_ls")
        assert_eq(getPlayerMoney(p1), 390)
        assert_eq(getElementHealth(p1), 100)
    end)

    it("processes Pay 'n' Spray, rejecting emergency vehicles and emitting all occupants", function()
        loadWorldMain()
        local pns = GtasaWorldData.PAY_N_SPRAYS[1]
        local pnsMarker = findMarkerNear(pns.x, pns.y, pns.z - 1, 0, 2.5)
        assert_not_nil(pnsMarker)

        local events = {}
        addEventHandler("gtasa:onPayNSprayUsed", root, function(veh, driver, occupants)
            table.insert(events, { veh = veh, driver = driver, occupants = occupants })
        end)

        local driver = mock.createPlayer("Driver", "SER_D", { money = 500, pos = { pns.x, pns.y, pns.z } })
        local pass1 = mock.createPlayer("Pass1", "SER_P1", { money = 100, pos = { pns.x, pns.y, pns.z } })
        local pass2 = mock.createPlayer("Pass2", "SER_P2", { money = 100, pos = { pns.x, pns.y, pns.z } })

        -- On foot rejected
        triggerEvent("onMarkerHit", pnsMarker, driver, true)
        assert_eq(#events, 0)
        assert_eq(getPlayerMoney(driver), 500)

        -- Emergency vehicle (LSPD 596) rejected
        local copCar = createVehicle(596, pns.x, pns.y, pns.z)
        setElementHealth(copCar, 400)
        warpPedIntoVehicle(driver, copCar, 0)
        triggerEvent("onMarkerHit", pnsMarker, driver, true)
        assert_eq(#events, 0)
        assert_eq(getElementHealth(copCar), 400)
        assert_eq(getPlayerMoney(driver), 500)

        -- Civilian vehicle with driver + 2 passengers
        local civilCar = createVehicle(492, pns.x, pns.y, pns.z)
        setElementHealth(civilCar, 450)
        setVehicleColor(civilCar, 0, 0, 0, 0, 0, 0)
        warpPedIntoVehicle(driver, civilCar, 0)
        warpPedIntoVehicle(pass1, civilCar, 1)
        warpPedIntoVehicle(pass2, civilCar, 2)

        triggerEvent("onMarkerHit", pnsMarker, driver, true)
        assert_eq(#events, 1)
        assert_eq(events[1].veh, civilCar)
        assert_eq(events[1].driver, driver)
        assert_eq(#events[1].occupants, 3)
        assert_eq(getPlayerMoney(driver), 400)
        assert_eq(getElementHealth(civilCar), 1000)
        local r1, g1, b1 = getVehicleColor(civilCar, true)
        assert_true(r1 ~= 0 or g1 ~= 0 or b1 ~= 0, "Expected vehicle color to change")
    end)

    it("teleports players into shared dimension=0 interiors with 1500ms anti-loop cooldown", function()
        loadWorldMain()
        local ammu = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local enterMarker = findMarkerNear(ammu.enter.x, ammu.enter.y, ammu.enter.z - 1, 0, 2.5)
        local exitMarker = findMarkerNear(ammu.exit.x, ammu.exit.y, ammu.exit.z - 1, ammu.interior, 2.5)
        assert_not_nil(enterMarker)
        assert_not_nil(exitMarker)

        local p1 = mock.createPlayer("CJ", "SER_CJ", { pos = { ammu.enter.x, ammu.enter.y, ammu.enter.z } })
        triggerEvent("onMarkerHit", enterMarker, p1, true)
        assert_eq(getElementInterior(p1), ammu.interior)
        assert_eq(getElementDimension(p1), 0)

        -- Immediate hit on exit marker within 1500ms is ignored (anti-loop)
        triggerEvent("onMarkerHit", exitMarker, p1, true)
        assert_eq(getElementInterior(p1), ammu.interior)

        -- After 1500ms, exit works cleanly back to interior 0
        mock.advanceTime(1600)
        triggerEvent("onMarkerHit", exitMarker, p1, true)
        assert_eq(getElementInterior(p1), 0)
        assert_eq(getElementDimension(p1), 0)
    end)

    it("executes restaurant robbery end-to-end: start, completion, leave cancel, clerk kill, and cooldown", function()
        loadWorldMain()
        local burger = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls
        local cluckin = GtasaWorldData.INTERIORS_BY_ID.cluckinbell_ls
        local pizza = GtasaWorldData.INTERIORS_BY_ID.pizza_ls

        local started = {}
        addEventHandler("gtasa:onStoreRobberyStarted", root, function(player, storeId, storeType, x, y, z)
            table.insert(started, {
                player = player,
                storeId = storeId,
                storeType = storeType,
                x = x,
                y = y,
                z = z,
            })
        end)

        -- 1. Full restaurant robbery completion
        local p1 = mock.createPlayer("Robber1", "SER_R1", {
            money = 100,
            pos = { burger.counter.x, burger.counter.y, burger.counter.z },
            interior = burger.interior,
        })

        -- Unarmed rejected
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_eq(#started, 0)

        -- Equip pistol and aim
        giveWeapon(p1, 22, 50, true)
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_eq(#started, 1)
        assert_eq(started[1].player, p1)
        assert_eq(started[1].storeId, "burgershot_ls")
        assert_eq(started[1].storeType, "restaurant")
        assert_eq(getStoreRobberyState("burgershot_ls").state, "in_progress")

        mock.advanceTime(6000)
        local afterMoney = getPlayerMoney(p1)
        assert_true(afterMoney >= 350 and afterMoney <= 900, "Expected $250-$800 payout added to $100")
        assert_eq(getStoreRobberyState("burgershot_ls").state, "cooldown")

        -- Attempt during cooldown rejected
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_eq(#started, 1)

        -- 2. Leaving store before 6000ms cancels payout
        local p2 = mock.createPlayer("Robber2", "SER_R2", {
            money = 100,
            pos = { cluckin.counter.x, cluckin.counter.y, cluckin.counter.z },
            interior = cluckin.interior,
        })
        giveWeapon(p2, 22, 50, true)
        mock.triggerServerEvent(p2, "gtasa:world:aimAtClerk", resourceRoot, "cluckinbell_ls")
        assert_eq(getStoreRobberyState("cluckinbell_ls").state, "in_progress")

        -- Player exits exterior (interior 0) before 6s
        setElementInterior(p2, 0, cluckin.enter.x, cluckin.enter.y, cluckin.enter.z)
        mock.advanceTime(6000)
        assert_eq(getPlayerMoney(p2), 100, "Leaving store early must not pay")
        assert_eq(getStoreRobberyState("cluckinbell_ls").state, "idle")

        -- 3. Killing restaurant clerk pays reduced $100-$250 and enters cooldown
        local p3 = mock.createPlayer("Robber3", "SER_R3", {
            money = 100,
            pos = { pizza.counter.x, pizza.counter.y, pizza.counter.z },
            interior = pizza.interior,
        })
        giveWeapon(p3, 24, 30, true)
        mock.triggerServerEvent(p3, "gtasa:world:aimAtClerk", resourceRoot, "pizza_ls")
        assert_eq(getStoreRobberyState("pizza_ls").state, "in_progress")

        local pizzaClerk = findClerkPedForStore("pizza_ls")
        assert_not_nil(pizzaClerk)
        killPed(pizzaClerk, p3, 24)
        local p3Money = getPlayerMoney(p3)
        assert_true(p3Money >= 200 and p3Money <= 350, "Expected $100-$250 reduced payout on clerk kill")
        assert_eq(getStoreRobberyState("pizza_ls").state, "cooldown")
    end)

    it("executes Ammu-Nation combat robbery, 20s register claim, expiration, and quit cleanup", function()
        loadWorldMain()
        local ammuLs = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local ammuSf = GtasaWorldData.INTERIORS_BY_ID.ammu_sf
        local ammuLv = GtasaWorldData.INTERIORS_BY_ID.ammu_lv

        local started = {}
        addEventHandler("gtasa:onStoreRobberyStarted", root, function(player, storeId, storeType)
            table.insert(started, { player = player, storeId = storeId, storeType = storeType })
        end)

        -- 1. Ammu-Nation LS: combat -> kill clerk -> claim register within 20s
        local p1 = mock.createPlayer("Heist1", "SER_H1", {
            money = 0,
            pos = { ammuLs.counter.x, ammuLs.counter.y, ammuLs.counter.z },
            interior = ammuLs.interior,
        })
        giveWeapon(p1, 31, 100, true)
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "ammu_ls")
        assert_eq(#started, 1)
        assert_eq(started[1].storeType, "ammu_nation")
        assert_eq(getStoreRobberyState("ammu_ls").state, "clerk_combat")

        local clerkLs = findClerkPedForStore("ammu_ls")
        assert_not_nil(clerkLs)
        assert_eq(getPedWeapon(clerkLs, 3), 25, "Ammu-Nation clerk must hold shotgun (25)")

        killPed(clerkLs, p1, 31)
        assert_eq(getStoreRobberyState("ammu_ls").state, "register_open")

        mock.advanceTime(10000)
        mock.triggerServerEvent(p1, "gtasa:world:claimRegister", resourceRoot, "ammu_ls")
        local p1Money = getPlayerMoney(p1)
        assert_true(p1Money >= 600 and p1Money <= 1500, "Expected $600-$1500 Ammu-Nation register payout")
        assert_eq(getStoreRobberyState("ammu_ls").state, "cooldown")

        -- 2. Ammu-Nation SF: 20s expiration prevents claiming
        local p2 = mock.createPlayer("Heist2", "SER_H2", {
            money = 0,
            pos = { ammuSf.counter.x, ammuSf.counter.y, ammuSf.counter.z },
            interior = ammuSf.interior,
        })
        giveWeapon(p2, 31, 100, true)
        mock.triggerServerEvent(p2, "gtasa:world:aimAtClerk", resourceRoot, "ammu_sf")
        local clerkSf = findClerkPedForStore("ammu_sf")
        killPed(clerkSf, p2, 31)
        assert_eq(getStoreRobberyState("ammu_sf").state, "register_open")

        mock.advanceTime(21000)
        mock.triggerServerEvent(p2, "gtasa:world:claimRegister", resourceRoot, "ammu_sf")
        assert_eq(getPlayerMoney(p2), 0, "Expired register window must not pay")
        assert_eq(getStoreRobberyState("ammu_sf").state, "cooldown")

        -- 3. Player quit during robbery unlocks store immediately
        local p3 = mock.createPlayer("Quitter", "SER_Q", {
            money = 0,
            pos = { ammuLv.counter.x, ammuLv.counter.y, ammuLv.counter.z },
            interior = ammuLv.interior,
        })
        giveWeapon(p3, 25, 20, true)
        mock.triggerServerEvent(p3, "gtasa:world:aimAtClerk", resourceRoot, "ammu_lv")
        assert_eq(getStoreRobberyState("ammu_lv").state, "clerk_combat")

        triggerEvent("onPlayerQuit", p3, "Quit")
        assert_eq(getStoreRobberyState("ammu_lv").state, "idle", "Quit must release store robbery lock")
    end)

    it("handles onPlayerWasted (keep_weapons_on_wasted false/true) and triggerBustedRespawn", function()
        loadWorldMain()

        local wastedHandled = {}
        addEventHandler("gtasa:onPlayerWastedHandled", root, function(player)
            table.insert(wastedHandled, player)
        end)

        -- Wasted near SF with keep_weapons_on_wasted = false (default)
        local p1 = mock.createPlayer("Victim", "SER_V", {
            money = 40,
            pos = { -2600, 620, 14 },
            model = 105,
        })
        giveWeapon(p1, 24, 50, true)

        killPed(p1)
        assert_eq(#wastedHandled, 1)
        assert_eq(wastedHandled[1], p1)
        assert_eq(getPlayerMoney(p1), 0, "chargeFee caps at available balance (never negative)")
        assert_eq(getPedWeapon(p1, 2), 0, "Weapons removed when keep_weapons_on_wasted == false")

        mock.advanceTime(3100)
        local sx, sy = getElementPosition(p1)
        local sfHosp = GtasaWorldData.HOSPITALS[3]
        assert_near(sx, sfHosp.x, 1.0)
        assert_near(sy, sfHosp.y, 1.0)
        assert_eq(getElementModel(p1), 105)

        -- Dynamically enable keep_weapons_on_wasted via gtasa:onConfigChanged
        triggerEvent("gtasa:onConfigChanged", resourceRoot, "keep_weapons_on_wasted", true)
        setPlayerMoney(p1, 500)
        setElementPosition(p1, 1200, -1350, 14)
        giveWeapon(p1, 31, 120, true)

        killPed(p1)
        assert_eq(getPlayerMoney(p1), 400)
        assert_eq(getPedWeapon(p1, 5), 31, "Weapons kept when keep_weapons_on_wasted == true")

        mock.advanceTime(3100)
        local hx, hy = getElementPosition(p1)
        local lsHosp = GtasaWorldData.HOSPITALS[1]
        assert_near(hx, lsHosp.x, 1.0)
        assert_near(hy, lsHosp.y, 1.0)

        -- triggerBustedRespawn near LVPD
        setElementPosition(p1, 2250, 2400, 10)
        local veh = createVehicle(492, 2250, 2400, 10)
        warpPedIntoVehicle(p1, veh, 0)

        local bOk, pd, charged = triggerBustedRespawn(p1, 300)
        assert_true(bOk)
        assert_eq(pd.id, "lvpd_roca")
        assert_eq(charged, 300)
        assert_eq(getPlayerMoney(p1), 100)
        assert_eq(getPedWeapon(p1, 5), 0, "Busted always strips weapons")
        assert_false(getPedOccupiedVehicle(p1), "Busted removes player from vehicle")

        mock.advanceTime(3100)
        local bx, by = getElementPosition(p1)
        assert_near(bx, pd.x, 1.0)
        assert_near(by, pd.y, 1.0)

        -- Verify WASTED and BUSTED client overlays were emitted
        local cliEvents = mock.getClientEvents()
        local sawWasted, sawBusted = false, false
        for i = 1, #cliEvents do
            if cliEvents[i].name == "gtasa:world:showOverlay" then
                if cliEvents[i].args[1] == "WASTED" then
                    sawWasted = true
                elseif cliEvents[i].args[1] == "BUSTED" then
                    sawBusted = true
                end
            end
        end
        assert_true(sawWasted)
        assert_true(sawBusted)
    end)

    it("supports /salvar and whitelisted skin changes in safehouses plus config updates and parked respawn", function()
        local core = loadWorldMain()
        local sh = GtasaWorldData.INTERIORS_BY_ID.safehouse_ls

        local p1 = mock.createPlayer("HomeOwner", "SER_HO", {
            pos = { 0, 0, 5 },
            interior = 0,
            model = 0,
        })

        -- /salvar far from safehouse -> does not save
        mock.executeCommand(p1, "salvar")
        assert_eq(#core.saves, 0)

        -- Move inside safehouse -> /salvar succeeds
        setElementInterior(p1, sh.interior, sh.savePoint.x, sh.savePoint.y, sh.savePoint.z)
        mock.executeCommand(p1, "salvar")
        assert_eq(#core.saves, 1)

        -- Skin change: invalid skin rejected, valid whitelist skin accepted
        setElementPosition(p1, sh.wardrobe.x, sh.wardrobe.y, sh.wardrobe.z)
        mock.triggerServerEvent(p1, "gtasa:world:setSkin", resourceRoot, 999)
        assert_eq(getElementModel(p1), 0)

        mock.advanceTime(500)
        mock.triggerServerEvent(p1, "gtasa:world:setSkin", resourceRoot, 106)
        assert_eq(getElementModel(p1), 106)
        assert_eq(#core.saves, 2)

        -- Config change updates minute_duration_ms and friendly_fire in real time
        triggerEvent("gtasa:onConfigChanged", resourceRoot, "minute_duration_ms", 10000)
        assert_eq(getMinuteDuration(), 10000)

        -- F2: Without clientReady/onPlayerResourceStart, friendly_fire change must NOT broadcast syncConfig
        mock.clearClientEvents()
        triggerEvent("gtasa:onConfigChanged", resourceRoot, "friendly_fire", false)
        local preReadyEvents = mock.getClientEvents()
        for i = 1, #preReadyEvents do
            assert_true(
                preReadyEvents[i].name ~= "gtasa:world:syncConfig",
                "syncConfig must not be broadcast when readyPlayers is empty"
            )
        end

        -- After clientReady handshake, friendly_fire change syncs to ready player only
        mock.triggerServerEvent(p1, "gtasa:world:clientReady", resourceRoot)
        mock.clearClientEvents()
        triggerEvent("gtasa:onConfigChanged", resourceRoot, "friendly_fire", false)
        local cliEvents = mock.getClientEvents()
        local sawSyncCfg = false
        for i = 1, #cliEvents do
            if cliEvents[i].name == "gtasa:world:syncConfig"
                and cliEvents[i].target == p1
                and cliEvents[i].args[1].friendly_fire == false then
                sawSyncCfg = true
            end
        end
        assert_true(sawSyncCfg)

        -- Parked vehicles spawned and respawn on explode
        local initialVehs = getElementsByType("vehicle")
        assert_true(#initialVehs >= #GtasaWorldData.PARKED_VEHICLES)
        local parkedVeh = initialVehs[1]
        local origModel = getElementModel(parkedVeh)
        local origX, origY = getElementPosition(parkedVeh)

        triggerEvent("onVehicleExplode", parkedVeh)
        mock.advanceTime(16000)

        local foundRespawned = false
        local afterVehs = getElementsByType("vehicle")
        for i = 1, #afterVehs do
            local v = afterVehs[i]
            if getElementModel(v) == origModel and getElementHealth(v) == 1000 then
                local vx, vy = getElementPosition(v)
                if math.abs(vx - origX) < 1.0 and math.abs(vy - origY) < 1.0 then
                    foundRespawned = true
                end
            end
        end
        assert_true(foundRespawned, "Exploded parked vehicle must respawn cleanly")
    end)

    it("resolves shared room storeId and respawns at exterior city hospital when dying inside an interior", function()
        loadWorldMain()
        local ammuSf = GtasaWorldData.INTERIORS_BY_ID.ammu_sf
        local burgerSf = GtasaWorldData.INTERIORS_BY_ID.burgershot_sf

        -- Enter SF Burger Shot (shares physical interior 10 with burgershot_ls)
        local enterBurgerSf = findMarkerNear(burgerSf.enter.x, burgerSf.enter.y, burgerSf.enter.z - 1, 0, 2.5)
        assert_not_nil(enterBurgerSf)

        local started = {}
        addEventHandler("gtasa:onStoreRobberyStarted", root, function(_pl, storeId, _stType, x, y)
            table.insert(started, { storeId = storeId, x = x, y = y })
        end)

        local p1 = mock.createPlayer("SFVisitor", "SER_SFV", {
            money = 200,
            pos = { burgerSf.enter.x, burgerSf.enter.y, burgerSf.enter.z },
        })
        triggerEvent("onMarkerHit", enterBurgerSf, p1, true)
        assert_eq(getElementInterior(p1), burgerSf.interior)
        setElementPosition(p1, burgerSf.counter.x, burgerSf.counter.y, burgerSf.counter.z)
        giveWeapon(p1, 22, 50, true)

        -- Even though clerk elementData holds primary "burgershot_ls", server resolves to entered "burgershot_sf"
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_eq(#started, 1)
        assert_eq(started[1].storeId, "burgershot_sf")
        assert_near(started[1].x, burgerSf.enter.x, 1.0)
        assert_near(started[1].y, burgerSf.enter.y, 1.0)

        -- Enter SF Ammu-Nation and die inside -> must respawn at SF Medical Center (not LS)
        local p2 = mock.createPlayer("SFVictim", "SER_SFVIC", {
            money = 200,
            pos = { ammuSf.enter.x, ammuSf.enter.y, ammuSf.enter.z },
        })
        local enterAmmuSf = findMarkerNear(ammuSf.enter.x, ammuSf.enter.y, ammuSf.enter.z - 1, 0, 2.5)
        assert_not_nil(enterAmmuSf)
        triggerEvent("onMarkerHit", enterAmmuSf, p2, true)
        assert_eq(getElementInterior(p2), ammuSf.interior)

        killPed(p2)
        mock.advanceTime(3100)
        local rx, ry = getElementPosition(p2)
        local sfHosp = GtasaWorldData.HOSPITALS[3]
        assert_near(rx, sfHosp.x, 1.0)
        assert_near(ry, sfHosp.y, 1.0)
        assert_eq(getElementInterior(p2), 0)
    end)

    it("[M1/M2] requires real firearms (22..38) and triggers Ammu-Nation combat on non-fatal shot", function()
        loadWorldMain()
        local burger = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls
        local ammuLs = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local ammuSf = GtasaWorldData.INTERIORS_BY_ID.ammu_sf

        local started = {}
        addEventHandler("gtasa:onStoreRobberyStarted", root, function(player, storeId, storeType)
            table.insert(started, { player = player, storeId = storeId, storeType = storeType })
        end)

        -- M1: Non-firearms (1=brass knuckles, 14=flowers, 46=parachute) rejected
        local p1 = mock.createPlayer("FlowerBoy", "SER_M1", {
            pos = { burger.counter.x, burger.counter.y, burger.counter.z },
            interior = burger.interior,
        })
        local nonFirearms = { 1, 14, 46 }
        for i = 1, #nonFirearms do
            takeAllWeapons(p1)
            giveWeapon(p1, nonFirearms[i], 1, true)
            mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
            assert_eq(#started, 0, "Non-firearm " .. tostring(nonFirearms[i]) .. " must not start robbery")
            assert_eq(getStoreRobberyState("burgershot_ls").state, "idle")
        end

        -- Pistol (22) accepted
        takeAllWeapons(p1)
        giveWeapon(p1, 22, 50, true)
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_eq(#started, 1)
        assert_eq(getStoreRobberyState("burgershot_ls").state, "in_progress")

        -- M2: Non-fatal shot at Ammu-Nation clerk triggers clerk_combat (remote gtasa:world:shotClerk)
        local p2 = mock.createPlayer("Shooter", "SER_M2", {
            pos = { ammuLs.counter.x, ammuLs.counter.y, ammuLs.counter.z },
            interior = ammuLs.interior,
        })
        -- Flowers rejected for shotClerk too
        giveWeapon(p2, 14, 1, true)
        mock.triggerServerEvent(p2, "gtasa:world:shotClerk", resourceRoot, "ammu_ls")
        assert_eq(getStoreRobberyState("ammu_ls").state, "idle")

        -- Shotgun (25) triggers clerk_combat without killing clerk
        takeAllWeapons(p2)
        giveWeapon(p2, 25, 20, true)
        mock.clearClientEvents()
        mock.triggerServerEvent(p2, "gtasa:world:shotClerk", resourceRoot, "ammu_ls")
        local clerkLs = findClerkPedForStore("ammu_ls")
        assert_false(isPedDead(clerkLs))
        assert_eq(getStoreRobberyState("ammu_ls").state, "clerk_combat")
        assert_eq(#started, 2)
        assert_eq(started[2].storeId, "ammu_ls")
        assert_eq(started[2].storeType, "ammu_nation")

        local sawCombat = false
        local cliEvents = mock.getClientEvents()
        for i = 1, #cliEvents do
            if cliEvents[i].name == "gtasa:world:clerkCombat" and cliEvents[i].args[3] == true then
                sawCombat = true
            end
        end
        assert_true(sawCombat)

        -- Also verify server-side onPedDamage non-fatal hit on Ammu-Nation SF clerk
        local p3 = mock.createPlayer("Damager", "SER_M2B", {
            pos = { ammuSf.counter.x, ammuSf.counter.y, ammuSf.counter.z },
            interior = ammuSf.interior,
        })
        local clerkSf = findClerkPedForStore("ammu_sf")
        giveWeapon(p3, 22, 30, true)
        triggerEvent("onPedDamage", clerkSf, p3, 22, 3, 15)
        assert_eq(getStoreRobberyState("ammu_sf").state, "clerk_combat")
        assert_eq(#started, 3)
        assert_eq(started[3].storeId, "ammu_sf")
    end)

    it("[M3/M4] throttles remote handlers (500ms), skips same-skin saves, and syncs config on clientReady", function()
        local core = loadWorldMain()
        local ammu = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local burger = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls
        local sh = GtasaWorldData.INTERIORS_BY_ID.safehouse_ls

        -- M4: onPlayerJoin must NOT emit syncConfig prematurely; clientReady / onPlayerResourceStart must
        mock.clearClientEvents()
        local joiner = mock.createPlayer("Joiner", "SER_J", {
            money = 2000,
            pos = { ammu.counter.x, ammu.counter.y, ammu.counter.z },
            interior = ammu.interior,
            model = 0,
        })
        triggerEvent("onPlayerJoin", joiner)
        local joinEvts = mock.getClientEvents()
        for i = 1, #joinEvts do
            assert_true(joinEvts[i].name ~= "gtasa:world:syncConfig", "onPlayerJoin must not emit syncConfig")
        end

        mock.triggerServerEvent(joiner, "gtasa:world:clientReady", resourceRoot)
        local readyEvts = mock.getClientEvents()
        local sawSync = false
        for i = 1, #readyEvts do
            if readyEvts[i].name == "gtasa:world:syncConfig" and readyEvts[i].target == joiner then
                sawSync = true
                assert_eq(readyEvts[i].args[1].friendly_fire, true)
            end
        end
        assert_true(sawSync, "clientReady must emit syncConfig only to client")

        mock.clearClientEvents()
        local joiner2 = mock.createPlayer("Joiner2", "SER_J2")
        triggerEvent("onPlayerResourceStart", joiner2, resource)
        local resEvts = mock.getClientEvents()
        local sawResSync = false
        for i = 1, #resEvts do
            if resEvts[i].name == "gtasa:world:syncConfig" and resEvts[i].target == joiner2 then
                sawResSync = true
            end
        end
        assert_true(sawResSync, "onPlayerResourceStart for this resource must emit syncConfig")

        -- M3: buyAmmu 500ms rate-limit per player/event (2nd call in same tick blocked)
        mock.triggerServerEvent(joiner, "gtasa:world:buyAmmu", resourceRoot, "pistol_9mm", "ammu_ls")
        assert_eq(getPlayerMoney(joiner), 1800)
        assert_eq(#core.saves, 1)

        mock.triggerServerEvent(joiner, "gtasa:world:buyAmmu", resourceRoot, "armor", "ammu_ls")
        assert_eq(getPlayerMoney(joiner), 1800, "2nd buyAmmu in same tick must be throttled")
        assert_eq(getPedArmor(joiner), 0)
        assert_eq(#core.saves, 1)

        -- Different event (buyFood) is tracked separately and throttled independently
        setElementInterior(joiner, burger.interior, burger.counter.x, burger.counter.y, burger.counter.z)
        setElementHealth(joiner, 50)
        mock.triggerServerEvent(joiner, "gtasa:world:buyFood", resourceRoot, "small_meal", "burgershot_ls")
        assert_eq(getPlayerMoney(joiner), 1795)
        assert_eq(getElementHealth(joiner), 75)
        assert_eq(#core.saves, 2)

        mock.triggerServerEvent(joiner, "gtasa:world:buyFood", resourceRoot, "small_meal", "burgershot_ls")
        assert_eq(getPlayerMoney(joiner), 1795, "2nd buyFood in same tick must be throttled")
        assert_eq(getElementHealth(joiner), 75)

        -- After 500ms, buyAmmu succeeds again
        mock.advanceTime(500)
        setElementInterior(joiner, ammu.interior, ammu.counter.x, ammu.counter.y, ammu.counter.z)
        mock.triggerServerEvent(joiner, "gtasa:world:buyAmmu", resourceRoot, "armor", "ammu_ls")
        assert_eq(getPlayerMoney(joiner), 1395)
        assert_eq(getPedArmor(joiner), 100)
        assert_eq(#core.saves, 3)

        -- M3: setSkin ignores same skin without SQLite save, and throttles 2nd call in same tick
        setElementInterior(joiner, sh.interior, sh.wardrobe.x, sh.wardrobe.y, sh.wardrobe.z)
        mock.triggerServerEvent(joiner, "gtasa:world:setSkin", resourceRoot, 0)
        assert_eq(getElementModel(joiner), 0)
        assert_eq(#core.saves, 3, "Same skin must not trigger savePlayerProfile")

        mock.advanceTime(500)
        mock.triggerServerEvent(joiner, "gtasa:world:setSkin", resourceRoot, 106)
        assert_eq(getElementModel(joiner), 106)
        assert_eq(#core.saves, 4)

        mock.triggerServerEvent(joiner, "gtasa:world:setSkin", resourceRoot, 107)
        assert_eq(getElementModel(joiner), 106, "2nd setSkin in same tick must be throttled")
        assert_eq(#core.saves, 4)
    end)

    it("[M5/M6] expires clerk_combat after 60s, cancels on interior exit, and lets coop partner loot", function()
        loadWorldMain()
        local ammuLs = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local ammuSf = GtasaWorldData.INTERIORS_BY_ID.ammu_sf

        local p1 = mock.createPlayer("RobberA", "SER_M5A", {
            money = 0,
            pos = { ammuLs.counter.x, ammuLs.counter.y, ammuLs.counter.z },
            interior = ammuLs.interior,
        })
        local p2 = mock.createPlayer("PartnerB", "SER_M5B", {
            money = 0,
            pos = { ammuLs.counter.x + 1.0, ammuLs.counter.y, ammuLs.counter.z },
            interior = ammuLs.interior,
        })

        -- M5: Start clerk_combat, notify p2 on already_in_progress, and expire after 60s
        giveWeapon(p1, 22, 50, true)
        giveWeapon(p2, 22, 50, true)
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "ammu_ls")
        assert_eq(getStoreRobberyState("ammu_ls").state, "clerk_combat")

        mock.clearClientEvents()
        mock.triggerServerEvent(p2, "gtasa:world:aimAtClerk", resourceRoot, "ammu_ls")
        local sawBusyNotify = false
        local busyEvts = mock.getClientEvents()
        for i = 1, #busyEvts do
            if busyEvts[i].name == "gtasa:world:notify" and busyEvts[i].target == p2 then
                sawBusyNotify = true
            end
        end
        assert_true(sawBusyNotify, "Player aiming during active robbery must be notified")

        mock.clearClientEvents()
        mock.advanceTime(60000)
        assert_eq(getStoreRobberyState("ammu_ls").state, "idle", "clerk_combat must expire after 60s")
        local sawCombatStop = false
        local expEvts = mock.getClientEvents()
        for i = 1, #expEvts do
            if expEvts[i].name == "gtasa:world:clerkCombat" and expEvts[i].args[3] == false then
                sawCombatStop = true
            end
        end
        assert_true(sawCombatStop, "Expired combat must stop client clerkCombat")

        -- M5: Leaving store interior without exit marker cancels clerk_combat
        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "ammu_ls")
        assert_eq(getStoreRobberyState("ammu_ls").state, "clerk_combat")
        setElementInterior(p1, 0, ammuLs.enter.x, ammuLs.enter.y, ammuLs.enter.z)
        mock.advanceTime(1500)
        assert_eq(getStoreRobberyState("ammu_ls").state, "idle", "Leaving interior must cancel clerk_combat")

        -- M6: Coop partner in Ammu-Nation SF receives register_open and can loot
        setElementInterior(p1, ammuSf.interior, ammuSf.counter.x, ammuSf.counter.y, ammuSf.counter.z)
        setElementInterior(p2, ammuSf.interior, ammuSf.counter.x + 1.0, ammuSf.counter.y, ammuSf.counter.z)
        local p3 = mock.createPlayer("LatePartner", "SER_M6C", {
            money = 0,
            pos = { ammuSf.counter.x, ammuSf.counter.y, ammuSf.counter.z },
            interior = 0,
        })

        mock.triggerServerEvent(p1, "gtasa:world:aimAtClerk", resourceRoot, "ammu_sf")
        assert_eq(getStoreRobberyState("ammu_sf").state, "clerk_combat")

        mock.clearClientEvents()
        local clerkSf = findClerkPedForStore("ammu_sf")
        killPed(clerkSf, p1, 22)
        assert_eq(getStoreRobberyState("ammu_sf").state, "register_open")

        local p1Reg, p2Reg = false, false
        local regEvts = mock.getClientEvents()
        for i = 1, #regEvts do
            if regEvts[i].name == "gtasa:world:robberyUpdate" and regEvts[i].args[1].state == "register_open" then
                if regEvts[i].target == p1 then
                    p1Reg = true
                elseif regEvts[i].target == p2 then
                    p2Reg = true
                end
            end
        end
        assert_true(p1Reg, "Killer must receive register_open robberyUpdate")
        assert_true(p2Reg, "Coop partner in interior must receive register_open robberyUpdate")

        -- Player hitting counter marker while register_open also receives robberyUpdate
        local sfCounter = findMarkerNear(ammuSf.counter.x, ammuSf.counter.y, ammuSf.counter.z - 1, ammuSf.interior, 2.5)
        assert_not_nil(sfCounter)
        setElementInterior(p3, ammuSf.interior, ammuSf.counter.x, ammuSf.counter.y, ammuSf.counter.z)
        mock.clearClientEvents()
        triggerEvent("onMarkerHit", sfCounter, p3, true)
        local p3Reg = false
        local hitEvts = mock.getClientEvents()
        for i = 1, #hitEvts do
            if hitEvts[i].name == "gtasa:world:robberyUpdate" and hitEvts[i].target == p3 then
                local payload = hitEvts[i].args[1]
                if payload.state == "register_open" and payload.storeId == "ammu_sf" and payload.windowMs > 0 then
                    p3Reg = true
                end
            end
        end
        assert_true(p3Reg, "Player hitting counter marker during register_open must receive robberyUpdate")

        -- Coop partner (p2) claims the register instead of killer (p1)
        mock.triggerServerEvent(p2, "gtasa:world:claimRegister", resourceRoot, "ammu_sf")
        local p2Money = getPlayerMoney(p2)
        assert_true(p2Money >= 600 and p2Money <= 1500, "Coop partner must receive $600-$1500 register payout")
        assert_eq(getPlayerMoney(p1), 0)
        assert_eq(getStoreRobberyState("ammu_sf").state, "cooldown")
    end)

    it("[F1] silences already_in_progress for same robber and throttles onPedDamage", function()
        loadWorldMain()
        local ammuLs = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local clerkLs = findClerkPedForStore("ammu_ls")
        assert_not_nil(clerkLs)

        local robber = mock.createPlayer("RobberF1", "SER_F1A", {
            pos = { ammuLs.counter.x, ammuLs.counter.y, ammuLs.counter.z },
            interior = ammuLs.interior,
        })
        local bystander = mock.createPlayer("BystanderF1", "SER_F1B", {
            pos = { ammuLs.counter.x + 1.0, ammuLs.counter.y, ammuLs.counter.z },
            interior = ammuLs.interior,
        })

        giveWeapon(robber, 25, 30, true)
        giveWeapon(bystander, 22, 30, true)

        -- shotClerk starts combat, then onPedDamage in same Ammu-Nation must NOT warn robber
        mock.triggerServerEvent(robber, "gtasa:world:shotClerk", resourceRoot, "ammu_ls")
        assert_eq(getStoreRobberyState("ammu_ls").state, "clerk_combat")

        mock.clearClientEvents()
        triggerEvent("onPedDamage", clerkLs, robber, 25, 3, 15)
        mock.advanceTime(500)
        triggerEvent("onPedDamage", clerkLs, robber, 25, 3, 15)

        local robberEvts = mock.getClientEvents()
        for i = 1, #robberEvts do
            if robberEvts[i].name == "gtasa:world:notify" and robberEvts[i].target == robber then
                error("Same robber must not receive already_in_progress warning on shotClerk + onPedDamage")
            end
        end

        -- Another player hitting the clerk DOES get notified, and onPedDamage is rate-limited (500ms)
        mock.clearClientEvents()
        triggerEvent("onPedDamage", clerkLs, bystander, 22, 3, 10)
        triggerEvent("onPedDamage", clerkLs, bystander, 22, 3, 10)
        local countBefore = 0
        local byEvts1 = mock.getClientEvents()
        for i = 1, #byEvts1 do
            if byEvts1[i].name == "gtasa:world:notify" and byEvts1[i].target == bystander then
                countBefore = countBefore + 1
            end
        end
        assert_eq(countBefore, 1, "2nd onPedDamage in same tick must be throttled")

        mock.advanceTime(500)
        triggerEvent("onPedDamage", clerkLs, bystander, 22, 3, 10)
        local countAfter = 0
        local byEvts2 = mock.getClientEvents()
        for i = 1, #byEvts2 do
            if byEvts2[i].name == "gtasa:world:notify" and byEvts2[i].target == bystander then
                countAfter = countAfter + 1
            end
        end
        assert_eq(countAfter, 2, "onPedDamage after 500ms must notify other player")
    end)

    it("opens all Pay 'n' Spray garages via setGarageOpen and enforces CJ-only clothing stores", function()
        loadWorldMain()

        -- Every Pay 'n' Spray garage door must be physically open on world init
        for i = 1, #GtasaWorldData.PAY_N_SPRAYS do
            local pns = GtasaWorldData.PAY_N_SPRAYS[i]
            assert_not_nil(pns.garageId)
            assert_true(isGarageOpen(pns.garageId), "Expected garage open: " .. tostring(pns.id))
        end

        -- Clothing store Binco (LS) exists with shared interior 15
        local binco = GtasaWorldData.INTERIORS_BY_ID.binco_ls
        assert_not_nil(binco)
        assert_eq(binco.category, "clothes")
        assert_eq(binco.interior, 15)

        -- Non-CJ skin (105) is rejected when trying to buy CJ clothes
        local p1 = mock.createPlayer("Shopper", "SER_SHOP", {
            money = 500,
            model = 105,
            pos = { binco.counter.x, binco.counter.y, binco.counter.z },
            interior = binco.interior,
        })
        mock.triggerServerEvent(p1, "gtasa:world:buyClothes", resourceRoot, "shirt_grove_green", "binco_ls")
        assert_eq(getPlayerMoney(p1), 500)
        local texDenied = getPedClothes(p1, 0)
        assert_false(texDenied)

        -- Switching to CJ via store menu sets model to 0
        mock.advanceTime(600)
        mock.triggerServerEvent(p1, "gtasa:world:buyClothes", resourceRoot, "switch_cj", "binco_ls")
        assert_eq(getElementModel(p1), 0)

        -- Now as CJ (skin 0), buying clothes deducts $40 and equips slot 0
        mock.advanceTime(600)
        mock.triggerServerEvent(p1, "gtasa:world:buyClothes", resourceRoot, "shirt_grove_green", "binco_ls")
        assert_eq(getPlayerMoney(p1), 460)
        local tex0, mod0 = getPedClothes(p1, 0)
        assert_eq(tex0, "tex_0_12")
        assert_eq(mod0, "mod_0_12")
    end)

    it("[Bloco D] freezes hands-up once, resets anim on kill, and emits clerkScream by int+dim", function()
        loadWorldMain()
        local burger = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls
        local ammu = GtasaWorldData.INTERIORS_BY_ID.ammu_ls

        local robber = mock.createPlayer("RobberD", "SER_D1", {
            pos = { burger.counter.x, burger.counter.y, burger.counter.z },
            interior = burger.interior,
            dimension = 0,
        })
        local partner = mock.createPlayer("PartnerD", "SER_D2", {
            pos = { burger.counter.x + 1.0, burger.counter.y, burger.counter.z },
            interior = burger.interior,
            dimension = 0,
        })
        local otherDim = mock.createPlayer("OtherDim", "SER_D3", {
            pos = { burger.counter.x, burger.counter.y, burger.counter.z },
            interior = burger.interior,
            dimension = 1,
        })
        local outside = mock.createPlayer("Outside", "SER_D4", {
            pos = { burger.enter.x, burger.enter.y, burger.enter.z },
            interior = 0,
            dimension = 0,
        })

        giveWeapon(robber, 22, 50, true)
        mock.clearClientEvents()
        mock.triggerServerEvent(robber, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")

        local clerk = findClerkPedForStore("burgershot_ls")
        assert_not_nil(clerk)
        assert_not_nil(clerk.animation)
        assert_eq(clerk.animation.block, "ROB_BANK")
        assert_eq(clerk.animation.anim, "SHP_HandsUp_Scr")
        assert_false(clerk.animation.loop, "Hands-up animation must not loop")
        assert_true(clerk.animation.freezeLastFrame, "Hands-up animation must freeze last frame")

        local screams = {}
        local cliEvents = mock.getClientEvents()
        for i = 1, #cliEvents do
            if cliEvents[i].name == "gtasa:world:clerkScream" then
                screams[cliEvents[i].target] = cliEvents[i].args
            end
        end
        assert_not_nil(screams[robber], "Robber must receive clerkScream")
        assert_not_nil(screams[partner], "Same-int/dim partner must receive clerkScream")
        assert_false(screams[otherDim] ~= nil, "Different dimension must not receive clerkScream")
        assert_false(screams[outside] ~= nil, "Different interior must not receive clerkScream")
        assert_eq(screams[robber][1], clerk)
        assert_eq(screams[robber][2], "burgershot_ls")
        assert_eq(screams[robber][3], burger.interior)
        assert_eq(screams[robber][4], 0)
        assert_eq(screams[robber][5], burger.clerk.skin)
        assert_eq(screams[robber][6], "surrender")

        -- Killing clerk while frozen clears animation so corpse falls naturally
        killPed(clerk, robber, 22)
        assert_false(clerk.animation ~= nil, "handlePedWasted must clear frozen clerk animation")

        -- Ammu-Nation combat also emits clerkScream with mode='combat'
        local ammuRobber = mock.createPlayer("AmmuRob", "SER_D5", {
            pos = { ammu.counter.x, ammu.counter.y, ammu.counter.z },
            interior = ammu.interior,
            dimension = 0,
        })
        giveWeapon(ammuRobber, 25, 20, true)
        mock.clearClientEvents()
        mock.triggerServerEvent(ammuRobber, "gtasa:world:aimAtClerk", resourceRoot, "ammu_ls")

        local ammuClerk = findClerkPedForStore("ammu_ls")
        local ammuScream = nil
        local ammuEvts = mock.getClientEvents()
        for i = 1, #ammuEvts do
            if ammuEvts[i].name == "gtasa:world:clerkScream" and ammuEvts[i].target == ammuRobber then
                ammuScream = ammuEvts[i].args
            end
        end
        assert_not_nil(ammuScream, "Ammu-Nation combat must emit clerkScream")
        assert_eq(ammuScream[1], ammuClerk)
        assert_eq(ammuScream[2], "ammu_ls")
        assert_eq(ammuScream[5], 179)
        assert_eq(ammuScream[6], "combat")
    end)

    it("[Bloco D] broadcasts clerkScream to coop peer entering via aliased store (burgershot_sf)", function()
        loadWorldMain()
        local burgerLs = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls
        local burgerSf = GtasaWorldData.INTERIORS_BY_ID.burgershot_sf
        assert_not_nil(burgerLs)
        assert_not_nil(burgerSf)

        local lsEnter = findMarkerNear(burgerLs.enter.x, burgerLs.enter.y, burgerLs.enter.z - 1.0, 0, 0.5)
        local sfEnter = findMarkerNear(burgerSf.enter.x, burgerSf.enter.y, burgerSf.enter.z - 1.0, 0, 0.5)
        assert_not_nil(lsEnter)
        assert_not_nil(sfEnter)

        local playerA = mock.createPlayer("AliasRobber", "SER_DAL1", {
            pos = { burgerLs.enter.x, burgerLs.enter.y, burgerLs.enter.z },
            interior = 0,
            dimension = 0,
        })
        local playerB = mock.createPlayer("AliasFriend", "SER_DAL2", {
            pos = { burgerSf.enter.x, burgerSf.enter.y, burgerSf.enter.z },
            interior = 0,
            dimension = 0,
        })
        local playerC = mock.createPlayer("OutsideC", "SER_DAL3", {
            pos = { burgerLs.enter.x + 5.0, burgerLs.enter.y, burgerLs.enter.z },
            interior = 0,
            dimension = 0,
        })

        triggerEvent("onMarkerHit", lsEnter, playerA, true)
        triggerEvent("onMarkerHit", sfEnter, playerB, true)
        assert_eq(getElementInterior(playerA), burgerLs.interior)
        assert_eq(getElementInterior(playerB), burgerSf.interior)
        assert_eq(getElementDimension(playerA), burgerLs.dimension or 0)
        assert_eq(getElementDimension(playerB), burgerSf.dimension or 0)

        setElementPosition(playerA, burgerLs.counter.x, burgerLs.counter.y, burgerLs.counter.z)
        giveWeapon(playerA, 22, 50, true)
        mock.clearClientEvents()
        mock.triggerServerEvent(playerA, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")

        local screams = {}
        local cliEvents = mock.getClientEvents()
        for i = 1, #cliEvents do
            if cliEvents[i].name == "gtasa:world:clerkScream" then
                screams[cliEvents[i].target] = cliEvents[i].args
            end
        end
        assert_not_nil(screams[playerA], "Robber entering via burgershot_ls must receive clerkScream")
        assert_not_nil(screams[playerB], "Coop peer entering via burgershot_sf must receive clerkScream")
        assert_false(screams[playerC] ~= nil, "Player C in interior 0 must not receive clerkScream")
    end)

    it("[Bloco D] clears clerk hands-up animation on surrender cancel (exit, dist > 15m, quit, wasted)", function()
        loadWorldMain()

        -- 1) Cancel by leaving interior to 0 before timer expires
        local burger = GtasaWorldData.INTERIORS_BY_ID.burgershot_ls
        local clerkBurger = findClerkPedForStore("burgershot_ls")
        assert_not_nil(clerkBurger)
        local rExit = mock.createPlayer("RobExit", "SER_DC1", {
            pos = { burger.counter.x, burger.counter.y, burger.counter.z },
            interior = burger.interior,
            dimension = 0,
        })
        giveWeapon(rExit, 22, 30, true)
        mock.triggerServerEvent(rExit, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_not_nil(clerkBurger.animation)

        setElementInterior(rExit, 0, burger.enter.x, burger.enter.y, burger.enter.z)
        mock.advanceTime(GtasaRobberyLogic.RESTAURANT_DURATION_MS + 100)
        assert_eq(clerkBurger.animation, nil, "Exiting interior must clear clerk hands-up animation")

        -- 2) Cancel by moving > 15m away from counter before timer expires
        local cluck = GtasaWorldData.INTERIORS_BY_ID.cluckinbell_ls
        local clerkCluck = findClerkPedForStore("cluckinbell_ls")
        assert_not_nil(clerkCluck)
        local rDist = mock.createPlayer("RobDist", "SER_DC2", {
            pos = { cluck.counter.x, cluck.counter.y, cluck.counter.z },
            interior = cluck.interior,
            dimension = 0,
        })
        giveWeapon(rDist, 22, 30, true)
        mock.triggerServerEvent(rDist, "gtasa:world:aimAtClerk", resourceRoot, "cluckinbell_ls")
        assert_not_nil(clerkCluck.animation)

        setElementPosition(rDist, cluck.counter.x + 20.0, cluck.counter.y, cluck.counter.z)
        mock.advanceTime(GtasaRobberyLogic.RESTAURANT_DURATION_MS + 100)
        assert_eq(clerkCluck.animation, nil, "Moving > 15m from counter must clear clerk hands-up animation")

        -- 3) Cancel via onPlayerQuit (cancelPlayerRobberies)
        local pizza = GtasaWorldData.INTERIORS_BY_ID.pizza_ls
        local clerkPizza = findClerkPedForStore("pizza_ls")
        assert_not_nil(clerkPizza)
        local rQuit = mock.createPlayer("RobQuit", "SER_DC3", {
            pos = { pizza.counter.x, pizza.counter.y, pizza.counter.z },
            interior = pizza.interior,
            dimension = 0,
        })
        giveWeapon(rQuit, 22, 30, true)
        mock.triggerServerEvent(rQuit, "gtasa:world:aimAtClerk", resourceRoot, "pizza_ls")
        assert_not_nil(clerkPizza.animation)

        triggerEvent("onPlayerQuit", rQuit)
        assert_eq(clerkPizza.animation, nil, "onPlayerQuit must clear clerk hands-up animation")

        -- 4) Cancel via onPlayerWasted (cancelPlayerRobberies)
        local rWasted = mock.createPlayer("RobWasted", "SER_DC4", {
            pos = { burger.counter.x, burger.counter.y, burger.counter.z },
            interior = burger.interior,
            dimension = 0,
        })
        giveWeapon(rWasted, 22, 30, true)
        mock.triggerServerEvent(rWasted, "gtasa:world:aimAtClerk", resourceRoot, "burgershot_ls")
        assert_not_nil(clerkBurger.animation)

        triggerEvent("onPlayerWasted", rWasted)
        assert_eq(clerkBurger.animation, nil, "onPlayerWasted must clear clerk hands-up animation")
    end)

    it("[Bloco G] creates and cleans up stunt site blips (icon 53) and exports 52+ POIs", function()
        loadWorldMain()

        assert_not_nil(GtasaWorldData.STUNT_SITES)
        assert_eq(#GtasaWorldData.STUNT_SITES, 3)
        assert_not_nil(GtasaWorldData.STUNT_LOD_MODELS)
        assert_eq(#GtasaWorldData.STUNT_LOD_MODELS, 10)

        local forbiddenGlobalLod = { [8661] = true, [3458] = true, [8558] = true, [8838] = true }
        for i = 1, #GtasaWorldData.STUNT_LOD_MODELS do
            assert_false(
                forbiddenGlobalLod[GtasaWorldData.STUNT_LOD_MODELS[i]] == true,
                "Must not boost LOD of LV Strip models"
            )
        end

        local blips = getElementsByType("blip")
        local stuntBlips = {}
        for i = 1, #blips do
            if blips[i].icon == 53 then
                table.insert(stuntBlips, blips[i])
            end
        end
        assert_eq(#stuntBlips, 3, "Expected 3 stunt blips with icon 53")

        triggerEvent("onResourceStop", resourceRoot, resource)
        for i = 1, #stuntBlips do
            assert_false(isElement(stuntBlips[i]), "Stunt blips must be destroyed on resource stop")
        end

        -- Shared export getWorldMapPOIs()
        assert_eq(type(getWorldMapPOIs), "function")
        assert_eq(GtasaWorldData.getWorldMapPOIs, getWorldMapPOIs)
        local pois = getWorldMapPOIs()
        local expectedTotal = #GtasaWorldData.PAY_N_SPRAYS
            + #GtasaWorldData.INTERIORS
            + #GtasaWorldData.HOSPITALS
            + #GtasaWorldData.POLICE_STATIONS
            + #GtasaWorldData.STUNT_SITES
        assert_eq(#pois, expectedTotal)
        assert_true(#pois >= 52)

        local byCat = {}
        for i = 1, #pois do
            local p = pois[i]
            assert_not_nil(p.id)
            assert_not_nil(p.name)
            assert_not_nil(p.category)
            assert_eq(type(p.x), "number")
            assert_eq(type(p.y), "number")
            assert_eq(type(p.z), "number")
            byCat[p.category] = (byCat[p.category] or 0) + 1
        end
        assert_eq(byCat.pay_n_spray, 7)
        assert_eq(byCat.ammu_nation, 9)
        assert_true(byCat.clothes >= 14)
        assert_eq(byCat.restaurant, 5)
        assert_eq(byCat.safehouse, 3)
        assert_eq(byCat.hospital, 6)
        assert_eq(byCat.police_station, 5)
        assert_eq(byCat.stunt, 3)
    end)

    it("[R1] emits gtasa:world:closeMenu on counter/wardrobe marker leave and interior exit", function()
        loadWorldMain()
        local ammu = GtasaWorldData.INTERIORS_BY_ID.ammu_ls
        local binco = GtasaWorldData.INTERIORS_BY_ID.binco_ls
        local sh = GtasaWorldData.INTERIORS_BY_ID.safehouse_ls

        local ammuEnter = findMarkerNear(ammu.enter.x, ammu.enter.y, ammu.enter.z - 1, 0, 2.5)
        local ammuExit = findMarkerNear(ammu.exit.x, ammu.exit.y, ammu.exit.z - 1, ammu.interior, 2.5)
        local ammuCounter = findMarkerNear(ammu.counter.x, ammu.counter.y, ammu.counter.z - 1, ammu.interior, 2.5)
        local bincoCounter = findMarkerNear(binco.counter.x, binco.counter.y, binco.counter.z - 1, binco.interior, 2.5)
        local shWardrobe = findMarkerNear(sh.wardrobe.x, sh.wardrobe.y, sh.wardrobe.z - 1, sh.interior, 2.5)
        assert_not_nil(ammuEnter)
        assert_not_nil(ammuExit)
        assert_not_nil(ammuCounter)
        assert_not_nil(bincoCounter)
        assert_not_nil(shWardrobe)

        local function hasCloseMenuFor(player)
            local evts = mock.getClientEvents()
            for i = 1, #evts do
                if evts[i].name == "gtasa:world:closeMenu" and evts[i].target == player then
                    return true
                end
            end
            return false
        end

        local p1 = mock.createPlayer("ShopperR1", "SER_R1", {
            pos = { ammu.counter.x, ammu.counter.y, ammu.counter.z },
            interior = ammu.interior,
            dimension = 0,
        })

        -- Leaving Ammu-Nation counter marker emits closeMenu
        mock.clearClientEvents()
        triggerEvent("onMarkerLeave", ammuCounter, p1, true)
        assert_true(hasCloseMenuFor(p1), "Leaving counter marker must emit gtasa:world:closeMenu")

        -- Mismatched dimension leave must NOT emit closeMenu
        mock.clearClientEvents()
        triggerEvent("onMarkerLeave", ammuCounter, p1, false)
        assert_false(hasCloseMenuFor(p1), "Mismatched dimension marker leave must not emit closeMenu")

        -- Leaving clothes store counter marker emits closeMenu
        mock.clearClientEvents()
        triggerEvent("onMarkerLeave", bincoCounter, p1, true)
        assert_true(hasCloseMenuFor(p1), "Leaving clothes counter marker must emit gtasa:world:closeMenu")

        -- Leaving safehouse wardrobe marker emits closeMenu
        mock.clearClientEvents()
        triggerEvent("onMarkerLeave", shWardrobe, p1, true)
        assert_true(hasCloseMenuFor(p1), "Leaving safehouse wardrobe marker must emit gtasa:world:closeMenu")

        -- Exiting interior via exit marker emits closeMenu
        setElementInterior(p1, 0, ammu.enter.x, ammu.enter.y, ammu.enter.z)
        triggerEvent("onMarkerHit", ammuEnter, p1, true)
        assert_eq(getElementInterior(p1), ammu.interior)
        mock.advanceTime(1600)
        mock.clearClientEvents()
        triggerEvent("onMarkerHit", ammuExit, p1, true)
        assert_eq(getElementInterior(p1), 0)
        assert_true(hasCloseMenuFor(p1), "Exiting interior must emit gtasa:world:closeMenu")
    end)
end)

describe("gtasa_world :: c_world_ui (MTA mock)", function()
    local drawnTexts
    local lodCalls
    local createdSounds
    local boundKeys
    local controlStates

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        drawnTexts = {}
        lodCalls = {}
        createdSounds = {}
        boundKeys = {}
        controlStates = {}

        local lp = mock.createPlayer("LocalUI", "SER_LUI", {
            pos = { 376.5, -67.4, 1001.5 },
            interior = 10,
            dimension = 0,
        })
        _G.localPlayer = lp
        _G.bindKey = function(key, _state, fn)
            boundKeys[key] = fn
            return true
        end
        _G.toggleControl = function(ctrl, enabled)
            controlStates[ctrl] = (enabled == true)
            return true
        end
        addEvent("gtasa:world:buyAmmu", true)
        addEvent("gtasa:world:buyFood", true)
        addEvent("gtasa:world:buyClothes", true)
        addEvent("gtasa:world:setSkin", true)
        addEvent("gtasa:world:claimRegister", true)
        addEvent("gtasa:world:clientReady", true)
        _G.guiGetScreenSize = function()
            return 1280, 720
        end
        _G.dxDrawRectangle = function()
            return true
        end
        _G.dxDrawText = function(text)
            table.insert(drawnTexts, text)
            return true
        end
        _G.tocolor = function(r, g, b, a)
            return (a or 255) * 16777216 + (r or 0) * 65536 + (g or 0) * 256 + (b or 0)
        end
        _G.getScreenFromWorldPosition = function(x, y, z)
            return 640 + x * 0.01, 360 + y * 0.01 + z * 0.01
        end

        local basePlaySFX3D = _G.playSFX3D
        _G.playSFX3D = function(container, bank, soundId, x, y, z, looped)
            local snd = basePlaySFX3D(container, bank, soundId, x, y, z, looped)
            table.insert(createdSounds, {
                element = snd,
                container = container,
                bank = bank,
                soundId = soundId,
            })
            return snd
        end

        local baseSetLod = _G.engineSetModelLODDistance
        _G.engineSetModelLODDistance = function(modelId, dist)
            lodCalls[modelId] = dist
            return baseSetLod(modelId, dist)
        end
    end)

    it("[Bloco D/G] plays 3D scream SFX, draws 3D speech, and applies stunt LOD distances", function()
        loadWorldPureModules()
        dofile(WORLD_DIR .. "client/c_world_ui.lua")

        triggerEvent("onClientResourceStart", resourceRoot)
        for i = 1, #GtasaWorldData.STUNT_LOD_MODELS do
            local mid = GtasaWorldData.STUNT_LOD_MODELS[i]
            assert_eq(lodCalls[mid], 300, "Expected LOD 300 for stunt model " .. tostring(mid))
        end
        assert_false(lodCalls[8661] ~= nil, "Must not set LOD for 8661")
        assert_false(lodCalls[3458] ~= nil, "Must not set LOD for 3458")

        -- Female Burger Shot clerk (skin 205 -> bank 1, sound 88..130)
        local femClerk = createPed(205, 376.5, -65.8, 1001.5)
        setElementInterior(femClerk, 10)
        setElementDimension(femClerk, 0)
        triggerEvent("gtasa:world:clerkScream", resourceRoot, femClerk, "burgershot_ls", 10, 0, 205, "surrender")

        assert_eq(#createdSounds, 1)
        assert_eq(createdSounds[1].container, "pain_a")
        assert_eq(createdSounds[1].bank, 1)
        assert_true(createdSounds[1].soundId >= 88 and createdSounds[1].soundId <= 130)
        assert_eq(getElementInterior(createdSounds[1].element), 10)
        assert_eq(getElementDimension(createdSounds[1].element), 0)
        assert_eq(getSoundMaxDistance(createdSounds[1].element), 30)
        assert_eq(getSoundVolume(createdSounds[1].element), 1.0)

        drawnTexts = {}
        triggerEvent("onClientRender", root)
        local sawSurrenderText = false
        for i = 1, #drawnTexts do
            if drawnTexts[i] == "SOCORRO! LEVA TUDO!" then
                sawSurrenderText = true
            end
        end
        assert_true(sawSurrenderText, "Expected 3D surrender speech bubble on render")

        -- Male Ammu-Nation clerk (skin 179 -> bank 2, sound 69..100, combat text)
        local maleClerk = createPed(179, 376.5, -65.8, 1001.5)
        triggerEvent("gtasa:world:clerkScream", resourceRoot, maleClerk, "ammu_ls", 10, 0, 179, "combat")
        assert_eq(#createdSounds, 2)
        assert_eq(createdSounds[2].bank, 2)
        assert_true(createdSounds[2].soundId >= 69 and createdSounds[2].soundId <= 100)

        drawnTexts = {}
        triggerEvent("onClientRender", root)
        local sawCombatText = false
        for i = 1, #drawnTexts do
            if drawnTexts[i] == "LARGA ISSO, DESGRACADO!" then
                sawCombatText = true
            end
        end
        assert_true(sawCombatText, "Expected 3D combat speech bubble on render")

        -- Expiry after 2800ms stops rendering speech
        mock.advanceTime(2900)
        drawnTexts = {}
        triggerEvent("onClientRender", root)
        assert_eq(#drawnTexts, 0)

        -- Headless safety when native functions are missing
        _G.playSFX3D = nil
        _G.getScreenFromWorldPosition = nil
        triggerEvent("gtasa:world:clerkScream", resourceRoot, femClerk, "burgershot_ls", 10, 0, 205, "surrender")
        triggerEvent("onClientRender", root)
    end)

    it("[R1] auto-closes menu on closeMenu/interior/dist/death/veh, locks enter_exit, ignores overlay", function()
        loadWorldPureModules()
        dofile(WORLD_DIR .. "client/c_world_ui.lua")

        local function isMenuVisible()
            drawnTexts = {}
            triggerEvent("onClientRender", root)
            for i = 1, #drawnTexts do
                if drawnTexts[i] == "AMMU-NATION"
                    or drawnTexts[i] == "FAST-FOOD"
                    or drawnTexts[i] == "SAFEHOUSE - SKINS"
                then
                    return true
                end
            end
            return false
        end

        -- 1) openMenu locks enter_exit; gtasa:world:closeMenu closes menu & restores enter_exit
        triggerEvent("gtasa:world:openMenu", resourceRoot, "restaurant", "burgershot_ls")
        assert_true(isMenuVisible(), "Menu must render after openMenu")
        assert_false(controlStates["enter_exit"], "openMenu must lock enter_exit control")

        triggerEvent("gtasa:world:closeMenu", resourceRoot)
        assert_false(isMenuVisible(), "gtasa:world:closeMenu must close menu")
        assert_true(controlStates["enter_exit"], "closeMenu must restore enter_exit control")

        -- 2) Interior change auto-closes menu on render & restores enter_exit
        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_true(isMenuVisible())
        assert_false(controlStates["enter_exit"])

        setElementInterior(localPlayer, 0)
        assert_false(isMenuVisible(), "Changing interior must auto-close menu")
        assert_true(controlStates["enter_exit"], "Changing interior must restore enter_exit")

        -- 3) Distance > 6.0m auto-closes menu on input and on render
        setElementInterior(localPlayer, 10, 376.5, -67.4, 1001.5)
        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_true(isMenuVisible())
        assert_false(controlStates["enter_exit"])

        -- Within 6.0m stays open
        setElementPosition(localPlayer, 382.0, -67.4, 1001.5)
        assert_true(isMenuVisible(), "Distance <= 6.0m must keep menu open")

        -- Beyond 6.0m: pressing enter must close menu without purchasing
        mock.clearServerEvents()
        setElementPosition(localPlayer, 383.0, -67.4, 1001.5)
        boundKeys["enter"]()
        assert_eq(#mock.getServerEvents(), 0, "enter beyond 6.0m must not trigger purchase")
        assert_true(controlStates["enter_exit"], "enter beyond 6.0m must unlock enter_exit")
        assert_false(isMenuVisible(), "Menu must stay closed after walking > 6.0m")

        -- Beyond 6.0m closes on onClientRender as well
        setElementPosition(localPlayer, 376.5, -67.4, 1001.5)
        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_true(isMenuVisible())
        setElementPosition(localPlayer, 383.5, -67.4, 1001.5)
        assert_false(isMenuVisible(), "Walking > 6.0m must close menu on render")
        assert_true(controlStates["enter_exit"])

        -- 4) Entering a vehicle or dying auto-closes menu & unlocks enter_exit
        setElementPosition(localPlayer, 376.5, -67.4, 1001.5)
        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_true(isMenuVisible())
        local veh = createVehicle(411, 376.5, -67.4, 1001.5)
        warpPedIntoVehicle(localPlayer, veh, 0)
        assert_false(isMenuVisible(), "Being inside a vehicle must auto-close menu")
        assert_true(controlStates["enter_exit"])
        removePedFromVehicle(localPlayer)

        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_true(isMenuVisible())
        setElementHealth(localPlayer, 0)
        assert_false(isMenuVisible(), "Dying must auto-close menu")
        assert_true(controlStates["enter_exit"])
        setElementHealth(localPlayer, 100)

        -- 5) onClientResourceStop restores enter_exit
        triggerEvent("gtasa:world:openMenu", resourceRoot, "safehouse", "safehouse_ls")
        assert_true(isMenuVisible())
        assert_false(controlStates["enter_exit"])
        triggerEvent("onClientResourceStop", resourceRoot)
        assert_true(controlStates["enter_exit"], "onClientResourceStop must restore enter_exit")
        assert_false(isMenuVisible())

        -- 6) Freeroam overlay flag suppresses enter/arrows/joy1/pov_* inputs
        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_true(isMenuVisible())
        setElementData(localPlayer, "gtasa:uiOverlayOpen", true)
        mock.clearServerEvents()
        boundKeys["arrow_d"]()
        boundKeys["pov_down"]()
        boundKeys["enter"]()
        boundKeys["joy1"]()
        assert_eq(#mock.getServerEvents(), 0, "Inputs must be ignored while gtasa:uiOverlayOpen == true")

        -- Once overlay closes, enter buys item #1 (arrows were ignored while overlay was open)
        setElementData(localPlayer, "gtasa:uiOverlayOpen", false)
        boundKeys["enter"]()
        local srvEvts = mock.getServerEvents()
        assert_eq(#srvEvts, 1)
        assert_eq(srvEvts[1].name, "gtasa:world:buyAmmu")
        assert_eq(srvEvts[1].args[1], GtasaWorldData.AMMU_CATALOG[1].id)

        -- Navigating down + joy1 buys item #2
        mock.clearServerEvents()
        boundKeys["arrow_d"]()
        boundKeys["joy1"]()
        local srvEvts2 = mock.getServerEvents()
        assert_eq(#srvEvts2, 1)
        assert_eq(srvEvts2[1].name, "gtasa:world:buyAmmu")
        assert_eq(srvEvts2[1].args[1], GtasaWorldData.AMMU_CATALOG[2].id)

        -- 7) Cross-resource enter_exit lock coordination: closeMenu must NOT unlock enter_exit if freeroam holds it
        assert_true(getElementData(localPlayer, "gtasa:worldEnterExitLocked"))
        setElementData(localPlayer, "gtasa:freeroamEnterExitLocked", true, false)
        triggerEvent("gtasa:world:closeMenu", resourceRoot)
        assert_false(isMenuVisible())
        assert_false(getElementData(localPlayer, "gtasa:worldEnterExitLocked"))
        assert_false(controlStates["enter_exit"], "closeMenu must NOT unlock enter_exit while freeroam locks it")

        -- When freeroam does not hold enter_exit lock, opening & closing restores enter_exit
        setElementData(localPlayer, "gtasa:freeroamEnterExitLocked", false, false)
        triggerEvent("gtasa:world:openMenu", resourceRoot, "ammu_nation", "ammu_ls")
        assert_false(controlStates["enter_exit"])
        triggerEvent("gtasa:world:closeMenu", resourceRoot)
        assert_true(controlStates["enter_exit"])
    end)
end)
