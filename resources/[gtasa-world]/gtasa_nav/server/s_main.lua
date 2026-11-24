-- luacheck: globals GtasaNavLogic GtasaFallbackGraph
-- luacheck: globals fileExists fileOpen fileGetSize fileRead fileClose outputDebugString addEventHandler resourceRoot
-- luacheck: globals isLoaded getStats getNodeById findNearestNode getNodesInRing getNextNode findPath findPathCoords
-- Adaptador MTA:SA 1.6.0 Server para gtasa_nav

local NAV_GRAPH_FILE_PATH = "assets/nav_graph.dat"
local activeGraph = nil

local function activateFallbackGraph(reason)
    if type(outputDebugString) == "function" then
        outputDebugString(
            "[gtasa_nav] Aviso: usando grafo fallback de Los Santos (" .. tostring(reason) .. ")",
            2
        )
    end
    local fbGraph, fbErr = GtasaNavLogic.loadFallback(GtasaFallbackGraph)
    if not fbGraph and type(outputDebugString) == "function" then
        outputDebugString("[gtasa_nav] Erro critico ao carregar fallback: " .. tostring(fbErr), 1)
    end
    activeGraph = fbGraph
    return activeGraph
end

local function readNavGraphFile(path)
    if type(fileExists) ~= "function" or not fileExists(path) then
        return nil, "file missing: " .. tostring(path)
    end
    local fh = fileOpen(path, true)
    if not fh then
        return nil, "cannot open file: " .. tostring(path)
    end
    local size = fileGetSize(fh)
    local content = ""
    if type(size) == "number" and size > 0 then
        content = fileRead(fh, size) or ""
    end
    fileClose(fh)
    if content == "" then
        return nil, "empty file: " .. tostring(path)
    end
    return content, nil
end

local function initializeNavGraph()
    local content, readErr = readNavGraphFile(NAV_GRAPH_FILE_PATH)
    if not content then
        return activateFallbackGraph(readErr)
    end
    local ok, parsedGraph, parseErr = pcall(GtasaNavLogic.parseGraph, content, "file")
    if not ok then
        return activateFallbackGraph("parseGraph exception: " .. tostring(parsedGraph))
    end
    if not parsedGraph then
        return activateFallbackGraph(parseErr)
    end
    activeGraph = parsedGraph
    return activeGraph
end

local function ensureGraphLoaded()
    if not activeGraph then
        initializeNavGraph()
    end
    return activeGraph
end

function isLoaded()
    return GtasaNavLogic.isLoaded(ensureGraphLoaded())
end

function getStats()
    return GtasaNavLogic.getStats(ensureGraphLoaded())
end

function getNodeById(nodeType, nodeId)
    return GtasaNavLogic.getNodeById(ensureGraphLoaded(), nodeType, nodeId)
end

function findNearestNode(nodeType, x, y, z, maxRadius)
    return GtasaNavLogic.findNearestNode(ensureGraphLoaded(), nodeType, x, y, z, maxRadius)
end

function getNodesInRing(nodeType, x, y, z, minRadius, maxRadius, limit)
    return GtasaNavLogic.getNodesInRing(ensureGraphLoaded(), nodeType, x, y, z, minRadius, maxRadius, limit)
end

function getNextNode(nodeType, currentNodeId, prevNodeId, preferredHeading, opts)
    return GtasaNavLogic.getNextNode(
        ensureGraphLoaded(), nodeType, currentNodeId, prevNodeId, preferredHeading, opts
    )
end

function findPath(nodeType, startNodeId, goalNodeId, maxSteps, allowWrongWay)
    return GtasaNavLogic.findPath(
        ensureGraphLoaded(), nodeType, startNodeId, goalNodeId, maxSteps, allowWrongWay
    )
end

function findPathCoords(nodeType, startNodeId, goalNodeId, maxSteps, allowWrongWay)
    local graph = ensureGraphLoaded()
    local pathIds = GtasaNavLogic.findPath(
        graph, nodeType, startNodeId, goalNodeId, maxSteps, allowWrongWay
    )
    if type(pathIds) ~= "table" or #pathIds == 0 then
        return {}
    end
    local coords = {}
    for i = 1, #pathIds do
        local nid = pathIds[i]
        local node = GtasaNavLogic.getNodeById(graph, nodeType, nid)
        if node then
            coords[#coords + 1] = {
                id = nid,
                x = node.x,
                y = node.y,
                z = node.z,
            }
        end
    end
    return coords
end

if type(addEventHandler) == "function" and resourceRoot ~= nil then
    addEventHandler("onResourceStart", resourceRoot, function()
        initializeNavGraph()
    end)
end
