-- luacheck: globals root resourceRoot localPlayer GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals isElement getElementModel getPedOccupiedVehicle getPedOccupiedVehicleSeat
-- luacheck: globals isPedInVehicle isPedDead getPedWeapon getPedTotalAmmo getPedWeaponSlot setPedWeaponSlot
-- luacheck: globals setPedDoingGangDriveby isPedDoingGangDriveby getKeyState
-- luacheck: globals bindKey addEventHandler getTickCount setTimer killTimer isTimer

GtasaFreeroamClient = GtasaFreeroamClient or {}

local DRIVEBY_LOCKED_CONTROLS = {
    "vehicle_look_left",
    "vehicle_look_right",
    "vehicle_secondary_fire",
    "radio_next",
    "radio_previous",
}

-- All allowed drive-by weapons (22..33) reside in weapon slots 2..6
local DRIVEBY_SLOTS = { 2, 3, 4, 5, 6 }
local LB_TAP_MAX_MS = 400

local drivebyActive = false
local exitingVehicle = false
local lastDrivebySlot = 0
local shotCooldownTimer = nil
local drivebyWatchdogTimer = nil

local function stopDrivebyWatchdog()
    if drivebyWatchdogTimer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(drivebyWatchdogTimer) then
            killTimer(drivebyWatchdogTimer)
        end
    end
    drivebyWatchdogTimer = nil
end

local function clearShotCooldown()
    if shotCooldownTimer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(shotCooldownTimer) then
            killTimer(shotCooldownTimer)
        end
    end
    shotCooldownTimer = nil
    if type(GtasaFreeroamClient.lockControl) == "function" then
        GtasaFreeroamClient.lockControl("driveby_cd", "vehicle_fire", false)
    end
end

local function setDrivebyControlLocks(locked)
    if type(GtasaFreeroamClient.lockControl) ~= "function" then
        return
    end
    for i = 1, #DRIVEBY_LOCKED_CONTROLS do
        GtasaFreeroamClient.lockControl("driveby", DRIVEBY_LOCKED_CONTROLS[i], locked)
    end
end

local function getValidDrivebySlots(seat)
    local out = {}
    for i = 1, #DRIVEBY_SLOTS do
        local slot = DRIVEBY_SLOTS[i]
        local wid = getPedWeapon(localPlayer, slot) or 0
        local ammo = getPedTotalAmmo(localPlayer, slot) or 0
        if wid > 0 and ammo > 0 and GtasaFreeroamData.isWeaponAllowedForDriveby(wid, seat) then
            table.insert(out, { slot = slot, weapon = wid })
        end
    end
    return out
end

local function pickInitialDrivebySlot(seat)
    local valid = getValidDrivebySlots(seat)
    if #valid == 0 then
        return nil
    end

    if lastDrivebySlot > 0 then
        for i = 1, #valid do
            if valid[i].slot == lastDrivebySlot then
                return valid[i].slot
            end
        end
    end

    -- Prioritize SMG slot (slot 4)
    for i = 1, #valid do
        if valid[i].slot == 4 then
            return valid[i].slot
        end
    end

    return valid[1].slot
end

local function stopDriveby()
    stopDrivebyWatchdog()
    clearShotCooldown()
    setDrivebyControlLocks(false)
    local wasGang = (type(isPedDoingGangDriveby) == "function" and isPedDoingGangDriveby(localPlayer) == true)
    if drivebyActive or wasGang then
        if type(setPedDoingGangDriveby) == "function" then
            setPedDoingGangDriveby(localPlayer, false)
        end
        if type(setPedWeaponSlot) == "function" then
            setPedWeaponSlot(localPlayer, 0)
        end
    end
    drivebyActive = false
    if type(GtasaFreeroamClient.setCameraOwner) == "function" then
        GtasaFreeroamClient.setCameraOwner("driveby", false)
    end
end

local function startDrivebyWatchdog()
    stopDrivebyWatchdog()
    if type(setTimer) == "function" then
        drivebyWatchdogTimer = setTimer(function()
            if not drivebyActive then
                stopDrivebyWatchdog()
                return
            end
            if not isElement(getPedOccupiedVehicle(localPlayer)) then
                stopDriveby()
            end
        end, 250, 0)
    end
end

local function toggleDriveby()
    if drivebyActive then
        stopDriveby()
        return
    end
    if exitingVehicle then
        return
    end
    if type(GtasaFreeroamClient.isAnyOverlayOpen) == "function" and GtasaFreeroamClient.isAnyOverlayOpen() then
        return
    end
    if type(isPedDead) == "function" and isPedDead(localPlayer) then
        return
    end

    local veh = getPedOccupiedVehicle(localPlayer)
    if not isElement(veh) then
        return
    end
    if GtasaFreeroamData.isVehicleBlockedForDriveby(getElementModel(veh)) then
        return
    end

    local seat = getPedOccupiedVehicleSeat(localPlayer) or 0
    local targetSlot = pickInitialDrivebySlot(seat)
    if not targetSlot then
        return
    end

    lastDrivebySlot = targetSlot
    drivebyActive = true
    if type(setPedDoingGangDriveby) == "function" then
        setPedDoingGangDriveby(localPlayer, true)
    end
    if type(setPedWeaponSlot) == "function" then
        setPedWeaponSlot(localPlayer, targetSlot)
    end
    setDrivebyControlLocks(true)
    if type(GtasaFreeroamClient.setCameraOwner) == "function" then
        GtasaFreeroamClient.setCameraOwner("driveby", true)
    end
    startDrivebyWatchdog()
end

local function cycleDrivebyWeapon(step)
    if not drivebyActive then
        return
    end
    if type(GtasaFreeroamClient.isAnyOverlayOpen) == "function" and GtasaFreeroamClient.isAnyOverlayOpen() then
        return
    end
    local veh = getPedOccupiedVehicle(localPlayer)
    if not isElement(veh) then
        stopDriveby()
        return
    end

    local seat = getPedOccupiedVehicleSeat(localPlayer) or 0
    local valid = getValidDrivebySlots(seat)
    if #valid == 0 then
        stopDriveby()
        return
    end

    local curSlot = getPedWeaponSlot(localPlayer) or lastDrivebySlot
    local curIdx = 1
    for i = 1, #valid do
        if valid[i].slot == curSlot then
            curIdx = i
            break
        end
    end

    local nextIdx = ((curIdx - 1 + step) % #valid) + 1
    local nextSlot = valid[nextIdx].slot
    clearShotCooldown()
    lastDrivebySlot = nextSlot
    setPedWeaponSlot(localPlayer, nextSlot)
end

local function handleWeaponFire(weapon)
    if not drivebyActive then
        return
    end
    local delay = GtasaFreeroamData.DRIVEBY_SHOT_DELAY_MS and GtasaFreeroamData.DRIVEBY_SHOT_DELAY_MS[weapon]
    if delay and delay > 0 and type(GtasaFreeroamClient.lockControl) == "function" then
        clearShotCooldown()
        GtasaFreeroamClient.lockControl("driveby_cd", "vehicle_fire", true)
        if type(setTimer) == "function" then
            shotCooldownTimer = setTimer(function()
                shotCooldownTimer = nil
                GtasaFreeroamClient.lockControl("driveby_cd", "vehicle_fire", false)
            end, delay, 1)
        end
    end
end

function GtasaFreeroamClient.isDrivebyActive()
    return drivebyActive == true
end

addEventHandler("onClientResourceStart", resourceRoot, function()
    addEventHandler("onClientPlayerVehicleEnter", localPlayer, function()
        exitingVehicle = false
        stopDriveby()
        lastDrivebySlot = 0
        if type(setPedWeaponSlot) == "function" then
            setPedWeaponSlot(localPlayer, 0)
        end
    end)

    -- Anti instant-eject protection before ped leaves vehicle
    addEventHandler("onClientVehicleStartExit", root, function(enteringOrExitingPed)
        if enteringOrExitingPed == localPlayer then
            exitingVehicle = true
            stopDriveby()
        end
    end)

    addEventHandler("onClientPlayerVehicleExit", localPlayer, function()
        exitingVehicle = false
        stopDriveby()
    end)

    addEventHandler("onClientPlayerWasted", localPlayer, function()
        exitingVehicle = false
        stopDriveby()
    end)

    addEventHandler("onClientPlayerWeaponFire", localPlayer, handleWeaponFire)

    -- Keyboard / Mouse bindings
    bindKey("mouse2", "down", function()
        if (type(isPedInVehicle) ~= "function" or isPedInVehicle(localPlayer))
            and not GtasaFreeroamClient.isAnyOverlayOpen() then
            toggleDriveby()
        end
    end)
    bindKey("x", "down", function()
        if (type(isPedInVehicle) ~= "function" or isPedInVehicle(localPlayer))
            and not GtasaFreeroamClient.isAnyOverlayOpen() then
            toggleDriveby()
        end
    end)
    bindKey("e", "down", function()
        cycleDrivebyWeapon(1)
    end)
    bindKey("q", "down", function()
        cycleDrivebyWeapon(-1)
    end)
    bindKey("mouse_wheel_up", "down", function()
        cycleDrivebyWeapon(1)
    end)
    bindKey("mouse_wheel_down", "down", function()
        cycleDrivebyWeapon(-1)
    end)
    bindKey("pov_right", "down", function()
        cycleDrivebyWeapon(1)
    end)
    bindKey("pov_left", "down", function()
        cycleDrivebyWeapon(-1)
    end)

    -- Gamepad LB on release ("up"): safe against LB+RB and LB+Back in any press order
    bindKey("joy5", "up", function()
        local heldMs = getTickCount() - (GtasaFreeroamClient.lbDownTick or 0)
        local comboKeyStillHeld = (type(getKeyState) == "function")
            and (getKeyState("joy6") or getKeyState("joy7"))
        if not GtasaFreeroamClient.lbComboUsed
            and not comboKeyStillHeld
            and heldMs >= 0
            and heldMs < LB_TAP_MAX_MS
            and not GtasaFreeroamClient.isAnyOverlayOpen() then
            toggleDriveby()
        end
    end)
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    exitingVehicle = false
    stopDriveby()
end)
