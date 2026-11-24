-- luacheck: globals describe it beforeEach afterEach assert_eq assert_true assert_false assert_nil
-- luacheck: globals assert_not_nil assert_near
-- luacheck: globals root resourceRoot triggerEvent setElementPosition setElementVelocity getElementVelocity
-- luacheck: globals setElementRotation getElementRotation setPedControlState
-- luacheck: globals GtasaFreeroamClient

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
    mock.installGlobals()
end

local SUPERMAN_CLIENT = "resources/[gtasa-world]/gtasa_freeroam/client/c_superman.lua"
local MAX_ANGLE_SPEED = 6.0
local MAX_Y_ROTATION = 70.0

-- Reference formulas from official MTA:SA 1.6 resource superman.zip (CHandleSuperman.lua)
local function officialMovingYaw(vx, vy)
    local rotZ = math.deg(math.atan(vx / vy))
    if vy > 0 then
        rotZ = rotZ - 180
    end
    return (rotZ + 180) % 360
end

local function officialIdleYaw(sx, sy)
    local rotZ = math.atan(sx / sy)
    if sy > 0 then
        rotZ = rotZ + math.pi
    end
    return (math.deg(rotZ) + 180) % 360
end

local function officialVector2DAngle(x, y)
    if x == 0 and y == 0 then
        return 0
    end
    local angle = math.deg(math.atan(x / y)) + 90
    if y < 0 then
        angle = angle + 180
    end
    return angle
end

local function officialAngleDiff(a1, a2)
    a1, a2 = a1 % 360, a2 % 360
    local diff = (a1 - a2) % 360
    if diff <= 180 then
        return diff
    end
    return -(360 - diff)
end

local function officialTargetRoll(prevVx, prevVy, vx, vy)
    local prevAng = officialVector2DAngle(prevVx, prevVy)
    local curAng = officialVector2DAngle(vx, vy)
    local diff = officialAngleDiff(curAng, prevAng)
    return -diff * MAX_Y_ROTATION / MAX_ANGLE_SPEED
end

local function shortestAngleDistance(a, b)
    return math.abs(officialAngleDiff(a, b))
end

describe("gtasa_freeroam :: c_superman visuals (yaw & roll parity with official superman.zip)", function()
    local savedGlobals = nil
    local savedKeys = {
        "localPlayer",
        "GtasaFreeroamClient",
        "bindKey",
        "getCameraMatrix",
        "getPedSimplestTask",
        "getPedAnimation",
        "getElementDistanceFromCentreOfMassToBaseOfModel",
        "isElementStreamedIn",
        "setElementRotation",
        "getElementRotation",
        "triggerServerEvent",
    }

    local function setupSupermanClient(opts)
        opts = opts or {}
        savedGlobals = {}
        for i = 1, #savedKeys do
            local k = savedKeys[i]
            savedGlobals[k] = _G[k]
        end

        local cam = { cx = 0.0, cy = 0.0, cz = 50.0, lx = 0.0, ly = 1.0, lz = 50.0 }
        local rotCalls = {}
        local origSetElementRotation = _G.setElementRotation
        local origGetElementRotation = _G.getElementRotation

        local p = mock.createPlayer("Clark", "SER_SM1", { pos = { 0.0, 0.0, 50.0 } })
        _G.localPlayer = p
        _G.bindKey = function()
            return true
        end
        _G.triggerServerEvent = function()
            return true
        end
        _G.getCameraMatrix = function()
            return cam.cx, cam.cy, cam.cz, cam.lx, cam.ly, cam.lz
        end
        _G.getPedSimplestTask = function(ped)
            return ped._simplestTask or "TASK_SIMPLE_IN_AIR"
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
        _G.setElementRotation = function(elem, rx, ry, rz, rotOrder, conformPedRotation)
            table.insert(rotCalls, {
                elem = elem,
                rx = rx,
                ry = ry,
                rz = rz,
                rotOrder = rotOrder,
                conformPedRotation = conformPedRotation,
            })
            if opts.mtaRotationSemantics then
                local rawRz = tonumber(rz) or 0.0
                local storedRz
                if conformPedRotation == true then
                    storedRz = rawRz % 360.0
                else
                    storedRz = (360.0 - rawRz) % 360.0
                end
                return origSetElementRotation(elem, rx, ry, storedRz)
            end
            return origSetElementRotation(elem, rx, ry, rz)
        end
        if opts.mtaRotationSemantics then
            _G.getElementRotation = function(elem)
                return origGetElementRotation(elem)
            end
        end

        mock.setProcessLineOfSightHandler(function()
            return false
        end)

        _G.GtasaFreeroamClient = nil
        dofile(SUPERMAN_CLIENT)
        triggerEvent("onClientResourceStart", resourceRoot)

        return {
            player = p,
            cam = cam,
            rotCalls = rotCalls,
            startFlying = function()
                GtasaFreeroamClient.toggleSuperman(true)
                mock.advanceTime(800)
                assert_true(GtasaFreeroamClient.isSupermanActive())
            end,
            clearRotCalls = function()
                for i = #rotCalls, 1, -1 do
                    rotCalls[i] = nil
                end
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

    it("computes clockwise flight yaw (N=0, E=90, S=180, W=270) matching official formula across 8 directions",
        function()
            setupSupermanClient()
            local helpers = GtasaFreeroamClient._supermanTest
            assert_not_nil(helpers, "GtasaFreeroamClient._supermanTest must be exposed for unit testing")
            assert_not_nil(helpers.computeFlightYaw, "computeFlightYaw helper must be exposed")

            local cases = {
                { name = "North", vx = 0.0, vy = 1.0, expected = 0.0, refVy = 1.0 },
                { name = "Northeast", vx = 1.0, vy = 1.0, expected = 45.0, refVy = 1.0 },
                { name = "East (+eps)", vx = 1.0, vy = 1e-6, expected = 90.0, refVy = 1e-6 },
                { name = "East (-eps)", vx = 1.0, vy = -1e-6, expected = 90.0, refVy = -1e-6 },
                { name = "East (exact vy=0)", vx = 1.0, vy = 0.0, expected = 90.0, refVy = 1e-6 },
                { name = "Southeast", vx = 1.0, vy = -1.0, expected = 135.0, refVy = -1.0 },
                { name = "South", vx = 0.0, vy = -1.0, expected = 180.0, refVy = -1.0 },
                { name = "Southwest", vx = -1.0, vy = -1.0, expected = 225.0, refVy = -1.0 },
                { name = "West (+eps)", vx = -1.0, vy = 1e-6, expected = 270.0, refVy = 1e-6 },
                { name = "West (-eps)", vx = -1.0, vy = -1e-6, expected = 270.0, refVy = -1e-6 },
                { name = "West (exact vy=0)", vx = -1.0, vy = 0.0, expected = 270.0, refVy = 1e-6 },
                { name = "Northwest", vx = -1.0, vy = 1.0, expected = 315.0, refVy = 1.0 },
            }

            for i = 1, #cases do
                local c = cases[i]
                local actual = helpers.computeFlightYaw(c.vx, c.vy)
                local officialMove = officialMovingYaw(c.vx, c.refVy)
                local officialIdle = officialIdleYaw(c.vx, c.refVy)

                assert_near(shortestAngleDistance(actual, c.expected), 0.0, 1e-3,
                    c.name .. ": expected " .. tostring(c.expected) .. ", got " .. tostring(actual))
                assert_near(shortestAngleDistance(actual, officialMove), 0.0, 1e-2,
                    c.name .. ": must match official moving yaw " .. tostring(officialMove))
                assert_near(shortestAngleDistance(actual, officialIdle), 0.0, 1e-2,
                    c.name .. ": must match official idle yaw " .. tostring(officialIdle))
            end

            -- Zero horizontal velocity preserves fallback yaw
            assert_near(helpers.computeFlightYaw(0.0, 0.0, 123.5), 123.5, 1e-6)
            assert_near(helpers.computeFlightYaw(0.0, 0.0), 0.0, 1e-6)
        end
    )

    it("computes target roll with the same sign and magnitude as official superman.zip on right/left turns",
        function()
            setupSupermanClient()
            local helpers = GtasaFreeroamClient._supermanTest
            assert_not_nil(helpers, "GtasaFreeroamClient._supermanTest must be exposed")
            assert_not_nil(helpers.computeTargetRoll, "computeTargetRoll helper must be exposed")

            local deg5 = math.rad(5.0)
            local deg3 = math.rad(3.0)

            -- Turning RIGHT from North (0 deg) toward NE (+5 deg): official produces negative rotY
            local rightRoll = helpers.computeTargetRoll(0.0, 1.0, math.sin(deg5), math.cos(deg5))
            local officialRight = officialTargetRoll(0.0, 1.0, math.sin(deg5), math.cos(deg5))
            assert_true(rightRoll < 0, "Right turn must produce negative target roll matching official")
            assert_near(rightRoll, officialRight, 1e-3)

            -- Turning LEFT from North (0 deg) toward NW (-5 deg): official produces positive rotY
            local leftRoll = helpers.computeTargetRoll(0.0, 1.0, -math.sin(deg5), math.cos(deg5))
            local officialLeft = officialTargetRoll(0.0, 1.0, -math.sin(deg5), math.cos(deg5))
            assert_true(leftRoll > 0, "Left turn must produce positive target roll matching official")
            assert_near(leftRoll, officialLeft, 1e-3)

            -- Right turn crossing North wrap-around (357 deg -> 3 deg, +6 deg clockwise)
            local wrapRoll = helpers.computeTargetRoll(
                -math.sin(deg3), math.cos(deg3),
                math.sin(deg3), math.cos(deg3)
            )
            local officialWrap = officialTargetRoll(
                -math.sin(deg3), math.cos(deg3),
                math.sin(deg3), math.cos(deg3)
            )
            assert_true(wrapRoll < 0)
            assert_near(wrapRoll, officialWrap, 1e-3)

            -- Straight flight or zero horizontal vector -> 0 roll
            assert_near(helpers.computeTargetRoll(1.0, 0.0, 1.0, 0.0), 0.0, 1e-6)
            assert_near(helpers.computeTargetRoll(0.0, 0.0, 1.0, 0.0), 0.0, 1e-6)
            assert_near(helpers.computeTargetRoll(1.0, 0.0, 0.0, 0.0), 0.0, 1e-6)
        end
    )

    it("applies yaw 90 (+-0.5) and official roll sign in moving flight frames (rotX ~= 0)", function()
        local env = setupSupermanClient()
        env.startFlying()

        -- Frame flying straight East (vx=1, vy=0, vz=0) with no controls (damped to 0.82, still > ZERO_TOLERANCE)
        setElementVelocity(env.player, 1.0, 0.0, 0.0)
        env.clearRotCalls()
        triggerEvent("onClientRender", root)

        assert_true(#env.rotCalls >= 1, "Moving flight frame must call setElementRotation")
        local eastRot = env.rotCalls[#env.rotCalls]
        assert_eq(eastRot.elem, env.player)
        assert_true(math.abs(eastRot.rx) > 1.0, "Moving flight must tilt ped (rotX ~= 0)")
        assert_near(eastRot.rz, 90.0, 0.5, "Flying East must set rotZ to 90 +- 0.5")

        -- Frame flying straight West
        setElementVelocity(env.player, -1.0, 0.0, 0.0)
        env.clearRotCalls()
        triggerEvent("onClientRender", root)
        local westRot = env.rotCalls[#env.rotCalls]
        assert_true(math.abs(westRot.rx) > 1.0)
        assert_near(westRot.rz, 270.0, 0.5, "Flying West must set rotZ to 270 +- 0.5")
    end)

    it("applies matching yaw and roll when steering right and left with forwards control held", function()
        local env = setupSupermanClient()
        env.startFlying()

        -- Hold forwards looking North to establish northbound flight
        setPedControlState(env.player, "forwards", true)
        env.cam.lx, env.cam.ly, env.cam.lz = 0.0, 1.0, 50.0
        setElementVelocity(env.player, 0.0, 1.0, 0.0)
        triggerEvent("onClientRender", root)

        -- Turn camera RIGHT (East) and render one frame: velocity steers right (+X), yaw > 0 (CW), roll < 0
        env.cam.lx, env.cam.ly, env.cam.lz = 1.0, 0.0, 50.0
        env.clearRotCalls()
        triggerEvent("onClientRender", root)

        local vx, vy = getElementVelocity(env.player)
        assert_true(vx > 0 and vy > 0, "Turning camera right must keep steering velocity toward East (+X)")
        local rightRot = env.rotCalls[#env.rotCalls]
        assert_not_nil(rightRot)
        assert_true(rightRot.rz > 1.0 and rightRot.rz < 45.0,
            "Turning right from North must rotate yaw clockwise (0..45), got " .. tostring(rightRot.rz))
        assert_true(rightRot.ry < 0,
            "Turning right must apply negative roll (official parity), got " .. tostring(rightRot.ry))

        -- Now reset to northbound and turn camera LEFT (West): velocity steers left (-X), yaw in 315..359, roll > 0
        GtasaFreeroamClient.toggleSuperman(false)
        env.startFlying()
        env.cam.lx, env.cam.ly, env.cam.lz = 0.0, 1.0, 50.0
        setElementVelocity(env.player, 0.0, 1.0, 0.0)
        triggerEvent("onClientRender", root)

        env.cam.lx, env.cam.ly, env.cam.lz = -1.0, 0.0, 50.0
        env.clearRotCalls()
        triggerEvent("onClientRender", root)

        local lvx, lvy = getElementVelocity(env.player)
        assert_true(lvx < 0 and lvy > 0, "Turning camera left must keep steering velocity toward West (-X)")
        local leftRot = env.rotCalls[#env.rotCalls]
        assert_not_nil(leftRot)
        assert_true(leftRot.rz > 315.0 and leftRot.rz < 359.0,
            "Turning left from North must rotate yaw counter-clockwise (315..359), got " .. tostring(leftRot.rz))
        assert_true(leftRot.ry > 0,
            "Turning left must apply positive roll (official parity), got " .. tostring(leftRot.ry))

        setPedControlState(env.player, "forwards", false)
    end)

    it("applies clockwise yaw (East=90) during landing approach (rotX ~= 0) and hover/idle (rotX == 0)", function()
        local env = setupSupermanClient()
        env.startFlying()

        -- 1) Landing branch: ground 1.5m below baseZ (< LANDING_DISTANCE = 3.2), moving East
        setElementPosition(env.player, 0.0, 0.0, 10.0)
        setElementVelocity(env.player, 0.8, 0.0, -0.1)
        mock.setProcessLineOfSightHandler(function()
            -- baseZ = 10.0 - 1.0 = 9.0 -> hitZ = 7.5 => distToGround = 1.5m
            return true, 0.0, 0.0, 7.5
        end)
        env.clearRotCalls()
        triggerEvent("onClientRender", root)

        local landRot = env.rotCalls[#env.rotCalls]
        assert_not_nil(landRot)
        assert_true(math.abs(landRot.rx) > 1.0, "Landing approach must tilt ped (rotX ~= 0)")
        assert_near(landRot.ry, 0.0, 1e-6)
        assert_near(landRot.rz, 90.0, 0.5, "Landing moving East must set rotZ to 90 +- 0.5")

        -- 2) Hover/idle branch: high above ground, velocity = 0, camera facing N/E/S/W
        mock.setProcessLineOfSightHandler(function()
            return false
        end)
        setElementPosition(env.player, 0.0, 0.0, 50.0)
        setElementVelocity(env.player, 0.0, 0.0, 0.0)

        local hoverCases = {
            { name = "North", lx = 0.0, ly = 1.0, expected = 0.0 },
            { name = "East", lx = 1.0, ly = 0.0, expected = 90.0 },
            { name = "South", lx = 0.0, ly = -1.0, expected = 180.0 },
            { name = "West", lx = -1.0, ly = 0.0, expected = 270.0 },
        }
        for i = 1, #hoverCases do
            local hc = hoverCases[i]
            env.cam.lx, env.cam.ly, env.cam.lz = hc.lx, hc.ly, 50.0
            setElementVelocity(env.player, 0.0, 0.0, 0.0)
            env.clearRotCalls()
            triggerEvent("onClientRender", root)

            local hoverRot = env.rotCalls[#env.rotCalls]
            assert_not_nil(hoverRot, "Hover facing " .. hc.name .. " must call setElementRotation")
            assert_near(hoverRot.rx, 0.0, 1e-6, "Hover must keep rotX = 0")
            assert_near(hoverRot.ry, 0.0, 1e-6, "Hover must keep rotY = 0")
            assert_near(shortestAngleDistance(hoverRot.rz, hc.expected), 0.0, 0.5,
                "Hover facing " .. hc.name .. " must set rotZ to " .. tostring(hc.expected)
                    .. ", got " .. tostring(hoverRot.rz))
        end
    end)

    it("does not mirror yaw across vertical climb, crouch, low hover, and mid-air exit under MTA rotation semantics",
        function()
            local env = setupSupermanClient({ mtaRotationSemantics = true })
            env.startFlying()

            -- 1) Establish Eastward flight (clockwise yaw == 90)
            setElementVelocity(env.player, 1.0, 0.0, 0.0)
            env.clearRotCalls()
            triggerEvent("onClientRender", root)
            assert_true(#env.rotCalls >= 1)
            assert_near(env.rotCalls[#env.rotCalls].rz, 90.0, 0.5, "Initial East flight must set rotZ == 90")

            -- Under real MTA semantics (conformPedRotation ~= true), getElementRotation now returns (360 - 90) = 270
            local _, _, apiRz = getElementRotation(env.player)
            assert_near(apiRz, 270.0, 0.5, "Sanity check: MTA getElementRotation mirrors non-conformed ped yaw")

            -- 2) Hold ONLY "jump" (vertical climb: vx == 0, vy == 0) for 6 frames: yaw must stay 90 +- 0.5 EVERY frame
            setPedControlState(env.player, "jump", true)
            for frame = 1, 6 do
                env.clearRotCalls()
                triggerEvent("onClientRender", root)
                local vx, vy, vz = getElementVelocity(env.player)
                assert_near(vx, 0.0, 1e-4, "Vertical jump climb must have vx == 0")
                assert_near(vy, 0.0, 1e-4, "Vertical jump climb must have vy == 0")
                assert_true(vz > 0.0, "Vertical jump climb must have vz > 0")
                local call = env.rotCalls[#env.rotCalls]
                assert_not_nil(call)
                assert_near(call.rz, 90.0, 0.5,
                    "Jump climb frame " .. tostring(frame) .. " must keep rotZ == 90, got " .. tostring(call.rz))
            end
            setPedControlState(env.player, "jump", false)

            -- 3) Hold ONLY "crouch" (vertical descent: vx == 0, vy == 0) for 6 frames: yaw must stay 90 +- 0.5
            setPedControlState(env.player, "crouch", true)
            for frame = 1, 6 do
                env.clearRotCalls()
                triggerEvent("onClientRender", root)
                local vx, vy, vz = getElementVelocity(env.player)
                assert_near(vx, 0.0, 1e-4, "Vertical crouch descent must have vx == 0")
                assert_near(vy, 0.0, 1e-4, "Vertical crouch descent must have vy == 0")
                assert_true(vz < 0.0, "Vertical crouch descent must have vz < 0")
                local call = env.rotCalls[#env.rotCalls]
                assert_not_nil(call)
                assert_near(call.rz, 90.0, 0.5,
                    "Crouch descent frame " .. tostring(frame) .. " must keep rotZ == 90, got " .. tostring(call.rz))
            end
            setPedControlState(env.player, "crouch", false)

            -- 4) Low hover in landing branch (distToGround = 1.5m < 3.2) with damping zeroing vx, vy
            setElementPosition(env.player, 0.0, 0.0, 10.0)
            setElementVelocity(env.player, 0.05, 0.0, 0.0)
            mock.setProcessLineOfSightHandler(function()
                -- baseZ = 10.0 - 1.0 = 9.0 -> hitZ = 7.5 => distToGround = 1.5m (< LANDING_DISTANCE)
                return true, 0.0, 0.0, 7.5
            end)
            for frame = 1, 14 do
                env.clearRotCalls()
                triggerEvent("onClientRender", root)
                local call = env.rotCalls[#env.rotCalls]
                assert_not_nil(call)
                assert_near(call.rz, 90.0, 0.5,
                    "Low hover landing frame " .. tostring(frame)
                        .. " must keep rotZ == 90, got " .. tostring(call.rz))
            end
            local hVx, hVy = getElementVelocity(env.player)
            assert_near(hVx, 0.0, 1e-4, "Low hover damping must reach vx == 0")
            assert_near(hVy, 0.0, 1e-4, "Low hover damping must reach vy == 0")

            -- Also hold "crouch" while inside landing branch (distToGround < 3.2)
            setPedControlState(env.player, "crouch", true)
            for frame = 1, 4 do
                env.clearRotCalls()
                triggerEvent("onClientRender", root)
                local call = env.rotCalls[#env.rotCalls]
                assert_not_nil(call)
                assert_near(call.rz, 90.0, 0.5,
                    "Low crouch landing frame " .. tostring(frame)
                        .. " must keep rotZ == 90, got " .. tostring(call.rz))
            end
            setPedControlState(env.player, "crouch", false)

            -- 5) Disable Superman in mid-air after flying East: restorePlayerVisuals must use conformPedRotation=true
            --    with normalYaw == 270 (East in standard MTA ped coordinates)
            mock.setProcessLineOfSightHandler(function()
                return false
            end)
            setElementPosition(env.player, 0.0, 0.0, 50.0)
            setElementVelocity(env.player, 1.0, 0.0, 0.0)
            triggerEvent("onClientRender", root)

            env.clearRotCalls()
            GtasaFreeroamClient.toggleSuperman(false)
            assert_true(#env.rotCalls >= 1, "restorePlayerVisuals must call setElementRotation")
            local restoreCall = env.rotCalls[#env.rotCalls]
            assert_near(restoreCall.rx, 0.0, 1e-6)
            assert_near(restoreCall.ry, 0.0, 1e-6)
            assert_eq(restoreCall.rotOrder, "default")
            assert_true(restoreCall.conformPedRotation == true,
                "restorePlayerVisuals must pass conformPedRotation = true")
            assert_near(restoreCall.rz, 270.0, 0.5,
                "Exiting Superman after flying East must restore normalYaw == 270, got " .. tostring(restoreCall.rz))
            local _, _, restoredRz = getElementRotation(env.player)
            assert_near(restoredRz, 270.0, 0.5, "Restored ped getElementRotation must read 270 (East)")

            -- 6) Cache cleanup & 1st-frame fallback: face West normally (rz=90 in conformPedRotation=true),
            --    start flying and immediately climb vertically (vx=vy=0 on 1st frame) -> converts to CW 270
            setElementRotation(env.player, 0.0, 0.0, 90.0, "default", true)
            env.startFlying()
            setElementVelocity(env.player, 0.0, 0.0, 0.0)
            setPedControlState(env.player, "jump", true)
            for frame = 1, 4 do
                env.clearRotCalls()
                triggerEvent("onClientRender", root)
                local call = env.rotCalls[#env.rotCalls]
                assert_not_nil(call)
                assert_near(call.rz, 270.0, 0.5,
                    "1st-frame vertical climb facing West must convert rz=90 to CW 270 on frame "
                        .. tostring(frame) .. ", got " .. tostring(call.rz))
            end
            setPedControlState(env.player, "jump", false)
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
