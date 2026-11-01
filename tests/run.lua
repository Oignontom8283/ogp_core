-- Test entry point. The runner must set the global OGP_ROOT to the addon folder
-- before calling this file.

local root = assert(OGP_ROOT, "OGP_ROOT is not set")
package.path = root .. "/tests/support/?.lua;" .. package.path

local T = require("framework")
local Mock = require("gmod_mock")

-- One folder per module under tests/, mirroring lua/ogp_core/.
local suites = {
    "loader/test_loader",
    "log/test_log",
    "net/test_net",
    "files/test_files",
    "addon/test_addon",
    "permissions/test_permissions",
    "commands/test_commands",
    "keys/test_registry",
    "keys/test_network",
    "keys/test_bindings",
    "players/test_players",
    "players/test_commands",
    "entities/test_entities",
    "props/test_props",
    "npcs/test_npcs",
    "world/test_world",
}

for _, name in ipairs(suites) do
    print(name)
    dofile(root .. "/tests/" .. name .. ".lua")(T, Mock, root)
end

return T.run()
