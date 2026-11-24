-- Strict Lua 5.1.5 MTA:SA 1.6.0 API Mock Harness
local M = {}

local WEAPON_SLOTS = {
    [0] = 0, [1] = 1, [2] = 1, [3] = 1, [4] = 1, [5] = 1, [6] = 1, [7] = 1, [8] = 1, [9] = 1,
    [10] = 10, [11] = 10, [12] = 10, [14] = 10, [15] = 10,
    [16] = 8, [17] = 8, [18] = 8, [39] = 8,
    [22] = 2, [23] = 2, [24] = 2,
    [25] = 3, [26] = 3, [27] = 3,
    [28] = 4, [29] = 4, [32] = 4,
    [30] = 5, [31] = 5,
    [33] = 6, [34] = 6,
    [35] = 7, [36] = 7, [37] = 7, [38] = 7,
    [40] = 12,
    [41] = 9, [42] = 9, [43] = 9,
    [44] = 11, [45] = 11, [46] = 11,
}

local ADMIN_GROUPS = {
    Admin = true,
    SuperModerator = true,
    Console = true,
}

local state

local function trim(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function normalizeSql(sql)
    local s = string.gsub(sql, "%s+", " ")
    return trim(s)
end

local function splitCommaList(str)
    local items = {}
    local start = 1
    local len = string.len(str)
    local depth = 0
    for i = 1, len do
        local ch = string.sub(str, i, i)
        if ch == "(" then
            depth = depth + 1
        elseif ch == ")" then
            depth = depth - 1
        elseif ch == "," and depth == 0 then
            table.insert(items, trim(string.sub(str, start, i - 1)))
            start = i + 1
        end
    end
    if start <= len then
        table.insert(items, trim(string.sub(str, start, len)))
    end
    return items
end

local function cloneRow(row)
    local copy = {}
    for k, v in pairs(row) do
        copy[k] = v
    end
    return copy
end

local handleSet = setmetatable({}, { __mode = "k" })

local function registerHandle(obj)
    if type(obj) == "table" then
        handleSet[obj] = true
    end
    return obj
end

local function newElement(elemType, id, parent)
    if parent == nil then
        parent = state.dynamicRoot or state.resourceRoot or state.root
    end
    state.nextElementId = state.nextElementId + 1
    local elem = {
        _id = state.nextElementId,
        _stringId = id or ("elem_" .. tostring(state.nextElementId)),
        _type = elemType,
        _valid = true,
        _parent = parent,
        _children = {},
        pos = { 0, 0, 0 },
        rot = { 0, 0, 0 },
        vel = { 0, 0, 0 },
        interior = 0,
        dimension = 0,
        health = 100,
        armor = 0,
        model = 0,
        data = {},
        syncer = nil,
        inWater = false,
        dead = false,
    }
    state.elements[elem._id] = elem
    if parent and parent._children then
        parent._children[elem._id] = elem
    end
    return registerHandle(elem)
end

local function isValidElement(elem)
    return type(elem) == "table" and elem._valid == true and state.elements[elem._id] == elem
end

local function isDescendantOf(elem, ancestor)
    if not isValidElement(elem) or not isValidElement(ancestor) then
        return false
    end
    local cur = elem
    while cur do
        if cur == ancestor then
            return true
        end
        cur = cur._parent
    end
    return false
end

local function detachPedFromVehicle(ped)
    if not isValidElement(ped) then
        return false
    end
    local veh = ped.occupiedVehicle
    local seat = ped.occupiedVehicleSeat
    if veh and isValidElement(veh) and seat ~= nil then
        if veh.occupants[seat] == ped then
            veh.occupants[seat] = nil
        end
    end
    ped.occupiedVehicle = nil
    ped.occupiedVehicleSeat = nil
    return veh ~= nil
end

local function copyExportValue(val, visited)
    if type(val) ~= "table" or handleSet[val] then
        return val
    end
    visited = visited or {}
    if visited[val] then
        return visited[val]
    end
    local copy = {}
    visited[val] = copy
    for k, v in pairs(val) do
        copy[copyExportValue(k, visited)] = copyExportValue(v, visited)
    end
    return copy
end

local function packAndCopyReturnValues(...)
    local n = select("#", ...)
    if n == 0 then
        return
    end
    local out = {}
    for i = 1, n do
        local val = select(i, ...)
        out[i] = copyExportValue(val)
    end
    return unpack(out, 1, n)
end

local function makeResourceExportsProxy(resName)
    if state.exportProxies[resName] then
        return state.exportProxies[resName]
    end
    local proxy = {}
    setmetatable(proxy, {
        __index = function(_, fnName)
            return function(...)
                local resExports = state.exportsRegistry[resName]
                local fn = resExports and resExports[fnName]
                if type(fn) ~= "function" then
                    table.insert(state.debugLog, {
                        text = "exports: Call to non-running server resource ("
                            .. tostring(resName)
                            .. ") ["
                            .. tostring(fnName)
                            .. "]",
                        level = 1,
                    })
                    return nil, false
                end
                local args = { ... }
                local argc = select("#", ...)
                local callArgc = math.max(0, argc - 1)
                local copiedArgs = {}
                for i = 2, argc do
                    copiedArgs[i - 1] = copyExportValue(args[i])
                end
                return packAndCopyReturnValues(fn(unpack(copiedArgs, 1, callArgc)))
            end
        end,
    })
    state.exportProxies[resName] = proxy
    return proxy
end

local function buildExportsTable()
    local tbl = {}
    setmetatable(tbl, {
        __index = function(_, resName)
            if type(resName) == "string" then
                return makeResourceExportsProxy(resName)
            end
            return nil
        end,
    })
    return tbl
end

local function initState()
    state = {
        nextElementId = 0,
        nextTimerId = 0,
        tickCount = 0,
        elements = {},
        root = nil,
        resourceRoot = nil,
        dynamicRoot = nil,
        thisResource = registerHandle({ _type = "resource_handle", name = "gtasa_test" }),
        resources = {},
        events = {},
        registeredEvents = {},
        cancelStack = {},
        lastCompletedCancelled = false,
        cancelReason = "",
        clientEvents = {},
        serverEvents = {},
        timers = {},
        commands = {},
        chatLog = {},
        debugLog = {},
        timeHour = 12,
        timeMinute = 0,
        weather = 0,
        weatherNext = 0,
        minuteDuration = 60000,
        gravity = 0.008,
        gameSpeed = 1.0,
        blurLevel = 36,
        openGarages = {},
        settings = {},
        virtualFiles = {},
        dbFailMode = false,
        dbTables = {},
        exportsRegistry = {},
        exportProxies = {},
        exportsTable = nil,
        accountAclGroups = {},
        trafficLightState = 0,
        lineOfSightHandler = nil,
        processLineOfSightHandler = nil,
        modelLodDistances = {},
        clientCameraInterior = 0,
    }

    state.nextElementId = 1
    state.root = {
        _id = 1,
        _stringId = "root",
        _type = "root",
        _valid = true,
        _parent = nil,
        _children = {},
        pos = { 0, 0, 0 },
        rot = { 0, 0, 0 },
        vel = { 0, 0, 0 },
        interior = 0,
        dimension = 0,
        data = {},
    }
    state.elements[1] = registerHandle(state.root)
    state.resourceRoot = newElement("resource", "resourceRoot", state.root)
    state.dynamicRoot = newElement("map", "dynamic", state.resourceRoot)
    state.exportsTable = buildExportsTable()
end

initState()

-- API Functions (MTA:SA 1.6.0)
local api = {}

function api.getRootElement()
    return state.root
end

function api.getResourceRootElement(res)
    if res == nil or res == state.thisResource then
        return state.resourceRoot
    end
    return state.resourceRoot
end

function api.getThisResource()
    return state.thisResource
end

function api.getResourceFromName(name)
    if state.exportsRegistry[name] or state.resources[name] then
        if not state.resources[name] then
            state.resources[name] = registerHandle({ _type = "resource_handle", name = name })
        end
        return state.resources[name]
    end
    return false
end

function api.getResourceName(res)
    if type(res) == "table" and res.name then
        return res.name
    end
    return false
end

function api.createElement(elemType, id)
    if type(elemType) ~= "string" then
        return false
    end
    return newElement(elemType, id)
end

function api.createPed(modelId, x, y, z, rot, _synced)
    local ped = newElement("ped")
    ped.model = modelId or 0
    ped.pos = { x or 0, y or 0, z or 0 }
    ped.rot = { 0, 0, rot or 0 }
    ped.health = 100
    ped.armor = 0
    ped.weapons = {}
    ped.weaponSlot = 0
    ped.cameraRotation = 0
    ped.clothes = {}
    ped.jetpack = false
    ped.occupiedVehicle = nil
    ped.occupiedVehicleSeat = nil
    return ped
end

function api.createVehicle(modelId, x, y, z, rx, ry, rz, numberplate)
    local veh = newElement("vehicle")
    veh.model = modelId or 400
    veh.pos = { x or 0, y or 0, z or 0 }
    veh.rot = { rx or 0, ry or 0, rz or 0 }
    veh.health = 1000
    veh.occupants = {}
    veh.colors = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
    veh.upgrades = {}
    veh.damageProof = false
    veh.plate = numberplate or "GTASA"
    return veh
end

function api.createMarker(x, y, z, markerType, size, r, g, b, a)
    local marker = newElement("marker")
    marker.pos = { x or 0, y or 0, z or 0 }
    marker.markerType = markerType or "checkpoint"
    marker.size = size or 4.0
    marker.color = { r or 0, g or 0, b or 255, a or 255 }
    return marker
end

function api.createBlip(x, y, z, icon, size, r, g, b, a, ordering, visibleDistance)
    local blip = newElement("blip")
    blip.pos = { x or 0, y or 0, z or 0 }
    blip.icon = icon or 0
    blip.size = size or 2
    blip.color = { r or 255, g or 255, b or 255, a or 255 }
    blip.ordering = ordering or 0
    blip.visibleDistance = visibleDistance or 16383
    return blip
end

function api.destroyElement(elem)
    if not isValidElement(elem) or elem == state.root then
        return false
    end
    api.triggerEvent("onElementDestroy", elem)
    if not isValidElement(elem) then
        return false
    end

    if elem._type == "ped" or elem._type == "player" then
        detachPedFromVehicle(elem)
    elseif elem._type == "vehicle" and elem.occupants then
        local seats = {}
        for seat, _ in pairs(elem.occupants) do
            table.insert(seats, seat)
        end
        for i = 1, #seats do
            local occupant = elem.occupants[seats[i]]
            if occupant then
                occupant.occupiedVehicle = nil
                occupant.occupiedVehicleSeat = nil
            end
            elem.occupants[seats[i]] = nil
        end
    end

    if elem._children then
        local children = {}
        for _, child in pairs(elem._children) do
            table.insert(children, child)
        end
        for i = 1, #children do
            api.destroyElement(children[i])
        end
    end

    if elem._parent and elem._parent._children then
        elem._parent._children[elem._id] = nil
    end

    elem._valid = false
    state.elements[elem._id] = nil
    return true
end

function api.isElement(elem)
    return isValidElement(elem)
end

function api.getElementType(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem._type
end

function api.getElementsByType(elemType, startAt)
    local out = {}
    local ids = {}
    for id, elem in pairs(state.elements) do
        if elem._valid and elem._type == elemType then
            if startAt == nil or isDescendantOf(elem, startAt) then
                table.insert(ids, id)
            end
        end
    end
    table.sort(ids)
    for i = 1, #ids do
        table.insert(out, state.elements[ids[i]])
    end
    return out
end

function api.getElementPosition(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.pos[1], elem.pos[2], elem.pos[3]
end

function api.setElementPosition(elem, x, y, z)
    if not isValidElement(elem) then
        return false
    end
    elem.pos = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
    return true
end

function api.getElementRotation(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.rot[1], elem.rot[2], elem.rot[3]
end

function api.setElementRotation(elem, rx, ry, rz)
    if not isValidElement(elem) then
        return false
    end
    if ry == nil and rz == nil then
        elem.rot = { 0, 0, tonumber(rx) or 0 }
    else
        elem.rot = { tonumber(rx) or 0, tonumber(ry) or 0, tonumber(rz) or 0 }
    end
    return true
end

function api.getElementVelocity(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.vel[1], elem.vel[2], elem.vel[3]
end

function api.setElementVelocity(elem, vx, vy, vz)
    if not isValidElement(elem) then
        return false
    end
    elem.vel = { tonumber(vx) or 0, tonumber(vy) or 0, tonumber(vz) or 0 }
    return true
end

function api.getElementAngularVelocity(elem)
    if not isValidElement(elem) then
        return false
    end
    local av = elem.angularVel or { 0, 0, 0 }
    return av[1], av[2], av[3]
end

function api.setElementAngularVelocity(elem, rx, ry, rz)
    if not isValidElement(elem) then
        return false
    end
    elem.angularVel = { tonumber(rx) or 0, tonumber(ry) or 0, tonumber(rz) or 0 }
    return true
end

function api.setElementFrozen(elem, frozenState)
    if not isValidElement(elem) then
        return false
    end
    elem.frozen = (frozenState == true)
    return true
end

function api.isElementFrozen(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.frozen == true
end

function api.setElementCollisionsEnabled(elem, enabled)
    if not isValidElement(elem) then
        return false
    end
    elem.collisionsEnabled = (enabled ~= false)
    return true
end

function api.areElementCollisionsEnabled(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.collisionsEnabled ~= false
end

function api.getElementMatrix(elem)
    if not isValidElement(elem) then
        return false
    end
    local rx = math.rad(elem.rot[1] or 0)
    local ry = math.rad(elem.rot[2] or 0)
    local rz = math.rad(elem.rot[3] or 0)
    local cx, sx = math.cos(rx), math.sin(rx)
    local cy, sy = math.cos(ry), math.sin(ry)
    local cz, sz = math.cos(rz), math.sin(rz)
    local rightX = cy * cz - sx * sy * sz
    local rightY = cy * sz + sx * sy * cz
    local rightZ = -cx * sy
    local fwdX = -cx * sz
    local fwdY = cx * cz
    local fwdZ = sx
    local upX = sy * cz + sx * cy * sz
    local upY = sy * sz - sx * cy * cz
    local upZ = cx * cy
    return {
        { rightX, rightY, rightZ, 0 },
        { fwdX, fwdY, fwdZ, 0 },
        { upX, upY, upZ, 0 },
        { elem.pos[1], elem.pos[2], elem.pos[3], 1 },
    }
end

function api.getPedBonePosition(ped, boneId)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local bId = tonumber(boneId) or 0
    if ped.bonePositions and ped.bonePositions[bId] then
        local bp = ped.bonePositions[bId]
        return bp[1], bp[2], bp[3]
    end
    local zOffset = (bId == 8) and 0.65 or 0.35
    return ped.pos[1], ped.pos[2], ped.pos[3] + zOffset
end

function api.getElementInterior(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.interior
end

function api.setElementInterior(elem, interior, x, y, z)
    if not isValidElement(elem) then
        return false
    end
    elem.interior = tonumber(interior) or 0
    if x ~= nil and y ~= nil and z ~= nil then
        elem.pos = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
    end
    return true
end

function api.getElementDimension(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.dimension
end

function api.setElementDimension(elem, dim)
    if not isValidElement(elem) then
        return false
    end
    elem.dimension = tonumber(dim) or 0
    return true
end

function api.getElementHealth(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.health
end

function api.setElementHealth(elem, health)
    if not isValidElement(elem) then
        return false
    end
    local h = math.max(0, tonumber(health) or 0)
    if elem._type == "ped" or elem._type == "player" then
        local stat24 = (elem.stats and elem.stats[24]) or 569
        local maxHp = 100
        if stat24 > 569 then
            maxHp = math.floor(100 + ((stat24 - 569) / (1000 - 569)) * 100 + 0.5)
        end
        h = math.min(maxHp, h)
        elem.dead = (h <= 0)
    end
    elem.health = h
    return true
end

function api.getPedArmor(ped)
    if not isValidElement(ped) then
        return false
    end
    return ped.armor or 0
end

function api.setPedArmor(ped, armor)
    if not isValidElement(ped) then
        return false
    end
    ped.armor = math.max(0, math.min(100, tonumber(armor) or 0))
    return true
end

function api.getElementModel(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.model
end

function api.setElementModel(elem, model)
    if not isValidElement(elem) then
        return false
    end
    elem.model = tonumber(model) or 0
    return true
end

function api.getProjectileType(elem)
    if not isValidElement(elem) or elem._type ~= "projectile" then
        return false
    end
    if type(elem.projectileType) == "number" then
        return elem.projectileType
    end
    if type(elem.model) == "number" and elem.model > 0 then
        return elem.model
    end
    return false
end

function api.getElementData(elem, key)
    if not isValidElement(elem) then
        return false
    end
    local val = elem.data[key]
    if val == nil then
        return false
    end
    return val
end

function api.setElementData(elem, key, value)
    if not isValidElement(elem) then
        return false
    end
    if value == nil then
        elem.data[key] = nil
    else
        elem.data[key] = value
    end
    return true
end

function api.removeElementData(elem, key)
    if not isValidElement(elem) then
        return false
    end
    local existed = elem.data[key] ~= nil
    elem.data[key] = nil
    return existed
end

function api.getElementSyncer(elem)
    if not isValidElement(elem) then
        return false
    end
    if elem.syncer and isValidElement(elem.syncer) then
        return elem.syncer
    end
    return false
end

function api.setElementSyncer(elem, syncer)
    if not isValidElement(elem) then
        return false
    end
    if syncer == nil or syncer == false then
        elem.syncer = nil
        return true
    end
    if not isValidElement(syncer) then
        return false
    end
    elem.syncer = syncer
    return true
end

function api.isElementSyncer(elem)
    if not isValidElement(elem) then
        return false
    end
    if elem.isLocalSyncer ~= nil then
        return elem.isLocalSyncer == true
    end
    if elem.syncer ~= nil and _G.localPlayer ~= nil then
        return elem.syncer == _G.localPlayer
    end
    return false
end

function api.isElementInWater(elem)
    if not isValidElement(elem) then
        return false
    end
    return elem.inWater == true
end

function api.isPedDead(ped)
    if not isValidElement(ped) then
        return false
    end
    return ped.dead == true or (ped.health or 0) <= 0
end

function api.killPed(ped, killer, killerWeapon, bodypart, stealth)
    if not isValidElement(ped) then
        return false
    end
    ped.health = 0
    ped.dead = true
    if ped._type == "player" then
        api.triggerEvent("onPlayerWasted", ped, 0, killer, killerWeapon, bodypart, stealth == true)
    else
        api.triggerEvent("onPedWasted", ped, 0, killer, killerWeapon, bodypart, stealth == true)
    end
    return true
end

-- Vehicles & Occupants
function api.warpPedIntoVehicle(ped, veh, seat)
    if not isValidElement(ped) or not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    seat = seat or 0
    if veh.occupants[seat] ~= nil and veh.occupants[seat] ~= ped then
        return false
    end
    detachPedFromVehicle(ped)
    veh.occupants[seat] = ped
    ped.occupiedVehicle = veh
    ped.occupiedVehicleSeat = seat
    return true
end

function api.removePedFromVehicle(ped)
    return detachPedFromVehicle(ped)
end

function api.getPedOccupiedVehicle(ped)
    if not isValidElement(ped) then
        return false
    end
    if ped.occupiedVehicle and isValidElement(ped.occupiedVehicle) then
        return ped.occupiedVehicle
    end
    return false
end

function api.getPedOccupiedVehicleSeat(ped)
    if not isValidElement(ped) or not ped.occupiedVehicle then
        return false
    end
    return ped.occupiedVehicleSeat
end

function api.getVehicleOccupants(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local out = {}
    for seat, occupant in pairs(veh.occupants) do
        if isValidElement(occupant) then
            out[seat] = occupant
        end
    end
    return out
end

function api.getVehicleOccupant(veh, seat)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    seat = seat or 0
    local occ = veh.occupants[seat]
    if isValidElement(occ) then
        return occ
    end
    return false
end

function api.fixVehicle(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    veh.health = 1000
    return true
end

function api.setVehicleColor(veh, ...)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local args = { ... }
    local colors = {}
    for i = 1, 12 do
        colors[i] = tonumber(args[i]) or 0
    end
    veh.colors = colors
    return true
end

function api.getVehicleColor(veh, _bRGB)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return unpack(veh.colors, 1, 12)
end

function api.setVehicleDamageProof(veh, proof)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    veh.damageProof = (proof == true)
    return true
end

function api.isVehicleDamageProof(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return veh.damageProof == true
end

function api.addVehicleUpgrade(veh, upgradeId)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local id = tonumber(upgradeId)
    if not id then
        return false
    end
    veh.upgrades = veh.upgrades or {}
    veh.upgrades[math.floor(id)] = true
    return true
end

local UPGRADE_SLOT_NAMES = {
    [0] = "Hood",
    [1] = "Vent",
    [2] = "Spoiler",
    [3] = "Sideskirt",
    [4] = "Front Bullbars",
    [5] = "Rear Bullbars",
    [6] = "Headlights",
    [7] = "Roof",
    [8] = "Nitro",
    [9] = "Hydraulics",
    [10] = "Stereo",
    [11] = "Unknown",
    [12] = "Wheels",
    [13] = "Exhaust",
    [14] = "Front Bumper",
    [15] = "Rear Bumper",
    [16] = "Misc",
}

local UPGRADE_ID_TO_SLOT = {
    [1000] = 2, [1001] = 2, [1002] = 2, [1003] = 2,
    [1004] = 0, [1005] = 0, [1006] = 7, [1007] = 3,
    [1008] = 8, [1009] = 8, [1010] = 8,
    [1011] = 0, [1012] = 0, [1013] = 6, [1014] = 2, [1015] = 2, [1016] = 2, [1017] = 3,
    [1018] = 13, [1019] = 13, [1020] = 13, [1021] = 13, [1022] = 13, [1023] = 2, [1024] = 6,
    [1025] = 12,
    [1073] = 12, [1074] = 12, [1075] = 12, [1076] = 12, [1077] = 12, [1078] = 12,
    [1079] = 12, [1080] = 12, [1081] = 12, [1082] = 12, [1083] = 12, [1084] = 12, [1085] = 12,
    [1086] = 10, [1087] = 9,
    [1096] = 12, [1097] = 12, [1098] = 12,
    [1138] = 2, [1139] = 2, [1140] = 15, [1141] = 15,
    [1146] = 2, [1147] = 2, [1158] = 2, [1162] = 2, [1163] = 2, [1164] = 2,
    [1169] = 14, [1170] = 14,
}

local DEFAULT_COMPATIBLE_UPGRADES = {
    1000, 1001, 1002, 1003,
    1008, 1009, 1010,
    1018, 1019, 1020,
    1025, 1073, 1074, 1075, 1076, 1077, 1078, 1079, 1080, 1081, 1082, 1083, 1084, 1085,
    1086, 1087,
    1096, 1097, 1098,
}

local VEHICLE_MAX_PASSENGERS = {
    [432] = 0,
    [523] = 0,
    [599] = 1,
    [433] = 1,
    [528] = 1,
    [601] = 1,
}

function api.removeVehicleUpgrade(veh, upgradeId)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local id = tonumber(upgradeId)
    if not id then
        return false
    end
    veh.upgrades = veh.upgrades or {}
    local key = math.floor(id)
    local existed = veh.upgrades[key] == true
    veh.upgrades[key] = nil
    return existed
end

function api.getVehicleUpgrades(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local out = {}
    if type(veh.upgrades) == "table" then
        for id, enabled in pairs(veh.upgrades) do
            if enabled then
                table.insert(out, id)
            end
        end
        table.sort(out)
    end
    return out
end

function api.getVehicleUpgradeSlotName(slotOrId)
    local n = tonumber(slotOrId)
    if not n then
        return false
    end
    n = math.floor(n)
    if UPGRADE_SLOT_NAMES[n] then
        return UPGRADE_SLOT_NAMES[n]
    end
    if n >= 1000 and n <= 1193 then
        local slot = UPGRADE_ID_TO_SLOT[n] or 16
        return UPGRADE_SLOT_NAMES[slot] or "Misc"
    end
    return false
end

function api.getVehicleCompatibleUpgrades(veh, slot)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local srcList = type(veh.compatibleUpgrades) == "table"
        and veh.compatibleUpgrades
        or DEFAULT_COMPATIBLE_UPGRADES
    local slotNum = slot ~= nil and tonumber(slot) or nil
    local out = {}
    for i = 1, #srcList do
        local upgId = srcList[i]
        if slotNum == nil or (UPGRADE_ID_TO_SLOT[upgId] or 16) == math.floor(slotNum) then
            table.insert(out, upgId)
        end
    end
    return out
end

function api.setVehicleHeadLightColor(veh, r, g, b)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local nr, ng, nb = tonumber(r), tonumber(g), tonumber(b)
    if not nr or not ng or not nb then
        return false
    end
    veh.headlightColor = {
        math.max(0, math.min(255, math.floor(nr))),
        math.max(0, math.min(255, math.floor(ng))),
        math.max(0, math.min(255, math.floor(nb))),
    }
    return true
end

function api.getVehicleHeadLightColor(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local c = veh.headlightColor or { 255, 255, 255 }
    return c[1], c[2], c[3]
end

function api.setVehiclePaintjob(veh, pj)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local num = tonumber(pj)
    if not num then
        return false
    end
    local val = math.floor(num)
    if val < 0 or val > 3 then
        return false
    end
    veh.paintjob = val
    return true
end

function api.getVehiclePaintjob(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    if type(veh.paintjob) == "number" then
        return veh.paintjob
    end
    return 3
end

function api.setVehiclePlateText(veh, text)
    if not isValidElement(veh) or veh._type ~= "vehicle" or type(text) ~= "string" then
        return false
    end
    veh.plate = string.sub(text, 1, 8)
    return true
end

function api.getVehiclePlateText(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return veh.plate or "GTASA"
end

function api.setVehicleOverrideLights(veh, lightState)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local s = tonumber(lightState)
    if not s then
        return false
    end
    s = math.floor(s)
    if s < 0 or s > 2 then
        return false
    end
    veh.overrideLights = s
    return true
end

function api.getVehicleOverrideLights(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return veh.overrideLights or 0
end

function api.setVehicleEngineState(veh, engineState)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    veh.engineState = (engineState == true)
    return true
end

function api.getVehicleEngineState(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return veh.engineState ~= false
end

function api.setVehicleLocked(veh, locked)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    veh.locked = (locked == true)
    return true
end

function api.isVehicleLocked(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return veh.locked == true
end

function api.isVehicleBlown(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    return veh.blown == true or (veh.health or 1000) <= 0
end

function api.setVehicleTurretPosition(veh, rx, ry)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    veh.turretPos = { tonumber(rx) or 0, tonumber(ry) or 0 }
    return true
end

function api.getVehicleTurretPosition(veh)
    if not isValidElement(veh) or veh._type ~= "vehicle" then
        return false
    end
    local tp = veh.turretPos or { 0, 0 }
    return tp[1], tp[2]
end

function api.getVehicleMaxPassengers(vehOrModel)
    local model
    if type(vehOrModel) == "number" then
        model = math.floor(vehOrModel)
    elseif isValidElement(vehOrModel) and vehOrModel._type == "vehicle" then
        model = vehOrModel.model
    else
        return false
    end
    if VEHICLE_MAX_PASSENGERS[model] ~= nil then
        return VEHICLE_MAX_PASSENGERS[model]
    end
    return 3
end

function api.setPedCameraRotation(ped, rot)
    if not isValidElement(ped) then
        return false
    end
    ped.cameraRotation = tonumber(rot) or 0
    return true
end

function api.getPedCameraRotation(ped)
    if not isValidElement(ped) then
        return false
    end
    return ped.cameraRotation or 0
end

function api.setGarageOpen(garageId, open)
    local id = tonumber(garageId)
    if not id then
        return false
    end
    state.openGarages[math.floor(id)] = (open == true)
    return true
end

function api.isGarageOpen(garageId)
    local id = tonumber(garageId)
    if not id then
        return false
    end
    return state.openGarages[math.floor(id)] == true
end

function api.getClothesByTypeIndex(clothesType, index)
    local cType = tonumber(clothesType)
    local idx = tonumber(index)
    if not cType or not idx then
        return false, false
    end
    cType = math.floor(cType)
    idx = math.floor(idx)
    if cType < 0 or cType > 17 or idx < 0 or idx > 67 then
        return false, false
    end
    return string.format("tex_%d_%d", cType, idx), string.format("mod_%d_%d", cType, idx)
end

function api.addPedClothes(ped, tex, mod, clothesType)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local cType = tonumber(clothesType)
    if not cType or type(tex) ~= "string" or type(mod) ~= "string" then
        return false
    end
    ped.clothes = ped.clothes or {}
    ped.clothes[math.floor(cType)] = { tex = tex, mod = mod }
    return true
end

function api.removePedClothes(ped, clothesType)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local cType = tonumber(clothesType)
    if not cType then
        return false
    end
    ped.clothes = ped.clothes or {}
    local existed = ped.clothes[math.floor(cType)] ~= nil
    ped.clothes[math.floor(cType)] = nil
    return existed
end

function api.getPedClothes(ped, clothesType)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false, false
    end
    local cType = tonumber(clothesType)
    if not cType or not ped.clothes then
        return false, false
    end
    local entry = ped.clothes[math.floor(cType)]
    if not entry then
        return false, false
    end
    return entry.tex, entry.mod
end

function api.givePedJetPack(ped)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    ped.jetpack = true
    return true
end

function api.removePedJetPack(ped)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    ped.jetpack = false
    return true
end

function api.doesPedHaveJetPack(ped)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    return ped.jetpack == true
end

function api.setPedWearingJetpack(ped, stateVal)
    if stateVal then
        return api.givePedJetPack(ped)
    end
    return api.removePedJetPack(ped)
end

function api.isPedWearingJetpack(ped)
    return api.doesPedHaveJetPack(ped)
end

function api.setGravity(val)
    local num = tonumber(val)
    if not num then
        return false
    end
    state.gravity = num
    return true
end

function api.getGravity()
    return state.gravity
end

function api.setGameSpeed(val)
    local num = tonumber(val)
    if not num then
        return false
    end
    state.gameSpeed = num
    return true
end

function api.getGameSpeed()
    return state.gameSpeed
end

function api.setBlurLevel(level)
    local num = tonumber(level)
    if not num then
        return false
    end
    local v = math.floor(num)
    if v < 0 or v > 255 then
        return false
    end
    state.blurLevel = v
    return true
end

function api.getBlurLevel()
    return state.blurLevel
end

-- Players, Money, Wanted, Weapons
function api.getPlayerName(player)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    return player.name
end

function api.getPlayerSerial(player)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    return player.serial
end

function api.getPlayerMoney(player)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    return player.money
end

local MIN_MONEY = -99999999
local MAX_MONEY = 99999999

local function clampMoney(val)
    return math.max(MIN_MONEY, math.min(MAX_MONEY, val))
end

function api.setPlayerMoney(player, amount)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    local num = tonumber(amount)
    if not num then
        return false
    end
    player.money = clampMoney(math.floor(num))
    return true
end

function api.givePlayerMoney(player, amount)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    local num = tonumber(amount)
    if not num then
        return false
    end
    local delta = math.floor(num)
    player.money = clampMoney(player.money + delta)
    return true
end

function api.takePlayerMoney(player, amount)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    local num = tonumber(amount)
    if not num then
        return false
    end
    local delta = math.floor(num)
    player.money = clampMoney(player.money - delta)
    return true
end

function api.getPlayerWantedLevel(player)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    return player.wantedLevel
end

function api.setPlayerWantedLevel(player, level)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    local num = tonumber(level)
    if not num then
        return false
    end
    local lvl = math.floor(num)
    if lvl < 0 or lvl > 6 then
        return false
    end
    player.wantedLevel = lvl
    return true
end

function api.giveWeapon(ped, weaponId, ammo, setAsCurrent)
    if not isValidElement(ped) then
        return false
    end
    weaponId = tonumber(weaponId)
    if not weaponId then
        return false
    end
    ammo = tonumber(ammo) or 30
    local slot = WEAPON_SLOTS[weaponId] or 2
    local existing = ped.weapons[slot]
    if existing and existing.id == weaponId then
        existing.ammo = existing.ammo + ammo
    else
        ped.weapons[slot] = { id = weaponId, ammo = ammo }
    end
    if setAsCurrent == true then
        ped.weaponSlot = slot
    end
    return true
end

function api.takeWeapon(ped, weaponId, ammo)
    if not isValidElement(ped) then
        return false
    end
    local slot = WEAPON_SLOTS[weaponId]
    if not slot or not ped.weapons[slot] or ped.weapons[slot].id ~= weaponId then
        return false
    end
    if ammo == nil then
        ped.weapons[slot] = nil
    else
        local rem = ped.weapons[slot].ammo - (tonumber(ammo) or 0)
        if rem <= 0 then
            ped.weapons[slot] = nil
        else
            ped.weapons[slot].ammo = rem
        end
    end
    return true
end

function api.takeAllWeapons(ped)
    if not isValidElement(ped) then
        return false
    end
    ped.weapons = {}
    ped.weaponSlot = 0
    return true
end

function api.getPedWeapon(ped, slot)
    if not isValidElement(ped) then
        return false
    end
    slot = slot or ped.weaponSlot or 0
    local entry = ped.weapons[slot]
    return entry and entry.id or 0
end

function api.getPedTotalAmmo(ped, slot)
    if not isValidElement(ped) then
        return false
    end
    slot = slot or ped.weaponSlot or 0
    local entry = ped.weapons[slot]
    return entry and entry.ammo or 0
end

function api.getPedWeaponSlot(ped)
    if not isValidElement(ped) then
        return false
    end
    return ped.weaponSlot or 0
end

function api.setPedWeaponSlot(ped, slot)
    if not isValidElement(ped) then
        return false
    end
    ped.weaponSlot = tonumber(slot) or 0
    return true
end

function api.spawnPlayer(player, x, y, z, rotation, skinId, interior, dimension)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    player.pos = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
    player.rot = { 0, 0, tonumber(rotation) or 0 }
    if skinId ~= nil then
        player.model = tonumber(skinId) or 0
    end
    if interior ~= nil then
        player.interior = tonumber(interior) or 0
    end
    if dimension ~= nil then
        player.dimension = tonumber(dimension) or 0
    end
    player.health = 100
    player.dead = false
    return true
end

function api.fadeCamera(player, _fadeIn, _timeToFade)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    return true
end

function api.setCameraTarget(player, target)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    player.cameraTarget = target
    return true
end

function api.setPedAnimation(
    ped,
    block,
    anim,
    time,
    loop,
    updatePosition,
    interruptable,
    freezeLastFrame,
    blendTime,
    retainPedState
)
    if not isValidElement(ped) then
        return false
    end
    if block == false or block == nil then
        ped.animation = nil
    else
        ped.animation = {
            block = block,
            anim = anim,
            time = (time == nil) and -1 or time,
            loop = (loop == nil) and true or (loop == true),
            updatePosition = (updatePosition == nil) and true or (updatePosition == true),
            interruptable = (interruptable == nil) and true or (interruptable == true),
            freezeLastFrame = (freezeLastFrame == nil) and true or (freezeLastFrame == true),
            blendTime = (blendTime == nil) and 250 or blendTime,
            retainPedState = (retainPedState == nil) and false or (retainPedState == true),
        }
    end
    return true
end

function api.setPedDoingGangDriveby(ped, stateVal)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local active = (stateVal == true)
    ped.gangDriveby = active
    ped.doingGangDriveby = active
    return true
end

function api.isPedDoingGangDriveby(ped)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    return ped.gangDriveby == true or ped.doingGangDriveby == true
end

function api.setPedControlState(ped, ctrl, stateVal)
    if not isValidElement(ped) or type(ctrl) ~= "string" then
        return false
    end
    ped.controls = ped.controls or {}
    ped.controls[ctrl] = (stateVal == true)
    return true
end

function api.getPedControlState(ped, ctrl)
    if not isValidElement(ped) or type(ctrl) ~= "string" then
        return false
    end
    return (ped.controls and ped.controls[ctrl]) == true
end

function api.setPedAnalogControlState(ped, ctrl, val)
    if not isValidElement(ped) or type(ctrl) ~= "string" then
        return false
    end
    ped.analogControls = ped.analogControls or {}
    ped.analogControls[ctrl] = math.max(0, math.min(1, tonumber(val) or 0))
    return true
end

function api.getPedAnalogControlState(ped, ctrl)
    if not isValidElement(ped) or type(ctrl) ~= "string" then
        return false
    end
    return (ped.analogControls and ped.analogControls[ctrl]) or 0
end

function api.setPedAimTarget(ped, x, y, z)
    if not isValidElement(ped) then
        return false
    end
    ped.aimTarget = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
    return true
end

function api.setPedGravity(ped, g)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local num = tonumber(g)
    if not num then
        return false
    end
    ped.gravity = num
    return true
end

function api.getPedGravity(ped)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    if type(ped.gravity) == "number" then
        return ped.gravity
    end
    return 0.008
end

function api.setPedStat(ped, statId, value)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local id = tonumber(statId)
    local val = tonumber(value)
    if not id or not val then
        return false
    end
    id = math.floor(id)
    if id < 0 or id > 350 then
        return false
    end
    ped.stats = ped.stats or {}
    ped.stats[id] = math.max(0, math.min(1000, math.floor(val)))
    return true
end

function api.getPedStat(ped, statId)
    if not isValidElement(ped) or (ped._type ~= "ped" and ped._type ~= "player") then
        return false
    end
    local id = tonumber(statId)
    if not id then
        return false
    end
    id = math.floor(id)
    if ped.stats and ped.stats[id] ~= nil then
        return ped.stats[id]
    end
    if id == 24 then
        return 569
    end
    return 0
end

function api.isLineOfSightClear(...)
    if type(state.lineOfSightHandler) == "function" then
        return state.lineOfSightHandler(...)
    end
    return true
end

function api.processLineOfSight(...)
    local argc = select("#", ...)
    if argc >= 14 then
        local shootThrough = select(14, ...)
        if shootThrough ~= nil and type(shootThrough) ~= "boolean" then
            return false
        end
    end
    if type(state.processLineOfSightHandler) == "function" then
        return state.processLineOfSightHandler(...)
    end
    return false
end

function api.getTrafficLightState()
    return state.trafficLightState or 0
end

function api.setTrafficLightState(tlState)
    local s = tonumber(tlState)
    if not s then
        return false
    end
    state.trafficLightState = math.floor(s)
    return true
end

function api.playSFX3D(container, bank, sound, x, y, z, looped)
    if type(container) ~= "string" then
        return false
    end
    local snd = newElement("sound")
    snd.container = container
    snd.bank = tonumber(bank) or 0
    snd.sound = tonumber(sound) or 0
    snd.pos = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
    snd.looped = (looped == true)
    snd.maxDistance = 20
    snd.volume = 1.0
    return snd
end

function api.setSoundMaxDistance(snd, dist)
    if not isValidElement(snd) or snd._type ~= "sound" then
        return false
    end
    local d = tonumber(dist)
    if not d then
        return false
    end
    snd.maxDistance = d
    return true
end

function api.getSoundMaxDistance(snd)
    if not isValidElement(snd) or snd._type ~= "sound" then
        return false
    end
    return snd.maxDistance or 20
end

function api.setSoundVolume(snd, vol)
    if not isValidElement(snd) or snd._type ~= "sound" then
        return false
    end
    local v = tonumber(vol)
    if not v then
        return false
    end
    snd.volume = v
    return true
end

function api.getSoundVolume(snd)
    if not isValidElement(snd) or snd._type ~= "sound" then
        return false
    end
    return snd.volume or 1.0
end

function api.engineSetModelLODDistance(model, dist)
    local m = tonumber(model)
    local d = tonumber(dist)
    if not m or not d then
        return false
    end
    state.modelLodDistances = state.modelLodDistances or {}
    state.modelLodDistances[math.floor(m)] = d
    return true
end

function api.setCameraInterior(playerOrInt, interior)
    if isValidElement(playerOrInt) and playerOrInt._type == "player" then
        playerOrInt.cameraInterior = tonumber(interior) or 0
        return true
    elseif type(playerOrInt) == "number" then
        state.clientCameraInterior = math.floor(playerOrInt)
        if isValidElement(_G.localPlayer) then
            _G.localPlayer.cameraInterior = state.clientCameraInterior
        end
        return true
    end
    return false
end

function api.getCameraInterior(player)
    if isValidElement(player) and player._type == "player" then
        return player.cameraInterior or 0
    elseif player == nil then
        if isValidElement(_G.localPlayer) then
            return _G.localPlayer.cameraInterior or 0
        end
        return state.clientCameraInterior or 0
    end
    return false
end

-- Accounts & ACL
function api.getPlayerAccount(player)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    return registerHandle(player.account)
end

function api.getAccountName(account)
    if type(account) ~= "table" then
        return false
    end
    return account.name
end

function api.isGuestAccount(account)
    if type(account) ~= "table" then
        return true
    end
    return account._isGuest == true
end

function api.aclGetGroup(groupName)
    if type(groupName) ~= "string" then
        return false
    end
    return registerHandle({ _type = "aclgroup", name = groupName })
end

function api.isObjectInACLGroup(objectName, group)
    if type(objectName) ~= "string" or type(group) ~= "table" or group._type ~= "aclgroup" then
        return false
    end
    local accName = string.match(objectName, "^user%.(.+)$")
    if not accName then
        return false
    end
    local groups = state.accountAclGroups[accName]
    if groups and groups[group.name] == true then
        return true
    end
    return false
end

function api.hasObjectPermissionTo(theObject, _theAction, defaultPermission)
    if defaultPermission == nil then
        defaultPermission = true
    end
    if isValidElement(theObject) and theObject._type == "player" then
        for grp, allowed in pairs(theObject.aclGroups) do
            if allowed and ADMIN_GROUPS[grp] then
                return true
            end
        end
        if theObject.account and not theObject.account._isGuest then
            local accGroups = state.accountAclGroups[theObject.account.name]
            if accGroups then
                for grp, allowed in pairs(accGroups) do
                    if allowed and ADMIN_GROUPS[grp] then
                        return true
                    end
                end
            end
        end
        return defaultPermission == true
    elseif type(theObject) == "string" then
        local accName = string.match(theObject, "^user%.(.+)$")
        if accName and state.accountAclGroups[accName] then
            for grp, allowed in pairs(state.accountAclGroups[accName]) do
                if allowed and ADMIN_GROUPS[grp] then
                    return true
                end
            end
        end
    end
    return defaultPermission == true
end

-- Events
function api.addEvent(eventName, allowRemoteTrigger)
    if type(eventName) ~= "string" then
        return false
    end
    state.registeredEvents[eventName] = { allowRemote = allowRemoteTrigger == true }
    return true
end

function api.addEventHandler(eventName, attachedTo, handlerFn, getPropagated)
    if type(eventName) ~= "string" or type(handlerFn) ~= "function" then
        return false
    end
    attachedTo = attachedTo or state.root
    if not isValidElement(attachedTo) then
        return false
    end
    state.events[eventName] = state.events[eventName] or {}
    table.insert(state.events[eventName], {
        attachedTo = attachedTo,
        fn = handlerFn,
        getPropagated = getPropagated ~= false,
        removed = false,
    })
    return true
end

function api.removeEventHandler(eventName, attachedTo, handlerFn)
    local list = state.events[eventName]
    if not list then
        return false
    end
    for i = #list, 1, -1 do
        local entry = list[i]
        if entry.attachedTo == attachedTo and entry.fn == handlerFn then
            entry.removed = true
            table.remove(list, i)
            return true
        end
    end
    return false
end

function api.cancelEvent(cancel, reason)
    local shouldCancel = (cancel == nil) or (cancel == true)
    local top = state.cancelStack[#state.cancelStack]
    if top then
        top.cancelled = shouldCancel
        if type(reason) == "string" then
            top.reason = reason
        elseif not shouldCancel then
            top.reason = ""
        end
    else
        state.lastCompletedCancelled = shouldCancel
    end
    if type(reason) == "string" then
        state.cancelReason = reason
    elseif not shouldCancel then
        state.cancelReason = ""
    end
    return true
end

function api.wasEventCancelled()
    local top = state.cancelStack[#state.cancelStack]
    if top then
        return top.cancelled == true
    end
    return state.lastCompletedCancelled == true
end

local function dispatchEvent(evtName, baseElement, clientPlayer, ...)
    if type(evtName) ~= "string" or not isValidElement(baseElement) then
        return false
    end
    local list = state.events[evtName]
    local prevSource = _G.source
    local prevClient = _G.client
    local prevEventName = _G.eventName
    local prevThis = _G.this

    local frame = { cancelled = false, reason = "" }
    table.insert(state.cancelStack, frame)

    _G.source = baseElement
    _G.client = clientPlayer
    _G.eventName = evtName

    local args = { ... }
    local argc = select("#", ...)

    if list then
        local snapshot = {}
        for i = 1, #list do
            snapshot[i] = list[i]
        end
        for i = 1, #snapshot do
            local entry = snapshot[i]
            if not entry.removed and isValidElement(entry.attachedTo) then
                local match = (entry.attachedTo == baseElement)
                    or (
                        entry.getPropagated
                        and (
                            isDescendantOf(baseElement, entry.attachedTo)
                            or isDescendantOf(entry.attachedTo, baseElement)
                        )
                    )
                if match then
                    _G.source = baseElement
                    _G.client = clientPlayer
                    _G.eventName = evtName
                    _G.this = entry.attachedTo
                    local hOk, hErr = pcall(entry.fn, unpack(args, 1, argc))
                    if not hOk then
                        api.outputDebugString(
                            "Event handler error (" .. tostring(evtName) .. "): " .. tostring(hErr),
                            1
                        )
                    end
                end
            end
        end
    end

    local currentCancelled = (frame.cancelled == true)
    table.remove(state.cancelStack)
    state.lastCompletedCancelled = currentCancelled

    _G.source = prevSource
    _G.client = prevClient
    _G.eventName = prevEventName
    _G.this = prevThis

    return not currentCancelled
end

function api.triggerEvent(eventName, baseElement, ...)
    return dispatchEvent(eventName, baseElement, nil, ...)
end

function api.triggerClientEvent(...)
    local argc = select("#", ...)
    local args = { ... }
    local sendTo, eventName, sourceElem, argStart
    if type(args[1]) == "string" then
        sendTo = state.root
        eventName = args[1]
        sourceElem = args[2]
        argStart = 3
    else
        sendTo = args[1]
        eventName = args[2]
        sourceElem = args[3]
        argStart = 4
    end

    local payloadN = math.max(0, argc - argStart + 1)
    local payload = {}
    for i = argStart, argc do
        payload[i - argStart + 1] = args[i]
    end
    setmetatable(payload, { __index = { n = payloadN } })

    table.insert(state.clientEvents, {
        target = sendTo,
        name = eventName,
        source = sourceElem,
        args = payload,
        n = payloadN,
    })
    return true
end

local function triggerServerEventInternal(clientPlayer, eventName, sourceElement, ...)
    if type(eventName) ~= "string" or not isValidElement(sourceElement) then
        return false
    end
    local reg = state.registeredEvents[eventName]
    if not reg or reg.allowRemote ~= true then
        api.outputDebugString(
            "triggerServerEvent: event '" .. tostring(eventName) .. "' is not added or not remotely triggerable",
            1
        )
        return false
    end
    local srvArgc = select("#", ...)
    local srvArgs = {}
    for i = 1, srvArgc do
        srvArgs[i] = select(i, ...)
    end
    setmetatable(srvArgs, { __index = { n = srvArgc } })

    table.insert(state.serverEvents, {
        client = clientPlayer,
        name = eventName,
        source = sourceElement,
        args = srvArgs,
        n = srvArgc,
    })
    return dispatchEvent(eventName, sourceElement, clientPlayer, ...)
end

function api.triggerServerEvent(...)
    local first = select(1, ...)
    if type(first) == "string" then
        local eventName = first
        local sourceElement = select(2, ...)
        local clientPlayer = nil
        if isValidElement(sourceElement) and sourceElement._type == "player" then
            clientPlayer = sourceElement
        end
        local argc = select("#", ...)
        local fwd = {}
        local fwdN = math.max(0, argc - 2)
        for i = 3, argc do
            fwd[i - 2] = select(i, ...)
        end
        return triggerServerEventInternal(clientPlayer, eventName, sourceElement, unpack(fwd, 1, fwdN))
    end
    return triggerServerEventInternal(...)
end

-- Timers & Time
function api.getTickCount()
    return state.tickCount
end

function api.setTimer(fn, intervalMs, timesToExecute, ...)
    if type(fn) ~= "function" then
        return false
    end
    intervalMs = math.max(1, tonumber(intervalMs) or 50)
    if timesToExecute == nil then
        timesToExecute = 1
    end
    timesToExecute = math.max(0, math.floor(tonumber(timesToExecute) or 1))

    state.nextTimerId = state.nextTimerId + 1
    local timer = {
        _id = state.nextTimerId,
        fn = fn,
        interval = intervalMs,
        remaining = timesToExecute,
        infinite = (timesToExecute == 0),
        nextRun = state.tickCount + intervalMs,
        args = { ... },
        argc = select("#", ...),
        alive = true,
    }
    state.timers[timer._id] = timer
    return registerHandle(timer)
end

function api.killTimer(timer)
    if type(timer) ~= "table" or timer.alive ~= true then
        return false
    end
    timer.alive = false
    state.timers[timer._id] = nil
    return true
end

function api.isTimer(timer)
    return type(timer) == "table" and timer.alive == true
end

-- Commands & Output
function api.addCommandHandler(cmd, handlerFn, restricted, caseSensitive)
    if type(cmd) ~= "string" or type(handlerFn) ~= "function" then
        return false
    end
    local isCaseSensitive = (caseSensitive ~= false)
    local key = string.lower(cmd)
    state.commands[key] = state.commands[key] or {}
    table.insert(state.commands[key], {
        cmd = cmd,
        fn = handlerFn,
        restricted = restricted == true,
        caseSensitive = isCaseSensitive,
    })
    return true
end

function api.removeCommandHandler(cmd, handlerFn)
    if type(cmd) ~= "string" then
        return false
    end
    local key = string.lower(cmd)
    local list = state.commands[key]
    if not list then
        return false
    end
    local removed = false
    for i = #list, 1, -1 do
        local entry = list[i]
        if (not entry.caseSensitive or entry.cmd == cmd) and (handlerFn == nil or entry.fn == handlerFn) then
            table.remove(list, i)
            removed = true
        end
    end
    return removed
end

function api.outputChatBox(text, visibleTo, r, g, b)
    table.insert(state.chatLog, {
        text = tostring(text),
        visibleTo = visibleTo or state.root,
        r = r or 231,
        g = g or 217,
        b = b or 176,
    })
    return true
end

function api.outputDebugString(text, level, r, g, b)
    table.insert(state.debugLog, {
        text = tostring(text),
        level = level or 3,
        r = r,
        g = g,
        b = b,
    })
    return true
end

-- World & Settings
function api.setTime(hour, minute)
    state.timeHour = math.floor(tonumber(hour) or 0) % 24
    state.timeMinute = math.floor(tonumber(minute) or 0) % 60
    return true
end

function api.getTime()
    return state.timeHour, state.timeMinute
end

function api.setWeather(weatherId)
    state.weather = tonumber(weatherId) or 0
    return true
end

function api.getWeather()
    return state.weather, state.weatherNext
end

function api.setMinuteDuration(ms)
    state.minuteDuration = math.max(100, tonumber(ms) or 60000)
    return true
end

function api.getMinuteDuration()
    return state.minuteDuration
end

function api.get(settingName)
    if type(settingName) ~= "string" then
        return false
    end
    if state.settings[settingName] ~= nil then
        return state.settings[settingName]
    end
    local stripped = string.gsub(settingName, "^[*@#]+", "")
    if state.settings[stripped] ~= nil then
        return state.settings[stripped]
    end
    return false
end

function api.set(settingName, value)
    if type(settingName) ~= "string" then
        return false
    end
    local stripped = string.gsub(settingName, "^[*@#]+", "")
    state.settings[settingName] = value
    state.settings[stripped] = value
    return true
end

-- Files
function api.fileExists(path)
    if type(path) ~= "string" then
        return false
    end
    if state.virtualFiles[path] ~= nil then
        return true
    end
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

function api.fileOpen(path, readOnly)
    if type(path) ~= "string" then
        return false
    end
    if state.virtualFiles[path] ~= nil then
        return registerHandle({
            _type = "file",
            _virtual = true,
            content = state.virtualFiles[path],
            pos = 1,
            closed = false,
        })
    end
    local mode = readOnly and "rb" or "r+b"
    local fh = io.open(path, mode)
    if not fh then
        return false
    end
    return registerHandle({
        _type = "file",
        _virtual = false,
        fh = fh,
        closed = false,
    })
end

function api.fileGetSize(file)
    if type(file) ~= "table" or file.closed then
        return false
    end
    if file._virtual then
        return string.len(file.content)
    end
    local cur = file.fh:seek()
    local size = file.fh:seek("end")
    file.fh:seek("set", cur)
    return size
end

function api.fileRead(file, count)
    if type(file) ~= "table" or file.closed then
        return false
    end
    count = tonumber(count) or 0
    if file._virtual then
        local len = string.len(file.content)
        if file.pos > len or count <= 0 then
            return ""
        end
        local stop = math.min(len, file.pos + count - 1)
        local chunk = string.sub(file.content, file.pos, stop)
        file.pos = stop + 1
        return chunk
    end
    local data = file.fh:read(count)
    return data or ""
end

function api.fileIsEOF(file)
    if type(file) ~= "table" or file.closed then
        return true
    end
    if file._virtual then
        return file.pos > string.len(file.content)
    end
    local cur = file.fh:seek()
    local size = file.fh:seek("end")
    file.fh:seek("set", cur)
    return cur >= size
end

function api.fileClose(file)
    if type(file) ~= "table" or file.closed then
        return false
    end
    if not file._virtual and file.fh then
        file.fh:close()
    end
    file.closed = true
    return true
end

-- In-Memory SQLite
local function ensureDbTable(name)
    local key = string.lower(name)
    if not state.dbTables[key] then
        state.dbTables[key] = {
            name = key,
            columns = {},
            primaryKey = nil,
            nextRowId = 0,
            rowsByPk = {},
            rowsOrder = {},
        }
    end
    return state.dbTables[key]
end

local function parseSqlValue(rawExpr, params, pIdx, paramCount)
    if type(rawExpr) ~= "string" then
        return false, nil, pIdx
    end
    local expr = trim(rawExpr)
    if expr == "?" then
        pIdx = pIdx + 1
        if pIdx > paramCount then
            return false, nil, pIdx
        end
        return true, params[pIdx], pIdx
    end
    if string.lower(expr) == "null" then
        return true, nil, pIdx
    end
    local quotedInner = string.match(expr, "^'(.*)'$")
    if quotedInner ~= nil then
        local stripped = string.gsub(quotedInner, "''", "")
        if string.find(stripped, "'", 1, true) then
            return false, nil, pIdx
        end
        local unescaped = string.gsub(quotedInner, "''", "'")
        return true, unescaped, pIdx
    end
    if string.match(expr, "^[+-]?%d+%.?%d*$") or string.match(expr, "^[+-]?%.%d+$") then
        local num = tonumber(expr)
        if num ~= nil then
            return true, num, pIdx
        end
    end
    return false, nil, pIdx
end

local function resolveTableColumn(tbl, colName)
    if type(colName) ~= "string" then
        return nil
    end
    local target = string.lower(colName)
    for i = 1, #tbl.columns do
        if string.lower(tbl.columns[i]) == target then
            return tbl.columns[i]
        end
    end
    return nil
end

local function executeSql(sql, params, paramCount)
    local norm = normalizeSql(sql)
    local lower = string.lower(norm)

    -- CREATE TABLE [IF NOT EXISTS] <name> (<cols>)
    local createIfPat = "^[Cc][Rr][Ee][Aa][Tt][Ee]%s+[Tt][Aa][Bb][Ll][Ee]%s+"
        .. "[Ii][Ff]%s+[Nn][Oo][Tt]%s+[Ee][Xx][Ii][Ss][Tt][Ss]%s+([%w_]+)%s*%((.+)%)%s*;?$"
    local createPat = "^[Cc][Rr][Ee][Aa][Tt][Ee]%s+[Tt][Aa][Bb][Ll][Ee]%s+([%w_]+)%s*%((.+)%)%s*;?$"
    local tblName, colsBody = string.match(norm, createIfPat)
    if not tblName then
        tblName, colsBody = string.match(norm, createPat)
    end
    if tblName and colsBody then
        if paramCount ~= 0 then
            return false, nil, 0, 0
        end
        local tbl = ensureDbTable(tblName)
        if #tbl.columns == 0 then
            local defs = splitCommaList(colsBody)
            for i = 1, #defs do
                local def = defs[i]
                local pkCol = string.match(string.lower(def), "^primary%s+key%s*%(([%w_]+)%)")
                if pkCol then
                    tbl.primaryKey = pkCol
                else
                    local colName = string.match(def, "^([%w_]+)")
                    if colName then
                        table.insert(tbl.columns, colName)
                        if string.find(string.lower(def), "primary%s+key") then
                            tbl.primaryKey = colName
                        end
                    end
                end
            end
            if tbl.primaryKey ~= nil then
                tbl.primaryKey = resolveTableColumn(tbl, tbl.primaryKey) or tbl.primaryKey
            end
        end
        return true, {}, 0, 0
    end

    -- PRAGMA table_info(<name>)
    local pragmaPat = "^[Pp][Rr][Aa][Gg][Mm][Aa]%s+[Tt][Aa][Bb][Ll][Ee]_[Ii][Nn][Ff][Oo]%s*%(([%w_]+)%)%s*;?$"
    local pragmaTbl = string.match(norm, pragmaPat)
    if pragmaTbl then
        local tbl = state.dbTables[string.lower(pragmaTbl)]
        if not tbl then
            return true, {}, 0, 0
        end
        local infoRows = {}
        for i = 1, #tbl.columns do
            table.insert(infoRows, { cid = i - 1, name = tbl.columns[i] })
        end
        return true, infoRows, #infoRows, 0
    end

    -- ALTER TABLE <name> ADD COLUMN <col> ...
    local altTbl, altCol = string.match(
        norm,
        "^[Aa][Ll][Tt][Ee][Rr]%s+[Tt][Aa][Bb][Ll][Ee]%s+([%w_]+)%s+[Aa][Dd][Dd]%s+[Cc][Oo][Ll][Uu][Mm][Nn]%s+([%w_]+)"
    )
    if altTbl and altCol then
        local tbl = state.dbTables[string.lower(altTbl)]
        if not tbl then
            return false, nil, 0, 0
        end
        if resolveTableColumn(tbl, altCol) then
            return false, nil, 0, 0
        end
        table.insert(tbl.columns, altCol)
        return true, {}, 0, 0
    end

    -- INSERT [OR REPLACE] INTO <name> (<cols>) VALUES (<vals>)
    local insReplacePat = "^[Ii][Nn][Ss][Ee][Rr][Tt]%s+[Oo][Rr]%s+[Rr][Ee][Pp][Ll][Aa][Cc][Ee]%s+"
        .. "[Ii][Nn][Tt][Oo]%s+([%w_]+)%s*%(([^%)]+)%)%s+[Vv][Aa][Ll][Uu][Ee][Ss]%s*%(([^%)]+)%)%s*;?$"
    local insPat = "^[Ii][Nn][Ss][Ee][Rr][Tt]%s+[Ii][Nn][Tt][Oo]%s+"
        .. "([%w_]+)%s*%(([^%)]+)%)%s+[Vv][Aa][Ll][Uu][Ee][Ss]%s*%(([^%)]+)%)%s*;?$"
    local insTbl, insColsStr, insValsStr = string.match(norm, insReplacePat)
    local isReplace = (insTbl ~= nil)
    if not insTbl then
        insTbl, insColsStr, insValsStr = string.match(norm, insPat)
    end
    if insTbl then
        local tbl = state.dbTables[string.lower(insTbl)]
        if not tbl then
            return false, nil, 0, 0
        end
        local cols = splitCommaList(insColsStr)
        local vals = splitCommaList(insValsStr)
        if #cols == 0 or #cols ~= #vals then
            return false, nil, 0, 0
        end
        local row = {}
        local pIdx = 0
        for i = 1, #cols do
            local col = cols[i]
            if not string.match(col, "^[%w_]+$") then
                return false, nil, 0, 0
            end
            local canonCol = resolveTableColumn(tbl, col)
            if not canonCol then
                return false, nil, 0, 0
            end
            local okVal, parsedVal
            okVal, parsedVal, pIdx = parseSqlValue(vals[i], params, pIdx, paramCount)
            if not okVal then
                return false, nil, 0, 0
            end
            row[canonCol] = parsedVal
        end
        if pIdx ~= paramCount then
            return false, nil, 0, 0
        end

        local pkKey
        local lastInsertId
        if tbl.primaryKey ~= nil then
            local pkVal = row[tbl.primaryKey]
            if pkVal == nil then
                tbl.nextRowId = tbl.nextRowId + 1
                pkKey = "rowid:" .. tostring(tbl.nextRowId)
                lastInsertId = tbl.nextRowId
            else
                pkKey = "pk:" .. tostring(pkVal)
                if tbl.rowsByPk[pkKey] then
                    if isReplace then
                        tbl.nextRowId = tbl.nextRowId + 1
                        tbl.rowsByPk[pkKey] = row
                        lastInsertId = tonumber(pkVal) or tbl.nextRowId
                        return true, {}, 1, lastInsertId
                    else
                        return false, nil, 0, 0
                    end
                end
                tbl.nextRowId = tbl.nextRowId + 1
                lastInsertId = tonumber(pkVal) or tbl.nextRowId
            end
        else
            tbl.nextRowId = tbl.nextRowId + 1
            pkKey = "rowid:" .. tostring(tbl.nextRowId)
            lastInsertId = tbl.nextRowId
        end

        tbl.rowsByPk[pkKey] = row
        table.insert(tbl.rowsOrder, pkKey)
        return true, {}, 1, lastInsertId
    end

    -- UPDATE <name> SET col1 = ?, col2 = ? [WHERE wcol = ?]
    if string.find(lower, "^update%s+") then
        local updTbl, setPart, wherePart = string.match(
            norm,
            "^[Uu][Pp][Dd][Aa][Tt][Ee]%s+([%w_]+)%s+[Ss][Ee][Tt]%s+(.-)%s+[Ww][Hh][Ee][Rr][Ee]%s+(.-)%s*;?$"
        )
        if not updTbl then
            updTbl, setPart = string.match(norm, "^[Uu][Pp][Dd][Aa][Tt][Ee]%s+([%w_]+)%s+[Ss][Ee][Tt]%s+(.-)%s*;?$")
        end
        if not updTbl or not setPart or setPart == "" then
            return false, nil, 0, 0
        end
        local tbl = state.dbTables[string.lower(updTbl)]
        if not tbl then
            return false, nil, 0, 0
        end

        local assignments = splitCommaList(setPart)
        if #assignments == 0 then
            return false, nil, 0, 0
        end
        local setOps = {}
        local pIdx = 0
        for i = 1, #assignments do
            local col, valExpr = string.match(assignments[i], "^([%w_]+)%s*=%s*(.+)$")
            if not col or not valExpr then
                return false, nil, 0, 0
            end
            local canonCol = resolveTableColumn(tbl, col)
            if not canonCol then
                return false, nil, 0, 0
            end
            local okVal, parsedVal
            okVal, parsedVal, pIdx = parseSqlValue(valExpr, params, pIdx, paramCount)
            if not okVal then
                return false, nil, 0, 0
            end
            table.insert(setOps, { col = canonCol, val = parsedVal })
        end

        local whereCol, whereVal
        if wherePart then
            local wExpr
            whereCol, wExpr = string.match(wherePart, "^([%w_]+)%s*=%s*(.+)$")
            if not whereCol or not wExpr then
                return false, nil, 0, 0
            end
            local canonWhereCol = resolveTableColumn(tbl, whereCol)
            if not canonWhereCol then
                return false, nil, 0, 0
            end
            whereCol = canonWhereCol
            local okVal
            okVal, whereVal, pIdx = parseSqlValue(wExpr, params, pIdx, paramCount)
            if not okVal then
                return false, nil, 0, 0
            end
        end

        if pIdx ~= paramCount then
            return false, nil, 0, 0
        end

        local affected = 0
        for i = 1, #tbl.rowsOrder do
            local row = tbl.rowsByPk[tbl.rowsOrder[i]]
            if row and (not whereCol or row[whereCol] == whereVal) then
                affected = affected + 1
                for j = 1, #setOps do
                    row[setOps[j].col] = setOps[j].val
                end
            end
        end
        return true, {}, affected, 0
    end

    -- SELECT <cols> FROM <name> [WHERE wcol = ?]
    if string.find(lower, "^select%s+") then
        local selCols, selTbl, wherePart = string.match(
            norm,
            "^[Ss][Ee][Ll][Ee][Cc][Tt]%s+(.-)%s+[Ff][Rr][Oo][Mm]%s+([%w_]+)%s+[Ww][Hh][Ee][Rr][Ee]%s+(.-)%s*;?$"
        )
        if not selTbl then
            selCols, selTbl = string.match(norm, "^[Ss][Ee][Ll][Ee][Cc][Tt]%s+(.-)%s+[Ff][Rr][Oo][Mm]%s+([%w_]+)%s*;?$")
        end
        if not selTbl or not selCols or trim(selCols) == "" then
            return false, nil, 0, 0
        end
        local tbl = state.dbTables[string.lower(selTbl)]
        if not tbl then
            return false, nil, 0, 0
        end

        local pIdx = 0
        local whereCol, whereVal
        if wherePart then
            local wExpr
            whereCol, wExpr = string.match(wherePart, "^([%w_]+)%s*=%s*(.+)$")
            if not whereCol or not wExpr then
                return false, nil, 0, 0
            end
            local canonWhereCol = resolveTableColumn(tbl, whereCol)
            if not canonWhereCol then
                return false, nil, 0, 0
            end
            whereCol = canonWhereCol
            local okVal
            okVal, whereVal, pIdx = parseSqlValue(wExpr, params, pIdx, paramCount)
            if not okVal then
                return false, nil, 0, 0
            end
        end

        if pIdx ~= paramCount then
            return false, nil, 0, 0
        end

        local wantAll = trim(selCols) == "*"
        local wantedCols = wantAll and nil or splitCommaList(selCols)
        local resolvedCols = {}
        if not wantAll then
            for i = 1, #wantedCols do
                if not string.match(wantedCols[i], "^[%w_]+$") then
                    return false, nil, 0, 0
                end
                local canonCol = resolveTableColumn(tbl, wantedCols[i])
                if not canonCol then
                    return false, nil, 0, 0
                end
                resolvedCols[i] = canonCol
            end
        end
        local result = {}
        for i = 1, #tbl.rowsOrder do
            local row = tbl.rowsByPk[tbl.rowsOrder[i]]
            if row and (not whereCol or row[whereCol] == whereVal) then
                if wantAll then
                    table.insert(result, cloneRow(row))
                else
                    local proj = {}
                    for j = 1, #resolvedCols do
                        local c = resolvedCols[j]
                        proj[c] = row[c]
                    end
                    table.insert(result, proj)
                end
            end
        end
        return true, result, #result, 0
    end

    -- DELETE FROM <name> [WHERE wcol = ?]
    if string.find(lower, "^delete%s+") then
        local delTbl, wherePart = string.match(
            norm,
            "^[Dd][Ee][Ll][Ee][Tt][Ee]%s+[Ff][Rr][Oo][Mm]%s+([%w_]+)%s+[Ww][Hh][Ee][Rr][Ee]%s+(.-)%s*;?$"
        )
        if not delTbl then
            delTbl = string.match(norm, "^[Dd][Ee][Ll][Ee][Tt][Ee]%s+[Ff][Rr][Oo][Mm]%s+([%w_]+)%s*;?$")
        end
        if not delTbl then
            return false, nil, 0, 0
        end
        local tbl = state.dbTables[string.lower(delTbl)]
        if not tbl then
            return false, nil, 0, 0
        end
        local pIdx = 0
        local whereCol, whereVal
        if wherePart then
            local wExpr
            whereCol, wExpr = string.match(wherePart, "^([%w_]+)%s*=%s*(.+)$")
            if not whereCol or not wExpr then
                return false, nil, 0, 0
            end
            local canonWhereCol = resolveTableColumn(tbl, whereCol)
            if not canonWhereCol then
                return false, nil, 0, 0
            end
            whereCol = canonWhereCol
            local okVal
            okVal, whereVal, pIdx = parseSqlValue(wExpr, params, pIdx, paramCount)
            if not okVal then
                return false, nil, 0, 0
            end
        end
        if pIdx ~= paramCount then
            return false, nil, 0, 0
        end
        local affected = 0
        for i = #tbl.rowsOrder, 1, -1 do
            local pkKey = tbl.rowsOrder[i]
            local row = tbl.rowsByPk[pkKey]
            if row and (not whereCol or row[whereCol] == whereVal) then
                affected = affected + 1
                tbl.rowsByPk[pkKey] = nil
                table.remove(tbl.rowsOrder, i)
            end
        end
        return true, {}, affected, 0
    end

    return false, nil, 0, 0
end

function api.dbConnect(dbType, host)
    return registerHandle({
        _type = "dbconn",
        dbType = dbType or "sqlite",
        host = host or ":memory:",
    })
end

function api.dbExec(conn, sql, ...)
    if state.dbFailMode or type(conn) ~= "table" or conn._type ~= "dbconn" or type(sql) ~= "string" then
        return false
    end
    local params = { ... }
    local paramCount = select("#", ...)
    local ok = executeSql(sql, params, paramCount)
    return ok
end

local function invokeDbCallback(cb, cbArgs, qh)
    if type(cbArgs) == "table" then
        local cbArgsN = type(cbArgs.n) == "number" and cbArgs.n or #cbArgs
        for k, _ in pairs(cbArgs) do
            if type(k) == "number" and k > cbArgsN and math.floor(k) == k then
                cbArgsN = k
            end
        end
        cb(qh, unpack(cbArgs, 1, cbArgsN))
    else
        cb(qh)
    end
end

function api.dbQuery(...)
    local args = { ... }
    local argc = select("#", ...)
    local cb, cbArgs, conn, sql, pStart

    if type(args[1]) == "function" then
        cb = args[1]
        if type(args[2]) == "table" and args[2]._type == "dbconn" then
            conn = args[2]
            sql = args[3]
            pStart = 4
        else
            cbArgs = args[2]
            conn = args[3]
            sql = args[4]
            pStart = 5
        end
    else
        conn = args[1]
        sql = args[2]
        pStart = 3
    end

    if type(conn) ~= "table" or conn._type ~= "dbconn" or type(sql) ~= "string" then
        return false
    end

    if state.dbFailMode then
        if cb then
            local failedQh = registerHandle({
                _type = "dbquery",
                rows = false,
                failed = true,
                freed = false,
            })
            invokeDbCallback(cb, cbArgs, failedQh)
        end
        return false
    end

    local params = {}
    local pCount = 0
    for i = pStart, argc do
        pCount = pCount + 1
        params[pCount] = args[i]
    end

    local ok, rows, numAffectedRows, lastInsertId = executeSql(sql, params, pCount)
    if not ok then
        if cb then
            local failedQh = registerHandle({
                _type = "dbquery",
                rows = false,
                failed = true,
                freed = false,
            })
            invokeDbCallback(cb, cbArgs, failedQh)
        end
        return false
    end
    local qh = registerHandle({
        _type = "dbquery",
        rows = rows or {},
        numAffectedRows = numAffectedRows or 0,
        lastInsertId = lastInsertId or 0,
        failed = false,
        freed = false,
    })
    if cb then
        invokeDbCallback(cb, cbArgs, qh)
    end
    return qh
end

function api.dbPoll(queryHandle, _timeout)
    if state.dbFailMode or type(queryHandle) ~= "table" or queryHandle._type ~= "dbquery" or queryHandle.freed then
        return false
    end
    queryHandle.freed = true
    if queryHandle.failed then
        return false
    end
    return queryHandle.rows, queryHandle.numAffectedRows or 0, queryHandle.lastInsertId or 0
end

function api.dbFree(queryHandle)
    if type(queryHandle) ~= "table" or queryHandle._type ~= "dbquery" or queryHandle.freed then
        return false
    end
    queryHandle.freed = true
    return true
end

function api.call(resourceOrName, fnName, ...)
    local resName = type(resourceOrName) == "table" and resourceOrName.name or resourceOrName
    if type(resName) ~= "string" then
        return false
    end
    local resExports = state.exportsRegistry[resName]
    local fn = resExports and resExports[fnName]
    if type(fn) ~= "function" then
        return false
    end
    local argc = select("#", ...)
    local copiedArgs = {}
    for i = 1, argc do
        local val = select(i, ...)
        copiedArgs[i] = copyExportValue(val)
    end
    return packAndCopyReturnValues(fn(unpack(copiedArgs, 1, argc)))
end

-- Mock Helper API
function M.reset()
    if state and state.elements then
        for _, elem in pairs(state.elements) do
            elem._valid = false
        end
    end
    initState()
    if _G.exports ~= nil or _G.root ~= nil then
        M.installGlobals()
    end
end

function M.installGlobals()
    for name, fn in pairs(api) do
        _G[name] = fn
    end
    _G.root = state.root
    _G.resourceRoot = state.resourceRoot
    _G.resource = state.thisResource
    _G.exports = state.exportsTable
    _G.source = nil
    _G.client = nil
    _G.eventName = nil
    _G.this = nil
    return M
end

function M.createPlayer(name, serial, opts)
    opts = opts or {}
    local player = newElement("player", nil, state.root)
    player.name = name or ("Player" .. tostring(player._id))
    player.serial = serial or ("SERIAL" .. tostring(player._id))
    player.money = opts.money or 0
    player.wantedLevel = opts.wantedLevel or 0
    player.health = opts.health or 100
    player.armor = opts.armor or 0
    player.model = opts.model or 0
    player.pos = opts.pos or { 0, 0, 0 }
    player.interior = opts.interior or 0
    player.dimension = opts.dimension or 0
    player.weapons = {}
    player.weaponSlot = 0
    player.cameraRotation = 0
    player.clothes = {}
    player.jetpack = false
    player.occupiedVehicle = nil
    player.occupiedVehicleSeat = nil
    player.account = registerHandle({ _isGuest = true, name = "guest" })
    player.aclGroups = {}

    if opts.accountName then
        M.setPlayerAccount(player, opts.accountName)
    end
    if opts.aclGroup then
        M.setPlayerACLGroup(player, opts.aclGroup, true)
    end
    return player
end

function M.triggerServerEvent(clientPlayer, eventName, sourceElement, ...)
    return triggerServerEventInternal(clientPlayer, eventName, sourceElement, ...)
end

function M.getServerEvents()
    return state.serverEvents
end

function M.clearServerEvents()
    state.serverEvents = {}
end

function M.setPlayerAccount(player, accountName)
    if not isValidElement(player) or player._type ~= "player" then
        return false
    end
    if not accountName or accountName == "guest" then
        player.account = registerHandle({ _isGuest = true, name = "guest" })
    else
        player.account = registerHandle({ _isGuest = false, name = tostring(accountName) })
    end
    return true
end

function M.setPlayerACLGroup(player, groupName, allowed)
    if not isValidElement(player) or player._type ~= "player" or type(groupName) ~= "string" then
        return false
    end
    local isAllowed = (allowed ~= false)
    player.aclGroups[groupName] = isAllowed
    if player.account and not player.account._isGuest then
        local accName = player.account.name
        state.accountAclGroups[accName] = state.accountAclGroups[accName] or {}
        state.accountAclGroups[accName][groupName] = isAllowed
    end
    return true
end

function M.setElementSyncer(elem, syncer)
    return api.setElementSyncer(elem, syncer)
end

function M.setElementInWater(elem, inWater)
    if not isValidElement(elem) then
        return false
    end
    elem.inWater = (inWater == true)
    return true
end

function M.advanceTime(ms)
    ms = math.max(0, tonumber(ms) or 0)
    local targetTick = state.tickCount + ms

    while true do
        local earliest = nil
        for _, timer in pairs(state.timers) do
            if timer.alive and timer.nextRun <= targetTick then
                if not earliest or timer.nextRun < earliest.nextRun
                    or (timer.nextRun == earliest.nextRun and timer._id < earliest._id) then
                    earliest = timer
                end
            end
        end
        if not earliest then
            break
        end

        state.tickCount = earliest.nextRun
        if not earliest.infinite then
            earliest.remaining = earliest.remaining - 1
            if earliest.remaining <= 0 then
                earliest.alive = false
                state.timers[earliest._id] = nil
            else
                earliest.nextRun = earliest.nextRun + math.max(1, earliest.interval)
            end
        else
            earliest.nextRun = earliest.nextRun + math.max(1, earliest.interval)
        end

        earliest.fn(unpack(earliest.args, 1, earliest.argc))
    end

    state.tickCount = targetTick
    return state.tickCount
end

function M.executeCommand(player, cmd, ...)
    if type(cmd) ~= "string" then
        return false
    end
    local list = state.commands[string.lower(cmd)]
    if not list or #list == 0 then
        return false
    end
    local snapshot = {}
    for i = 1, #list do
        snapshot[i] = list[i]
    end
    local args = { ... }
    local argc = select("#", ...)
    local invoked = false
    for i = 1, #snapshot do
        local entry = snapshot[i]
        if not entry.caseSensitive or entry.cmd == cmd then
            if not entry.restricted or api.hasObjectPermissionTo(player, "command." .. entry.cmd, false) then
                entry.fn(player, cmd, unpack(args, 1, argc))
                invoked = true
            end
        end
    end
    return invoked
end

function M.getClientEvents()
    return state.clientEvents
end

function M.clearClientEvents()
    state.clientEvents = {}
end

function M.getChatLog()
    return state.chatLog
end

function M.getDebugLog()
    return state.debugLog
end

function M.setSetting(key, val)
    return api.set(key, val)
end

function M.setVirtualFile(path, content)
    state.virtualFiles[path] = content
end

function M.setDbFailMode(enabled)
    state.dbFailMode = (enabled == true)
end

function M.setLineOfSightHandler(fn)
    state.lineOfSightHandler = type(fn) == "function" and fn or nil
end

function M.setProcessLineOfSightHandler(fn)
    state.processLineOfSightHandler = type(fn) == "function" and fn or nil
end

function M.registerExport(resourceName, fnName, fn)
    assert(type(resourceName) == "string", "registerExport requires resourceName")
    assert(type(fnName) == "string", "registerExport requires fnName")
    assert(type(fn) == "function", "registerExport requires function")
    state.exportsRegistry[resourceName] = state.exportsRegistry[resourceName] or {}
    state.exportsRegistry[resourceName][fnName] = fn
    if not state.resources[resourceName] then
        state.resources[resourceName] = registerHandle({ _type = "resource_handle", name = resourceName })
    end
end

return M
