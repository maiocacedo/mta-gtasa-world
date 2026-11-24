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
        assert_near(Data.CONTEXT_RAY_MIN_LEN, 8.0, 1e-6)
        assert_near(Data.CONTEXT_RAY_MAX_LEN, 24.0, 1e-6)
        assert_near(Data.CONTEXT_RAY_SPEED_FACTOR, 0.16, 1e-6)
        assert_near(Data.CONTEXT_DANGER_BLEED, 0.45, 1e-6)
        assert_near(Data.CONTEXT_DANGER_BLOCK_THRESHOLD, 0.75, 1e-6)
        assert_near(Data.CONTEXT_FRONTAL_BLOCK_THRESHOLD, 0.85, 1e-6)
        assert_near(Data.CONTEXT_LOD_DIST, 100.0, 1e-6)
        assert_near(Data.CONTEXT_LOD_EXPAND_DIST, 90.0, 1e-6)
        assert_eq(Data.CONTEXT_LOD_CLEAR_TICKS, 3)

        -- Pure Pursuit constants
        assert_near(Data.PURE_PURSUIT_MIN_LD, 8.0, 1e-6)
        assert_near(Data.PURE_PURSUIT_MAX_LD, 26.0, 1e-6)
        assert_near(Data.PURE_PURSUIT_SPEED_FACTOR, 0.22, 1e-6)

        -- K-Turn Unstuck FSM constants
        assert_eq(Data.UNSTUCK_PROGRESS_WINDOW_MS, 1100)
        assert_near(Data.UNSTUCK_MIN_DISPLACEMENT, 1.5, 1e-6)
        assert_near(Data.UNSTUCK_RECOVER_DISPLACEMENT, 2.0, 1e-6)
        assert_eq(Data.UNSTUCK_CONFIRM_MS, 1000)
        assert_near(Data.UNSTUCK_REVERSE_DIST, 6.5, 1e-6)
        assert_near(Data.UNSTUCK_FRONT_CLEAR_DIST, 7.5, 1e-6)
        assert_near(Data.UNSTUCK_REAR_STOP_DIST, 2.5, 1e-6)
        assert_near(Data.UNSTUCK_REAR_RAY_LEN, 6.0, 1e-6)
        assert_eq(Data.UNSTUCK_REVERSE_TIMEOUT_MS, 3200)
        assert_near(Data.UNSTUCK_PIVOT_DIST, 4.5, 1e-6)
        assert_near(Data.UNSTUCK_PIVOT_ALIGN_DEG, 25.0, 1e-6)
        assert_eq(Data.UNSTUCK_PIVOT_TIMEOUT_MS, 1400)
        assert_near(Data.UNSTUCK_PIVOT_KMH, 42.0, 1e-6)
        assert_eq(Data.UNSTUCK_REPLAN_ATTEMPTS, 2)
        assert_eq(Data.UNSTUCK_REPLAN_WINDOW_MS, 12000)

        -- Driveable LOS & On-Foot Non-Ramming constants
        assert_near(Data.DRIVEABLE_LOS_MAX_DZ, 4.5, 1e-6)
        assert_near(Data.DRIVEABLE_LOS_MAX_DIST, 95.0, 1e-6)
        assert_near(Data.DRIVEABLE_LOS_LATERAL_OFFSET, 0.95, 1e-6)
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
        assert_near(Data.computeContextRayLength(50), 16.0, 1e-6)
        assert_near(Data.computeContextRayLength(100), 24.0, 1e-6)
        assert_near(Data.computeContextRayLength(180), 24.0, 1e-6)

        assert_near(Data.computeRayDanger(nil, 3.2, 16.0), 0.0, 1e-6)
        assert_near(Data.computeRayDanger(3.2, 3.2, 16.0), 1.0, 1e-6)
        assert_near(Data.computeRayDanger(1.0, 3.2, 16.0), 1.0, 1e-6)
        assert_near(Data.computeRayDanger(16.0, 3.2, 16.0), 0.0, 1e-6)
        assert_near(Data.computeRayDanger(20.0, 3.2, 16.0), 0.0, 1e-6)
        assert_near(Data.computeRayDanger(9.6, 3.2, 16.0), 0.5, 1e-6)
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

    it("applies Danger Bleed (0.45) to adjacent rays and detects allBlocked when all rays exceed 0.75", function()
        local Data = loadData()
        local angles = Data.CONTEXT_RAY_ANGLES_FULL -- { -78, -42, -18, 0, 18, 42, 78 }

        -- Narrow gap: -18 and +18 are blocked (0.9 each) while center raw danger is 0.0.
        -- Danger bleed adds 0.45 * 0.9 + 0.45 * 0.9 = 0.81 > 0.75 into center -> center is masked!
        local narrowGap = Data.computeContextSteering(
            angles,
            { 0.0, 0.0, 0.90, 0.0, 0.90, 0.0, 0.0 },
            0,
            100
        )
        assert_false(narrowGap.allBlocked)
        assert_true(narrowGap.bestAngleDeg ~= 0, "bleed from +-18 must mask narrow 0-deg gap")
        assert_true(narrowGap.frontClearRatio < 0.25, "bled frontal clearance must drop below 0.25")

        -- Single obstacle on +18 (0.8) bleeds 0.36 into center (0) and +42, biasing steer right (< 0)
        local sideObstacle = Data.computeContextSteering(
            angles,
            { 0.0, 0.0, 0.0, 0.0, 0.80, 0.0, 0.0 },
            0,
            100
        )
        assert_false(sideObstacle.allBlocked)
        assert_true(sideObstacle.steer < 0, "bleed from +18 must bias steering away to the right")
        assert_true(sideObstacle.frontClearRatio <= 0.65, "center ray must inherit 0.45 * 0.8 = 0.36 bleed")

        -- All rays > 0.75 -> allBlocked == true, targetKmh == 0
        local trapped = Data.computeContextSteering(
            angles,
            { 0.80, 0.85, 0.90, 0.95, 0.90, 0.85, 0.80 },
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

    it("computes Pure Pursuit lookahead interpolation, curvature, and 90-degree corner braking cap", function()
        local Data = loadData()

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
        assert_true(capStraight >= 120.0, "straight polyline must allow high speed")

        -- Polylinha with 90-degree right turn at (0, 15) -> (35, 15), speed = 50 km/h (Ld = 19.0m)
        -- 15m to wp[2] + 4m along wp[2]->wp[3] => lookahead at (4, 15)
        local turnWps = {
            { x = 0, y = 5 },
            { x = 0, y = 15 },
            { x = 35, y = 15 },
        }
        local tx, ty, nextIdxTurn, capTurn, kappaTurn = Data.computePurePursuitLookahead(
            0, 0, 0, 50, turnWps, 1
        )
        assert_near(tx, 4.0, 1e-4)
        assert_near(ty, 15.0, 1e-4)
        assert_eq(nextIdxTurn, 2, "wp[1] at 5m (< 8m) must advance nextIdx to 2")
        -- xLocal = +4.0 (East = Right), Ld = 19.0 -> kappa = -(2*4) / 361 (< 0 for RIGHT, + = LEFT / - = RIGHT)
        assert_near(kappaTurn, -(2.0 * 4.0) / (19.0 * 19.0), 1e-5)
        assert_true(capTurn < capStraight, "90-degree corner must reduce cornerSpeedCapKmh")
        assert_true(capTurn <= 60.0, "90-degree corner cap must brake well below highway speed")

        -- Polylinha with 90-degree left turn at (0, 15) -> (-35, 15): xLocal = -4.0 -> kappa > 0 (LEFT)
        local leftTurnWps = {
            { x = 0, y = 5 },
            { x = 0, y = 15 },
            { x = -35, y = 15 },
        }
        local lx, ly, _, _, kappaLeft = Data.computePurePursuitLookahead(0, 0, 0, 50, leftTurnWps, 1)
        assert_near(lx, -4.0, 1e-4)
        assert_near(ly, 15.0, 1e-4)
        assert_near(kappaLeft, (2.0 * 4.0) / (19.0 * 19.0), 1e-5)

        -- High-speed clamp check: speed = 150 km/h -> Ld clamped at 26.0m
        local _, hy = Data.computePurePursuitLookahead(0, 0, 0, 150, straightWps, 1)
        assert_near(hy, 26.0, 1e-4)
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

        -- Tick 1 (+1150ms): displacement 0.5m (< 1.5m in >= 1100ms) -> DRIVE -> STUCK_CHECK
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 2150,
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

        -- Tick 2 (+1000ms in STUCK_CHECK): still < 2.0m displacement -> REVERSE_COMMIT
        -- Right is freer (0.9 > 0.2) -> reverseSteer = +1.0 (vehicle_left swings nose RIGHT)
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 3150,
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

        -- Tick 3: backed up 3.0m (< 6.5m), rear clear 5.0m (>= 2.5m), front 4.0m (< 7.5m) -> stays in REVERSE_COMMIT
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 3800,
            x = 0,
            y = -2.3,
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

        -- Tick 4: backed up 6.7m (>= 6.5m) -> transitions to PIVOT_EXIT
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 4500,
            x = 0,
            y = -6.0,
            speedKmh = 18,
            wantsMove = true,
            allFrontalBlocked = false,
            frontClearDist = 6.0,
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
            nowMs = 5100,
            x = 4.0,
            y = -3.7,
            speedKmh = 35,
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

    it("aborts REVERSE_COMMIT immediately on rearClearDist < 2.5m, inverts side, and requests replan on 2nd attempt",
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

            -- Gets stuck again during PIVOT_EXIT within < 12s -> re-enters REVERSE_COMMIT,
            -- inverts steer (-1.0 -> +1.0), increments attempts to 2, and emits requestReplan = true
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 2600,
                x = 10,
                y = 9.7,
                speedKmh = 1,
                wantsMove = true,
                allFrontalBlocked = true,
                frontClearDist = 1.2,
                rearClearDist = nil,
                leftClearScore = 0.95,
                rightClearScore = 0.15,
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

        -- REVERSE_COMMIT -> PIVOT_EXIT on frontClearDist >= 7.5m, then PIVOT_EXIT -> DRIVE on alignment <= 25 deg
        st = Data.stepUnstuckFsm(nil, {
            nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        st = Data.stepUnstuckFsm(st, {
            nowMs = 2050, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "REVERSE_COMMIT")
        st = Data.stepUnstuckFsm(st, {
            nowMs = 2500, x = 0, y = -2.0, speedKmh = 12, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 7.8, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 340, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "PIVOT_EXIT")
        -- Align within <= 25 deg of escapeHeadingDeg (305 deg -> 320 deg is 15 deg diff)
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 2700, x = 0.5, y = -1.5, speedKmh = 25, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 12.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 320, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")

        -- Attempt > 12s later expires previous attempt so attempts resets to 1 and requestReplan is false
        st = Data.stepUnstuckFsm(st, {
            nowMs = 15000, x = 0.5, y = -1.5, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.0, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 16100, x = 0.5, y = -1.5, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
            frontClearDist = 1.0, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 0, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "REVERSE_COMMIT")
        assert_eq(out.attempts, 1)
        assert_false(out.requestReplan)

        -- REVERSE_COMMIT timeout (>= 3200ms) -> PIVOT_EXIT -> timeout (>= 1400ms) -> DRIVE
        st = Data.stepUnstuckFsm(st, {
            nowMs = 19350, x = 0.5, y = -3.0, speedKmh = 5, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 4.0, rearClearDist = 5.0, leftClearScore = 0.2, rightClearScore = 0.8,
            headingDeg = 350, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "PIVOT_EXIT")
        st, out = Data.stepUnstuckFsm(st, {
            nowMs = 20800, x = 0.5, y = -1.0, speedKmh = 20, wantsMove = true, allFrontalBlocked = false,
            frontClearDist = 8.0, rearClearDist = nil, leftClearScore = 0.8, rightClearScore = 0.8,
            headingDeg = 350, desiredHeadingDeg = 0,
        })
        assert_eq(st.state, "DRIVE")
        assert_eq(out.mode, "drive")
    end)

    it("keeps REVERSE_COMMIT on stall entry even when frontClearDist >= 7.5m and enforces min reverse on frontal block",
        function()
            local Data = loadData()

            -- 1) Stall entry (allFrontalBlocked = false) with clear front ray (frontClearDist = 8.0m):
            local st = Data.stepUnstuckFsm(nil, {
                nowMs = 1000, x = 0, y = 0, speedKmh = 1, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.0, rearClearDist = nil, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "DRIVE")

            -- Stall for 1150ms (< 1.5m displacement) -> STUCK_CHECK
            st = Data.stepUnstuckFsm(st, {
                nowMs = 2150, x = 0, y = 0.2, speedKmh = 1, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.0, rearClearDist = nil, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "STUCK_CHECK")

            -- Confirm stuck after 1000ms -> REVERSE_COMMIT with enteredByFrontalBlock == false
            local out
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 3150, x = 0, y = 0.3, speedKmh = 0.5, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.0, rearClearDist = nil, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT")
            assert_eq(out.mode, "reverse")
            assert_false(st.enteredByFrontalBlock == true)

            -- Next tick (+120ms) with frontClearDist = 8.0 (>= 7.5m): MUST STAY in REVERSE_COMMIT!
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 3270, x = 0, y = 0.0, speedKmh = 8, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.0, rearClearDist = 6.0, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 358, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT", "stall entry must not exit REVERSE_COMMIT in 1 tick on clear front")
            assert_eq(out.mode, "reverse")

            -- Mid-reverse (+900ms, 3.5m backed up < 6.5m) with frontClearDist = 12.0: MUST STILL STAY!
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 4050, x = 0, y = -3.2, speedKmh = 15, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 12.0, rearClearDist = 6.0, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 350, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "REVERSE_COMMIT", "stall entry must complete 6.5m reverse despite clear front")
            assert_eq(out.mode, "reverse")

            -- Reaches 6.6m (>= 6.5m) -> transitions to PIVOT_EXIT
            st, out = Data.stepUnstuckFsm(st, {
                nowMs = 4700, x = 0, y = -6.3, speedKmh = 18, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 12.0, rearClearDist = 6.0, leftClearScore = 0.4, rightClearScore = 0.8,
                headingDeg = 340, desiredHeadingDeg = 0,
            })
            assert_eq(st.state, "PIVOT_EXIT")
            assert_eq(out.mode, "pivot")

            -- 2) Frontal-block entry (allFrontalBlocked = true): must NOT exit on frontClearDist >= 7.5
            -- before revDist >= 2.0m or elapsed >= 600ms
            local st2 = Data.stepUnstuckFsm(nil, {
                nowMs = 1000, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            st2 = Data.stepUnstuckFsm(st2, {
                nowMs = 2050, x = 0, y = 0, speedKmh = 0, wantsMove = true, allFrontalBlocked = true,
                frontClearDist = 1.5, rearClearDist = nil, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 0, desiredHeadingDeg = 0,
            })
            assert_eq(st2.state, "REVERSE_COMMIT")
            assert_true(st2.enteredByFrontalBlock == true)

            -- Too early (+120ms < 600ms, 0.5m < 2.0m): stays in REVERSE_COMMIT even with frontClearDist = 8.0
            st2 = Data.stepUnstuckFsm(st2, {
                nowMs = 2170, x = 0, y = -0.5, speedKmh = 10, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.0, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 355, desiredHeadingDeg = 0,
            })
            assert_eq(st2.state, "REVERSE_COMMIT", "frontal-block entry requires >=2.0m or >=600ms before frontClear")

            -- Elapsed >= 600ms with frontClearDist = 8.0 -> exits to PIVOT_EXIT
            st2 = Data.stepUnstuckFsm(st2, {
                nowMs = 2660, x = 0, y = -1.2, speedKmh = 10, wantsMove = true, allFrontalBlocked = false,
                frontClearDist = 8.0, rearClearDist = 6.0, leftClearScore = 0.2, rightClearScore = 0.8,
                headingDeg = 345, desiredHeadingDeg = 0,
            })
            assert_eq(st2.state, "PIVOT_EXIT")
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
