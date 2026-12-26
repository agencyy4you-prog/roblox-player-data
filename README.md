# roblox-player-data

Session-locked player saves for Roblox, in one strict Luau module with no dependencies.

If a player leaves one server and joins another before the first has finished saving, both servers can write to the same save. That is how items get duplicated or progress disappears. This module lets only one server own a player's data at a time.

## What it handles

- Two servers loading the same player: the second is told the data is locked
- A crashed server: its lock expires after 180 seconds
- A server that lost its lock: its late save is refused, so it can't erase newer progress
- DataStore errors: retried with increasing delays
- A failed load: reported as an error, never replaced with default data
- Changes to your data format: numbered migrations run on load

## Usage

```luau
local playerData = PlayerData.new({
	store = DataStoreService:GetDataStore("PlayerData"),
	serverId = game.JobId,
	version = 1,
	defaults = { coins = 0 },
})

local data, reason = playerData:Load(key)
if data then
	data.coins += 10
	playerData:Save(key)
	playerData:Release(key) -- when the player leaves
end
```

`reason` is `locked`, `failed`, `newer_version` or `already_loaded`. A full server script with autosave and shutdown handling is in [example/Main.server.luau](example/Main.server.luau).

## Tests

The store, clock and wait function are passed in, so the tests run outside Roblox with the [Luau command line tool](https://github.com/luau-lang/luau/releases):

```
luau test/PlayerData.test.luau
```

They use a fake store that can fail on demand. They don't replace a playtest in Studio against a real DataStore.

## Limits

- Autosave more often than the lock timeout, or another server can take over
- Save plain tables only, not Instances or CFrames
- For a large live game, also look at ProfileStore, a widely used library for the same problem

This is a sample by [Agencyy4you](https://agencyy4you.com), not client code. MIT licence.
