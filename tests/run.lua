-- Test entry point. The runner must set the global OGP_ROOT to the addon folder
-- before calling this file.

local root = assert(OGP_ROOT, "OGP_ROOT is not set")
package.path = root .. "/tests/?.lua;" .. package.path

local T = require("framework")
local Mock = require("gmod_mock")

local suites = { "test_log", "test_addon", "test_keys", "test_keys_net", "test_keys_bind", "test_net_permissions", "test_commands", "test_files", "test_players", "test_players_commands", "test_entities", "test_world" }

for _, name in ipairs(suites) do
    print(name)
    dofile(root .. "/tests/" .. name .. ".lua")(T, Mock, root)
end

return T.run()
