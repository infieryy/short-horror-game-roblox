-- Builds the lobby: the camp outside the town's south gate (Workspace.Lobby), from assets/buildings/lobby.py.
-- Run in Studio in edit mode, after 01_install_modules.luau (or the model files) has installed BuildingData
-- with the lobby in it. Safe to re-run: it replaces the lobby that stands.
local LobbyBuilder = require(game:GetService("ServerStorage").DesertFps.Lobby.LobbyBuilder)
local pieces = LobbyBuilder.build()
print(`Lobby: {pieces} kit pieces`)
