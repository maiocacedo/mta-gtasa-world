-- luacheck: globals root resourceRoot localPlayer GtasaFreeroamData GtasaFreeroamClient
-- luacheck: globals isElement getPedOccupiedVehicle getElementVelocity getElementHealth
-- luacheck: globals isVehicleDamageProof getVehicleName isPedDead getTickCount
-- luacheck: globals guiGetScreenSize dxDrawRectangle dxDrawText tocolor
-- luacheck: globals setPlayerHudComponentVisible addEventHandler removeEventHandler

GtasaFreeroamClient = GtasaFreeroamClient or {}

local speedoActive = false
local cachedVeh = nil
local cachedVehName = "Veiculo"
local lastNameCheckMs = 0

local renderSpeedometer

local function setSpeedoActive(active)
    local nextState = (active == true)
    if nextState == speedoActive then
        return
    end
    speedoActive = nextState
    if speedoActive then
        addEventHandler("onClientRender", root, renderSpeedometer)
        if type(setPlayerHudComponentVisible) == "function" then
            setPlayerHudComponentVisible("vehicle_name", false)
        end
    else
        removeEventHandler("onClientRender", root, renderSpeedometer)
        if type(setPlayerHudComponentVisible) == "function" then
            setPlayerHudComponentVisible("vehicle_name", true)
        end
        cachedVeh = nil
    end
end

function GtasaFreeroamClient.isSpeedometerActive()
    return speedoActive == true
end

renderSpeedometer = function()
    local veh = getPedOccupiedVehicle(localPlayer)
    if not isElement(veh) then
        setSpeedoActive(false)
        return
    end
    if type(isPedDead) == "function" and isPedDead(localPlayer) then
        return
    end
    if type(GtasaFreeroamClient.isMapOpen) == "function" and GtasaFreeroamClient.isMapOpen() then
        return
    end

    local now = getTickCount()
    if veh ~= cachedVeh or (now - lastNameCheckMs) >= 100 then
        cachedVeh = veh
        lastNameCheckMs = now
        cachedVehName = (type(getVehicleName) == "function" and getVehicleName(veh)) or "Veiculo"
    end

    local vx, vy, vz = getElementVelocity(veh)
    local speedKmh = GtasaFreeroamData.computeSpeedKmh(vx, vy, vz)
    local health = getElementHealth(veh) or 1000
    local hpRatio = GtasaFreeroamData.computeVehicleHealthRatio(health)
    local isProof = (type(isVehicleDamageProof) == "function" and isVehicleDamageProof(veh) == true)

    local barColor
    local headerText = cachedVehName
    local fillRatio = hpRatio
    if isProof then
        barColor = tocolor(90, 210, 255, 240)
        headerText = cachedVehName .. " [INDESTRUTIVEL]"
        fillRatio = 1.0
    elseif hpRatio > 0.60 then
        barColor = tocolor(80, 225, 110, 240)
    elseif hpRatio > 0.30 then
        barColor = tocolor(245, 190, 50, 240)
    else
        barColor = tocolor(235, 65, 65, 240)
    end

    local sw, sh = guiGetScreenSize()
    local boxW = 176
    local boxH = 64
    local bx = sw - 194
    local by = sh - 84

    dxDrawRectangle(bx, by, boxW, boxH, tocolor(14, 16, 22, 195))
    dxDrawText(
        headerText,
        bx + 8,
        by + 4,
        bx + boxW - 8,
        by + 20,
        tocolor(220, 230, 240, 235),
        0.85,
        "default-bold",
        "left",
        "center",
        true
    )
    dxDrawText(
        tostring(speedKmh),
        bx + 8,
        by + 18,
        bx + 114,
        by + 50,
        tocolor(255, 255, 255, 250),
        1.65,
        "default-bold",
        "right",
        "center"
    )
    dxDrawText(
        "KM/H",
        bx + 118,
        by + 26,
        bx + boxW - 8,
        by + 48,
        tocolor(175, 195, 215, 230),
        0.92,
        "default-bold",
        "left",
        "center"
    )

    local barX = bx + 8
    local barY = by + boxH - 12
    local barW = boxW - 16
    local barH = 6
    dxDrawRectangle(barX, barY, barW, barH, tocolor(45, 50, 62, 220))
    local fillW = math.floor(barW * fillRatio + 0.5)
    if fillW > 0 then
        dxDrawRectangle(barX, barY, fillW, barH, barColor)
    end
end

addEventHandler("onClientResourceStart", resourceRoot, function()
    addEventHandler("onClientPlayerVehicleEnter", localPlayer, function()
        setSpeedoActive(true)
    end)
    addEventHandler("onClientPlayerVehicleExit", localPlayer, function()
        setSpeedoActive(false)
    end)
    addEventHandler("onClientPlayerWasted", localPlayer, function()
        setSpeedoActive(false)
    end)

    if isElement(getPedOccupiedVehicle(localPlayer)) then
        setSpeedoActive(true)
    end
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    setSpeedoActive(false)
end)
