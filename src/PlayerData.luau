--!strict
-- Session-locked player data. The store, clock and wait function are passed in,
-- so the same code runs in Roblox and in a plain Luau test.

export type Store = {
	UpdateAsync: (self: any, key: string, transform: (stored: any) -> any) -> ...any,
}

export type Config = {
	store: Store,
	serverId: string,
	version: number,
	defaults: { [string]: any },
	-- migrations[n] turns version n data into version n + 1 data
	migrations: { [number]: (data: any) -> any }?,
	lockTimeout: number?,
	attempts: number?,
	now: (() -> number)?,
	wait: ((seconds: number) -> ())?,
}

export type LoadError = "already_loaded" | "locked" | "newer_version" | "failed"

type Session = { token: string, data: any }

local PlayerData = {}
PlayerData.__index = PlayerData

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in value do
		copy[key] = deepCopy(child)
	end
	return copy
end

local function fillMissing(data: any, defaults: any)
	for key, default in defaults do
		if data[key] == nil then
			data[key] = deepCopy(default)
		elseif type(default) == "table" and type(data[key]) == "table" then
			fillMissing(data[key], default)
		end
	end
end

function PlayerData.new(config: Config)
	return setmetatable({
		_store = config.store,
		_serverId = config.serverId,
		_version = config.version,
		_defaults = config.defaults,
		_migrations = config.migrations or {} :: { [number]: (any) -> any },
		_lockTimeout = config.lockTimeout or 180,
		_attempts = config.attempts or 4,
		_now = config.now or os.time,
		_wait = config.wait or function(seconds: number)
			(task :: any).wait(seconds)
		end,
		_sessions = {} :: { [string]: Session },
		_loading = {} :: { [string]: boolean },
		_nextToken = 0,
	}, PlayerData)
end

export type PlayerData = typeof(PlayerData.new({} :: Config))

function PlayerData._update(self: PlayerData, key: string, transform: (any) -> any): boolean
	local delaySeconds = 1
	for attempt = 1, self._attempts do
		local ok = pcall(function()
			self._store:UpdateAsync(key, transform)
		end)
		if ok then
			return true
		end
		if attempt < self._attempts then
			self._wait(delaySeconds)
			delaySeconds *= 2
		end
	end
	return false
end

function PlayerData._migrate(self: PlayerData, data: any, version: number): any
	for from = version, self._version - 1 do
		local step = self._migrations[from]
		if not step then
			error(`no migration from version {from}`)
		end
		data = step(data)
	end
	fillMissing(data, self._defaults)
	return data
end

-- Claims the key for this server and returns its data table. Change that table
-- directly, then call Save or Release. On an error, never fall back to default
-- data: saving it would overwrite the player's real progress.
function PlayerData.Load(self: PlayerData, key: string): (any, LoadError?)
	if self._sessions[key] or self._loading[key] then
		return nil, "already_loaded"
	end
	self._loading[key] = true
	self._nextToken += 1
	local token = `{self._serverId}/{self._nextToken}`

	local data: any = nil
	local reason: LoadError = "failed"

	local ok = self:_update(key, function(stored: any)
		-- UpdateAsync can run this more than once, so start clean each time.
		data = nil
		reason = "failed"
		local record = stored or { version = self._version, data = {} }
		local lock = record.lock
		if lock and lock.token ~= token and self._now() - lock.time < self._lockTimeout then
			reason = "locked"
			return nil
		end
		if record.version > self._version then
			reason = "newer_version"
			return nil
		end
		local migrated, result = pcall(function()
			return self:_migrate(deepCopy(record.data), record.version)
		end)
		if not migrated then
			return nil
		end
		data = result
		return {
			version = self._version,
			data = deepCopy(result),
			lock = { token = token, time = self._now() },
		}
	end)

	self._loading[key] = nil
	if not ok or data == nil then
		return nil, if ok then reason else "failed"
	end
	self._sessions[key] = { token = token, data = data }
	return data, nil
end

function PlayerData._write(self: PlayerData, key: string, session: Session, keepLock: boolean): boolean
	local snapshot = deepCopy(session.data)
	local owned = false
	local ok = self:_update(key, function(stored: any)
		owned = stored ~= nil and stored.lock ~= nil and stored.lock.token == session.token
		if not owned then
			-- Another server took over. Writing now would erase newer progress.
			return nil
		end
		return {
			version = self._version,
			data = snapshot,
			lock = if keepLock then { token = session.token, time = self._now() } else nil,
		}
	end)
	return ok and owned
end

-- Saves and renews the lock. Returns false if the write failed or the lock was lost.
function PlayerData.Save(self: PlayerData, key: string): boolean
	local session = self._sessions[key]
	return session ~= nil and self:_write(key, session, true)
end

-- Final save. Unlocks the key so another server can load it straight away.
function PlayerData.Release(self: PlayerData, key: string): boolean
	local session = self._sessions[key]
	if not session then
		return false
	end
	self._sessions[key] = nil
	return self:_write(key, session, false)
end

return PlayerData
