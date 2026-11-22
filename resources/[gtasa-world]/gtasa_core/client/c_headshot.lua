-- luacheck: globals root resourceRoot source
-- luacheck: globals isElement getElementType isPedDead isElementSyncer
-- luacheck: globals setElementVelocity setPedAnimation isElementSyncer
-- luacheck: globals addEvent addEventHandler removeEventHandler

addEvent("gtasa:core:applyKnockback", true)

local function handleApplyKnockback(ped, vx, vy, vz, animBlock, animName)
    if not isElement(ped) or getElementType(ped) ~= "ped" then
        return
    end
    if type(isElementSyncer) == "function" and not isElementSyncer(ped) then
        return
    end
    local nvx = tonumber(vx)
    local nvy = tonumber(vy)
    local nvz = tonumber(vz)
    if nvx == nil or nvy == nil or nvz == nil then
        return
    end
    if type(setElementVelocity) == "function" then
        setElementVelocity(ped, nvx, nvy, nvz)
    end
    if not isPedDead(ped)
        and type(setPedAnimation) == "function"
        and type(animBlock) == "string"
        and type(animName) == "string"
    then
        setPedAnimation(ped, animBlock, animName, 1200, false, true, false, false)
    end
end

local handleClientResourceStop
handleClientResourceStop = function()
    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:core:applyKnockback", resourceRoot, handleApplyKnockback)
        removeEventHandler("onClientResourceStop", resourceRoot, handleClientResourceStop)
    end
end

addEventHandler("gtasa:core:applyKnockback", resourceRoot, handleApplyKnockback, false)
addEventHandler("onClientResourceStop", resourceRoot, handleClientResourceStop, false)
