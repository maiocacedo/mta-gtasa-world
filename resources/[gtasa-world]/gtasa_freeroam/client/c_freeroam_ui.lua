-- luacheck: globals root resourceRoot localPlayer source GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals isElement getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementData setElementData getPlayerName isPedInVehicle
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat processLineOfSight
-- luacheck: globals getVehicleCompatibleUpgrades getVehicleUpgradeSlotName getVehicleUpgrades getPedStat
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
GtasaFreeroamClient.lbDownTick = 0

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

local function isWorldEnterExitLocked()
    if not isElement(localPlayer) or type(getElementData) ~= "function" then
        return false
    end
    return getElementData(localPlayer, "gtasa:worldEnterExitLocked") == true
end

local function syncEnterExitLockData()
    if isElement(localPlayer) and type(setElementData) == "function" then
        setElementData(localPlayer, "gtasa:freeroamEnterExitLocked", controlLocks["enter_exit"] ~= nil, false)
    end
end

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
        if ctrl == "enter_exit" then
            syncEnterExitLockData()
        end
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
        if ctrl == "enter_exit" then
            syncEnterExitLockData()
        end
        if not controlLocks[ctrl] and type(toggleControl) == "function" then
            if ctrl ~= "enter_exit" or not isWorldEnterExitLocked() then
                toggleControl(ctrl, true)
            end
        end
    end
end

function GtasaFreeroamClient.clearAllControlLocks()
    local prev = controlLocks
    controlLocks = {}
    syncEnterExitLockData()
    for ctrl, _ in pairs(prev) do
        if type(toggleControl) == "function" then
            if ctrl ~= "enter_exit" or not isWorldEnterExitLocked() then
                toggleControl(ctrl, true)
            end
        end
    end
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
local padLastStickMoveMs = -1000
local padLastComboMs = -1000

local PAD_TAB_NAMES = {
    "Veiculos",
    "Oficina",
    "Jogador & CJ",
    "Stats",
    "Teleporte",
    "Mundo & Policia",
    "Caos / Extras",
}

function GtasaFreeroamClient.getPadTabNames()
    return PAD_TAB_NAMES
end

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

local PAD_FOOT_MOVEMENT_CONTROLS = {
    "forwards",
    "backwards",
    "left",
    "right",
}

local PAD_VEH_STEER_CONTROLS = {
    "vehicle_left",
    "vehicle_right",
    "steer_forward",
    "steer_back",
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

local lastOverlayOpenState = nil

local function syncOverlayElementData(forceVal)
    local nextVal
    if forceVal ~= nil then
        nextVal = (forceVal == true)
    else
        nextVal = GtasaFreeroamClient.isAnyOverlayOpen()
    end
    if nextVal == lastOverlayOpenState and forceVal == nil then
        return
    end
    lastOverlayOpenState = nextVal
    if isElement(localPlayer) and type(setElementData) == "function" then
        setElementData(localPlayer, "gtasa:uiOverlayOpen", nextVal, false)
    end
end

GtasaFreeroamClient.syncOverlayElementData = syncOverlayElementData

local function updateCursorState()
    if GtasaFreeroamClient.isMenuOpen() then
        showCursor(true, true)
    elseif GtasaFreeroamClient.isMapOpen() then
        showCursor(true, false)
    else
        showCursor(false, false)
    end
    syncOverlayElementData()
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
    local selectedCat = "Todas"
    if isElement(uiRefs.skinCat) then
        local catIdx = guiComboBoxGetSelected(uiRefs.skinCat)
        if catIdx and catIdx >= 0 then
            selectedCat = guiComboBoxGetItemText(uiRefs.skinCat, catIdx) or "Todas"
        end
    end
    local query = string.lower(guiGetText(uiRefs.skinSearch) or "")
    for i = 1, #GtasaFreeroamData.SKINS do
        local s = GtasaFreeroamData.SKINS[i]
        local catOk = (selectedCat == "Todas" or selectedCat == "" or s.cat == selectedCat)
        local matchOk = (query == "" or string.find(string.lower(s.name), query, 1, true)
            or string.find(tostring(s.id), query, 1, true))
        if catOk and matchOk then
            local row = guiGridListAddRow(grid)
            guiGridListSetItemText(grid, row, 1, tostring(s.id), false, true)
            guiGridListSetItemText(grid, row, 2, s.name, false, false)
            guiGridListSetItemData(grid, row, 1, s.id)
        end
    end
end

local function resolveUpgradeLabel(upgId)
    if GtasaFreeroamData.UPGRADE_NAMES_BY_ID and GtasaFreeroamData.UPGRADE_NAMES_BY_ID[upgId] then
        return GtasaFreeroamData.UPGRADE_NAMES_BY_ID[upgId]
    end
    local slotName = (type(getVehicleUpgradeSlotName) == "function")
        and getVehicleUpgradeSlotName(upgId)
        or "Peca"
    return string.format("%s (#%d)", tostring(slotName or "Peca"), upgId)
end

local function refreshPartsGrid()
    local grid = uiRefs.partsGrid
    if not isElement(grid) then
        return
    end
    guiGridListClear(grid)

    local veh = (type(getPedOccupiedVehicle) == "function") and getPedOccupiedVehicle(localPlayer) or nil
    local seat = (type(getPedOccupiedVehicleSeat) == "function") and getPedOccupiedVehicleSeat(localPlayer) or nil
    local isDriver = isElement(veh) and seat == 0

    if isElement(uiRefs.partsNotice) then
        if isDriver then
            guiSetText(uiRefs.partsNotice, "Motorista pronto — selecione uma peca e clique em Instalar:")
        else
            guiSetText(uiRefs.partsNotice, "Entre como motorista de um veiculo")
        end
    end

    if not isDriver then
        return
    end

    local installed = {}
    if type(getVehicleUpgrades) == "function" then
        local curUpgs = getVehicleUpgrades(veh)
        if type(curUpgs) == "table" then
            for i = 1, #curUpgs do
                installed[curUpgs[i]] = true
            end
        end
    end

    local filterMode = "Compativeis"
    if isElement(uiRefs.partsFilter) then
        local idx = guiComboBoxGetSelected(uiRefs.partsFilter)
        if idx and idx >= 0 then
            filterMode = guiComboBoxGetItemText(uiRefs.partsFilter, idx) or "Compativeis"
        end
    end

    local entries = {}
    local added = {}
    local function pushEntry(id, label)
        if not added[id] then
            added[id] = true
            table.insert(entries, { id = id, label = label })
        end
    end

    if filterMode == "Rodas" then
        for i = 1, #GtasaFreeroamData.UNIVERSAL_WHEELS do
            local w = GtasaFreeroamData.UNIVERSAL_WHEELS[i]
            pushEntry(w.id, "Roda: " .. w.name)
        end
    elseif filterMode == "Nitro/Hidr." then
        for i = 1, #GtasaFreeroamData.NITRO_UPGRADES do
            local n = GtasaFreeroamData.NITRO_UPGRADES[i]
            pushEntry(n.id, n.name)
        end
        for i = 1, #GtasaFreeroamData.UTILITY_UPGRADES do
            local u = GtasaFreeroamData.UTILITY_UPGRADES[i]
            pushEntry(u.id, u.name)
        end
    else
        local compat = (type(getVehicleCompatibleUpgrades) == "function")
            and getVehicleCompatibleUpgrades(veh)
            or nil
        if type(compat) == "table" and #compat > 0 then
            for i = 1, #compat do
                local upgId = compat[i]
                pushEntry(upgId, resolveUpgradeLabel(upgId))
            end
        else
            for i = 1, #GtasaFreeroamData.UNIVERSAL_WHEELS do
                local w = GtasaFreeroamData.UNIVERSAL_WHEELS[i]
                pushEntry(w.id, "Roda: " .. w.name)
            end
        end
    end

    for i = 1, #entries do
        local item = entries[i]
        local row = guiGridListAddRow(grid)
        guiGridListSetItemText(grid, row, 1, tostring(item.id), false, true)
        guiGridListSetItemText(grid, row, 2, item.label, false, false)
        guiGridListSetItemText(grid, row, 3, installed[item.id] and "Instalado" or "-", false, false)
        guiGridListSetItemData(grid, row, 1, item.id)
    end
end

local function refreshStatsGrid()
    local grid = uiRefs.statsGrid
    if not isElement(grid) then
        return
    end
    guiGridListClear(grid)
    local statsMap = type(lastStatus.stats) == "table" and lastStatus.stats or nil
    for i = 1, #GtasaFreeroamData.PLAYER_STATS do
        local st = GtasaFreeroamData.PLAYER_STATS[i]
        local curVal = statsMap and statsMap[st.id]
        if curVal == nil and type(getPedStat) == "function" then
            curVal = getPedStat(localPlayer, st.id)
        end
        curVal = math.floor(tonumber(curVal) or st.default or 0)
        local row = guiGridListAddRow(grid)
        guiGridListSetItemText(grid, row, 1, tostring(st.id), false, true)
        guiGridListSetItemText(grid, row, 2, st.name, false, false)
        guiGridListSetItemText(grid, row, 3, tostring(curVal), false, true)
        guiGridListSetItemData(grid, row, 1, st.id)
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

local rebuildPadTabItems

local function applyStatusToUI(data)
    if type(data) ~= "table" then
        return
    end
    lastStatus = data
    if tonumber(data.gravity) then
        GtasaFreeroamClient.worldGravity = tonumber(data.gravity)
    end
    refreshOnlinePlayersGrid(data.players)
    refreshStatsGrid()
    refreshPartsGrid()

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
    if isElement(uiRefs.ragdollKnockbackCheck) and cfg.ragdoll_knockback ~= nil then
        guiCheckBoxSetSelected(uiRefs.ragdollKnockbackCheck, cfg.ragdoll_knockback == true)
    end
    if isElement(uiRefs.policeRadarConesCheck) and cfg.police_radar_cones ~= nil then
        guiCheckBoxSetSelected(uiRefs.policeRadarConesCheck, cfg.police_radar_cones == true)
    end
    if padMenuOpen and type(rebuildPadTabItems) == "function" then
        rebuildPadTabItems()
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

local function isLocalPlayerInVehicle()
    if type(isPedInVehicle) == "function" then
        return isPedInVehicle(localPlayer) == true
    end
    if type(getPedOccupiedVehicle) == "function" then
        return isElement(getPedOccupiedVehicle(localPlayer))
    end
    return false
end

local function setPadControlsLocked(locked, overrideInVeh)
    for i = 1, #PAD_LOCKED_CONTROLS do
        GtasaFreeroamClient.lockControl("pad_menu", PAD_LOCKED_CONTROLS[i], locked)
    end
    local inVeh
    if overrideInVeh ~= nil then
        inVeh = (overrideInVeh == true)
    else
        inVeh = isLocalPlayerInVehicle()
    end
    for i = 1, #PAD_FOOT_MOVEMENT_CONTROLS do
        GtasaFreeroamClient.lockControl("pad_menu", PAD_FOOT_MOVEMENT_CONTROLS[i], locked and (not inVeh))
    end
    for i = 1, #PAD_VEH_STEER_CONTROLS do
        GtasaFreeroamClient.lockControl("pad_menu", PAD_VEH_STEER_CONTROLS[i], locked and inVeh)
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

rebuildPadTabItems = function()
    local items = {}
    if padTabIdx == 1 then
        table.insert(items, { label = "[ACAO] Reparar Veiculo", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "repair")
        end })
        table.insert(items, { label = "[ACAO] Desvirar Veiculo", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "flip")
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
        table.insert(items, { label = "[COR] Pintar Cor Aleatoria", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_random")
        end })
        for i = 1, #GtasaFreeroamData.VEHICLE_COLORS do
            local c = GtasaFreeroamData.VEHICLE_COLORS[i]
            table.insert(items, {
                label = "[COR 1] " .. c.name,
                run = function()
                    triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 1, c.r, c.g, c.b)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.NITRO_UPGRADES do
            local n = GtasaFreeroamData.NITRO_UPGRADES[i]
            table.insert(items, {
                label = "[TURBO] Instalar " .. n.name,
                run = function()
                    triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", n.id)
                end,
            })
        end
        for i = 1, #GtasaFreeroamData.UTILITY_UPGRADES do
            local u = GtasaFreeroamData.UTILITY_UPGRADES[i]
            table.insert(items, {
                label = "[TUNING] Instalar " .. u.name,
                run = function()
                    triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", u.id)
                end,
            })
        end
        local popularWheels = { 1025, 1073, 1074, 1076, 1077, 1079, 1080, 1081, 1083, 1085, 1096 }
        for i = 1, #popularWheels do
            local wid = popularWheels[i]
            local w = GtasaFreeroamData.UNIVERSAL_WHEELS_BY_ID[wid]
            if w then
                table.insert(items, {
                    label = "[RODA] " .. w.name,
                    run = function()
                        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", w.id)
                    end,
                })
            end
        end
        for pj = 0, 3 do
            local pjVal = pj
            local pjLbl = (pjVal == 3) and "[PAINTJOB] Remover (Liso)"
                or string.format("[PAINTJOB] Aplicar Paintjob %d", pjVal)
            table.insert(items, {
                label = pjLbl,
                run = function()
                    triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paintjob", pjVal)
                end,
            })
        end
        table.insert(items, { label = "[UTIL] Farois ON/OFF", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_lights")
        end })
        table.insert(items, { label = "[UTIL] Motor ON/OFF", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_engine")
        end })
        table.insert(items, { label = "[UTIL] Trancar / Destrancar Portas", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_lock")
        end })
        table.insert(items, { label = "[UTIL] Limpar Todos Upgrades", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "clear_upgrades")
        end })
    elseif padTabIdx == 3 then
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
    elseif padTabIdx == 4 then
        for i = 1, #GtasaFreeroamData.STAT_PRESETS do
            local pre = GtasaFreeroamData.STAT_PRESETS[i]
            table.insert(items, {
                label = "[PRESET] " .. pre.name,
                run = function()
                    triggerServerEvent("gtasa:fr:applyStatPreset", resourceRoot, pre.id)
                end,
            })
        end
        local quickStats = {
            { lbl = "[STAT] Vida Maxima 200 HP (1000)", id = 24, val = 1000 },
            { lbl = "[STAT] Vida Padrao 100 HP (569)", id = 24, val = 569 },
            { lbl = "[STAT] Musculo Maximo (1000)", id = 23, val = 1000 },
            { lbl = "[STAT] Folego / Stamina Maximo (1000)", id = 22, val = 1000 },
            { lbl = "[STAT] Direcao Carro Max (1000)", id = 160, val = 1000 },
            { lbl = "[STAT] Habilidade Moto Max (1000)", id = 229, val = 1000 },
        }
        for i = 1, #quickStats do
            local qs = quickStats[i]
            table.insert(items, {
                label = qs.lbl,
                run = function()
                    triggerServerEvent("gtasa:fr:setStat", resourceRoot, qs.id, qs.val)
                end,
            })
        end
    elseif padTabIdx == 5 then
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
    elseif padTabIdx == 6 then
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
    elseif padTabIdx == 7 then
        table.insert(items, { label = "[CAOS] Modo Imortal (Godmode) ON", run = function()
            triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "godmode", true)
        end })
        table.insert(items, { label = "[CAOS] Modo Imortal (Godmode) OFF", run = function()
            triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "godmode", false)
        end })
        table.insert(items, { label = "[CAOS] Alternar Carro Indestrutivel", run = function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
        end })
        table.insert(items, { label = "[CAOS] Decolar / Parar Superman", run = function()
            if type(GtasaFreeroamClient.toggleSuperman) == "function" then
                GtasaFreeroamClient.toggleSuperman()
            end
        end })
        table.insert(items, { label = "[CAOS] Superman (Duplo Pulo no Ar) ON/OFF", run = function()
            if type(GtasaFreeroamClient.setSupermanDoubleJumpEnabled) == "function"
                and type(GtasaFreeroamClient.isSupermanDoubleJumpEnabled) == "function" then
                local nextVal = not GtasaFreeroamClient.isSupermanDoubleJumpEnabled()
                GtasaFreeroamClient.setSupermanDoubleJumpEnabled(nextVal)
                if isElement(uiRefs.supermanDoubleJumpCheck) then
                    guiCheckBoxSetSelected(uiRefs.supermanDoubleJumpCheck, nextVal)
                end
            end
        end })
        table.insert(items, { label = "[CAMERA] Camera 1a Pessoa (F3) ON/OFF", run = function()
            if type(GtasaFreeroamClient.toggleFirstPerson) == "function" then
                GtasaFreeroamClient.toggleFirstPerson()
            end
        end })
        local curCfg = type(lastStatus.config) == "table" and lastStatus.config or {}
        local kbCur = (curCfg.ragdoll_knockback ~= false)
        table.insert(items, {
            label = "[TOGGLE] Fisica Knockback: " .. (kbCur and "ON" or "OFF"),
            run = function()
                local latestCfg = type(lastStatus.config) == "table" and lastStatus.config or {}
                local cur = (latestCfg.ragdoll_knockback ~= false)
                local nextVal = not cur
                if type(lastStatus.config) ~= "table" then
                    lastStatus.config = {}
                end
                lastStatus.config.ragdoll_knockback = nextVal
                if isElement(uiRefs.ragdollKnockbackCheck) then
                    guiCheckBoxSetSelected(uiRefs.ragdollKnockbackCheck, nextVal)
                end
                triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "ragdoll_knockback", nextVal)
                rebuildPadTabItems()
            end,
        })
        local radarConesCur = (curCfg.police_radar_cones ~= false)
        table.insert(items, {
            label = "[TOGGLE] Cones Policiais no Radar: " .. (radarConesCur and "ON" or "OFF"),
            run = function()
                local latestCfg = type(lastStatus.config) == "table" and lastStatus.config or {}
                local cur = (latestCfg.police_radar_cones ~= false)
                local nextVal = not cur
                if type(lastStatus.config) ~= "table" then
                    lastStatus.config = {}
                end
                lastStatus.config.police_radar_cones = nextVal
                if isElement(uiRefs.policeRadarConesCheck) then
                    guiCheckBoxSetSelected(uiRefs.policeRadarConesCheck, nextVal)
                end
                triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "police_radar_cones", nextVal)
                rebuildPadTabItems()
            end,
        })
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
    local nextOpen
    if forceState ~= nil then
        nextOpen = (forceState == true)
    else
        nextOpen = not padMenuOpen
    end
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

local function buildVehicleSpawnSubTab(subTab)
    guiCreateLabel(10, 10, 74, 20, "Categoria:", false, subTab)
    uiRefs.vehCat = guiCreateComboBox(78, 8, 175, 200, "Todos", false, subTab)
    for i = 1, #GtasaFreeroamData.VEHICLE_CATEGORIES do
        guiComboBoxAddItem(uiRefs.vehCat, GtasaFreeroamData.VEHICLE_CATEGORIES[i])
    end
    guiComboBoxSetSelected(uiRefs.vehCat, 0)

    guiCreateLabel(264, 10, 52, 20, "Buscar:", false, subTab)
    uiRefs.vehSearch = guiCreateEdit(314, 8, 165, 24, "", false, subTab)

    uiRefs.vehGrid = guiCreateGridList(10, 38, 468, 282, false, subTab)
    guiGridListAddColumn(uiRefs.vehGrid, "ID", 0.14)
    guiGridListAddColumn(uiRefs.vehGrid, "Veiculo", 0.48)
    guiGridListAddColumn(uiRefs.vehGrid, "Categoria", 0.34)
    refreshVehicleGrid()

    local bx = 488
    local bw = 152
    local btnSpawn = guiCreateButton(bx, 38, bw, 34, "Spawnar Veiculo", false, subTab)
    local btnRepair = guiCreateButton(bx, 82, bw, 32, "Reparar Carro", false, subTab)
    local btnFlip = guiCreateButton(bx, 120, bw, 32, "Desvirar Carro", false, subTab)
    local btnProof = guiCreateButton(bx, 158, bw, 32, "Carro Indestrutivel", false, subTab)
    local btnClear = guiCreateButton(bx, 286, bw, 34, "Limpar Meus Carros", false, subTab)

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
    addEventHandler("onClientGUIClick", btnProof, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
    end, false)
    addEventHandler("onClientGUIClick", btnClear, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "destroy_mine")
    end, false)
end

local function buildVehicleColorsSubTab(subTab)
    guiCreateLabel(
        12,
        10,
        620,
        18,
        "Paleta Rapida (clique preenche R/G/B e pinta Cor 1; use botoes abaixo para Cor 2 ou Farol):",
        false,
        subTab
    )

    local editR = guiCreateEdit(42, 184, 70, 26, "255", false, subTab)
    local editG = guiCreateEdit(146, 184, 70, 26, "255", false, subTab)
    local editB = guiCreateEdit(250, 184, 70, 26, "255", false, subTab)

    for i = 1, #GtasaFreeroamData.VEHICLE_COLORS do
        local c = GtasaFreeroamData.VEHICLE_COLORS[i]
        local col = (i - 1) % 4
        local row = math.floor((i - 1) / 4)
        local bx = 12 + (col * 158)
        local by = 36 + (row * 38)
        local btn = guiCreateButton(bx, by, 150, 32, c.name, false, subTab)
        addEventHandler("onClientGUIClick", btn, function()
            guiSetText(editR, tostring(c.r))
            guiSetText(editG, tostring(c.g))
            guiSetText(editB, tostring(c.b))
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 1, c.r, c.g, c.b)
        end, false)
    end

    guiCreateLabel(12, 160, 320, 18, "Cor Personalizada RGB (0 a 255):", false, subTab)
    guiCreateLabel(16, 188, 22, 20, "R:", false, subTab)
    guiCreateLabel(120, 188, 22, 20, "G:", false, subTab)
    guiCreateLabel(224, 188, 22, 20, "B:", false, subTab)

    local btnColor1 = guiCreateButton(12, 226, 145, 34, "Cor 1", false, subTab)
    local btnColor2 = guiCreateButton(167, 226, 145, 34, "Cor 2", false, subTab)
    local btnHeadlight = guiCreateButton(322, 226, 145, 34, "Farol", false, subTab)
    local btnRandom = guiCreateButton(477, 226, 155, 34, "Cor Aleatoria", false, subTab)

    local function readRGB()
        local r = tonumber(guiGetText(editR)) or 255
        local g = tonumber(guiGetText(editG)) or 255
        local b = tonumber(guiGetText(editB)) or 255
        return r, g, b
    end

    addEventHandler("onClientGUIClick", btnColor1, function()
        local r, g, b = readRGB()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 1, r, g, b)
    end, false)
    addEventHandler("onClientGUIClick", btnColor2, function()
        local r, g, b = readRGB()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_rgb", 2, r, g, b)
    end, false)
    addEventHandler("onClientGUIClick", btnHeadlight, function()
        local r, g, b = readRGB()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "headlight_rgb", r, g, b)
    end, false)
    addEventHandler("onClientGUIClick", btnRandom, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paint_random")
    end, false)
end

local function buildVehiclePartsSubTab(subTab)
    uiRefs.partsNotice = guiCreateLabel(12, 8, 430, 18, "Entre como motorista de um veiculo", false, subTab)
    guiSetFont(uiRefs.partsNotice, "default-bold-small")

    guiCreateLabel(12, 32, 48, 20, "Filtro:", false, subTab)
    uiRefs.partsFilter = guiCreateComboBox(62, 30, 170, 110, "Compativeis", false, subTab)
    guiComboBoxAddItem(uiRefs.partsFilter, "Compativeis")
    guiComboBoxAddItem(uiRefs.partsFilter, "Rodas")
    guiComboBoxAddItem(uiRefs.partsFilter, "Nitro/Hidr.")
    guiComboBoxSetSelected(uiRefs.partsFilter, 0)

    local btnRefreshParts = guiCreateButton(242, 30, 110, 24, "Atualizar", false, subTab)

    uiRefs.partsGrid = guiCreateGridList(12, 62, 466, 258, false, subTab)
    guiGridListAddColumn(uiRefs.partsGrid, "ID", 0.18)
    guiGridListAddColumn(uiRefs.partsGrid, "Peca / Slot", 0.56)
    guiGridListAddColumn(uiRefs.partsGrid, "Status", 0.22)
    refreshPartsGrid()

    local bx = 488
    local bw = 152
    local btnInstall = guiCreateButton(bx, 62, bw, 34, "Instalar", false, subTab)
    local btnRemove = guiCreateButton(bx, 106, bw, 34, "Remover", false, subTab)
    local btnClearAll = guiCreateButton(bx, 150, bw, 34, "Limpar Tudo", false, subTab)

    local function installSelectedPart()
        local row = guiGridListGetSelectedItem(uiRefs.partsGrid)
        if row and row >= 0 then
            local upgId = guiGridListGetItemData(uiRefs.partsGrid, row, 1)
            if upgId then
                triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "add_upgrade", upgId)
                if type(setTimer) == "function" then
                    setTimer(refreshPartsGrid, 300, 1)
                end
            end
        end
    end

    local function removeSelectedPart()
        local row = guiGridListGetSelectedItem(uiRefs.partsGrid)
        if row and row >= 0 then
            local upgId = guiGridListGetItemData(uiRefs.partsGrid, row, 1)
            if upgId then
                triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "remove_upgrade", upgId)
                if type(setTimer) == "function" then
                    setTimer(refreshPartsGrid, 300, 1)
                end
            end
        end
    end

    addEventHandler("onClientGUIComboBoxAccepted", uiRefs.partsFilter, refreshPartsGrid, false)
    addEventHandler("onClientGUIClick", btnRefreshParts, refreshPartsGrid, false)
    addEventHandler("onClientGUIDoubleClick", uiRefs.partsGrid, installSelectedPart, false)
    addEventHandler("onClientGUIClick", btnInstall, installSelectedPart, false)
    addEventHandler("onClientGUIClick", btnRemove, removeSelectedPart, false)
    addEventHandler("onClientGUIClick", btnClearAll, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "clear_upgrades")
        if type(setTimer) == "function" then
            setTimer(refreshPartsGrid, 300, 1)
        end
    end, false)
end

local function buildVehicleUtilitiesSubTab(subTab)
    guiCreateLabel(12, 12, 360, 18, "Paintjob (para carros tunaveis como Sultan, Elegy, Jester):", false, subTab)
    local pjLabels = { "Paintjob 0", "Paintjob 1", "Paintjob 2", "Liso (3)" }
    for idx = 1, 4 do
        local pjVal = idx - 1
        local btn = guiCreateButton(12 + ((idx - 1) * 158), 36, 150, 32, pjLabels[idx], false, subTab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "paintjob", pjVal)
        end, false)
    end

    guiCreateLabel(12, 88, 360, 18, "Placa Personalizada (ate 8 chars: A-Z, 0-9, espaco ou -):", false, subTab)
    local plateEdit = guiCreateEdit(12, 112, 180, 28, "GROVE4L", false, subTab)
    local btnPlate = guiCreateButton(202, 112, 145, 28, "Aplicar Placa", false, subTab)

    guiCreateLabel(12, 162, 300, 18, "Controles Rapidos do Veiculo (Motorista):", false, subTab)
    local btnLights = guiCreateButton(12, 188, 195, 36, "Farol (ON / OFF)", false, subTab)
    local btnEngine = guiCreateButton(222, 188, 195, 36, "Motor (ON / OFF)", false, subTab)
    local btnLock = guiCreateButton(432, 188, 195, 36, "Trancar / Destrancar", false, subTab)

    addEventHandler("onClientGUIClick", btnPlate, function()
        local txt = guiGetText(plateEdit) or ""
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "plate", txt)
    end, false)
    addEventHandler("onClientGUIClick", btnLights, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_lights")
    end, false)
    addEventHandler("onClientGUIClick", btnEngine, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_engine")
    end, false)
    addEventHandler("onClientGUIClick", btnLock, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_lock")
    end, false)
end

local function buildVehicleTab(tab)
    local subPanel = guiCreateTabPanel(6, 6, 656, 356, false, tab)
    local subSpawn = guiCreateTab("Spawnar", subPanel)
    local subColors = guiCreateTab("Cores", subPanel)
    local subParts = guiCreateTab("Pecas", subPanel)
    local subUtil = guiCreateTab("Utilidades", subPanel)

    buildVehicleSpawnSubTab(subSpawn)
    buildVehicleColorsSubTab(subColors)
    buildVehiclePartsSubTab(subParts)
    buildVehicleUtilitiesSubTab(subUtil)

    addEventHandler("onClientGUITabSwitched", subPanel, function()
        refreshPartsGrid()
    end, false)
end

local function buildPlayerVisualSubTab(subTab)
    -- Left column: 311 Skins categorized + search
    guiCreateLabel(8, 6, 130, 18, "Skins (311 validas):", false, subTab)
    local btnCj = guiCreateButton(144, 4, 74, 22, "CJ (ID 0)", false, subTab)

    uiRefs.skinCat = guiCreateComboBox(8, 28, 210, 180, "Todas", false, subTab)
    for i = 1, #GtasaFreeroamData.SKIN_CATEGORIES do
        guiComboBoxAddItem(uiRefs.skinCat, GtasaFreeroamData.SKIN_CATEGORIES[i])
    end
    guiComboBoxSetSelected(uiRefs.skinCat, 0)

    uiRefs.skinSearch = guiCreateEdit(8, 56, 210, 22, "", false, subTab)

    uiRefs.skinGrid = guiCreateGridList(8, 82, 210, 206, false, subTab)
    guiGridListAddColumn(uiRefs.skinGrid, "ID", 0.24)
    guiGridListAddColumn(uiRefs.skinGrid, "Skin", 0.72)
    refreshSkinGrid()

    local skinIdEdit = guiCreateEdit(8, 294, 90, 24, "0", false, subTab)
    local btnSkinId = guiCreateButton(104, 294, 114, 24, "Aplicar ID", false, subTab)

    -- Middle column: CJ Clothes
    guiCreateLabel(228, 6, 205, 18, "Roupas do CJ (so skin 0):", false, subTab)
    local clothesGrid = guiCreateGridList(228, 28, 205, 260, false, subTab)
    guiGridListAddColumn(clothesGrid, "Item de Roupa (CJ)", 0.92)
    for i = 1, #GtasaFreeroamData.CJ_CLOTHES_ITEMS do
        local c = GtasaFreeroamData.CJ_CLOTHES_ITEMS[i]
        local row = guiGridListAddRow(clothesGrid)
        guiGridListSetItemText(clothesGrid, row, 1, c.name, false, false)
        guiGridListSetItemData(clothesGrid, row, 1, c.id)
    end
    local btnEquipClothes = guiCreateButton(228, 294, 112, 24, "Equipar Peca", false, subTab)
    local btnClearClothes = guiCreateButton(344, 294, 89, 24, "Limpar CJ", false, subTab)

    -- Right column: Weapons & Quick Player Actions
    guiCreateLabel(444, 6, 200, 18, "Armas:", false, subTab)
    local weapGrid = guiCreateGridList(444, 28, 200, 158, false, subTab)
    guiGridListAddColumn(weapGrid, "Arma", 0.90)
    for i = 1, #GtasaFreeroamData.WEAPONS do
        local w = GtasaFreeroamData.WEAPONS[i]
        local row = guiGridListAddRow(weapGrid)
        guiGridListSetItemText(weapGrid, row, 1, w.name, false, false)
        guiGridListSetItemData(weapGrid, row, 1, w.id)
    end

    local btnGiveWeap = guiCreateButton(444, 192, 96, 24, "Pegar Arma", false, subTab)
    local btnWeapPack = guiCreateButton(544, 192, 100, 24, "Pacote Full", false, subTab)
    local btnHeal = guiCreateButton(444, 222, 96, 26, "Vida/Colete", false, subTab)
    local btnJetpack = guiCreateButton(544, 222, 100, 26, "Jetpack", false, subTab)
    local btnMoney10k = guiCreateButton(444, 254, 96, 26, "+$10.000", false, subTab)
    local btnMoney100k = guiCreateButton(544, 254, 100, 26, "+$100.000", false, subTab)
    local btnClearWeap = guiCreateButton(444, 286, 96, 26, "Tirar Armas", false, subTab)
    local btnSave = guiCreateButton(544, 286, 100, 26, "Salvar Perfil", false, subTab)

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

    addEventHandler("onClientGUIComboBoxAccepted", uiRefs.skinCat, refreshSkinGrid, false)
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

local function buildPlayerStatsSubTab(subTab)
    guiCreateLabel(12, 8, 360, 18, "Presets Rapidos de Stats:", false, subTab)
    local presetBtns = {
        { id = "cj_muscular", label = "CJ Bombado" },
        { id = "cj_fat", label = "CJ Gordo" },
        { id = "cj_skinny", label = "CJ Magro" },
        { id = "all_hitman", label = "Hitman / Max" },
    }
    for i = 1, #presetBtns do
        local pb = presetBtns[i]
        local btn = guiCreateButton(12 + ((i - 1) * 158), 30, 150, 30, pb.label, false, subTab)
        addEventHandler("onClientGUIClick", btn, function()
            triggerServerEvent("gtasa:fr:applyStatPreset", resourceRoot, pb.id)
        end, false)
    end

    uiRefs.statsGrid = guiCreateGridList(12, 70, 446, 250, false, subTab)
    guiGridListAddColumn(uiRefs.statsGrid, "ID", 0.14)
    guiGridListAddColumn(uiRefs.statsGrid, "Stat", 0.64)
    guiGridListAddColumn(uiRefs.statsGrid, "Valor", 0.18)
    refreshStatsGrid()

    guiCreateLabel(470, 74, 170, 18, "Valor do Stat (0-1000):", false, subTab)
    local statValEdit = guiCreateEdit(470, 96, 170, 26, "1000", false, subTab)
    local btnApplyStat = guiCreateButton(470, 130, 170, 32, "Aplicar Stat", false, subTab)
    local btnValMin = guiCreateButton(470, 172, 52, 26, "0", false, subTab)
    local btnValMid = guiCreateButton(528, 172, 54, 26, "500", false, subTab)
    local btnValMax = guiCreateButton(588, 172, 52, 26, "1000", false, subTab)
    guiCreateLabel(
        470,
        214,
        172,
        70,
        "Dica: Vida Maxima (24) usa 569..1000 (100..200 HP). Skills de arma em 1000 liberam modo Hitman.",
        false,
        subTab
    )

    local function applySelectedStat(overrideVal)
        local row = guiGridListGetSelectedItem(uiRefs.statsGrid)
        if row and row >= 0 then
            local statId = guiGridListGetItemData(uiRefs.statsGrid, row, 1)
            local val = overrideVal ~= nil and overrideVal or tonumber(guiGetText(statValEdit))
            if statId ~= nil and val ~= nil then
                triggerServerEvent("gtasa:fr:setStat", resourceRoot, statId, math.floor(val))
            end
        end
    end

    addEventHandler("onClientGUIClick", uiRefs.statsGrid, function()
        local row = guiGridListGetSelectedItem(uiRefs.statsGrid)
        if row and row >= 0 then
            local curTxt = guiGridListGetItemText(uiRefs.statsGrid, row, 3)
            if curTxt and curTxt ~= "" then
                guiSetText(statValEdit, curTxt)
            end
        end
    end, false)
    addEventHandler("onClientGUIDoubleClick", uiRefs.statsGrid, function()
        applySelectedStat(nil)
    end, false)
    addEventHandler("onClientGUIClick", btnApplyStat, function()
        applySelectedStat(nil)
    end, false)
    addEventHandler("onClientGUIClick", btnValMin, function()
        guiSetText(statValEdit, "0")
        applySelectedStat(0)
    end, false)
    addEventHandler("onClientGUIClick", btnValMid, function()
        guiSetText(statValEdit, "500")
        applySelectedStat(500)
    end, false)
    addEventHandler("onClientGUIClick", btnValMax, function()
        guiSetText(statValEdit, "1000")
        applySelectedStat(1000)
    end, false)
end

local function buildPlayerTab(tab)
    local subPanel = guiCreateTabPanel(6, 6, 656, 356, false, tab)
    local subVisual = guiCreateTab("Visual & Armas", subPanel)
    local subStats = guiCreateTab("Stats & Presets", subPanel)

    buildPlayerVisualSubTab(subVisual)
    buildPlayerStatsSubTab(subStats)

    addEventHandler("onClientGUITabSwitched", subPanel, function()
        refreshStatsGrid()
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
    local initKb = true
    if type(lastStatus.config) == "table" and lastStatus.config.ragdoll_knockback ~= nil then
        initKb = (lastStatus.config.ragdoll_knockback == true)
    end
    uiRefs.ragdollKnockbackCheck = guiCreateCheckBox(
        12,
        266,
        320,
        24,
        "Fisica Knockback / Impacto (NPCs)",
        initKb,
        false,
        tab
    )

    addEventHandler("onClientGUIClick", uiRefs.godCheck, function()
        triggerServerEvent("gtasa:fr:setChaos", resourceRoot, "godmode", guiCheckBoxGetSelected(uiRefs.godCheck))
    end, false)
    addEventHandler("onClientGUIClick", uiRefs.vehProofCheck, function()
        triggerServerEvent("gtasa:fr:vehicleAction", resourceRoot, "toggle_proof")
    end, false)
    addEventHandler("onClientGUIClick", uiRefs.ragdollKnockbackCheck, function()
        triggerServerEvent(
            "gtasa:fr:setConfig",
            resourceRoot,
            "ragdoll_knockback",
            guiCheckBoxGetSelected(uiRefs.ragdollKnockbackCheck)
        )
    end, false)

    guiCreateLabel(348, 174, 300, 20, "Voo Superman & Camera 1a Pessoa:", false, tab)
    uiRefs.supermanDoubleJumpCheck = guiCreateCheckBox(
        348,
        202,
        300,
        26,
        "Superman (Duplo Pulo no Ar)",
        false,
        false,
        tab
    )
    local btnSuperman = guiCreateButton(348, 234, 152, 30, "Decolar / Parar Superman", false, tab)
    local btnFirstPerson = guiCreateButton(508, 234, 146, 30, "Camera 1a Pessoa (F3)", false, tab)
    local initRadarCones = true
    if type(lastStatus.config) == "table" and lastStatus.config.police_radar_cones ~= nil then
        initRadarCones = (lastStatus.config.police_radar_cones == true)
    end
    uiRefs.policeRadarConesCheck = guiCreateCheckBox(
        348,
        266,
        306,
        24,
        "Cones Policiais no Radar",
        initRadarCones,
        false,
        tab
    )

    addEventHandler("onClientGUIClick", uiRefs.supermanDoubleJumpCheck, function()
        if type(GtasaFreeroamClient.setSupermanDoubleJumpEnabled) == "function" then
            GtasaFreeroamClient.setSupermanDoubleJumpEnabled(
                guiCheckBoxGetSelected(uiRefs.supermanDoubleJumpCheck)
            )
        end
    end, false)
    addEventHandler("onClientGUIClick", btnSuperman, function()
        if type(GtasaFreeroamClient.toggleSuperman) == "function" then
            GtasaFreeroamClient.toggleSuperman()
        end
    end, false)
    addEventHandler("onClientGUIClick", btnFirstPerson, function()
        if type(GtasaFreeroamClient.toggleFirstPerson) == "function" then
            GtasaFreeroamClient.toggleFirstPerson()
        end
    end, false)
    addEventHandler("onClientGUIClick", uiRefs.policeRadarConesCheck, function()
        local nextVal = guiCheckBoxGetSelected(uiRefs.policeRadarConesCheck)
        if type(lastStatus.config) ~= "table" then
            lastStatus.config = {}
        end
        lastStatus.config.police_radar_cones = nextVal
        triggerServerEvent("gtasa:fr:setConfig", resourceRoot, "police_radar_cones", nextVal)
    end, false)

    guiCreateLabel(
        12,
        292,
        640,
        45,
        "Dica: [F1] ModMenu | [M] Mapa + GPS | [F3] Camera 1a Pessoa | [X / Mouse2 / LB] Drive-By | [F11] Radar.",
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
        if padMenuOpen then
            togglePadMenu(false)
        end
        if GtasaFreeroamClient.isMapOpen() then
            toggleInteractiveMap(false)
        end
        refreshPartsGrid()
        refreshStatsGrid()
        triggerServerEvent("gtasa:fr:requestStatus", resourceRoot)
    end
    guiSetVisible(win, nextVis)
    updateCursorState()
end

local function readPadAxisXY()
    local ax, ay = 0, 0
    if type(getAnalogControlState) == "function" then
        local fwd = getAnalogControlState("forwards", true) or 0
        local back = getAnalogControlState("backwards", true) or 0
        local left = getAnalogControlState("left", true) or 0
        local right = getAnalogControlState("right", true) or 0
        if isLocalPlayerInVehicle() then
            local sFwd = getAnalogControlState("steer_forward", true) or 0
            local sBack = getAnalogControlState("steer_back", true) or 0
            local vLeft = getAnalogControlState("vehicle_left", true) or 0
            local vRight = getAnalogControlState("vehicle_right", true) or 0
            if math.abs(vRight - vLeft) > math.abs(right - left) then
                left, right = vLeft, vRight
            end
            if math.abs(sFwd - sBack) > math.abs(fwd - back) then
                fwd, back = sFwd, sBack
            end
        end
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
    if type(getKeyState) == "function" then
        local lbDown = getKeyState("joy5")
        local rbDown = getKeyState("joy6")
        local backDown = getKeyState("joy7")
        if lbDown and (rbDown or backDown) then
            GtasaFreeroamClient.lbComboUsed = true
        end
        if (now - padLastComboMs) < 350 then
            return false
        end
        if lbDown and rbDown then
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
        if lbDown and backDown then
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
            targetDeckZ + 10.0,
            tx,
            ty,
            targetDeckZ - 30.0,
            true,
            false,
            false,
            true,
            false,
            false,
            false,
            false,
            localPlayer
        )
        local elapsed = getTickCount() - startTick
        if hit and type(hz) == "number" then
            stopAwaitGroundTimer()
            triggerServerEvent("gtasa:fr:groundReady", resourceRoot, token, hz)
        elseif elapsed >= 2500 then
            stopAwaitGroundTimer()
            triggerServerEvent("gtasa:fr:groundReady", resourceRoot, token)
        end
    end, 50, 55)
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
        GtasaFreeroamClient.lbDownTick = getTickCount()
        if not handlePadComboCheck() and padMenuOpen then
            GtasaFreeroamClient.lbComboUsed = true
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

    addEventHandler("onClientPlayerVehicleEnter", localPlayer, function()
        if padMenuOpen then
            setPadControlsLocked(true, true)
        end
    end)
    addEventHandler("onClientPlayerVehicleExit", localPlayer, function()
        if padMenuOpen then
            setPadControlsLocked(true, false)
        end
    end)
    addEventHandler("onClientPlayerWasted", localPlayer, function()
        local changed = false
        if mainWin and isElement(mainWin) and guiGetVisible(mainWin) == true then
            guiSetVisible(mainWin, false)
            changed = true
        end
        if padMenuOpen then
            togglePadMenu(false)
            changed = true
        end
        if changed then
            updateCursorState()
        end
    end)

    syncOverlayElementData(false)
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
    syncOverlayElementData(false)
    local _ = lastStatus
end)
