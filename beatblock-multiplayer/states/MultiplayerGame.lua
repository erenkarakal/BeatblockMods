-- wrapper around states/Game.lua: reuses its level loading, GameManager, HUD and
-- Player, overriding only the init/update/draw entrypoints and adding the
-- multiplayer behavior.
local st = bs.states['Game']()

function st:onNetEvent(msg)
	if msg.type == "leaderboard" then
		self.mpEntries = msg.entries or {}
	elseif msg.type == "begin" then
		self.mpBeginAt = love.timer.getTime() + (msg.in_ms or 3000) / 1000
		self.mpBeginDone = false
	elseif msg.type == "level_end" then
		self.mpEntries = msg.entries or {}
		self.mpForceEnd = true
	elseif msg.type == "game_aborted" then
		self.mpForceEnd = true
	elseif msg.type == "error" then
		if msg.code == "KICKED" then
			self.mpDisconnected = true
			self.mpDisconnectReason = msg.message or "You were kicked from the lobby."
		end
	elseif msg.type == "disconnected" or msg.type == "thread_error" or msg.type == "connect_failed" then
		self.mpDisconnected = true
		self.mpDisconnectReason = self.mpDisconnectReason or msg.message or "Disconnected from the server."
	end
end

local function scorePct(maxHits, misses, barelies)
	maxHits = math.max(maxHits or 0, 1)
	misses = misses or 0
	barelies = barelies or 0
	return math.floor(((maxHits - misses - (barelies / 4)) / maxHits) * 10000) / 100
end

local function playerScore()
	return PlayerData and PlayerData.players and PlayerData.players[1] and PlayerData.players[1].score
end

function st:submitScore()
	if self.mpDone or self.mpDisconnected then
		return
	end

	local score = playerScore()
	local maxHits = math.max(self.maxHits or 0, 1)
	local misses = score and score.misses or self.misses or 0
	local barelies = score and score.barelies or self.barelies or 0
	local maxCombo = score and score.maxCombo or self.maxCombo or 0
	local pct = scorePct(maxHits, misses, barelies)
	local isPB = self:savePersonalBest(pct, misses, barelies)
	local grade, plusMinus = GameManager:gradeCalc(pct)

	BBMP.net.send({
		type = "finished",
		score = {
			pct_grade = pct,
			grade = grade,
			plus_minus = plusMinus,
			perfects = math.max(maxHits - misses - barelies, 0),
			misses = misses,
			barelies = barelies,
			max_combo = maxCombo,
			max_hits = maxHits,
			pb = isPB,
		},
	})
end

function st:savePersonalBest(pct, misses, barelies)
	local ok, saveName = pcall(LevelManager.getLevelSaveName, LevelManager, self.level, self.variant)
	if not ok or type(saveName) ~= "string" or saveName == "" then
		return false
	end

	local played = LevelManager:loadPlayedLevels()
	local prev = played[saveName]
	if prev and type(prev.pctGrade) == "number" and pct <= prev.pctGrade then
		return false
	end

	played[saveName] = {
		pctGrade = pct,
		misses = misses or 0,
		barelies = barelies or 0,
		timesPlayed = (prev and prev.timesPlayed or 0) + 1,
		renameCopied = prev and prev.renameCopied or nil,
		gotShinyPRank = prev and prev.gotShinyPRank or nil,
		gearshiftSkip = prev and prev.gearshiftSkip or nil,
	}

	local saved, err = pcall(dpf.saveJson, "savedata/playedlevels.json", played)
	if not saved then
		log("beatblock-multiplayer: could not save personal best: " .. tostring(err), "BBMP")
		return false
	end
	return true
end

-- leave() indexes vfx, which only exists after GameManager:resetLevel() ran
function st:teardownLevel()
	if self.vfx then
		self:leave()
		return
	end

	love.window.setTitle(project.name)
	if self.loadThread then
		self.loadThread:release()
		self.loadThread = nil
	end
	shuv.setJoystickColor(-1)
	mouse:disableGameplay()
	em.paused = false
	em.clear()
	sdfunc.save()
end

function st:quitToLobby(sendQuit)
	if self.mpDone then
		return
	end
	self.mpDone = true

	if sendQuit and not self.mpDisconnected then
		BBMP.net.send({ type = "quit_level" })
	end

	BBMP.net.onEvent = nil
	self:teardownLevel()
	if PlayerData then
		PlayerData:endGameplay()
	end

	cs = bs.load("MultiplayerLobby")
	cs.menuMusicManager = self.menuMusicManager
	cs:init()
end

-- no pausing in multiplayer
st.pauseGame = function(self)
end

st.quitLevel = function(self)
end

st.restartLevel = function(self)
end

st.goToResults = function(self)
	if self.results then
		return
	end
	self.results = true
	self:submitScore()
	self:quitToLobby(false)
end

local oldInit = st.initFunc
st.initFunc = function(self, level, variant, levelData, soundData)
	cLevel = level
	self.mpLoadedSent = false
	self.mpBeginAt = nil
	self.mpBeginDone = false
	self.mpProgressTimer = 0
	self.mpDone = false
	self.mpForceEnd = false
	self.mpDisconnected = false
	self.mpDisconnectReason = nil
	self.mpEntries = BBMP.store.entries or {}
	BBMP.setJoinable(false)
	BBMP.net.onEvent = function(msg)
		self:onNetEvent(msg)
	end

	love.thread.getChannel('level'):clear()
	oldInit(self, level, variant, levelData, soundData)

	if self.pauseMenu then
		self.pauseMenu.delete = true
	end
	self.pauseMenu = {
		stopPause = function() end,
		startPause = function() end,
		update = function() end,
		draw = function() end,
	}
	self.pauseTimer = 1e9
end

local oldUpdate = st.updateFunc
st.updateFunc = function(self, dt)
	if self.mpForceEnd then
		self:quitToLobby(false)
		return
	end

	if maininput:pressed("f10") then
		self:quitToLobby(true)
		return
	end

	if self.mpDisconnected then
		if self.startPending then
			self:quitToLobby(false)
			return
		end
		if maininput:pressed("back") then
			self:quitToLobby(false)
			return
		end
	end

	if self.startPending then
		local pending = love.thread.getChannel('level'):peek()
		if type(pending) == 'string' then
			love.thread.getChannel('level'):pop()
			if self.loadThread then
				self.loadThread:release()
				self.loadThread = nil
			end
			if not self.mpDisconnected then
				BBMP.net.send({ type = "load_error", reason = tostring(pending):sub(1, 200) })
			end
			self:quitToLobby(false)
			return
		end

		if self.mpBeginAt and love.timer.getTime() >= self.mpBeginAt and not self.mpBeginDone then
			self.mpBeginDone = true
			self.pauseTimer = 0
		end
	end

	oldUpdate(self, dt)

	if cs and cs.name == 'Error' then
		local reason = cs.errorMessage or "Level playback error"
		if not self.mpDisconnected then
			BBMP.net.send({ type = "load_error", reason = tostring(reason):sub(1, 200) })
		end
		self.mpDone = true
		BBMP.net.onEvent = nil
		if PlayerData then
			PlayerData:endGameplay()
		end
		cs = bs.load("MultiplayerLobby")
		cs.menuMusicManager = self.menuMusicManager
		cs:init()
		return
	end

	if self.startPending then
		local ready = self.level ~= nil
		if ready then
			local hasPlaySound = false
			for _, v in ipairs(self.level.events or {}) do
				if v.type == 'playSound' then
					hasPlaySound = true
					break
				end
			end
			ready = self.preloadSoundData ~= nil or not hasPlaySound
		end
		if ready and self.decoLoadManager then
			ready = self.decoLoadManager.isReady
		end

		if ready and not self.mpLoadedSent then
			self.mpLoadedSent = true
			BBMP.net.send({ type = "loaded" })
		end
		return
	end

	if self.mpBeginAt and not self.mpDone and not self.mpDisconnected then
		self.mpProgressTimer = self.mpProgressTimer + dt
		if self.mpProgressTimer >= 60 then
			self.mpProgressTimer = 0
			-- live percentage counts notes reached so far, like the in-game HUD
			local score = playerScore()
			local pct = scorePct(
				score and score.currentMaxHits or self.currentMaxHits,
				score and score.misses or self.misses,
				score and score.barelies or self.barelies
			)
			BBMP.net.send({ type = "progress", pct_grade = pct })
		end
	end
end

local oldFgDraw = st.fgDrawFunc
st.fgDrawFunc = function(self)
	local prevCanvas = love.graphics.getCanvas()
	oldFgDraw(self)

	if self.startPending then
		if prevCanvas then
			love.graphics.setCanvas(prevCanvas)
		else
			love.graphics.setCanvas()
		end
		BBMP.gameui.drawWaitingOverlay(self)
		love.graphics.setCanvas(self.canv)
	else
		BBMP.gameui.drawLeaderboard(self)
		if self.mpDisconnected then
			BBMP.gameui.drawDisconnectBanner(self.mpDisconnectReason)
		end
	end
end

return st
