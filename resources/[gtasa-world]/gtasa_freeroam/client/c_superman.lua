-- luacheck: globals root resourceRoot localPlayer source GtasaFreeroamClient
-- luacheck: globals isElement getElementType getElementsByType isElementStreamedIn
-- luacheck: globals getElementPosition getElementRotation setElementRotation
-- luacheck: globals getElementVelocity setElementVelocity getElementInterior getElementData
-- luacheck: globals setElementCollisionsEnabled getElementDistanceFromCentreOfMassToBaseOfModel
-- luacheck: globals getPedControlState getPedSimplestTask getPedWeapon getPedAnimation setPedAnimation
-- luacheck: globals isPedInVehicle getPedOccupiedVehicle isPedDead isElementInWater isPedWearingJetpack
-- luacheck: globals getCameraMatrix processLineOfSight
-- luacheck: globals addEventHandler removeEventHandler triggerServerEvent cancelEvent
-- luacheck: globals bindKey addCommandHandler getTickCount setTimer killTimer isTimer

GtasaFreeroamClient = GtasaFreeroamClient or {}

local ZERO_TOLERANCE = 0.05
local MAX_SPEED = 2.5
local EXTRA_SPEED_FACTOR = 2.6
local LOW_SPEED_FACTOR = 0.40
local ACCELERATION = 0.035
local EXTRA_ACCEL_FACTOR = 1.8
local LOW_ACCEL_FACTOR = 0.85
local MAX_ANGLE_SPEED = 6.0
local MAX_Y_ROTATION = 70.0
local ROTATION_Y_SPEED = 3.8
local TAKEOFF_VELOCITY = 1.75
local TAKEOFF_DELAY_MS = 750
local AIR_DOUBLE_JUMP_DELAY_MS = 100
local LANDING_DISTANCE = 3.2
local GROUND_ZERO_TOLERANCE = 0.18
local FALL_DAMAGE_GRACE_MS = 1500
local DOUBLE_JUMP_MIN_AIR_MS = 350

local flyingPlayers = {}
local playerRoll = {}
local playerLastVel = {}
local playerLastYaw = {}
local renderRegistered = false

local isLocalFlying = false
local isTakingOff = false
local takeoffTimer = nil
local flightStartTick = 0
local lastLandingTick = -FALL_DAMAGE_GRACE_MS * 2
local doubleJumpEnabled = false
local airTrackTimer = nil
local inAirSinceTick = nil

local onClientRenderSuperman

local function isNaNOrInf(val)
    return val ~= val or val == math.huge or val == -math.huge
end

local function angleDiff(a1, a2)
    a1 = a1 % 360.0
    a2 = a2 % 360.0
    local diff = (a1 - a2) % 360.0
    if diff <= 180.0 then
        return diff
    end
    return -(360.0 - diff)
end

local function vector2DAngle(x, y)
    if x == 0 and y == 0 then
        return 0.0
    end
    local deg = math.deg(math.atan2(x, y))
    return (360.0 - deg) % 360.0
end

local function syncRenderHandler()
    local anyFlying = (next(flyingPlayers) ~= nil)
    if anyFlying and not renderRegistered then
        renderRegistered = true
        addEventHandler("onClientRender", root, onClientRenderSuperman)
    elseif not anyFlying and renderRegistered then
        renderRegistered = false
        removeEventHandler("onClientRender", root, onClientRenderSuperman)
    end
end

local function stopTakeoffTimer()
    if takeoffTimer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(takeoffTimer) then
            killTimer(takeoffTimer)
        end
    end
    takeoffTimer = nil
    isTakingOff = false
end

local function stopAirTrackTimer()
    if airTrackTimer and type(isTimer) == "function" and type(killTimer) == "function" then
        if isTimer(airTrackTimer) then
            killTimer(airTrackTimer)
        end
    end
    airTrackTimer = nil
    inAirSinceTick = nil
end

local function restorePlayerVisuals(player)
    if isElement(player) then
        if type(setPedAnimation) == "function" then
            setPedAnimation(player, false)
        end
        if type(setElementCollisionsEnabled) == "function" then
            setElementCollisionsEnabled(player, true)
        end
        if type(setElementRotation) == "function" then
            local normalYaw
            if playerLastYaw[player] ~= nil then
                normalYaw = (360.0 - playerLastYaw[player]) % 360.0
            else
                local _, _, rz = getElementRotation(player)
                normalYaw = tonumber(rz) or 0.0
            end
            setElementRotation(player, 0, 0, normalYaw, "default", true)
        end
    end
    playerRoll[player] = nil
    playerLastVel[player] = nil
    playerLastYaw[player] = nil
end

local function stopLocalSuperman(notifyServer)
    stopTakeoffTimer()
    local wasActive = isLocalFlying or (flyingPlayers[localPlayer] == true)
    isLocalFlying = false
    if wasActive then
        lastLandingTick = getTickCount()
    end
    if flyingPlayers[localPlayer] then
        flyingPlayers[localPlayer] = nil
    end
    restorePlayerVisuals(localPlayer)
    if isElement(localPlayer) and wasActive then
        setElementVelocity(localPlayer, 0, 0, 0)
    end
    if type(GtasaFreeroamClient.setCameraOwner) == "function" then
        GtasaFreeroamClient.setCameraOwner("superman", false)
    end
    if notifyServer and wasActive then
        triggerServerEvent("gtasa:fr:setSuperman", resourceRoot, false)
    end
    syncRenderHandler()
end

local function canLocalPlayerFly()
    if not isElement(localPlayer) then
        return false
    end
    if type(isPedDead) == "function" and isPedDead(localPlayer) then
        return false
    end
    if (type(isPedInVehicle) == "function" and isPedInVehicle(localPlayer))
        or isElement(getPedOccupiedVehicle(localPlayer)) then
        return false
    end
    if (getElementInterior(localPlayer) or 0) ~= 0 then
        return false
    end
    if type(isElementInWater) == "function" and isElementInWater(localPlayer) then
        return false
    end
    return true
end

local function activateLocalFlightNow()
    takeoffTimer = nil
    isTakingOff = false
    if not canLocalPlayerFly() then
        stopLocalSuperman(true)
        return
    end
    isLocalFlying = true
    flightStartTick = getTickCount()
    flyingPlayers[localPlayer] = true
    if type(GtasaFreeroamClient.setCameraOwner) == "function" then
        GtasaFreeroamClient.setCameraOwner("superman", true)
    end
    triggerServerEvent("gtasa:fr:setSuperman", resourceRoot, true)
    syncRenderHandler()
end

local function beginTakeoff(delayMs)
    if isLocalFlying or isTakingOff or not canLocalPlayerFly() then
        return false
    end
    isTakingOff = true
    if type(GtasaFreeroamClient.setCameraOwner) == "function" then
        GtasaFreeroamClient.setCameraOwner("superman", true)
    end
    local vx, vy = getElementVelocity(localPlayer)
    setElementVelocity(localPlayer, vx or 0, vy or 0, TAKEOFF_VELOCITY)
    if type(setTimer) == "function" then
        takeoffTimer = setTimer(activateLocalFlightNow, delayMs or TAKEOFF_DELAY_MS, 1)
    else
        activateLocalFlightNow()
    end
    return true
end

function GtasaFreeroamClient.isSupermanActive()
    return isLocalFlying == true or isTakingOff == true
end

function GtasaFreeroamClient.isSupermanDoubleJumpEnabled()
    return doubleJumpEnabled == true
end

function GtasaFreeroamClient.setSupermanDoubleJumpEnabled(enabled)
    doubleJumpEnabled = (enabled == true)
    stopAirTrackTimer()
    if doubleJumpEnabled and type(setTimer) == "function" then
        airTrackTimer = setTimer(function()
            if not doubleJumpEnabled or isLocalFlying or isTakingOff then
                inAirSinceTick = nil
                return
            end
            local task = (type(getPedSimplestTask) == "function") and getPedSimplestTask(localPlayer) or ""
            if task == "TASK_SIMPLE_IN_AIR" then
                if not inAirSinceTick then
                    inAirSinceTick = getTickCount()
                end
            else
                inAirSinceTick = nil
            end
        end, 100, 0)
    end
end

function GtasaFreeroamClient.toggleSuperman(forceState)
    local targetState
    if forceState ~= nil then
        targetState = (forceState == true)
    else
        targetState = not GtasaFreeroamClient.isSupermanActive()
    end

    if targetState then
        return beginTakeoff(TAKEOFF_DELAY_MS)
    end
    stopLocalSuperman(true)
    return false
end

local function processLocalControls()
    if not isLocalFlying then
        return
    end
    if not canLocalPlayerFly() then
        stopLocalSuperman(true)
        return
    end

    local fwd = getPedControlState(localPlayer, "forwards")
    local back = getPedControlState(localPlayer, "backwards")
    local left = getPedControlState(localPlayer, "left")
    local right = getPedControlState(localPlayer, "right")
    local climbUp = getPedControlState(localPlayer, "jump")
    local climbDown = getPedControlState(localPlayer, "crouch")
    local fast = getPedControlState(localPlayer, "sprint")
    local slow = getPedControlState(localPlayer, "walk")

    local dirY = (fwd and 1 or 0) - (back and 1 or 0)
    local dirX = (right and 1 or 0) - (left and 1 or 0)
    local dirZ = (climbUp and 1 or 0) - (climbDown and 1 or 0)

    local vx, vy, vz = getElementVelocity(localPlayer)
    vx, vy, vz = vx or 0, vy or 0, vz or 0

    -- Hover / zero-input damping WITHOUT ever calling setGravity(0)
    if dirX == 0 and dirY == 0 and dirZ == 0 then
        local nvx = vx * 0.82
        local nvy = vy * 0.82
        if math.abs(nvx) < 0.01 then
            nvx = 0.0
        end
        if math.abs(nvy) < 0.01 then
            nvy = 0.0
        end
        setElementVelocity(localPlayer, nvx, nvy, 0.0)
        return
    end

    local cx, cy, cz, lx, ly, lz = getCameraMatrix()
    local sx = (lx or 0) - (cx or 0)
    local sy = (ly or 1) - (cy or 0)
    local sz = (lz or 0) - (cz or 0)
    local sLen = math.sqrt(sx * sx + sy * sy + sz * sz)
    if sLen < 1e-4 then
        sx, sy, sz = 0, 1, 0
    else
        sx, sy, sz = sx / sLen, sy / sLen, sz / sLen
    end

    if getPedControlState(localPlayer, "look_behind") then
        sx, sy, sz = -sx, -sy, -sz
    end

    local maxSpd = MAX_SPEED
    local accel = ACCELERATION
    if fast then
        maxSpd = maxSpd * EXTRA_SPEED_FACTOR
        accel = accel * EXTRA_ACCEL_FACTOR
    elseif slow then
        maxSpd = maxSpd * LOW_SPEED_FACTOR
        accel = accel * LOW_ACCEL_FACTOR
    end

    local tx = sx * dirY + sy * dirX
    local ty = sy * dirY - sx * dirX
    local tz = sz * dirY + dirZ * 0.65

    local tLen = math.sqrt(tx * tx + ty * ty + tz * tz)
    if tLen > 1e-4 then
        tx, ty, tz = tx / tLen, ty / tLen, tz / tLen
    end

    local curSpeed = math.sqrt(vx * vx + vy * vy + vz * vz)
    local nextSpeed = math.min(maxSpd, curSpeed + accel)
    if curSpeed < 0.15 then
        nextSpeed = math.max(nextSpeed, 0.25)
    end

    local targetAngle = vector2DAngle(tx, ty)
    local horizLen = math.sqrt(tx * tx + ty * ty)
    local nvx, nvy
    if horizLen > 1e-4 and (vx * vx + vy * vy) > 0.01 then
        local curAngle = vector2DAngle(vx, vy)
        local dAng = angleDiff(targetAngle, curAngle)
        if dAng > MAX_ANGLE_SPEED then
            dAng = MAX_ANGLE_SPEED
        elseif dAng < -MAX_ANGLE_SPEED then
            dAng = -MAX_ANGLE_SPEED
        end
        local steeredRad = math.rad((curAngle + dAng) % 360.0)
        local horizSpeed = nextSpeed * horizLen
        nvx = -math.sin(steeredRad) * horizSpeed
        nvy = math.cos(steeredRad) * horizSpeed
    else
        nvx = tx * nextSpeed
        nvy = ty * nextSpeed
    end
    local nvz = tz * nextSpeed

    setElementVelocity(localPlayer, nvx, nvy, nvz)
end

local function ensureAnim(player, lib, name, loop, updatePos)
    if type(setPedAnimation) ~= "function" then
        return
    end
    local curLib, curName = false, false
    if type(getPedAnimation) == "function" then
        curLib, curName = getPedAnimation(player)
    end
    if curLib ~= lib or curName ~= name then
        setPedAnimation(player, lib, name, -1, loop, updatePos, false)
    end
end

-- Clockwise yaw from North (N=0, E=90, S=180, W=270), matching official superman.zip
-- for 3-arg setElementRotation(ped, rx, ry, rz) with default conformPedRotation = false.
local function computeFlightYaw(vx, vy, fallbackYaw)
    if math.abs(vx) < 1e-4 and math.abs(vy) < 1e-4 then
        return fallbackYaw or 0.0
    end
    return math.deg(math.atan2(vx, vy)) % 360.0
end

local function computeTargetRoll(prevVx, prevVy, vx, vy)
    if (math.abs(prevVx) < 1e-4 and math.abs(prevVy) < 1e-4)
        or (math.abs(vx) < 1e-4 and math.abs(vy) < 1e-4) then
        return 0.0
    end
    local prevAng = computeFlightYaw(prevVx, prevVy)
    local curAng = computeFlightYaw(vx, vy)
    local diff = angleDiff(curAng, prevAng)
    if isNaNOrInf(diff) then
        return 0.0
    end
    return -diff * MAX_Y_ROTATION / MAX_ANGLE_SPEED
end

local function computeYawFromVelocity(player, vx, vy)
    local fallback = 0.0
    if math.abs(vx) < 1e-4 and math.abs(vy) < 1e-4 then
        if playerLastYaw[player] ~= nil then
            fallback = playerLastYaw[player]
        else
            local _, _, rz = getElementRotation(player)
            fallback = (360.0 - (tonumber(rz) or 0.0)) % 360.0
        end
    end
    local yaw = computeFlightYaw(vx, vy, fallback)
    playerLastYaw[player] = yaw
    return yaw
end

GtasaFreeroamClient._supermanTest = {
    computeFlightYaw = computeFlightYaw,
    computeTargetRoll = computeTargetRoll,
}

local function processPlayerFlightVisuals(player)
    if not isElement(player) then
        flyingPlayers[player] = nil
        playerRoll[player] = nil
        playerLastVel[player] = nil
        playerLastYaw[player] = nil
        return
    end

    local vx, vy, vz = getElementVelocity(player)
    vx, vy, vz = vx or 0, vy or 0, vz or 0
    local speed = math.sqrt(vx * vx + vy * vy + vz * vz)

    local px, py, pz = getElementPosition(player)
    local distToBase = (type(getElementDistanceFromCentreOfMassToBaseOfModel) == "function"
        and getElementDistanceFromCentreOfMassToBaseOfModel(player)) or 1.0
    local baseZ = (pz or 0) - distToBase

    local distToGround = nil
    if baseZ > 0 and type(processLineOfSight) == "function" then
        local hit, _, _, hitZ = processLineOfSight(
            px, py, baseZ,
            px, py, baseZ - LANDING_DISTANCE - 1.0,
            true, true, true, true, true, false, false, false
        )
        if hit and type(hitZ) == "number" then
            distToGround = baseZ - hitZ
        end
    end

    if player == localPlayer and distToGround and distToGround < GROUND_ZERO_TOLERANCE then
        if (getTickCount() - flightStartTick) > 600 then
            stopLocalSuperman(true)
            return
        end
    end

    if type(setElementCollisionsEnabled) == "function" then
        setElementCollisionsEnabled(player, player == localPlayer)
    end

    if distToGround and distToGround < LANDING_DISTANCE then
        ensureAnim(player, "swim", "Swim_Dive_Under", false, true)
        local rotZ = computeYawFromVelocity(player, vx, vy)
        local rotX = -(85.0 - (distToGround * 85.0 / LANDING_DISTANCE)) - 40.0
        setElementRotation(player, rotX, 0.0, rotZ)
        return
    end

    if speed < ZERO_TOLERANCE then
        ensureAnim(player, "cop_ambient", "Coplook_loop", true, false)
        playerRoll[player] = 0.0
        playerLastVel[player] = nil
        if player == localPlayer then
            local cx, cy, _, lx, ly = getCameraMatrix()
            local rotZ = computeYawFromVelocity(player, (lx or 0) - (cx or 0), (ly or 1) - (cy or 0))
            setElementRotation(player, 0.0, 0.0, rotZ)
        end
        return
    end

    ensureAnim(player, "swim", "Swim_Dive_Under", false, true)
    local rotZ = computeYawFromVelocity(player, vx, vy)
    local rotX = -math.deg((vz / speed) * 1.2) - 40.0

    local prevVel = playerLastVel[player]
    local curRoll = playerRoll[player] or 0.0
    local targetRoll = 0.0
    if prevVel then
        targetRoll = computeTargetRoll(prevVel[1], prevVel[2], vx, vy)
    end
    if targetRoll > curRoll then
        curRoll = math.min(targetRoll, curRoll + ROTATION_Y_SPEED)
    else
        curRoll = math.max(targetRoll, curRoll - ROTATION_Y_SPEED)
    end
    if curRoll > MAX_Y_ROTATION then
        curRoll = MAX_Y_ROTATION
    elseif curRoll < -MAX_Y_ROTATION then
        curRoll = -MAX_Y_ROTATION
    elseif math.abs(curRoll) < ZERO_TOLERANCE then
        curRoll = 0.0
    end

    playerRoll[player] = curRoll
    playerLastVel[player] = { vx, vy, vz }
    setElementRotation(player, rotX, curRoll, rotZ)
end

onClientRenderSuperman = function()
    if isLocalFlying then
        processLocalControls()
    end

    local toProcess = {}
    for p, _ in pairs(flyingPlayers) do
        table.insert(toProcess, p)
    end
    for i = 1, #toProcess do
        processPlayerFlightVisuals(toProcess[i])
    end

    if next(flyingPlayers) == nil then
        syncRenderHandler()
    end
end

local function handleJumpControlDown()
    if not doubleJumpEnabled or isLocalFlying or isTakingOff then
        return
    end
    if type(GtasaFreeroamClient.isAnyOverlayOpen) == "function" and GtasaFreeroamClient.isAnyOverlayOpen() then
        return
    end
    if not canLocalPlayerFly() then
        return
    end
    if type(isPedWearingJetpack) == "function" and isPedWearingJetpack(localPlayer) then
        return
    end
    if type(getPedWeapon) == "function" and getPedWeapon(localPlayer) == 46 then
        return
    end
    local task = (type(getPedSimplestTask) == "function") and getPedSimplestTask(localPlayer) or ""
    if task ~= "TASK_SIMPLE_IN_AIR" then
        return
    end
    local _, _, vz = getElementVelocity(localPlayer)
    if (vz or 0) >= 0 then
        return
    end
    local now = getTickCount()
    if not inAirSinceTick then
        inAirSinceTick = now
        return
    end
    if (now - inAirSinceTick) <= DOUBLE_JUMP_MIN_AIR_MS then
        return
    end
    beginTakeoff(AIR_DOUBLE_JUMP_DELAY_MS)
end

local function handleElementDataChange(dataName, _oldVal, newVal)
    if dataName ~= "gtasa:superman" or not isElement(source) or getElementType(source) ~= "player" then
        return
    end
    if newVal == true then
        if type(isElementStreamedIn) ~= "function" or isElementStreamedIn(source) then
            flyingPlayers[source] = true
        end
    else
        if source == localPlayer then
            stopLocalSuperman(false)
            return
        end
        if flyingPlayers[source] then
            restorePlayerVisuals(source)
            flyingPlayers[source] = nil
        end
    end
    syncRenderHandler()
end

local function handleStreamIn()
    if isElement(source) and getElementType(source) == "player" then
        if getElementData(source, "gtasa:superman") == true then
            flyingPlayers[source] = true
            syncRenderHandler()
        end
    end
end

local function handleStreamOutOrQuit()
    if flyingPlayers[source] then
        restorePlayerVisuals(source)
        flyingPlayers[source] = nil
        syncRenderHandler()
    else
        playerRoll[source] = nil
        playerLastVel[source] = nil
        playerLastYaw[source] = nil
    end
end

addEventHandler("onClientResourceStart", resourceRoot, function()
    -- One-time scan for late-joiners; never called inside onClientRender
    local players = getElementsByType("player", root, true)
    for i = 1, #players do
        local p = players[i]
        if isElement(p) and getElementData(p, "gtasa:superman") == true then
            flyingPlayers[p] = true
        end
    end
    syncRenderHandler()

    addEventHandler("onClientElementDataChange", root, handleElementDataChange)
    addEventHandler("onClientElementStreamIn", root, handleStreamIn)
    addEventHandler("onClientElementStreamOut", root, handleStreamOutOrQuit)
    addEventHandler("onClientPlayerQuit", root, handleStreamOutOrQuit)

    addEventHandler("onClientPlayerDamage", localPlayer, function(_attacker, weapon)
        if weapon == 54 then
            if isLocalFlying or isTakingOff or (getTickCount() - lastLandingTick) <= FALL_DAMAGE_GRACE_MS then
                cancelEvent()
            end
        end
    end)

    addEventHandler("onClientPlayerWasted", localPlayer, function()
        stopLocalSuperman(true)
    end)

    bindKey("jump", "down", handleJumpControlDown)
    addCommandHandler("superman", function()
        GtasaFreeroamClient.toggleSuperman()
    end)
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    stopAirTrackTimer()
    stopLocalSuperman(false)
    for p, _ in pairs(flyingPlayers) do
        restorePlayerVisuals(p)
        flyingPlayers[p] = nil
    end
    playerRoll = {}
    playerLastVel = {}
    playerLastYaw = {}
    syncRenderHandler()
end)
