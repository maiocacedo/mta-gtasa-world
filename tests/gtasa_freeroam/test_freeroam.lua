-- luacheck: globals describe it beforeEach afterEach assert_eq assert_true assert_false assert_nil
-- luacheck: globals assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource triggerEvent getElementsByType isElement createElement getElementModel
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementVelocity setElementVelocity getElementAngularVelocity setElementAngularVelocity
-- luacheck: globals getElementInterior getElementDimension isElementFrozen getPedGravity
-- luacheck: globals getElementHealth getPedArmor getElementData setElementData
-- luacheck: globals getPedOccupiedVehicle createVehicle warpPedIntoVehicle
-- luacheck: globals getPlayerMoney getPlayerWantedLevel getPedWeapon getPedClothes
-- luacheck: globals isVehicleDamageProof getGravity getGameSpeed getWeather getTime isPedWearingJetpack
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

    it("allows armed_ped_chance in ALLOWED_CONFIG_KEYS and exposes 3 stunt presets + 8 map POI categories", function()
        assert_true(Logic.validateConfigKey("armed_ped_chance"))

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
        "fileExists", "isPedInVehicle", "GtasaFreeroamData", "GtasaFreeroamClient",
    }

    local function installClientMocks()
        savedGlobals = {}
        for i = 1, #savedKeys do
            local k = savedKeys[i]
            savedGlobals[k] = _G[k]
        end

        local cursorCalls = {}
        local boundKeys = {}
        local cursorState = { visible = false, toggleControls = false }

        _G.localPlayer = mock.createPlayer("ClientTester", "SER_CT1", { pos = { 2495, -1686, 13.8 } })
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
        _G.dxDrawRectangle = function() end
        _G.dxDrawImage = function() end
        _G.dxDrawText = function() end
        _G.dxDrawLine = function() end
        _G.tocolor = function(r, g, b, a)
            return (a or 255) * 16777216 + (r or 0) * 65536 + (g or 0) * 256 + (b or 0)
        end
        _G.bindKey = function(key, keyState, fn)
            boundKeys[key .. ":" .. keyState] = fn
            return true
        end
        _G.toggleControl = function()
            return true
        end
        _G.setPlayerHudComponentVisible = function()
            return true
        end
        _G.getKeyState = function()
            return false
        end
        _G.getAnalogControlState = function()
            return 0
        end
        _G.fileExists = function()
            return false
        end
        _G.isPedInVehicle = function()
            return false
        end

        _G.GtasaFreeroamData = nil
        _G.GtasaFreeroamClient = nil
        dofile(FR_DIR .. "shared/g_freeroam_data.lua")
        dofile(FR_DIR .. "client/c_freeroam_ui.lua")
        dofile(FR_DIR .. "client/c_map_gps.lua")

        return {
            cursorCalls = cursorCalls,
            boundKeys = boundKeys,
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
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
