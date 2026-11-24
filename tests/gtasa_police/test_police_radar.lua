-- luacheck: globals describe it beforeEach afterEach assert_eq assert_neq assert_true assert_false
-- luacheck: globals assert_nil assert_not_nil assert_near
-- luacheck: globals root resourceRoot resource exports source client localPlayer
-- luacheck: globals createPed createVehicle destroyElement isElement getElementType getElementsByType
-- luacheck: globals getElementPosition setElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementVelocity setElementVelocity warpPedIntoVehicle
-- luacheck: globals addEvent addEventHandler removeEventHandler triggerEvent
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals GtasaPoliceData GtasaPoliceClient GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals getPoliceMapOverlay
-- Strict Lua 5.1.5 TDD Suite for gtasa_police tactical radar overlay & M-map mirror (W2-3)

local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
    mock.installGlobals()
end

local POLICE_DIR = "resources/[gtasa-world]/gtasa_police/"
local DATA_PATH = POLICE_DIR .. "shared/g_police_data.lua"
local SYNC_PATH = POLICE_DIR .. "client/c_police_sync.lua"
local RADAR_PATH = POLICE_DIR .. "client/c_police_radar.lua"
local FR_DIR = "resources/[gtasa-world]/gtasa_freeroam/"
local FR_DATA_PATH = FR_DIR .. "shared/g_freeroam_data.lua"
local FR_MAP_PATH = FR_DIR .. "client/c_map_gps.lua"

local function installRadarTestEnv(opts)
    opts = opts or {}
    local blips = {}
    local drawnLines = {}
    local drawnRects = {}
    local drawnTexts = {}
    local aspectEvents = {}
    local aspectEnabled = false
    local renderBoundCount = 0
    local hudRenderBoundCount = 0
    local hudPropQueries = 0
    local screenW = opts.screenW or 1280
    local screenH = opts.screenH or 720
    local camMatrix = opts.camMatrix or { 100, 100, 15, 100, 110, 15 }
    local radarApiPos = opts.radarApiPos
    local radarApiSize = opts.radarApiSize

    _G.localPlayer = mock.createPlayer("LocalRadar", "SERRADAR", {
        pos = opts.playerPos or { 100, 100, 13.5 },
    })

    _G.guiGetScreenSize = function()
        return screenW, screenH
    end

    _G.tocolor = function(r, g, b, a)
        return { r = r, g = g, b = b, a = a or 255 }
    end

    _G.dxSetAspectRatioAdjustmentEnabled = function(enabled, aspectRatio)
        aspectEnabled = (enabled == true)
        aspectEvents[#aspectEvents + 1] = {
            enabled = aspectEnabled,
            aspectRatio = aspectRatio,
            lineCountAtCall = #drawnLines,
        }
        return true
    end

    _G.dxDrawLine = function(x1, y1, x2, y2, col, width)
        drawnLines[#drawnLines + 1] = {
            x1 = x1, y1 = y1, x2 = x2, y2 = y2, color = col, width = width or 1,
            aspectEnabled = aspectEnabled,
        }
        return true
    end

    _G.dxDrawRectangle = function(x, y, w, h, col)
        drawnRects[#drawnRects + 1] = {
            x = x, y = y, w = w, h = h, color = col,
        }
        return true
    end

    _G.dxDrawText = function(text, x, y, r, b, col)
        drawnTexts[#drawnTexts + 1] = {
            text = text, x = x, y = y, r = r, b = b, color = col,
        }
        return true
    end

    _G.dxDrawImage = function()
        return true
    end

    _G.getCameraMatrix = function()
        return camMatrix[1], camMatrix[2], camMatrix[3], camMatrix[4], camMatrix[5], camMatrix[6]
    end

    if radarApiPos ~= nil then
        _G.getPlayerHudComponentProperty = function(comp, prop)
            if comp ~= "radar" then
                return false
            end
            hudPropQueries = hudPropQueries + 1
            if prop == "position" then
                return radarApiPos[1], radarApiPos[2]
            elseif prop == "size" then
                return radarApiSize[1], radarApiSize[2]
            end
            return false
        end
    else
        _G.getPlayerHudComponentProperty = nil
    end

    _G.createBlipAttachedTo = function(elem, icon, size, r, g, b, a, ordering, visibleDistance)
        if not isElement(elem) then
            return false
        end
        local blip = _G.createBlip(0, 0, 0, icon, size, r, g, b, a, ordering, visibleDistance)
        blip.attachedTo = elem
        blip.color = { r or 255, g or 255, b or 255, a or 255 }
        blips[#blips + 1] = blip
        return blip
    end

    _G.setBlipColor = function(blip, r, g, b, a)
        if not isElement(blip) then
            return false
        end
        blip.color = { r or 255, g or 255, b or 255, a or 255 }
        return true
    end

    local origAdd = _G.addEventHandler
    local origRemove = _G.removeEventHandler
    _G.addEventHandler = function(evt, elem, fn, prop)
        if evt == "onClientRender" then
            renderBoundCount = renderBoundCount + 1
        elseif evt == "onClientHUDRender" then
            hudRenderBoundCount = hudRenderBoundCount + 1
        end
        return origAdd(evt, elem, fn, prop)
    end
    _G.removeEventHandler = function(evt, elem, fn)
        local ok = origRemove(evt, elem, fn)
        if ok then
            if evt == "onClientRender" then
                renderBoundCount = math.max(0, renderBoundCount - 1)
            elseif evt == "onClientHUDRender" then
                hudRenderBoundCount = math.max(0, hudRenderBoundCount - 1)
            end
        end
        return ok
    end

    addEvent("gtasa:police:requestEvadeStatus", true)
    addEvent("gtasa:police:reportLOS", true)
    addEvent("gtasa:police:reportPublicShot", true)
    addEvent("gtasa:police:reportVehicleDamage", true)
    addEvent("gtasa:police:reportPedAssault", true)
    addEvent("gtasa:police:reportStuckReplan", true)

    return {
        blips = blips,
        drawnLines = drawnLines,
        drawnRects = drawnRects,
        drawnTexts = drawnTexts,
        aspectEvents = aspectEvents,
        isAspectEnabled = function() return aspectEnabled end,
        getRenderBoundCount = function() return renderBoundCount end,
        getHudRenderBoundCount = function() return hudRenderBoundCount end,
        getHudPropQueries = function() return hudPropQueries end,
        setCamMatrix = function(m) camMatrix = m end,
        setScreenSize = function(w, h) screenW, screenH = w, h end,
        setRadarApi = function(pos, sz) radarApiPos, radarApiSize = pos, sz end,
        clearDrawLogs = function()
            for i = #drawnLines, 1, -1 do drawnLines[i] = nil end
            for i = #drawnRects, 1, -1 do drawnRects[i] = nil end
            for i = #drawnTexts, 1, -1 do drawnTexts[i] = nil end
            for i = #aspectEvents, 1, -1 do aspectEvents[i] = nil end
        end,
        countAliveBlips = function()
            local c = 0
            for i = 1, #blips do
                if isElement(blips[i]) then
                    c = c + 1
                end
            end
            return c
        end,
        restore = function()
            _G.addEventHandler = origAdd
            _G.removeEventHandler = origRemove
            _G.guiGetScreenSize = nil
            _G.tocolor = nil
            _G.dxSetAspectRatioAdjustmentEnabled = nil
            _G.dxDrawLine = nil
            _G.dxDrawRectangle = nil
            _G.dxDrawText = nil
            _G.dxDrawImage = nil
            _G.getCameraMatrix = nil
            _G.getPlayerHudComponentProperty = nil
            _G.createBlipAttachedTo = nil
            _G.setBlipColor = nil
            _G.localPlayer = nil
            _G.bindKey = nil
            _G.isCursorShowing = nil
            _G.getCursorPosition = nil
            _G.getKeyState = nil
            _G.getAnalogControlState = nil
            _G.isPedInVehicle = nil
            _G.getPoliceMapOverlay = nil
            _G.GtasaPoliceClient = nil
            _G.GtasaFreeroamClient = nil
        end,
    }
end

describe("gtasa_police :: tactical radar overlay, blips & M-map mirror (W2-3)", function()
    local env

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        env = nil
    end)

    afterEach(function()
        if resourceRoot and isElement(resourceRoot) then
            triggerEvent("onClientResourceStop", resourceRoot)
        end
        if env then
            env.restore()
            env = nil
        end
    end)

    it("creates flashing police blips only for units <=250m with >=1* and cleans up on 0*, wasted, destroy, and stop",
        function()
            env = installRadarTestEnv({ playerPos = { 100, 100, 13.5 } })
            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(SYNC_PATH)
            dofile(RADAR_PATH)

            -- At 0*, no blips and no onClientRender handler bound
            assert_eq(env.countAliveBlips(), 0)
            assert_eq(env.getRenderBoundCount(), 0, "radar overlay must not bind onClientRender at 0*")

            local nearVeh = createVehicle(596, 100, 180, 13.5, 0, 0, 0) -- 80m (<= 250m)
            local edgeVeh = createVehicle(596, 350, 100, 13.5, 0, 0, 90) -- 250m (<= 250m)
            local farVeh = createVehicle(596, 100, 380, 13.5, 0, 0, 180) -- 280m (> 250m)
            local nearCop = createPed(280, 100, 180, 13.5)
            warpPedIntoVehicle(nearCop, nearVeh, 0)

            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "ACTIVE_PURSUIT",
                showCones = true,
                units = {
                    { veh = nearVeh, ped = nearCop, model = 596 },
                    { veh = edgeVeh, ped = nil, model = 596 },
                    { veh = farVeh, ped = nil, model = 596 },
                },
            })

            -- Only nearVeh (80m) and edgeVeh (250m) get blips; farVeh (280m) is excluded!
            assert_eq(env.countAliveBlips(), 2, "must create blips only for police units <= 250m")
            local alive = {}
            for i = 1, #env.blips do
                if isElement(env.blips[i]) then
                    alive[#alive + 1] = env.blips[i]
                end
            end
            local firstR, firstB = alive[1].color[1], alive[1].color[3]
            assert_true(
                (firstR == 60 and firstB == 255) or (firstR == 235 and firstB == 55),
                "blip color must be police blue (60,140,255) or red (235,55,55)"
            )

            -- Advance ~350ms -> blip color must alternate between blue and red!
            mock.advanceTime(360)
            local nextR, nextB = alive[1].color[1], alive[1].color[3]
            assert_neq(nextR, firstR, "blip red channel must alternate every ~350ms")
            assert_neq(nextB, firstB, "blip blue channel must alternate every ~350ms")

            -- Moving edgeVeh beyond 250m destroys its blip on the next flash tick
            setElementPosition(edgeVeh, 500, 100, 13.5)
            mock.advanceTime(360)
            assert_eq(env.countAliveBlips(), 1, "unit moving >250m away must lose its blip")

            -- Destroying nearVeh fires onClientElementDestroy (before invalidation, as in MTA) and cleans up blip
            triggerEvent("onClientElementDestroy", nearVeh)
            destroyElement(nearVeh)
            assert_eq(env.countAliveBlips(), 0, "destroying police vehicle must destroy attached blip")

            -- Re-spawn a vehicle and verify 0* clears all blips
            local veh2 = createVehicle(596, 120, 120, 13.5, 0, 0, 0)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 3,
                phase = "ACTIVE_PURSUIT",
                showCones = true,
                units = { { veh = veh2, model = 596 } },
            })
            assert_eq(env.countAliveBlips(), 1)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 0,
                phase = "clear",
                showCones = true,
                units = {},
            })
            assert_eq(env.countAliveBlips(), 0, "clearing to 0* must destroy all police blips")
            assert_eq(env.getRenderBoundCount(), 0, "clearing to 0* must unbind radar onClientRender")

            -- Wasted destroys all blips
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "SEARCH",
                searchCenterX = 120,
                searchCenterY = 120,
                searchRadius = 170,
                showCones = true,
                units = { { veh = veh2, model = 596 } },
            })
            assert_eq(env.countAliveBlips(), 1)
            triggerEvent("onClientPlayerWasted", localPlayer)
            assert_eq(env.countAliveBlips(), 0, "onClientPlayerWasted must destroy all police blips")
            assert_eq(env.getRenderBoundCount(), 0, "onClientPlayerWasted must unbind radar onClientRender")

            -- Resource stop destroys all blips
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 1,
                phase = "ACTIVE_PURSUIT",
                showCones = true,
                units = { { veh = veh2, model = 596 } },
            })
            assert_eq(env.countAliveBlips(), 1)
            triggerEvent("onClientResourceStop", resourceRoot)
            assert_eq(env.countAliveBlips(), 0, "onClientResourceStop must destroy all police blips")
        end
    )

    it("clips Search Zone and FOV cones in 640x448 virtual radar, toggles aspect adjust, binds onClientRender",
        function()
            -- Even if getPlayerHudComponentProperty("radar", ...) is present and returns bogus data,
            -- c_police_radar.lua MUST NOT call it (unsupported for "radar" in MTA 1.6) and MUST use 640x448.
            env = installRadarTestEnv({
                screenW = 1280,
                screenH = 720,
                playerPos = { 100, 100, 13.5 },
                radarApiPos = { 80, 540 },
                radarApiSize = { 140, 140 },
                camMatrix = { 100, 100, 15, 110, 100, 15 }, -- Camera looking EAST (+X)
            })
            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(SYNC_PATH)
            dofile(RADAR_PATH)

            local scaleX = 1280.0 / 640.0
            local scaleY = 720.0 / 448.0
            local radarCx = (40.0 * scaleX) + (94.0 * scaleX * 0.5)
            local radarCy = (720.0 - (104.0 * scaleY)) + (76.0 * scaleY * 0.5)
            local radarRx = 94.0 * scaleX * 0.5
            local radarRy = 76.0 * scaleY * 0.5
            local cruiser = createVehicle(596, 170, 100, 13.5, 0, 0, 270) -- 70m East of player, facing East

            -- 1) SEARCH with conesEnabled = true: Search Zone extends beyond radar disc; EVERY line must be clipped!
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 3,
                phase = "SEARCH",
                searchCenterX = 160,
                searchCenterY = 100,
                searchRadius = 210,
                showCones = true,
                units = { { veh = cruiser, model = 596 } },
            })
            assert_true(env.getRenderBoundCount() >= 1, "active SEARCH overlay must bind onClientRender")
            assert_eq(env.getHudRenderBoundCount(), 0, "active SEARCH overlay must not bind onClientHUDRender")

            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_eq(env.getHudPropQueries(), 0, "must never query unsupported getPlayerHudComponentProperty('radar')")

            local linesWithCones = #env.drawnLines
            assert_true(linesWithCones > 20, "SEARCH + conesEnabled=true must draw Search Zone and FOV cone lines")

            -- Verify dxSetAspectRatioAdjustmentEnabled(true, 4/3) before dxDrawLine and (false) after
            assert_eq(#env.aspectEvents, 2, "must toggle dxSetAspectRatioAdjustmentEnabled exactly twice per draw")
            assert_true(env.aspectEvents[1].enabled, "must enable aspect ratio adjustment before drawing")
            assert_near(env.aspectEvents[1].aspectRatio, 4.0 / 3.0, 1e-6, "aspect ratio must be 4/3")
            assert_eq(
                env.aspectEvents[1].lineCountAtCall,
                0,
                "aspect ratio adjustment must enable before any dxDrawLine"
            )
            assert_false(env.aspectEvents[2].enabled, "must disable aspect ratio adjustment after drawing")
            assert_eq(
                env.aspectEvents[2].lineCountAtCall,
                linesWithCones,
                "aspect ratio adjustment must stay enabled for all dxDrawLine calls"
            )
            assert_false(env.isAspectEnabled(), "aspect ratio adjustment must never remain enabled after render")

            for i = 1, #env.drawnLines do
                local ln = env.drawnLines[i]
                assert_true(ln.aspectEnabled, "every dxDrawLine must run with aspect ratio adjustment enabled")
                local n1 = (((ln.x1 - radarCx) / radarRx) ^ 2) + (((ln.y1 - radarCy) / radarRy) ^ 2)
                local n2 = (((ln.x2 - radarCx) / radarRx) ^ 2) + (((ln.y2 - radarCy) / radarRy) ^ 2)
                assert_true(
                    n1 <= 1.02 and n2 <= 1.02,
                    string.format("line %d leaked outside radar ellipse (n1=%.3f, n2=%.3f)", i, n1, n2)
                )
            end

            -- Early return when localPlayer has invalid position must never leave aspect ratio adjustment enabled
            setElementPosition(localPlayer, 0 / 0, 100, 13.5)
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_eq(#env.drawnLines, 0)
            assert_false(env.isAspectEnabled(), "early return must never leave aspect ratio adjustment enabled")
            setElementPosition(localPlayer, 100, 100, 13.5)

            -- 2) ACTIVE_PURSUIT with conesEnabled = true vs false: cones toggle must add/remove cone lines
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "ACTIVE_PURSUIT",
                showCones = true,
                units = { { veh = cruiser, model = 596 } },
            })
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            local coneOnlyLines = #env.drawnLines
            assert_true(coneOnlyLines >= 6, "ACTIVE_PURSUIT with conesEnabled=true must draw unit FOV cone")

            -- Camera looks EAST (+X) and cruiser is 70m EAST -> cone must project into TOP half of radar (y < radarCy)!
            local topHalfCount = 0
            for i = 1, #env.drawnLines do
                local ln = env.drawnLines[i]
                if ln.y1 < radarCy and ln.y2 < radarCy then
                    topHalfCount = topHalfCount + 1
                end
            end
            assert_true(topHalfCount >= 4, "east unit with east-facing camera must project into top half of radar")

            -- Turn cones OFF -> zero DX lines in ACTIVE_PURSUIT (no search zone, no cones)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "ACTIVE_PURSUIT",
                showCones = false,
                units = { { veh = cruiser, model = 596 } },
            })
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_eq(#env.drawnLines, 0, "conesEnabled=false in ACTIVE_PURSUIT must draw zero vision cone lines")
            assert_false(env.isAspectEnabled())
        end
    )

    it("[W2-3 R1] projects and clips onto native 94x76 radar (1920x1080) with GTA:SA CRadar zoom curve",
        function()
            -- Native 1920x1080 640x448 radar: scaleX=3.0, scaleY=1080/448 -> cx=261, cy=920.89, rx=141, ry=91.61
            env = installRadarTestEnv({
                screenW = 1920,
                screenH = 1080,
                playerPos = { 100, 100, 13.5 },
                camMatrix = { 100, 100, 15, 100, 110, 15 }, -- North-up
            })
            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(SYNC_PATH)
            dofile(RADAR_PATH)

            local scaleX = 1920.0 / 640.0
            local scaleY = 1080.0 / 448.0
            local rcx = (40.0 * scaleX) + (94.0 * scaleX * 0.5)
            local rcy = (1080.0 - (104.0 * scaleY)) + (76.0 * scaleY * 0.5)
            local rx = 94.0 * scaleX * 0.5
            local ry = 76.0 * scaleY * 0.5
            local cruiser = createVehicle(596, 170, 100, 13.5, 0, 0, 0)

            -- 1) Elliptical projection & unit-ellipse clipping ((dx/rx)^2 + (dy/ry)^2 <= 1)
            --    Search Zone R=170m on player (range=180m): horiz semi-axis = 170/180 * 141 = 133.17px (> 91.61)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 3,
                phase = "SEARCH",
                searchCenterX = 100,
                searchCenterY = 100,
                searchRadius = 170,
                showCones = true,
                units = { { veh = cruiser, model = 596 } },
            })
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_true(#env.drawnLines > 20, "elliptical radar must draw Search Zone and cones")

            local maxAbsDx = 0.0
            local maxAbsDy = 0.0
            for i = 1, #env.drawnLines do
                local ln = env.drawnLines[i]
                local n1 = (((ln.x1 - rcx) / rx) ^ 2) + (((ln.y1 - rcy) / ry) ^ 2)
                local n2 = (((ln.x2 - rcx) / rx) ^ 2) + (((ln.y2 - rcy) / ry) ^ 2)
                assert_true(
                    n1 <= 1.02 and n2 <= 1.02,
                    string.format("line %d leaked outside radar ellipse (n1=%.3f, n2=%.3f)", i, n1, n2)
                )
                maxAbsDx = math.max(maxAbsDx, math.abs(ln.x1 - rcx), math.abs(ln.x2 - rcx))
                maxAbsDy = math.max(maxAbsDy, math.abs(ln.y1 - rcy), math.abs(ln.y2 - rcy))
            end
            assert_true(
                maxAbsDx > 115.0,
                "elliptical radar must use horizontal semi-axis rx=141 (got maxAbsDx=" .. tostring(maxAbsDx) .. ")"
            )
            assert_true(
                maxAbsDy <= (ry + 1.0),
                "elliptical radar must clip vertically to ry=91.61 (got maxAbsDy=" .. tostring(maxAbsDy) .. ")"
            )

            -- 2) GTA:SA CRadar zoom curve: 180m up to 54 km/h, linear 180..350m from 54..162 km/h, clamped 350m above
            assert_eq(type(GtasaPoliceClient.getEffectiveRadarRange), "function")
            assert_near(GtasaPoliceClient.getEffectiveRadarRange(), 180.0, 1e-4, "on foot radar range must be 180m")

            local playerCar = createVehicle(411, 100, 100, 13.5, 0, 0, 0)
            warpPedIntoVehicle(localPlayer, playerCar, 0)

            -- 54 km/h (vel = 0.3): still 180m!
            setElementVelocity(playerCar, 0, 54.0 / 180.0, 0)
            assert_near(GtasaPoliceClient.getEffectiveRadarRange(), 180.0, 1e-3, "range at 54 km/h must stay 180m")

            -- 108 km/h (midpoint between 54 and 162): 265m!
            setElementVelocity(playerCar, 0, 108.0 / 180.0, 0)
            assert_near(GtasaPoliceClient.getEffectiveRadarRange(), 265.0, 1e-2, "range at 108 km/h must be 265m")

            -- 162 km/h: 350m!
            setElementVelocity(playerCar, 0, 162.0 / 180.0, 0)
            assert_near(GtasaPoliceClient.getEffectiveRadarRange(), 350.0, 1e-3, "range at 162 km/h must be 350m")

            -- 220 km/h: clamped at 350m!
            setElementVelocity(playerCar, 0, 220.0 / 180.0, 0)
            assert_near(GtasaPoliceClient.getEffectiveRadarRange(), 350.0, 1e-3, "range above 162 km/h must clamp 350m")
        end
    )

    it("locks Search Zone and unit FOV cone to world position across camera rotations (0/90/180/270/45 deg)",
        function()
            env = installRadarTestEnv({
                screenW = 1920,
                screenH = 1080,
                playerPos = { 100, 100, 13.5 },
            })
            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(SYNC_PATH)
            dofile(RADAR_PATH)

            local scaleX = 1920.0 / 640.0
            local scaleY = 1080.0 / 448.0
            local rcx = (40.0 * scaleX) + (94.0 * scaleX * 0.5)
            local rcy = (1080.0 - (104.0 * scaleY)) + (76.0 * scaleY * 0.5)
            local rx = 94.0 * scaleX * 0.5
            local ry = 76.0 * scaleY * 0.5

            -- Place occupied vehicle at (100, 100) and deliberately offset raw ped pos to verify vehicle origin
            local playerCar = createVehicle(411, 100, 100, 13.5, 0, 0, 0)
            warpPedIntoVehicle(localPlayer, playerCar, 0)
            setElementPosition(localPlayer, 118, 82, 13.5)

            -- Unit 90m North of vehicle (100, 190), facing East (rotZ = 270 -> world +X)
            local cruiser = createVehicle(596, 100, 190, 13.5, 0, 0, 270)
            local coneRange = GtasaPoliceData.VISION_RANGE_NORMAL -- 75m
            local expectedConeLenNorm = coneRange / 180.0

            local camCases = {
                {
                    label = "0 deg (North)",
                    lookX = 100, lookY = 110,
                    expUx = 0.0, expUy = -0.5, expDirX = 1.0, expDirY = 0.0,
                },
                {
                    label = "90 deg (East)",
                    lookX = 110, lookY = 100,
                    expUx = -0.5, expUy = 0.0, expDirX = 0.0, expDirY = -1.0,
                },
                {
                    label = "180 deg (South)",
                    lookX = 100, lookY = 90,
                    expUx = 0.0, expUy = 0.5, expDirX = -1.0, expDirY = 0.0,
                },
                {
                    label = "270 deg (West)",
                    lookX = 90, lookY = 100,
                    expUx = 0.5, expUy = 0.0, expDirX = 0.0, expDirY = 1.0,
                },
                {
                    label = "45 deg (NE)",
                    lookX = 110,
                    lookY = 110,
                    expUx = -0.5 / math.sqrt(2),
                    expUy = -0.5 / math.sqrt(2),
                    expDirX = 1.0 / math.sqrt(2),
                    expDirY = -1.0 / math.sqrt(2),
                },
            }

            -- 1) Search Zone centered 90m North (R=36m so whole circle stays inside radar disc)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "SEARCH",
                searchCenterX = 100,
                searchCenterY = 190,
                searchRadius = 36,
                showCones = false,
                units = { { veh = cruiser, model = 596 } },
            })

            for c = 1, #camCases do
                local cc = camCases[c]
                env.setCamMatrix({ 100, 100, 15, cc.lookX, cc.lookY, 15 })
                env.clearDrawLogs()
                triggerEvent("onClientRender", root)

                -- Perimeter ring is the last 32 lines (width == 2.0)
                local minX, maxX = math.huge, -math.huge
                local minY, maxY = math.huge, -math.huge
                for i = 1, #env.drawnLines do
                    local ln = env.drawnLines[i]
                    if ln.width == 2.0 then
                        minX = math.min(minX, ln.x1, ln.x2)
                        maxX = math.max(maxX, ln.x1, ln.x2)
                        minY = math.min(minY, ln.y1, ln.y2)
                        maxY = math.max(maxY, ln.y1, ln.y2)
                    end
                end
                local zoneCx = (minX + maxX) * 0.5
                local zoneCy = (minY + maxY) * 0.5
                local normX = (zoneCx - rcx) / rx
                local normY = (zoneCy - rcy) / ry
                local normDist = math.sqrt((normX * normX) + (normY * normY))
                assert_near(normX, cc.expUx, 1e-3, cc.label .. ": search zone normX mismatch")
                assert_near(normY, cc.expUy, 1e-3, cc.label .. ": search zone normY mismatch")
                assert_near(normDist, 0.5, 1e-3, cc.label .. ": search zone normalized distance must stay 0.5")
            end

            -- 2) Vision cone for cruiser at 90m North facing East (rotZ = 270)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "ACTIVE_PURSUIT",
                showCones = true,
                units = { { veh = cruiser, model = 596 } },
            })

            for c = 1, #camCases do
                local cc = camCases[c]
                env.setCamMatrix({ 100, 100, 15, cc.lookX, cc.lookY, 15 })
                env.clearDrawLogs()
                triggerEvent("onClientRender", root)

                -- Collect radial cone rays (x1, y1 is always the unit apex; middle ray s=3 is index 6 in drawnLines)
                -- Draw order for CONE_ARC_SEGMENTS=6:
                -- s=0: ray0 (1)
                -- s=1: ray1 (2), arc0-1 (3)
                -- s=2: ray2 (4), arc1-2 (5)
                -- s=3: ray3 (6, center ray!), arc2-3 (7)
                local centerRay = env.drawnLines[6]
                assert_not_nil(centerRay, cc.label .. ": expected center cone ray at index 6")

                local apexNormX = (centerRay.x1 - rcx) / rx
                local apexNormY = (centerRay.y1 - rcy) / ry
                local apexDist = math.sqrt((apexNormX * apexNormX) + (apexNormY * apexNormY))
                assert_near(apexNormX, cc.expUx, 1e-3, cc.label .. ": cone apex normX mismatch")
                assert_near(apexNormY, cc.expUy, 1e-3, cc.label .. ": cone apex normY mismatch")
                assert_near(apexDist, 0.5, 1e-3, cc.label .. ": cone apex normalized distance must stay 0.5")

                local tipDxNorm = (centerRay.x2 - centerRay.x1) / rx
                local tipDyNorm = (centerRay.y2 - centerRay.y1) / ry
                local tipLenNorm = math.sqrt((tipDxNorm * tipDxNorm) + (tipDyNorm * tipDyNorm))
                assert_near(tipLenNorm, expectedConeLenNorm, 1e-3, cc.label .. ": cone ray norm length mismatch")
                assert_near(
                    tipDxNorm / tipLenNorm,
                    cc.expDirX,
                    1e-3,
                    cc.label .. ": cone middle ray X direction mismatch"
                )
                assert_near(
                    tipDyNorm / tipLenNorm,
                    cc.expDirY,
                    1e-3,
                    cc.label .. ": cone middle ray Y direction mismatch"
                )
            end
        end
    )

    it("exports consistent getPoliceMapOverlay() snapshot and mirrors Search Zone, units, and cones onto M map",
        function()
            env = installRadarTestEnv({ playerPos = { 100, 100, 13.5 } })
            _G.bindKey = function() return true end
            _G.isCursorShowing = function() return false end
            _G.getCursorPosition = function() return 0.5, 0.5 end
            _G.getKeyState = function() return false end
            _G.getAnalogControlState = function() return 0 end
            _G.isPedInVehicle = function() return false end

            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(SYNC_PATH)
            dofile(RADAR_PATH)

            assert_eq(
                type(getPoliceMapOverlay),
                "function",
                "c_police_radar.lua must declare global getPoliceMapOverlay"
            )

            local cruiser = createVehicle(596, 150, 220, 13.5, 0, 0, 45)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 3,
                phase = "SEARCH",
                searchCenterX = 100,
                searchCenterY = 120,
                searchRadius = 210,
                showCones = true,
                units = { { veh = cruiser, model = 596 } },
            })

            local snap = exports.gtasa_police:getPoliceMapOverlay()
            assert_not_nil(snap)
            assert_eq(snap.stars, 3)
            assert_eq(snap.phase, "SEARCH")
            assert_near(snap.searchCenterX, 100, 1e-4)
            assert_near(snap.searchCenterY, 120, 1e-4)
            assert_near(snap.searchRadius, 210, 1e-4)
            assert_true(snap.conesEnabled)
            assert_eq(#snap.units, 1)
            assert_near(snap.units[1].x, 150, 1e-4)
            assert_near(snap.units[1].y, 220, 1e-4)
            assert_near(snap.units[1].rotZ, 45, 1e-4)
            assert_near(snap.units[1].range, GtasaPoliceData.VISION_RANGE_NORMAL, 1e-4)

            -- Load freeroam M-map module and open map
            GtasaFreeroamData = nil
            GtasaFreeroamClient = nil
            dofile(FR_DATA_PATH)
            dofile(FR_MAP_PATH)
            triggerEvent("onClientResourceStart", resourceRoot)

            GtasaFreeroamClient.toggleMap(true)
            assert_true(GtasaFreeroamClient.isMapOpen())

            -- Spy on exports.gtasa_police:getPoliceMapOverlay to verify 250ms TTL cache & clear on close
            local overlayExportCalls = 0
            local origExportFn = getPoliceMapOverlay
            mock.registerExport("gtasa_police", "getPoliceMapOverlay", function()
                overlayExportCalls = overlayExportCalls + 1
                return origExportFn()
            end)

            -- Render M map 3 frames within <250ms -> must query cross-resource export ONLY ONCE!
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            local linesWithOverlay = #env.drawnLines
            -- Base M map draws only 2 crosshair lines; police Search Zone + unit FOV cone adds many lines!
            assert_true(
                linesWithOverlay > 25,
                "M map must mirror Search Zone circle and unit vision cone (got "
                    .. tostring(linesWithOverlay) .. " lines)"
            )
            mock.advanceTime(100)
            triggerEvent("onClientRender", root)
            mock.advanceTime(100)
            triggerEvent("onClientRender", root)
            assert_eq(
                overlayExportCalls,
                1,
                "M map must cache getPoliceMapOverlay() for 250ms across frames"
            )

            -- Disable cones & advance past 250ms TTL -> refreshes and hides cones (Search Zone remains)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 3,
                phase = "SEARCH",
                searchCenterX = 100,
                searchCenterY = 120,
                searchRadius = 210,
                showCones = false,
                units = { { veh = cruiser, model = 596 } },
            })
            mock.advanceTime(260)
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_eq(overlayExportCalls, 2, "M map must refresh police overlay after 250ms TTL expires")
            local linesNoCones = #env.drawnLines
            assert_true(
                linesNoCones > 15 and linesNoCones < linesWithOverlay,
                "M map must hide cones when conesEnabled=false"
            )

            -- Closing and reopening the map clears the cache immediately (even before 250ms TTL!)
            GtasaFreeroamClient.toggleMap(false)
            GtasaFreeroamClient.toggleMap(true)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 0,
                phase = "clear",
                showCones = true,
                units = {},
            })
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_eq(overlayExportCalls, 3, "closing M map must invalidate police overlay cache")
            assert_eq(#env.drawnLines, 2, "M map must stop drawing police overlay when stars == 0")
        end
    )
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    if summary.failed > 0 then
        os.exit(1)
    end
end
