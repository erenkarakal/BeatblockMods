local playback = {}

playback.active = false
playback.pending = nil
playback.finished = false
playback.recording = nil

local Replay
local Track = {}
Track.__index = Track

-- Replays keeps the MenuBackground entity in the live entity list so Menu can
-- reuse it later. Gameplay must not draw it, and em.clear() would delete it,
-- so detach it during playback and reattach it on exit.
local function detachEntity(entity)
	if not entity then
		return false
	end

	for index = #entities, 1, -1 do
		if entities[index] == entity then
			table.remove(entities, index)
			entity.delete = false
			return true
		end
	end

	return false
end

local function attachEntity(entity)
	if not entity then
		return
	end

	for _, other in ipairs(entities) do
		if other == entity then
			return
		end
	end

	entity.delete = false
	entities[#entities + 1] = entity
end

local function angleAt(track)
	local recording = track.recording
	local count = recording.n
	if count < 1 then
		return 0
	end

	local index = track.index
	if index > count - 1 then
		index = count - 1
	end
	if index < 0 then
		index = 0
	end

	local nextIndex = index + 1
	if nextIndex > count - 1 then
		nextIndex = count - 1
	end

	local from = recording.ang[index] / 100
	local to = recording.ang[nextIndex] / 100
	local delta = (to - from + 540) % 360 - 180

	return (from + delta * track.frac + 360) % 360
end

local function interpolate(track, array)
	local recording = track.recording
	local count = recording.n
	if count < 1 then
		return 0
	end

	local index = track.index
	if index > count - 1 then
		index = count - 1
	end
	if index < 0 then
		index = 0
	end

	local nextIndex = index + 1
	if nextIndex > count - 1 then
		nextIndex = count - 1
	end

	local from = array[index]
	local to = array[nextIndex]

	return from + (to - from) * track.frac
end

function Track.new(recording)
	local duration = Replay.util.duration(recording)

	return setmetatable({
		recording = recording,
		duration = duration,
		time = 0,
		index = 0,
		frac = 0,
		playing = true,
	}, Track)
end

function Track:seekPosition()
	local recording = self.recording
	local count = recording.n
	if count < 2 then
		self.index = 0
		self.frac = 0
		return
	end

	local times = recording.time
	local index = math.min(self.index, count - 2)

	while index < count - 2 and times[index + 1] <= self.time do
		index = index + 1
	end
	while index > 0 and times[index] > self.time do
		index = index - 1
	end

	local span = times[index + 1] - times[index]
	self.index = index
	self.frac = span > 0 and (self.time - times[index]) / span or 0
end

function Track:update()
	if not self.playing or playback.finished then
		return
	end

	self.time = self.time + love.timer.getDelta()

	if self.time >= self.duration then
		self.time = self.duration
		self:seekPosition()
		playback.finish()
		return
	end

	self:seekPosition()
end

function Track:getBeat()
	return interpolate(self, self.recording.beat)
end

function Track:getTime()
	return interpolate(self, self.recording.src)
end

function Track:getDuration()
	return self.duration
end

function Track:getTotalTime()
	return self.duration
end

function Track:isPlaying()
	return self.playing
end

function Track:play()
	self.playing = true
	if playback.audio then
		playback.audio:play()
	end
end

function Track:stop()
	self.playing = false
	if playback.audio then
		playback.audio:stop()
	end
end

function Track:setPitch(pitch)
	self.pitch = pitch
end

function Track:setVolume(volume)
	if playback.audio then
		playback.audio:setVolume(volume)
	end
end

function Track:setTime(time)
	self.time = math.max(0, time)
	self:seekPosition()
end

Track.seek = Track.setTime

function Track:getPosition()
	return self.time
end

local function replayPlayerUpdate(self, dt)
	local track = playback.track
	if not track then
		return
	end

	if self.sdHeartFace then
		self.sdHeartFace:update(dt)
	end

	self.anglePrevFrame = self.angle
	self.angle = angleAt(track)
	self.angleDelta = helpers.angdelta(self.anglePrevFrame, (self.angle + 360) % 360)
	self.dizzy = math.max(0, self.dizzy + math.abs(self.angleDelta) - dt * 18)

	if self.cumulativeAngle then
		self.cumulativeAngle = self.cumulativeAngle + self.angleDelta
	else
		self.cumulativeAngle = self.angle
	end

	self.time = self.time + dt
	self.emoTimer = self.emoTimer - dt
	if self.emoTimer <= 0 then
		self.cEmotion = "idle"
	end
	self.cMode = true
end

function playback.consumeInputs()
	local taps = playback.recording and playback.recording.header.taps
	if not taps then
		return false, false
	end

	local beat = (cs and cs.cBeat) or 0
	local pressed, released = false, false

	while playback.tapIndex <= #taps do
		local tap = taps[playback.tapIndex]
		if (tap.beat or 0) > beat + 0.001 then
			break
		end

		if tap.p == 1 then
			pressed = true
		end
		if tap.r == 1 then
			released = true
		end

		playback.tapIndex = playback.tapIndex + 1
	end

	return pressed, released
end

function playback.finish()	if playback.finished then
		return
	end

	playback.finished = true
	if playback.audio then
		playback.audio:stop()
	end
	log("playback finished: hits=" .. tostring(cs and cs.hits)
		.. " misses=" .. tostring(cs and cs.misses)
		.. " combo=" .. tostring(cs and cs.maxCombo), "BREPLAY")
end

function playback.exit()
	if not playback.active then
		return
	end

	playback.active = false
	playback.finished = false

	if playback.savedMouseDraw then
		mouse.draw = playback.savedMouseDraw
		playback.savedMouseDraw = nil
	end

	if playback.audio then
		playback.audio:stop()
		playback.audio = nil
	end

	local state = cs
	if state then
		if state.p then
			state.p.update = nil
		end
		if playback.savedFg then
			state.fgDrawFunc = playback.savedFg
		end
		if playback.savedUpdate then
			state.updateFunc = playback.savedUpdate
		end
		state:leave()
	end

	-- Mute-on-focus-loss can leave the global volume at zero when focus returns
	-- while a long export is blocking the event loop.
	if savedata and savedata.options and savedata.options.audio
		and savedata.options.audio.muteOnFocusLoss
		and love.window.hasFocus()
		and love.audio.getVolume() == 0 then
		love.audio.setVolume(1)
	end

	playback.track = nil
	playback.recording = nil
	Replay.recorder.suspended = false

	cs = bs.load('Replays')
	if playback.music then
		cs.menuMusicManager = playback.music
	end
	if playback.background then
		cs.bg = playback.background
		if playback.backgroundDetached then
			attachEntity(playback.background)
		end
	end
	playback.music = nil
	playback.background = nil
	playback.backgroundDetached = nil
	cs:init()
	log("playback exit", "BREPLAY")
end

function playback.start(recording)
	local state = cs
	if not state or state.name ~= "Game" then
		Replay.recorder.suspended = false
		return
	end

	log("playback start: " .. tostring(recording.header.level)
		.. " frames=" .. tostring(recording.n)
		.. " duration=" .. tostring(recording.header.duration), "BREPLAY")

	playback.active = true
	playback.finished = false
	playback.recording = recording
	playback.tapIndex = 1

	local realSource = state.source
	local exporting = Replay.export.pending ~= nil
	if realSource and realSource.source and not exporting then
		local audio = realSource.source
		local startTime = tonumber(recording.src[0]) or 0
		audio:seek(startTime)
		audio:play()
		playback.audio = audio
	end

	playback.track = Track.new(recording)
	state.source = playback.track
	if state.p then
		state.p.update = replayPlayerUpdate
	end

	if not playback.savedMouseDraw then
		playback.savedMouseDraw = mouse.draw
		mouse.draw = function() end
	end
	love.mouse.setVisible(false)
	playback.savedFg = state.fgDrawFunc
	state.fgDrawFunc = function(current)
		playback.savedFg(current)
		playback.drawOverlay()
	end

	playback.savedUpdate = state.updateFunc
	state.updateFunc = function(current, dt)
		playback.savedUpdate(current, dt)
		playback.handleInput()
	end

	state.goToResults = function()
		playback.finish()
	end
	state.pauseGame = function() end
	state.restartLevel = function() end
	state.quitLevel = function()
		playback.exit()
	end

	if exporting then
		local job = Replay.export.pending
		Replay.export.pending = nil
		Replay.export.start(recording, job.settings)
	end
end

-- A level's play event creates a new cs.source when the song starts, often after
-- the level has begun. Point cs.source back at the replay clock and keep the
-- game's audio in sync.
function playback.adoptSource()
	if not playback.track or not cs then
		return
	end
	if cs.source == playback.track then
		return
	end

	local real = cs.source
	if real and real.source then
		local audio = real.source
		if playback.exporting or playback.finished then
			audio:stop()
		else
			audio:seek(playback.track:getTime() or 0)
			audio:play()
			playback.audio = audio
		end
	end

	cs.source = playback.track
end

function playback.handleInput()
	if playback.exporting then
		return
	end

	if maininput:pressed("back") then
		playback.exit()
		return
	end

	if playback.finished and maininput:pressed("accept") then
		playback.exit()
	end
end

function playback.drawOverlay()
	if Replay.export.capturing then
		return
	end

	if playback.exporting then
		return
	end

	Replay.cursor.draw(playback.track.recording, playback.track.index, playback.track.frac, 1)

	local font = fonts.digitalDisco
	love.graphics.setFont(font)

	if playback.finished then
		color('black')
		love.graphics.rectangle('fill', 0, project.res.y - 44, project.res.x, 44)
		color('white')
		love.graphics.printf("REPLAY FINISHED", 0, project.res.y - 38, project.res.x, "center", 0, 2, 2)
		love.graphics.printf("ENTER back to replays", 0, project.res.y - 16, project.res.x, "center")
	end
end

function playback.launch(item, music, background)
	if not item or not item.path then
		return false, "no replay selected"
	end

	local recording = Replay.format.read(item.path)
	if not recording then
		return false, "could not read replay file"
	end

	local header = recording.header or {}
	local level = header.level
	if not level then
		return false, "replay has no level path"
	end

	if level:sub(-1) ~= "/" then
		level = level .. "/"
	end

	local metadata = LevelManager:loadMetadata(level)
	if not metadata then
		return false, "level not found: " .. level
	end

	local variant
	for _, candidate in ipairs(metadata.variants or {}) do
		if candidate.name == header.variant then
			variant = candidate
			break
		end
	end

	if not variant and metadata.variants then
		variant = metadata.variants[1]
	end

	if music then
		music:stop()
	end

	playback.music = music
	playback.background = background

	cLevel = level
	playback.pending = recording

	-- Replays keeps the menu background entity registered to hand back to Menu.
	-- Detach it before the Game state loads, then clear any other leftovers;
	-- anything left in the manager draws behind the level.
	playback.backgroundDetached = detachEntity(background)
	em.clear()

	cs = bs.load('Game')
	-- The empty sound path makes Game:update resume immediately; the play event
	-- then loads the song synchronously because the path does not match.
	cs:init(level, variant, nil, { path = "" })

	return true
end

function playback.install(replayModule)
	Replay = replayModule

	local originalStartLevel = GameManager.startLevel
	GameManager.startLevel = function(self, ...)
		local isPlayback = playback.pending ~= nil
		Replay.recorder.suspended = isPlayback

		local result = originalStartLevel(self, ...)

		if isPlayback then
			-- The play event creates cs.source during the first later update, so give
			-- the level a few frames to get there.
			playback.startDelay = 3
		end

		return result
	end

	local originalUpdate = GameManager.update
	GameManager.update = function(self, dt)
		if playback.active then
			playback.adoptSource()
		end

		local result = originalUpdate(self, dt)

		if playback.active then
			playback.adoptSource()
		end

		if playback.pending and not playback.active then
			playback.startDelay = (playback.startDelay or 0) - 1
			if (cs and cs.source) or playback.startDelay <= 0 then
				local recording = playback.pending
				playback.pending = nil
				playback.start(recording)
			end
		end

		return result
	end

	local originalGetTapInputs = GameManager.getTapInputs
	GameManager.getTapInputs = function(self, ...)
		if playback.active then
			if playback.finished then
				return false, false
			end
			return playback.consumeInputs()
		end
		if playback.pending then
			return false, false
		end
		return originalGetTapInputs(self, ...)
	end
end

return playback
