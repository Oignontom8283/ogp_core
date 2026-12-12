-- The command system: the parser of arguments with its types, the fuzzy search, the values (durations...), and what runs a command
-- from the console and the chat (permission, confirmation, logs). The registry itself is the module "commands".
return {
    "sh_fuzzy.lua",
    "sh_values.lua",
    "sh_args.lua",
    "sv_args.lua",
    "sv_exec.lua",
    "sv_suggest.lua",
    "sv_player_commands.lua",
    "sv_server_commands.lua",
    "cl_suggest.lua",
}
