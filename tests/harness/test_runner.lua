-- Strict Lua 5.1.5 TDD Test Runner
local M = {}

local function formatValue(val, depth)
    depth = depth or 0
    local t = type(val)
    if t == "string" then
        return string.format("%q", val)
    elseif t == "number" or t == "boolean" or t == "nil" then
        return tostring(val)
    elseif t == "table" then
        if depth >= 2 then
            return tostring(val)
        end
        local parts = {}
        local count = 0
        for k, v in pairs(val) do
            count = count + 1
            if count > 10 then
                table.insert(parts, "...")
                break
            end
            table.insert(parts, "[" .. formatValue(k, depth + 1) .. "]=" .. formatValue(v, depth + 1))
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return tostring(val)
end

local function deepEqual(a, b, visited)
    if a == b then
        return true
    end
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    visited = visited or {}
    if visited[a] and visited[a][b] then
        return true
    end
    visited[a] = visited[a] or {}
    visited[a][b] = true

    for k, va in pairs(a) do
        local vb = b[k]
        if vb == nil or not deepEqual(va, vb, visited) then
            return false
        end
    end
    for k, _ in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

local function failWith(msg, detail)
    if msg and msg ~= "" then
        error(tostring(msg) .. " (" .. detail .. ")", 3)
    end
    error(detail, 3)
end

function M.new(opts)
    opts = opts or {}
    local instance = {}

    local state = {
        passed = 0,
        failed = 0,
        failures = {},
        suiteStack = {},
        quiet = opts.quiet == true,
    }

    local function runHookList(hooks)
        for i = 1, #hooks do
            hooks[i]()
        end
    end

    local function executeCase(suiteChain, caseItem)
        local beforeHooks = {}
        local afterHooks = {}
        local suiteNames = {}

        for i = 1, #suiteChain do
            local s = suiteChain[i]
            table.insert(suiteNames, s.name)
            for j = 1, #s.beforeEach do
                table.insert(beforeHooks, s.beforeEach[j])
            end
        end
        for i = #suiteChain, 1, -1 do
            local s = suiteChain[i]
            for j = 1, #s.afterEach do
                table.insert(afterHooks, s.afterEach[j])
            end
        end

        local ok, err = xpcall(function()
            runHookList(beforeHooks)
            caseItem.fn()
        end, debug.traceback)

        local afterOk, afterErr = xpcall(function()
            runHookList(afterHooks)
        end, debug.traceback)

        if not afterOk then
            if ok then
                ok = false
                err = afterErr
            else
                err = tostring(err) .. "\n[afterEach error] " .. tostring(afterErr)
            end
        end

        local suiteLabel = table.concat(suiteNames, " > ")
        if ok then
            state.passed = state.passed + 1
            if not state.quiet then
                print("  [PASS] " .. (suiteLabel ~= "" and (suiteLabel .. " :: ") or "") .. caseItem.name)
            end
        else
            state.failed = state.failed + 1
            table.insert(state.failures, {
                suite = suiteLabel,
                name = caseItem.name,
                error = tostring(err),
            })
            if not state.quiet then
                print("  [FAIL] " .. (suiteLabel ~= "" and (suiteLabel .. " :: ") or "") .. caseItem.name)
                print("         " .. tostring(err))
            end
        end
    end

    local function executeSuite(suite, parentChain)
        local chain = {}
        for i = 1, #parentChain do
            chain[i] = parentChain[i]
        end
        table.insert(chain, suite)

        for i = 1, #suite.items do
            local item = suite.items[i]
            if item.kind == "case" then
                executeCase(chain, item)
            elseif item.kind == "suite" then
                executeSuite(item.suite, chain)
            end
        end
    end

    function instance.reset()
        state.passed = 0
        state.failed = 0
        state.failures = {}
        state.suiteStack = {}
    end

    function instance.describe(suiteName, fn)
        assert(type(suiteName) == "string", "describe requires suiteName string")
        assert(type(fn) == "function", "describe requires callback function")

        local suite = {
            name = suiteName,
            beforeEach = {},
            afterEach = {},
            items = {},
        }

        local parent = state.suiteStack[#state.suiteStack]
        if parent then
            table.insert(parent.items, { kind = "suite", suite = suite })
        end

        table.insert(state.suiteStack, suite)
        local ok, err = xpcall(fn, debug.traceback)
        table.remove(state.suiteStack)

        if not ok then
            state.failed = state.failed + 1
            table.insert(state.failures, {
                suite = suiteName,
                name = "<describe block>",
                error = tostring(err),
            })
            if not state.quiet then
                print("  [FAIL] " .. suiteName .. " :: <describe block>")
                print("         " .. tostring(err))
            end
            return
        end

        if #state.suiteStack == 0 then
            executeSuite(suite, {})
        end
    end

    function instance.beforeEach(fn)
        assert(type(fn) == "function", "beforeEach requires function")
        local current = state.suiteStack[#state.suiteStack]
        assert(current ~= nil, "beforeEach must be called inside describe")
        table.insert(current.beforeEach, fn)
    end

    function instance.afterEach(fn)
        assert(type(fn) == "function", "afterEach requires function")
        local current = state.suiteStack[#state.suiteStack]
        assert(current ~= nil, "afterEach must be called inside describe")
        table.insert(current.afterEach, fn)
    end

    function instance.it(caseName, fn)
        assert(type(caseName) == "string", "it requires caseName string")
        assert(type(fn) == "function", "it requires callback function")
        local item = { kind = "case", name = caseName, fn = fn }
        local current = state.suiteStack[#state.suiteStack]
        if current then
            table.insert(current.items, item)
        else
            executeCase({}, item)
        end
    end

    function instance.assert_eq(actual, expected, msg)
        if not deepEqual(actual, expected) then
            failWith(msg, "expected " .. formatValue(expected) .. ", got " .. formatValue(actual))
        end
    end

    function instance.assert_neq(actual, unexpected, msg)
        if deepEqual(actual, unexpected) then
            failWith(msg, "expected value different from " .. formatValue(unexpected))
        end
    end

    function instance.assert_true(val, msg)
        if val ~= true then
            failWith(msg, "expected true, got " .. formatValue(val))
        end
    end

    function instance.assert_false(val, msg)
        if val ~= false then
            failWith(msg, "expected false, got " .. formatValue(val))
        end
    end

    function instance.assert_nil(val, msg)
        if val ~= nil then
            failWith(msg, "expected nil, got " .. formatValue(val))
        end
    end

    function instance.assert_not_nil(val, msg)
        if val == nil then
            failWith(msg, "expected non-nil value, got nil")
        end
    end

    function instance.assert_near(actual, expected, eps, msg)
        eps = eps or 1e-6
        if type(actual) ~= "number" or type(expected) ~= "number" then
            failWith(msg, "expected numbers for assert_near, got " .. type(actual) .. " and " .. type(expected))
        end
        if math.abs(actual - expected) > eps then
            local msgDetail = string.format(
                "expected %s within %s of %s",
                tostring(actual),
                tostring(eps),
                tostring(expected)
            )
            failWith(msg, msgDetail)
        end
    end

    function instance.assert_match(str, pattern, msg)
        if type(str) ~= "string" then
            failWith(msg, "expected string for assert_match, got " .. type(str))
        end
        if not string.find(str, pattern) then
            failWith(msg, "expected " .. formatValue(str) .. " to match pattern " .. formatValue(pattern))
        end
    end

    function instance.assert_error(fn, pattern, msg)
        if type(fn) ~= "function" then
            failWith(msg, "assert_error requires a function")
        end
        local ok, err = pcall(fn)
        if ok then
            failWith(msg, "expected function to throw an error, but it succeeded")
        end
        local errStr = tostring(err)
        if pattern and not string.find(errStr, pattern) then
            failWith(msg, "expected error " .. formatValue(errStr) .. " to match pattern " .. formatValue(pattern))
        end
        return errStr
    end

    function instance.getSummary()
        local copyFailures = {}
        for i = 1, #state.failures do
            copyFailures[i] = state.failures[i]
        end
        return {
            passed = state.passed,
            failed = state.failed,
            failures = copyFailures,
        }
    end

    function instance.run()
        return instance.getSummary()
    end

    function instance.installGlobals()
        local names = {
            "describe",
            "it",
            "beforeEach",
            "afterEach",
            "assert_eq",
            "assert_neq",
            "assert_true",
            "assert_false",
            "assert_nil",
            "assert_not_nil",
            "assert_near",
            "assert_match",
            "assert_error",
        }
        for i = 1, #names do
            local name = names[i]
            _G[name] = instance[name]
        end
    end

    return instance
end

local defaultRunner = M.new({ quiet = false })

local exportedKeys = {
    "describe",
    "it",
    "beforeEach",
    "afterEach",
    "assert_eq",
    "assert_neq",
    "assert_true",
    "assert_false",
    "assert_nil",
    "assert_not_nil",
    "assert_near",
    "assert_match",
    "assert_error",
    "reset",
    "getSummary",
    "run",
    "installGlobals",
}

for i = 1, #exportedKeys do
    local key = exportedKeys[i]
    M[key] = defaultRunner[key]
end

return M
