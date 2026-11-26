-- luacheck: globals describe it beforeEach assert_eq assert_true assert_near assert_nil assert_not_nil
-- luacheck: globals triggerEvent resourceRoot resource exports
-- Strict Lua 5.1.5 TDD Suite for gtasa_nav
local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")
if not _G.__RUN_TESTS_ACTIVE then
    runner.installGlobals()
end

local FALLBACK_PATH = "resources/[gtasa-world]/gtasa_nav/server/s_fallback_graph.lua"
local LOGIC_PATH = "resources/[gtasa-world]/gtasa_nav/server/s_nav_logic.lua"
local MAIN_PATH = "resources/[gtasa-world]/gtasa_nav/server/s_main.lua"

local function loadNavModules()
    local fallbackChunk = assert(loadfile(FALLBACK_PATH))
    local fallback = fallbackChunk()
    local logicChunk = assert(loadfile(LOGIC_PATH))
    local logic = logicChunk()
    return logic, fallback
end

local function loadNavMain()
    loadNavModules()
    local mainChunk = assert(loadfile(MAIN_PATH))
    mainChunk()
    local exportedNames = {
        "isLoaded",
        "getStats",
        "getNodeById",
        "findNearestNode",
        "getNodesInRing",
        "getNextNode",
        "findPath",
        "findPathCoords",
    }
    for i = 1, #exportedNames do
        local fnName = exportedNames[i]
        if type(_G[fnName]) == "function" then
            mock.registerExport("gtasa_nav", fnName, _G[fnName])
        end
    end
end

local SAMPLE_GRAPH_TEXT = table.concat({
    "GTASANAV 1",
    "# Vehicle network around Grove Street and test ring",
    "V,101,2495.00,-1688.00,13.50,2,1,0,102;104",
    "V,102,2595.00,-1688.00,13.50,2,1,0,101;103;105",
    "V,103,2635.00,-1688.00,13.50,2,2,0,102",
    "V,104,2495.00,-1588.00,13.50,2,1,0,101;105",
    "V,105,2595.00,-1588.00,13.50,2,1,0,102;104;106",
    "V,106,2750.00,-1588.00,14.00,3,2,1,105",
    -- Disconnected island with a cycle (201 <-> 202 <-> 203 <-> 201)
    "V,201,-2000.00,200.00,25.00,2,1,0,202;203",
    "V,202,-1950.00,200.00,25.00,2,1,0,201;203",
    "V,203,-1975.00,250.00,25.00,2,1,0,201;202",
    -- Out-of-bounds clamping test node
    "V,301,3500.00,-3500.00,10.00,1,1,0,",
    -- Pedestrian sidewalk nodes
    "P,501,2495.00,-1685.00,13.50,1,0,0,502",
    "P,502,2585.00,-1685.00,13.50,1,0,0,501;503",
    "P,503,2625.00,-1685.00,13.50,1,0,0,502",
}, "\n")

describe("gtasa_nav :: parser, 24x24 spatial grid, and fallback", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    it("parses valid GTASANAV 1 text and indexes nodes into 24x24 grid", function()
        local logic = loadNavModules()
        local graph, err = logic.parseGraph(SAMPLE_GRAPH_TEXT, "file")
        assert_nil(err)
        assert_not_nil(graph)

        local stats = logic.getStats(graph)
        assert_eq(stats.source, "file")
        assert_eq(stats.vehicleNodes, 10)
        assert_eq(stats.pedNodes, 3)
        assert_eq(stats.cells, 576)

        local node101 = logic.getNodeById(graph, "vehicle", 101)
        assert_not_nil(node101)
        assert_near(node101.x, 2495.0, 0.01)
        assert_near(node101.y, -1688.0, 0.01)
        assert_near(node101.z, 13.5, 0.01)
        assert_eq(node101.lanes, 2)

        -- Out-of-bounds node (3500, -3500) must clamp to border cells (24, 1)
        local node301 = logic.getNodeById(graph, "vehicle", 301)
        assert_not_nil(node301)
        assert_eq(node301.cellX, 24)
        assert_eq(node301.cellY, 1)

        -- parseGraph normalizes speed <= 0 to 1 (matching lanes normalization)
        local node501 = logic.getNodeById(graph, "ped", 501)
        assert_not_nil(node501)
        assert_eq(node501.speed, 1)

        local negSpeedGraph = assert(logic.parseGraph(table.concat({
            "GTASANAV 1",
            "V,1,0.00,0.00,10.00,0,-3,0,",
            "P,2,5.00,0.00,10.00,-1,0,0,",
        }, "\n"), "file"))
        assert_eq(logic.getNodeById(negSpeedGraph, "vehicle", 1).speed, 1)
        assert_eq(logic.getNodeById(negSpeedGraph, "ped", 2).speed, 1)
    end)

    it("rejects empty text, invalid header, or corrupted lines with zero valid nodes", function()
        local logic = loadNavModules()

        local g1, err1 = logic.parseGraph("", "file")
        assert_nil(g1)
        assert_not_nil(err1)

        local g2, err2 = logic.parseGraph("WRONG_HEADER 1\nV,1,0,0,0,1,1,0,2", "file")
        assert_nil(g2)
        assert_not_nil(err2)

        local g3, err3 = logic.parseGraph("GTASANAV 1\n# only comments\n", "file")
        assert_nil(g3)
        assert_not_nil(err3)

        local g4, err4 = logic.parseGraph("GTASANAV 1\nV,bad_id,not_x,0,0,1,1,0,", "file")
        assert_nil(g4)
        assert_not_nil(err4)
    end)

    it("rejects graphs missing either vehicle nodes (V == 0) or ped nodes (P == 0)", function()
        local logic = loadNavModules()

        local vehOnlyText = table.concat({
            "GTASANAV 1",
            "V,1,2495.00,-1688.00,13.50,2,1,0,2",
            "V,2,2510.00,-1688.00,13.50,2,1,0,1",
        }, "\n")
        local gVehOnly, errVehOnly = logic.parseGraph(vehOnlyText, "file")
        assert_nil(gVehOnly)
        assert_not_nil(errVehOnly)

        local pedOnlyText = table.concat({
            "GTASANAV 1",
            "P,1001,2495.00,-1683.00,13.50,1,1,0,1002",
            "P,1002,2510.00,-1683.00,13.50,1,1,0,1001",
        }, "\n")
        local gPedOnly, errPedOnly = logic.parseGraph(pedOnlyText, "file")
        assert_nil(gPedOnly)
        assert_not_nil(errPedOnly)
    end)

    it("rejects NaN and infinity values in coordinates, ids, and numeric fields without crashing", function()
        local logic = loadNavModules()

        local badInputs = {
            "GTASANAV 1\nV,1,nan,-1688.00,13.50,2,1,0,\nP,2,2495.00,-1683.00,13.50,1,1,0,",
            "GTASANAV 1\nV,1,inf,-1688.00,13.50,2,1,0,\nP,2,2495.00,-1683.00,13.50,1,1,0,",
            "GTASANAV 1\nV,1,1e999,-1688.00,13.50,2,1,0,\nP,2,2495.00,-1683.00,13.50,1,1,0,",
            "GTASANAV 1\nV,1,2495.00,-1e999,13.50,2,1,0,\nP,2,2495.00,-1683.00,13.50,1,1,0,",
            "GTASANAV 1\nV,1,2495.00,-1688.00,1e999,2,1,0,\nP,2,2495.00,-1683.00,13.50,1,1,0,",
            "GTASANAV 1\nV,1e999,2495.00,-1688.00,13.50,2,1,0,\nP,2,2495.00,-1683.00,13.50,1,1,0,",
            "GTASANAV 1\nV,1,2495.00,-1688.00,13.50,2,1,0,1e999\nP,2,2495.00,-1683.00,13.50,1,1,0,",
        }

        for i = 1, #badInputs do
            local ok, g, err = pcall(logic.parseGraph, badInputs[i], "file")
            assert_true(ok, "parseGraph must not crash on NaN/inf input #" .. tostring(i))
            assert_nil(g, "parseGraph must reject NaN/inf input #" .. tostring(i))
            assert_not_nil(err, "parseGraph must return error message for input #" .. tostring(i))
        end

        -- Spatial queries with NaN/inf must also fail safely without crashing
        local validGraph = assert(logic.parseGraph(SAMPLE_GRAPH_TEXT, "file"))
        local nanVal = 0 / 0
        assert_nil(logic.findNearestNode(validGraph, "vehicle", nanVal, -1688.0, 13.5, 50.0))
        assert_nil(logic.findNearestNode(validGraph, "vehicle", math.huge, -1688.0, 13.5, 50.0))
        assert_eq(#logic.getNodesInRing(validGraph, "vehicle", nanVal, -1688.0, 13.5, 0.0, 100.0, 5), 0)
        assert_eq(#logic.getNodesInRing(validGraph, "vehicle", -math.huge, -1688.0, 13.5, 0.0, 100.0, 5), 0)
    end)

    it("validates embedded Los Santos fallback graph completeness and connectivity", function()
        local logic, fallback = loadNavModules()
        assert_not_nil(fallback)

        -- Raw fallback text itself must have speed >= 1 on every V and P line
        for rawLine in string.gmatch(fallback.getText(), "[^\r\n]+") do
            local kind, spd = string.match(rawLine, "^([VP]),%d+,[^,]+,[^,]+,[^,]+,%d+,(-?%d+),")
            if kind then
                assert_true(tonumber(spd) >= 1, "raw fallback " .. kind .. " line has speed < 1: " .. rawLine)
            end
        end

        local graph, err = logic.loadFallback(fallback)
        assert_nil(err)
        assert_not_nil(graph)

        local stats = logic.getStats(graph)
        assert_eq(stats.source, "fallback")
        assert_true(stats.vehicleNodes >= 40, "expected >= 40 fallback vehicle nodes")
        assert_true(stats.pedNodes >= 30, "expected >= 30 fallback ped nodes")

        -- Verify zero orphan nodes and bidirectional links across all fallback nodes
        local kinds = { "vehicle", "ped" }
        for kIdx = 1, #kinds do
            local nType = kinds[kIdx]
            for id, node in pairs(graph.nodesById[nType]) do
                assert_true(node.speed >= 1, "fallback node speed must be >= 1: " .. tostring(id))
                assert_true(#node.neighbors >= 1, "orphan node in fallback: " .. tostring(id))
                for i = 1, #node.neighbors do
                    local nbrId = node.neighbors[i]
                    local nbrNode = graph.nodesById[nType][nbrId]
                    assert_not_nil(nbrNode, "broken link from " .. tostring(id) .. " to " .. tostring(nbrId))
                    local hasReverse = false
                    for j = 1, #nbrNode.neighbors do
                        if nbrNode.neighbors[j] == id then
                            hasReverse = true
                            break
                        end
                    end
                    assert_true(
                        hasReverse,
                        "non-bidirectional link between " .. tostring(id) .. " and " .. tostring(nbrId)
                    )
                end
            end
        end

        -- Landmarks in Los Santos must have nearby vehicle and ped nodes:
        -- Grove Street (2495, -1688, 13.5)
        local groveVeh = logic.findNearestNode(graph, "vehicle", 2495, -1688, 13.5, 120)
        local grovePed = logic.findNearestNode(graph, "ped", 2495, -1688, 13.5, 120)
        assert_not_nil(groveVeh, "missing Grove Street vehicle node")
        assert_not_nil(grovePed, "missing Grove Street ped node")

        -- Idlewood (2065, -1730, 13.5)
        local idlewoodVeh = logic.findNearestNode(graph, "vehicle", 2065, -1730, 13.5, 200)
        assert_not_nil(idlewoodVeh, "missing Idlewood vehicle node")

        -- Pershing Square / LSPD (1544, -1675, 13.5)
        local lspdVeh = logic.findNearestNode(graph, "vehicle", 1544, -1675, 13.5, 200)
        assert_not_nil(lspdVeh, "missing Pershing Square vehicle node")

        -- All Saints General Hospital (1177, -1323, 14.0)
        local hospitalVeh = logic.findNearestNode(graph, "vehicle", 1177, -1323, 14.0, 200)
        assert_not_nil(hospitalVeh, "missing All Saints Hospital vehicle node")

        -- Santa Maria Beach (650, -1700, 13.5)
        local beachVeh = logic.findNearestNode(graph, "vehicle", 650, -1700, 13.5, 250)
        assert_not_nil(beachVeh, "missing Santa Maria Beach vehicle node")

        -- A* path must exist from Grove Street all the way to Santa Maria Beach
        local path = logic.findPath(graph, "vehicle", groveVeh.id, beachVeh.id, 200)
        assert_true(#path >= 4, "expected connected path from Grove Street to Santa Maria Beach")
        assert_eq(path[1], groveVeh.id)
        assert_eq(path[#path], beachVeh.id)
    end)
end)

describe("gtasa_nav :: spatial queries, getNextNode, and bounded A*", function()
    local logic
    local graph

    beforeEach(function()
        mock.reset()
        mock.installGlobals()
        logic = loadNavModules()
        graph = assert(logic.parseGraph(SAMPLE_GRAPH_TEXT, "file"))
    end)

    it("findNearestNode returns nearest node inside maxRadius and nil outside", function()
        local nearVeh = logic.findNearestNode(graph, "vehicle", 2500.0, -1685.0, 13.5, 30.0)
        assert_not_nil(nearVeh)
        assert_eq(nearVeh.id, 101)

        local farVeh = logic.findNearestNode(graph, "vehicle", 0.0, 0.0, 10.0, 50.0)
        assert_nil(farVeh)

        local nearPed = logic.findNearestNode(graph, "ped", 2496.0, -1684.0, 13.5, 20.0)
        assert_not_nil(nearPed)
        assert_eq(nearPed.id, 501)
    end)

    it("getNodesInRing filters by 2D distance [minRadius, maxRadius] and respects limit", function()
        -- From (2495, -1688):
        -- node 101 is at 0m (excluded from [80, 160])
        -- node 102 is at 100m East (included)
        -- node 103 is at 140m East (included)
        -- node 104 is at 100m North (included)
        -- node 105 is at ~141.42m NE (included)
        -- node 106 is at ~273.9m (excluded)
        local ringAll = logic.getNodesInRing(graph, "vehicle", 2495.0, -1688.0, 13.5, 80.0, 160.0, 10)
        assert_eq(#ringAll, 4)
        for i = 1, #ringAll do
            local n = ringAll[i]
            local dx = n.x - 2495.0
            local dy = n.y - (-1688.0)
            local dist2D = math.sqrt(dx * dx + dy * dy)
            assert_true(dist2D >= 80.0 and dist2D <= 160.0)
        end

        local ringLimited = logic.getNodesInRing(graph, "vehicle", 2495.0, -1688.0, 13.5, 80.0, 160.0, 2)
        assert_eq(#ringLimited, 2)
    end)

    it("getNodesInRing uses strict weak ordering without sorting error on near-equal distances", function()
        local lines = { "GTASANAV 1" }
        -- 64 vehicle nodes spaced by 1e-7 in X around radius 100m (transitivity trap for epsilon comparators)
        for i = 1, 64 do
            local xCoord = 100.0 + (65 - i) * 1e-7
            lines[#lines + 1] = string.format("V,%d,%.8f,0.00,10.00,2,1,0,", i, xCoord)
        end
        -- Exact distance ties at radius 100m (id 200 vs id 100)
        lines[#lines + 1] = "V,200,0.00,100.00,10.00,2,1,0,"
        lines[#lines + 1] = "V,100,0.00,-100.00,10.00,2,1,0,"
        lines[#lines + 1] = "P,1,0.00,0.00,10.00,1,1,0,"

        local denseGraph = assert(logic.parseGraph(table.concat(lines, "\n"), "file"))
        local ok, ring = pcall(logic.getNodesInRing, denseGraph, "vehicle", 0.0, 0.0, 10.0, 99.0, 101.0, nil)
        assert_true(ok, "getNodesInRing sort must satisfy strict weak ordering")
        assert_eq(#ring, 66)

        -- First two must be the exact radius 100.0 ties ordered by ascending id (100 then 200)
        assert_eq(ring[1].id, 100)
        assert_eq(ring[2].id, 200)
        -- Remaining 64 must be sorted strictly by ascending distance (id 64 down to 1)
        for i = 3, #ring do
            local prev = ring[i - 1]
            local curr = ring[i]
            local prevD2 = prev.x * prev.x + prev.y * prev.y
            local currD2 = curr.x * curr.x + curr.y * curr.y
            assert_true(prevD2 < currD2 or (prevD2 == currD2 and prev.id < curr.id))
        end
    end)

    it("getNextNode avoids U-turn to prevNodeId, handles dead-ends, and respects MTA rz preferredHeading", function()
        -- Node 103 is a dead-end with only neighbor 102
        local deadEndNext = logic.getNextNode(graph, "vehicle", 103, 102, nil)
        assert_not_nil(deadEndNext)
        assert_eq(deadEndNext.id, 102)

        -- Node 502 has neighbors 501 and 503; coming from 501 must pick 503
        local pedNext = logic.getNextNode(graph, "ped", 502, 501, nil)
        assert_not_nil(pedNext)
        assert_eq(pedNext.id, 503)

        -- MTA:SA official rz heading convention:
        -- North (0, +1) = 0 deg, West (-1, 0) = 90 deg, South (0, -1) = 180 deg, East (+1, 0) = 270 deg
        -- Node 102 (2595, -1688) has neighbors:
        --   101 (West, 90 deg), 103 (East, 270 deg), 105 (North, 0 deg)
        -- Coming from 101:
        --   preferredHeading = 0 (North) -> must choose 105
        local northNext = logic.getNextNode(graph, "vehicle", 102, 101, 0)
        assert_not_nil(northNext)
        assert_eq(northNext.id, 105)

        --   preferredHeading = 270 (East) -> must choose 103
        local eastNext = logic.getNextNode(graph, "vehicle", 102, 101, 270)
        assert_not_nil(eastNext)
        assert_eq(eastNext.id, 103)

        -- Coming from 103:
        --   preferredHeading = 90 (West) -> must choose 101
        local westNext = logic.getNextNode(graph, "vehicle", 102, 103, 90)
        assert_not_nil(westNext)
        assert_eq(westNext.id, 101)

        -- Node 105 (2595, -1588) has neighbors 102 (South, 180 deg), 104 (West, 90 deg), 106 (East, 270 deg)
        -- Coming from 104: preferredHeading = 180 (South) -> must choose 102
        local southNext = logic.getNextNode(graph, "vehicle", 105, 104, 180)
        assert_not_nil(southNext)
        assert_eq(southNext.id, 102)
    end)

    it("findPath finds shortest path, returns partial path on progress, and {} without progress", function()
        -- Shortest path from 101 to 106: 101 -> 102 -> 105 -> 106 (or 101 -> 104 -> 105 -> 106)
        local path = logic.findPath(graph, "vehicle", 101, 106, 200)
        assert_eq(#path, 4)
        assert_eq(path[1], 101)
        assert_eq(path[3], 105)
        assert_eq(path[4], 106)

        -- Disconnected cyclic component (201..203) to 106: 202 is closer to 106 than 201 -> partial { 201, 202 }
        local disconnectedProgress = logic.findPath(graph, "vehicle", 201, 106, 200)
        assert_eq(#disconnectedProgress, 2)
        assert_eq(disconnectedProgress[1], 201)
        assert_eq(disconnectedProgress[2], 202)

        -- Starting at 202 (already closest node in disconnected component to 106) -> {}
        local disconnectedNoProgress = logic.findPath(graph, "vehicle", 202, 106, 200)
        assert_eq(#disconnectedNoProgress, 0)

        -- Totally isolated node 301 has no neighbors -> {}
        local isolated = logic.findPath(graph, "vehicle", 301, 106, 200)
        assert_eq(#isolated, 0)

        -- Bounded maxSteps = 1 cannot reach 106 from 101, but reaches closer node 102 -> partial { 101, 102 }
        local limited = logic.findPath(graph, "vehicle", 101, 106, 1)
        assert_eq(#limited, 2)
        assert_eq(limited[1], 101)
        assert_eq(limited[2], 102)
    end)

    it("findPath returns best partial path on long chains and exhausted dead-ends", function()
        local chainLines = { "GTASANAV 1" }
        for i = 1, 10 do
            local nbrs = {}
            if i > 1 then
                nbrs[#nbrs + 1] = tostring(i - 1)
            end
            if i < 10 then
                nbrs[#nbrs + 1] = tostring(i + 1)
            end
            chainLines[#chainLines + 1] = string.format(
                "V,%d,%.2f,0.00,10.00,2,1,0,%s",
                i, (i - 1) * 50.0, table.concat(nbrs, ";")
            )
        end
        -- Disconnected dead-end branch that bends away from goal (10 at x=450, y=0):
        -- 20(0, 100) -> 21(100, 100) -> 22(100, 300)
        chainLines[#chainLines + 1] = "V,20,0.00,100.00,10.00,2,1,0,21"
        chainLines[#chainLines + 1] = "V,21,100.00,100.00,10.00,2,1,0,20;22"
        chainLines[#chainLines + 1] = "V,22,100.00,300.00,10.00,2,1,0,21"
        chainLines[#chainLines + 1] = "P,1,0.00,0.00,10.00,1,1,0,"

        local chainGraph = assert(logic.parseGraph(table.concat(chainLines, "\n"), "file"))

        -- Long chain with maxSteps = 4 (< 10): returns partial path advancing from 1 toward 10
        local partialChain = logic.findPath(chainGraph, "vehicle", 1, 10, 4)
        assert_true(#partialChain >= 2 and #partialChain < 10)
        assert_eq(partialChain[1], 1)
        assert_eq(partialChain[#partialChain], 5)

        -- Exhausted search on branch 20 -> 21 -> 22 toward goal 10: node 21 is closest, NOT 22
        local partialBranch = logic.findPath(chainGraph, "vehicle", 20, 10, 50)
        assert_eq(#partialBranch, 2)
        assert_eq(partialBranch[1], 20)
        assert_eq(partialBranch[2], 21)

        -- Invalid step budget still returns {}
        assert_eq(#logic.findPath(chainGraph, "vehicle", 1, 10, 0), 0)
    end)

    it("findPath uses Min-Heap A* with decrease-key and scales cleanly on a 25x25 grid", function()
        -- 1) Decrease-key optimality test:
        --    Start 1(0,0), Goal 5(100,30)
        --    1->3(50,0) has lower f than 1->2(40,35), so node 3 expands first and
        --    pushes node 4(60,30) into the heap with g = 81.62.
        --    Next, node 2 expands and improves node 4 to g = 73.77 (decrease-key).
        --    Optimal path must be 1 -> 2 -> 4 -> 5.
        local dkText = table.concat({
            "GTASANAV 1",
            "V,1,0.00,0.00,10.00,2,1,0,2;3",
            "V,2,40.00,35.00,10.00,2,1,0,1;4",
            "V,3,50.00,0.00,10.00,2,1,0,1;4",
            "V,4,60.00,30.00,10.00,2,1,0,2;3;5",
            "V,5,100.00,30.00,10.00,2,1,0,4",
            "P,1,0.00,0.00,10.00,1,1,0,",
        }, "\n")
        local dkGraph = assert(logic.parseGraph(dkText, "file"))
        local dkPath = logic.findPath(dkGraph, "vehicle", 1, 5, 50)
        assert_eq(#dkPath, 4)
        assert_eq(dkPath[1], 1)
        assert_eq(dkPath[2], 2)
        assert_eq(dkPath[3], 4)
        assert_eq(dkPath[4], 5)

        -- 2) 25x25 grid (625 vehicle nodes): shortest Manhattan path from (1,1) to (25,25) has 49 nodes
        local gridLines = { "GTASANAV 1" }
        local dim = 25
        for gy = 1, dim do
            for gx = 1, dim do
                local id = (gy - 1) * dim + gx
                local nbrs = {}
                if gx > 1 then nbrs[#nbrs + 1] = tostring(id - 1) end
                if gx < dim then nbrs[#nbrs + 1] = tostring(id + 1) end
                if gy > 1 then nbrs[#nbrs + 1] = tostring(id - dim) end
                if gy < dim then nbrs[#nbrs + 1] = tostring(id + dim) end
                gridLines[#gridLines + 1] = string.format(
                    "V,%d,%.2f,%.2f,10.00,2,1,0,%s",
                    id, (gx - 1) * 20.0, (gy - 1) * 20.0, table.concat(nbrs, ";")
                )
            end
        end
        gridLines[#gridLines + 1] = "P,1,0.00,0.00,10.00,1,1,0,"
        local gridGraph = assert(logic.parseGraph(table.concat(gridLines, "\n"), "file"))
        local gridPath = logic.findPath(gridGraph, "vehicle", 1, dim * dim, 1000)
        assert_eq(#gridPath, 2 * dim - 1)
        assert_eq(gridPath[1], 1)
        assert_eq(gridPath[#gridPath], dim * dim)
    end)

    it("parses extended directed edge metadata (id:lanes:oneWay:tl) mixed with short format", function()
        local directedText = table.concat({
            "GTASANAV 1",
            "V,101,0.00,0.00,10.00,2,2,0,102:2:1:1;104",
            "V,102,0.00,100.00,10.00,2,2,0,103:3:1:2",
            "V,103,0.00,200.00,10.00,3,3,0,",
            "V,104,100.00,0.00,10.00,1,1,0,101;103:1:0:0",
            "P,501,0.00,0.00,10.00,1,1,0,502",
            "P,502,0.00,50.00,10.00,1,1,0,501",
        }, "\n")
        local dGraph, err = logic.parseGraph(directedText, "file")
        assert_nil(err)
        assert_not_nil(dGraph)

        local n101 = logic.getNodeById(dGraph, "vehicle", 101)
        assert_not_nil(n101)
        assert_eq(#n101.neighbors, 2)
        assert_eq(n101.neighbors[1], 102)
        assert_eq(n101.neighbors[2], 104)

        -- North (0 deg) from 101 -> 102 with extended metadata (2 lanes, oneWay=true, tl=1)
        local next102 = logic.getNextNode(dGraph, "vehicle", 101, nil, 0)
        assert_not_nil(next102)
        assert_eq(next102.id, 102)
        assert_eq(next102.edgeLanes, 2)
        assert_eq(next102.oneWay, true)
        assert_eq(next102.tl, 1)

        -- East (270 deg) from 101 -> 104 with legacy short format defaults
        local next104 = logic.getNextNode(dGraph, "vehicle", 101, nil, 270)
        assert_not_nil(next104)
        assert_eq(next104.id, 104)
        assert_eq(next104.edgeLanes, 1)
        assert_eq(next104.oneWay, false)
        assert_eq(next104.tl, 0)

        -- North (0 deg) from 102 -> 103 with extended metadata (3 lanes, oneWay=true, tl=2)
        local next103 = logic.getNextNode(dGraph, "vehicle", 102, 101, 0)
        assert_not_nil(next103)
        assert_eq(next103.id, 103)
        assert_eq(next103.edgeLanes, 3)
        assert_eq(next103.oneWay, true)
        assert_eq(next103.tl, 2)

        -- Malformed extended neighbor token must be rejected
        local badGraph, badErr = logic.parseGraph(table.concat({
            "GTASANAV 1",
            "V,1,0.00,0.00,10.00,2,1,0,2:2:9:0",
            "V,2,0.00,50.00,10.00,2,1,0,1",
            "P,1,0.00,0.00,10.00,1,1,0,",
        }, "\n"), "file")
        assert_nil(badGraph)
        assert_not_nil(badErr)
    end)

    it("findNearestNode uses 3D vertical penalty (dz<=6m, score=d2+4*dz) and preserves 2D when z is nil", function()
        local bridgeText = table.concat({
            "GTASANAV 1",
            -- Overpass bridge node directly above (100, 100) at z = 28.5 (15m above ground)
            "V,10,100.00,100.00,28.50,2,2,0,13",
            "V,13,150.00,100.00,28.50,2,2,0,10",
            -- Ground road under the overpass at z = 13.5, 12m away in 2D
            "V,11,112.00,100.00,13.50,2,1,0,12",
            "V,12,140.00,100.00,13.50,2,1,0,11",
            -- Far ground road at z = 14.0, 70m away in 2D vs overpass directly overhead at (0, 0, 30.0)
            "V,20,0.00,0.00,30.00,2,2,0,",
            "V,21,70.00,0.00,14.00,2,1,0,",
            -- Deterministic tie-break nodes (same score, same dz -> lowest id wins)
            "V,31,500.00,500.00,10.00,2,1,0,",
            "V,30,520.00,500.00,10.00,2,1,0,",
            "P,501,100.00,100.00,13.50,1,1,0,",
        }, "\n")
        local bGraph = assert(logic.parseGraph(bridgeText, "file"))

        -- Under the overpass at z = 13.5: MUST pick ground road 11 instead of overpass 10 (15m above)
        local underBridge = logic.findNearestNode(bGraph, "vehicle", 100.0, 100.0, 13.5, 60.0)
        assert_not_nil(underBridge)
        assert_eq(underBridge.id, 11)

        -- On top of the overpass at z = 28.5: MUST pick overpass node 10
        local onBridge = logic.findNearestNode(bGraph, "vehicle", 100.0, 100.0, 28.5, 60.0)
        assert_not_nil(onBridge)
        assert_eq(onBridge.id, 10)

        -- Pure 2D query (z == nil): preserves exact 2D distance behavior -> picks node 10 (d2 = 0)
        local query2D = logic.findNearestNode(bGraph, "vehicle", 100.0, 100.0, nil, 60.0)
        assert_not_nil(query2D)
        assert_eq(query2D.id, 10)

        -- Any node within dz <= 6.0m inside radius is preferred over dz > 6.0m even if d2 is larger
        local preferSameLevel = logic.findNearestNode(bGraph, "vehicle", 0.0, 0.0, 14.0, 100.0)
        assert_not_nil(preferSameLevel)
        assert_eq(preferSameLevel.id, 21)

        -- Fallback when NO node within dz <= 6.0m exists in radius: lowest score = d2 + dz * 4.0 wins
        local highQuery = logic.findNearestNode(bGraph, "vehicle", 100.0, 100.0, 45.0, 60.0)
        assert_not_nil(highQuery)
        assert_eq(highQuery.id, 10)

        -- Tie-break at midpoint (510, 500, 10): both 30 and 31 have d2=10, dz=0 -> lower id 30 wins
        local tieNode = logic.findNearestNode(bGraph, "vehicle", 510.0, 500.0, 10.0, 50.0)
        assert_not_nil(tieNode)
        assert_eq(tieNode.id, 30)
    end)

    it("getNextNode supports opts.excludeEmergency and avoids >115 deg turns when aligned neighbor exists", function()
        local flagsText = table.concat({
            "GTASANAV 1",
            -- Node 1 at (0,0) has emergency straight-North neighbor 2 (flags=1) and normal West neighbor 3 (flags=0)
            "V,1,0.00,0.00,10.00,2,1,0,2;3",
            "V,2,0.00,50.00,10.00,2,1,1,1",
            "V,3,-50.00,0.00,10.00,2,1,0,1",
            -- Node 4 only connects to emergency node 5 (fallback when all neighbors are flags ~= 0)
            "V,4,200.00,0.00,10.00,2,1,0,5",
            "V,5,250.00,0.00,10.00,2,1,1,4",
            -- Node 10 at (0,200) has extreme U-turn 11 (~169 deg from North) and aligned 12 (~104 deg)
            "V,10,0.00,200.00,10.00,2,1,0,11;12",
            "V,11,10.00,150.00,10.00,2,1,0,10",
            "V,12,-40.00,190.00,10.00,2,1,0,10",
            "P,501,0.00,0.00,10.00,1,1,0,",
        }, "\n")
        local fGraph = assert(logic.parseGraph(flagsText, "file"))

        -- Without opts: North (0 deg) picks node 2 (straight ahead)
        local defaultNext = logic.getNextNode(fGraph, "vehicle", 1, nil, 0)
        assert_not_nil(defaultNext)
        assert_eq(defaultNext.id, 2)

        -- With opts.excludeEmergency = true: avoids flags=1 node 2 and picks normal node 3
        local civNext = logic.getNextNode(fGraph, "vehicle", 1, nil, 0, { excludeEmergency = true })
        assert_not_nil(civNext)
        assert_eq(civNext.id, 3)

        -- Fallback when all neighbors have flags ~= 0: still returns node 5 instead of nil
        local fallbackNext = logic.getNextNode(fGraph, "vehicle", 4, nil, 270, { excludeEmergency = true })
        assert_not_nil(fallbackNext)
        assert_eq(fallbackNext.id, 5)

        -- Extreme turn avoidance: heading North (0 deg), prefers 12 (~104 deg <= 115 deg) over 11 (~169 deg)
        local alignedNext = logic.getNextNode(fGraph, "vehicle", 10, nil, 0)
        assert_not_nil(alignedNext)
        assert_eq(alignedNext.id, 12)
    end)

    it("findPath applies 1.8x wrong-way penalty and penalizes abrupt vertical jumps (dz > 6m)", function()
        -- Highway 101(0,0) -> 102(0,100) -> 103(0,200) is strictly one-way North (100m per segment).
        -- Node 102 has a 600m legal detour to 101 via 105(250,100) -> 106(250,0) -> 101(0,0)
        -- (detour length = 250 + 100 + 250 = 600m > wrong-way 100m * 1.8 = 180m).
        local hwText = table.concat({
            "GTASANAV 1",
            "V,101,0.00,0.00,10.00,2,3,0,102:2:1:0",
            "V,102,0.00,100.00,10.00,2,3,0,103:2:1:0;105:1:0:0",
            "V,103,0.00,200.00,10.00,2,3,0,",
            "V,105,250.00,100.00,10.00,1,1,0,106:1:0:0",
            "V,106,250.00,0.00,10.00,1,1,0,101:1:0:0",
            "P,501,0.00,0.00,10.00,1,1,0,502",
            "P,502,0.00,50.00,10.00,1,1,0,501",
        }, "\n")
        local hwGraph = assert(logic.parseGraph(hwText, "file"))

        -- 1) From sink/tip 103 to 101: normal findPath has no outgoing legal edges -> returns {}
        local normalFrom103 = logic.findPath(hwGraph, "vehicle", 103, 101, 50)
        assert_eq(#normalFrom103, 0)

        -- 2) With allowWrongWay=true, police can traverse reverseNeighbors 103 -> 102 -> 101
        local policeFrom103 = logic.findPath(hwGraph, "vehicle", 103, 101, 50, true)
        assert_eq(#policeFrom103, 3)
        assert_eq(policeFrom103[1], 103)
        assert_eq(policeFrom103[2], 102)
        assert_eq(policeFrom103[3], 101)

        -- 3) From 102 to 101: normal findPath MUST take the 600m legal detour (102 -> 105 -> 106 -> 101)
        local normalFrom102 = logic.findPath(hwGraph, "vehicle", 102, 101, 50)
        assert_eq(#normalFrom102, 4)
        assert_eq(normalFrom102[1], 102)
        assert_eq(normalFrom102[2], 105)
        assert_eq(normalFrom102[3], 106)
        assert_eq(normalFrom102[4], 101)

        -- 4) From 102 to 101 with allowWrongWay=true: wrong-way costs 100 * 1.8 = 180 < 600 -> takes 102 -> 101
        local policeFrom102 = logic.findPath(hwGraph, "vehicle", 102, 101, 50, true)
        assert_eq(#policeFrom102, 2)
        assert_eq(policeFrom102[1], 102)
        assert_eq(policeFrom102[2], 101)

        -- 5a) With a 150m legal detour (< 180m = 100m * 1.8), allowWrongWay=true MUST prefer legal!
        local shortDetourText = table.concat({
            "GTASANAV 1",
            "V,101,0.00,0.00,10.00,2,3,0,102:2:1:0",
            "V,102,0.00,100.00,10.00,2,3,0,105:1:0:0",
            "V,105,25.00,100.00,10.00,1,1,0,106:1:0:0",
            "V,106,25.00,0.00,10.00,1,1,0,101:1:0:0",
            "P,501,0.00,0.00,10.00,1,1,0,",
        }, "\n")
        local shortDetourGraph = assert(logic.parseGraph(shortDetourText, "file"))
        -- Legal path 102 -> 105 -> 106 -> 101 has length 25 + 100 + 25 = 150m < 180m (1.8x wrong-way cost)
        local policeShortLegal = logic.findPath(shortDetourGraph, "vehicle", 102, 101, 50, true)
        assert_eq(#policeShortLegal, 4)
        assert_eq(policeShortLegal[1], 102)
        assert_eq(policeShortLegal[2], 105)
        assert_eq(policeShortLegal[3], 106)
        assert_eq(policeShortLegal[4], 101)

        -- 5b) With a 400m legal detour (> 180m = 100m * 1.8), allowWrongWay=true MUST take direct 100m wrong-way!
        local longDetourText = table.concat({
            "GTASANAV 1",
            "V,101,0.00,0.00,10.00,2,3,0,102:2:1:0",
            "V,102,0.00,100.00,10.00,2,3,0,105:1:0:0",
            "V,105,150.00,100.00,10.00,1,1,0,106:1:0:0",
            "V,106,150.00,0.00,10.00,1,1,0,101:1:0:0",
            "P,501,0.00,0.00,10.00,1,1,0,",
        }, "\n")
        local longDetourGraph = assert(logic.parseGraph(longDetourText, "file"))
        local policeDirectWrongWay = logic.findPath(longDetourGraph, "vehicle", 102, 101, 50, true)
        assert_eq(#policeDirectWrongWay, 2)
        assert_eq(policeDirectWrongWay[1], 102)
        assert_eq(policeDirectWrongWay[2], 101)

        -- 6) Abrupt vertical jump penalty (dz > 6.0 adds dz * 3.0 to g):
        --    Route via 2 has 2D length 100m but two 15m vertical jumps (+90m penalty = 190m)
        --    Route via 3 is flat (dz = 0) with 2D length ~122m < 190m -> MUST pick 1 -> 3 -> 4
        local zJumpText = table.concat({
            "GTASANAV 1",
            "V,1,0.00,0.00,10.00,2,1,0,2;3",
            "V,2,50.00,0.00,25.00,2,1,0,1;4",
            "V,3,50.00,35.00,10.00,2,1,0,1;4",
            "V,4,100.00,0.00,10.00,2,1,0,2;3",
            "P,501,0.00,0.00,10.00,1,1,0,",
        }, "\n")
        local zJumpGraph = assert(logic.parseGraph(zJumpText, "file"))
        local smoothPath = logic.findPath(zJumpGraph, "vehicle", 1, 4, 50)
        assert_eq(#smoothPath, 3)
        assert_eq(smoothPath[1], 1)
        assert_eq(smoothPath[2], 3)
        assert_eq(smoothPath[3], 4)
    end)
end)

describe("gtasa_nav :: s_main.lua lifecycle and MTA exports", function()
    beforeEach(function()
        mock.reset()
        mock.installGlobals()
    end)

    it("loads assets/nav_graph.dat on onResourceStart when valid and exposes all 8 exports", function()
        mock.setVirtualFile("assets/nav_graph.dat", SAMPLE_GRAPH_TEXT)
        loadNavMain()
        triggerEvent("onResourceStart", resourceRoot, resource)

        assert_true(exports.gtasa_nav:isLoaded())
        local stats = exports.gtasa_nav:getStats()
        assert_eq(stats.source, "file")
        assert_eq(stats.vehicleNodes, 10)
        assert_eq(stats.pedNodes, 3)

        local node = exports.gtasa_nav:getNodeById("vehicle", 101)
        assert_not_nil(node)
        assert_eq(node.id, 101)

        local nearest = exports.gtasa_nav:findNearestNode("vehicle", 2496, -1688, 13.5, 50)
        assert_not_nil(nearest)
        assert_eq(nearest.id, 101)

        local ring = exports.gtasa_nav:getNodesInRing("vehicle", 2495, -1688, 13.5, 80, 160, 5)
        assert_eq(#ring, 4)

        local nextNode = exports.gtasa_nav:getNextNode("ped", 502, 501, nil)
        assert_not_nil(nextNode)
        assert_eq(nextNode.id, 503)

        -- Verify exports.gtasa_nav:getNextNode forwards 5th arg opts (excludeEmergency)
        -- Node 105 has neighbors 102 (flags=0, South), 104 (flags=0, West), 106 (flags=1, East=270 deg)
        local nextNoEmerg = exports.gtasa_nav:getNextNode("vehicle", 105, 104, 270, { excludeEmergency = true })
        assert_not_nil(nextNoEmerg)
        assert_eq(nextNoEmerg.id, 102)

        local path = exports.gtasa_nav:findPath("vehicle", 101, 106, 50)
        assert_eq(#path, 4)

        local pathCoords = exports.gtasa_nav:findPathCoords("vehicle", 101, 106, 50)
        assert_eq(#pathCoords, 4)
        assert_eq(pathCoords[1].id, 101)
        assert_near(pathCoords[1].x, 2495.0, 0.01)
        assert_near(pathCoords[1].y, -1688.0, 0.01)
        assert_near(pathCoords[1].z, 13.5, 0.01)
        assert_eq(pathCoords[3].id, 105)
        assert_eq(pathCoords[4].id, 106)
        assert_near(pathCoords[4].x, 2750.0, 0.01)
        assert_near(pathCoords[4].y, -1588.0, 0.01)
        assert_near(pathCoords[4].z, 14.0, 0.01)

        local singleCoords = exports.gtasa_nav:findPathCoords("vehicle", 101, 101, 50)
        assert_eq(#singleCoords, 1)
        assert_eq(singleCoords[1].id, 101)

        local partialCoords = exports.gtasa_nav:findPathCoords("vehicle", 101, 106, 1)
        assert_eq(#partialCoords, 2)
        assert_eq(partialCoords[1].id, 101)
        assert_eq(partialCoords[2].id, 102)

        assert_eq(#exports.gtasa_nav:findPathCoords("invalid_type", 101, 106, 50), 0)
        assert_eq(#exports.gtasa_nav:findPathCoords("vehicle", 999999, 106, 50), 0)
        assert_eq(#exports.gtasa_nav:findPathCoords("vehicle", 301, 106, 50), 0)
        assert_eq(#exports.gtasa_nav:findPathCoords("vehicle", 101, 106, 0), 0)

        mock.setVirtualFile("assets/nav_graph.dat", table.concat({
            "GTASANAV 1",
            "V,10,0.00,0.00,10.00,2,2,0,20:2:1:0",
            "V,20,0.00,100.00,10.00,2,2,0,",
            "P,1,0.00,0.00,10.00,1,1,0,",
        }, "\n"))
        triggerEvent("onResourceStart", resourceRoot, resource)
        assert_eq(#exports.gtasa_nav:findPath("vehicle", 20, 10, 50), 0)
        local wwPath = exports.gtasa_nav:findPath("vehicle", 20, 10, 50, true)
        assert_eq(#wwPath, 2)
        assert_eq(wwPath[1], 20)
        assert_eq(wwPath[2], 10)
    end)

    it("falls back automatically to s_fallback_graph.lua when nav_graph.dat is missing or corrupted", function()
        -- Missing file
        loadNavMain()
        triggerEvent("onResourceStart", resourceRoot, resource)

        assert_true(exports.gtasa_nav:isLoaded())
        local statsMissing = exports.gtasa_nav:getStats()
        assert_eq(statsMissing.source, "fallback")
        assert_true(statsMissing.vehicleNodes >= 40)
        assert_true(statsMissing.pedNodes >= 30)

        -- Corrupted file
        mock.setVirtualFile("assets/nav_graph.dat", "CORRUPTED_DATA_WITHOUT_HEADER")
        triggerEvent("onResourceStart", resourceRoot, resource)

        assert_true(exports.gtasa_nav:isLoaded())
        local statsCorrupt = exports.gtasa_nav:getStats()
        assert_eq(statsCorrupt.source, "fallback")
        assert_true(statsCorrupt.vehicleNodes >= 40)

        -- Incomplete file with V > 0 and P == 0 must also trigger fallback
        mock.setVirtualFile(
            "assets/nav_graph.dat",
            "GTASANAV 1\nV,1,2495.00,-1688.00,13.50,2,1,0,2\nV,2,2510.00,-1688.00,13.50,2,1,0,1"
        )
        triggerEvent("onResourceStart", resourceRoot, resource)

        assert_true(exports.gtasa_nav:isLoaded())
        local statsMissingP = exports.gtasa_nav:getStats()
        assert_eq(statsMissingP.source, "fallback")
        assert_true(statsMissingP.vehicleNodes >= 40)
        assert_true(statsMissingP.pedNodes >= 30)
    end)

    it("recovers safely to fallback via pcall if parseGraph throws an unexpected runtime error", function()
        mock.setVirtualFile("assets/nav_graph.dat", SAMPLE_GRAPH_TEXT)
        loadNavMain()

        local origParseGraph = _G.GtasaNavLogic.parseGraph
        _G.GtasaNavLogic.parseGraph = function(content, sourceName)
            if sourceName == "file" then
                error("simulated unexpected parser crash")
            end
            return origParseGraph(content, sourceName)
        end

        local ok = pcall(triggerEvent, "onResourceStart", resourceRoot, resource)
        assert_true(ok, "onResourceStart must catch parseGraph errors via pcall")
        assert_true(exports.gtasa_nav:isLoaded())
        local stats = exports.gtasa_nav:getStats()
        _G.GtasaNavLogic.parseGraph = origParseGraph
        assert_eq(stats.source, "fallback")
        assert_true(stats.vehicleNodes >= 40)
        assert_true(stats.pedNodes >= 30)
    end)
end)

if not _G.__RUN_TESTS_ACTIVE then
    local summary = runner.getSummary()
    print(string.format("\nPassed: %d, Failed: %d", summary.passed, summary.failed))
    if summary.failed > 0 then
        os.exit(1)
    end
end
