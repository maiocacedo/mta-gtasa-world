-- luacheck: globals root resourceRoot resource exports source client eventName this os
-- luacheck: globals getRootElement getResourceRootElement getThisResource getResourceFromName getResourceName
-- luacheck: globals createElement createPed createVehicle createMarker createBlip destroyElement isElement
-- luacheck: globals getElementType getElementsByType getElementPosition setElementPosition getElementRotation
-- luacheck: globals setElementRotation getElementVelocity setElementVelocity getElementInterior setElementInterior
-- luacheck: globals getElementDimension setElementDimension getElementHealth setElementHealth getPedArmor setPedArmor
-- luacheck: globals getElementModel setElementModel getElementData setElementData removeElementData getElementSyncer
-- luacheck: globals setElementSyncer isElementInWater isPedDead killPed warpPedIntoVehicle removePedFromVehicle
-- luacheck: globals getPedOccupiedVehicle getPedOccupiedVehicleSeat getVehicleOccupants getVehicleOccupant
-- luacheck: globals fixVehicle setVehicleColor getVehicleColor setVehicleDamageProof getPlayerName getPlayerSerial
-- luacheck: globals getPlayerMoney setPlayerMoney givePlayerMoney takePlayerMoney getPlayerWantedLevel
-- luacheck: globals setPlayerWantedLevel giveWeapon takeWeapon takeAllWeapons getPedWeapon getPedTotalAmmo
-- luacheck: globals getPedWeaponSlot setPedWeaponSlot spawnPlayer fadeCamera setCameraTarget setPedAnimation
-- luacheck: globals getPlayerAccount getAccountName isGuestAccount aclGetGroup isObjectInACLGroup
-- luacheck: globals hasObjectPermissionTo addEvent addEventHandler removeEventHandler cancelEvent wasEventCancelled
-- luacheck: globals triggerEvent triggerClientEvent triggerServerEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals addCommandHandler removeCommandHandler outputChatBox outputDebugString setTime getTime
-- luacheck: globals setWeather getWeather setMinuteDuration getMinuteDuration get set fileExists fileOpen
-- luacheck: globals fileGetSize fileRead fileIsEOF fileClose dbConnect dbExec dbQuery dbPoll dbFree call
local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")

local describe = runner.describe
local it = runner.it
local beforeEach = runner.beforeEach
local afterEach = runner.afterEach

local assert_eq = runner.assert_eq
local assert_neq = runner.assert_neq
local assert_true = runner.assert_true
local assert_false = runner.assert_false
local assert_nil = runner.assert_nil
local assert_not_nil = runner.assert_not_nil
local assert_near = runner.assert_near
local assert_match = runner.assert_match
local assert_error = runner.assert_error

local function finalizeDirectRun(summary)
    if not _G.__RUN_TESTS_ACTIVE and summary.failed > 0 then
        os.exit(1)
    end
end

describe("test_runner", function()
    it("supports assertions for primitives, tables, floats, patterns, and errors", function()
        assert_eq(1 + 1, 2, "integer equality")
        assert_eq({ a = 1, b = { 2, 3 } }, { a = 1, b = { 2, 3 } }, "deep table equality")
        assert_neq(1, 2, "primitive inequality")
        assert_neq({ a = 1 }, { a = 2 }, "table inequality")
        assert_true(true, "boolean true")
        assert_false(false, "boolean false")
        assert_nil(nil, "nil value")
        assert_not_nil("ok", "non-nil value")
        assert_near(3.14159, 3.1416, 0.001, "float tolerance")
        assert_match("gtasa_core loaded", "gtasa_%a+", "pattern match")
        assert_error(function()
            error("boom: invalid arg")
        end, "invalid arg", "expected error match")
    end)

    it("captures failures without aborting subsequent tests and resets state", function()
        local sub = runner.new({ quiet = true })
        local log = {}

        sub.describe("sub suite", function()
            sub.beforeEach(function()
                table.insert(log, "before")
            end)
            sub.afterEach(function()
                table.insert(log, "after")
            end)
            sub.it("passing case", function()
                table.insert(log, "pass")
                sub.assert_eq(10, 10)
            end)
            sub.it("failing case", function()
                table.insert(log, "fail")
                sub.assert_eq(10, 20, "intentional failure")
            end)
            sub.it("runs after failure", function()
                table.insert(log, "after_fail")
                sub.assert_true(true)
            end)
        end)

        local summary = sub.getSummary()
        assert_eq(summary.passed, 2)
        assert_eq(summary.failed, 1)
        assert_eq(#summary.failures, 1)
        assert_match(summary.failures[1].error, "intentional failure")
        assert_eq(log, { "before", "pass", "after", "before", "fail", "after", "before", "after_fail", "after" })

        sub.reset()
        local cleared = sub.getSummary()
        assert_eq(cleared.passed, 0)
        assert_eq(cleared.failed, 0)
        assert_eq(#cleared.failures, 0)
    end)
end)

describe("mta_mock", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    afterEach(function()
        mock.reset()
    end)

    it("installs globals and manages element creation, properties, and destruction", function()
        assert_eq(mock.installGlobals(), mock)
        assert_true(isElement(root))
        assert_eq(getElementType(root), "root")
        assert_true(isElement(resourceRoot))

        local ped = createPed(105, 10, 20, 30, 90)
        local veh = createVehicle(560, 100, 200, 15, 0, 0, 180)
        local marker = createMarker(1, 2, 3, "cylinder", 2.5, 255, 255, 0, 150)
        local blip = createBlip(1, 2, 3, 41)
        local custom = createElement("gtasa_store", "store_1")

        assert_true(isElement(ped))
        assert_true(isElement(blip))
        assert_eq(getElementType(blip), "blip")
        assert_eq(getElementType(ped), "ped")
        assert_eq(getElementModel(ped), 105)
        assert_eq(#getElementsByType("ped"), 1)
        assert_eq(#getElementsByType("vehicle"), 1)
        assert_eq(#getElementsByType("marker"), 1)
        assert_eq(#getElementsByType("blip"), 1)
        assert_eq(#getElementsByType("gtasa_store"), 1)
        assert_not_nil(custom)

        setElementPosition(ped, 11, 22, 33)
        local x, y, z = getElementPosition(ped)
        assert_eq({ x, y, z }, { 11, 22, 33 })

        setElementRotation(veh, 1, 2, 3)
        local rx, ry, rz = getElementRotation(veh)
        assert_eq({ rx, ry, rz }, { 1, 2, 3 })

        setElementVelocity(veh, 0.5, 0.25, 0)
        local vx, vy, vz = getElementVelocity(veh)
        assert_eq({ vx, vy, vz }, { 0.5, 0.25, 0 })

        setElementInterior(ped, 5, 50, 60, 70)
        assert_eq(getElementInterior(ped), 5)
        local ix, iy, iz = getElementPosition(ped)
        assert_eq({ ix, iy, iz }, { 50, 60, 70 })

        setElementDimension(ped, 2)
        assert_eq(getElementDimension(ped), 2)

        setElementHealth(ped, 75)
        assert_eq(getElementHealth(ped), 75)
        setPedArmor(ped, 50)
        assert_eq(getPedArmor(ped), 50)
        setElementModel(ped, 107)
        assert_eq(getElementModel(ped), 107)

        setElementData(ped, "role", "gangster")
        assert_eq(getElementData(ped, "role"), "gangster")
        removeElementData(ped, "role")
        assert_false(getElementData(ped, "role"))

        local p1 = mock.createPlayer("CJ", "SERIAL_CJ")
        mock.setElementSyncer(ped, p1)
        assert_eq(getElementSyncer(ped), p1)
        assert_false(isElementInWater(ped))
        mock.setElementInWater(ped, true)
        assert_true(isElementInWater(ped))

        killPed(ped)
        assert_true(isPedDead(ped))
        assert_eq(getElementHealth(ped), 0)

        assert_true(destroyElement(marker))
        assert_false(isElement(marker))
        assert_eq(#getElementsByType("marker"), 0)

        mock.reset()
        assert_false(isElement(ped))
        assert_false(isElement(veh))
        assert_eq(#getElementsByType("ped"), 0)
    end)

    it("handles vehicle seats 0, 1, 2, occupants, repair, color, and damage proof", function()
        local veh = createVehicle(560, 0, 0, 3)
        local p0 = mock.createPlayer("Driver", "SER0")
        local p1 = mock.createPlayer("Pass1", "SER1")
        local p2 = mock.createPlayer("Pass2", "SER2")

        assert_true(warpPedIntoVehicle(p0, veh, 0))
        assert_true(warpPedIntoVehicle(p1, veh, 1))
        assert_true(warpPedIntoVehicle(p2, veh, 2))

        assert_eq(getPedOccupiedVehicle(p0), veh)
        assert_eq(getPedOccupiedVehicleSeat(p0), 0)
        assert_eq(getPedOccupiedVehicleSeat(p1), 1)
        assert_eq(getPedOccupiedVehicleSeat(p2), 2)

        assert_eq(getVehicleOccupant(veh, 0), p0)
        assert_eq(getVehicleOccupant(veh, 1), p1)
        assert_eq(getVehicleOccupant(veh, 2), p2)

        local occ = getVehicleOccupants(veh)
        assert_eq(occ[0], p0)
        assert_eq(occ[1], p1)
        assert_eq(occ[2], p2)

        assert_true(removePedFromVehicle(p1))
        assert_false(getPedOccupiedVehicle(p1))
        assert_false(getVehicleOccupant(veh, 1))

        setElementHealth(veh, 350)
        fixVehicle(veh)
        assert_eq(getElementHealth(veh), 1000)

        setVehicleColor(veh, 255, 0, 0, 0, 0, 255)
        local r1, g1, b1, r2, g2, b2 = getVehicleColor(veh, true)
        assert_eq({ r1, g1, b1, r2, g2, b2 }, { 255, 0, 0, 0, 0, 255 })
        assert_true(setVehicleDamageProof(veh, true))
    end)

    it("manages player money, wanted level, weapons, spawn, and camera", function()
        local player = mock.createPlayer("Sweet", "SER_SWEET", { money = 500, wantedLevel = 1 })
        assert_eq(getPlayerName(player), "Sweet")
        assert_eq(getPlayerSerial(player), "SER_SWEET")
        assert_eq(getPlayerMoney(player), 500)
        assert_eq(getPlayerWantedLevel(player), 1)

        givePlayerMoney(player, 250)
        assert_eq(getPlayerMoney(player), 750)
        takePlayerMoney(player, 100)
        assert_eq(getPlayerMoney(player), 650)
        setPlayerMoney(player, 1000)
        assert_eq(getPlayerMoney(player), 1000)

        setPlayerWantedLevel(player, 4)
        assert_eq(getPlayerWantedLevel(player), 4)

        giveWeapon(player, 24, 50, true)
        assert_eq(getPedWeaponSlot(player), 2)
        assert_eq(getPedWeapon(player), 24)
        assert_eq(getPedTotalAmmo(player), 50)
        giveWeapon(player, 31, 120, false)
        assert_eq(getPedWeapon(player, 5), 31)
        assert_eq(getPedTotalAmmo(player, 5), 120)
        setPedWeaponSlot(player, 5)
        assert_eq(getPedWeapon(player), 31)

        takeWeapon(player, 24)
        assert_eq(getPedWeapon(player, 2), 0)
        takeAllWeapons(player)
        assert_eq(getPedWeapon(player, 5), 0)

        spawnPlayer(player, 2495.3, -1688.2, 13.5, 90, 0, 0, 0)
        local px, py, pz = getElementPosition(player)
        assert_eq({ px, py, pz }, { 2495.3, -1688.2, 13.5 })
        assert_true(fadeCamera(player, true, 1.0))
        assert_true(setCameraTarget(player, player))
        assert_true(setPedAnimation(player, "ROB_Bank", "SHP_HandsUp_Scr"))
    end)

    it("dispatches events, restores source after nested triggerEvent, and logs client events", function()
        local elemA = createElement("dummy")
        local elemB = createElement("dummy")
        local outerSourceBefore = "sentinel"
        source = outerSourceBefore

        local seenSources = {}
        addEvent("gtasa:testOuter", true)
        addEvent("gtasa:testInner", true)

        local function innerHandler(val)
            table.insert(seenSources, { where = "inner", src = source, val = val })
        end
        addEventHandler("gtasa:testInner", root, innerHandler)

        addEventHandler("gtasa:testOuter", elemA, function(val)
            table.insert(seenSources, { where = "outer_before", src = source, val = val })
            triggerEvent("gtasa:testInner", elemB, val + 1)
            table.insert(seenSources, { where = "outer_after", src = source, val = val })
        end)

        assert_true(triggerEvent("gtasa:testOuter", elemA, 10))
        assert_eq(source, outerSourceBefore)
        assert_eq(#seenSources, 3)
        assert_eq(seenSources[1].src, elemA)
        assert_eq(seenSources[2].src, elemB)
        assert_eq(seenSources[2].val, 11)
        assert_eq(seenSources[3].src, elemA)

        removeEventHandler("gtasa:testInner", root, innerHandler)
        addEventHandler("gtasa:testInner", root, function()
            cancelEvent()
        end)
        assert_false(triggerEvent("gtasa:testInner", elemB))

        local p1 = mock.createPlayer("Rider", "SER_R")
        triggerClientEvent(p1, "gtasa:npcSyncState", elemA, { 1, 2 })
        triggerClientEvent("gtasa:globalNotify", root, "hello")
        local clientEvents = mock.getClientEvents()
        assert_eq(#clientEvents, 2)
        assert_eq(clientEvents[1].target, p1)
        assert_eq(clientEvents[1].name, "gtasa:npcSyncState")
        assert_eq(clientEvents[2].target, root)
        assert_eq(clientEvents[2].name, "gtasa:globalNotify")
    end)

    it("executes finite, infinite, and cancelled timers chronologically on advanceTime", function()
        local events = {}
        assert_eq(getTickCount(), 0)

        local tOnce = setTimer(function(tag)
            table.insert(events, { tag = tag, tick = getTickCount() })
        end, 100, 1, "once")

        local tRepeat = setTimer(function(tag)
            table.insert(events, { tag = tag, tick = getTickCount() })
        end, 150, 0, "repeat")

        local tKill = setTimer(function()
            table.insert(events, { tag = "killed", tick = getTickCount() })
        end, 120, 1)

        assert_true(isTimer(tOnce))
        assert_true(isTimer(tRepeat))
        assert_true(killTimer(tKill))
        assert_false(isTimer(tKill))

        mock.advanceTime(350)
        assert_eq(getTickCount(), 350)
        assert_false(isTimer(tOnce))
        assert_true(isTimer(tRepeat))
        assert_eq(events, {
            { tag = "once", tick = 100 },
            { tag = "repeat", tick = 150 },
            { tag = "repeat", tick = 300 },
        })
    end)

    it("supports commands, chat/debug logs, accounts, and ACL permissions", function()
        local admin = mock.createPlayer("AdminUser", "SER_ADM")
        local guest = mock.createPlayer("GuestUser", "SER_GST")

        assert_true(isGuestAccount(getPlayerAccount(guest)))
        mock.setPlayerAccount(admin, "admin_acc")
        assert_false(isGuestAccount(getPlayerAccount(admin)))
        assert_eq(getAccountName(getPlayerAccount(admin)), "admin_acc")

        mock.setPlayerACLGroup(admin, "Admin", true)
        assert_true(isObjectInACLGroup("user.admin_acc", aclGetGroup("Admin")))
        assert_false(isObjectInACLGroup("user.guest", aclGetGroup("Admin")))
        assert_true(hasObjectPermissionTo(admin, "general.adminpanel", false))
        assert_false(hasObjectPermissionTo(guest, "general.adminpanel", false))
        assert_true(hasObjectPermissionTo(guest, "general.adminpanel"))

        local called = {}
        local function onGtasaCmd(plr, cmd, arg1, arg2)
            table.insert(called, { plr = plr, cmd = cmd, arg1 = arg1, arg2 = arg2 })
            outputChatBox("ok: " .. tostring(arg1), plr)
            outputDebugString("debug cmd", 3)
        end
        addCommandHandler("gtasa", onGtasaCmd)

        mock.executeCommand(admin, "gtasa", "set", "traffic_density")
        assert_eq(#called, 1)
        assert_eq(called[1].arg1, "set")
        assert_eq(called[1].arg2, "traffic_density")
        assert_eq(#mock.getChatLog(), 1)
        assert_eq(mock.getChatLog()[1].text, "ok: set")
        assert_eq(#mock.getDebugLog(), 1)

        removeCommandHandler("gtasa", onGtasaCmd)
        mock.executeCommand(admin, "gtasa", "status")
        assert_eq(#called, 1)
    end)

    it("handles parameterized SQLite queries and setDbFailMode fallback", function()
        local db = dbConnect("sqlite", ":/gtasa_world.db")
        assert_not_nil(db)

        assert_true(dbExec(db, [[
            CREATE TABLE IF NOT EXISTS players (
                account_key TEXT PRIMARY KEY,
                last_nick TEXT,
                money INTEGER,
                x REAL
            )
        ]]))

        assert_true(dbExec(
            db,
            "INSERT OR REPLACE INTO players (account_key, last_nick, money, x) VALUES (?, ?, ?, ?)",
            "SER_1",
            "CJ",
            500,
            2495.3
        ))

        local qh = dbQuery(db, "SELECT account_key, last_nick, money, x FROM players WHERE account_key = ?", "SER_1")
        local rows, numAffected, lastId = dbPoll(qh, -1)
        assert_eq(#rows, 1)
        assert_eq(rows[1].last_nick, "CJ")
        assert_eq(rows[1].money, 500)
        assert_near(rows[1].x, 2495.3, 0.001)
        assert_eq(type(numAffected), "number")
        assert_eq(type(lastId), "number")
        assert_false(dbPoll(qh, -1))
        assert_false(dbFree(qh))

        assert_true(dbExec(db, "UPDATE players SET money = ? WHERE account_key = ?", 900, "SER_1"))
        local qh2 = dbQuery(db, "SELECT money FROM players WHERE account_key = ?", "SER_1")
        local rows2 = dbPoll(qh2, -1)
        assert_eq(rows2[1].money, 900)

        mock.setDbFailMode(true)
        assert_false(dbExec(db, "UPDATE players SET money = ? WHERE account_key = ?", 100, "SER_1"))
        assert_false(dbQuery(db, "SELECT * FROM players WHERE account_key = ?", "SER_1"))
        mock.setDbFailMode(false)

        local qh3 = dbQuery(db, "SELECT money FROM players WHERE account_key = ?", "SER_1")
        assert_eq(dbPoll(qh3, -1)[1].money, 900)
    end)

    it("supports virtual files, world settings, and exports colon calls without self corruption", function()
        setTime(22, 30)
        local h, m = getTime()
        assert_eq({ h, m }, { 22, 30 })

        setWeather(7)
        local w = getWeather()
        assert_eq(w, 7)

        setMinuteDuration(30000)
        assert_eq(getMinuteDuration(), 30000)

        mock.setSetting("traffic_density", "0.75")
        assert_eq(get("traffic_density"), "0.75")
        set("traffic_density", "0.5")
        assert_eq(get("traffic_density"), "0.5")

        mock.setVirtualFile("assets/nav_graph.dat", "GTASANAV 1\nV,1,0,0,3,1,1,0,\n")
        assert_true(fileExists("assets/nav_graph.dat"))
        local fh = fileOpen("assets/nav_graph.dat", true)
        assert_not_nil(fh)
        local sz = fileGetSize(fh)
        local content = fileRead(fh, sz)
        assert_match(content, "^GTASANAV 1")
        assert_true(fileClose(fh))

        mock.registerExport("gtasa_core", "adjustPlayerMoney", function(playerArg, deltaArg)
            return { player = playerArg, delta = deltaArg }
        end)

        local p = mock.createPlayer("Smoke", "SER_SMK")
        local resColon = exports.gtasa_core:adjustPlayerMoney(p, 250)
        assert_eq(resColon.player, p)
        assert_eq(resColon.delta, 250)

        local resBracket = exports["gtasa_core"]:adjustPlayerMoney(p, -50)
        assert_eq(resBracket.player, p)
        assert_eq(resBracket.delta, -50)

        local resCall = call(getResourceFromName("gtasa_core"), "adjustPlayerMoney", p, 100)
        assert_eq(resCall.player, p)
        assert_eq(resCall.delta, 100)
    end)

    it("[B1] preserves varargs with intermediate and trailing nils in events and dbQuery", function()
        local p1 = mock.createPlayer("CJ", "SER_CJ")
        local elem = createElement("dummy")

        triggerClientEvent(p1, "gtasa:sparseClient", elem, "first", nil, "third", nil)
        local cEvents = mock.getClientEvents()
        assert_eq(#cEvents, 1)
        assert_eq(cEvents[1].n, 4)
        assert_eq(cEvents[1].args.n, 4)
        assert_eq(cEvents[1].args[1], "first")
        assert_nil(cEvents[1].args[2])
        assert_eq(cEvents[1].args[3], "third")
        assert_nil(cEvents[1].args[4])

        addEvent("gtasa:sparseServer", true)
        local receivedServer = nil
        addEventHandler("gtasa:sparseServer", root, function(...)
            receivedServer = { n = select("#", ...), a = select(1, ...), b = select(2, ...), c = select(3, ...) }
        end)
        assert_true(mock.triggerServerEvent(p1, "gtasa:sparseServer", p1, "x", nil, "z"))
        assert_not_nil(receivedServer)
        assert_eq(receivedServer.n, 3)
        assert_eq(receivedServer.a, "x")
        assert_nil(receivedServer.b)
        assert_eq(receivedServer.c, "z")

        local db = dbConnect("sqlite", ":memory:")
        assert_true(dbExec(db, "CREATE TABLE t (id TEXT PRIMARY KEY)"))
        local cbCaptured = nil
        dbQuery(function(qh, a, b, c)
            cbCaptured = { qh = qh, a = a, b = b, c = c }
        end, { "arg1", nil, "arg3", n = 3 }, db, "SELECT * FROM t")
        assert_not_nil(cbCaptured)
        assert_eq(cbCaptured.a, "arg1")
        assert_nil(cbCaptured.b)
        assert_eq(cbCaptured.c, "arg3")
    end)

    it("[B2] clamps 0ms setTimer intervals so recursive 0ms timers terminate in advanceTime", function()
        local count = 0
        local function scheduleNext()
            count = count + 1
            if count < 50 then
                setTimer(scheduleNext, 0, 1)
            end
        end
        setTimer(scheduleNext, 0, 1)
        mock.advanceTime(5)
        assert_eq(getTickCount(), 5)
        assert_eq(count, 5)
    end)

    it("[B3] places dynamic elements under resourceRoot and propagates events up and down", function()
        local ped = createPed(105, 0, 0, 3)
        local veh = createVehicle(400, 5, 0, 3)
        local marker = createMarker(1, 2, 3)
        local blip = createBlip(1, 2, 3)
        local custom = createElement("custom_node")
        local player = mock.createPlayer("CJ", "SER_CJ")

        assert_eq(getElementsByType("ped", resourceRoot), { ped })
        assert_eq(getElementsByType("vehicle", resourceRoot), { veh })
        assert_eq(getElementsByType("marker", resourceRoot), { marker })
        assert_eq(getElementsByType("blip", resourceRoot), { blip })
        assert_eq(getElementsByType("custom_node", resourceRoot), { custom })
        assert_eq(#getElementsByType("player", resourceRoot), 0)
        assert_eq(getElementsByType("player", root), { player })

        local resourceHits = {}
        addEventHandler("onPedWasted", resourceRoot, function()
            table.insert(resourceHits, { ev = "onPedWasted", src = source, thisElem = this })
        end)
        addEventHandler("onMarkerHit", resourceRoot, function(hitElem)
            table.insert(resourceHits, { ev = "onMarkerHit", src = source, hit = hitElem })
        end)
        addEventHandler("onPlayerWasted", resourceRoot, function()
            table.insert(resourceHits, { ev = "onPlayerWasted", src = source })
        end)

        killPed(ped)
        triggerEvent("onMarkerHit", marker, player, true)
        killPed(player)
        assert_eq(#resourceHits, 2)
        assert_eq(resourceHits[1].ev, "onPedWasted")
        assert_eq(resourceHits[1].src, ped)
        assert_eq(resourceHits[1].thisElem, resourceRoot)
        assert_eq(resourceHits[2].ev, "onMarkerHit")
        assert_eq(resourceHits[2].src, marker)
        assert_eq(resourceHits[2].hit, player)

        addEvent("gtasa:downward", false)
        local downHits = {}
        addEventHandler("gtasa:downward", ped, function(tag)
            table.insert(downHits, { target = "ped", tag = tag, src = source, thisElem = this })
        end, true)
        addEventHandler("gtasa:downward", veh, function(tag)
            table.insert(downHits, { target = "veh", tag = tag })
        end, false)
        addEventHandler("gtasa:downward", custom, function(tag)
            table.insert(downHits, { target = "custom", tag = tag, src = source, thisElem = this })
        end, true)

        assert_true(triggerEvent("gtasa:downward", resourceRoot, "from_res_root"))
        assert_eq(#downHits, 2)
        assert_eq(downHits[1].target, "ped")
        assert_eq(downHits[1].src, resourceRoot)
        assert_eq(downHits[1].thisElem, ped)
        assert_eq(downHits[2].target, "custom")
    end)

    it("[B4][M3] isolates _G, stdlibs, and package.loaded between test files in tests/run_tests.lua", function()
        local origRunner = package.loaded["tests.harness.test_runner"]
        local origMockLoaded = package.loaded["tests.harness.mta_mock"]
        local origLoadfile = _G.loadfile
        local origExit = os.exit
        local origArg = _G.arg
        local origPrint = _G.print
        local origActive = _G.__RUN_TESTS_ACTIVE
        local origMathRandom = math.random

        local runTestsChunk, err = origLoadfile("tests/run_tests.lua")
        assert_not_nil(runTestsChunk, err)

        local seenInSecond = {}
        local exitCode = nil
        _G.EXISTING_GLOBAL_TEST = "original_value"

        package.loaded["tests.harness.test_runner"] = runner.new({ quiet = true })
        _G.arg = { "tests/virtual_one_spec.lua", "tests/virtual_two_spec.lua" }
        _G.print = function() end
        os.exit = function(code)
            exitCode = code
        end
        _G.loadfile = function(path)
            if path == "tests/virtual_one_spec.lua" then
                return function()
                    _G.LEAKED_GLOBAL_TEST = "should_not_persist"
                    _G.EXISTING_GLOBAL_TEST = "mutated_value"
                    -- luacheck: push ignore 122 142
                    math.random = function()
                        return 42
                    end
                    math.CUSTOM_FIELD_TEST = true
                    -- luacheck: pop
                    package.loaded["tests.harness.mta_mock"] = { fake = true }
                end
            elseif path == "tests/virtual_two_spec.lua" then
                return function()
                    seenInSecond.leaked = _G.LEAKED_GLOBAL_TEST
                    seenInSecond.existing = _G.EXISTING_GLOBAL_TEST
                    seenInSecond.mathRandomRestored = (math.random == origMathRandom)
                    -- luacheck: push ignore 143
                    seenInSecond.mathCustomField = math.CUSTOM_FIELD_TEST
                    -- luacheck: pop
                    seenInSecond.mockLoadedRestored = (package.loaded["tests.harness.mta_mock"] == origMockLoaded)
                end
            end
            return origLoadfile(path)
        end

        local ok, runErr = pcall(runTestsChunk)

        package.loaded["tests.harness.test_runner"] = origRunner
        package.loaded["tests.harness.mta_mock"] = origMockLoaded
        _G.loadfile = origLoadfile
        os.exit = origExit
        _G.arg = origArg
        _G.print = origPrint
        _G.__RUN_TESTS_ACTIVE = origActive
        -- luacheck: push ignore 122 142
        math.random = origMathRandom
        math.CUSTOM_FIELD_TEST = nil
        -- luacheck: pop
        _G.EXISTING_GLOBAL_TEST = nil
        _G.LEAKED_GLOBAL_TEST = nil
        mock.reset()
        mock.installGlobals()

        assert_true(ok, tostring(runErr))
        assert_eq(exitCode, 0)
        assert_nil(seenInSecond.leaked)
        assert_eq(seenInSecond.existing, "original_value")
        assert_true(seenInSecond.mathRandomRestored)
        assert_nil(seenInSecond.mathCustomField)
        assert_true(seenInSecond.mockLoadedRestored)
        assert_eq(_G.__RUN_TESTS_ACTIVE, origActive)
    end)

    it("[B5] implements cancelEvent(cancel) un-cancelling and post-triggerEvent wasEventCancelled()", function()
        addEvent("gtasa:cancelTest", false)
        addEvent("gtasa:innerCancelTest", false)

        local states = {}
        local h1 = function()
            cancelEvent(true, "blocked")
            table.insert(states, wasEventCancelled())
        end
        local h2 = function()
            cancelEvent(false)
            table.insert(states, wasEventCancelled())
        end
        addEventHandler("gtasa:cancelTest", root, h1)
        addEventHandler("gtasa:cancelTest", root, h2)

        local res = triggerEvent("gtasa:cancelTest", root)
        assert_true(res)
        assert_eq(states, { true, false })
        assert_false(wasEventCancelled())

        removeEventHandler("gtasa:cancelTest", root, h2)
        local innerWasCancelled = nil
        local outerAfterInner = nil
        addEventHandler("gtasa:innerCancelTest", root, function()
            innerWasCancelled = wasEventCancelled()
        end)
        addEventHandler("gtasa:cancelTest", root, function()
            triggerEvent("gtasa:innerCancelTest", root)
            outerAfterInner = wasEventCancelled()
        end)

        local res2 = triggerEvent("gtasa:cancelTest", root)
        assert_false(res2)
        assert_false(innerWasCancelled)
        assert_true(outerAfterInner)
        assert_true(wasEventCancelled())
    end)

    it("[B6] allows negative player money within [-99999999, 99999999]", function()
        local p = mock.createPlayer("BrokeCJ", "SER_BRK", { money = 100 })
        assert_true(takePlayerMoney(p, 250))
        assert_eq(getPlayerMoney(p), -150)

        assert_true(givePlayerMoney(p, -50))
        assert_eq(getPlayerMoney(p), -200)

        assert_true(setPlayerMoney(p, -5000))
        assert_eq(getPlayerMoney(p), -5000)

        assert_true(setPlayerMoney(p, -150000000))
        assert_eq(getPlayerMoney(p), -99999999)
        assert_true(setPlayerMoney(p, 150000000))
        assert_eq(getPlayerMoney(p), 99999999)
    end)

    it("[B7] validates allowRemote in mock.triggerServerEvent and clears client on local triggerEvent", function()
        local attacker = mock.createPlayer("Attacker", "SER_ATK")
        local victim = mock.createPlayer("Victim", "SER_VIC")

        assert_false(mock.triggerServerEvent(attacker, "gtasa:notRegistered", victim))

        addEvent("gtasa:localOnlyEvt", false)
        assert_false(mock.triggerServerEvent(attacker, "gtasa:localOnlyEvt", victim))

        addEvent("gtasa:remotePay", true)
        local auditLog = {}
        addEventHandler("gtasa:localOnlyEvt", root, function()
            table.insert(auditLog, { where = "local", client = client, source = source })
        end)
        addEventHandler("gtasa:remotePay", root, function(amount)
            table.insert(auditLog, { where = "remote_before", client = client, source = source, amount = amount })
            triggerEvent("gtasa:localOnlyEvt", victim)
            table.insert(auditLog, { where = "remote_after", client = client, source = source })
        end)

        assert_true(mock.triggerServerEvent(attacker, "gtasa:remotePay", victim, 500))
        assert_eq(#auditLog, 3)
        assert_eq(auditLog[1].client, attacker)
        assert_eq(auditLog[1].source, victim)
        assert_eq(auditLog[1].amount, 500)
        assert_nil(auditLog[2].client)
        assert_eq(auditLog[2].source, victim)
        assert_eq(auditLog[3].client, attacker)
        assert_eq(auditLog[3].source, victim)
    end)

    it("[B8][M1][M2] hardens SQLite expressions, keyless tables, literals, and dbPoll auto-free", function()
        local db = dbConnect("sqlite", ":memory:")
        assert_true(dbExec(db, "CREATE TABLE logs (category TEXT, amount INTEGER)"))

        -- [B8] paramCount == placeholderCount strict check
        assert_false(dbExec(db, "INSERT INTO logs (category, amount) VALUES (?, ?)", "only_one"))
        assert_false(dbExec(db, "INSERT INTO logs (category, amount) VALUES (?, ?)", "a", 1, "extra"))
        assert_false(dbQuery(db, "SELECT * FROM logs", "unexpected_param"))
        assert_false(dbQuery(db, "SELECT * FROM logs WHERE category = ?"))

        -- [M1] table without PRIMARY KEY allows duplicate 1st col and no collision after DELETE, plus SQL literals
        assert_true(dbExec(db, "INSERT INTO logs (category, amount) VALUES ('combat', 10)"))
        assert_true(dbExec(db, "INSERT INTO logs (category, amount) VALUES ('combat', 20)"))
        local qh1 = dbQuery(db, "SELECT category, amount FROM logs WHERE category = 'combat'")
        local rows1, affected1, lastId1 = dbPoll(qh1, -1)
        assert_eq(#rows1, 2)
        assert_eq(rows1[1].category, "combat")
        assert_eq(rows1[1].amount, 10)
        assert_eq(rows1[2].amount, 20)
        assert_eq(type(affected1), "number")
        assert_eq(type(lastId1), "number")

        assert_true(dbExec(db, "DELETE FROM logs WHERE amount = 10"))
        assert_true(dbExec(db, "INSERT INTO logs (category, amount) VALUES ('combat', 30)"))
        local rowsAfter = dbPoll(dbQuery(db, "SELECT amount FROM logs WHERE category = ?", "combat"), -1)
        assert_eq(#rowsAfter, 2)
        assert_eq(rowsAfter[1].amount, 20)
        assert_eq(rowsAfter[2].amount, 30)

        -- [B8] reject unsupported UPDATE SET expressions, compound WHERE, unisolated ?, invalid DELETE
        assert_false(dbExec(db, "UPDATE logs SET amount = amount + ? WHERE category = ?", 5, "combat"))
        assert_false(dbExec(db, "UPDATE logs SET amount = ? WHERE category = ? AND amount = ?", 50, "combat", 20))
        assert_false(dbQuery(db, "SELECT * FROM logs WHERE category = ? AND amount = ?", "combat", 20))
        assert_false(dbQuery(db, "SELECT * FROM logs WHERE amount = ? + 1", 19))
        assert_false(dbExec(db, "DELETE FROM logs WHERE amount > 10"))
        assert_false(dbExec(db, "DELETE FROM logs WHERE category = ? AND amount = ?", "combat", 20))

        -- [M2] dbQuery with callback in dbFailMode behaves consistently
        mock.setDbFailMode(true)
        local cbPollResult = "not_called"
        local failQh = dbQuery(function(qh)
            cbPollResult = dbPoll(qh, 0)
        end, db, "SELECT * FROM logs")
        assert_false(failQh)
        assert_false(cbPollResult)
        mock.setDbFailMode(false)
    end)

    it("[M3][M4][M5][M6][M7] enforces exports, triggerEvent isolation, commands, wantedLevel, and exit code", function()
        -- [M3] non-existent resource/function proxy, dot-call self discard, deep copy of plain tables
        local missingProxy = exports.nonexistent_res
        assert_not_nil(missingProxy)
        local r1, r2 = exports.nonexistent_res:missingFn("a")
        assert_nil(r1)
        assert_false(r2)

        mock.registerExport("gtasa_core", "mutatePayload", function(firstArg, secondArg)
            if type(firstArg) == "table" and not isElement(firstArg) then
                firstArg.mutated = true
                if firstArg.nested then
                    firstArg.nested.x = 999
                end
            end
            return { first = firstArg, second = secondArg }
        end)

        local payload = { mutated = false, nested = { x = 1 } }
        local resColon = exports.gtasa_core:mutatePayload(payload, "ok")
        assert_false(payload.mutated)
        assert_eq(payload.nested.x, 1)
        assert_true(resColon.first.mutated)
        assert_eq(resColon.second, "ok")

        -- Dot-call discards 1st argument (self) like MTA
        local resDot = exports.gtasa_core.mutatePayload("discarded_as_self", "kept_as_first")
        assert_eq(resDot.first, "kept_as_first")
        assert_nil(resDot.second)

        -- [M4] triggerEvent validates baseElement, exposes eventName/this, isolates errors, skips removed
        assert_false(triggerEvent("gtasa:m4", nil))
        assert_false(triggerEvent("gtasa:m4", {}))

        addEvent("gtasa:m4", false)
        local elem = createElement("node")
        local order = {}
        local h2
        local h1 = function()
            table.insert(order, { id = "h1", ev = eventName, thisElem = this, src = source })
            removeEventHandler("gtasa:m4", elem, h2)
            error("handler_1_boom")
        end
        h2 = function()
            table.insert(order, { id = "h2" })
        end
        local h3 = function()
            table.insert(order, { id = "h3", ev = eventName, thisElem = this, src = source })
        end

        addEventHandler("gtasa:m4", elem, h1)
        addEventHandler("gtasa:m4", elem, h2)
        addEventHandler("gtasa:m4", root, h3)

        assert_true(triggerEvent("gtasa:m4", elem))
        assert_eq(#order, 2)
        assert_eq(order[1].id, "h1")
        assert_eq(order[1].ev, "gtasa:m4")
        assert_eq(order[1].thisElem, elem)
        assert_eq(order[1].src, elem)
        assert_eq(order[2].id, "h3")
        assert_eq(order[2].ev, "gtasa:m4")
        assert_eq(order[2].thisElem, root)
        assert_eq(order[2].src, elem)

        -- [M5] addCommandHandler caseSensitive default true and optional false
        local p = mock.createPlayer("CmdPlayer", "SER_CMD")
        local cmdHits = 0
        addCommandHandler("CaseCmd", function()
            cmdHits = cmdHits + 1
        end)
        assert_false(mock.executeCommand(p, "casecmd"))
        assert_eq(cmdHits, 0)
        assert_true(mock.executeCommand(p, "CaseCmd"))
        assert_eq(cmdHits, 1)

        addCommandHandler("InsensitiveCmd", function()
            cmdHits = cmdHits + 10
        end, false, false)
        assert_true(mock.executeCommand(p, "insensitivecmd"))
        assert_eq(cmdHits, 11)

        -- [M6] setPlayerWantedLevel returns false without clamping on < 0 or > 6
        assert_true(setPlayerWantedLevel(p, 3))
        assert_eq(getPlayerWantedLevel(p), 3)
        assert_false(setPlayerWantedLevel(p, -1))
        assert_eq(getPlayerWantedLevel(p), 3)
        assert_false(setPlayerWantedLevel(p, 7))
        assert_eq(getPlayerWantedLevel(p), 3)

        -- [M7][B1] direct execution calls finalizeDirectRun: exits 1 when __RUN_TESTS_ACTIVE is nil, skips when true
        local origExit = os.exit
        local origActive = _G.__RUN_TESTS_ACTIVE

        local fakeRunner = runner.new({ quiet = true })
        fakeRunner.it("intentional fail", function()
            fakeRunner.assert_true(false)
        end)
        local fakeSummary = fakeRunner.run()
        assert_eq(fakeSummary.failed, 1)

        local exitWhenNil, exitWhenActive
        local ok, err = pcall(function()
            local exitCalledWith = nil
            os.exit = function(code)
                exitCalledWith = code
            end

            _G.__RUN_TESTS_ACTIVE = nil
            finalizeDirectRun(fakeSummary)
            exitWhenNil = exitCalledWith

            exitCalledWith = nil
            _G.__RUN_TESTS_ACTIVE = true
            finalizeDirectRun(fakeSummary)
            exitWhenActive = exitCalledWith
        end)

        os.exit = origExit
        _G.__RUN_TESTS_ACTIVE = origActive

        assert_true(ok, tostring(err))
        assert_eq(exitWhenNil, 1)
        assert_nil(exitWhenActive)
    end)

    it("[M1][M2] validates SQLite column names and uses explicit handleSet for exports", function()
        -- [M1] SQLite column validation (case-insensitive) and negative typo checks
        local db = dbConnect("sqlite", ":memory:")
        assert_true(dbExec(db, "CREATE TABLE stats (playerKey TEXT PRIMARY KEY, score INTEGER)"))
        assert_true(dbExec(db, "INSERT INTO stats (PlayerKey, SCORE) VALUES (?, ?)", "p1", 100))

        -- Case-insensitive valid queries work consistently
        local qhValid = dbQuery(db, "SELECT PLAYERKEY, score FROM stats WHERE playerkey = ?", "p1")
        local validRows = dbPoll(qhValid, -1)
        assert_eq(#validRows, 1)
        assert_eq(validRows[1].playerKey, "p1")
        assert_eq(validRows[1].score, 100)

        -- Typos in INSERT, UPDATE SET, UPDATE WHERE, SELECT projection, SELECT WHERE, DELETE WHERE fail
        assert_false(dbExec(db, "INSERT INTO stats (playerKey, scor_typo) VALUES (?, ?)", "p2", 50))
        assert_false(dbExec(db, "UPDATE stats SET scor_typo = ? WHERE playerKey = ?", 200, "p1"))
        assert_false(dbExec(db, "UPDATE stats SET score = ? WHERE player_typo = ?", 200, "p1"))
        assert_false(dbQuery(db, "SELECT scor_typo FROM stats"))
        assert_false(dbQuery(db, "SELECT score FROM stats WHERE player_typo = ?", "p1"))
        assert_false(dbExec(db, "DELETE FROM stats WHERE player_typo = ?", "p1"))

        -- Original row remained untouched
        local qhCheck = dbQuery(db, "SELECT score FROM stats WHERE playerKey = ?", "p1")
        assert_eq(dbPoll(qhCheck, -1)[1].score, 100)

        -- [M2] Plain table with handle-like fields is copied by value across exports; real handles keep identity
        mock.registerExport("gtasa_core", "mutateNpcAndEchoHandles", function(npcTbl, handles)
            npcTbl.alive = false
            npcTbl.hp = 0
            return {
                npc = npcTbl,
                player = handles.player,
                elem = handles.elem,
                timer = handles.timer,
                account = handles.account,
                aclGroup = handles.aclGroup,
                res = handles.res,
                dbConn = handles.dbConn,
                qh = handles.qh,
                fh = handles.fh,
            }
        end)

        local callerNpc = { alive = true, _type = "npc", hp = 50 }
        local p = mock.createPlayer("CJ", "SER_M2", { accountName = "cj_acc" })
        local elem = createElement("dummy")
        local tmr = setTimer(function() end, 1000, 1)
        local acc = getPlayerAccount(p)
        local grp = aclGetGroup("Admin")
        local resHandle = getThisResource()
        local qhHandle = dbQuery(db, "SELECT * FROM stats")
        mock.setVirtualFile("m2_test.txt", "abc")
        local fhHandle = fileOpen("m2_test.txt", true)

        local res = exports.gtasa_core:mutateNpcAndEchoHandles(callerNpc, {
            player = p,
            elem = elem,
            timer = tmr,
            account = acc,
            aclGroup = grp,
            res = resHandle,
            dbConn = db,
            qh = qhHandle,
            fh = fhHandle,
        })

        assert_true(callerNpc.alive)
        assert_eq(callerNpc.hp, 50)
        assert_false(res.npc.alive)
        assert_eq(res.npc.hp, 0)

        assert_eq(res.player, p)
        assert_eq(res.elem, elem)
        assert_eq(res.timer, tmr)
        assert_eq(res.account, acc)
        assert_eq(res.aclGroup, grp)
        assert_eq(res.res, resHandle)
        assert_eq(res.dbConn, db)
        assert_eq(res.qh, qhHandle)
        assert_eq(res.fh, fhHandle)

        fileClose(fhHandle)
        dbFree(qhHandle)
    end)

    it("copies tables by value across multi-return exports and call() without corrupting visited", function()
        local internalState = { a = 1, nested = { k = "orig" } }
        mock.registerExport("gtasa_world", "multiReturnExport", function(tbl, code)
            tbl.touched = true
            return true, internalState, code or 200
        end)

        local inputTbl = { touched = false }
        local okColon, retTbl, retCode = exports.gtasa_world:multiReturnExport(inputTbl, 200)
        assert_true(okColon)
        assert_eq(retTbl, { a = 1, nested = { k = "orig" } })
        assert_eq(retCode, 200)
        assert_false(inputTbl.touched)

        retTbl.a = 999
        retTbl.nested.k = "mutated"
        assert_eq(internalState.a, 1)
        assert_eq(internalState.nested.k, "orig")

        local okCall, callTbl, callCode = call(getResourceFromName("gtasa_world"), "multiReturnExport", inputTbl, 200)
        assert_true(okCall)
        assert_eq(callTbl, { a = 1, nested = { k = "orig" } })
        assert_eq(callCode, 200)
        assert_false(inputTbl.touched)
    end)
end)

local summary = runner.run()
finalizeDirectRun(summary)
