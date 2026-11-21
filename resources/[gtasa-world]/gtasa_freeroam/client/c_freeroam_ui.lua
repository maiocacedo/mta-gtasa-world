-- luacheck: globals root resourceRoot localPlayer source GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals isElement getElementsByType getElementPosition setElementPosition getElementData getPlayerName
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat processLineOfSight
-- luacheck: globals addEvent addEventHandler triggerServerEvent cancelEvent bindKey addCommandHandler
-- luacheck: globals showCursor guiSetInputMode guiGetScreenSize guiCreateWindow guiWindowSetSizable
-- luacheck: globals guiSetVisible guiGetVisible guiCreateTabPanel guiCreateTab guiCreateEdit guiGetText guiSetText
-- luacheck: globals guiCreateGridList guiGridListAddColumn guiGridListClear guiGridListAddRow guiGridListSetItemText
-- luacheck: globals guiGridListSetItemData guiGridListGetSelectedItem guiGridListGetItemData guiGridListGetItemText
-- luacheck: globals guiCreateButton guiCreateLabel guiCreateCheckBox guiCheckBoxSetSelected guiCheckBoxGetSelected
-- luacheck: globals guiCreateComboBox guiComboBoxAddItem guiComboBoxSetSelected guiComboBoxGetSelected
-- luacheck: globals guiComboBoxGetItemText guiSetFont destroyElement
-- luacheck: globals dxDrawRectangle dxDrawText tocolor
-- luacheck: globals toggleControl setPlayerHudComponentVisible setTimer killTimer isTimer
-- luacheck: globals getTickCount getKeyState getAnalogControlState

GtasaFreeroamClient = GtasaFreeroamClient or {}
GtasaFreeroamClient.worldGravity = (GtasaFreeroamData and GtasaFreeroamData.DEFAULT_GRAVITY) or 0.008
GtasaFreeroamClient.lbComboUsed = false

addEvent("gtasa:fr:statusData", true)
addEvent("gtasa:fr:notify", true)
addEvent("gtasa:fr:syncGravity", true)
addEvent("gtasa:fr:awaitGround", true)

local mainWin = nil
local uiRefs = {}
local lastStatus = {}
local awaitGroundTimer = nil

-- Ref-counted control lock manager: controlLocks[ctrl][owner] = true
local controlLocks = {}

function GtasaFreeroamClient.lockControl(owner, ctrl, locked)
    if type(owner) ~= "string" or type(ctrl) ~= "string" then
        return
    end
    local owners = controlLocks[ctrl]
    if locked then
        if not owners then
            owners = {}
            controlLocks[ctrl] = owners
        end
        owners[owner] = true
        if type(toggleControl) == "function" then
            toggleControl(ctrl, false)
        end
    else
        if owners then
            owners[owner] = nil
            if next(owners) == nil then
                controlLocks[ctrl] = nil
            end
        end
        if not controlLocks[ctrl] and type(toggleControl) == "function" then
            toggleControl(ctrl, true)
        end
    end
end

function GtasaFreeroamClient.clearAllControlLocks()
    for ctrl, _ in pairs(controlLocks) do
        if type(toggleControl) == "function" then
            toggleControl(ctrl, true)
        end
    end
    controlLocks = {}
end

-- Camera arbiter with strict priority: map > superman > driveby > aim > firstperson
local CAMERA_PRIORITY = { "map", "superman", "driveby", "aim", "firstperson" }
local activeCameraOwners = {}

function GtasaFreeroamClient.getCameraOwner()
    for i = 1, #CAMERA_PRIORITY do
        local name = CAMERA_PRIORITY[i]
        if activeCameraOwners[name] then
            return name
        end
    end
    return nil
end

function GtasaFreeroamClient.setCameraOwner(owner, active)
    if type(owner) ~= "string" then
        return GtasaFreeroamClient.getCameraOwner()
    end
    if active then
        activeCameraOwners[owner] = true
    else
        activeCameraOwners[owner] = nil
    end
    return GtasaFreeroamClient.getCameraOwner()
end

-- Controller / Gamepad Trainer state (LB+RB or F2)
local padMenuOpen = false
local padTabIdx = 1
local padSelIdx = 1
local padItems = {}
local padLastStickMoveMs = 0
local padLastComboMs = 0

local PAD_TAB_NAMES = {
    "Veiculos",
    "Jogador & CJ",
    "Teleporte",
    "Mundo & Policia",
    "Caos / Extras",
}

local PAD_LOCKED_CONTROLS = {
    "fire",
    "aim_weapon",
    "jump",
    "sprint",
    "enter_exit",
    "crouch",
    "vehicle_fire",
    "handbrake",
}

function GtasaFreeroamClient.isMenuOpen()
    return mainWin ~= nil and isElement(mainWin) and guiGetVisible(mainWin) == true
end

function GtasaFreeroamClient.isPadMenuOpen()
    return padMenuOpen == true
end

if type(GtasaFreeroamClient.isMapOpen) ~= "function" then
    function GtasaFreeroamClient.isMapOpen()
        return false
    end
end

function GtasaFreeroamClient.isAnyOverlayOpen()
    return GtasaFreeroamClient.isMenuOpen()
        or GtasaFreeroamClient.isPadMenuOpen()
        or GtasaFreeroamClient.isMapOpen()
end

local function updateCursorState()
    if GtasaFreeroamClient.isMenuOpen() then
        showCursor(true, true)
    elseif GtasaFreeroamClient.isMapOpen() then
        showCursor(true, false)
    else
        showCursor(false, false)
    end
end

GtasaFreeroamClient.updateCursorState = updateCursorState

local function refreshVehicleGrid()
    local grid = uiRefs.vehGrid
    if not isElement(grid) then
        return
    end
    guiGridListClear(grid)
    local catIdx = guiComboBoxGetSelected(uiRefs.vehCat)
    local selectedCat = (catIdx and catIdx >= 0) and guiComboBoxGetItemText(uiRefs.vehCat, catIdx) or "Todos"
    local query = string.lower(guiGetText(uiRefs.vehSearch) or "")

    for i = 1, #GtasaFreeroamData.VEHICLES do
        local v = GtasaFreeroamData.VEHICLES[i]
        local catOk = (selectedCat == "Todos" or selectedCat == "" or v.cat == selectedCat)
        local matchOk = (query == "" or string.find(string.lower(v.name), query, 1, true)
            or string.find(tostring(v.id), query, 1, true))
        if catOk and matchOk then
            local row = guiGridListAddRow(grid)
            guiGridListSetItemText(grid, row, 1, tostring(v.id), false, true)
            guiGridListSetItemText(grid, row, 2, v.name, false, false)
            guiGridListSetItemText(grid, row, 3, v.cat, false, false)
            guiGridListSetItemData(grid, row, 1, v.id)
        end
    end
end

local function refreshSkinGrid()
    local grid = uiRefs.skinGrid
    if not isElement(grid) then
        return
    end
    guiGridListClear(grid)
    local query = string.lower(guiGetText(uiRefs.skinSearch) or "")
    for i = 1, #GtasaFreeroamData.SKINS do
        local s = GtasaFreeroamData.SKINS[i]
        if query == "" or string.find(string.lower(s.name), query, 1, true)
            or string.find(tostring(s.id), query, 1, true) then
            local row = guiGridListAddRow(grid)
            guiGridListSetItemText(grid, row, 1, tostring(s.id), false, true)
            guiGridListSetItemText(grid, row, 2, s.name, false, false)
            guiGridListSetItemData(grid, row, 1, s.id)
        end
    end
end

local function refreshOnlinePlayersGrid(playersData)
    local grid = uiRefs.playersGrid
    if not isElement(grid) then
        return
    end
    guiGridListClear(grid)
    local list = playersData
    if type(list) ~= "table" then
        list = {}
        local elems = getElementsByType("player")
        for i = 1, #elems do
            local p = elems[i]
            table.insert(list, { name = getPlayerName(p) or "Player", isSelf = (p == localPlayer) })
        end
    end
    for i = 1, #list do
        local p = list[i]
        if not p.isSelf then
            local row = guiGridListAddRow(grid)
            guiGridListSetItemText(grid, row, 1, p.name, false, false)
            guiGridListSetItemData(grid, row, 1, p.name)
        end
    end
end

local function applyStatusToUI(data)
    if type(data) ~= "table" then
        return
    end
    lastStatus = data
    if tonumber(data.gravity) then
        GtasaFreeroamClient.worldGravity = tonumber(data.gravity)
    end
    refreshOnlinePlayersGrid(data.players)

    if isElement(uiRefs.godCheck) then
        guiCheckBoxSetSelected(uiRefs.godCheck, data.godmode == true)
    end
    if isElement(uiRefs.vehProofCheck) then
        guiCheckBoxSetSelected(uiRefs.vehProofCheck, data.vehProof == true)
    end

    local cfg = type(data.config) == "table" and data.config or {}
    if isElement(uiRefs.ffCheck) and cfg.friendly_fire ~= nil then
        guiCheckBoxSetSelected(uiRefs.ffCheck, cfg.friendly_fire == true)
    end
    if isElement(uiRefs.keepWeapCheck) and cfg.keep_weapons_on_wasted ~= nil then
        guiCheckBoxSetSelected(uiRefs.keepWeapCheck, cfg.keep_weapons_on_wasted == true)
    end
    if isElement(uiRefs.rhinoCheck) and cfg.enable_army_rhino ~= nil then
        guiCheckBoxSetSelected(uiRefs.rhinoCheck, cfg.enable_army_rhino == true)
    end

    if isElement(uiRefs.statusLabel) then
        local pool = type(data.pool) == "table" and data.pool or {}
        local nav = type(data.nav) == "table" and data.nav or {}
        local txt = string.format(
            "Clusters: %d | Pool Total: %d/%d (Trafego: %d, Peds: %d, Policia: %d)\n"
                .. "NavGraph: %s (%d veh / %d ped nos) | Trafego=%.1f | Peds=%.1f | Grav=%.3f | Vel=%.1fx",
            tonumber(data.clusters) or 0,
            tonumber(pool.total) or 0,
            tonumber(pool.maxTotal) or 96,
            tonumber(pool.traffic_veh) or 0,
            tonumber(pool.ped) or 0,
            tonumber(pool.police_veh) or 0,
            tostring(nav.source or "fallback"),
            tonumber(nav.vehicleNodes) or 0,
            tonumber(nav.pedNodes) or 0,
            tonumber(cfg.traffic_density) or 1.0,
            tonumber(cfg.ped_density) or 1.0,
            tonumber(data.gravity) or 0.008,
            tonumber(data.gameSpeed) or 1.0
        )
        guiSetText(uiRefs.statusLabel, txt)
    end
end

local function setPadControlsLocked(locked)
    for i = 1, #PAD_LOCKED_CONTROLS do
        GtasaFreeroamClient.lockControl("pad_menu", PAD_LOCKED_CONTROLS[i], locked)
    end
end

function GtasaFreeroamClient.closeMenusForMap()
    if mainWin and isElement(mainWin) then
        guiSetVisible(mainWin, false)
    end
    if padMenuOpen then
        padMenuOpen = false
        setPadControlsLocked(false)
    end
end

local function toggleInteractiveMap(forceState)
    if type(GtasaFreeroamClient.toggleMap) == "function" then
        GtasaFreeroamClient.toggleMap(forceState)
    end
end

local function rebuildPadTabItems()
    local items = {}
    if padTabIdx == 1 then
        table.insert(items, { label = "[ACAO] Reparar Veiculo", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "repair")
        end })
        table.insert(items, { label = "[ACAO] Desvirar Veiculo", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "flip")
        end })
        table.insert(items, { label = "[ACAO] Pintar Cor Aleatoria", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_random")
        end })
        table.insert(items, { label = "[ACAO] Instalar Nitro 10x", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "nitro")
        end })
        table.insert(items, { label = "[ACAO] Nitro + Hidraulica + Rodas", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "upgrades")
        end })
        table.insert(items, { label = "[ACAO] Alternar Carro Indestrutivel", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
        end })
        table.insert(items, { label = "[ACAO] Limpar Meus Carros Spawnados", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "destroy_mine")
        end })
        for i = 1, #GtasaFreeroamData.VEHICLES do
            local v = GtasaFreeroamData.VEHICLES[i]
            table.insert(items, {
                label = string.format("Spawnar: %s (%d)", v.name, v.id),
                run = function()
                    triggerServerEvent("gtasa:fr:spawnVehicle", resourceRoot, v.id)
                end,
            })
        end
    elseif padTabIdx == 2 then
        table.insert(items, { label = "[ACAO] Vida e Colete 100%", run = function()
            triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "heal")
        end })
        table.insert(items, { label = "[ACAO] Jetpack (Ligar / Desligar)", run = function()
            triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "jetpack")
        end })
        table.insert(items, { label = "[ACAO] Pacote Completo de Armas", run = function()
            triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "weapon_pack")
        end })
        table.insert(items, { label = "[ACAO] Remover Todas as Armas", run = function()
            triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "clear_weapons")
        end })
        table.insert(items, { label = "[ACAO] Dinheiro +$100.000", run = function()
            triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "give_money", 100000)
        end })
        table.insert(items, { label = "[ACAO] Salvar Perfil Agora", run = function()
            triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "save_profile")
        end })
        table.insert(items, { label = "[SKIN] Trocar para CJ (ID 0 - Roupas)", run = function()
            triggerServerEvent("gtasa:fr:setSkin", resourceRoot, 0)
        end })
        for i = 1, #GtasaFreeroamData.CJ_CLOTHES_ITEMS do
            local c = GtasaFreeroamData.CJ_CLOTHES_ITEMS[i]
            table.insert(items, {
                label = "[ROUPA CJ] " .. c.name,
                run = function()
                    triggerServerEvent("gtasa:fr:cjClothes", resourceRoot, c.id)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.SKINS do
            local s = GtasaFreeroamData.SKINS[i]
            table.insert(items, {
                label = string.format("[SKIN #%d] %s", s.id, s.name),
                run = function()
                    triggerServerEvent("gtasa:fr:setSkin", resourceRoot, s.id)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.WEAPONS do
            local w = GtasaFreeroamData.WEAPONS[i]
            table.insert(items, {
                label = "[ARMA] " .. w.name,
                run = function()
                    triggerServerEvent("gtasa:fr:giveWeapon", resourceRoot, w.id)
                end,
            })
        end
    elseif padTabIdx == 3 then
        table.insert(items, { label = "[MAPA] Abrir Mapa Interativo (Analogico + A)", run = function()
            toggleInteractiveMap(true)
        end })
        local elems = getElementsByType("player")
        for i = 1, #elems do
            local p = elems[i]
            if isElement(p) and p ~= localPlayer then
                local pName = getPlayerName(p) or "Player"
                table.insert(items, {
                    label = "[AMIGO] Ir ate " .. pName,
                    run = function()
                        triggerServerEvent("gtasa:fr:teleportPlayer", resourceRoot, pName)
                    end,
                })
            end
        end
        for i = 1, #GtasaFreeroamData.TELEPORTS do
            local loc = GtasaFreeroamData.TELEPORTS[i]
            table.insert(items, {
                label = "[LOCAL] " .. loc.name,
                run = function()
                    triggerServerEvent("gtasa:fr:teleportPreset", resourceRoot, loc.id)
                end,
            })
        end
    elseif padTabIdx == 4 then
        for stars = 0, 6 do
            local sVal = stars
            table.insert(items, {
                label = (sVal == 0) and "[POLICIA] Limpar Procurado (0 Estrelas)"
                    or string.format("[POLICIA] Definir %d Estrela(s)", sVal),
                run = function()
                    triggerServerEvent("gtasa:fr:setWanted", resourceRoot, sVal)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.TIME_PRESETS do
            local tp = GtasaFreeroamData.TIME_PRESETS[i]
            table.insert(items, {
                label = "[HORA] " .. tp.label,
                run = function()
                    triggerServerEvent("gtasa:fr:setTime", resourceRoot, tp.hour, tp.minute)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.WEATHER_PRESETS do
            local wp = GtasaFreeroamData.WEATHER_PRESETS[i]
            table.insert(items, {
                label = "[CLIMA] " .. wp.name,
                run = function()
                    triggerServerEvent("gtasa:fr:setWeather", resourceRoot, wp.id)
                end,
            })
        end
        local cfgActions = {
            { lbl = "[MUNDO] Trafego OFF (0%)", key = "traffic_density", val = 0.0 },
            { lbl = "[MUNDO] Trafego Normal (100%)", key = "traffic_density", val = 1.0 },
            { lbl = "[MUNDO] Pedestres OFF (0%)", key = "ped_density", val = 0.0 },
            { lbl = "[MUNDO] Pedestres Normal (100%)", key = "ped_density", val = 1.0 },
            { lbl = "[MUNDO] Pedestres Armados OFF (0%)", key = "armed_ped_chance", val = 0.0 },
            { lbl = "[MUNDO] Pedestres Armados Padrao (12%)", key = "armed_ped_chance", val = 0.12 },
            { lbl = "[MUNDO] Pedestres Armados Caos (35%)", key = "armed_ped_chance", val = 0.35 },
            { lbl = "[MUNDO] Fogo Amigo ON", key = "friendly_fire", val = true },
            { lbl = "[MUNDO] Fogo Amigo OFF", key = "friendly_fire", val = false },
            { lbl = "[MUNDO] Manter Armas ao Morrer ON", key = "keep_weapons_on_wasted", val = true },
            { lbl = "[MUNDO] Manter Armas ao Morrer OFF", key = "keep_weapons_on_wasted", val = false },
        }
        for i = 1, #cfgActions do
            local ca = cfgActions[i]
            table.insert(items, {
                label = ca.lbl,
                run = function()
                    triggerServerEvent("gtasa:fr:setConfig", resourceRoot, ca.key, ca.val)
                end,
            })
        end
    elseif padTabIdx == 5 then
        table.insert(items, { label = "[CAOS] Modo Imortal (Godmode) ON", run = function()
            triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "godmode", true)
        end })
        table.insert(items, { label = "[CAOS] Modo Imortal (Godmode) OFF", run = function()
            triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "godmode", false)
        end })
        table.insert(items, { label = "[CAOS] Alternar Carro Indestrutivel", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
        end })
        for i = 1, #GtasaFreeroamData.GRAVITY_PRESETS do
            local gp = GtasaFreeroamData.GRAVITY_PRESETS[i]
            table.insert(items, {
                label = "[GRAVIDADE] " .. gp.label,
                run = function()
                    triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "gravity", gp.value)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.SPEED_PRESETS do
            local sp = GtasaFreeroamData.SPEED_PRESETS[i]
            table.insert(items, {
                label = "[VELOCIDADE] " .. sp.label,
                run = function()
                    triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "game_speed", sp.value)
                end,
            })
        end
    end
    padItems = items
    if padSelIdx < 1 or padSelIdx > #padItems then
        padSelIdx = 1
    end
end

local function togglePadMenu(forceState)
    local nextOpen = (forceState ~= nil) and (forceState == true) or (not padMenuOpen)
    padMenuOpen = nextOpen
    if padMenuOpen then
        if mainWin and isElement(mainWin) then
            guiSetVisible(mainWin, false)
        end
        if GtasaFreeroamClient.isMapOpen() then
            toggleInteractiveMap(false)
        end
        rebuildPadTabItems()
        triggerServerEvent("gtasa:fr:requestStatus", resourceRoot)
        setPadControlsLocked(true)
    else
        setPadControlsLocked(false)
    end
    updateCursorState()
end

local function movePadSelection(delta)
    if not padMenuOpen or #padItems == 0 then
        return
    end
    local idx = padSelIdx + delta
    if idx < 1 then
        idx = #padItems
    elseif idx > #padItems then
        idx = 1
    end
    padSelIdx = idx
end

local function switchPadTab(delta)
    if not padMenuOpen then
        return
    end
    local nextTab = padTabIdx + delta
    if nextTab < 1 then
        nextTab = #PAD_TAB_NAMES
    elseif nextTab > #PAD_TAB_NAMES then
        nextTab = 1
    end
    padTabIdx = nextTab
    padSelIdx = 1
    rebuildPadTabItems()
end

local function confirmPadSelection()
    if not padMenuOpen or #padItems == 0 then
        return
    end
    local item = padItems[padSelIdx]
    if item and type(item.run) == "function" then
        item.run()
    end
end

local function buildVehicleTab(tab)
    guiCreateLabel(12, 10, 80, 20, "Categoria:", false, tab)
    uiRefs.vehCat = guiCreateComboBox(82, 8, 175, 220, "Todos", false, tab)
    for i = 1, #GtasaFreeroamData.VEHICLE_CATEGORIES do
        guiComboBoxAddItem(uiRefs.vehCat, GtasaFreeroamData.VEHICLE_CATEGORIES[i])
    end
    guiComboBoxSetSelected(uiRefs.vehCat, 0)

    guiCreateLabel(270, 10, 55, 20, "Buscar:", false, tab)
    uiRefs.vehSearch = guiCreateEdit(322, 8, 170, 24, "", false, tab)

    uiRefs.vehGrid = guiCreateGridList(12, 40, 480, 315, false, tab)
    guiGridListAddColumn(uiRefs.vehGrid, "ID", 0.14)
    guiGridListAddColumn(uiRefs.vehGrid, "Veiculo", 0.48)
    guiGridListAddColumn(uiRefs.vehGrid, "Categoria", 0.34)
    refreshVehicleGrid()

    local bx = 504
    local bw = 152
    local btnSpawn = guiCreateButton(bx, 40, bw, 32, "Spawnar Veiculo", false, tab)
    local btnRepair = guiCreateButton(bx, 82, bw, 30, "Reparar Carro", false, tab)
    local btnFlip = guiCreateButton(bx, 118, bw, 30, "Desvirar Carro", false, tab)
    local btnPaint = guiCreateButton(bx, 154, bw, 30, "Pintar Aleatorio", false, tab)
    local btnNitro = guiCreateButton(bx, 190, bw, 30, "Nitro 10x", false, tab)
    local btnUpgrades = guiCreateButton(bx, 226, bw, 30, "Nitro + Hidraulica", false, tab)
    local btnProof = guiCreateButton(bx, 262, bw, 30, "Carro Indestrutivel", false, tab)
    local btnClear = guiCreateButton(bx, 318, bw, 32, "Limpar Meus Carros", false, tab)

    local function spawnSelected()
        local row = guiGridListGetSelectedItem(uiRefs.vehGrid)
        if row and row >= 0 then
            local modelId = guiGridListGetItemData(uiRefs.vehGrid, row, 1)
            if modelId then
                triggerServerEvent("gtasa:fr:spawnVehicle", resourceRoot, modelId)
            end
        end
    end

    addEventHandler("onClientGUIComboBoxAccepted", uiRefs.vehCat, refreshVehicleGrid, false)
    addEventHandler("onClientGUIChanged", uiRefs.vehSearch, refreshVehicleGrid, false)
    addEventHandler("onClientGUIDoubleClick", uiRefs.vehGrid, spawnSelected, false)
    addEventHandler("onClientGUIClick", btnSpawn, spawnSelected, false)
    addEventHandler("onClientGUIClick", btnRepair, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "repair")
    end, false)
    addEventHandler("onClientGUIClick", btnFlip, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "flip")
    end, false)
    addEventHandler("onClientGUIClick", btnPaint, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_random")
    end, false)
    addEventHandler("onClientGUIClick", btnNitro, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "nitro")
    end, false)
    addEventHandler("onClientGUIClick", btnUpgrades, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "upgrades")
    end, false)
    addEventHandler("onClientGUIClick", btnProof, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
    end, false)
    addEventHandler("onClientGUIClick", btnClear, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "destroy_mine")
    end, false)
end

local function buildPlayerTab(tab)
    -- Left column: Skins
    guiCreateLabel(12, 8, 120, 18, "Skins (busca/ID):", false, tab)
    uiRefs.skinSearch = guiCreateEdit(12, 26, 130, 22, "", false, tab)
    local btnCj = guiCreateButton(148, 26, 74, 22, "CJ (ID 0)", false, tab)

    uiRefs.skinGrid = guiCreateGridList(12, 54, 210, 240, false, tab)
    guiGridListAddColumn(uiRefs.skinGrid, "ID", 0.24)
    guiGridListAddColumn(uiRefs.skinGrid, "Skin", 0.72)
    refreshSkinGrid()

    local skinIdEdit = guiCreateEdit(12, 300, 90, 24, "0", false, tab)
    local btnSkinId = guiCreateButton(108, 300, 114, 24, "Aplicar ID", false, tab)

    -- Middle column: CJ Clothes
    guiCreateLabel(234, 8, 210, 18, "Roupas do CJ (so skin 0):", false, tab)
    local clothesGrid = guiCreateGridList(234, 28, 210, 266, false, tab)
    guiGridListAddColumn(clothesGrid, "Item de Roupa (CJ)", 0.92)
    for i = 1, #GtasaFreeroamData.CJ_CLOTHES_ITEMS do
        local c = GtasaFreeroamData.CJ_CLOTHES_ITEMS[i]
        local row = guiGridListAddRow(clothesGrid)
        guiGridListSetItemText(clothesGrid, row, 1, c.name, false, false)
        guiGridListSetItemData(clothesGrid, row, 1, c.id)
    end
    local btnEquipClothes = guiCreateButton(234, 300, 115, 24, "Equipar Peca", false, tab)
    local btnClearClothes = guiCreateButton(354, 300, 90, 24, "Limpar CJ", false, tab)

    -- Right column: Weapons & Quick Player Actions
    guiCreateLabel(456, 8, 200, 18, "Armas:", false, tab)
    local weapGrid = guiCreateGridList(456, 28, 200, 165, false, tab)
    guiGridListAddColumn(weapGrid, "Arma", 0.90)
    for i = 1, #GtasaFreeroamData.WEAPONS do
        local w = GtasaFreeroamData.WEAPONS[i]
        local row = guiGridListAddRow(weapGrid)
        guiGridListSetItemText(weapGrid, row, 1, w.name, false, false)
        guiGridListSetItemData(weapGrid, row, 1, w.id)
    end

    local btnGiveWeap = guiCreateButton(456, 198, 96, 24, "Pegar Arma", false, tab)
    local btnWeapPack = guiCreateButton(556, 198, 100, 24, "Pacote Full", false, tab)
    local btnHeal = guiCreateButton(456, 228, 96, 26, "Vida/Colete", false, tab)
    local btnJetpack = guiCreateButton(556, 228, 100, 26, "Jetpack", false, tab)
    local btnMoney10k = guiCreateButton(456, 260, 96, 26, "+$10.000", false, tab)
    local btnMoney100k = guiCreateButton(556, 260, 100, 26, "+$100.000", false, tab)
    local btnClearWeap = guiCreateButton(456, 292, 96, 26, "Tirar Armas", false, tab)
    local btnSave = guiCreateButton(556, 292, 100, 26, "Salvar Perfil", false, tab)

    local function applySelectedSkin()
        local row = guiGridListGetSelectedItem(uiRefs.skinGrid)
        if row and row >= 0 then
            local sid = guiGridListGetItemData(uiRefs.skinGrid, row, 1)
            if sid ~= nil then
                triggerServerEvent("gtasa:fr:setSkin", resourceRoot, sid)
            end
        end
    end

    local function applySelectedClothes()
        local row = guiGridListGetSelectedItem(clothesGrid)
        if row and row >= 0 then
            local cid = guiGridListGetItemData(clothesGrid, row, 1)
            if cid then
                triggerServerEvent("gtasa:fr:cjClothes", resourceRoot, cid)
            end
        end
    end

    local function giveSelectedWeapon()
        local row = guiGridListGetSelectedItem(weapGrid)
        if row and row >= 0 then
            local wid = guiGridListGetItemData(weapGrid, row, 1)
            if wid then
                triggerServerEvent("gtasa:fr:giveWeapon", resourceRoot, wid)
            end
        end
    end

    addEventHandler("onClientGUIChanged", uiRefs.skinSearch, refreshSkinGrid, false)
    addEventHandler("onClientGUIDoubleClick", uiRefs.skinGrid, applySelectedSkin, false)
    addEventHandler("onClientGUIClick", btnCj, function()
        triggerServerEvent("gtasa:fr:setSkin", resourceRoot, 0)
    end, false)
    addEventHandler("onClientGUIClick", btnSkinId, function()
        local sid = tonumber(guiGetText(skinIdEdit))
        if sid ~= nil then
            triggerServerEvent("gtasa:fr:setSkin", resourceRoot, math.floor(sid))
        end
    end, false)
    addEventHandler("onClientGUIDoubleClick", clothesGrid, applySelectedClothes, false)
    addEventHandler("onClientGUIClick", btnEquipClothes, applySelectedClothes, false)
    addEventHandler("onClientGUIClick", btnClearClothes, function()
        triggerServerEvent("gtasa:fr:cjClothes", resourceRoot, "clear_all")
    end, false)
    addEventHandler("onClientGUIDoubleClick", weapGrid, giveSelectedWeapon, false)
    addEventHandler("onClientGUIClick", btnGiveWeap, giveSelectedWeapon, false)
    addEventHandler("onClientGUIClick", btnWeapPack, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "weapon_pack")
    end, false)
    addEventHandler("onClientGUIClick", btnClearWeap, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "clear_weapons")
    end, false)
    addEventHandler("onClientGUIClick", btnHeal, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "heal")
    end, false)
    addEventHandler("onClientGUIClick", btnJetpack, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "jetpack")
    end, false)
    addEventHandler("onClientGUIClick", btnMoney10k, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "give_money", 10000)
    end, false)
    addEventHandler("onClientGUIClick", btnMoney100k, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "give_money", 100000)
    end, false)
    addEventHandler("onClientGUIClick", btnSave, function()
        triggerServerEvent("gtasa:fr:playerAction", resourceRoot, "save_profile")
    end, false)
end

local function buildTeleportTab(tab)
    guiCreateLabel(12, 10, 260, 18, "Locais Classicos de San Andreas (duplo clique):", false, tab)
    local tpGrid = guiCreateGridList(12, 32, 370, 275, false, tab)
    guiGridListAddColumn(tpGrid, "Destino", 0.92)
    for i = 1, #GtasaFreeroamData.TELEPORTS do
        local loc = GtasaFreeroamData.TELEPORTS[i]
        local row = guiGridListAddRow(tpGrid)
        guiGridListSetItemText(tpGrid, row, 1, loc.name, false, false)
        guiGridListSetItemData(tpGrid, row, 1, loc.id)
    end
    local btnTp = guiCreateButton(12, 314, 180, 32, "Teleportar para Local", false, tab)
    local btnMap = guiCreateButton(202, 314, 180, 32, "Abrir Mapa Interativo [M]", false, tab)

    guiCreateLabel(396, 10, 260, 18, "Jogadores Online (Ir ate Amigo):", false, tab)
    uiRefs.playersGrid = guiCreateGridList(396, 32, 260, 275, false, tab)
    guiGridListAddColumn(uiRefs.playersGrid, "Jogador", 0.92)
    refreshOnlinePlayersGrid(nil)

    local btnTpPlayer = guiCreateButton(396, 314, 160, 32, "Ir ate Jogador", false, tab)
    local btnRefresh = guiCreateButton(562, 314, 94, 32, "Atualizar", false, tab)

    local function teleportSelectedPreset()
        local row = guiGridListGetSelectedItem(tpGrid)
        if row and row >= 0 then
            local locId = guiGridListGetItemData(tpGrid, row, 1)
            if locId then
                triggerServerEvent("gtasa:fr:teleportPreset", resourceRoot, locId)
            end
        end
    end

    local function teleportSelectedPlayer()
        local row = guiGridListGetSelectedItem(uiRefs.playersGrid)
        if row and row >= 0 then
            local pName = guiGridListGetItemData(uiRefs.playersGrid, row, 1)
            if pName then
                triggerServerEvent("gtasa:fr:teleportPlayer", resourceRoot, pName)
            end
        end
    end

    addEventHandler("onClientGUIDoubleClick", tpGrid, teleportSelectedPreset, false)
    addEventHandler("onClientGUIClick", btnTp, teleportSelectedPreset, false)
    addEventHandler("onClientGUIClick", btnMap, function()
        toggleInteractiveMap(true)
    end, false)
    addEventHandler("onClientGUIDoubleClick", uiRefs.playersGrid, teleportSelectedPlayer, false)
    addEventHandler("onClientGUIClick", btnTpPlayer, teleportSelectedPlayer, false)
    addEventHandler("onClientGUIClick", btnRefresh, function()
        triggerServerEvent("gtasa:fr:requestStatus", resourceRoot)
    end, false)
end

local function buildWorldTab(tab)
    guiCreateLabel(12, 10, 250, 18, "Estrelas de Procurado (Policia):", false, tab)
    for stars = 0, 6 do
        local bx = 12 + (stars * 90)
        local lbl = (stars == 0) and "Limpar (0)" or (tostring(stars) .. " Estrela(s)")
        local btn = guiCreateButton(bx, 32, 84, 28, lbl, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setWanted", resourceRoot, stars)
        end, false)
    end

    guiCreateLabel(12, 72, 220, 18, "Clima:", false, tab)
    local weatherCombo = guiCreateComboBox(12, 92, 240, 210, GtasaFreeroamData.WEATHER_PRESETS[1].name, false, tab)
    for i = 1, #GtasaFreeroamData.WEATHER_PRESETS do
        guiComboBoxAddItem(weatherCombo, GtasaFreeroamData.WEATHER_PRESETS[i].name)
    end
    guiComboBoxSetSelected(weatherCombo, 0)
    local btnWeather = guiCreateButton(260, 92, 90, 24, "Aplicar", false, tab)
    addEventHandler("onClientGUIClick", btnWeather, function()
        local idx = guiComboBoxGetSelected(weatherCombo)
        local preset = GtasaFreeroamData.WEATHER_PRESETS[(idx or 0) + 1]
        if preset then
            triggerServerEvent("gtasa:fr:setWeather", resourceRoot, preset.id)
        end
    end, false)

    guiCreateLabel(370, 72, 240, 18, "Horario Rapido:", false, tab)
    for i = 1, #GtasaFreeroamData.TIME_PRESETS do
        local tp = GtasaFreeroamData.TIME_PRESETS[i]
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local btn = guiCreateButton(370 + (col * 142), 92 + (row * 30), 136, 26, tp.label, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setTime", resourceRoot, tp.hour, tp.minute)
        end, false)
    end

    guiCreateLabel(12, 158, 340, 18, "Densidade de Trafego e Pedestres (ao vivo):", false, tab)
    local trafficBtns = {
        { lbl = "Trafego OFF (0%)", val = 0.0 },
        { lbl = "Trafego 25%", val = 0.25 },
        { lbl = "Trafego 50%", val = 0.5 },
        { lbl = "Trafego 100%", val = 1.0 },
    }
    for i = 1, #trafficBtns do
        local tb = trafficBtns[i]
        local btn = guiCreateButton(12 + ((i - 1) * 160), 180, 152, 26, tb.lbl, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "traffic_density", tb.val)
        end, false)
    end

    local pedBtns = {
        { lbl = "Pedestres OFF (0%)", val = 0.0 },
        { lbl = "Pedestres 25%", val = 0.25 },
        { lbl = "Pedestres 50%", val = 0.5 },
        { lbl = "Pedestres 100%", val = 1.0 },
    }
    for i = 1, #pedBtns do
        local pb = pedBtns[i]
        local btn = guiCreateButton(12 + ((i - 1) * 160), 210, 152, 24, pb.lbl, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "ped_density", pb.val)
        end, false)
    end

    local armedBtns = {
        { lbl = "Peds Armados: 0%", val = 0.0 },
        { lbl = "Peds Armados: 12%", val = 0.12 },
        { lbl = "Peds Armados: 35%", val = 0.35 },
    }
    for i = 1, #armedBtns do
        local ab = armedBtns[i]
        local btn = guiCreateButton(12 + ((i - 1) * 214), 238, 204, 24, ab.lbl, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "armed_ped_chance", ab.val)
        end, false)
    end

    uiRefs.ffCheck = guiCreateCheckBox(12, 268, 190, 22, "Fogo Amigo (Friendly Fire)", true, false, tab)
    uiRefs.keepWeapCheck = guiCreateCheckBox(215, 268, 210, 22, "Manter Armas ao Morrer", false, false, tab)
    uiRefs.rhinoCheck = guiCreateCheckBox(440, 268, 200, 22, "Exercito + Rhino (6*)", true, false, tab)

    addEventHandler("onClientGUIClick", uiRefs.ffCheck, function()
        triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "friendly_fire", guiCheckBoxGetSelected(uiRefs.ffCheck))
    end, false)
    addEventHandler("onClientGUIClick", uiRefs.keepWeapCheck, function()
        triggerServerEvent(
            "gtasa:fr:setConfig",
            resourceRoot,
            "keep_weapons_on_wasted",
            guiCheckBoxGetSelected(uiRefs.keepWeapCheck)
        )
    end, false)
    addEventHandler("onClientGUIClick", uiRefs.rhinoCheck, function()
        triggerServerEvent(
            "gtasa:fr:setConfig",
            resourceRoot,
            "enable_army_rhino",
            guiCheckBoxGetSelected(uiRefs.rhinoCheck)
        )
    end, false)

    uiRefs.statusLabel = guiCreateLabel(12, 294, 540, 56, "Carregando status do servidor...", false, tab)
    guiSetFont(uiRefs.statusLabel, "default-bold-small")
    local btnStatus = guiCreateButton(562, 304, 94, 34, "Atualizar", false, tab)
    addEventHandler("onClientGUIClick", btnStatus, function()
        triggerServerEvent("gtasa:fr:requestStatus", resourceRoot)
    end, false)
end

local function buildChaosTab(tab)
    guiCreateLabel(12, 14, 300, 20, "Gravidade do Mundo:", false, tab)
    for i = 1, #GtasaFreeroamData.GRAVITY_PRESETS do
        local gp = GtasaFreeroamData.GRAVITY_PRESETS[i]
        local btn = guiCreateButton(12 + ((i - 1) * 160), 40, 152, 32, gp.label, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "gravity", gp.value)
        end, false)
    end

    guiCreateLabel(12, 92, 300, 20, "Velocidade do Jogo:", false, tab)
    for i = 1, #GtasaFreeroamData.SPEED_PRESETS do
        local sp = GtasaFreeroamData.SPEED_PRESETS[i]
        local btn = guiCreateButton(12 + ((i - 1) * 160), 118, 152, 32, sp.label, false, tab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "game_speed", sp.value)
        end, false)
    end

    guiCreateLabel(12, 174, 300, 20, "Protecoes Pessoais:", false, tab)
    uiRefs.godCheck = guiCreateCheckBox(12, 202, 280, 26, "Modo Imortal (Godmode - sem dano)", false, false, tab)
    uiRefs.vehProofCheck = guiCreateCheckBox(
        12,
        236,
        320,
        26,
        "Carro Atual Indestrutivel (sem dano/explosao)",
        false,
        false,
        tab
    )

    addEventHandler("onClientGUIClick", uiRefs.godCheck, function()
        triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "godmode", guiCheckBoxGetSelected(uiRefs.godCheck))
    end, false)
    addEventHandler("onClientGUIClick", uiRefs.vehProofCheck, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
    end, false)

    guiCreateLabel(
        12,
        292,
        640,
        45,
        "Dica: Pressione [F1] para abrir/fechar este ModMenu, [M] para o Mapa de Localizacao + GPS Waypoint, "
            .. "ou [F11] para o radar nativo do MTA.",
        false,
        tab
    )
end

local function createMainWindow()
    if mainWin and isElement(mainWin) then
        return mainWin
    end
    local sw, sh = guiGetScreenSize()
    local w, h = 684, 430
    local x = math.floor((sw - w) * 0.5)
    local y = math.floor((sh - h) * 0.5)

    mainWin = guiCreateWindow(x, y, w, h, "GTA:SA Open World - ModMenu Sandbox [F1]", false)
    guiWindowSetSizable(mainWin, false)
    guiSetVisible(mainWin, false)

    local tabPanel = guiCreateTabPanel(8, 26, w - 16, h - 36, false, mainWin)
    local tabVeh = guiCreateTab("Veiculos", tabPanel)
    local tabPlayer = guiCreateTab("Jogador", tabPanel)
    local tabTp = guiCreateTab("Teleporte", tabPanel)
    local tabWorld = guiCreateTab("Mundo & Policia", tabPanel)
    local tabChaos = guiCreateTab("Caos / Extras", tabPanel)

    buildVehicleTab(tabVeh)
    buildPlayerTab(tabPlayer)
    buildTeleportTab(tabTp)
    buildWorldTab(tabWorld)
    buildChaosTab(tabChaos)

    return mainWin
end

local function toggleModMenu()
    local win = createMainWindow()
    local nextVis = not guiGetVisible(win)
    if nextVis then
        if GtasaFreeroamClient.isMapOpen() then
            toggleInteractiveMap(false)
        end
        triggerServerEvent("gtasa:fr:requestStatus", resourceRoot)
    end
    guiSetVisible(win, nextVis)
    updateCursorState()
end

local function readPadAxisXY()
    local ax, ay = 0, 0
    if type(getAnalogControlState) == "function" then
        local fwd = getAnalogControlState("forwards") or 0
        local back = getAnalogControlState("backwards") or 0
        local left = getAnalogControlState("left") or 0
        local right = getAnalogControlState("right") or 0
        ax = right - left
        ay = fwd - back
    end
    if type(getKeyState) == "function" then
        if getKeyState("pov_left") or getKeyState("arrow_l") then
            ax = -1
        elseif getKeyState("pov_right") or getKeyState("arrow_r") then
            ax = 1
        end
        if getKeyState("pov_up") or getKeyState("arrow_u") then
            ay = 1
        elseif getKeyState("pov_down") or getKeyState("arrow_d") then
            ay = -1
        end
    end
    return ax, ay
end

local function renderControllerTrainer(sw, sh)
    local now = getTickCount()
    local _, ay = readPadAxisXY()
    if math.abs(ay) > 0.55 and (now - padLastStickMoveMs) >= 165 then
        padLastStickMoveMs = now
        movePadSelection(ay > 0 and -1 or 1)
    end

    local total = #padItems
    local maxVisible = 14
    local visibleCount = math.min(total, maxVisible)
    local startIdx = 1
    if total > maxVisible then
        startIdx = math.max(1, math.min(total - maxVisible + 1, padSelIdx - math.floor(maxVisible / 2)))
    end
    local endIdx = math.min(total, startIdx + maxVisible - 1)

    local boxW = 410
    local rowH = 26
    local headerH = 54
    local footerH = 30
    local boxH = headerH + (math.max(1, visibleCount) * rowH) + footerH
    local bx = sw - boxW - 28
    local by = math.floor((sh - boxH) * 0.5)

    dxDrawRectangle(bx, by, boxW, boxH, tocolor(14, 16, 22, 225))
    dxDrawRectangle(bx, by, boxW, headerH, tocolor(32, 38, 52, 245))
    dxDrawText(
        "MODMENU SANDBOX (CONTROLE)",
        bx + 12,
        by + 4,
        bx + boxW - 12,
        by + 26,
        tocolor(255, 215, 70, 255),
        1.1,
        "default-bold",
        "left",
        "center"
    )
    dxDrawText(
        string.format("< LB | %s (%d/%d) | RB >", PAD_TAB_NAMES[padTabIdx] or "", padSelIdx, total),
        bx + 12,
        by + 28,
        bx + boxW - 12,
        by + headerH - 2,
        tocolor(160, 220, 255, 245),
        1.0,
        "default-bold",
        "center",
        "center"
    )

    local row = 0
    for i = startIdx, endIdx do
        local ry = by + headerH + (row * rowH)
        row = row + 1
        local isSel = (i == padSelIdx)
        if isSel then
            dxDrawRectangle(bx + 4, ry, boxW - 8, rowH - 2, tocolor(230, 185, 45, 210))
        end
        dxDrawText(
            padItems[i].label,
            bx + 14,
            ry,
            bx + boxW - 10,
            ry + rowH,
            isSel and tocolor(15, 15, 15, 255) or tocolor(235, 235, 235, 240),
            0.98,
            "default-bold",
            "left",
            "center"
        )
    end

    dxDrawText(
        "[D-Pad/Stick] Navegar  [LB/RB] Aba  [A] Confirmar  [B] Fechar",
        bx + 6,
        by + boxH - footerH,
        bx + boxW - 6,
        by + boxH,
        tocolor(185, 185, 185, 230),
        0.88,
        "default",
        "center",
        "center"
    )
end

local function renderFreeroamOverlays()
    local sw, sh = guiGetScreenSize()

    -- Subtle corner hotkey hint when menus/map are closed
    if not GtasaFreeroamClient.isAnyOverlayOpen() then
        dxDrawRectangle(10, sh - 28, 345, 20, tocolor(0, 0, 0, 135))
        dxDrawText(
            "[F1] ModMenu | [LB+RB / F2] Controle | [M / LB+Back] Mapa",
            14,
            sh - 28,
            352,
            sh - 8,
            tocolor(235, 235, 235, 215),
            0.88,
            "default-bold",
            "left",
            "center"
        )
    end

    if padMenuOpen then
        renderControllerTrainer(sw, sh)
    end
end

local function handlePadComboCheck()
    local now = getTickCount()
    if (now - padLastComboMs) < 350 then
        return false
    end
    if type(getKeyState) == "function" then
        if getKeyState("joy5") and getKeyState("joy6") then
            padLastComboMs = now
            GtasaFreeroamClient.lbComboUsed = true
            togglePadMenu()
            return true
        end
        if getKeyState("joy9") and getKeyState("joy10") then
            padLastComboMs = now
            togglePadMenu()
            return true
        end
        if getKeyState("joy5") and getKeyState("joy7") then
            padLastComboMs = now
            GtasaFreeroamClient.lbComboUsed = true
            toggleInteractiveMap()
            return true
        end
    end
    return false
end

local function stopAwaitGroundTimer()
    if awaitGroundTimer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(awaitGroundTimer) then
            killTimer(awaitGroundTimer)
        end
    end
    awaitGroundTimer = nil
end

local function handleAwaitGround(token, x, y, deckZ)
    stopAwaitGroundTimer()
    local tx = tonumber(x) or 0
    local ty = tonumber(y) or 0
    local targetDeckZ = tonumber(deckZ) or 0

    if type(setTimer) ~= "function" or type(processLineOfSight) ~= "function" then
        triggerServerEvent("gtasa:fr:groundReady", resourceRoot, token)
        return
    end

    local startTick = getTickCount()
    awaitGroundTimer = setTimer(function()
        local hit, _, _, hz = processLineOfSight(
            tx,
            ty,
            targetDeckZ + 3.0,
            tx,
            ty,
            targetDeckZ - 3.0,
            true,
            false,
            false,
            true
        )
        local elapsed = getTickCount() - startTick
        if (hit and type(hz) == "number" and math.abs(hz - targetDeckZ) <= 1.2) or elapsed >= 4000 then
            stopAwaitGroundTimer()
            triggerServerEvent("gtasa:fr:groundReady", resourceRoot, token)
        end
    end, 50, 80)
end

addEventHandler("gtasa:fr:statusData", resourceRoot, applyStatusToUI)
addEventHandler("gtasa:fr:syncGravity", resourceRoot, function(g)
    GtasaFreeroamClient.worldGravity = tonumber(g) or GtasaFreeroamData.DEFAULT_GRAVITY or 0.008
end)
addEventHandler("gtasa:fr:awaitGround", resourceRoot, handleAwaitGround)

addEventHandler("onClientPlayerDamage", localPlayer, function()
    if getElementData(localPlayer, "gtasa:godmode") == true then
        cancelEvent()
    end
end)

addEventHandler("onClientRender", root, renderFreeroamOverlays)

addEventHandler("onClientResourceStart", resourceRoot, function()
    if type(getElementData) == "function" then
        local syncedGravity = tonumber(getElementData(resourceRoot, "gtasa:gravity"))
        if type(syncedGravity) == "number" and syncedGravity == syncedGravity
            and syncedGravity ~= math.huge and syncedGravity ~= -math.huge and syncedGravity > 0 then
            GtasaFreeroamClient.worldGravity = syncedGravity
        end
    end
    if type(guiSetInputMode) == "function" then
        guiSetInputMode("no_binds_when_editing")
    end
    if type(toggleControl) == "function" then
        toggleControl("radar", true)
    end
    if type(setPlayerHudComponentVisible) == "function" then
        setPlayerHudComponentVisible("radar", true)
    end
    bindKey("F1", "down", toggleModMenu)
    bindKey("F2", "down", function()
        togglePadMenu()
    end)

    -- Gamepad / Controller bindings (LB+RB or L3+R3 = ModMenu, LB+Back = Map)
    bindKey("joy5", "down", function()
        GtasaFreeroamClient.lbComboUsed = false
        if not handlePadComboCheck() and padMenuOpen then
            switchPadTab(-1)
        end
    end)
    bindKey("joy6", "down", function()
        if not handlePadComboCheck() and padMenuOpen then
            switchPadTab(1)
        end
    end)
    bindKey("joy7", "down", handlePadComboCheck)
    bindKey("joy9", "down", handlePadComboCheck)
    bindKey("joy10", "down", handlePadComboCheck)

    bindKey("pov_up", "down", function()
        if padMenuOpen then
            movePadSelection(-1)
        end
    end)
    bindKey("pov_down", "down", function()
        if padMenuOpen then
            movePadSelection(1)
        end
    end)
    bindKey("arrow_u", "down", function()
        if padMenuOpen then
            movePadSelection(-1)
        end
    end)
    bindKey("arrow_d", "down", function()
        if padMenuOpen then
            movePadSelection(1)
        end
    end)
    bindKey("arrow_l", "down", function()
        if padMenuOpen then
            switchPadTab(-1)
        end
    end)
    bindKey("arrow_r", "down", function()
        if padMenuOpen then
            switchPadTab(1)
        end
    end)
    bindKey("joy1", "down", function()
        if padMenuOpen then
            confirmPadSelection()
        end
    end)
    bindKey("enter", "down", function()
        if padMenuOpen then
            confirmPadSelection()
        end
    end)
    bindKey("joy2", "down", function()
        if padMenuOpen then
            togglePadMenu(false)
        end
    end)
    bindKey("backspace", "down", function()
        if padMenuOpen then
            togglePadMenu(false)
        end
    end)

    addCommandHandler("menu", toggleModMenu)
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    stopAwaitGroundTimer()
    padMenuOpen = false
    GtasaFreeroamClient.clearAllControlLocks()
    if mainWin and isElement(mainWin) then
        destroyElement(mainWin)
        mainWin = nil
    end
    showCursor(false, false)
    local _ = lastStatus
end)
