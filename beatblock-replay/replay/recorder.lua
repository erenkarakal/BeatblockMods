local recorder = {}

recorder.pending = nil
recorder.installed = false
recorder.suspended = false
recorder.resuming = false

local INITIAL_CAPACITY = 8192

local Recording = {}
Recording.__index = Recording

local soundNames = {}

local function buildSoundIndex()
	soundNames = {}

	local function walk(tbl, prefix)
		for key, value in pairs(tbl) do
			local name = prefix and (prefix .. "." .. tostring(key)) or tostring(key)
			if type(value) == "userdata" then
				soundNames[value] = name
			elseif type(value) == "table" then
				walk(value, name)
			end
		end
	end

	walk(sounds)
end

local function levelSoundName(clip)
	if not cs or not cs.soundEffects then
		return nil
	end

	for key, value in pairs(cs.soundEffects) do
		if value == clip then
			return "level:" .. tostring(key)
		end
	end

	return nil
end

local function sourceTime()
	if not cs or not cs.source then
		return 0
	end
	return cs.source:getTime() or 0
end

local function currentBeat()
	if not cs or not cs.cBeat then
		return 0
	end
	return cs.cBeat
end

local function allocArrays(capacity)
	return {
		beat = ffi.new("float[?]", capacity),
		src = ffi.new("float[?]", capacity),
		time = ffi.new("float[?]", capacity),
		ang = ffi.new("uint16_t[?]", capacity),
		mx = ffi.new("uint16_t[?]", capacity),
		my = ffi.new("uint16_t[?]", capacity),
	}
end

local function newRecording()
	local arrays = allocArrays(INITIAL_CAPACITY)
	return setmetatable({
		n = 0,
		cap = INITIAL_CAPACITY,
		active = false,
		catchingUp = false,
		resumeBeat = nil,
		taps = {},
		judges = {},
		sounds = {},
		meta = {},
		startBeat = 0,
		duration = 0,
		beat = arrays.beat,
		src = arrays.src,
		time = arrays.time,
		ang = arrays.ang,
		mx = arrays.mx,
		my = arrays.my,
	}, Recording)
end

function Recording:grow(needed)
	local capacity = self.cap
	while capacity < needed do
		capacity = capacity * 2
	end

	local arrays = allocArrays(capacity)

	if self.n > 0 then
		ffi.copy(arrays.beat, self.beat, 4 * self.n)
		ffi.copy(arrays.src, self.src, 4 * self.n)
		ffi.copy(arrays.time, self.time, 4 * self.n)
		ffi.copy(arrays.ang, self.ang, 2 * self.n)
		ffi.copy(arrays.mx, self.mx, 2 * self.n)
		ffi.copy(arrays.my, self.my, 2 * self.n)
	end

	self.beat = arrays.beat
	self.src = arrays.src
	self.time = arrays.time
	self.ang = arrays.ang
	self.mx = arrays.mx
	self.my = arrays.my
	self.cap = capacity
end

function Recording:finishResume(beat)
	if not self.catchingUp then
		return true
	end
	if (beat or 0) < self.resumeBeat then
		return false
	end

	self.catchingUp = false
	self.resumeBeat = nil
	local last = self.n > 0 and self.time[self.n - 1] or 0
	self.timeOrigin = love.timer.getTime() - last - love.timer.getDelta()
	return true
end

-- Resuming a pause restarts the level four beats back and keeps the score.
-- Hold the existing recording while that stretch is replayed, then continue
-- from the last recorded frame so the pause is left out of the timeline.
function Recording:suspendForResume()
	self.catchingUp = true
	self.resumeBeat = self.beat[self.n - 1]
end

function Recording:sample(angle, beat, songTime, mouseX, mouseY)
	if not self.active or not self:finishResume(beat) then
		return
	end
	local index = self.n
	if index + 1 > self.cap then
		self:grow(index + 1)
	end

	local normalized = ((angle or 0) % 360 + 360) % 360

	local now = love.timer.getTime()
	if not self.timeOrigin then
		self.timeOrigin = now
	end

	self.beat[index] = beat or 0
	self.src[index] = songTime or 0
	self.time[index] = now - self.timeOrigin
	self.ang[index] = math.floor(normalized * 100 + 0.5) % 36000
	self.mx[index] = math.floor((mouseX or 0) + 0.5) % 65536
	self.my[index] = math.floor((mouseY or 0) + 0.5) % 65536

	self.n = index + 1
end

function Recording:addTap(pressed, released)
	if not self.active then
		return
	end
	if not pressed and not released then
		return
	end
	if not self:finishResume(currentBeat()) then
		return
	end

	table.insert(self.taps, {
		beat = currentBeat(),
		p = pressed and 1 or 0,
		r = released and 1 or 0,
	})
end

function Recording:addJudge(kind, hits, barely, mine, beat)
	if not self.active then
		return
	end
	beat = beat or currentBeat()
	if not self:finishResume(beat) then
		return
	end

	table.insert(self.judges, {
		kind = kind,
		beat = beat,
		hits = hits or 1,
		barely = barely and 1 or 0,
		mine = mine and 1 or 0,
	})
end

function Recording:addSound(clip, volume, pitch)
	if not self.active then
		return
	end

	local name = soundNames[clip] or levelSoundName(clip)
	if not name then
		return
	end
	local beat = currentBeat()
	if not self:finishResume(beat) then
		return
	end

	table.insert(self.sounds, {
		t = sourceTime(),
		beat = beat,
		n = name,
		v = volume or 1,
		p = pitch or 1,
	})
end

-- Player scores live on PlayerData; the mod only tracks player 1, like cs.p.
local function firstPlayerScore()
	local player = PlayerData and PlayerData.players and PlayerData.players[1]
	return player and player.score or nil
end

local function snapshotMeta()
	local state = cs
	if not state then
		return {}
	end

	local level = state.level or {}
	local metadata = level.metadata or {}
	local variant = state.variant

	return {
		level = state.levelinfo,
		variant = variant and variant.name,
		variantDisplay = variant and variant.display,
		song = metadata.songName,
		difficulty = variant and variant.difficulty,
		signature = state.playEvents and recorder.signature(state.playEvents) or "none",
	}
end

function Recording:begin()
	self.n = 0
	self.taps = {}
	self.judges = {}
	self.sounds = {}
	self.active = true
	self.catchingUp = false
	self.resumeBeat = nil
	self.startClock = love.timer.getTime()
	self.timeOrigin = nil
	self.startBeat = currentBeat()
	self.meta = snapshotMeta()

	local state = cs or {}
	local score = firstPlayerScore()
	self.meta.score = {
		hits = (score and score.hits) or state.hits or 0,
		misses = (score and score.misses) or state.misses or 0,
		barelies = (score and score.barelies) or state.barelies or 0,
		maxCombo = (score and score.maxCombo) or state.maxCombo or 0,
		maxHits = state.maxHits or 0,
	}
end

function Recording:discard()
	self.active = false
	self.catchingUp = false
	self.resumeBeat = nil
	self.n = 0
	self.taps = {}
	self.judges = {}
	self.sounds = {}
end

function Recording:finish()
	if not self.active then
		return
	end

	self.active = false
	self.catchingUp = false
	self.resumeBeat = nil
	self.duration = self.n > 0 and self.time[self.n - 1] or 0

	local state = cs or {}
	local score = firstPlayerScore()
	local maxHits = state.maxHits or 0
	local misses = (score and score.misses) or state.misses or 0
	local barelies = (score and score.barelies) or state.barelies or 0
	local hits = (score and score.hits) or state.hits or 0
	local maxCombo = (score and score.maxCombo) or state.maxCombo or 0
	local pct = state.pctGrade
	if not pct and maxHits > 0 then
		pct = ((maxHits - misses - barelies / 4) / maxHits) * 100
		pct = math.floor(pct * 100) / 100
	end

	self.meta.score = {
		hits = hits,
		misses = misses,
		barelies = barelies,
		maxCombo = maxCombo,
		maxHits = maxHits,
		pct = pct,
	}

	if self.n >= 2 then
		recorder.pending = self
	end
end

function recorder.install(replay)
	if recorder.installed then
		return
	end
	recorder.installed = true

	recorder.signature = replay.util.signature
	recorder.library = replay.library

	buildSoundIndex()

	local current = nil

	local function recording()
		return current
	end

	-- Sample pose, cursor and song clock once per rendered frame.
	local originalPlayerUpdate = Player.update
	Player.update = function(self, dt)
		originalPlayerUpdate(self, dt)
		local rec = recording()
		if not rec or not rec.active then
			return
		end
		-- cs.p is a proxy for player 1, so compare against the actual Player.
		local first = PlayerData and PlayerData.players and PlayerData.players[1]
		if not cs or not first or first.p ~= self or not cs.cBeat then
			return
		end
		rec:sample(
			self.angle,
			cs.cBeat,
			sourceTime(),
			mouse.rx or 0,
			mouse.ry or 0
		)
	end

	local originalResetLevel = GameManager.resetLevel
	GameManager.resetLevel = function(self, fromResume, ...)
		if current then
			if fromResume and not recorder.suspended and current.active and current.n > 0 then
				current:suspendForResume()
				recorder.resuming = true
			else
				current:discard()
				recorder.resuming = false
			end
		end
		return originalResetLevel(self, fromResume, ...)
	end

	local originalStartLevel = GameManager.startLevel
	GameManager.startLevel = function(self, ...)
		local result = originalStartLevel(self, ...)
		if recorder.suspended then
			return result
		end
		if recorder.resuming then
			recorder.resuming = false
			return result
		end
		current = newRecording()
		current.modVersion = replay.version
		if cs and cs.cBeat then
			current:begin()
		end
		return result
	end

	local originalStopLevel = GameManager.stopLevel
	GameManager.stopLevel = function(self, ...)
		if current then
			current:finish()
		end
		return originalStopLevel(self, ...)
	end

	local originalGetTapInputs = GameManager.getTapInputs
	GameManager.getTapInputs = function(self, ...)
		local pressed, released = originalGetTapInputs(self, ...)
		local rec = recording()
		if rec then
			rec:addTap(pressed, released)
		end
		return pressed, released
	end

	local originalAddToScore = GameManager.addToScore
	GameManager.addToScore = function(self, hits, barely, mine, beat, playerId)
		playerId = playerId or 1
		local rec = recording()
		if rec and playerId == 1 then
			rec:addJudge("hit", hits, barely, mine, beat)
		end
		return originalAddToScore(self, hits, barely, mine, beat, playerId)
	end

	local originalHandleMiss = GameManager.handleMiss
	GameManager.handleMiss = function(self, hits, mine, playerId)
		playerId = playerId or 1
		local rec = recording()
		if rec and playerId == 1 then
			rec:addJudge("miss", hits, false, mine)
		end
		return originalHandleMiss(self, hits, mine, playerId)
	end

	local originalPlay = te.play
	te.play = function(sound, sourceType, tags, volume, pitch, func)
		local rec = recording()
		if not rec or not rec.active then
			return originalPlay(sound, sourceType, tags, volume, pitch, func)
		end

		local clip = sound
		if type(sound) == "table" then
			if #sound == 0 then
				return originalPlay(sound, sourceType, tags, volume, pitch, func)
			end
			clip = sound[love.math.random(#sound)]
		end

		rec:addSound(clip, volume, pitch)

		return originalPlay(clip, sourceType, tags, volume, pitch, func)
	end
end

return recorder
