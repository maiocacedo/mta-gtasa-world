-- luacheck: globals root resourceRoot localPlayer source GtasaPoliceData GtasaPoliceClient
-- luacheck: globals addEvent addEventHandler removeEventHandler
-- luacheck: globals isElement isPedDead destroyElement getElementPosition getElementRotation getElementVelocity
-- luacheck: globals getPedOccupiedVehicle getCameraMatrix
-- luacheck: globals createBlipAttachedTo setBlipColor
-- luacheck: globals getTickCount setTimer killTimer isTimer
-- luacheck: globals guiGetScreenSize dxDrawLine dxSetAspectRatioAdjustmentEnabled tocolor
-- luacheck: globals getPoliceMapOverlay
-- Tactical minimap overlay (flashing police blips, circular Search Zone, toggleable FOV cones)
-- Strict Lua 5.1.5, cache="false", <oop>false</oop>. Zero raycasts and zero table allocations in onClientRender.

GtasaPoliceClient = GtasaPoliceClient or {}

addEvent("gtasa:police:radarState", true)
addEvent("gtasa:police:evadeStatus", true)

local BLIP_FLASH_INTERVAL_MS = 350
local RADAR_LAYOUT_CACHE_MS = 1000
local RADAR_DEFAULT_RANGE = 180.0
local RADAR_MAX_RANGE = 350.0
local RADAR_ZOOM_MIN_KMH = 54.0
local RADAR_ZOOM_MAX_KMH = 162.0
local SEARCH_RING_SEGMENTS = 32
local SEARCH_FILL_SCANLINES = 18
local CONE_ARC_SEGMENTS = 6

local BLUE_R, BLUE_G, BLUE_B = 60, 140, 255
local RED_R, RED_G, RED_B = 235, 55, 55

local radarState = {
    stars = 0,
    phase = "clear",
    searchCenterX = nil,
    searchCenterY = nil,
    searchRadius = nil,
    conesEnabled = true,
    units = {}, -- array of { veh = elem|nil, ped = elem|nil, model = num|nil }
}

local unitBlips = {} -- [anchorElem] = blipElem
local blipFlashPhase = false
local blipTimer = nil
local renderBound = false

local radarLayoutCache = {
    screenW = 0,
    screenH = 0,
    updatedAtMs = -10000,
    cx = 174.0,
    cy = 614.0,
    rx = 94.0,
    ry = 61.0,
}

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function isSearchPhase(phase)
    return phase == "SEARCH" or phase == "search"
end

local function isClearPhase(phase)
    return phase == "clear" or phase == "ESCAPED" or phase == "escaped"
end

local function getUnitAnchor(u)
    if type(u) ~= "table" then
        return nil
    end
    if isElement(u.veh) then
        return u.veh
    end
    if isElement(u.ped) and not isPedDead(u.ped) then
        return u.ped
    end
    return nil
end

local function destroyAllBlips()
    for anchor, blip in pairs(unitBlips) do
        if isElement(blip) then
            destroyElement(blip)
        end
        unitBlips[anchor] = nil
    end
end

local function stopBlipTimer()
    if blipTimer and isTimer(blipTimer) then
        killTimer(blipTimer)
    end
    blipTimer = nil
end

local function getRadarDiscGeometry(nowMs)
    local sw, sh = 1280, 720
    if type(guiGetScreenSize) == "function" then
        local w, h = guiGetScreenSize()
        if type(w) == "number" and w > 0 then sw = w end
        if type(h) == "number" and h > 0 then sh = h end
    end

    if radarLayoutCache.screenW == sw
        and radarLayoutCache.screenH == sh
        and (nowMs - radarLayoutCache.updatedAtMs) < RADAR_LAYOUT_CACHE_MS
    then
        return radarLayoutCache.cx, radarLayoutCache.cy, radarLayoutCache.rx, radarLayoutCache.ry
    end

    -- "radar" is not supported by getPlayerHudComponentProperty in MTA 1.6 (returns false or 0,0).
    -- Always use GTA:SA's exact 640x448 virtual HUD geometry from CRadar::TransformRadarPointToScreenSpace
    -- paired with dxSetAspectRatioAdjustmentEnabled(true, 4/3) at draw time.
    local scaleX = sw / 640.0
    local scaleY = sh / 448.0
    local rw = 94.0 * scaleX
    local rh = 76.0 * scaleY
    local px = 40.0 * scaleX
    local py = sh - (104.0 * scaleY)
    local cx = px + (rw * 0.5)
    local cy = py + (rh * 0.5)
    local rx = rw * 0.5
    local ry = rh * 0.5

    radarLayoutCache.screenW = sw
    radarLayoutCache.screenH = sh
    radarLayoutCache.updatedAtMs = nowMs
    radarLayoutCache.cx = cx
    radarLayoutCache.cy = cy
    radarLayoutCache.rx = rx
    radarLayoutCache.ry = ry
    return cx, cy, rx, ry
end

local function getCameraBasis2D()
    if type(getCameraMatrix) == "function" then
        local camX, camY, _, lookX, lookY = getCameraMatrix()
        if isFinite(camX) and isFinite(camY) and isFinite(lookX) and isFinite(lookY) then
            local fx = lookX - camX
            local fy = lookY - camY
            local len = math.sqrt((fx * fx) + (fy * fy))
            if len > 1e-4 then
                local fwdX = fx / len
                local fwdY = fy / len
                return fwdX, fwdY, fwdY, -fwdX
            end
        end
    end
    -- North-up fallback: fwd = (0, 1), right = (1, 0)
    return 0.0, 1.0, 1.0, 0.0
end

local function getEffectiveRadarRange()
    if not isElement(localPlayer) then
        return RADAR_DEFAULT_RANGE
    end
    local veh = (type(getPedOccupiedVehicle) == "function") and getPedOccupiedVehicle(localPlayer) or nil
    if not isElement(veh) or type(getElementVelocity) ~= "function" then
        return RADAR_DEFAULT_RANGE
    end
    local vx, vy, vz = getElementVelocity(veh)
    vx = tonumber(vx) or 0
    vy = tonumber(vy) or 0
    vz = tonumber(vz) or 0
    local speedKmh = math.sqrt((vx * vx) + (vy * vy) + (vz * vz)) * 180.0
    -- GTA:SA CRadar zoom curve: 180m up to 54 km/h, linearly interpolating to 350m at 162 km/h
    if speedKmh <= RADAR_ZOOM_MIN_KMH then
        return RADAR_DEFAULT_RANGE
    end
    if speedKmh >= RADAR_ZOOM_MAX_KMH then
        return RADAR_MAX_RANGE
    end
    local t = (speedKmh - RADAR_ZOOM_MIN_KMH) / (RADAR_ZOOM_MAX_KMH - RADAR_ZOOM_MIN_KMH)
    return RADAR_DEFAULT_RANGE + ((RADAR_MAX_RANGE - RADAR_DEFAULT_RANGE) * t)
end

local function projectWorldToRadar(wx, wy, px, py, fwdX, fwdY, rightX, rightY, cx, cy, pxPerMeterX, pxPerMeterY)
    local dx = wx - px
    local dy = wy - py
    local localRight = (dx * rightX) + (dy * rightY)
    local localFwd = (dx * fwdX) + (dy * fwdY)
    return cx + (localRight * pxPerMeterX), cy - (localFwd * pxPerMeterY)
end

-- Exact analytical segment-circle intersection: returns clipped (ax, ay, bx, by) or nil. Zero allocations.
local function clipSegmentToCircle(x1, y1, x2, y2, cx, cy, r)
    local ax = x1 - cx
    local ay = y1 - cy
    local dx = x2 - x1
    local dy = y2 - y1
    local rSq = r * r
    local aSq = (ax * ax) + (ay * ay)
    local bx = ax + dx
    local by = ay + dy
    local bSq = (bx * bx) + (by * by)

    if aSq <= rSq and bSq <= rSq then
        return x1, y1, x2, y2
    end

    local qa = (dx * dx) + (dy * dy)
    if qa < 1e-9 then
        return nil
    end
    local qb = 2.0 * ((ax * dx) + (ay * dy))
    local qc = aSq - rSq
    local disc = (qb * qb) - (4.0 * qa * qc)
    if disc < 0.0 then
        return nil
    end

    local sqrtDisc = math.sqrt(disc)
    local inv2a = 0.5 / qa
    local t0 = (-qb - sqrtDisc) * inv2a
    local t1 = (-qb + sqrtDisc) * inv2a
    local tStart = (t0 > 0.0) and t0 or 0.0
    local tEnd = (t1 < 1.0) and t1 or 1.0
    if tStart > tEnd then
        return nil
    end

    return x1 + (dx * tStart), y1 + (dy * tStart), x1 + (dx * tEnd), y1 + (dy * tEnd)
end

-- Exact analytical segment-ellipse intersection in unit-ellipse space ((dx/rx)^2 + (dy/ry)^2 <= 1). Zero allocations.
local function clipSegmentToEllipse(x1, y1, x2, y2, cx, cy, rx, ry)
    if rx <= 1e-6 or ry <= 1e-6 then
        return nil
    end
    local u1 = (x1 - cx) / rx
    local v1 = (y1 - cy) / ry
    local u2 = (x2 - cx) / rx
    local v2 = (y2 - cy) / ry
    local cu1, cv1, cu2, cv2 = clipSegmentToCircle(u1, v1, u2, v2, 0.0, 0.0, 1.0)
    if cu1 == nil then
        return nil
    end
    return cx + (cu1 * rx), cy + (cv1 * ry), cx + (cu2 * rx), cy + (cv2 * ry)
end

local function drawClippedLine(x1, y1, x2, y2, cx, cy, rx, ry, col, width)
    local cx1, cy1, cx2, cy2 = clipSegmentToEllipse(x1, y1, x2, y2, cx, cy, rx, ry)
    if cx1 ~= nil then
        dxDrawLine(cx1, cy1, cx2, cy2, col, width)
    end
end

local function drawSearchZoneOnRadar(
    nowMs, px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, radarRx, radarRy, pxPerMeterX, pxPerMeterY, radarRange
)
    local scxW = radarState.searchCenterX
    local scyW = radarState.searchCenterY
    local searchR = radarState.searchRadius
    if not isFinite(scxW) or not isFinite(scyW) or not isFinite(searchR) or searchR <= 0 then
        return
    end

    local scx, scy = projectWorldToRadar(
        scxW, scyW, px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, pxPerMeterX, pxPerMeterY
    )
    local rPxX = searchR * pxPerMeterX
    local rPxY = searchR * pxPerMeterY
    if rPxX <= 1.0 or rPxY <= 1.0 then
        return
    end
    -- Skip entirely if Search Zone does not overlap the unit radar ellipse
    local normDx = (scx - rcx) / radarRx
    local normDy = (scy - rcy) / radarRy
    local normSearchR = searchR / radarRange
    if math.sqrt((normDx * normDx) + (normDy * normDy)) > (1.0 + normSearchR) then
        return
    end

    local pulse = 0.5 + (0.5 * math.sin(nowMs * 0.0055))
    local fillR = math.floor(BLUE_R + ((RED_R - BLUE_R) * pulse) + 0.5)
    local fillG = math.floor(BLUE_G + ((RED_G - BLUE_G) * pulse) + 0.5)
    local fillB = math.floor(BLUE_B + ((RED_B - BLUE_B) * pulse) + 0.5)
    local fillAlpha = math.floor(38 + (24 * pulse) + 0.5)
    local fillCol = tocolor(fillR, fillG, fillB, fillAlpha)
    local borderCol = tocolor(fillR, fillG, fillB, math.floor(175 + (60 * pulse) + 0.5))

    -- Translucent pulsing interior chords clipped to both search ellipse and radar ellipse
    local yMin = math.max(rcy - radarRy, scy - rPxY)
    local yMax = math.min(rcy + radarRy, scy + rPxY)
    if yMax > yMin then
        local span = yMax - yMin
        local step = span / SEARCH_FILL_SCANLINES
        if step >= 0.5 then
            local lineW = math.max(1.0, step + 0.6)
            for i = 0, SEARCH_FILL_SCANLINES - 1 do
                local y = yMin + ((i + 0.5) * step)
                local normY = (y - scy) / rPxY
                local rem = 1.0 - (normY * normY)
                if rem > 0.0 then
                    local halfW = rPxX * math.sqrt(rem)
                    drawClippedLine(scx - halfW, y, scx + halfW, y, rcx, rcy, radarRx, radarRy, fillCol, lineW)
                end
            end
        end
    end

    -- Perimeter ring projected onto radar aspect ratio and clipped to radar ellipse
    local stepRad = (2.0 * math.pi) / SEARCH_RING_SEGMENTS
    local prevX = scx + rPxX
    local prevY = scy
    for i = 1, SEARCH_RING_SEGMENTS do
        local ang = i * stepRad
        local nx = scx + (math.cos(ang) * rPxX)
        local ny = scy + (math.sin(ang) * rPxY)
        drawClippedLine(prevX, prevY, nx, ny, rcx, rcy, radarRx, radarRy, borderCol, 2.0)
        prevX = nx
        prevY = ny
    end
end

local function drawVisionConesOnRadar(
    px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, radarRx, radarRy, pxPerMeterX, pxPerMeterY, radarRange
)
    local units = radarState.units
    if type(units) ~= "table" or #units == 0 then
        return
    end
    local halfAngleDeg = (GtasaPoliceData and GtasaPoliceData.VISION_CONE_HALF_ANGLE_DEG) or 60.0
    local coneRange = (GtasaPoliceData and GtasaPoliceData.VISION_RANGE_NORMAL) or 75.0
    local maxCullDist = radarRange + coneRange + 15.0

    local edgeCol = tocolor(255, 215, 75, 165)
    local rayCol = tocolor(255, 195, 65, 75)

    for i = 1, #units do
        local anchor = getUnitAnchor(units[i])
        if anchor then
            local ux, uy = getElementPosition(anchor)
            if isFinite(ux) and isFinite(uy) then
                local distSq = ((ux - px) * (ux - px)) + ((uy - py) * (uy - py))
                if distSq <= (maxCullDist * maxCullDist) then
                    local _, _, rz = getElementRotation(anchor)
                    local headingDeg = tonumber(rz) or 0.0
                    local ax, ay = projectWorldToRadar(
                        ux, uy, px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, pxPerMeterX, pxPerMeterY
                    )
                    local prevArcX, prevArcY = nil, nil
                    for s = 0, CONE_ARC_SEGMENTS do
                        local t = s / CONE_ARC_SEGMENTS
                        local deg = headingDeg - halfAngleDeg + (t * 2.0 * halfAngleDeg)
                        local rad = math.rad(deg)
                        local tipWx = ux + (-math.sin(rad) * coneRange)
                        local tipWy = uy + (math.cos(rad) * coneRange)
                        local tipX, tipY = projectWorldToRadar(
                            tipWx, tipWy, px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, pxPerMeterX, pxPerMeterY
                        )
                        if s == 0 or s == CONE_ARC_SEGMENTS then
                            drawClippedLine(ax, ay, tipX, tipY, rcx, rcy, radarRx, radarRy, edgeCol, 1.5)
                        else
                            drawClippedLine(ax, ay, tipX, tipY, rcx, rcy, radarRx, radarRy, rayCol, 1.2)
                        end
                        if prevArcX ~= nil then
                            drawClippedLine(prevArcX, prevArcY, tipX, tipY, rcx, rcy, radarRx, radarRy, edgeCol, 1.5)
                        end
                        prevArcX, prevArcY = tipX, tipY
                    end
                end
            end
        end
    end
end

local function renderPoliceRadarOverlay()
    if radarState.stars < 1 or not isElement(localPlayer) then
        return
    end
    if type(dxDrawLine) ~= "function" or type(tocolor) ~= "function" then
        return
    end

    -- CRadar::vec2DRadarOrigin uses the occupied vehicle center when the player is in a vehicle
    local originElem = localPlayer
    if type(getPedOccupiedVehicle) == "function" then
        local veh = getPedOccupiedVehicle(localPlayer)
        if isElement(veh) then
            originElem = veh
        end
    end
    local px, py = getElementPosition(originElem)
    if not isFinite(px) or not isFinite(py) then
        return
    end

    local nowMs = getTickCount()
    local rcx, rcy, radarRx, radarRy = getRadarDiscGeometry(nowMs)
    if radarRx <= 2.0 or radarRy <= 2.0 then
        return
    end

    local radarRange = getEffectiveRadarRange()
    local pxPerMeterX = radarRx / radarRange
    local pxPerMeterY = radarRy / radarRange
    local fwdX, fwdY, rightX, rightY = getCameraBasis2D()

    local useAspectAdjust = (type(dxSetAspectRatioAdjustmentEnabled) == "function")
    if useAspectAdjust then
        dxSetAspectRatioAdjustmentEnabled(true, 4.0 / 3.0)
    end

    if isSearchPhase(radarState.phase) then
        drawSearchZoneOnRadar(
            nowMs, px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, radarRx, radarRy, pxPerMeterX, pxPerMeterY, radarRange
        )
    end
    if radarState.conesEnabled == true then
        drawVisionConesOnRadar(
            px, py, fwdX, fwdY, rightX, rightY, rcx, rcy, radarRx, radarRy, pxPerMeterX, pxPerMeterY, radarRange
        )
    end

    if useAspectAdjust then
        dxSetAspectRatioAdjustmentEnabled(false)
    end
end

local function shouldRenderOverlay()
    if radarState.stars < 1 then
        return false
    end
    if isSearchPhase(radarState.phase)
        and isFinite(radarState.searchCenterX)
        and isFinite(radarState.searchCenterY)
        and isFinite(radarState.searchRadius)
        and radarState.searchRadius > 0
    then
        return true
    end
    if radarState.conesEnabled == true and type(radarState.units) == "table" and #radarState.units > 0 then
        return true
    end
    return false
end

local function syncRenderHandler()
    local wantRender = shouldRenderOverlay()
    if wantRender and not renderBound then
        addEventHandler("onClientRender", root, renderPoliceRadarOverlay)
        renderBound = true
    elseif not wantRender and renderBound then
        if type(removeEventHandler) == "function" then
            removeEventHandler("onClientRender", root, renderPoliceRadarOverlay)
        end
        renderBound = false
    end
end

local function syncPoliceBlips()
    if radarState.stars < 1 or not isElement(localPlayer) then
        destroyAllBlips()
        stopBlipTimer()
        return
    end

    local px, py = getElementPosition(localPlayer)
    if not isFinite(px) or not isFinite(py) then
        destroyAllBlips()
        return
    end

    local maxRange = (GtasaPoliceData and GtasaPoliceData.RADAR_BLIP_RANGE) or 250.0
    local r = blipFlashPhase and RED_R or BLUE_R
    local g = blipFlashPhase and RED_G or BLUE_G
    local b = blipFlashPhase and RED_B or BLUE_B

    local keep = {}
    local units = radarState.units
    for i = 1, #units do
        local anchor = getUnitAnchor(units[i])
        if anchor then
            local ux, uy = getElementPosition(anchor)
            if isFinite(ux) and isFinite(uy) then
                local dist = GtasaPoliceData.dist2D(px, py, ux, uy)
                if dist <= maxRange then
                    keep[anchor] = true
                    local existing = unitBlips[anchor]
                    if isElement(existing) then
                        if type(setBlipColor) == "function" then
                            setBlipColor(existing, r, g, b, 255)
                        end
                    elseif type(createBlipAttachedTo) == "function" then
                        local blip = createBlipAttachedTo(anchor, 0, 2, r, g, b, 255, 0, maxRange)
                        if isElement(blip) then
                            unitBlips[anchor] = blip
                        end
                    end
                end
            end
        end
    end

    for anchor, blip in pairs(unitBlips) do
        if not keep[anchor] or not isElement(anchor) then
            if isElement(blip) then
                destroyElement(blip)
            end
            unitBlips[anchor] = nil
        end
    end

    if not blipTimer or not isTimer(blipTimer) then
        blipTimer = setTimer(function()
            blipFlashPhase = not blipFlashPhase
            syncPoliceBlips()
            syncRenderHandler()
        end, BLIP_FLASH_INTERVAL_MS, 0)
    end
end

local function clearRadarState()
    radarState.stars = 0
    radarState.phase = "clear"
    radarState.searchCenterX = nil
    radarState.searchCenterY = nil
    radarState.searchRadius = nil
    radarState.units = {}
    destroyAllBlips()
    stopBlipTimer()
    syncRenderHandler()
end

local function handleRadarState(payload)
    if type(payload) ~= "table" then
        return
    end
    if type(payload.showCones) == "boolean" then
        radarState.conesEnabled = payload.showCones
    elseif type(payload.conesEnabled) == "boolean" then
        radarState.conesEnabled = payload.conesEnabled
    end

    local stars = tonumber(payload.stars) or 0
    local phase = payload.phase or "clear"
    if stars < 1 or isClearPhase(phase) then
        clearRadarState()
        return
    end

    radarState.stars = stars
    radarState.phase = phase
    radarState.searchCenterX = isFinite(payload.searchCenterX) and payload.searchCenterX or nil
    radarState.searchCenterY = isFinite(payload.searchCenterY) and payload.searchCenterY or nil
    radarState.searchRadius = isFinite(payload.searchRadius) and payload.searchRadius or nil

    local cleaned = {}
    if type(payload.units) == "table" then
        for i = 1, #payload.units do
            local u = payload.units[i]
            if getUnitAnchor(u) ~= nil then
                cleaned[#cleaned + 1] = {
                    veh = isElement(u.veh) and u.veh or nil,
                    ped = (isElement(u.ped) and not isPedDead(u.ped)) and u.ped or nil,
                    model = u.model,
                }
            end
        end
    end
    radarState.units = cleaned

    syncPoliceBlips()
    syncRenderHandler()
end

local function handleRadarEvadeStatus(status)
    if type(status) ~= "table" then
        return
    end
    if type(status.showCones) == "boolean" then
        radarState.conesEnabled = status.showCones
    elseif type(status.conesEnabled) == "boolean" then
        radarState.conesEnabled = status.conesEnabled
    end

    local stars = tonumber(status.stars) or 0
    local phase = status.phase or "clear"
    if stars < 1 or isClearPhase(phase) then
        clearRadarState()
        return
    end

    radarState.stars = stars
    radarState.phase = phase
    if isFinite(status.searchCenterX) and isFinite(status.searchCenterY) then
        radarState.searchCenterX = status.searchCenterX
        radarState.searchCenterY = status.searchCenterY
    elseif not isSearchPhase(phase) then
        radarState.searchCenterX = nil
        radarState.searchCenterY = nil
    end
    if isFinite(status.searchRadius) then
        radarState.searchRadius = status.searchRadius
    elseif not isSearchPhase(phase) then
        radarState.searchRadius = nil
    end

    if #radarState.units == 0 and type(GtasaPoliceClient.getRadarSnapshot) == "function" then
        local snap = GtasaPoliceClient.getRadarSnapshot()
        if type(snap) == "table" and type(snap.units) == "table" and #snap.units > 0 then
            radarState.units = snap.units
        end
    end

    syncPoliceBlips()
    syncRenderHandler()
end

local function handleRadarElementDestroy()
    local blip = unitBlips[source]
    if blip then
        if isElement(blip) then
            destroyElement(blip)
        end
        unitBlips[source] = nil
    end
    if type(radarState.units) == "table" and #radarState.units > 0 then
        for i = #radarState.units, 1, -1 do
            local u = radarState.units[i]
            if u.veh == source then u.veh = nil end
            if u.ped == source then u.ped = nil end
            if getUnitAnchor(u) == nil then
                table.remove(radarState.units, i)
            end
        end
        syncRenderHandler()
    end
end

local function handleRadarWasted()
    clearRadarState()
end

function getPoliceMapOverlay()
    if radarState.stars < 1 or isClearPhase(radarState.phase) then
        return {
            phase = "clear",
            stars = 0,
            searchCenterX = nil,
            searchCenterY = nil,
            searchRadius = nil,
            conesEnabled = (radarState.conesEnabled == true),
            units = {},
        }
    end

    local coneRange = (GtasaPoliceData and GtasaPoliceData.VISION_RANGE_NORMAL) or 75.0
    local outUnits = {}
    local seen = {}
    for i = 1, #radarState.units do
        local anchor = getUnitAnchor(radarState.units[i])
        if anchor and not seen[anchor] then
            seen[anchor] = true
            local ux, uy = getElementPosition(anchor)
            if isFinite(ux) and isFinite(uy) then
                local _, _, rz = getElementRotation(anchor)
                outUnits[#outUnits + 1] = {
                    x = ux,
                    y = uy,
                    rotZ = tonumber(rz) or 0.0,
                    range = coneRange,
                }
            end
        end
    end

    return {
        phase = radarState.phase,
        stars = radarState.stars,
        searchCenterX = radarState.searchCenterX,
        searchCenterY = radarState.searchCenterY,
        searchRadius = radarState.searchRadius,
        conesEnabled = (radarState.conesEnabled == true),
        units = outUnits,
    }
end

GtasaPoliceClient.getPoliceMapOverlay = getPoliceMapOverlay
GtasaPoliceClient.clipSegmentToCircle = clipSegmentToCircle
GtasaPoliceClient.clipSegmentToEllipse = clipSegmentToEllipse
GtasaPoliceClient.getEffectiveRadarRange = getEffectiveRadarRange

local handleRadarResourceStop
handleRadarResourceStop = function()
    clearRadarState()
    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:police:radarState", resourceRoot, handleRadarState)
        removeEventHandler("gtasa:police:evadeStatus", resourceRoot, handleRadarEvadeStatus)
        removeEventHandler("onClientElementDestroy", root, handleRadarElementDestroy)
        removeEventHandler("onClientResourceStop", resourceRoot, handleRadarResourceStop)
        if localPlayer ~= nil then
            removeEventHandler("onClientPlayerWasted", localPlayer, handleRadarWasted)
        end
    end
end

addEventHandler("gtasa:police:radarState", resourceRoot, handleRadarState)
addEventHandler("gtasa:police:evadeStatus", resourceRoot, handleRadarEvadeStatus)
addEventHandler("onClientElementDestroy", root, handleRadarElementDestroy)
addEventHandler("onClientResourceStop", resourceRoot, handleRadarResourceStop)
if localPlayer ~= nil then
    addEventHandler("onClientPlayerWasted", localPlayer, handleRadarWasted)
end

local loadedMock = package and package.loaded and package.loaded["tests.harness.mta_mock"]
if type(loadedMock) == "table" and type(loadedMock.registerExport) == "function" then
    loadedMock.registerExport("gtasa_police", "getPoliceMapOverlay", getPoliceMapOverlay)
end
