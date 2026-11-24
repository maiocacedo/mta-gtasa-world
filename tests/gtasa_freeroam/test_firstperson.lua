-- luacheck: globals describe it beforeEach afterEach assert_eq assert_true assert_false assert_nil
-- luacheck: globals assert_not_nil assert_near
-- luacheck: globals root resourceRoot triggerEvent createVehicle warpPedIntoVehicle removePedFromVehicle
-- luacheck: globals getElementRotation setElementRotation setElementVelocity setPedControlState
-- luacheck: globals getPedCameraRotation setPedDoingGangDriveby getPedBonePosition killPed
-- luacheck: globals GtasaFreeroamData GtasaFreeroamClient os

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
    mock.installGlobals()
end

local FR_DIR = "resources/[gtasa-world]/gtasa_freeroam/"

describe("gtasa_freeroam :: first-person camera pure helpers", function()
    local Data

    beforeEach(function()
        _G.GtasaFreeroamData = nil
        Data = dofile(FR_DIR .. "shared/g_freeroam_data.lua")
    end)

    it("computes eye offsets by mode and vehicle category (car/truck vs bike/bmx/quad vs foot)", function()
        assert_near(Data.FP_FOOT_EYE_FWD_OFFSET, 0.14, 1e-6)
        assert_near(Data.FP_FOOT_EYE_Z_OFFSET, 0.05, 1e-6)
        assert_near(Data.FP_CAR_EYE_FWD_OFFSET, 0.18, 1e-6)
        assert_near(Data.FP_CAR_EYE_Z_OFFSET, 0.22, 1e-6)
        assert_near(Data.FP_BIKE_EYE_FWD_OFFSET, 0.14, 1e-6)
        assert_near(Data.FP_BIKE_EYE_Z_OFFSET, 0.10, 1e-6)
        assert_near(Data.FP_DRIVEBY_EYE_FWD_OFFSET, 0.16, 1e-6)
        assert_near(Data.FP_DRIVEBY_EYE_Z_OFFSET, 0.08, 1e-6)

        local fwdFoot, zFoot = Data.computeFirstPersonEyeOffset(false, nil, false)
        assert_near(fwdFoot, 0.14, 1e-6)
        assert_near(zFoot, 0.05, 1e-6)

        local fwdCar, zCar = Data.computeFirstPersonEyeOffset(true, "Automobile", false)
        assert_near(fwdCar, 0.18, 1e-6)
        assert_near(zCar, 0.22, 1e-6)

        local fwdMonster, zMonster = Data.computeFirstPersonEyeOffset(true, "Monster Truck", false)
        assert_near(fwdMonster, 0.18, 1e-6)
        assert_near(zMonster, 0.22, 1e-6)

        local fwdFallback, zFallback = Data.computeFirstPersonEyeOffset(true, nil, false)
        assert_near(fwdFallback, 0.18, 1e-6)
        assert_near(zFallback, 0.22, 1e-6)

        for _, bikeType in ipairs({ "Bike", "BMX", "Quad" }) do
            local fwdBike, zBike = Data.computeFirstPersonEyeOffset(true, bikeType, false)
            assert_near(fwdBike, 0.14, 1e-6, "Expected bike forward offset for " .. bikeType)
            assert_near(zBike, 0.10, 1e-6, "Expected bike Z offset for " .. bikeType)
        end

        local fwdDb, zDb = Data.computeFirstPersonEyeOffset(true, "Automobile", true)
        assert_near(fwdDb, 0.16, 1e-6)
        assert_near(zDb, 0.08, 1e-6)
    end)

    it("uses elevated vehicle base FOV (78 deg) and preserves foot (72), aim (54), and max speed (100) FOVs",
        function()
            assert_near(Data.FP_BASE_FOV, 72.0, 1e-6)
            assert_near(Data.FP_VEH_BASE_FOV, 78.0, 1e-6)
            assert_near(Data.FP_AIM_FOV, 54.0, 1e-6)
            assert_near(Data.FP_MAX_SPEED_FOV, 100.0, 1e-6)

            assert_near(Data.computeFirstPersonFov(0, false, false), 72.0, 1e-6)
            assert_near(Data.computeFirstPersonFov(0, false, true), 54.0, 1e-6)
            assert_near(Data.computeFirstPersonFov(0, true, false), 78.0, 1e-6)
            assert_near(Data.computeFirstPersonFov(40, true, false), 78.0, 1e-6)
            assert_near(Data.computeFirstPersonFov(130, true, false), 89.0, 1e-6)
            assert_near(Data.computeFirstPersonFov(220, true, false), 100.0, 1e-6)
            assert_near(Data.computeFirstPersonFov(220, true, true), 54.0, 1e-6)
        end)
end)

describe("gtasa_freeroam :: first-person client aiming, vehicle height, and honest reticle", function()
    local savedGlobals
    local savedKeys = {
        "localPlayer", "bindKey", "isCursorShowing", "guiGetScreenSize",
        "dxDrawLine", "dxDrawRectangle", "tocolor",
        "setCameraMatrix", "setCameraTarget", "getCameraViewMode", "setCameraViewMode",
        "isPlayerHudComponentVisible", "setPlayerHudComponentVisible",
        "getAnalogControlState", "getVehicleType",
        "getPedTargetCollision", "getPedTargetEnd", "getScreenFromWorldPosition",
        "setElementRotation",
        "GtasaFreeroamData", "GtasaFreeroamClient",
    }

    local function installFpMocks()
        savedGlobals = {}
        for i = 1, #savedKeys do
            local k = savedKeys[i]
            savedGlobals[k] = _G[k]
        end

        local env = {
            cameraMatrices = {},
            dxLineCalls = {},
            dxRectCalls = {},
            hudVisible = { crosshair = true },
            cameraOwner = nil,
            vehicleTypes = {},
            targetCollision = nil,
            targetEnd = nil,
            projectedScreen = nil,
            setElementRotCalls = {},
            tocolorCalls = 0,
            screenSizeCalls = 0,
            screenW = 1280,
            screenH = 720,
            cameraViewMode = { vehicle = 2, ped = 3 },
            boundKeys = {},
        }

        _G.localPlayer = mock.createPlayer("FpTester", "SER_FP1", { pos = { 100, 200, 10 } })

        local origSetElementRotation = _G.setElementRotation
        _G.setElementRotation = function(elem, rx, ry, rz, rotOrder, conformPedRotation)
            table.insert(env.setElementRotCalls, {
                elem = elem,
                rx = rx,
                ry = ry,
                rz = rz,
                rotOrder = rotOrder,
                conformPedRotation = conformPedRotation,
            })
            return origSetElementRotation(elem, rx, ry, rz)
        end

        _G.bindKey = function(key, keyState, fn)
            env.boundKeys[key .. ":" .. keyState] = fn
            return true
        end
        _G.isCursorShowing = function()
            return false
        end
        _G.guiGetScreenSize = function()
            env.screenSizeCalls = env.screenSizeCalls + 1
            return env.screenW, env.screenH
        end
        _G.tocolor = function(r, g, b, a)
            env.tocolorCalls = env.tocolorCalls + 1
            return (a or 255) * 16777216 + (r or 0) * 65536 + (g or 0) * 256 + (b or 0)
        end
        _G.dxDrawLine = function(x1, y1, x2, y2, color, width)
            table.insert(env.dxLineCalls, {
                x1 = x1, y1 = y1, x2 = x2, y2 = y2,
                color = color, width = width,
            })
        end
        _G.dxDrawRectangle = function(x, y, w, h, col)
            table.insert(env.dxRectCalls, { x = x, y = y, w = w, h = h, col = col })
        end
        _G.setCameraMatrix = function(x, y, z, lx, ly, lz, roll, fov)
            table.insert(env.cameraMatrices, {
                x = x, y = y, z = z,
                lx = lx, ly = ly, lz = lz,
                roll = roll, fov = fov,
            })
            return true
        end
        _G.setCameraTarget = function(target)
            _G.localPlayer.cameraTarget = target
            return true
        end
        _G.getCameraViewMode = function()
            return env.cameraViewMode.vehicle, env.cameraViewMode.ped
        end
        _G.setCameraViewMode = function(vehicleMode, pedMode)
            env.cameraViewMode.vehicle = vehicleMode
            if pedMode ~= nil then
                env.cameraViewMode.ped = pedMode
            end
            return true
        end
        _G.isPlayerHudComponentVisible = function(comp)
            return env.hudVisible[comp] ~= false
        end
        _G.setPlayerHudComponentVisible = function(comp, vis)
            env.hudVisible[comp] = (vis == true)
            return true
        end
        _G.getAnalogControlState = function()
            return 0
        end
        _G.getVehicleType = function(veh)
            return env.vehicleTypes[veh] or "Automobile"
        end
        _G.getPedTargetCollision = function(ped)
            if ped == _G.localPlayer and env.targetCollision then
                return env.targetCollision[1], env.targetCollision[2], env.targetCollision[3]
            end
            return false
        end
        _G.getPedTargetEnd = function(ped)
            if ped == _G.localPlayer and env.targetEnd then
                return env.targetEnd[1], env.targetEnd[2], env.targetEnd[3]
            end
            return false
        end
        _G.getScreenFromWorldPosition = function(wx, wy, wz)
            if type(env.projectedScreen) == "function" then
                return env.projectedScreen(wx, wy, wz)
            elseif type(env.projectedScreen) == "table" then
                return env.projectedScreen[1], env.projectedScreen[2]
            end
            return false
        end

        _G.GtasaFreeroamData = nil
        _G.GtasaFreeroamClient = {
            getCameraOwner = function()
                return env.cameraOwner
            end,
            setCameraOwner = function(name, active)
                if active then
                    env.cameraOwner = name
                elseif env.cameraOwner == name then
                    env.cameraOwner = nil
                end
            end,
        }

        dofile(FR_DIR .. "shared/g_freeroam_data.lua")
        dofile(FR_DIR .. "client/c_firstperson.lua")
        triggerEvent("onClientResourceStart", resourceRoot)

        return env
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

    it("keeps active on aim_weapon on foot, but suspends for scopes, drive-by, map, superman, dead, and blocked veh",
        function()
            local env = installFpMocks()
            _G.giveWeapon(_G.localPlayer, 31, 200, true)
            GtasaFreeroamClient.toggleFirstPerson(true)

            -- Non-scoped aiming stays active in first-person
            setPedControlState(_G.localPlayer, "aim_weapon", true)
            triggerEvent("onClientPreRender", root, 16)
            assert_eq(#env.cameraMatrices, 1, "aim_weapon on foot must NOT suspend first-person")
            assert_false(env.hudVisible.crosshair)
            setPedControlState(_G.localPlayer, "aim_weapon", false)

            -- Scoped weapons suspend
            for _, wid in ipairs({ 34, 35, 36, 43 }) do
                _G.giveWeapon(_G.localPlayer, wid, 20, true)
                local before = #env.cameraMatrices
                triggerEvent("onClientPreRender", root, 16)
                assert_eq(#env.cameraMatrices, before, "Scoped weapon " .. wid .. " must suspend first-person")
            end
            _G.giveWeapon(_G.localPlayer, 31, 200, true)
            triggerEvent("onClientPreRender", root, 16)
            assert_eq(#env.cameraMatrices, 2)

            -- Map & Superman camera owners suspend
            for _, owner in ipairs({ "map", "superman" }) do
                env.cameraOwner = owner
                local before = #env.cameraMatrices
                triggerEvent("onClientPreRender", root, 16)
                assert_eq(#env.cameraMatrices, before, "Camera owner " .. owner .. " must suspend first-person")
            end
            env.cameraOwner = "firstperson"

            -- Blocked vehicle (Rhino 432) suspends
            local rhino = createVehicle(432, 100, 200, 10)
            warpPedIntoVehicle(_G.localPlayer, rhino, 0)
            local beforeRhino = #env.cameraMatrices
            triggerEvent("onClientPreRender", root, 16)
            assert_eq(#env.cameraMatrices, beforeRhino, "Rhino (432) must suspend first-person")

            -- Drive-by in normal car suspends and sets bumper view mode 0
            local car = createVehicle(411, 100, 200, 10)
            warpPedIntoVehicle(_G.localPlayer, car, 0)
            setPedDoingGangDriveby(_G.localPlayer, true)
            local beforeDb = #env.cameraMatrices
            triggerEvent("onClientPreRender", root, 16)
            assert_eq(#env.cameraMatrices, beforeDb, "Drive-by must suspend first-person")
            assert_eq(env.cameraViewMode.vehicle, 0)
            setPedDoingGangDriveby(_G.localPlayer, false)
            removePedFromVehicle(_G.localPlayer)

            -- Dead ped suspends (without firing wasted toggle)
            _G.localPlayer.dead = true
            local beforeDead = #env.cameraMatrices
            triggerEvent("onClientPreRender", root, 16)
            assert_eq(#env.cameraMatrices, beforeDead, "Dead ped must suspend first-person")
        end)

    it("aligns local ped heading and camera rotation to fpYaw while aiming or firing on foot", function()
        local env = installFpMocks()
        _G.giveWeapon(_G.localPlayer, 31, 200, true)
        setElementRotation(_G.localPlayer, 0, 0, 10)
        GtasaFreeroamClient.toggleFirstPerson(true)

        -- Rotate fpYaw via mouse look: relX = 0.75 -> dx = 0.25 * 180 = 45 -> fpYaw = (10 - 45) % 360 = 325
        triggerEvent("onClientCursorMove", root, 0.75, 0.5)
        env.setElementRotCalls = {}

        -- Aiming on foot aligns ped heading to fpYaw (325, conformPedRotation=true) and cameraRot = (360-325)%360 = 35
        setPedControlState(_G.localPlayer, "aim_weapon", true)
        triggerEvent("onClientPreRender", root, 16)

        local _, _, rz = getElementRotation(_G.localPlayer)
        assert_near(rz, 325.0, 1e-3, "Ped heading must align to fpYaw while aiming")
        assert_near(getPedCameraRotation(_G.localPlayer), 35.0, 1e-3,
            "Ped camera rotation must be (360 - fpYaw) % 360")
        assert_true(#env.setElementRotCalls >= 1)
        local lastRot = env.setElementRotCalls[#env.setElementRotCalls]
        assert_eq(lastRot.rotOrder, "default")
        assert_true(lastRot.conformPedRotation, "setElementRotation must pass conformPedRotation = true for peds")

        -- Rotate again while hipfiring (fire = true, aim_weapon = false)
        setPedControlState(_G.localPlayer, "aim_weapon", false)
        setPedControlState(_G.localPlayer, "fire", true)
        -- relX = 0.25 -> dx = -45 -> fpYaw = (325 + 45) % 360 = 10
        triggerEvent("onClientCursorMove", root, 0.25, 0.5)
        triggerEvent("onClientPreRender", root, 16)

        _, _, rz = getElementRotation(_G.localPlayer)
        assert_near(rz, 10.0, 1e-3, "Ped heading must align to fpYaw while firing")
        assert_near(getPedCameraRotation(_G.localPlayer), 350.0, 1e-3)
    end)

    it("positions vehicle camera higher above head bone for cars vs bikes and starts with vehicle base FOV",
        function()
            local env = installFpMocks()
            local car = createVehicle(411, 100, 200, 10)
            env.vehicleTypes[car] = "Automobile"
            setElementRotation(car, 0, 0, 0)
            warpPedIntoVehicle(_G.localPlayer, car, 0)
            setElementVelocity(car, 0, 0, 0)

            local bx, by, bz = getPedBonePosition(_G.localPlayer, 8)
            GtasaFreeroamClient.toggleFirstPerson(true)
            triggerEvent("onClientPreRender", root, 16)

            local carCam = env.cameraMatrices[#env.cameraMatrices]
            assert_not_nil(carCam)
            assert_near(carCam.x, bx, 1e-4)
            assert_near(carCam.y, by + GtasaFreeroamData.FP_CAR_EYE_FWD_OFFSET, 1e-4,
                "Car camera must shift forward by FP_CAR_EYE_FWD_OFFSET")
            assert_near(carCam.z, bz + GtasaFreeroamData.FP_CAR_EYE_Z_OFFSET, 1e-4,
                "Car camera must sit above head bone by FP_CAR_EYE_Z_OFFSET")
            assert_near(carCam.fov, GtasaFreeroamData.FP_VEH_BASE_FOV, 1e-4,
                "Car camera must initialize at FP_VEH_BASE_FOV")

            -- Switch to motorbike (Bike): lower eye offset than car
            local bike = createVehicle(522, 100, 200, 10)
            env.vehicleTypes[bike] = "Bike"
            setElementRotation(bike, 0, 0, 0)
            warpPedIntoVehicle(_G.localPlayer, bike, 0)

            triggerEvent("onClientPreRender", root, 16)
            local bikeCam = env.cameraMatrices[#env.cameraMatrices]
            assert_near(bikeCam.y, by + GtasaFreeroamData.FP_BIKE_EYE_FWD_OFFSET, 1e-4,
                "Bike camera must shift forward by FP_BIKE_EYE_FWD_OFFSET")
            assert_near(bikeCam.z, bz + GtasaFreeroamData.FP_BIKE_EYE_Z_OFFSET, 1e-4,
                "Bike camera must use lower Z offset than car")
            assert_true(carCam.z > bikeCam.z, "Car camera Z must be higher than bike camera Z")
        end)

    it("draws reticle at projected target collision/end during aim, falls back to center, and caches render state",
        function()
            local env = installFpMocks()
            _G.giveWeapon(_G.localPlayer, 31, 200, true)
            GtasaFreeroamClient.toggleFirstPerson(true)
            triggerEvent("onClientPreRender", root, 16)

            -- 1) Not aiming: draws at screen center (640, 360)
            env.dxRectCalls = {}
            triggerEvent("onClientRender", root)
            local dot = env.dxRectCalls[#env.dxRectCalls]
            assert_not_nil(dot)
            assert_eq(dot.x, 640)
            assert_eq(dot.y, 360)

            -- 2) Aiming with getPedTargetCollision available -> projects collision point
            setPedControlState(_G.localPlayer, "aim_weapon", true)
            env.targetCollision = { 105, 220, 11 }
            env.targetEnd = { 110, 250, 12 }
            env.projectedScreen = function(wx, wy)
                if wx == 105 and wy == 220 then
                    return 612.4, 347.6
                end
                return 660.0, 380.0
            end
            env.dxRectCalls = {}
            triggerEvent("onClientRender", root)
            dot = env.dxRectCalls[#env.dxRectCalls]
            assert_eq(dot.x, 612, "Reticle must project getPedTargetCollision when available")
            assert_eq(dot.y, 348)

            -- 3) Aiming with no collision -> falls back to getPedTargetEnd projection
            env.targetCollision = nil
            env.dxRectCalls = {}
            triggerEvent("onClientRender", root)
            dot = env.dxRectCalls[#env.dxRectCalls]
            assert_eq(dot.x, 660, "Reticle must project getPedTargetEnd when collision is unavailable")
            assert_eq(dot.y, 380)

            -- 4) Projection off-screen or false -> falls back to screen center
            env.projectedScreen = { -50, 360 }
            env.dxRectCalls = {}
            triggerEvent("onClientRender", root)
            dot = env.dxRectCalls[#env.dxRectCalls]
            assert_eq(dot.x, 640, "Off-screen projection must fall back to center X")
            assert_eq(dot.y, 360, "Off-screen projection must fall back to center Y")

            env.targetEnd = nil
            env.projectedScreen = nil
            env.dxRectCalls = {}
            triggerEvent("onClientRender", root)
            dot = env.dxRectCalls[#env.dxRectCalls]
            assert_eq(dot.x, 640, "Missing target ray must fall back to center X")
            assert_eq(dot.y, 360, "Missing target ray must fall back to center Y")

            -- 5) Caching: repeated render frames must not re-query tocolor or guiGetScreenSize every frame
            local tocolorBefore = env.tocolorCalls
            local screenBefore = env.screenSizeCalls
            for _ = 1, 10 do
                triggerEvent("onClientRender", root)
            end
            assert_eq(env.tocolorCalls, tocolorBefore, "Reticle colors must be cached across frames")
            assert_eq(env.screenSizeCalls, screenBefore, "Screen size must be cached across frames")
        end)
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
