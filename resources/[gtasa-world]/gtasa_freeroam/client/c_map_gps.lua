-- luacheck: globals root resourceRoot localPlayer exports GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals isElement getElementsByType getElementPosition getPlayerName isPedInVehicle getPedOccupiedVehicle
-- luacheck: globals createBlip destroyElement fileExists guiGetScreenSize getCursorPosition isCursorShowing
-- luacheck: globals dxDrawRectangle dxDrawImage dxDrawText dxDrawLine tocolor
-- luacheck: globals bindKey addCommandHandler addEventHandler removeEventHandler outputChatBox
-- luacheck: globals getKeyState getAnalogControlState getTickCount

GtasaFreeroamClient = GtasaFreeroamClient or {}

local mapOpen = false
local hasMapImage = false
local mapCrosshairX = 0
local mapCrosshairY = 0
local mapOpenedTick = 0
local MAP_CONFIRM_DEBOUNCE_MS = 180
local cachedMapPois = nil
local poisFromWorld = false
local categoryFilter = {}
local waypointState = nil
local mapRenderRegistered = false

local MAP_BASE_LOCKED_CONTROLS = {
    "fire",
    "aim_weapon",
    "vehicle_fire",
    "vehicle_secondary_fire",
    "enter_exit",
}

local MAP_FOOT_LOCKED_CONTROLS = {
    "jump",
    "sprint",
    "crouch",
    "forwards",
    "backwards",
    "left",
    "right",
}

local function initCategoryFilters()
    local cats = (GtasaFreeroamData and GtasaFreeroamData.MAP_POI_CATEGORIES) or {}
    for i = 1, #cats do
        local cid = cats[i].id
        if categoryFilter[cid] == nil then
            categoryFilter[cid] = true
        end
    end
end

local function refreshMapPoisOnOpen()
    initCategoryFilters()
    if poisFromWorld and cachedMapPois and #cachedMapPois > 0 then
        return cachedMapPois
    end
    if exports and exports.gtasa_world then
        local ok, res = pcall(function()
            return exports.gtasa_world:getWorldMapPOIs()
        end)
        if ok and type(res) == "table" and #res > 0 then
            cachedMapPois = res
            poisFromWorld = true
            return cachedMapPois
        end
    end
    if not cachedMapPois or #cachedMapPois == 0 then
        cachedMapPois = (GtasaFreeroamData and GtasaFreeroamData.FALLBACK_MAP_POIS) or {}
    end
    return cachedMapPois
end

local function getCachedMapPois()
    initCategoryFilters()
    if not cachedMapPois or #cachedMapPois == 0 then
        cachedMapPois = (GtasaFreeroamData and GtasaFreeroamData.FALLBACK_MAP_POIS) or {}
    end
    return cachedMapPois
end

local function isPlayerDrivingOrInVehicle()
    if type(isPedInVehicle) == "function" then
        return isPedInVehicle(localPlayer) == true
    end
    if type(getPedOccupiedVehicle) == "function" then
        return isElement(getPedOccupiedVehicle(localPlayer))
    end
    return false
end

local function applyMapControlLocks(locked, overrideInVeh)
    if type(GtasaFreeroamClient.lockControl) ~= "function" then
        return
    end
    for i = 1, #MAP_BASE_LOCKED_CONTROLS do
        GtasaFreeroamClient.lockControl("map", MAP_BASE_LOCKED_CONTROLS[i], locked)
    end
    if locked then
        local inVeh
        if overrideInVeh ~= nil then
            inVeh = (overrideInVeh == true)
        else
            inVeh = isPlayerDrivingOrInVehicle()
        end
        for i = 1, #MAP_FOOT_LOCKED_CONTROLS do
            GtasaFreeroamClient.lockControl("map", MAP_FOOT_LOCKED_CONTROLS[i], not inVeh)
        end
    else
        for i = 1, #MAP_FOOT_LOCKED_CONTROLS do
            GtasaFreeroamClient.lockControl("map", MAP_FOOT_LOCKED_CONTROLS[i], false)
        end
    end
end

local function getMapLayout()
    local sw, sh = guiGetScreenSize()
    local legendW = 196
    local gap = 10
    local maxSquareH = sh - 84
    local maxSquareW = sw - legendW - gap - 28
    local size = math.floor(math.min(maxSquareH, maxSquareW, math.min(sw, sh) * 0.78))
    if size < 260 then
        size = 260
    end
    local totalW = size + gap + legendW
    local mx = math.max(12, math.floor((sw - totalW) * 0.5))
    local my = math.max(34, math.floor((sh - size - 36) * 0.5))
    local lx = mx + size + gap
    local ly = my
    return mx, my, size, lx, ly, legendW, sw, sh
end

local function worldToMapPx(wx, wy, mx, my, size)
    local px = mx + ((wx + 3000.0) / 6000.0) * size
    local py = my + ((3000.0 - wy) / 6000.0) * size
    return px, py
end

local function mapPxToWorld(px, py, mx, my, size)
    local wx = ((px - mx) / size) * 6000.0 - 3000.0
    local wy = 3000.0 - ((py - my) / size) * 6000.0
    wx = math.max(-3000.0, math.min(3000.0, wx))
    wy = math.max(-3000.0, math.min(3000.0, wy))
    return wx, wy
end

local function readMapControllerAxis()
    local ax, ay = 0, 0
    local inVeh = isPlayerDrivingOrInVehicle()
    if type(getAnalogControlState) == "function" then
        if inVeh then
            local sLeft = getAnalogControlState("special_control_left", true) or 0
            local sRight = getAnalogControlState("special_control_right", true) or 0
            local sUp = getAnalogControlState("special_control_up", true) or 0
            local sDown = getAnalogControlState("special_control_down", true) or 0
            ax = sRight - sLeft
            ay = sUp - sDown
        else
            local fwd = getAnalogControlState("forwards", true) or 0
            local back = getAnalogControlState("backwards", true) or 0
            local left = getAnalogControlState("left", true) or 0
            local right = getAnalogControlState("right", true) or 0
            ax = right - left
            ay = fwd - back
        end
    end
    if type(getKeyState) == "function" then
        if getKeyState("pov_left") or ((not inVeh) and getKeyState("arrow_l")) then
            ax = -1
        elseif getKeyState("pov_right") or ((not inVeh) and getKeyState("arrow_r")) then
            ax = 1
        end
        if getKeyState("pov_up") or ((not inVeh) and getKeyState("arrow_u")) then
            ay = 1
        elseif getKeyState("pov_down") or ((not inVeh) and getKeyState("arrow_d")) then
            ay = -1
        end
    end
    return ax, ay
end

local function findNearestVisiblePoiAtScreen(targetPx, targetPy, mx, my, size, maxDistPx)
    local pois = getCachedMapPois()
    local bestPoi = nil
    local bestDistSq = (maxDistPx or 14) * (maxDistPx or 14)
    for i = 1, #pois do
        local poi = pois[i]
        if categoryFilter[poi.category] ~= false then
            local px, py = worldToMapPx(poi.x, poi.y, mx, my, size)
            local dx = px - targetPx
            local dy = py - targetPy
            local dSq = dx * dx + dy * dy
            if dSq <= bestDistSq then
                bestDistSq = dSq
                bestPoi = poi
            end
        end
    end
    return bestPoi
end

local renderMapAndGps

local function syncMapRenderHandler()
    local shouldRender = (mapOpen == true) or (waypointState ~= nil)
    if shouldRender and not mapRenderRegistered then
        addEventHandler("onClientRender", root, renderMapAndGps)
        mapRenderRegistered = true
    elseif not shouldRender and mapRenderRegistered then
        removeEventHandler("onClientRender", root, renderMapAndGps)
        mapRenderRegistered = false
    end
end

function GtasaFreeroamClient.clearWaypoint(silent)
    if waypointState and isElement(waypointState.blip) then
        destroyElement(waypointState.blip)
    end
    local hadWaypoint = (waypointState ~= nil)
    waypointState = nil
    syncMapRenderHandler()
    if hadWaypoint and not silent and type(outputChatBox) == "function" then
        outputChatBox("[GPS] Waypoint removido.", 235, 195, 90)
    end
end

function GtasaFreeroamClient.setWaypoint(wx, wy, label)
    local nx = tonumber(wx)
    local ny = tonumber(wy)
    if not nx or not ny then
        return false
    end
    nx = math.max(-3000.0, math.min(3000.0, nx))
    ny = math.max(-3000.0, math.min(3000.0, ny))

    if waypointState and isElement(waypointState.blip) then
        destroyElement(waypointState.blip)
    end

    local blip = nil
    if type(createBlip) == "function" then
        blip = createBlip(nx, ny, 0, 41, 2, 255, 60, 60, 255, 0, 16383)
    end
    local cleanLabel = (type(label) == "string" and label ~= "")
        and label
        or string.format("Ponto (%.0f, %.0f)", nx, ny)

    waypointState = {
        x = nx,
        y = ny,
        label = cleanLabel,
        blip = blip,
    }
    syncMapRenderHandler()
    if type(outputChatBox) == "function" then
        outputChatBox("[GPS] Destino marcado: " .. cleanLabel, 120, 230, 150)
    end
    return true
end

function GtasaFreeroamClient.getWaypoint()
    return waypointState
end

function GtasaFreeroamClient.isMapOpen()
    return mapOpen == true
end

function GtasaFreeroamClient.toggleMap(forceState)
    local nextOpen
    if forceState ~= nil then
        nextOpen = (forceState == true)
    else
        nextOpen = not mapOpen
    end
    if nextOpen == mapOpen then
        return
    end
    mapOpen = nextOpen

    if mapOpen then
        mapOpenedTick = (type(getTickCount) == "function" and getTickCount()) or 0
        refreshMapPoisOnOpen()
        if type(GtasaFreeroamClient.closeMenusForMap) == "function" then
            GtasaFreeroamClient.closeMenusForMap()
        end
        local lx, ly = getElementPosition(localPlayer)
        mapCrosshairX = tonumber(lx) or 0
        mapCrosshairY = tonumber(ly) or 0
        if type(GtasaFreeroamClient.setCameraOwner) == "function" then
            GtasaFreeroamClient.setCameraOwner("map", true)
        end
        applyMapControlLocks(true)
    else
        applyMapControlLocks(false)
        if type(GtasaFreeroamClient.setCameraOwner) == "function" then
            GtasaFreeroamClient.setCameraOwner("map", false)
        end
    end

    if type(GtasaFreeroamClient.updateCursorState) == "function" then
        GtasaFreeroamClient.updateCursorState()
    elseif type(GtasaFreeroamClient.syncOverlayElementData) == "function" then
        GtasaFreeroamClient.syncOverlayElementData()
    end
    syncMapRenderHandler()
end

local function markWaypointAtCrosshair()
    local mx, my, size = getMapLayout()
    local cx, cy = worldToMapPx(mapCrosshairX, mapCrosshairY, mx, my, size)
    local snapPoi = findNearestVisiblePoiAtScreen(cx, cy, mx, my, size, 14)
    if snapPoi then
        mapCrosshairX = snapPoi.x
        mapCrosshairY = snapPoi.y
        GtasaFreeroamClient.setWaypoint(snapPoi.x, snapPoi.y, snapPoi.name)
    else
        GtasaFreeroamClient.setWaypoint(mapCrosshairX, mapCrosshairY, nil)
    end
end

local function handleMapConfirm()
    if not mapOpen then
        return
    end
    local now = (type(getTickCount) == "function" and getTickCount()) or 0
    if (now - mapOpenedTick) < MAP_CONFIRM_DEBOUNCE_MS then
        return
    end
    markWaypointAtCrosshair()
end

local function handleMapClick(button, btnState, absX, absY)
    if not mapOpen or btnState ~= "down" then
        return
    end

    if button == "right" then
        if waypointState ~= nil then
            GtasaFreeroamClient.clearWaypoint(false)
        else
            GtasaFreeroamClient.toggleMap(false)
        end
        return
    end

    if button ~= "left" then
        return
    end

    local mx, my, size, lx, ly, legendW = getMapLayout()
    local cats = (GtasaFreeroamData and GtasaFreeroamData.MAP_POI_CATEGORIES) or {}
    local rowH = 22
    local legendStartY = ly + 32

    if absX >= lx and absX <= (lx + legendW) and absY >= legendStartY then
        local relIdx = math.floor((absY - legendStartY) / rowH) + 1
        if relIdx >= 1 and relIdx <= #cats then
            local cat = cats[relIdx]
            categoryFilter[cat.id] = (categoryFilter[cat.id] == false)
            return
        end
        local clearBtnY = legendStartY + (#cats * rowH) + 70
        if absX >= (lx + 8) and absX <= (lx + legendW - 8)
            and absY >= clearBtnY and absY <= (clearBtnY + 24) then
            GtasaFreeroamClient.clearWaypoint(false)
            return
        end
    end

    if absX >= mx and absX <= (mx + size) and absY >= my and absY <= (my + size) then
        local snapPoi = findNearestVisiblePoiAtScreen(absX, absY, mx, my, size, 14)
        if snapPoi then
            mapCrosshairX = snapPoi.x
            mapCrosshairY = snapPoi.y
            GtasaFreeroamClient.setWaypoint(snapPoi.x, snapPoi.y, snapPoi.name)
        else
            local wx, wy = mapPxToWorld(absX, absY, mx, my, size)
            mapCrosshairX = wx
            mapCrosshairY = wy
            GtasaFreeroamClient.setWaypoint(wx, wy, nil)
        end
        return
    end
end

renderMapAndGps = function()
    local lxPlayer, lyPlayer = getElementPosition(localPlayer)
    lxPlayer = tonumber(lxPlayer) or 0
    lyPlayer = tonumber(lyPlayer) or 0

    local wpDist = nil
    if waypointState then
        local dx = waypointState.x - lxPlayer
        local dy = waypointState.y - lyPlayer
        wpDist = math.sqrt(dx * dx + dy * dy)
        if wpDist < 20.0 then
            local arrivedName = waypointState.label
            GtasaFreeroamClient.clearWaypoint(true)
            if type(outputChatBox) == "function" then
                outputChatBox("[GPS] Voce chegou ao destino: " .. tostring(arrivedName), 110, 235, 130)
            end
            wpDist = nil
        end
    end

    local sw, sh = guiGetScreenSize()

    if not mapOpen then
        if waypointState and wpDist then
            local pillText = string.format("GPS: %s - %d m", waypointState.label, math.floor(wpDist + 0.5))
            local pillW = math.min(360, math.max(190, string.len(pillText) * 7 + 24))
            local px = 10
            local py = sh - 54
            dxDrawRectangle(px, py, pillW, 22, tocolor(14, 18, 24, 210))
            dxDrawRectangle(px, py, 4, 22, tocolor(255, 70, 70, 245))
            dxDrawText(
                pillText,
                px + 10,
                py,
                px + pillW - 6,
                py + 22,
                tocolor(255, 220, 120, 245),
                0.90,
                "default-bold",
                "left",
                "center"
            )
        end
        return
    end

    local ax, ay = readMapControllerAxis()
    if math.abs(ax) > 0.2 or math.abs(ay) > 0.2 then
        mapCrosshairX = math.max(-2950, math.min(2950, mapCrosshairX + (ax * 42)))
        mapCrosshairY = math.max(-2950, math.min(2950, mapCrosshairY + (ay * 42)))
    end

    local mx, my, size, lx, ly, legendW = getMapLayout()
    dxDrawRectangle(0, 0, sw, sh, tocolor(0, 0, 0, 165))
    dxDrawRectangle(mx - 4, my - 28, size + 8, size + 70, tocolor(18, 22, 28, 242))
    dxDrawText(
        "MAPA DE LOCALIZACAO & GPS SAN ANDREAS (SEM TELEPORTE)",
        mx,
        my - 26,
        mx + size,
        my - 2,
        tocolor(255, 215, 70, 255),
        0.95,
        "default-bold",
        "center",
        "center"
    )

    if hasMapImage then
        dxDrawImage(mx, my, size, size, "img/map.png")
    else
        dxDrawRectangle(mx, my, size, size, tocolor(32, 65, 95, 255))
    end

    local pois = getCachedMapPois()
    local catById = (GtasaFreeroamData and GtasaFreeroamData.MAP_POI_CATEGORY_BY_ID) or {}
    local countsByCat = {}

    local cursorPx, cursorPy = worldToMapPx(mapCrosshairX, mapCrosshairY, mx, my, size)
    if type(isCursorShowing) == "function" and isCursorShowing() and type(getCursorPosition) == "function" then
        local relX, relY = getCursorPosition()
        if type(relX) == "number" and type(relY) == "number" then
            local absX = relX * sw
            local absY = relY * sh
            if absX >= mx and absX <= (mx + size) and absY >= my and absY <= (my + size) then
                cursorPx = absX
                cursorPy = absY
            end
        end
    end

    local hoveredPoi = findNearestVisiblePoiAtScreen(cursorPx, cursorPy, mx, my, size, 14)

    for i = 1, #pois do
        local poi = pois[i]
        countsByCat[poi.category] = (countsByCat[poi.category] or 0) + 1
        if categoryFilter[poi.category] ~= false then
            local cat = catById[poi.category] or { r = 230, g = 230, b = 230, tag = "?" }
            local px, py = worldToMapPx(poi.x, poi.y, mx, my, size)
            if poi == hoveredPoi then
                dxDrawRectangle(px - 7, py - 7, 14, 14, tocolor(255, 255, 255, 250))
            else
                dxDrawRectangle(px - 6, py - 6, 12, 12, tocolor(0, 0, 0, 225))
            end
            dxDrawRectangle(px - 5, py - 5, 10, 10, tocolor(cat.r, cat.g, cat.b, 240))
            dxDrawText(
                cat.tag or "?",
                px - 5,
                py - 5,
                px + 5,
                py + 5,
                tocolor(12, 12, 12, 255),
                0.78,
                "default-bold",
                "center",
                "center"
            )
        end
    end

    -- Draw active GPS Waypoint on map
    if waypointState then
        local wpx, wpy = worldToMapPx(waypointState.x, waypointState.y, mx, my, size)
        dxDrawRectangle(wpx - 7, wpy - 7, 14, 14, tocolor(255, 255, 255, 245))
        dxDrawRectangle(wpx - 5, wpy - 5, 10, 10, tocolor(255, 50, 50, 255))
        dxDrawText(
            "GPS",
            wpx + 8,
            wpy - 8,
            wpx + 80,
            wpy + 10,
            tocolor(255, 95, 95, 255),
            0.88,
            "default-bold"
        )
    end

    -- Draw online players with vertical label stacking when close
    local players = getElementsByType("player")
    local placedPlayers = {}
    for i = 1, #players do
        local p = players[i]
        if isElement(p) then
            local wx, wy = getElementPosition(p)
            if type(wx) == "number" and type(wy) == "number" then
                local px, py = worldToMapPx(wx, wy, mx, my, size)
                local stackIdx = 0
                for j = 1, #placedPlayers do
                    local prev = placedPlayers[j]
                    local dpx = px - prev.px
                    local dpy = py - prev.py
                    if (dpx * dpx + dpy * dpy) < (18 * 18) then
                        stackIdx = stackIdx + 1
                    end
                end
                table.insert(placedPlayers, { px = px, py = py })

                local isMe = (p == localPlayer)
                local col = isMe and tocolor(80, 255, 90, 255) or tocolor(80, 195, 255, 255)
                dxDrawRectangle(px - 5, py - 5, 10, 10, tocolor(0, 0, 0, 235))
                dxDrawRectangle(px - 4, py - 4, 8, 8, col)
                local labelY = py - 8 + (stackIdx * 13)
                dxDrawText(
                    getPlayerName(p) or "Player",
                    px + 7,
                    labelY,
                    px + 150,
                    labelY + 14,
                    col,
                    0.90,
                    "default-bold"
                )
            end
        end
    end

    -- Draw controller/keyboard crosshair
    local cx, cy = worldToMapPx(mapCrosshairX, mapCrosshairY, mx, my, size)
    if type(dxDrawLine) == "function" then
        dxDrawLine(cx - 10, cy, cx + 10, cy, tocolor(255, 225, 45, 245), 2)
        dxDrawLine(cx, cy - 10, cx, cy + 10, tocolor(255, 225, 45, 245), 2)
    else
        dxDrawRectangle(cx - 4, cy - 4, 8, 8, tocolor(255, 225, 45, 245))
    end

    -- Draw lateral legend box with category counts and filter toggles
    local cats = (GtasaFreeroamData and GtasaFreeroamData.MAP_POI_CATEGORIES) or {}
    local rowH = 22
    local legendH = 38 + (#cats * rowH) + 102
    dxDrawRectangle(lx, ly, legendW, legendH, tocolor(18, 22, 28, 242))
    dxDrawRectangle(lx, ly, legendW, 26, tocolor(32, 38, 52, 248))
    dxDrawText(
        "LEGENDA (CLIQUE FILTRA)",
        lx + 6,
        ly,
        lx + legendW - 6,
        ly + 26,
        tocolor(255, 215, 70, 255),
        0.82,
        "default-bold",
        "center",
        "center"
    )

    local legendStartY = ly + 32
    for i = 1, #cats do
        local cat = cats[i]
        local ry = legendStartY + ((i - 1) * rowH)
        local enabled = (categoryFilter[cat.id] ~= false)
        local alpha = enabled and 245 or 95
        dxDrawRectangle(lx + 8, ry + 4, 12, 12, tocolor(0, 0, 0, alpha))
        dxDrawRectangle(lx + 9, ry + 5, 10, 10, tocolor(cat.r, cat.g, cat.b, alpha))
        dxDrawText(
            cat.tag,
            lx + 9,
            ry + 5,
            lx + 19,
            ry + 15,
            tocolor(12, 12, 12, alpha),
            0.75,
            "default-bold",
            "center",
            "center"
        )
        local count = countsByCat[cat.id] or 0
        local rowLabel = string.format("%s (%d)%s", cat.label, count, enabled and "" or " [OFF]")
        dxDrawText(
            rowLabel,
            lx + 26,
            ry,
            lx + legendW - 6,
            ry + rowH,
            enabled and tocolor(235, 235, 235, 245) or tocolor(140, 140, 140, 180),
            0.84,
            "default-bold",
            "left",
            "center"
        )
    end

    local extraY = legendStartY + (#cats * rowH) + 6
    local extraItems = {
        { label = "Voce (Local)", r = 80, g = 255, b = 90 },
        { label = "Amigos Online", r = 80, g = 195, b = 255 },
        { label = "Waypoint GPS", r = 255, g = 55, b = 55 },
    }
    for i = 1, #extraItems do
        local ex = extraItems[i]
        local ry = extraY + ((i - 1) * 20)
        dxDrawRectangle(lx + 9, ry + 5, 10, 10, tocolor(ex.r, ex.g, ex.b, 245))
        dxDrawText(
            ex.label,
            lx + 26,
            ry,
            lx + legendW - 6,
            ry + 20,
            tocolor(210, 220, 230, 235),
            0.82,
            "default",
            "left",
            "center"
        )
    end

    local clearBtnY = legendStartY + (#cats * rowH) + 70
    local clearBtnBg = waypointState and tocolor(165, 45, 45, 235) or tocolor(55, 60, 70, 185)
    dxDrawRectangle(lx + 8, clearBtnY, legendW - 16, 24, clearBtnBg)
    dxDrawText(
        "Limpar GPS",
        lx + 8,
        clearBtnY,
        lx + legendW - 8,
        clearBtnY + 24,
        tocolor(245, 245, 245, 245),
        0.86,
        "default-bold",
        "center",
        "center"
    )

    -- 2-line Footer Tooltip (fits cleanly at 720p)
    local line1
    if hoveredPoi then
        local hCat = catById[hoveredPoi.category]
        local catLabel = (hCat and hCat.label) or hoveredPoi.category
        local pdx = hoveredPoi.x - lxPlayer
        local pdy = hoveredPoi.y - lyPlayer
        local pDist = math.floor(math.sqrt(pdx * pdx + pdy * pdy) + 0.5)
        line1 = string.format("[%s] %s - Distancia: %d m", catLabel, hoveredPoi.name, pDist)
    elseif waypointState and wpDist then
        line1 = string.format("GPS Ativo: %s - %d m", waypointState.label, math.floor(wpDist + 0.5))
    else
        local cwx, cwy = mapPxToWorld(cursorPx, cursorPy, mx, my, size)
        line1 = string.format("Posicao: (%.0f, %.0f) - Aponte para um icone para ver detalhes", cwx, cwy)
    end

    local line2 = "[Esq / A] Marcar GPS  |  [Dir / X / Del] Limpar GPS  |  [Legenda] Filtrar  |  [M / B] Fechar"
    local fy = my + size + 3
    dxDrawText(
        line1,
        mx + 6,
        fy,
        mx + size - 6,
        fy + 18,
        tocolor(255, 225, 110, 250),
        0.86,
        "default-bold",
        "center",
        "center"
    )
    dxDrawText(
        line2,
        mx + 6,
        fy + 18,
        mx + size - 6,
        fy + 35,
        tocolor(195, 205, 215, 235),
        0.80,
        "default",
        "center",
        "center"
    )
end

addEventHandler("onClientClick", root, handleMapClick)

addEventHandler("onClientResourceStart", resourceRoot, function()
    hasMapImage = (type(fileExists) == "function" and fileExists("img/map.png")) == true
    initCategoryFilters()

    bindKey("m", "down", function()
        GtasaFreeroamClient.toggleMap()
    end)
    bindKey("joy1", "down", handleMapConfirm)
    bindKey("enter", "down", handleMapConfirm)
    bindKey("joy3", "down", function()
        if mapOpen then
            GtasaFreeroamClient.clearWaypoint(false)
        end
    end)
    bindKey("delete", "down", function()
        if mapOpen and not isPlayerDrivingOrInVehicle() then
            GtasaFreeroamClient.clearWaypoint(false)
        end
    end)
    bindKey("joy2", "down", function()
        if mapOpen then
            GtasaFreeroamClient.toggleMap(false)
        end
    end)
    bindKey("backspace", "down", function()
        if mapOpen then
            GtasaFreeroamClient.toggleMap(false)
        end
    end)

    addEventHandler("onClientPlayerVehicleEnter", localPlayer, function()
        if mapOpen then
            applyMapControlLocks(true, true)
        end
    end)
    addEventHandler("onClientPlayerVehicleExit", localPlayer, function()
        if mapOpen then
            applyMapControlLocks(true, false)
        end
    end)
    addEventHandler("onClientPlayerWasted", localPlayer, function()
        if mapOpen then
            GtasaFreeroamClient.toggleMap(false)
        end
    end)

    addCommandHandler("mapa", function()
        GtasaFreeroamClient.toggleMap()
    end)
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    if mapOpen then
        mapOpen = false
        applyMapControlLocks(false)
        if type(GtasaFreeroamClient.setCameraOwner) == "function" then
            GtasaFreeroamClient.setCameraOwner("map", false)
        end
    end
    GtasaFreeroamClient.clearWaypoint(true)
    if type(GtasaFreeroamClient.syncOverlayElementData) == "function" then
        GtasaFreeroamClient.syncOverlayElementData()
    end
    syncMapRenderHandler()
end)
