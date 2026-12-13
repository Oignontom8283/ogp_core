-- Test entry point. The runner must set the global OGP_ROOT to the addon folder
-- before calling this file.

local root = assert(OGP_ROOT, "OGP_ROOT is not set")
package.path = root .. "/test/support/?.lua;" .. package.path

local T = require("framework")
local Mock = require("gmod_mock")

-- One folder per module under test/, mirroring lua/ogp_core/.
local suites = {
    "loader/test_loader",
    "log/test_log",
    "net/test_net",
    "files/test_files",
    "objects/test_objects",
    "addon/test_addon",
    "commands/test_commands",
    "cmd/test_values",
    "cmd/test_args",
    "cmd/test_exec",
    "cmd/test_suggest",
    "cmd/test_player_commands",
    "rules/test_rules",
    "mod/test_mod",
    "tickets/test_tickets",
    "spam/test_spam",
    "keys/test_registry",
    "keys/test_network",
    "keys/test_bindings",
    "db/test_db",
    "logs/test_logs",
    "players/test_players",
    "players/test_storage",
    "permissions/test_permissions",
    "permissions/test_ranks",
    "players/test_commands",
    "actions/test_actions",
    "entities/test_entities",
    "entities/test_console",
    "ownership/test_ownership",
    "world/test_world",
    "darkrp/test_darkrp",
    "money/test_money",
    "loadout/test_loadout",
    "jobs/test_jobs",
    "config/test_toml",
    "config/test_toml_fuzz",
    "config/test_fields",
    "config/test_config",
    "config/test_config_header",
    "config/test_config_fuzz",
    "modules/test_modules",
    "perf/test_perf",
    "perf/test_profiler",
}

for _, name in ipairs(suites) do
    print(name)
    dofile(root .. "/test/" .. name .. ".lua")(T, Mock, root)
end

return T.run()
