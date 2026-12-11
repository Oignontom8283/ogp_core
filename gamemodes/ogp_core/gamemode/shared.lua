-- OGP Core as a gamemode: a server that runs OGP and nothing else. Everything is in the addon (lua/ogp_core/), loaded before the
-- gamemode; this only gives the game a gamemode to start ("+gamemode ogp_core").
--
-- It derives from sandbox for what the game gives there and OGP uses: the context menu (C), where OGP Admin and the menus of OGP are,
-- the spawn menu, and the right-click entries of entities.

DeriveGamemode("sandbox")

GM.Name = "OGP Core"
GM.Author = "OGP"
GM.TeamBased = false
