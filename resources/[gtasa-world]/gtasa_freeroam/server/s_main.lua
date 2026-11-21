-- luacheck: globals root resourceRoot exports source client
-- luacheck: globals isElement getElementType getElementsByType getElementPosition setElementPosition
-- luacheck: globals getElementRotation setElementRotation getElementInterior setElementInterior
-- luacheck: globals getElementDimension setElementDimension setElementHealth setPedArmor
-- luacheck: globals getElementModel setElementModel getElementData setElementData
-- luacheck: globals createVehicle destroyElement fixVehicle setVehicleColor setVehicleDamageProof
-- luacheck: globals isVehicleDamageProof addVehicleUpgrade warpPedIntoVehicle removePedFromVehicle
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat getVehicleOccupants
-- luacheck: globals getPlayerName getPlayerMoney setPlayerMoney setPlayerWantedLevel
-- luacheck: globals giveWeapon takeAllWeapons addPedClothes removePedClothes getClothesByTypeIndex
-- luacheck: globals setPedWearingJetpack isPedWearingJetpack givePedJetPack removePedJetPack doesPedHaveJetPack
-- luacheck: globals setWeather setTime setGravity getGravity setGameSpeed getGameSpeed
-- luacheck: globals addEvent addEventHandler triggerClientEvent getTickCount
-- luacheck: globals outputChatBox outputDebugString getResourceFromName getResourceState
-- luacheck: globals GtasaFreeroamData GtasaFreeroamLogic

local FR_BASE = "resources/[gtasa-world]/gtasa_freeroam/"
if not GtasaFreeroamData then
    dofile(FR_BASE .. "shared/g_freeroam_data.lua")
end
if not GtasaFreeroamLogic then
    dofile(FR_BASE .. "server/s_freeroam_logic.lua")
end

local REMOTE_EVENTS = {
    "gtasa:fr:spawnVehicle",
    "gtasa:fr:vehicleAction",
    "gtasa:fr:setSkin",
    "gtasa:fr:cjClothes",
    "gtasa:fr:playerAction",
    "gtasa:fr:giveWeapon",
    "gtasa:fr:teleportPreset",
    "gtasa:fr:teleportCoords",
    "gtasa:fr:teleportPlayer",
    "gtasa:fr:setWanted",
    "gtasa:fr:setWeather",
    "gtasa:fr:setTime",
    "gtasa:fr:setConfig",
    "gtasa:fr:setChaos",
    "gtasa:fr:requestStatus",
}

for i = 1, #REMOTE_EVENTS do
    addEvent(REMOTE_EVENTS[i], true)
end

local vehicleTracker = GtasaFreeroamLogic.createVehicleTracker(GtasaFreeroamData.MAX_VEHICLES_PER_PLAYER)
local rateLimiter = GtasaFreeroamLogic.createRateLimiter(GtasaFreeroamData.RATE_LIMIT_MS)

local function isResourceRunning(resName)
    if type(getResourceFromName) ~= "function" then
        return false
    end
    local res = getResourceFromName(resName)
    if not res then
        return false
    end
    if type(getResourceState) == "function" then
        return getResourceState(res) == "running"
    end
    return true
end

local function validateRemote(actionName)
    if not isElement(client) or getElementType(client) ~= "player" then
        return nil
    end
    if source ~= resourceRoot and source ~= client then
        outputDebugString("[gtasa_freeroam] Evento remoto rejeitado (source invalido): " .. tostring(actionName), 2)
        return nil
    end
    if not rateLimiter.allow(client, actionName, getTickCount()) then
        return nil
    end
    return client
end

local function notify(player, msg, r, g, b)
    if isElement(player) and getElementType(player) == "player" then
        outputChatBox("[Sandbox] " .. tostring(msg), player, r or 120, g or 220, b or 140)
        triggerClientEvent(player, "gtasa:fr:notify", resourceRoot, tostring(msg), r or 120, g or 220, b or 140)
    end
end

local function coreSaveProfile(player)
    if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
        exports.gtasa_core:savePlayerProfile(player)
    end
end

local function hasJetpack(player)
    if type(isPedWearingJetpack) == "function" then
        return isPedWearingJetpack(player) == true
    elseif type(doesPedHaveJetPack) == "function" then
        return doesPedHaveJetPack(player) == true
    end
    return false
end

local function setJetpack(player, enabled)
    if type(setPedWearingJetpack) == "function" then
        return setPedWearingJetpack(player, enabled == true)
    elseif enabled and type(givePedJetPack) == "function" then
        return givePedJetPack(player)
    elseif (not enabled) and type(removePedJetPack) == "function" then
        return removePedJetPack(player)
    end
    return false
end

local function teleportPlayerSafely(player, x, y, z, interior, dimension)
    local targetInt = tonumber(interior) or 0
    local targetDim = tonumber(dimension) or 0
    local veh = getPedOccupiedVehicle(player)
    if isElement(veh) and getPedOccupiedVehicleSeat(player) == 0 then
        setElementInterior(veh, targetInt)
        setElementDimension(veh, targetDim)
        setElementPosition(veh, x, y, z + 1.0)
        local occs = getVehicleOccupants(veh)
        if type(occs) == "table" then
            for _, occ in pairs(occs) do
                if isElement(occ) then
                    setElementInterior(occ, targetInt)
                    setElementDimension(occ, targetDim)
                end
            end
        end
    else
        if isElement(veh) then
            removePedFromVehicle(player)
        end
        setElementInterior(player, targetInt, x, y, z)
        setElementDimension(player, targetDim)
    end
end

local function buildStatusSnapshot(player)
    local allCfg = {}
    local poolUsage = nil
    local clustersCount = 0
    if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
        local cfg = exports.gtasa_core:getAllConfig()
        if type(cfg) == "table" then
            for k, entry in pairs(cfg) do
                allCfg[k] = (type(entry) == "table") and entry.value or entry
            end
        end
        poolUsage = exports.gtasa_core:getPoolUsage()
        local clusters = exports.gtasa_core:getSpatialClusters()
        if type(clusters) == "table" then
            clustersCount = #clusters
        end
    end

    local navStats = nil
    if isResourceRunning("gtasa_nav") and exports and exports.gtasa_nav then
        navStats = exports.gtasa_nav:getStats()
    end

    local playersList = {}
    local allPlayers = getElementsByType("player")
    for i = 1, #allPlayers do
        local p = allPlayers[i]
        if isElement(p) then
            local px, py, pz = getElementPosition(p)
            table.insert(playersList, {
                name = getPlayerName(p) or "Player",
                isSelf = (p == player),
                x = px or 0,
                y = py or 0,
                z = pz or 0,
            })
        end
    end

    local veh = getPedOccupiedVehicle(player)
    local vehProof = false
    if isElement(veh) and type(isVehicleDamageProof) == "function" then
        vehProof = isVehicleDamageProof(veh) == true
    end

    return {
        config = allCfg,
        pool = poolUsage,
        clusters = clustersCount,
        nav = navStats,
        players = playersList,
        gravity = (type(getGravity) == "function" and getGravity()) or GtasaFreeroamData.DEFAULT_GRAVITY,
        gameSpeed = (type(getGameSpeed) == "function" and getGameSpeed()) or GtasaFreeroamData.DEFAULT_GAME_SPEED,
        godmode = getElementData(player, "gtasa:godmode") == true,
        vehProof = vehProof,
        skin = getElementModel(player) or 0,
    }
end

local function pushStatusToPlayer(player)
    if isElement(player) then
        triggerClientEvent(player, "gtasa:fr:statusData", resourceRoot, buildStatusSnapshot(player))
    end
end

-- ============================================================================
-- Remote Handlers (Open to all coop players, validated & rate-limited)
-- ============================================================================

local function handleSpawnVehicle(modelId)
    local player = validateRemote("spawnVehicle")
    if not player then
        return
    end
    local ok, validModel = GtasaFreeroamLogic.validateVehicleModel(modelId)
    if not ok then
        notify(player, "Modelo de veiculo invalido.", 230, 80, 80)
        return
    end

    local oldVeh = getPedOccupiedVehicle(player)
    if isElement(oldVeh) then
        removePedFromVehicle(player)
    end

    local px, py, pz = getElementPosition(player)
    local _, _, rz = getElementRotation(player)
    local pInt = getElementInterior(player) or 0
    local pDim = getElementDimension(player) or 0
    local rad = math.rad(rz or 0)
    local sx = px - math.sin(rad) * 3.0
    local sy = py + math.cos(rad) * 3.0
    local sz = pz + 1.0

    local veh = createVehicle(validModel, sx, sy, sz, 0, 0, rz or 0)
    if not veh then
        notify(player, "Falha ao criar veiculo.", 230, 80, 80)
        return
    end
    setElementInterior(veh, pInt)
    setElementDimension(veh, pDim)
    warpPedIntoVehicle(player, veh, 0)

    local evicted = vehicleTracker.track(player, veh)
    if evicted and isElement(evicted) then
        destroyElement(evicted)
    end

    notify(player, "Veiculo #" .. tostring(validModel) .. " spawnado!")
end

local function handleVehicleAction(action, arg1, arg2, arg3)
    local player = validateRemote("vehicleAction")
    if not player then
        return
    end

    if action == "destroy_mine" then
        local list = vehicleTracker.popAllForPlayer(player)
        local count = 0
        for i = 1, #list do
            if isElement(list[i]) then
                destroyElement(list[i])
                count = count + 1
            end
        end
        notify(player, string.format("%d veiculo(s) spawnado(s) removido(s).", count))
        return
    end

    local veh = getPedOccupiedVehicle(player)
    if not isElement(veh) then
        notify(player, "Entre em um veiculo primeiro!", 230, 170, 70)
        return
    end

    if action == "repair" then
        fixVehicle(veh)
        notify(player, "Veiculo reparado!")
    elseif action == "flip" then
        local vx, vy, vz = getElementPosition(veh)
        local _, _, rz = getElementRotation(veh)
        setElementRotation(veh, 0, 0, rz or 0)
        setElementPosition(veh, vx, vy, vz + 0.8)
        notify(player, "Veiculo desvirado!")
    elseif action == "paint_random" then
        local r = math.random(15, 250)
        local g = math.random(15, 250)
        local b = math.random(15, 250)
        setVehicleColor(veh, r, g, b, r, g, b)
        notify(player, "Nova pintura aplicada!")
    elseif action == "paint_rgb" then
        local r = math.max(0, math.min(255, math.floor(tonumber(arg1) or 255)))
        local g = math.max(0, math.min(255, math.floor(tonumber(arg2) or 255)))
        local b = math.max(0, math.min(255, math.floor(tonumber(arg3) or 255)))
        setVehicleColor(veh, r, g, b, r, g, b)
        notify(player, "Cor personalizada aplicada!")
    elseif action == "nitro" then
        if type(addVehicleUpgrade) == "function" then
            addVehicleUpgrade(veh, 1010)
            notify(player, "Nitro 10x instalado!")
        end
    elseif action == "upgrades" then
        if type(addVehicleUpgrade) == "function" then
            addVehicleUpgrade(veh, 1010) -- Nitro 10x
            addVehicleUpgrade(veh, 1087) -- Hydraulics
            addVehicleUpgrade(veh, 1079) -- Cutter wheels
            notify(player, "Nitro + Hidraulica + Rodas instalados!")
        end
    elseif action == "toggle_proof" then
        local cur = (type(isVehicleDamageProof) == "function") and (isVehicleDamageProof(veh) == true) or false
        local nextVal = not cur
        setVehicleDamageProof(veh, nextVal)
        notify(player, nextVal and "Carro indestrutivel ATIVADO!" or "Carro indestrutivel DESATIVADO.")
        pushStatusToPlayer(player)
    end
end

local function handleSetSkin(skinId)
    local player = validateRemote("setSkin")
    if not player then
        return
    end
    local ok, validSkin = GtasaFreeroamLogic.validateSkinId(skinId)
    if not ok then
        notify(player, "ID de skin invalido (0-312).", 230, 80, 80)
        return
    end
    setElementModel(player, validSkin)
    coreSaveProfile(player)
    notify(player, "Skin alterada para #" .. tostring(validSkin) .. ".")
    pushStatusToPlayer(player)
end

local function handleCjClothes(itemId)
    local player = validateRemote("cjClothes")
    if not player then
        return
    end
    local skin = getElementModel(player) or 0
    local ok, itemOrErr = GtasaFreeroamLogic.validateClothesAction(itemId, skin)
    if not ok then
        if itemOrErr == "cj_only" then
            notify(player, "Roupas customizadas so funcionam na skin do CJ (ID 0)!", 240, 180, 70)
        else
            notify(player, "Peca de roupa invalida.", 230, 80, 80)
        end
        return
    end

    if itemOrErr.clearAll then
        if type(removePedClothes) == "function" then
            for slot = 0, 17 do
                removePedClothes(player, slot)
            end
        end
        coreSaveProfile(player)
        notify(player, "Todas as roupas extras do CJ foram removidas.")
        return
    end

    if itemOrErr.remove then
        if type(removePedClothes) == "function" then
            removePedClothes(player, itemOrErr.slot)
        end
    elseif type(getClothesByTypeIndex) == "function" and type(addPedClothes) == "function" then
        local tex, mod = getClothesByTypeIndex(itemOrErr.slot, itemOrErr.index)
        if tex and mod then
            addPedClothes(player, tex, mod, itemOrErr.slot)
        end
    end
    coreSaveProfile(player)
    notify(player, "Visual CJ atualizado: " .. tostring(itemOrErr.name))
end

local function handlePlayerAction(action, value)
    local player = validateRemote("playerAction")
    if not player then
        return
    end

    if action == "heal" then
        setElementHealth(player, 100)
        setPedArmor(player, 100)
        notify(player, "Vida e colete restaurados para 100%!")
    elseif action == "jetpack" then
        local nextState = not hasJetpack(player)
        setJetpack(player, nextState)
        notify(player, nextState and "Jetpack equipado!" or "Jetpack removido.")
    elseif action == "weapon_pack" then
        for i = 1, #GtasaFreeroamData.FULL_WEAPON_PACK do
            local w = GtasaFreeroamData.FULL_WEAPON_PACK[i]
            giveWeapon(player, w.id, w.ammo, false)
        end
        coreSaveProfile(player)
        notify(player, "Pacote completo de armas entregue!")
    elseif action == "clear_weapons" then
        takeAllWeapons(player)
        coreSaveProfile(player)
        notify(player, "Todas as armas removidas.")
    elseif action == "give_money" then
        local ok, delta = GtasaFreeroamLogic.validateMoneyDelta(value)
        if not ok then
            notify(player, "Valor de dinheiro invalido.", 230, 80, 80)
            return
        end
        if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
            exports.gtasa_core:adjustPlayerMoney(player, delta)
        else
            local cur = getPlayerMoney(player) or 0
            setPlayerMoney(player, math.max(0, cur + delta))
        end
        coreSaveProfile(player)
        notify(player, string.format("Saldo ajustado em $%d.", delta))
    elseif action == "zero_money" then
        setPlayerMoney(player, 0)
        coreSaveProfile(player)
        notify(player, "Dinheiro zerado.")
    elseif action == "save_profile" then
        coreSaveProfile(player)
        notify(player, "Perfil salvo no SQLite!")
    end
end

local function handleGiveWeapon(weaponId, ammo)
    local player = validateRemote("giveWeapon")
    if not player then
        return
    end
    local ok, wOrErr = GtasaFreeroamLogic.validateWeaponGrant(weaponId, ammo)
    if not ok then
        notify(player, "Arma invalida.", 230, 80, 80)
        return
    end
    giveWeapon(player, wOrErr.id, wOrErr.ammo, true)
    coreSaveProfile(player)
    notify(player, string.format("Equipou %s (%d municao).", wOrErr.name, wOrErr.ammo))
end

local function handleTeleportPreset(presetId)
    local player = validateRemote("teleportPreset")
    if not player then
        return
    end
    local loc = type(presetId) == "string" and GtasaFreeroamData.TELEPORTS_BY_ID[presetId] or nil
    if not loc then
        notify(player, "Destino de teleporte invalido.", 230, 80, 80)
        return
    end
    teleportPlayerSafely(player, loc.x, loc.y, loc.z, 0, 0)
    notify(player, "Teleportado para " .. loc.name .. "!")
end

local function handleTeleportCoords(x, y, z)
    local player = validateRemote("teleportCoords")
    if not player then
        return
    end
    local ok, nx, ny, nz = GtasaFreeroamLogic.validateTeleportCoords(x, y, z)
    if not ok then
        notify(player, "Coordenadas fora dos limites do mapa.", 230, 80, 80)
        return
    end
    teleportPlayerSafely(player, nx, ny, nz, 0, 0)
    notify(player, string.format("Teleportado para (%.0f, %.0f).", nx, ny))
end

local function handleTeleportPlayer(targetName)
    local player = validateRemote("teleportPlayer")
    if not player then
        return
    end
    if type(targetName) ~= "string" or targetName == "" then
        return
    end
    local players = getElementsByType("player")
    local target = nil
    for i = 1, #players do
        if getPlayerName(players[i]) == targetName then
            target = players[i]
            break
        end
    end
    if not isElement(target) or target == player then
        notify(player, "Jogador destino nao encontrado.", 230, 170, 70)
        return
    end
    local tx, ty, tz = getElementPosition(target)
    local tInt = getElementInterior(target) or 0
    local tDim = getElementDimension(target) or 0
    teleportPlayerSafely(player, tx + 2.0, ty + 2.0, tz + 0.5, tInt, tDim)
    notify(player, "Teleportado ate " .. tostring(targetName) .. "!")
end

local function handleSetWanted(stars)
    local player = validateRemote("setWanted")
    if not player then
        return
    end
    local ok, validStars = GtasaFreeroamLogic.validateWantedStars(stars)
    if not ok then
        return
    end
    if isResourceRunning("gtasa_police") and exports and exports.gtasa_police then
        exports.gtasa_police:setWantedLevel(player, validStars, "freeroam_menu")
    else
        setPlayerWantedLevel(player, validStars)
    end
    notify(player, string.format("Nivel de procurado definido para %d estrela(s).", validStars))
end

local function handleSetWeather(weatherId)
    local player = validateRemote("setWeather")
    if not player then
        return
    end
    local ok, wid = GtasaFreeroamLogic.validateWeatherId(weatherId)
    if not ok then
        return
    end
    setWeather(wid)
    outputChatBox(
        string.format("[Sandbox] %s alterou o clima para #%d.", getPlayerName(player) or "Player", wid),
        root,
        120,
        200,
        255
    )
end

local function handleSetTime(hour, minute)
    local player = validateRemote("setTime")
    if not player then
        return
    end
    local ok, h, m = GtasaFreeroamLogic.validateTime(hour, minute)
    if not ok then
        notify(player, "Horario invalido.", 230, 80, 80)
        return
    end
    setTime(h, m)
    outputChatBox(
        string.format("[Sandbox] %s alterou o horario para %02d:%02d.", getPlayerName(player) or "Player", h, m),
        root,
        120,
        200,
        255
    )
end

local function handleSetConfig(key, value)
    local player = validateRemote("setConfig")
    if not player then
        return
    end
    local okKey = GtasaFreeroamLogic.validateConfigKey(key)
    if not okKey then
        notify(player, "Configuracao nao permitida: " .. tostring(key), 230, 80, 80)
        return
    end
    if isResourceRunning("gtasa_core") and exports and exports.gtasa_core then
        local ok, err = exports.gtasa_core:setConfig(key, value)
        if not ok then
            notify(player, "Valor invalido para " .. tostring(key) .. ": " .. tostring(err), 230, 80, 80)
            return
        end
        outputChatBox(
            string.format(
                "[Sandbox] %s ajustou %s = %s.",
                getPlayerName(player) or "Player",
                tostring(key),
                tostring(value)
            ),
            root,
            120,
            220,
            160
        )
        pushStatusToPlayer(player)
    end
end

local function handleSetChaos(kind, value)
    local player = validateRemote("setChaos")
    if not player then
        return
    end

    if kind == "gravity" then
        local ok, g = GtasaFreeroamLogic.validateGravity(value)
        if not ok then
            notify(player, "Gravidade fora do limite (0.001 - 0.05).", 230, 80, 80)
            return
        end
        if type(setGravity) == "function" then
            setGravity(g)
        end
        outputChatBox(
            string.format("[Sandbox] %s alterou a gravidade para %.3f.", getPlayerName(player) or "Player", g),
            root,
            240,
            190,
            90
        )
    elseif kind == "game_speed" then
        local ok, spd = GtasaFreeroamLogic.validateGameSpeed(value)
        if not ok then
            notify(player, "Velocidade fora do limite (0.25x - 3.0x).", 230, 80, 80)
            return
        end
        if type(setGameSpeed) == "function" then
            setGameSpeed(spd)
        end
        outputChatBox(
            string.format(
                "[Sandbox] %s alterou a velocidade do jogo para %.2fx.",
                getPlayerName(player) or "Player",
                spd
            ),
            root,
            240,
            190,
            90
        )
    elseif kind == "godmode" then
        local enabled = (value == true)
        setElementData(player, "gtasa:godmode", enabled)
        if enabled then
            setElementHealth(player, 100)
        end
        notify(player, enabled and "Modo Imortal (Godmode) ATIVADO!" or "Modo Imortal DESATIVADO.")
    end

    pushStatusToPlayer(player)
end

local function handleRequestStatus()
    local player = validateRemote("requestStatus")
    if not player then
        return
    end
    pushStatusToPlayer(player)
end

local function handlePlayerJoin()
    outputChatBox(
        "[Sandbox] Pressione F1 (ou /menu) para abrir o ModMenu | M para Mapa Interativo | F11 para Radar.",
        source,
        110,
        220,
        255
    )
end

local function handlePlayerQuit()
    local player = source
    rateLimiter.clearPlayer(player)
    local list = vehicleTracker.popAllForPlayer(player)
    for i = 1, #list do
        if isElement(list[i]) then
            destroyElement(list[i])
        end
    end
end

local function handleElementDestroy()
    if source and getElementType(source) == "vehicle" then
        vehicleTracker.removeVehicle(source)
    end
end

local function handleResourceStop()
    local all = vehicleTracker.popAll()
    for i = 1, #all do
        if isElement(all[i]) then
            destroyElement(all[i])
        end
    end
end

addEventHandler("gtasa:fr:spawnVehicle", root, handleSpawnVehicle)
addEventHandler("gtasa:fr:vehicleAction", root, handleVehicleAction)
addEventHandler("gtasa:fr:setSkin", root, handleSetSkin)
addEventHandler("gtasa:fr:cjClothes", root, handleCjClothes)
addEventHandler("gtasa:fr:playerAction", root, handlePlayerAction)
addEventHandler("gtasa:fr:giveWeapon", root, handleGiveWeapon)
addEventHandler("gtasa:fr:teleportPreset", root, handleTeleportPreset)
addEventHandler("gtasa:fr:teleportCoords", root, handleTeleportCoords)
addEventHandler("gtasa:fr:teleportPlayer", root, handleTeleportPlayer)
addEventHandler("gtasa:fr:setWanted", root, handleSetWanted)
addEventHandler("gtasa:fr:setWeather", root, handleSetWeather)
addEventHandler("gtasa:fr:setTime", root, handleSetTime)
addEventHandler("gtasa:fr:setConfig", root, handleSetConfig)
addEventHandler("gtasa:fr:setChaos", root, handleSetChaos)
addEventHandler("gtasa:fr:requestStatus", root, handleRequestStatus)

addEventHandler("onPlayerJoin", root, handlePlayerJoin)
addEventHandler("onPlayerQuit", root, handlePlayerQuit)
addEventHandler("onElementDestroy", root, handleElementDestroy)
addEventHandler("onResourceStop", resourceRoot, handleResourceStop)
