-- Minimal test framework.

local T = { tests = {} }

function T.test(name, fn)
    T.tests[#T.tests + 1] = { name = name, fn = fn }
end

function T.eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%sexpected %s, got %s", msg and (msg .. ": ") or "", tostring(expected), tostring(actual)), 2)
    end
end

function T.truthy(value, msg)
    if not value then error(msg or "expected a truthy value", 2) end
end

function T.falsy(value, msg)
    if value then error(msg or "expected a falsy value", 2) end
end

function T.contains(text, part, msg)
    if not string.find(text, part, 1, true) then
        error(string.format("%sexpected output to contain %q, got:\n%s", msg and (msg .. ": ") or "", part, text), 2)
    end
end

function T.raises(fn, part, msg)
    local ok, err = pcall(fn)
    if ok then error((msg or "expected an error") .. " but none was raised", 2) end
    if part and not string.find(tostring(err), part, 1, true) then
        error(string.format("expected error containing %q, got %q", part, tostring(err)), 2)
    end
end

-- Runs every registered test, returns the number of failures.
function T.run()
    local failures = 0
    for _, case in ipairs(T.tests) do
        local ok, err = pcall(case.fn)
        if ok then
            print("  ok    " .. case.name)
        else
            failures = failures + 1
            print("  FAIL  " .. case.name)
            print("        " .. tostring(err))
        end
    end
    print(string.format("%d tests, %d failed", #T.tests, failures))
    return failures
end

return T
