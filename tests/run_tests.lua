-- Strict Lua 5.1.5 Test Discovery & Runner
local runner = require("tests.harness.test_runner")
local mock = require("tests.harness.mta_mock")

_G.__RUN_TESTS_ACTIVE = true

local EXCLUDED_FILES = {
    ["tests/run_tests.lua"] = true,
    ["tests/harness/test_runner.lua"] = true,
    ["tests/harness/mta_mock.lua"] = true,
}

local function normalizePath(path)
    local p = string.gsub(path, "\\", "/")
    p = string.gsub(p, "^%./", "")
    return p
end

local function discoverTestFiles()
    local files = {}
    local seen = {}
    local pipe = io.popen('find tests -type f \\( -name "*_spec.lua" -o -name "test_*.lua" \\) | sort')
    if pipe then
        for line in pipe:lines() do
            local norm = normalizePath(line)
            if norm ~= "" and not EXCLUDED_FILES[norm] and not seen[norm] then
                seen[norm] = true
                table.insert(files, norm)
            end
        end
        pipe:close()
    end
    table.sort(files)
    return files
end

local STDLIB_NAMES = { "math", "os", "string", "table", "io", "coroutine", "debug" }

local function snapshotTableShallow(tbl)
    local copy = {}
    for k, v in pairs(tbl) do
        copy[k] = v
    end
    return copy
end

local function restoreTableShallow(tbl, snap)
    local toRemove = {}
    for k, _ in pairs(tbl) do
        if snap[k] == nil then
            table.insert(toRemove, k)
        end
    end
    for i = 1, #toRemove do
        tbl[toRemove[i]] = nil
    end
    for k, v in pairs(snap) do
        tbl[k] = v
    end
end

local function snapshotLoaded()
    return snapshotTableShallow(package.loaded)
end

local function restoreLoaded(snap)
    restoreTableShallow(package.loaded, snap)
end

local function snapshotGlobals()
    local globalsSnap = snapshotTableShallow(_G)
    local stdlibsSnap = {}
    for i = 1, #STDLIB_NAMES do
        local libName = STDLIB_NAMES[i]
        local lib = _G[libName]
        if type(lib) == "table" then
            stdlibsSnap[libName] = {
                ref = lib,
                fields = snapshotTableShallow(lib),
            }
        end
    end
    return {
        globals = globalsSnap,
        stdlibs = stdlibsSnap,
    }
end

local function restoreGlobals(snap)
    restoreTableShallow(_G, snap.globals)
    for _, entry in pairs(snap.stdlibs) do
        restoreTableShallow(entry.ref, entry.fields)
    end
end

local targetFile = arg and arg[1]
local testFiles
if targetFile and targetFile ~= "" then
    testFiles = {}
    for i = 1, #arg do
        if arg[i] and arg[i] ~= "" then
            table.insert(testFiles, normalizePath(arg[i]))
        end
    end
else
    testFiles = discoverTestFiles()
end

if #testFiles == 0 then
    print("No test files found.")
    os.exit(1)
end

local totalPassed = 0
local totalFailed = 0
local allFailures = {}
local baseLoaded = snapshotLoaded()
local baseGlobals = snapshotGlobals()

for i = 1, #testFiles do
    local filePath = testFiles[i]
    print("=== Running " .. filePath .. " ===")
    restoreGlobals(baseGlobals)
    mock.reset()
    mock.installGlobals()
    runner.reset()
    runner.installGlobals()

    local chunk, loadErr = loadfile(filePath)
    if not chunk then
        totalFailed = totalFailed + 1
        table.insert(allFailures, {
            file = filePath,
            suite = "<load>",
            name = filePath,
            error = tostring(loadErr),
        })
        print("  [FAIL] Load error: " .. tostring(loadErr))
    else
        local ok, runErr = xpcall(chunk, debug.traceback)
        local summary = runner.getSummary()
        totalPassed = totalPassed + summary.passed
        totalFailed = totalFailed + summary.failed
        for j = 1, #summary.failures do
            local f = summary.failures[j]
            table.insert(allFailures, {
                file = filePath,
                suite = f.suite,
                name = f.name,
                error = f.error,
            })
        end
        if not ok then
            totalFailed = totalFailed + 1
            table.insert(allFailures, {
                file = filePath,
                suite = "<runtime>",
                name = filePath,
                error = tostring(runErr),
            })
            print("  [FAIL] Runtime error: " .. tostring(runErr))
        end
    end

    mock.reset()
    restoreLoaded(baseLoaded)
    restoreGlobals(baseGlobals)
end

print(string.format("\nPassed: %d, Failed: %d", totalPassed, totalFailed))
if totalFailed > 0 then
    print("Failures:")
    for i = 1, #allFailures do
        local f = allFailures[i]
        print(string.format("  %d) [%s] %s :: %s\n     %s", i, f.file, f.suite, f.name, f.error))
    end
    os.exit(1)
end

os.exit(0)
