-- luacheck: globals root resourceRoot localPlayer source
-- luacheck: globals isElement getElementType getElementPosition setElementRotation getElementData setElementData
-- luacheck: globals getElementInterior setElementInterior getElementDimension setElementDimension
-- luacheck: globals isPedDead getPedWeapon getPedOccupiedVehicle isElementSyncer setPedControlState setPedAimTarget
-- luacheck: globals addEvent addEventHandler triggerServerEvent cancelEvent
-- luacheck: globals getTickCount setTimer bindKey toggleControl
-- luacheck: globals guiGetScreenSize dxDrawRectangle dxDrawText tocolor getScreenFromWorldPosition
-- luacheck: globals playSFX3D setSoundMaxDistance setSoundVolume engineSetModelLODDistance
-- luacheck: globals GtasaWorldData

local MENU_MAX_ORIGIN_DIST = 6.0

local menuState = {
    open = false,
    category = nil,
    storeId = nil,
    items = {},
    selected = 1,
}

local menuOriginX = nil
local menuOriginY = nil
local menuOriginZ = nil
local menuOriginInterior = nil
local enterExitLocked = false

local overlayState = {
    label = nil,
    untilTick = 0,
}

local robberyHudState = {
    storeId = nil,
    state = nil,
    untilTick = 0,
}

local toastState = {
    text = nil,
    r = 230,
    g = 220,
    b = 120,
    untilTick = 0,
}

local clientConfig = {
    friendly_fire = true,
}

local lastAimTriggerTick = 0
local lastShotTriggerTick = 0
local combatClerks = {}
local clerkScreams = {}

local function isFirearmWeapon(weaponId)
    local id = tonumber(weaponId)
    if not id or math.floor(id) ~= id then
        return false
    end
    if GtasaWorldData and type(GtasaWorldData.isFirearmWeapon) == "function" then
        return GtasaWorldData.isFirearmWeapon(id)
    end
    return id >= 22 and id <= 38
end

addEvent("gtasa:world:openMenu", true)
addEvent("gtasa:world:closeMenu", true)
addEvent("gtasa:world:showOverlay", true)
addEvent("gtasa:world:notify", true)
addEvent("gtasa:world:robberyUpdate", true)
addEvent("gtasa:world:clerkCombat", true)
addEvent("gtasa:world:clerkScream", true)
addEvent("gtasa:world:syncConfig", true)

local function buildMenuItems(category)
    local list = {}
    if not GtasaWorldData then
        return list
    end
    if category == "ammu_nation" then
        for i = 1, #GtasaWorldData.AMMU_CATALOG do
            local it = GtasaWorldData.AMMU_CATALOG[i]
            table.insert(list, {
                id = it.id,
                label = string.format("%s - $%d", it.name, it.price),
            })
        end
    elseif category == "restaurant" then
        for i = 1, #GtasaWorldData.FOOD_CATALOG do
            local it = GtasaWorldData.FOOD_CATALOG[i]
            table.insert(list, {
                id = it.id,
                label = string.format("%s - $%d", it.name, it.price),
            })
        end
    elseif category == "safehouse" then
        for i = 1, #GtasaWorldData.SAFEHOUSE_SKINS do
            local sid = GtasaWorldData.SAFEHOUSE_SKINS[i]
            table.insert(list, {
                id = sid,
                label = string.format("Skin #%d", sid),
            })
        end
    elseif category == "clothes" and type(GtasaWorldData.CJ_CLOTHES_CATALOG) == "table" then
        for i = 1, #GtasaWorldData.CJ_CLOTHES_CATALOG do
            local it = GtasaWorldData.CJ_CLOTHES_CATALOG[i]
            local suffix = (tonumber(it.price) or 0) > 0 and string.format(" - $%d", it.price) or " (Gratis)"
            table.insert(list, {
                id = it.id,
                label = it.name .. suffix,
            })
        end
    end
    return list
end

local function setEnterExitLocked(locked)
    local isLocked = (locked == true)
    if isElement(localPlayer) and type(setElementData) == "function" then
        setElementData(localPlayer, "gtasa:worldEnterExitLocked", isLocked, false)
    end
    if isLocked then
        if not enterExitLocked then
            enterExitLocked = true
            if type(toggleControl) == "function" then
                toggleControl("enter_exit", false)
            end
        end
    else
        if enterExitLocked then
            enterExitLocked = false
            local freeroamLocked = isElement(localPlayer)
                and type(getElementData) == "function"
                and getElementData(localPlayer, "gtasa:freeroamEnterExitLocked") == true
            if not freeroamLocked and type(toggleControl) == "function" then
                toggleControl("enter_exit", true)
            end
        end
    end
end

local function closeMenu()
    menuState.open = false
    menuState.category = nil
    menuState.storeId = nil
    menuState.items = {}
    menuState.selected = 1
    menuOriginX = nil
    menuOriginY = nil
    menuOriginZ = nil
    menuOriginInterior = nil
    setEnterExitLocked(false)
end

local function openMenu(category, storeId)
    local items = buildMenuItems(category)
    if #items == 0 then
        closeMenu()
        return
    end
    if not isElement(localPlayer) or isPedDead(localPlayer) then
        closeMenu()
        return
    end
    if type(getPedOccupiedVehicle) == "function" and getPedOccupiedVehicle(localPlayer) then
        closeMenu()
        return
    end
    menuState.category = category
    menuState.storeId = storeId
    menuState.items = items
    menuState.selected = 1
    menuState.open = true
    menuOriginX, menuOriginY, menuOriginZ = getElementPosition(localPlayer)
    menuOriginInterior = getElementInterior(localPlayer)
    setEnterExitLocked(true)
end

local function checkMenuStillValid()
    if not menuState.open then
        return false
    end
    if not isElement(localPlayer) or isPedDead(localPlayer) then
        closeMenu()
        return false
    end
    if type(getPedOccupiedVehicle) == "function" and getPedOccupiedVehicle(localPlayer) then
        closeMenu()
        return false
    end
    if menuOriginInterior ~= nil and getElementInterior(localPlayer) ~= menuOriginInterior then
        closeMenu()
        return false
    end
    if menuOriginX ~= nil and menuOriginY ~= nil and menuOriginZ ~= nil then
        local lx, ly, lz = getElementPosition(localPlayer)
        local dx = lx - menuOriginX
        local dy = ly - menuOriginY
        local dz = lz - menuOriginZ
        if (dx * dx + dy * dy + dz * dz) > (MENU_MAX_ORIGIN_DIST * MENU_MAX_ORIGIN_DIST) then
            closeMenu()
            return false
        end
    end
    return true
end

local function isFreeroamOverlayOpen()
    return isElement(localPlayer) and getElementData(localPlayer, "gtasa:uiOverlayOpen") == true
end

addEventHandler("gtasa:world:openMenu", resourceRoot, openMenu)
addEventHandler("gtasa:world:closeMenu", resourceRoot, closeMenu)

addEventHandler("gtasa:world:showOverlay", resourceRoot, function(label, durationMs)
    closeMenu()
    overlayState.label = tostring(label or "")
    overlayState.untilTick = getTickCount() + (tonumber(durationMs) or 3000)
end)

addEventHandler("gtasa:world:notify", resourceRoot, function(msg, r, g, b)
    toastState.text = tostring(msg or "")
    toastState.r = tonumber(r) or 230
    toastState.g = tonumber(g) or 220
    toastState.b = tonumber(b) or 120
    toastState.untilTick = getTickCount() + 4000
end)

addEventHandler("gtasa:world:robberyUpdate", resourceRoot, function(data)
    if type(data) ~= "table" then
        return
    end
    if data.state == "completed" or data.state == "idle" or data.state == "cancelled" then
        robberyHudState.storeId = nil
        robberyHudState.state = nil
        robberyHudState.untilTick = 0
        return
    end
    robberyHudState.storeId = data.storeId
    robberyHudState.state = data.state
    local dur = tonumber(data.durationMs) or tonumber(data.windowMs) or 3000
    robberyHudState.untilTick = getTickCount() + dur
end)

addEventHandler("gtasa:world:syncConfig", resourceRoot, function(cfg)
    if type(cfg) == "table" and cfg.friendly_fire ~= nil then
        clientConfig.friendly_fire = (cfg.friendly_fire == true)
    end
end)

addEventHandler("gtasa:world:clerkCombat", resourceRoot, function(ped, targetPlayer, active)
    if not isElement(ped) then
        return
    end
    if active == true and isElement(targetPlayer) then
        combatClerks[ped] = { target = targetPlayer, firePulse = false }
    else
        combatClerks[ped] = nil
        setPedControlState(ped, "aim_weapon", false)
        setPedControlState(ped, "fire", false)
    end
end)

addEventHandler("gtasa:world:clerkScream", resourceRoot, function(
    clerkPed,
    _storeId,
    interiorId,
    dimensionId,
    clerkSkin,
    mode
)
    local cx, cy, cz = 0, 0, 0
    if isElement(clerkPed) then
        cx, cy, cz = getElementPosition(clerkPed)
    end

    local skinNum = tonumber(clerkSkin) or 0
    local bankId = (skinNum == 205) and 1 or 2
    local soundId = (bankId == 1) and math.random(88, 130) or math.random(69, 100)
    local intId = tonumber(interiorId) or 0
    local dimId = tonumber(dimensionId) or 0

    if type(playSFX3D) == "function" then
        local snd = playSFX3D("pain_a", bankId, soundId, cx, cy, cz, false)
        if isElement(snd) then
            if type(setElementInterior) == "function" then
                setElementInterior(snd, intId)
            end
            if type(setElementDimension) == "function" then
                setElementDimension(snd, dimId)
            end
            if type(setSoundMaxDistance) == "function" then
                setSoundMaxDistance(snd, 30)
            end
            if type(setSoundVolume) == "function" then
                setSoundVolume(snd, 1.0)
            end
        end
    end

    if isElement(clerkPed) then
        local text = (mode == "combat") and "LARGA ISSO, DESGRACADO!" or "SOCORRO! LEVA TUDO!"
        clerkScreams[clerkPed] = {
            ped = clerkPed,
            text = text,
            interior = intId,
            dimension = dimId,
            untilTick = getTickCount() + 2800,
        }
    end
end)

addEventHandler("onClientPlayerDamage", localPlayer, function(attacker)
    if clientConfig.friendly_fire == false
        and isElement(attacker)
        and attacker ~= localPlayer
        and getElementType(attacker) == "player"
    then
        cancelEvent()
    end
end)

addEventHandler("onClientPlayerTarget", localPlayer, function(targetElement)
    if not isElement(targetElement) or getElementType(targetElement) ~= "ped" then
        return
    end
    local storeId = getElementData(targetElement, "gtasa:clerkStoreId")
    if type(storeId) ~= "string" or storeId == "" then
        return
    end
    local weaponId = getPedWeapon(localPlayer) or 0
    if not isFirearmWeapon(weaponId) then
        return
    end
    local now = getTickCount()
    if (now - lastAimTriggerTick) < 1000 then
        return
    end
    lastAimTriggerTick = now
    -- Only send storeId; server validates weapon, interior, distance, and cooldown
    triggerServerEvent("gtasa:world:aimAtClerk", resourceRoot, storeId)
end)

addEventHandler("onClientPedDamage", resourceRoot, function(attacker, weapon)
    if attacker ~= localPlayer then
        return
    end
    if not isElement(source) or getElementType(source) ~= "ped" then
        return
    end
    local storeId = getElementData(source, "gtasa:clerkStoreId")
    if type(storeId) ~= "string" or storeId == "" then
        return
    end
    local store = GtasaWorldData and GtasaWorldData.INTERIORS_BY_ID and GtasaWorldData.INTERIORS_BY_ID[storeId]
    if store and store.category ~= "ammu_nation" then
        return
    end
    local weaponId = tonumber(weapon) or getPedWeapon(localPlayer) or 0
    if not isFirearmWeapon(weaponId) then
        return
    end
    local now = getTickCount()
    if (now - lastShotTriggerTick) < 1000 then
        return
    end
    lastShotTriggerTick = now
    triggerServerEvent("gtasa:world:shotClerk", resourceRoot, storeId)
end)

addEventHandler("onClientResourceStart", resourceRoot, function()
    if GtasaWorldData
        and type(GtasaWorldData.STUNT_LOD_MODELS) == "table"
        and type(engineSetModelLODDistance) == "function"
    then
        for i = 1, #GtasaWorldData.STUNT_LOD_MODELS do
            engineSetModelLODDistance(GtasaWorldData.STUNT_LOD_MODELS[i], 300)
        end
    end
    triggerServerEvent("gtasa:world:clientReady", resourceRoot)
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    closeMenu()
end)

local function moveMenuSelection(delta)
    if isFreeroamOverlayOpen() then
        return
    end
    if not checkMenuStillValid() or #menuState.items == 0 then
        return
    end
    local nextIdx = menuState.selected + delta
    if nextIdx < 1 then
        nextIdx = #menuState.items
    elseif nextIdx > #menuState.items then
        nextIdx = 1
    end
    menuState.selected = nextIdx
end

local function confirmMenuSelection()
    if isFreeroamOverlayOpen() then
        return
    end
    if not checkMenuStillValid() or #menuState.items == 0 then
        return
    end
    local item = menuState.items[menuState.selected]
    if not item then
        return
    end
    if menuState.category == "ammu_nation" then
        triggerServerEvent("gtasa:world:buyAmmu", resourceRoot, item.id, menuState.storeId)
    elseif menuState.category == "restaurant" then
        triggerServerEvent("gtasa:world:buyFood", resourceRoot, item.id, menuState.storeId)
    elseif menuState.category == "safehouse" then
        triggerServerEvent("gtasa:world:setSkin", resourceRoot, item.id)
    elseif menuState.category == "clothes" then
        triggerServerEvent("gtasa:world:buyClothes", resourceRoot, item.id, menuState.storeId)
    end
end

local function tryClaimRegister()
    if isFreeroamOverlayOpen() or isPedDead(localPlayer) then
        return
    end
    local now = getTickCount()
    if robberyHudState.state == "register_open" and robberyHudState.storeId and now <= robberyHudState.untilTick then
        triggerServerEvent("gtasa:world:claimRegister", resourceRoot, robberyHudState.storeId)
    end
end

bindKey("arrow_u", "down", function()
    moveMenuSelection(-1)
end)
bindKey("arrow_d", "down", function()
    moveMenuSelection(1)
end)
bindKey("enter", "down", confirmMenuSelection)
bindKey("backspace", "down", function()
    if isFreeroamOverlayOpen() then
        return
    end
    if menuState.open then
        closeMenu()
    end
end)
bindKey("e", "down", tryClaimRegister)

-- Controller / Gamepad support for store & safehouse menus (D-Pad + A/B)
bindKey("pov_up", "down", function()
    moveMenuSelection(-1)
end)
bindKey("pov_down", "down", function()
    moveMenuSelection(1)
end)
bindKey("joy1", "down", function()
    if isFreeroamOverlayOpen() then
        return
    end
    if menuState.open then
        if checkMenuStillValid() then
            confirmMenuSelection()
        end
    else
        tryClaimRegister()
    end
end)
bindKey("joy2", "down", function()
    if isFreeroamOverlayOpen() then
        return
    end
    if menuState.open then
        closeMenu()
    end
end)

local function updateCombatClerks()
    for ped, info in pairs(combatClerks) do
        if not isElement(ped) or isPedDead(ped) or not isElement(info.target) or isPedDead(info.target) then
            if isElement(ped) then
                setPedControlState(ped, "aim_weapon", false)
                setPedControlState(ped, "fire", false)
            end
            combatClerks[ped] = nil
        elseif isElementSyncer(ped) then
            local px, py = getElementPosition(ped)
            local tx, ty, tz = getElementPosition(info.target)
            local rotZ = -math.deg(math.atan2(tx - px, ty - py))
            setElementRotation(ped, 0, 0, rotZ)
            setPedAimTarget(ped, tx, ty, tz)
            setPedControlState(ped, "aim_weapon", true)
            info.firePulse = not info.firePulse
            setPedControlState(ped, "fire", info.firePulse)
        end
    end
end

setTimer(updateCombatClerks, 150, 0)

local function renderWorldHud()
    local sw, sh = guiGetScreenSize()
    local now = getTickCount()

    -- WASTED / BUSTED overlay
    if overlayState.label and now <= overlayState.untilTick then
        local color = tocolor(220, 40, 40, 240)
        if overlayState.label == "BUSTED" then
            color = tocolor(70, 140, 240, 240)
        end
        dxDrawRectangle(0, sh * 0.38, sw, sh * 0.16, tocolor(0, 0, 0, 170))
        dxDrawText(
            overlayState.label,
            0,
            sh * 0.38,
            sw,
            sh * 0.54,
            color,
            3.0,
            "pricedown",
            "center",
            "center"
        )
    end

    -- Robbery status bar
    if robberyHudState.state and now <= robberyHudState.untilTick then
        local msg = nil
        if robberyHudState.state == "in_progress" then
            msg = "ASSALTO EM ANDAMENTO - FIQUE NA LOJA!"
        elseif robberyHudState.state == "register_open" then
            msg = "CAIXA ABERTO - PRESSIONE [E] NO BALCAO!"
        end
        if msg then
            dxDrawRectangle(sw * 0.30, sh * 0.10, sw * 0.40, 34, tocolor(0, 0, 0, 180))
            dxDrawText(
                msg,
                sw * 0.30,
                sh * 0.10,
                sw * 0.70,
                sh * 0.10 + 34,
                tocolor(250, 210, 60, 255),
                1.1,
                "default-bold",
                "center",
                "center"
            )
        end
    end

    -- Brief toast notification
    if toastState.text and toastState.text ~= "" and now <= toastState.untilTick then
        dxDrawRectangle(sw * 0.25, sh * 0.86, sw * 0.50, 30, tocolor(0, 0, 0, 165))
        dxDrawText(
            toastState.text,
            sw * 0.25,
            sh * 0.86,
            sw * 0.75,
            sh * 0.86 + 30,
            tocolor(toastState.r, toastState.g, toastState.b, 255),
            1.0,
            "default-bold",
            "center",
            "center"
        )
    end

    -- 3D clerk scream speech bubbles
    if type(getScreenFromWorldPosition) == "function" and isElement(localPlayer) then
        local localInt = type(getElementInterior) == "function" and getElementInterior(localPlayer) or 0
        local localDim = type(getElementDimension) == "function" and getElementDimension(localPlayer) or 0
        local lx, ly, lz = getElementPosition(localPlayer)
        for ped, scream in pairs(clerkScreams) do
            if not isElement(ped) or now > scream.untilTick then
                clerkScreams[ped] = nil
            elseif scream.interior == localInt and scream.dimension == localDim then
                local px, py, pz = getElementPosition(ped)
                local dx, dy, dz = px - lx, py - ly, pz - lz
                if (dx * dx + dy * dy + dz * dz) <= 400.0 then
                    local sx, sy = getScreenFromWorldPosition(px, py, pz + 1.05)
                    if sx and sy then
                        dxDrawText(
                            scream.text,
                            sx - 140,
                            sy - 20,
                            sx + 140,
                            sy + 10,
                            tocolor(255, 225, 80, 255),
                            1.15,
                            "default-bold",
                            "center",
                            "center"
                        )
                    end
                end
            end
        end
    end

    -- Shop / Safehouse Menu (supports scrolling when > 12 items)
    if menuState.open and checkMenuStillValid() and #menuState.items > 0 then
        local maxVisible = 12
        local totalItems = #menuState.items
        local visibleCount = math.min(totalItems, maxVisible)
        local startIdx = 1
        if totalItems > maxVisible then
            local centered = menuState.selected - math.floor(maxVisible / 2)
            startIdx = math.max(1, math.min(totalItems - maxVisible + 1, centered))
        end
        local endIdx = math.min(totalItems, startIdx + maxVisible - 1)

        local boxW = 360
        local rowH = 26
        local headerH = 38
        local footerH = 26
        local boxH = headerH + (visibleCount * rowH) + footerH
        local bx = 36
        local by = math.floor((sh - boxH) * 0.5)

        dxDrawRectangle(bx, by, boxW, boxH, tocolor(15, 15, 20, 220))
        dxDrawRectangle(bx, by, boxW, headerH, tocolor(35, 35, 45, 240))

        local title = "MENU"
        if menuState.category == "ammu_nation" then
            title = "AMMU-NATION"
        elseif menuState.category == "restaurant" then
            title = "FAST-FOOD"
        elseif menuState.category == "safehouse" then
            title = "SAFEHOUSE - SKINS"
        elseif menuState.category == "clothes" then
            title = string.format("LOJA DE ROUPAS CJ (%d/%d)", menuState.selected, totalItems)
        end
        dxDrawText(
            title,
            bx + 12,
            by,
            bx + boxW,
            by + headerH,
            tocolor(255, 215, 70, 255),
            1.15,
            "default-bold",
            "left",
            "center"
        )

        local row = 0
        for i = startIdx, endIdx do
            local ry = by + headerH + (row * rowH)
            row = row + 1
            local isSel = (i == menuState.selected)
            if isSel then
                dxDrawRectangle(bx + 4, ry, boxW - 8, rowH - 2, tocolor(220, 180, 40, 185))
            end
            dxDrawText(
                menuState.items[i].label,
                bx + 14,
                ry,
                bx + boxW - 10,
                ry + rowH,
                isSel and tocolor(15, 15, 15, 255) or tocolor(235, 235, 235, 240),
                1.0,
                "default-bold",
                "left",
                "center"
            )
        end

        dxDrawText(
            "[Setas] Navegar  [Enter] Confirmar  [Backspace] Fechar",
            bx + 10,
            by + boxH - footerH,
            bx + boxW - 10,
            by + boxH,
            tocolor(180, 180, 180, 220),
            0.9,
            "default",
            "center",
            "center"
        )
    end
end

addEventHandler("onClientRender", root, renderWorldHud)
