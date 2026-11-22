-- luacheck: globals root resourceRoot localPlayer GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals isElement getElementPosition getElementRotation getElementVelocity getElementModel
-- luacheck: globals getPedOccupiedVehicle getPedBonePosition setPedCameraRotation
-- luacheck: globals getPedControlState getPedWeapon isPedDead isPedDoingGangDriveby
-- luacheck: globals setCameraMatrix setCameraTarget getCameraViewMode setCameraViewMode
-- luacheck: globals isPlayerHudComponentVisible setPlayerHudComponentVisible isCursorShowing
-- luacheck: globals getAnalogControlState getBlurLevel setBlurLevel
-- luacheck: globals bindKey addCommandHandler addEventHandler removeEventHandler getTickCount

GtasaFreeroamClient = GtasaFreeroamClient or {}

local MOUSE_SENSITIVITY = 1.0
local STICK_DEADZONE = 0.15
local STICK_YAW_DEG_PER_SEC = 140.0
local STICK_PITCH_DEG_PER_SEC = 110.0
local AUTO_CENTER_DELAY_MS = 1500
local AUTO_CENTER_MIN_KMH = 12

-- Sniper, RPG, Heat-Seeking RPG, Camera (weapons with built-in scope/viewfinder)
local AIM_EXEMPT_WEAPONS = {
    [34] = true,
    [35] = true,
    [36] = true,
    [43] = true,
}

local fpEnabled = false
local fpSuspended = false
local fpYaw = 0.0
local fpPitch = 0.0
local fpRelYaw = 0.0
local lastLookMoveMs = 0
local wasInVehicle = false
local currentFov = (GtasaFreeroamData and GtasaFreeroamData.FP_BASE_FOV) or 72.0
local savedBlurLevel = nil
local appliedBlurLevel = nil
local savedCrosshairVisible = nil
local savedCameraViewMode = nil
local nativeCameraOverride = nil

local onPreRenderFirstPerson
local onCursorMoveFirstPerson

local function clamp(val, lo, hi)
    if val < lo then
        return lo
    elseif val > hi then
        return hi
    end
    return val
end

local function shouldSuspendFirstPerson(veh)
    if type(GtasaFreeroamClient.getCameraOwner) == "function" then
        local owner = GtasaFreeroamClient.getCameraOwner()
        if owner == "map" or owner == "superman" then
            return owner
        end
    end
    if type(isPedDead) == "function" and isPedDead(localPlayer) then
        return "dead"
    end
    if isElement(veh) then
        local model = getElementModel(veh)
        if GtasaFreeroamData.FP_BLOCKED_VEHICLES and GtasaFreeroamData.FP_BLOCKED_VEHICLES[model] then
            return "blocked_vehicle"
        end
        if type(isPedDoingGangDriveby) == "function" and isPedDoingGangDriveby(localPlayer) == true then
            return "driveby"
        end
    else
        local curWeapon = (type(getPedWeapon) == "function" and getPedWeapon(localPlayer)) or 0
        if AIM_EXEMPT_WEAPONS[curWeapon] then
            return "scoped_weapon"
        end
    end
    return nil
end

local function restoreBlurLevel()
    if appliedBlurLevel ~= nil and type(setBlurLevel) == "function" then
        setBlurLevel(savedBlurLevel ~= nil and savedBlurLevel or 36)
    end
    appliedBlurLevel = nil
end

local function restoreNativeCamera()
    if type(setCameraTarget) == "function" and isElement(localPlayer) then
        setCameraTarget(localPlayer)
    end
end

local function setCustomCrosshairVisible(visible)
    if type(setPlayerHudComponentVisible) ~= "function" then
        return
    end
    if visible then
        local restore = savedCrosshairVisible
        if restore == nil then
            restore = true
        end
        setPlayerHudComponentVisible("crosshair", restore)
    else
        setPlayerHudComponentVisible("crosshair", false)
    end
end

local function restoreCameraViewMode()
    if savedCameraViewMode and type(setCameraViewMode) == "function" then
        setCameraViewMode(savedCameraViewMode.vehicle, savedCameraViewMode.ped)
    end
    savedCameraViewMode = nil
    nativeCameraOverride = nil
end

local function applyNativeCameraOverride(reason)
    if reason == "driveby" then
        if type(getCameraViewMode) == "function" and not savedCameraViewMode then
            local vehicleMode, pedMode = getCameraViewMode()
            if type(vehicleMode) == "number" and type(pedMode) == "number" then
                savedCameraViewMode = { vehicle = vehicleMode, ped = pedMode }
            end
        end
        if type(setCameraViewMode) == "function" then
            setCameraViewMode(0)
        end
    else
        restoreCameraViewMode()
    end

    restoreNativeCamera()
    setCustomCrosshairVisible(true)
    nativeCameraOverride = reason
end

function GtasaFreeroamClient.isFirstPersonEnabled()
    return fpEnabled == true
end

function GtasaFreeroamClient.toggleFirstPerson(forceState)
    local nextState
    if forceState ~= nil then
        nextState = (forceState == true)
    else
        nextState = not fpEnabled
    end

    if nextState == fpEnabled then
        return fpEnabled
    end

    fpEnabled = nextState
    fpSuspended = false
    if fpEnabled then
        local veh = getPedOccupiedVehicle(localPlayer)
        wasInVehicle = isElement(veh)
        local _, _, rz = getElementRotation(localPlayer)
        fpYaw = rz or 0.0
        fpPitch = 0.0
        fpRelYaw = 0.0
        currentFov = (GtasaFreeroamData and GtasaFreeroamData.FP_BASE_FOV) or 72.0
        if type(getBlurLevel) == "function" then
            local lvl = getBlurLevel()
            savedBlurLevel = (type(lvl) == "number") and lvl or 36
        else
            savedBlurLevel = 36
        end
        if type(isPlayerHudComponentVisible) == "function" then
            savedCrosshairVisible = isPlayerHudComponentVisible("crosshair") == true
        else
            savedCrosshairVisible = true
        end
        setCustomCrosshairVisible(false)
        appliedBlurLevel = nil
        lastLookMoveMs = getTickCount()
        if type(GtasaFreeroamClient.setCameraOwner) == "function" then
            GtasaFreeroamClient.setCameraOwner("firstperson", true)
        end
        addEventHandler("onClientPreRender", root, onPreRenderFirstPerson, true, "low-100")
        addEventHandler("onClientCursorMove", root, onCursorMoveFirstPerson)
    else
        removeEventHandler("onClientPreRender", root, onPreRenderFirstPerson)
        removeEventHandler("onClientCursorMove", root, onCursorMoveFirstPerson)
        if type(GtasaFreeroamClient.setCameraOwner) == "function" then
            GtasaFreeroamClient.setCameraOwner("firstperson", false)
        end
        restoreBlurLevel()
        restoreCameraViewMode()
        setCustomCrosshairVisible(true)
        savedCrosshairVisible = nil
        savedBlurLevel = nil
        currentFov = (GtasaFreeroamData and GtasaFreeroamData.FP_BASE_FOV) or 72.0
        restoreNativeCamera()
    end
    return fpEnabled
end

onCursorMoveFirstPerson = function(relX, relY)
    if not fpEnabled or fpSuspended then
        return
    end
    if type(isCursorShowing) == "function" and isCursorShowing() then
        return
    end
    local dx = ((tonumber(relX) or 0.5) - 0.5) * 180.0 * MOUSE_SENSITIVITY
    local dy = ((tonumber(relY) or 0.5) - 0.5) * 180.0 * MOUSE_SENSITIVITY
    if math.abs(dx) < 0.001 and math.abs(dy) < 0.001 then
        return
    end
    lastLookMoveMs = getTickCount()
    if isElement(getPedOccupiedVehicle(localPlayer)) then
        fpRelYaw = clamp(fpRelYaw - dx, -150.0, 150.0)
        fpPitch = clamp(fpPitch - dy, -45.0, 55.0)
    else
        fpYaw = (fpYaw - dx) % 360.0
        fpPitch = clamp(fpPitch - dy, -75.0, 75.0)
    end
end

onPreRenderFirstPerson = function(dtMs)
    if not fpEnabled or not isElement(localPlayer) then
        return
    end

    local veh = getPedOccupiedVehicle(localPlayer)
    local inVeh = isElement(veh)

    local suspensionReason = shouldSuspendFirstPerson(veh)
    if suspensionReason then
        if not fpSuspended or suspensionReason ~= nativeCameraOverride then
            fpSuspended = true
            restoreBlurLevel()
            applyNativeCameraOverride(suspensionReason)
        end
        return
    elseif fpSuspended then
        fpSuspended = false
        restoreCameraViewMode()
        setCustomCrosshairVisible(false)
        lastLookMoveMs = getTickCount()
        if inVeh then
            fpRelYaw = 0.0
        else
            local _, _, prz = getElementRotation(localPlayer)
            fpYaw = prz or fpYaw
        end
    end

    if inVeh and not wasInVehicle then
        fpRelYaw = 0.0
        fpPitch = clamp(fpPitch, -45.0, 55.0)
        lastLookMoveMs = getTickCount()
    elseif not inVeh and wasInVehicle then
        local _, _, prz = getElementRotation(localPlayer)
        fpYaw = prz or fpYaw
        restoreBlurLevel()
    end
    wasInVehicle = inVeh

    local dt = clamp((tonumber(dtMs) or 16.0) / 1000.0, 0.001, 0.1)
    local isDriveby = inVeh
        and (type(isPedDoingGangDriveby) == "function" and isPedDoingGangDriveby(localPlayer) == true)
    local isAiming = (type(getPedControlState) == "function")
        and (getPedControlState(localPlayer, "aim_weapon") == true)

    -- Gamepad right stick via MTA 1.6 special_control_* analog controls
    if type(getAnalogControlState) == "function" then
        local sRight = (getAnalogControlState("special_control_right") or 0)
            - (getAnalogControlState("special_control_left") or 0)
        local sUp = (getAnalogControlState("special_control_up") or 0)
            - (getAnalogControlState("special_control_down") or 0)
        if math.abs(sRight) > STICK_DEADZONE then
            lastLookMoveMs = getTickCount()
            local deltaYaw = sRight * STICK_YAW_DEG_PER_SEC * dt
            if inVeh then
                fpRelYaw = clamp(fpRelYaw - deltaYaw, -150.0, 150.0)
            else
                fpYaw = (fpYaw - deltaYaw) % 360.0
            end
        end
        if math.abs(sUp) > STICK_DEADZONE then
            lastLookMoveMs = getTickCount()
            local deltaPitch = sUp * STICK_PITCH_DEG_PER_SEC * dt
            if inVeh then
                fpPitch = clamp(fpPitch + deltaPitch, -45.0, 55.0)
            else
                fpPitch = clamp(fpPitch + deltaPitch, -75.0, 75.0)
            end
        end
    end

    local worldYaw
    local worldPitch
    local speedKmh = 0.0
    if inVeh then
        local vrx, _, vrz = getElementRotation(veh)
        local vx, vy, vz = getElementVelocity(veh)
        speedKmh = GtasaFreeroamData.computeSpeedKmh(vx, vy, vz)
        if not isDriveby and speedKmh > AUTO_CENTER_MIN_KMH
            and (getTickCount() - lastLookMoveMs) > AUTO_CENTER_DELAY_MS then
            fpRelYaw = fpRelYaw * math.max(0.0, 1.0 - dt * 4.5)
            if math.abs(fpRelYaw) < 0.25 then
                fpRelYaw = 0.0
            end
        end
        worldYaw = ((vrz or 0.0) + fpRelYaw) % 360.0
        worldPitch = GtasaFreeroamData.computeFirstPersonVehiclePitch(fpPitch, vrx or 0.0)
    else
        worldYaw = fpYaw % 360.0
        worldPitch = clamp(fpPitch, -75.0, 75.0)
        if type(setPedCameraRotation) == "function" then
            setPedCameraRotation(localPlayer, (360.0 - worldYaw) % 360.0)
        end
    end

    local bx, by, bz = false, false, false
    if type(getPedBonePosition) == "function" then
        bx, by, bz = getPedBonePosition(localPlayer, 8)
    end
    if not bx then
        local px, py, pz = getElementPosition(localPlayer)
        bx, by, bz = px or 0, py or 0, (pz or 0) + 0.65
    end

    local yawRad = math.rad(worldYaw)
    local pitchRad = math.rad(worldPitch)
    local fwdX = -math.sin(yawRad)
    local fwdY = math.cos(yawRad)
    local cosP = math.cos(pitchRad)
    local dirX = fwdX * cosP
    local dirY = fwdY * cosP
    local dirZ = math.sin(pitchRad)

    local antiClipOffset = inVeh and (isDriveby and 0.16 or 0.10) or 0.14
    local camX = bx + fwdX * antiClipOffset
    local camY = by + fwdY * antiClipOffset
    local camZ = bz + (isDriveby and 0.08 or 0.05)

    local lookX = camX + dirX * 20.0
    local lookY = camY + dirY * 20.0
    local lookZ = camZ + dirZ * 20.0

    -- Dynamic FOV (aim zoom + vehicle speed sensation)
    local targetFov = GtasaFreeroamData.computeFirstPersonFov(speedKmh, inVeh, isAiming)
    local fovAlpha = math.min(1.0, dt * 8.0)
    currentFov = currentFov + (targetFov - currentFov) * fovAlpha

    setCameraMatrix(camX, camY, camZ, lookX, lookY, lookZ, 0.0, currentFov)

    -- Dynamic speed motion blur (inside vehicle, not during Drive-By)
    if inVeh and not isDriveby then
        local targetBlur = GtasaFreeroamData.computeFirstPersonBlur(speedKmh, true)
        if targetBlur ~= nil and targetBlur ~= appliedBlurLevel then
            if type(setBlurLevel) == "function" then
                setBlurLevel(targetBlur)
            end
            appliedBlurLevel = targetBlur
        end
    else
        restoreBlurLevel()
    end
end

addEventHandler("onClientResourceStart", resourceRoot, function()
    bindKey("F3", "down", function()
        GtasaFreeroamClient.toggleFirstPerson()
    end)
    addCommandHandler("fp", function()
        GtasaFreeroamClient.toggleFirstPerson()
    end)
    addEventHandler("onClientPlayerWasted", localPlayer, function()
        if fpEnabled then
            GtasaFreeroamClient.toggleFirstPerson(false)
        end
    end)
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    if fpEnabled then
        GtasaFreeroamClient.toggleFirstPerson(false)
    else
        restoreBlurLevel()
        restoreNativeCamera()
    end
end)
