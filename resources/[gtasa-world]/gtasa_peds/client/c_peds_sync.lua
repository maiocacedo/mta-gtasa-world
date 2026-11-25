-- luacheck: globals root resourceRoot localPlayer source
-- luacheck: globals isElement isElementSyncer isPedDead getElementType getElementPosition getElementHealth
-- luacheck: globals getElementVelocity getVehicleOccupant getPedOccupiedVehicle setElementRotation
-- luacheck: globals setPedControlState setPedCameraRotation setPedAimTarget processLineOfSight getCameraMatrix
-- luacheck: globals addEvent addEventHandler removeEventHandler
-- luacheck: globals triggerServerEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals GtasaPedsData

local Data = GtasaPedsData
local syncedPeds = {}
local syncTimer = nil
local lastGunfireSentMs = -10000
local lastWaypointRequestByPed = {}
local lastDamageReportByPed = {}
local lastCamSentMs = -10000
local lastCamFwdX = nil
local lastCamFwdY = nil

local WAYPOINT_REACH_DIST = 2.0
local WAYPOINT_REQUEST_COOLDOWN_MS = 1000
local DAMAGE_REPORT_COOLDOWN_MS = 300
local MELEE_SPRINT_DIST = 2.5
local MELEE_PUNCH_DIST = 2.2
local SHOTGUN_SHOOT_RANGE = 18.0
local EXPLOSION_ALERT_RADIUS = 120
local CAMERA_YAW_SEND_COOLDOWN_MS = 500
local CAMERA_YAW_KEEPALIVE_MS = 4000
local CAMERA_YAW_DOT_THRESHOLD = 0.9659

addEvent("gtasa:pedSyncState", true)

local function clearPedControls(ped)
    if not isElement(ped) or type(setPedControlState) ~= "function" then
        return
    end
    setPedControlState(ped, "forwards", false)
    setPedControlState(ped, "walk", false)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "aim_weapon", false)
    setPedControlState(ped, "fire", false)
end

local function requestWaypointsThrottled(ped, nowMs)
    local lastReq = lastWaypointRequestByPed[ped]
    if not lastReq or (nowMs - lastReq) >= WAYPOINT_REQUEST_COOLDOWN_MS then
        lastWaypointRequestByPed[ped] = nowMs
        triggerServerEvent("gtasa:peds:requestWaypoints", resourceRoot, ped)
    end
end

local function applyPedMovementHeading(ped, st, dx, dy, isMoving)
    local heading = Data.computeHeadingMTA(dx, dy)
    if type(setPedCameraRotation) == "function" then
        local camRot = Data.computePedCameraRotation(dx, dy)
        setPedCameraRotation(ped, camRot)
        -- Only snap body rotation initially or while stationary; while walking/running
        -- GTA:SA smoothly aligns the ped to camera rotation without jitter/spinning.
        if not isMoving or not st.rotInitialized then
            setElementRotation(ped, 0, 0, heading)
            st.rotInitialized = true
        end
    else
        setElementRotation(ped, 0, 0, heading)
    end
end

local function updateWalkPed(ped, st, px, py, nowMs)
    local wps = st.waypoints
    if type(wps) ~= "table" or #wps == 0 then
        clearPedControls(ped)
        requestWaypointsThrottled(ped, nowMs)
        return
    end

    local idx = st.wpIdx or 1
    local wp = wps[idx]
    if not wp then
        requestWaypointsThrottled(ped, nowMs)
        clearPedControls(ped)
        return
    end

    local dx = wp.x - px
    local dy = wp.y - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    if dist <= WAYPOINT_REACH_DIST then
        idx = idx + 1
        st.wpIdx = idx
        wp = wps[idx]
        if not wp then
            requestWaypointsThrottled(ped, nowMs)
            clearPedControls(ped)
            return
        end
        dx = wp.x - px
        dy = wp.y - py
    end

    applyPedMovementHeading(ped, st, dx, dy, true)
    setPedControlState(ped, "forwards", true)
    setPedControlState(ped, "walk", true)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "aim_weapon", false)
    setPedControlState(ped, "fire", false)
end

local function updateFleePed(ped, st, px, py)
    local tx = tonumber(st.threatX) or px
    local ty = tonumber(st.threatY) or py
    local dx = px - tx
    local dy = py - ty
    if dx == 0 and dy == 0 then
        dx = 1
    end

    applyPedMovementHeading(ped, st, dx, dy, true)
    setPedControlState(ped, "forwards", true)
    setPedControlState(ped, "walk", false)
    setPedControlState(ped, "sprint", true)
    setPedControlState(ped, "aim_weapon", false)
    setPedControlState(ped, "fire", false)
end

local function updateMeleePed(ped, st, px, py, nowMs)
    local target = st.target
    if not isElement(target) or isPedDead(target) then
        clearPedControls(ped)
        return
    end

    if nowMs < (st.staggerUntilMs or 0) then
        st.punchActive = false
        setPedControlState(ped, "fire", false)
        setPedControlState(ped, "forwards", false)
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "aim_weapon", false)
        return
    end

    local tx, ty = getElementPosition(target)
    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    applyPedMovementHeading(ped, st, dx, dy, true)
    setPedControlState(ped, "aim_weapon", false)

    if dist > MELEE_SPRINT_DIST then
        st.punchActive = false
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", true)
        setPedControlState(ped, "fire", false)
    elseif dist >= MELEE_PUNCH_DIST then
        st.punchActive = false
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "fire", false)
    else
        setPedControlState(ped, "forwards", false)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", false)
        local cooldownMs = Data.MELEE_PUNCH_COOLDOWN_MS or 700
        if not st.punchActive and nowMs >= (st.nextPunchAtMs or 0) then
            st.punchActive = true
            st.nextPunchAtMs = nowMs + cooldownMs
            setPedControlState(ped, "fire", true)
        else
            st.punchActive = false
            setPedControlState(ped, "fire", false)
        end
    end
end

local function updateGunPed(ped, st, px, py, pz, nowMs)
    local target = st.target
    if not isElement(target) or isPedDead(target) then
        clearPedControls(ped)
        return
    end

    local tx, ty, tz = getElementPosition(target)
    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    local shootRange = (st.weaponId == 25) and SHOTGUN_SHOOT_RANGE or (Data.GUN_SHOOT_RANGE or 32.0)

    local hasLOS = true
    if type(processLineOfSight) == "function" then
        local hit, _, _, _, hitElem = processLineOfSight(
            px,
            py,
            (tonumber(pz) or 0) + 0.65,
            tx,
            ty,
            (tonumber(tz) or 0) + 0.55,
            true,
            true,
            false,
            true,
            false,
            false,
            false,
            false,
            ped
        )
        local tVeh = type(getPedOccupiedVehicle) == "function" and getPedOccupiedVehicle(target) or false
        hasLOS = (not hit) or (hitElem == target) or (isElement(tVeh) and hitElem == tVeh)
    end

    if dist > shootRange or not hasLOS then
        st.burstTick = 0
        applyPedMovementHeading(ped, st, dx, dy, true)
        setPedControlState(ped, "aim_weapon", false)
        setPedControlState(ped, "fire", false)
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", dist > 10.0)
        return
    end

    local heading = Data.computeHeadingMTA(dx, dy)
    if type(setPedCameraRotation) == "function" then
        setPedCameraRotation(ped, Data.computePedCameraRotation(dx, dy))
    end
    setElementRotation(ped, 0, 0, heading)
    st.rotInitialized = true

    local ax, ay, az = Data.computeGunAimPoint(tx, ty, tz, st.aimSeed, nowMs, dist)
    if type(setPedAimTarget) == "function" then
        setPedAimTarget(ped, ax, ay, az)
    end

    setPedControlState(ped, "forwards", dist > 16.0)
    setPedControlState(ped, "walk", false)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "aim_weapon", true)

    local elapsed = nowMs - (st.localCombatStartedAt or nowMs)
    local drawDelay = Data.ARMED_DRAW_DELAY_MS or 900
    if elapsed < drawDelay then
        setPedControlState(ped, "fire", false)
        return
    end

    st.burstTick = (st.burstTick or 0) + 1
    local isSmg = (st.weaponId == 28 or st.weaponId == 32)
    local shouldFire
    if isSmg then
        shouldFire = ((st.burstTick - 1) % 5) < 3
    else
        shouldFire = ((st.burstTick - 1) % 2) == 0
    end
    setPedControlState(ped, "fire", shouldFire)
end

local function maybeSendCameraYaw(nowMs)
    if type(getCameraMatrix) ~= "function" or type(triggerServerEvent) ~= "function" then
        return
    end
    if (nowMs - lastCamSentMs) < CAMERA_YAW_SEND_COOLDOWN_MS then
        return
    end
    local cx, cy, _, lx, ly = getCameraMatrix()
    if type(cx) ~= "number" or type(cy) ~= "number" or type(lx) ~= "number" or type(ly) ~= "number" then
        return
    end
    local dx = lx - cx
    local dy = ly - cy
    local len = math.sqrt((dx * dx) + (dy * dy))
    if len <= 1e-4 or len ~= len or len == math.huge then
        return
    end
    local fx = dx / len
    local fy = dy / len
    local shouldSend = (lastCamFwdX == nil or lastCamFwdY == nil)
    if not shouldSend then
        local dot = (fx * lastCamFwdX) + (fy * lastCamFwdY)
        if dot < CAMERA_YAW_DOT_THRESHOLD or (nowMs - lastCamSentMs) >= CAMERA_YAW_KEEPALIVE_MS then
            shouldSend = true
        end
    end
    if shouldSend then
        lastCamSentMs = nowMs
        lastCamFwdX = fx
        lastCamFwdY = fy
        triggerServerEvent("gtasa:peds:updateCameraYaw", resourceRoot, fx, fy)
    end
end

local function runClientSyncTick()
    if type(isElementSyncer) ~= "function" or type(setPedControlState) ~= "function" then
        return
    end
    local nowMs = getTickCount()
    maybeSendCameraYaw(nowMs)
    local toRemove = {}

    for ped, st in pairs(syncedPeds) do
        if not isElement(ped) or isPedDead(ped) then
            if isElement(ped) then
                clearPedControls(ped)
            end
            table.insert(toRemove, ped)
        elseif isElementSyncer(ped) then
            local curHp = (type(getElementHealth) == "function") and getElementHealth(ped) or nil
            if type(curHp) == "number" then
                if type(st.lastHealth) == "number" and curHp < st.lastHealth then
                    st.staggerUntilMs = nowMs + (Data.MELEE_STAGGER_MS or 750)
                end
                st.lastHealth = curHp
            end
            local px, py, pz = getElementPosition(ped)
            if st.mode == "walk" then
                updateWalkPed(ped, st, px, py, nowMs)
            elseif st.mode == "flee" then
                updateFleePed(ped, st, px, py)
            elseif st.mode == "fight_melee" then
                updateMeleePed(ped, st, px, py, nowMs)
            elseif st.mode == "fight_gun" then
                updateGunPed(ped, st, px, py, pz, nowMs)
            else
                clearPedControls(ped)
            end
        end
    end

    for i = 1, #toRemove do
        local ped = toRemove[i]
        syncedPeds[ped] = nil
        lastWaypointRequestByPed[ped] = nil
        lastDamageReportByPed[ped] = nil
    end
end

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function selectWalkWaypointIndex(waypoints, px, py)
    if type(waypoints) ~= "table" or #waypoints == 0 then
        return 1
    end
    if not isFiniteNumber(px) or not isFiniteNumber(py) then
        return 1
    end

    local nearestIdx = 1
    local bestDistSq = math.huge
    for i = 1, #waypoints do
        local wp = waypoints[i]
        if type(wp) == "table" and isFiniteNumber(wp.x) and isFiniteNumber(wp.y) then
            local dx = wp.x - px
            local dy = wp.y - py
            local dSq = (dx * dx) + (dy * dy)
            if dSq < bestDistSq then
                bestDistSq = dSq
                nearestIdx = i
            end
        end
    end

    local reachSq = WAYPOINT_REACH_DIST * WAYPOINT_REACH_DIST
    local idx = nearestIdx
    while idx <= #waypoints do
        local cur = waypoints[idx]
        if type(cur) ~= "table" or not isFiniteNumber(cur.x) or not isFiniteNumber(cur.y) then
            idx = idx + 1
        else
            local dx = cur.x - px
            local dy = cur.y - py
            if ((dx * dx) + (dy * dy)) <= reachSq then
                idx = idx + 1
            elseif idx < #waypoints then
                local nxt = waypoints[idx + 1]
                if type(nxt) == "table" and isFiniteNumber(nxt.x) and isFiniteNumber(nxt.y) then
                    local segX = nxt.x - cur.x
                    local segY = nxt.y - cur.y
                    local relX = px - cur.x
                    local relY = py - cur.y
                    if ((relX * segX) + (relY * segY)) > 0 then
                        idx = idx + 1
                    else
                        break
                    end
                else
                    break
                end
            else
                if #waypoints >= 2 then
                    local prev = waypoints[idx - 1]
                    if type(prev) == "table" and isFiniteNumber(prev.x) and isFiniteNumber(prev.y) then
                        local segX = cur.x - prev.x
                        local segY = cur.y - prev.y
                        local relX = px - cur.x
                        local relY = py - cur.y
                        if ((relX * segX) + (relY * segY)) > 0 then
                            idx = idx + 1
                        end
                    end
                end
                break
            end
        end
    end

    return idx
end

local function handlePedSyncState(packet)
    if type(packet) ~= "table" or not isElement(packet.ped) then
        return
    end
    local ped = packet.ped
    if packet.mode == "despawn" then
        clearPedControls(ped)
        syncedPeds[ped] = nil
        lastWaypointRequestByPed[ped] = nil
        lastDamageReportByPed[ped] = nil
        return
    end

    local prev = syncedPeds[ped]
    local mode = packet.mode or "walk"
    local waypoints = packet.waypoints or {}
    local wpIdx = 1
    if mode == "walk" and #waypoints > 0 then
        local px, py = getElementPosition(ped)
        wpIdx = selectWalkWaypointIndex(waypoints, px, py)
    end

    local nowMs = getTickCount()
    local localCombatStartedAt = nil
    local burstTick = 0
    if mode == "fight_gun" then
        if prev and prev.mode == "fight_gun" and prev.serverCombatStartedAt == packet.combatStartedAt then
            localCombatStartedAt = prev.localCombatStartedAt
            burstTick = prev.burstTick or 0
        elseif type(packet.combatElapsedMs) == "number" then
            localCombatStartedAt = nowMs - math.max(0, packet.combatElapsedMs)
        elseif type(packet.combatStartedAt) == "number"
            and packet.combatStartedAt <= nowMs
            and (nowMs - packet.combatStartedAt) <= (Data.COMBAT_TIMEOUT_MS or 30000) then
            localCombatStartedAt = packet.combatStartedAt
        else
            localCombatStartedAt = nowMs
        end
    end

    local keepMelee = (prev ~= nil) and (prev.mode == "fight_melee") and (mode == "fight_melee")
    local initialHp = (type(getElementHealth) == "function") and getElementHealth(ped) or nil

    syncedPeds[ped] = {
        ped = ped,
        mode = mode,
        waypoints = waypoints,
        wpIdx = wpIdx,
        target = packet.target,
        threatX = packet.threatX,
        threatY = packet.threatY,
        weaponId = packet.weaponId,
        serverCombatStartedAt = packet.combatStartedAt,
        localCombatStartedAt = localCombatStartedAt,
        burstTick = burstTick,
        aimSeed = (prev and prev.aimSeed) or ((math.floor(nowMs) % 997) + 1),
        seq = packet.seq or 1,
        punchActive = keepMelee and (prev.punchActive == true) or false,
        nextPunchAtMs = keepMelee and prev.nextPunchAtMs or 0,
        staggerUntilMs = prev and prev.staggerUntilMs or nil,
        lastHealth = (prev and prev.lastHealth ~= nil) and prev.lastHealth or initialHp,
    }
end

local function handleClientPedDamage(attacker, weapon, _bodypart, loss)
    local ped = source
    if not isElement(ped) or getElementType(ped) ~= "ped" or isPedDead(ped) then
        return
    end
    local numLoss = tonumber(loss) or 0
    if numLoss <= 0 then
        return
    end

    local nowMs = getTickCount()
    local st = syncedPeds[ped]
    if st then
        st.staggerUntilMs = nowMs + (Data.MELEE_STAGGER_MS or 750)
        if type(getElementHealth) == "function" then
            local curHp = getElementHealth(ped)
            if type(curHp) == "number" then
                st.lastHealth = math.max(0, curHp - numLoss)
            end
        end
    end

    if not isElement(localPlayer) or isPedDead(localPlayer) then
        return
    end

    local damageKind
    local numWeapon = tonumber(weapon) or 0
    if attacker == localPlayer then
        if numWeapon >= 0 and numWeapon <= 15 then
            damageKind = "melee"
        elseif numWeapon == 51 then
            damageKind = "explosion"
        else
            damageKind = "gunfire"
        end
    elseif isElement(attacker)
        and getElementType(attacker) == "vehicle"
        and getVehicleOccupant(attacker, 0) == localPlayer then
        local vx, vy, vz = getElementVelocity(attacker)
        vx = tonumber(vx) or 0
        vy = tonumber(vy) or 0
        vz = tonumber(vz) or 0
        local speedKmh = math.sqrt((vx * vx) + (vy * vy) + (vz * vz)) * 180.0
        local minSpeed = Data.RUNOVER_MIN_SPEED_KMH or 20.0
        local minLoss = Data.RUNOVER_MIN_LOSS or 10.0
        if speedKmh < minSpeed and numLoss < minLoss then
            return
        end
        damageKind = "runover"
    else
        return
    end

    local lastSent = lastDamageReportByPed[ped]
    if lastSent ~= nil and (nowMs - lastSent) < DAMAGE_REPORT_COOLDOWN_MS then
        return
    end
    lastDamageReportByPed[ped] = nowMs
    triggerServerEvent("gtasa:peds:reportPedDamage", resourceRoot, ped, damageKind, numWeapon, numLoss)
end

local function notifyServerGunfire(alertType, ex, ey, ez)
    local nowMs = getTickCount()
    if (nowMs - lastGunfireSentMs) < Data.GUNFIRE_THROTTLE_MS then
        return
    end
    lastGunfireSentMs = nowMs
    if alertType == "explosion" and isFiniteNumber(ex) and isFiniteNumber(ey) then
        triggerServerEvent(
            "gtasa:peds:reportGunfire",
            resourceRoot,
            "explosion",
            ex,
            ey,
            isFiniteNumber(ez) and ez or 0
        )
    else
        triggerServerEvent("gtasa:peds:reportGunfire", resourceRoot, "gunfire")
    end
end

local function handleClientWeaponFire(weapon)
    if type(weapon) == "number" and weapon >= 22 and weapon <= 39 then
        notifyServerGunfire("gunfire")
    elseif type(weapon) == "number" and (weapon == 16 or weapon == 18) then
        notifyServerGunfire("gunfire")
    end
end

local function handleClientExplosion(ex, ey, ez)
    if not isFiniteNumber(ex) or not isFiniteNumber(ey) then
        return
    end
    if isElement(localPlayer) then
        local lx, ly = getElementPosition(localPlayer)
        local dx = ex - lx
        local dy = ey - ly
        if ((dx * dx) + (dy * dy)) > (EXPLOSION_ALERT_RADIUS * EXPLOSION_ALERT_RADIUS) then
            return
        end
    end
    notifyServerGunfire("explosion", ex, ey, ez)
end

local function handleClientElementDestroy()
    local ped = source
    syncedPeds[ped] = nil
    lastWaypointRequestByPed[ped] = nil
    lastDamageReportByPed[ped] = nil
end

local handleClientResourceStop
handleClientResourceStop = function()
    if syncTimer and isTimer(syncTimer) then
        killTimer(syncTimer)
        syncTimer = nil
    end
    for ped, _ in pairs(syncedPeds) do
        clearPedControls(ped)
    end
    syncedPeds = {}
    lastWaypointRequestByPed = {}
    lastDamageReportByPed = {}
    lastCamSentMs = -10000
    lastCamFwdX = nil
    lastCamFwdY = nil

    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:pedSyncState", resourceRoot, handlePedSyncState)
        removeEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
        if localPlayer then
            removeEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
        end
        removeEventHandler("onClientExplosion", root, handleClientExplosion)
        removeEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
        removeEventHandler("onClientResourceStop", resourceRoot, handleClientResourceStop)
    end
end

syncTimer = setTimer(runClientSyncTick, Data.SYNC_TICK_MS, 0)

addEventHandler("gtasa:pedSyncState", resourceRoot, handlePedSyncState)
addEventHandler("onClientPedDamage", resourceRoot, handleClientPedDamage)
if localPlayer then
    addEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
end
addEventHandler("onClientExplosion", root, handleClientExplosion)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientResourceStop", resourceRoot, handleClientResourceStop, false)
