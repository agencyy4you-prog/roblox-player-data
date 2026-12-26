local PlayerData = require("../src/PlayerData")

local function copy(v)
	if type(v) ~= "table" then return v end
	local c = {}
	for k, x in v do c[k] = copy(x) end
	return c
end

-- Stands in for a DataStore. failures = how many calls to fail first.
-- failAfterWrite = fail once after the value was already stored.
local function fakeStore()
	local store = { values = {}, failures = 0, failAfterWrite = false, calls = 0 }
	function store:UpdateAsync(key, transform)
		self.calls += 1
		if self.failures > 0 then
			self.failures -= 1
			error("throttled")
		end
		local new = transform(copy(self.values[key]))
		if new ~= nil then self.values[key] = copy(new) end
		if self.failAfterWrite then
			self.failAfterWrite = false
			error("response lost")
		end
		return new
	end
	return store
end

local clock = 1000
local function server(store, id, extra)
	local config = {
		store = store, serverId = id, version = 1,
		defaults = { coins = 0, settings = { music = true } },
		now = function() return clock end,
		wait = function() end,
	}
	for k, v in extra or {} do (config :: any)[k] = v end
	return PlayerData.new(config :: any)
end

local passed, failed = 0, 0
local function test(name, fn)
	clock = 1000
	local ok, err = pcall(fn)
	if ok then passed += 1 else failed += 1 end
	print((if ok then "ok    " else "FAIL  ") .. name .. (if ok then "" else "\n      " .. tostring(err)))
end

test("a new player gets their own copy of the defaults", function()
	local s = server(fakeStore(), "A")
	local one, two = s:Load("1"), s:Load("2")
	one.settings.music = false
	assert(two.settings.music == true)
end)

test("progress survives release and reload on another server", function()
	local store = fakeStore()
	local a, b = server(store, "A"), server(store, "B")
	a:Load("1").coins = 50
	assert(a:Release("1"))
	assert(b:Load("1").coins == 50)
end)

test("a second server cannot load a locked player", function()
	local store = fakeStore()
	server(store, "A"):Load("1")
	local data, reason = server(store, "B"):Load("1")
	assert(data == nil and reason == "locked")
end)

test("a crashed server's lock expires", function()
	local store = fakeStore()
	server(store, "A"):Load("1")
	clock += 181
	assert(server(store, "B"):Load("1") ~= nil)
end)

test("saving renews the lock", function()
	local store = fakeStore()
	local a = server(store, "A")
	a:Load("1")
	clock += 170
	assert(a:Save("1"))
	clock += 170
	local _, reason = server(store, "B"):Load("1")
	assert(reason == "locked")
end)

test("a server that lost its lock cannot overwrite newer progress", function()
	local store = fakeStore()
	local a, b = server(store, "A"), server(store, "B")
	a:Load("1").coins = 5
	clock += 181
	b:Load("1").coins = 99
	assert(b:Save("1"))
	assert(a:Save("1") == false)
	assert(a:Release("1") == false)
	assert(store.values["1"].data.coins == 99)
end)

test("short outages are retried", function()
	local store = fakeStore()
	store.failures = 3
	assert(server(store, "A"):Load("1") ~= nil)
	assert(store.calls == 4)
end)

test("a long outage reports failure instead of handing out default data", function()
	local store = fakeStore()
	store.failures = 99
	local data, reason = server(store, "A"):Load("1")
	assert(data == nil and reason == "failed")
end)

test("a load that was stored but reported as failed can be retried", function()
	local store = fakeStore()
	store.failAfterWrite = true
	assert(server(store, "A"):Load("1") ~= nil)
end)

test("loading the same player twice is refused", function()
	local a = server(fakeStore(), "A")
	a:Load("1")
	local _, reason = a:Load("1")
	assert(reason == "already_loaded")
end)

test("old data is migrated and new fields are filled in", function()
	local store = fakeStore()
	store.values["1"] = { version = 1, data = { gold = 7 } }
	local s = server(store, "A", {
		version = 2,
		migrations = { [1] = function(d) d.coins = d.gold; d.gold = nil; return d end },
	})
	local data = s:Load("1")
	assert(data.coins == 7 and data.gold == nil and data.settings.music == true)
	assert(store.values["1"].version == 2)
end)

test("a missing migration leaves stored data untouched", function()
	local store = fakeStore()
	store.values["1"] = { version = 1, data = { gold = 7 } }
	local data, reason = server(store, "A", { version = 2 }):Load("1")
	assert(data == nil and reason == "failed")
	assert(store.values["1"].data.gold == 7 and store.values["1"].lock == nil)
end)

test("an old server refuses data saved by a newer version", function()
	local store = fakeStore()
	store.values["1"] = { version = 5, data = {} }
	local _, reason = server(store, "A"):Load("1")
	assert(reason == "newer_version")
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then error("tests failed") end
