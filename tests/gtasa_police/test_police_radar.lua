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
    local renderBoundCount = 0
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

    _G.dxDrawLine = function(x1, y1, x2, y2, col, width)
        drawnLines[#drawnLines + 1] = {
            x1 = x1, y1 = y1, x2 = x2, y2 = y2, color = col, width = width or 1,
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
        end
        return origAdd(evt, elem, fn, prop)
    end
    _G.removeEventHandler = function(evt, elem, fn)
        local ok = origRemove(evt, elem, fn)
        if ok and evt == "onClientRender" then
            renderBoundCount = math.max(0, renderBoundCount - 1)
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
        getRenderBoundCount = function() return renderBoundCount end,
        getHudPropQueries = function() return hudPropQueries end,
        setCamMatrix = function(m) camMatrix = m end,
        setScreenSize = function(w, h) screenW, screenH = w, h end,
        setRadarApi = function(pos, sz) radarApiPos, radarApiSize = pos, sz end,
        clearDrawLogs = function()
            for i = #drawnLines, 1, -1 do drawnLines[i] = nil end
            for i = #drawnRects, 1, -1 do drawnRects[i] = nil end
            for i = #drawnTexts, 1, -1 do drawnTexts[i] = nil end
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

    it("clips Search Zone circle and toggleable FOV cones strictly inside native radar disc and respects camera yaw",
        function()
            -- Anchor radar at (80, 540), size (140, 140) -> center (150, 610), radius 70
            env = installRadarTestEnv({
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

            local radarCx, radarCy, radarR = 150.0, 610.0, 70.0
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

            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            local linesWithCones = #env.drawnLines
            assert_true(linesWithCones > 20, "SEARCH + conesEnabled=true must draw Search Zone and FOV cone lines")

            for i = 1, #env.drawnLines do
                local ln = env.drawnLines[i]
                local d1 = math.sqrt((ln.x1 - radarCx) ^ 2 + (ln.y1 - radarCy) ^ 2)
                local d2 = math.sqrt((ln.x2 - radarCx) ^ 2 + (ln.y2 - radarCy) ^ 2)
                assert_true(
                    d1 <= (radarR + 0.5) and d2 <= (radarR + 0.5),
                    string.format("line %d leaked outside radar circle (d1=%.2f, d2=%.2f, r=%.2f)", i, d1, d2, radarR)
                )
            end

            -- Cache check: second frame within 1s must not re-query getPlayerHudComponentProperty
            local queriesAfterFirst = env.getHudPropQueries()
            triggerEvent("onClientRender", root)
            assert_eq(env.getHudPropQueries(), queriesAfterFirst, "radar layout must be cached for 1s")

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

            -- 3) Fallback when getPlayerHudComponentProperty returns (0, 0) (before native radar draw)
            env.setRadarApi({ 0, 0 }, { 0, 0 })
            mock.advanceTime(1100)
            triggerEvent("gtasa:police:radarState", resourceRoot, {
                stars = 2,
                phase = "SEARCH",
                searchCenterX = 100,
                searchCenterY = 100,
                searchRadius = 170,
                showCones = true,
                units = { { veh = cruiser, model = 596 } },
            })
            env.clearDrawLogs()
            triggerEvent("onClientRender", root)
            assert_true(#env.drawnLines > 10, "fallback 640x448 radar geometry must still render Search Zone and cones")
        end
    )

    it("[W2-3 R1] projects and clips onto native 94x76 elliptical radar (282x183) with GTA:SA CRadar zoom curve",
        function()
            -- Native 1920x1080 elliptical radar: pos (120, 825), size (282, 183) -> cx=261, cy=916.5, rx=141, ry=91.5
            env = installRadarTestEnv({
                screenW = 1920,
                screenH = 1080,
                playerPos = { 100, 100, 13.5 },
                radarApiPos = { 120, 825 },
                radarApiSize = { 282, 183 },
                camMatrix = { 100, 100, 15, 100, 110, 15 }, -- North-up
            })
            GtasaPoliceData = nil
            GtasaPoliceClient = nil
            dofile(DATA_PATH)
            dofile(SYNC_PATH)
            dofile(RADAR_PATH)

            local rcx, rcy = 261.0, 916.5
            local rx, ry = 141.0, 91.5
            local cruiser = createVehicle(596, 170, 100, 13.5, 0, 0, 0)

            -- 1) Elliptical projection & unit-ellipse clipping ((dx/rx)^2 + (dy/ry)^2 <= 1)
            --    Search Zone R=170m on player (range=180m): horiz semi-axis = 170/180 * 141 = 133.17px (> 91.5)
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
                "elliptical radar must clip vertically to ry=91.5 (got maxAbsDy=" .. tostring(maxAbsDy) .. ")"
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
