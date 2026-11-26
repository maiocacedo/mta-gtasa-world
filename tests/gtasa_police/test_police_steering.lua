-- luacheck: globals describe it assert_eq assert_true assert_false assert_near assert_not_nil
-- luacheck: globals GtasaPoliceData
-- Strict Lua 5.1.5 TDD Suite for Wave 1 pure police steering, Pure Pursuit, K-Turn FSM, and on-foot safety

local runner = require("tests.harness.test_runner")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
end

local DATA_PATH = "resources/[gtasa-world]/gtasa_police/shared/g_police_data.lua"

local function loadData()
    GtasaPoliceData = nil
    return dofile(DATA_PATH)
end

describe("gtasa_police :: Wave 1 steering constants & pure helpers", function()
    it("exposes updated INTERCEPT_MAX_STEPS and all Wave 1 steering/K-Turn/LOS/on-foot constants", function()
        local Data = loadData()

        assert_eq(Data.INTERCEPT_MAX_STEPS, 200)

        -- Context Steering constants
        assert_eq(Data.CONTEXT_RAY_ANGLES_FULL, { -78, -42, -18, 0, 18, 42, 78 })
        assert_eq(Data.CONTEXT_RAY_ANGLES_LOD, { -42, 0, 42 })
        assert_near(Data.OBSTACLE_RAY_START_DIST, 2.1, 1e-6)
        assert_near(Data.CONTEXT_RAY_MIN_LEN, 8.0, 1e-6)
        assert_near(Data.CONTEXT_RAY_MAX_LEN, 28.0, 1e-6)
        assert_near(Data.CONTEXT_RAY_SPEED_FACTOR, 0.20, 1e-6)
        assert_near(Data.CONTEXT_DANGER_BLEED, 0.22, 1e-6)
        assert_near(Data.CONTEXT_DANGER_BLOCK_THRESHOLD, 0.82, 1e-6)
        assert_near(Data.CONTEXT_STEER_SLEW_NORMAL, 0.38, 1e-6)
        assert_near(Data.CONTEXT_STEER_SLEW_URGENT, 0.72, 1e-6)
        assert_near(Data.CONTEXT_FRONTAL_BLOCK_THRESHOLD, 0.85, 1e-6)
        assert_near(Data.CONTEXT_LOD_DIST, 100.0, 1e-6)
        assert_near(Data.CONTEXT_LOD_EXPAND_DIST, 90.0, 1e-6)
        assert_eq(Data.CONTEXT_LOD_CLEAR_TICKS, 3)

        -- Pure Pursuit & P4 corner/boost constants
        assert_near(Data.PURE_PURSUIT_MIN_LD, 8.0, 1e-6)
        assert_near(Data.PURE_PURSUIT_MAX_LD, 26.0, 1e-6)
        assert_near(Data.PURE_PURSUIT_SPEED_FACTOR, 0.22, 1e-6)
        assert_near(Data.CORNER_BRAKE_FULL_DIST, 16.0, 1e-6)
        assert_near(Data.CORNER_BRAKE_START_DIST, 48.0, 1e-6)
        assert_near(Data.CORNER_BRAKE_DECEL_MPS2, 9.0, 1e-6)
        assert_near(Data.CORNER_NO_CUT_TURN_DEG, 40.0, 1e-6)
        assert_near(Data.CORNER_NO_CUT_RELEASE_DIST, 9.5, 1e-6)
        assert_near(Data.PURSUIT_COAST_MARGIN_KMH, 8.0, 1e-6)
        assert_near(Data.PURSUIT_BOOST_MIN_KMH, 35.0, 1e-6)
        assert_near(Data.PURSUIT_BOOST_MIN_DIST, 18.0, 1e-6)
        assert_near(Data.PURSUIT_BOOST_MAX_ANGLE_DEG, 18.0, 1e-6)
        assert_near(Data.PURSUIT_BOOST_STEP_KMH, 2.2, 1e-6)
        assert_near(Data.PURSUIT_BOOST_MAX_KMH, 205.0, 1e-6)
        assert_near(Data.PURSUIT_BOOST_LEAD_KMH, 22.0, 1e-6)

        -- K-Turn Unstuck FSM constants (Spec A2 ray-guided clearance)
        assert_eq(Data.UNSTUCK_PROGRESS_WINDOW_MS, 750)
        assert_near(Data.UNSTUCK_MIN_DISPLACEMENT, 1.5, 1e-6)
        assert_near(Data.UNSTUCK_RECOVER_DISPLACEMENT, 2.0, 1e-6)
        assert_eq(Data.UNSTUCK_CONFIRM_MS, 500)
        assert_near(Data.UNSTUCK_REVERSE_DIST, 5.0, 1e-6)
        assert_near(Data.UNSTUCK_FRONT_CLEAR_DIST, 8.0, 1e-6)
        assert_near(Data.UNSTUCK_FRONT_CLEAR_MIN_REV_DIST, 2.6, 1e-6)
        assert_eq(Data.UNSTUCK_FRONT_CLEAR_MIN_REV_MS, 600)
        assert_near(Data.UNSTUCK_REAR_STOP_DIST, 2.5, 1e-6)
        assert_near(Data.UNSTUCK_REAR_RAY_LEN, 6.0, 1e-6)
        assert_eq(Data.UNSTUCK_REVERSE_TIMEOUT_MS, 1800)
        assert_eq(Data.UNSTUCK_REVERSE_STALL_MS, 700)
        assert_near(Data.UNSTUCK_REVERSE_STALL_MIN_DIST, 0.55, 1e-6)
        assert_near(Data.UNSTUCK_STUCK_MAX_SPEED_KMH, 6.0, 1e-6)
        assert_near(Data.UNSTUCK_REVERSE_STALL_MAX_SPEED_KMH, 2.0, 1e-6)
        assert_near(Data.UNSTUCK_PIVOT_DIST, 4.5, 1e-6)
        assert_near(Data.UNSTUCK_PIVOT_ALIGN_DEG, 25.0, 1e-6)
        assert_eq(Data.UNSTUCK_PIVOT_TIMEOUT_MS, 1200)
        assert_near(Data.UNSTUCK_PIVOT_KMH, 32.0, 1e-6)
        assert_eq(Data.UNSTUCK_REPLAN_ATTEMPTS, 2)
        assert_eq(Data.UNSTUCK_REPLAN_WINDOW_MS, 12000)

        -- Driveable LOS & On-Foot Non-Ramming constants
        assert_near(Data.DRIVEABLE_LOS_MAX_DZ, 4.5, 1e-6)
        assert_near(Data.DRIVEABLE_LOS_MAX_DIST, 95.0, 1e-6)
        assert_near(Data.DRIVEABLE_LOS_LATERAL_OFFSET, 1.25, 1e-6)
        assert_near(Data.DRIVEABLE_LOS_Z_OFFSET, 0.45, 1e-6)
        assert_near(Data.DRIVEABLE_LOS_GROUND_NORMAL_Z, 0.75, 1e-6)
        assert_near(Data.ON_FOOT_BRAKE_START_DIST, 35.0, 1e-6)
        assert_near(Data.ON_FOOT_STOP_MIN_DIST, 14.0, 1e-6)
        assert_near(Data.ON_FOOT_STOP_MAX_DIST, 22.0, 1e-6)
    end)

    it("computes adaptive context ray length and normalized ray danger", function()
        local Data = loadData()

        assert_near(Data.computeContextRayLength(0), 8.0, 1e-6)
        assert_near(Data.computeContextRayLength(-15), 8.0, 1e-6)
        assert_near(Data.computeContextRayLength(50), 18.0, 1e-6)
        assert_near(Data.computeContextRayLength(100), 28.0, 1e-6)
        assert_near(Data.computeContextRayLength(180), 28.0, 1e-6)

        assert_near(Data.computeRayDanger(nil, 2.1, 16.0), 0.0, 1e-6)
        assert_near(Data.computeRayDanger(2.1, 2.1, 16.0), 1.0, 1e-6)
        assert_near(Data.computeRayDanger(1.0, 2.1, 16.0), 1.0, 1e-6)
        assert_near(Data.computeRayDanger(16.0, 2.1, 16.0), 0.0, 1e-6)
        assert_near(Data.computeRayDanger(20.0, 2.1, 16.0), 0.0, 1e-6)
        assert_near(Data.computeRayDanger(9.05, 2.1, 16.0), 0.5, 1e-6)
    end)

    it("steers away from a frontal wall toward the clear side with consistent left>0 / right<0 sign", function()
        local Data = loadData()
        local angles = Data.CONTEXT_RAY_ANGLES_FULL -- { -78, -42, -18, 0, 18, 42, 78 }

        -- Verify baseline sign consistency with computeSteerForTarget:
        -- Target due West (-10, 10) from origin facing North (rotZ=0) is to the LEFT -> steer > 0
        local refSteerLeft = Data.computeSteerForTarget(0, 0, 0, -10, 10)
        assert_true(refSteerLeft > 0, "computeSteerForTarget must be positive for left turns")
        local clearLeft = Data.computeContextSteering(angles, { 0, 0, 0, 0, 0, 0, 0 }, 30, 120)
        assert_false(clearLeft.allBlocked)
        assert_true(clearLeft.steer > 0, "positive goalRelDeg (left) must yield steer > 0")
        assert_near(clearLeft.targetKmh, 120, 1e-4)
        assert_near(clearLeft.frontClearRatio, 1.0, 1e-6)

        local clearRight = Data.computeContextSteering(angles, { 0, 0, 0, 0, 0, 0, 0 }, -30, 120)
        assert_true(clearRight.steer < 0, "negative goalRelDeg (right) must yield steer < 0")

        -- Wall blocking center (0) and left (+18, +42) -> must steer RIGHT (steer < 0)
        local wallLeft = Data.computeContextSteering(
            angles,
            { 0.0, 0.0, 0.0, 0.90, 0.85, 0.80, 0.0 },
            0,
            120
        )
        assert_false(wallLeft.allBlocked)
        assert_true(wallLeft.steer < -0.3, "must steer right (< 0) when center+left are blocked")
        assert_true(wallLeft.bestAngleDeg < 0, "bestAngleDeg must be on the negative (right) side")
        assert_true(wallLeft.rightClearScore > wallLeft.leftClearScore)
        assert_true(wallLeft.targetKmh < 120, "frontal danger must reduce targetKmh")
        assert_true(wallLeft.frontClearRatio < 0.2)

        -- Wall blocking center (0) and right (-18, -42) -> must steer LEFT (steer > 0)
        local wallRight = Data.computeContextSteering(
            angles,
            { 0.0, 0.80, 0.85, 0.90, 0.0, 0.0, 0.0 },
            0,
            120
        )
        assert_false(wallRight.allBlocked)
        assert_true(wallRight.steer > 0.3, "must steer left (> 0) when center+right are blocked")
        assert_true(wallRight.bestAngleDeg > 0, "bestAngleDeg must be on the positive (left) side")
        assert_true(wallRight.leftClearScore > wallRight.rightClearScore)
    end)

    it("applies Danger Bleed (0.22) to adjacent rays and detects allBlocked when all rays exceed 0.82", function()
        local Data = loadData()
        local angles = Data.CONTEXT_RAY_ANGLES_FULL -- { -78, -42, -18, 0, 18, 42, 78 }

        -- Narrow gap with partial center obstruction: -18 and +18 are blocked (0.95 each) and center is 0.45.
        -- Danger bleed adds 0.22 * 0.95 + 0.22 * 0.95 = 0.418 -> center = 0.868 > 0.82 -> center is masked!
        local narrowGap = Data.computeContextSteering(
            angles,
            { 0.0, 0.0, 0.95, 0.45, 0.95, 0.0, 0.0 },
            0,
            100
        )
        assert_false(narrowGap.allBlocked)
        assert_true(narrowGap.bestAngleDeg ~= 0, "bleed from +-18 must mask obstructed 0-deg gap")
        assert_true(narrowGap.frontClearRatio < 0.20, "bled frontal clearance must drop below 0.20")

        -- Single obstacle on +18 (0.80) bleeds 0.22 * 0.80 = 0.176 into center (0) and +42, biasing steer right (< 0)
        local sideObstacle = Data.computeContextSteering(
            angles,
            { 0.0, 0.0, 0.0, 0.0, 0.80, 0.0, 0.0 },
            0,
            100
        )
        assert_false(sideObstacle.allBlocked)
        assert_true(sideObstacle.steer < 0, "bleed from +18 must bias steering away to the right")
        assert_near(sideObstacle.frontClearRatio, 1.0 - (0.22 * 0.80), 1e-5)

        -- Sidewalk wall on +42 (1.0) bleeds only 0.22 into +18 (NOT wiping out the smooth +18 lane!)
        local sidewalkWall = Data.computeContextSteering(
            angles,
            { 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0 },
            15,
            100
        )
        assert_false(sidewalkWall.allBlocked)
        assert_near(sidewalkWall.dangers[5], 0.22, 1e-5, "+18 lane must only receive 0.22 bleed from +42")

        -- All rays > 0.82 -> allBlocked == true, targetKmh == 0
        local trapped = Data.computeContextSteering(
            angles,
            { 0.85, 0.88, 0.90, 0.95, 0.90, 0.88, 0.85 },
            0,
            110
        )
        assert_true(trapped.allBlocked)
        assert_near(trapped.targetKmh, 0.0, 1e-6)

        -- Also works cleanly with 3-ray LOD fan
        local lodRes = Data.computeContextSteering(
            Data.CONTEXT_RAY_ANGLES_LOD,
            { 0.90, 0.90, 0.0 },
            0,
            100
        )
        assert_false(lodRes.allBlocked)
        assert_false(lodRes.allFrontalBlocked)
        assert_true(lodRes.steer > 0, "3-ray LOD with right+center blocked must steer left")

        -- allFrontalBlocked checks only frontal rays (|angle| <= 45) with threshold 0.85:
        -- clear +-78 side rays do NOT prevent allFrontalBlocked = true when 0, +-18, +-42 are > 0.85
        local frontalOnly = Data.computeContextSteering(
            angles,
            { 0.0, 0.90, 0.90, 0.92, 0.90, 0.90, 0.0 },
            0,
            110
        )
        assert_false(frontalOnly.allBlocked, "clear +-78 rays must keep allBlocked false")
        assert_true(frontalOnly.allFrontalBlocked, "all frontal rays (|ang|<=45) > 0.85 must set allFrontalBlocked")

        -- Frontal rays at 0.80 (> 0.75 block threshold, <= 0.85 frontal threshold) must NOT set allFrontalBlocked
        local belowFrontalThresh = Data.computeContextSteering(
            angles,
            { 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80 },
            0,
            110
        )
        assert_true(belowFrontalThresh.allBlocked)
        assert_false(belowFrontalThresh.allFrontalBlocked, "0.80 <= 0.85 must not trigger allFrontalBlocked")

        -- 3-ray LOD fan (-42, 0, +42) all > 0.85 -> allFrontalBlocked = true
        local lodFrontal = Data.computeContextSteering(
            Data.CONTEXT_RAY_ANGLES_LOD,
            { 0.90, 0.95, 0.88 },
            0,
            100
        )
        assert_true(lodFrontal.allFrontalBlocked)
    end)

    it("computes Pure Pursuit lookahead, anti-corner-cutting clamp, and distance-weighted corner speed cap", function()
        local Data = loadData()

        -- Corner speed cap breakpoints (P4)
        assert_near(Data.computeCornerSpeedCap(0.0), 185.0, 1e-4)
        assert_near(Data.computeCornerSpeedCap(15.0), 185.0, 1e-4)
        assert_near(Data.computeCornerSpeedCap(45.0), 115.0, 1e-4)
        assert_near(Data.computeCornerSpeedCap(90.0), 54.0, 1e-4)
        assert_near(Data.computeCornerSpeedCap(180.0), 34.0, 1e-4)

        -- Straight path North from (0, 0), rotZ = 0, speed = 50 km/h -> Ld = 8 + 0.22 * 50 = 19.0m
        local straightWps = {
            { x = 0, y = 10 },
            { x = 0, y = 30 },
            { x = 0, y = 60 },
        }
        local gx, gy, nextIdx, capStraight, kappaStraight = Data.computePurePursuitLookahead(
            0, 0, 0, 50, straightWps, 1
        )
        assert_near(gx, 0.0, 1e-4)
        assert_near(gy, 19.0, 1e-4)
        assert_eq(nextIdx, 1)
        assert_near(kappaStraight, 0.0, 1e-5)
        assert_near(capStraight, 185.0, 1e-4)

        -- Distant 90-degree turn (> 48m ahead) at city speed (80 km/h) keeps 185 km/h straightaway cap!
        local distantTurnWps = {
            { x = 0, y = 65 },
            { x = 40, y = 65 },
        }
        local _, _, _, capDistant = Data.computePurePursuitLookahead(0, 0, 0, 80, distantTurnWps, 1)
        assert_near(capDistant, 185.0, 1e-4, "90-degree turn > 48m ahead at 80 km/h must keep 185 km/h cap")

        -- B1 speed-dependent corner braking distance:
        -- 90-degree turn 80m ahead: at 160 km/h (brakeStart ~ 113.24m), ALREADY caps speed well below 185 km/h;
        -- at 60 km/h (brakeStart = 48m), keeps full 185 km/h!
        local turn80Wps = {
            { x = 0, y = 80 },
            { x = 40, y = 80 },
        }
        local _, _, _, cap160At80 = Data.computePurePursuitLookahead(0, 0, 0, 160, turn80Wps, 1)
        local _, _, _, cap60At80 = Data.computePurePursuitLookahead(0, 0, 0, 60, turn80Wps, 1)
        assert_true(
            cap160At80 < 150.0,
            "at 160 km/h approaching a 90-deg turn 80m ahead, speed-dependent cap must drop well below 185 km/h"
        )
        assert_near(cap60At80, 185.0, 1e-4, "at 60 km/h with 90-deg turn 80m ahead, cap must remain 185 km/h")

        -- Dense road nodes (30m spacing) before a 90-deg turn 80m ahead at 160 km/h must also detect & cap
        local denseTurn80Wps = {
            { x = 0, y = 30 },
            { x = 0, y = 60 },
            { x = 0, y = 80 },
            { x = 40, y = 80 },
        }
        local _, _, _, capDense160 = Data.computePurePursuitLookahead(0, 0, 0, 160, denseTurn80Wps, 1)
        assert_true(
            capDense160 < 150.0,
            "dense road nodes leading to a 90-deg turn 80m ahead at 160 km/h must still apply corner braking cap"
        )

        -- Mid-distance 90-degree turn at 32m (midpoint of 16..48m) linearly blends 54 -> 185 = 119.5 km/h
        local midTurnWps = {
            { x = 0, y = 32 },
            { x = 40, y = 32 },
        }
        local _, _, _, capMid = Data.computePurePursuitLookahead(0, 0, 0, 90, midTurnWps, 1)
        assert_near(capMid, 119.5, 1e-4, "90-degree turn at 32m must linearly blend corner cap")

        -- Sharp 90-degree right turn at (0, 15) -> (35, 15), vehicle at (0, 0) (dist = 15m > 9.5m release):
        -- Anti-corner-cutting clamp holds lookahead at corner vertex (0, 15) instead of cutting diagonally!
        local turnWps = {
            { x = 0, y = 5 },
            { x = 0, y = 15 },
            { x = 35, y = 15 },
        }
        local cx, cy, nextIdxTurn, capTurn, kappaClamp = Data.computePurePursuitLookahead(
            0, 0, 0, 50, turnWps, 1
        )
        assert_near(cx, 0.0, 1e-4, "sharp corner >9.5m away must clamp lookahead to corner vertex X")
        assert_near(cy, 15.0, 1e-4, "sharp corner >9.5m away must clamp lookahead to corner vertex Y")
        assert_eq(nextIdxTurn, 2, "wp[1] at 5m (< 8m) must advance nextIdx to 2")
        assert_near(kappaClamp, 0.0, 1e-5)
        assert_near(capTurn, 54.0, 1e-4, "90-degree turn <= 16m ahead must apply full 54 km/h cap")

        -- Once within <= 9.5m of corner vertex (veh at (0, 7), dist = 8m), clamp releases and turns East!
        local tx, ty, _, capClose, kappaTurn = Data.computePurePursuitLookahead(
            0, 7, 0, 50, turnWps, 2
        )
        assert_near(tx, 11.0, 1e-4)
        assert_near(ty, 15.0, 1e-4)
        assert_near(kappaTurn, -(2.0 * 11.0) / (19.0 * 19.0), 1e-5)
        assert_near(capClose, 54.0, 1e-4)

        -- Left 90-degree turn within <= 9.5m of corner vertex: xLocal = -11.0 -> kappa > 0 (LEFT)
        local leftTurnWps = {
            { x = 0, y = 5 },
            { x = 0, y = 15 },
            { x = -35, y = 15 },
        }
        local lx, ly, _, _, kappaLeft = Data.computePurePursuitLookahead(0, 7, 0, 50, leftTurnWps, 2)
        assert_near(lx, -11.0, 1e-4)
        assert_near(ly, 15.0, 1e-4)
        assert_near(kappaLeft, (2.0 * 11.0) / (19.0 * 19.0), 1e-5)

        -- High-speed clamp check: speed = 150 km/h -> Ld clamped at 26.0m
        local _, hy = Data.computePurePursuitLookahead(0, 0, 0, 150, straightWps, 1)
        assert_near(hy, 26.0, 1e-4)
    end)

    it("computes pursuit boost velocity strictly on clean straight high-speed vehicle chases", function()
        local Data = loadData()

        -- Eligible: upright straight cruiser at 90 km/h chasing 150 km/h car 40m away -> boosts by +2.2 km/h
        local nvx, nvy, boosted = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.01,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 1.0, "drive"
        )
        assert_true(boosted, "clean straight vehicle pursuit must boost")
        assert_near(nvx, 0.0, 1e-6)
        assert_near(nvy * 180.0, 92.2, 1e-4)

        -- B2: accepts slightly angled forward velocity within ~18 deg (alignDot >= 0.95) in drive mode
        local spdMta = 90.0 / 180.0
        local _, _, bAligned = Data.computePursuitBoostVelocity(
            spdMta * 0.25, spdMta * 0.9682, 0.0,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 1.0, "drive"
        )
        assert_true(bAligned, "aligned forward velocity (dot >= 0.95) in drive mode must boost")

        -- B2: rejects sideways sliding velocity (dot = 0 < 0.95)
        local _, _, bSideways = Data.computePursuitBoostVelocity(
            spdMta, 0.0, 0.0,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 1.0, "drive"
        )
        assert_false(bSideways, "must NOT boost when sliding sideways (dot < 0.95)")

        -- B2: rejects diagonal drift (dot = 0.90 < 0.95)
        local _, _, bDrift = Data.computePursuitBoostVelocity(
            spdMta * 0.4359, spdMta * 0.90, 0.0,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 1.0, "drive"
        )
        assert_false(bDrift, "must NOT boost while drifting (dot = 0.90 < 0.95)")

        -- B2: rejects reverse velocity (dot = -1 < 0)
        local _, _, bBackwards = Data.computePursuitBoostVelocity(
            0.0, -spdMta, 0.0,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 1.0, "drive"
        )
        assert_false(bBackwards, "must NOT boost while moving in reverse (dot < 0)")

        -- B2: rejects degenerate zero horizontal forward vector
        local _, _, bZeroFwd = Data.computePursuitBoostVelocity(
            0.0, spdMta, 0.0,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 0.0, "drive"
        )
        assert_false(bZeroFwd, "must NOT boost with degenerate zero forward vector")

        -- B2: rejects fsmMode == "pivot" even when driveMode == "drive" and velocity is aligned
        local _, _, bPivot = Data.computePursuitBoostVelocity(
            0.0, spdMta, 0.0,
            90.0, 178.0, 150.0, 40.0, 5.0,
            false, 0.98, true, false, false, "drive",
            0.0, 1.0, "pivot"
        )
        assert_false(bPivot, "must NOT boost during PIVOT_EXIT (fsmMode == 'pivot')")

        -- Rejects sharp turn (absDiff > 18 deg)
        local _, _, bTurn = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.0, 90.0, 178.0, 150.0, 40.0, 22.0,
            false, 0.98, true, false, false, "drive"
        )
        assert_false(bTurn, "must not boost when turning sharply (>18 deg)")

        -- Rejects obstacle present
        local _, _, bObs = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.0, 90.0, 178.0, 150.0, 40.0, 2.0,
            true, 0.98, true, false, false, "drive"
        )
        assert_false(bObs, "must not boost when obstacle detected")

        -- Rejects Rhino (isRhino = true)
        local _, _, bRhino = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.0, 90.0, 178.0, 150.0, 40.0, 2.0,
            false, 0.98, true, true, false, "drive"
        )
        assert_false(bRhino, "must not boost Rhino")

        -- Rejects on-foot target (targetInVeh = false or protectOnFootTarget = true)
        local _, _, bFoot = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.0, 90.0, 178.0, 15.0, 40.0, 2.0,
            false, 0.98, false, false, true, "drive"
        )
        assert_false(bFoot, "must not boost against on-foot target")

        -- Rejects airborne / tilted (upZ < 0.85 or |velZ| >= 0.08)
        local _, _, bAir = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.12, 90.0, 178.0, 150.0, 40.0, 2.0,
            false, 0.98, true, false, false, "drive"
        )
        assert_false(bAir, "must not boost when vertical velocity >= 0.08")
        local _, _, bTilt = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.0, 90.0, 178.0, 150.0, 40.0, 2.0,
            false, 0.70, true, false, false, "drive"
        )
        assert_false(bTilt, "must not boost when upZ < 0.85")

        -- Rejects already at effective cap (targetSpeed = 120 -> boostCap = 155, speed = 154.8 >= 154.5)
        local _, _, bCap = Data.computePursuitBoostVelocity(
            0, 154.8 / 180.0, 0.0, 154.8, 180.0, 120.0, 40.0, 2.0,
            false, 0.98, true, false, false, "drive"
        )
        assert_false(bCap, "must not boost when already within 0.5 km/h of effectiveCap")

        -- Rejects non-drive mode, low speed (<35), and close range (<=18m)
        local _, _, bRev = Data.computePursuitBoostVelocity(
            0, 60.0 / 180.0, 0.0, 60.0, 170.0, 120.0, 40.0, 2.0,
            false, 0.98, true, false, false, "reverse"
        )
        assert_false(bRev)
        local _, _, bSlow = Data.computePursuitBoostVelocity(
            0, 30.0 / 180.0, 0.0, 30.0, 170.0, 120.0, 40.0, 2.0,
            false, 0.98, true, false, false, "drive"
        )
        assert_false(bSlow)
        local _, _, bClose = Data.computePursuitBoostVelocity(
            0, 90.0 / 180.0, 0.0, 90.0, 170.0, 120.0, 18.0, 2.0,
            false, 0.98, true, false, false, "drive"
        )
        assert_false(bClose)
    end)

    it("executes full K-Turn Unstuck FSM (DRIVE -> STUCK_CHECK -> REVERSE_COMMIT -> PIVOT_EXIT -> DRIVE)", function()
        local Data = loadData()

        -- Tick 0: initialize in DRIVE at (0, 0)
        local st, out = Data.stepUnstuckFsm(nil, {
            nowMs = 1000,
            x = 0,
            y = 0,
            speedKmh = 2,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 3.0,
            rearClearDist = nil,
            leftClearScore = 0.2,
            rightClearScore = 0.9,
            headingDeg = 0,
            desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")
        assert_false(out.castRearRay)
        assert_false(out.requestReplan)

        -- Tick 1 (+800ms): displacement 0.5m (< 1.5m in >= 750ms) -> DRIVE -> STUCK_CHECK
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 1800,
            x = 0,
            y = 0.5,
            speedKmh = 1.5,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 2.5,
            rearClearDist = nil,
            leftClearScore = 0.2,
            rightClearScore = 0.9,
            headingDeg = 0,
            desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "STUCK_CHECK")
        assert_eq(out.mode, "drive")
        assert_false(out.castRearRay)

        -- Tick 2 (+550ms in STUCK_CHECK >= 500ms): still < 2.0m displacement -> REVERSE_COMMIT
        -- Right is freer (0.9 > 0.2) -> reverseSteer = +1.0 (vehicle_left swings nose RIGHT)
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 2350,
            x = 0,
            y = 0.7,
            speedKmh = 0.5,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 2.0,
            rearClearDist = nil,
            leftClearScore = 0.2,
            rightClearScore = 0.9,
            headingDeg = 0,
            desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "REVERSE_COMMIT")
        assert_eq(out.mode, "reverse")
        assert_near(out.steer, 1.0, 1e-6)
        assert_true(out.castRearRay)
        assert_eq(out.attempts, 1)
        assert_false(out.requestReplan)
        assert_not_nil(st.escapeHeadingDeg)

        -- Tick 3: backed up 2.0m (< 5.0m), rear clear 5.0m (>= 2.5m), front 4.0m (< 8.0m) -> stays in REVERSE_COMMIT
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 2850,
            x = 0,
            y = -1.3,
            speedKmh = 15,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 4.0,
            rearClearDist = 5.0,
            leftClearScore = 0.2,
            rightClearScore = 0.9,
            headingDeg = 340,
            desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "REVERSE_COMMIT")
        assert_eq(out.mode, "reverse")
        assert_true(out.castRearRay)

        -- Tick 4: backed up 5.1m (>= 5.0m) -> transitions to PIVOT_EXIT
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 3250,
            x = 0,
            y = -4.4,
            speedKmh = 18,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 5.0,
            rearClearDist = 5.0,
            leftClearScore = 0.2,
            rightClearScore = 0.9,
            headingDeg = 345,
            desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "PIVOT_EXIT")
        assert_eq(out.mode, "pivot")
        assert_false(out.castRearRay)
        assert_near(out.targetKmh, Data.UNSTUCK_PIVOT_KMH, 1e-6)
        assert_true(out.steer < 0, "pivot exit must steer right (< 0) toward escape heading")

        -- Tick 5: advanced 4.6m (>= 4.5m) -> transitions back to DRIVE
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 3750,
            x = 4.0,
            y = -2.1,
            speedKmh = 25,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 15.0,
            rearClearDist = nil,
            leftClearScore = 0.8,
            rightClearScore = 0.9,
            headingDeg = 320,
            desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")
        assert_false(out.castRearRay)
    end)

    it("aborts REVERSE_COMMIT on rear < 2.5m, alternates on symmetric stuckAgain, and replans on 2nd attempt",
        function()
            local Data = loadData()

            -- Left is freer (0.95 > 0.15) -> reverseSteer must be -1.0 (vehicle_right swings nose LEFT)
            local st = Data.stepUnstuckFsm(nil, {
                nowMs = 1000,
                x = 10,
                y = 10,
                speedKmh = 0,
                wantsMove = true,
                allFrontalBlocked = true,
                frontClearDist = 1.5,
                rearClearDist = nil,
                leftClearScore = 0.95,
                rightClearScore = 0.15,
                headingDeg = 0,
                desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "STUCK_CHECK")

            local out
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2050,
                x = 10,
                y = 10.1,
                speedKmh = 0,
                wantsMove = true,
                allFrontalBlocked = true,
                frontClearDist = 1.5,
                rearClearDist = nil,
                leftClearScore = 0.95,
                rightClearScore = 0.15,
                headingDeg = 0,
                desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_near(out.steer, -1.0, 1e-6)
            assert_eq(out.attempts, 1)
            assert_false(out.requestReplan)

            -- Rear wall at 1.9m (< 2.5m) -> abort reverse immediately into PIVOT_EXIT
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2200,
                x = 10,
                y = 9.5,
                speedKmh = 8,
                wantsMove = true,
                allFrontalBlocked = false,
                frontClearDist = 3.0,
                rearClearDist = 1.9,
                leftClearScore = 0.95,
                rightClearScore = 0.15,
                headingDeg = 5,
                desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "PIVOT_EXIT")
            assert_eq(out.mode, "pivot")
            assert_false(out.castRearRay)

            -- Gets stuck again during PIVOT_EXIT with symmetric sides (0.5 vs 0.5) within < 12s ->
            -- re-enters REVERSE_COMMIT, inverts steer (-1.0 -> +1.0), increments attempts to 2, and emits requestReplan
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2600,
                x = 10,
                y = 9.7,
                speedKmh = 1,
                wantsMove = true,
                allFrontalBlocked = true,
                frontClearDist = 1.2,
                rearClearDist = nil,
                leftClearScore = 0.5,
                rightClearScore = 0.5,
                headingDeg = 8,
                desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_eq(out.mode, "reverse")
            assert_near(out.steer, 1.0, 1e-6)
            assert_eq(out.attempts, 2)
            assert_true(out.requestReplan, "2nd unstuck attempt within 12s must signal requestReplan = true")
        end
    )

    it("enforces on-foot ramming exclusively for Rhino (432) and decelerates cruisers between 35m and 14m", function()
        local Data = loadData()

        assert_true(Data.isOnFootRammingAllowed(432))
        assert_false(Data.isOnFootRammingAllowed(596))
        assert_false(Data.isOnFootRammingAllowed(597))
        assert_false(Data.isOnFootRammingAllowed(427))
        assert_false(Data.isOnFootRammingAllowed(490))
        assert_false(Data.isOnFootRammingAllowed(470))
        assert_false(Data.isOnFootRammingAllowed(nil))

        -- Approach speed curve for normal cruiser against on-foot target
        local spd45 = Data.computeOnFootApproachSpeed(45.0, 125.0)
        local spd35 = Data.computeOnFootApproachSpeed(35.0, 125.0)
        local spd28 = Data.computeOnFootApproachSpeed(28.0, 125.0)
        local spd22 = Data.computeOnFootApproachSpeed(22.0, 125.0)
        local spd18 = Data.computeOnFootApproachSpeed(18.0, 125.0)
        local spd14 = Data.computeOnFootApproachSpeed(14.0, 125.0)
        local spd8 = Data.computeOnFootApproachSpeed(8.0, 125.0)

        assert_near(spd45, 125.0, 1e-4)
        assert_near(spd35, 125.0, 1e-4)
        assert_true(spd28 < spd35 and spd28 > spd22, "must decelerate progressively between 35m and 22m")
        assert_true(spd22 <= Data.DISMOUNT_VEH_MAX_SPEED_KMH + 1e-4, "must reach dismount speed at 22m")
        assert_true(spd18 < spd22 and spd18 > 0, "must keep decelerating inside 14..22m dismount band")
        assert_near(spd14, 0.0, 1e-6)
        assert_near(spd8, 0.0, 1e-6)
    end)

    it("handles K-Turn recovery, frontClear/timeout exits, alignment exit, and 12s replan window expiry", function()
        local Data = loadData()

        -- STUCK_CHECK -> DRIVE recovery when displacement >= 2.0m
        local st, out = Data.stepUnstuckFsm(nil, {
            nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.0, rearClearDist = nil, leftClearScore = 0.5, rightClearScore = 0.5,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "STUCK_CHECK")
        assert_eq(out.mode, "drive")
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 1400, x = 0, y = 2.5, speedKmh = 20, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 12.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")

        -- REVERSE_COMMIT -> PIVOT_EXIT on frontClearDist >= 8.0m (>= 2.6m revDist), then PIVOT_EXIT -> DRIVE on align
        st = Data.stepUnstuckFsm(nil, {
            nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        st = Data.stepUnstuckFsm(st, {
            nowMs = 1550, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "REVERSE_COMMIT")
        st = Data.stepUnstuckFsm(st, {
            nowMs = 2200, x = 0, y = -2.7, speedKmh = 12, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 8.2, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 340, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "PIVOT_EXIT")
        -- Align within <= 25 deg of escapeHeadingDeg (305 deg -> 320 deg is 15 deg diff)
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 2400, x = 0.5, y = -2.2, speedKmh = 25, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 12.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 320, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")

        -- Attempt > 12s later expires previous attempt so attempts resets to 1 and requestReplan is false
        st = Data.stepUnstuckFsm(st, {
            nowMs = 15000, x = 0.5, y = -2.2, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.0, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 15550, x = 0.5, y = -2.2, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.0, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "REVERSE_COMMIT")
        assert_eq(out.attempts, 1)
        assert_false(out.requestReplan)

        -- REVERSE_COMMIT timeout (>= 1800ms) -> PIVOT_EXIT -> timeout (>= 1200ms) -> DRIVE
        st = Data.stepUnstuckFsm(st, {
            nowMs = 17400, x = 0.5, y = -3.7, speedKmh = 5, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 4.0, rearClearDist = 5.0, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 350, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "PIVOT_EXIT")
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 18650, x = 0.5, y = -2.0, speedKmh = 20, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 8.5, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 350, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")
    end)

    it("exits REVERSE_COMMIT cleanly on stall-entry frontClear (>=2.6m), frontal-block min rev, and reverseStalled",
        function()
            local Data = loadData()

            -- 1) Stall entry (allFrontalBlocked = false) with clear front ray (frontClearDist = 8.5m):
            local st = Data.stepUnstuckFsm(nil, {
                nowMs = 1000, x = 0, y = 0, speedKmh = 1, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = nil, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "DRIVE")

            -- Stall for 800ms (>= 750ms, < 1.5m displacement) -> STUCK_CHECK
            st = Data.stepUnstuckFsm(st, {
                nowMs = 1800, x = 0, y = 0.2, speedKmh = 1, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = nil, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "STUCK_CHECK")

            -- Confirm stuck after 550ms (>= 500ms) -> REVERSE_COMMIT with enteredByFrontalBlock == false
            local out
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2350, x = 0, y = 0.3, speedKmh = 0.5, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = nil, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_eq(out.mode, "reverse")
            assert_false(st.enteredByFrontalBlock == true)

            -- Next tick (+120ms, revDist = 1.6m < 2.6m) with frontClearDist = 8.5: MUST STAY in REVERSE_COMMIT!
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2470, x = 0, y = -1.3, speedKmh = 12, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = 6.0, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 358, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT", "stall entry must not exit REVERSE_COMMIT before backing up 2.6m")
            assert_eq(out.mode, "reverse")

            -- Once backed up >= 2.6m (revDist = 2.7m) with wide-open front (8.5 >= 8.0) -> exits cleanly to PIVOT_EXIT!
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2750, x = 0, y = -2.4, speedKmh = 15, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = 6.0, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 350, desiredHeadingDeg = 0,
            })
            assert_eq(
                st.state,
                "PIVOT_EXIT",
                "stall entry must exit REVERSE_COMMIT once revDist >= 2.6m and front >= 8.0m"
            )
            assert_eq(out.mode, "pivot")

            -- 2) Frontal-block entry (allFrontalBlocked = true): must NOT exit on frontClearDist >= 8.0
            -- before revDist >= 2.6m or elapsed >= 600ms
            local st2 = Data.stepUnstuckFsm(nil, {
                nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            st2 = Data.stepUnstuckFsm(st2, {
                nowMs = 1550, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st2.state, "REVERSE_COMMIT")
            assert_true(st2.enteredByFrontalBlock == true)

            -- Too early (+400ms < 600ms, 1.0m < 2.6m): stays in REVERSE_COMMIT even with frontClearDist = 8.5
            st2 = Data.stepUnstuckFsm(st2, {
                nowMs = 1950, x = 0, y = -1.0, speedKmh = 10, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 355, desiredHeadingDeg = 0,
            })
            assert_eq(st2.state, "REVERSE_COMMIT", "frontal-block entry requires >=2.6m or >=600ms before frontClear")

            -- Elapsed >= 600ms with frontClearDist = 8.5 -> exits to PIVOT_EXIT
            st2 = Data.stepUnstuckFsm(st2, {
                nowMs = 2200, x = 0, y = -1.8, speedKmh = 10, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.5, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 345, desiredHeadingDeg = 0,
            })
            assert_eq(st2.state, "PIVOT_EXIT")

            -- 3) Reverse-stall abort: wedged reversing (<0.55m after >=700ms) -> exits to PIVOT_EXIT
            local st3 = Data.stepUnstuckFsm(nil, {
                nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            st3 = Data.stepUnstuckFsm(st3, {
                nowMs = 1550, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st3.state, "REVERSE_COMMIT")
            -- +750ms (>= 700ms), revDist = 0.30m (< 0.55m), front blocked (2.0m), rear clear (6.0m) -> aborts!
            st3, out = Data.stepUnstuckFsm(st3, {
                nowMs = 2300, x = 0, y = -0.30, speedKmh = 0.5, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 2.0, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(
                st3.state,
                "PIVOT_EXIT",
                "reverseStalled (>=700ms with <0.55m) must abort REVERSE_COMMIT immediately"
            )
            assert_eq(out.mode, "pivot")
        end
    )

    it("[P4-Fix B3] gates STUCK_CHECK and reverseStalled by speedKmh for heavy accelerating vehicles", function()
        local Data = loadData()

        -- 1) Heavy truck pulling away: disp = 0.8m (< 1.5m) after 800ms (>= 750ms) but speedKmh = 6.5 (>= 6.0):
        -- MUST stay in DRIVE and reset anchor instead of entering STUCK_CHECK!
        local st = Data.stepUnstuckFsm(nil, {
            nowMs = 1000, x = 0, y = 0, speedKmh = 0.0, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 15.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        local out
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 1800, x = 0, y = 0.8, speedKmh = 6.5, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 15.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE", "accelerating heavy vehicle (>= 6.0 km/h) must NOT enter STUCK_CHECK")
        assert_eq(out.mode, "drive")
        assert_near(st.anchorY, 0.8, 1e-4, "anchorY must reset when speed gate prevents STUCK_CHECK")
        assert_eq(st.anchorMs, 1800, "anchorMs must reset when speed gate prevents STUCK_CHECK")

        -- Exact boundary speedKmh = 6.0 also stays in DRIVE
        st = Data.stepUnstuckFsm(st, {
            nowMs = 2600, x = 0, y = 1.4, speedKmh = 6.0, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 15.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE", "speedKmh == 6.0 must stay in DRIVE")

        -- Below 6.0 km/h (5.5 km/h) with < 1.5m disp over >= 750ms -> DOES enter STUCK_CHECK
        st = Data.stepUnstuckFsm(st, {
            nowMs = 3400, x = 0, y = 1.8, speedKmh = 5.5, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 15.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "STUCK_CHECK", "truly stalled vehicle (< 6.0 km/h) must enter STUCK_CHECK")

        -- 2) allFrontalBlocked at >= 12.0 km/h does not immediately trigger STUCK_CHECK; < 12.0 km/h does
        local stFront = Data.stepUnstuckFsm(nil, {
            nowMs = 1000, x = 0, y = 0, speedKmh = 18.0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 2.0, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(stFront.state, "DRIVE", "allFrontalBlocked at >= 12 km/h must not immediately trigger STUCK_CHECK")
        stFront = Data.stepUnstuckFsm(stFront, {
            nowMs = 1120, x = 0, y = 0.4, speedKmh = 8.0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.8, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(stFront.state, "STUCK_CHECK", "allFrontalBlocked at < 12 km/h must enter STUCK_CHECK")

        -- 3) reverseStalled speed gate: in REVERSE_COMMIT with revElapsed >= 700ms and revDist < 0.55m,
        -- if speedKmh >= 2.0 (picking up reverse speed), MUST stay in REVERSE_COMMIT!
        local stRev = Data.stepUnstuckFsm(nil, {
            nowMs = 1000, x = 0, y = 0, speedKmh = 0.0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        stRev = Data.stepUnstuckFsm(stRev, {
            nowMs = 1550, x = 0, y = 0, speedKmh = 0.0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(stRev.state, "REVERSE_COMMIT")

        -- +750ms, revDist = 0.30m (< 0.55m), speedKmh = 2.5 (>= 2.0) -> stays in REVERSE_COMMIT!
        stRev, out = Data.stepUnstuckFsm(stRev, {
            nowMs = 2300, x = 0, y = -0.30, speedKmh = 2.5, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 2.0, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(
            stRev.state,
            "REVERSE_COMMIT",
            "picking up reverse speed (>= 2.0 km/h) must NOT abort REVERSE_COMMIT as stalled"
        )
        assert_eq(out.mode, "reverse")

        -- Once speed drops < 2.0 km/h (1.2 km/h) while still < 0.55m -> DOES abort to PIVOT_EXIT
        stRev, out = Data.stepUnstuckFsm(stRev, {
            nowMs = 2420, x = 0, y = -0.35, speedKmh = 1.2, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 2.0, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(stRev.state, "PIVOT_EXIT", "truly stalled reverse (< 2.0 km/h) must abort to PIVOT_EXIT")
        assert_eq(out.mode, "pivot")
    end)

    it("[Spec A2-Fix B1] computeInitialWaypointIndex advances by segment progress and preserves path for U-turn",
        function()
            local Data = loadData()

            -- 1) Cruiser at (0, 12) facing North on wp1=(0,0) -> wp2=(0,50):
            -- Closer to wp1 (12m) than wp2 (38m), but segProgress = 12*50 = +600 > 0 -> returns 2 (no U-turn!)
            local passedWp1Path = {
                { x = 0, y = 0 },
                { x = 0, y = 50 },
            }
            assert_eq(
                Data.computeInitialWaypointIndex(passedWp1Path, 0, 12, 0, 9.0),
                2,
                "cruiser past wp[1] along wp1->wp2 must advance to 2 even when closer to wp[1]"
            )

            -- 2) Cruiser at (0, 0) facing South (rz=180) with wp1=(0,10) -> wp2=(0,60):
            -- segProgress = (-10)*50 = -500 <= 0 -> returns 1 (does NOT drop path!)
            local northPath = {
                { x = 0, y = 10 },
                { x = 0, y = 60 },
                { x = 0, y = 110 },
            }
            assert_eq(
                Data.computeInitialWaypointIndex(northPath, 0, 0, 180, 9.0),
                1,
                "cruiser before wp[1] facing South must keep wp[1] to U-turn onto Northbound path"
            )

            -- 3) Cruiser already passed wp[1] AND wp[2] heading toward wp[3] -> advances cleanly to 3
            assert_eq(
                Data.computeInitialWaypointIndex(northPath, 0, 72, 0, 9.0),
                3,
                "cruiser past wp[1] and wp[2] heading toward wp[3] must advance to 3"
            )

            -- 4) Single/final waypoint behind cruiser facing away: MUST keep 1 unless dist < reach
            local singlePath = { { x = 0, y = 20 } }
            assert_eq(Data.computeInitialWaypointIndex(singlePath, 0, 0, 180, 9.0), 1)
            assert_eq(Data.computeInitialWaypointIndex(singlePath, 0, 15, 180, 9.0), 2)

            -- 5) Approaching a 90-degree corner orthogonally (segProgress == 0) stays at wp[1]
            local cornerPath = {
                { x = 0, y = 20 },
                { x = 40, y = 20 },
            }
            assert_eq(Data.computeInitialWaypointIndex(cornerPath, 0, 0, 0, 9.0), 1)

            -- 6) Cruiser already past wp[1] and within reach of final waypoint -> returns #waypoints + 1
            local shortPath = {
                { x = 0, y = 20 },
                { x = 0, y = 50 },
            }
            assert_eq(
                Data.computeInitialWaypointIndex(shortPath, 0, 46, 0, 9.0),
                3,
                "arriving within reach of final waypoint must return #waypoints + 1"
            )
        end
    )

    it("[Spec A2] computeContextRayLengthForAngle shortens wide rays while keeping center ray full length",
        function()
            local Data = loadData()

            -- Base = 20.0m: 0 deg = 20.0m, +-18 = 17.0m, +-42 = 11.0m, +-78 = 6.4m (<= 0.35 * base = 7.0m)
            assert_near(Data.computeContextRayLengthForAngle(0, 20.0), 20.0, 1e-6)
            assert_near(Data.computeContextRayLengthForAngle(18, 20.0), 17.0, 1e-6)
            assert_near(Data.computeContextRayLengthForAngle(-18, 20.0), 17.0, 1e-6)
            assert_near(Data.computeContextRayLengthForAngle(42, 20.0), 11.0, 1e-6)
            assert_near(Data.computeContextRayLengthForAngle(-42, 20.0), 11.0, 1e-6)
            local sideLen = Data.computeContextRayLengthForAngle(78, 20.0)
            assert_near(sideLen, 6.4, 1e-6)
            assert_true(sideLen <= 0.35 * 20.0, "+-78 ray must be <= 0.35 * base so 8m sidewalk buildings don't hit")
            assert_near(Data.computeContextRayLengthForAngle(-78, 20.0), sideLen, 1e-6)

            -- Clamps to minimum floors at low speed (base = 8.0m)
            assert_near(Data.computeContextRayLengthForAngle(0, 8.0), 8.0, 1e-6)
            assert_near(Data.computeContextRayLengthForAngle(42, 8.0), 6.0, 1e-6)
            assert_near(Data.computeContextRayLengthForAngle(78, 8.0), 4.5, 1e-6)

            -- Building 8m to the side along +-78 deg at base = 20m is beyond 6.4m -> zero false blocking!
            assert_near(Data.computeRayDanger(8.0, Data.OBSTACLE_RAY_START_DIST, sideLen), 0.0, 1e-6)
        end
    )

    it("[Spec A2-Fix B3] exposes maxFrontalDanger on +-18/+-42 hits and flips smoothSteer sign immediately",
        function()
            local Data = loadData()
            local angles = Data.CONTEXT_RAY_ANGLES_FULL -- { -78, -42, -18, 0, 18, 42, 78 }

            -- 1) Side frontal obstacle on +18 (0.75) while center 0 deg raw danger is 0.0:
            -- maxFrontalDanger must capture 0.75 even though frontClearRatio stays high (~0.835).
            local hit18 = Data.computeContextSteering(angles, { 0.0, 0.0, 0.0, 0.0, 0.75, 0.0, 0.0 }, 0, 100)
            assert_near(hit18.maxFrontalDanger, 0.75, 1e-6)
            assert_true(hit18.frontClearRatio > 0.80)

            -- 2) Side frontal obstacle on -42 (0.60) while 0 deg is completely clear (frontClearRatio == 1.0):
            local hit42 = Data.computeContextSteering(angles, { 0.0, 0.60, 0.0, 0.0, 0.0, 0.0, 0.0 }, 0, 100)
            assert_near(hit42.maxFrontalDanger, 0.60, 1e-6)
            assert_near(hit42.frontClearRatio, 1.0, 1e-6)

            -- 3) Outer +-78 ray (0.95) does not directly count as |ang|<=45 (only its 0.22 bleed onto +-42 does)
            local hit78 = Data.computeContextSteering(angles, { 0.95, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 }, 0, 100)
            assert_near(hit78.maxFrontalDanger, 0.22 * 0.95, 1e-6)

            -- 4) allBlocked return table also exposes maxFrontalDanger
            local trapped = Data.computeContextSteering(
                angles,
                { 0.85, 0.88, 0.90, 0.95, 0.90, 0.88, 0.85 },
                0,
                110
            )
            assert_true(trapped.allBlocked)
            assert_near(trapped.maxFrontalDanger, 1.0, 1e-6)

            -- 5) smoothSteer: nil or non-finite prevSteer returns clamped target directly
            assert_near(Data.smoothSteer(nil, 1.5, 0.0), 1.0, 1e-6)
            assert_near(Data.smoothSteer(0 / 0, -0.8, 0.0), -0.8, 1e-6)

            -- Clear driving (frontalDanger <= 0.35, no obstacle sign flip): max delta = 0.38
            assert_near(Data.smoothSteer(0.0, 1.0, 0.0), 0.38, 1e-6)
            assert_near(Data.smoothSteer(0.0, -1.0, 0.35), -0.38, 1e-6)
            assert_near(Data.smoothSteer(0.20, 0.35, 0.10), 0.35, 1e-6)
            assert_near(Data.smoothSteer(0.8, -0.8, 0.0), 0.42, 1e-6)

            -- Urgent obstacle avoidance without sign flip (frontalDanger > 0.35): max delta = 0.72
            assert_near(Data.smoothSteer(0.0, 1.0, 0.45), 0.72, 1e-6)

            -- Sign-flip obstacle bypass: NEVER keep turning into an obstacle on the first tick!
            local flipHigh = Data.smoothSteer(0.8, -0.8, 0.50)
            assert_true(flipHigh < 0.0, "smoothSteer(0.8, -0.8, 0.50) must flip < 0 on the very first tick")
            assert_near(flipHigh, -0.8, 1e-6)

            local flipMod = Data.smoothSteer(0.8, -0.8, 0.25)
            assert_true(flipMod < 0.0, "smoothSteer(0.8, -0.8, 0.25) must cross zero immediately on sign flip")
        end
    )

    it("[Spec A2] stepUnstuckFsm PIVOT_EXIT stuckAgain preserves clearly open side and alternates only when symmetric",
        function()
            local Data = loadData()

            -- Case 1: Right is clearly open (rightClear=0.9, leftClear=0.1) -> reverseSteer = +1.0 (nose RIGHT).
            local st = Data.stepUnstuckFsm(nil, {
                nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.1, rightClearScore = 0.9,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            local out
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 1600, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.1, rightClearScore = 0.9,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_near(out.steer, 1.0, 1e-6)

            -- Transition into PIVOT_EXIT via rear wall < 2.5m
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 1800, x = 0, y = -1.0, speedKmh = 5, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 3.0, rearClearDist = 1.8, leftClearScore = 0.1, rightClearScore = 0.9,
                headingDeg = 350, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "PIVOT_EXIT")
            -- Pivot steer uses sharper / 28.0 scaling (escapeHeadingDeg = 305, diff = -45 -> -1.0)
            assert_near(out.steer, -1.0, 1e-6)

            -- Gets stuck again in PIVOT_EXIT while right is STILL clearly open (0.9 vs 0.1, diff=0.8 >= 0.15):
            -- MUST keep swinging nose right (+1.0) instead of blindly inverting into the left wall!
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2100, x = 0, y = -0.8, speedKmh = 1, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.2, rearClearDist = nil, leftClearScore = 0.1, rightClearScore = 0.9,
                headingDeg = 350, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_near(out.steer, 1.0, 1e-6, "must keep swinging nose toward open right side instead of left wall")
            assert_eq(out.attempts, 2)
            assert_true(out.requestReplan)

            -- Case 2: Symmetric clearance (0.5 vs 0.5, diff=0 < 0.15) -> MUST alternate (+1.0 -> -1.0)!
            st = Data.stepUnstuckFsm(st, {
                nowMs = 2300, x = 0, y = -1.5, speedKmh = 5, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 3.0, rearClearDist = 1.5, leftClearScore = 0.5, rightClearScore = 0.5,
                headingDeg = 345, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "PIVOT_EXIT")
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2600, x = 0, y = -1.4, speedKmh = 1, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.2, rearClearDist = nil, leftClearScore = 0.5, rightClearScore = 0.5,
                headingDeg = 345, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_near(out.steer, -1.0, 1e-6, "symmetric clearance must alternate reverseSteer (+1.0 -> -1.0)")
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
