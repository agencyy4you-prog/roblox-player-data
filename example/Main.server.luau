-- Example wiring for a Roblox server script.
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")

local PlayerData = require(ServerScriptService.PlayerData)

local AUTOSAVE_SECONDS = 60

local playerData = PlayerData.new({
	store = DataStoreService:GetDataStore("PlayerData"),
	serverId = if game.JobId ~= "" then game.JobId else "studio",
	version = 1,
	defaults = { coins = 0, settings = { music = true } },
})

-- Counts final saves in progress, so shutdown can wait for all of them.
local pendingReleases = 0

local function release(key: string)
	pendingReleases += 1
	if not playerData:Release(key) then
		warn(`No final save for {key}`)
	end
	pendingReleases -= 1
end

local function onPlayerAdded(player: Player)
	local key = tostring(player.UserId)
	local data, reason
	for _ = 1, 5 do
		data, reason = playerData:Load(key)
		if data or reason ~= "locked" or not player.Parent then
			break
		end
		task.wait(5) -- the previous server may still be saving
	end

	if not data then
		player:Kick("Your data could not be loaded. Please rejoin in a moment.")
		return
	end
	if not player.Parent then
		release(key) -- left while loading
		return
	end

	while player.Parent do
		task.wait(AUTOSAVE_SECONDS)
		if player.Parent and not playerData:Save(key) then
			warn(`Autosave failed for {key}`)
		end
	end
end

local function onPlayerRemoving(player: Player)
	release(tostring(player.UserId))
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

game:BindToClose(function()
	for _, player in Players:GetPlayers() do
		task.spawn(release, tostring(player.UserId))
	end
	local deadline = os.clock() + 25
	while pendingReleases > 0 and os.clock() < deadline do
		task.wait()
	end
end)
