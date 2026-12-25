local st = Gamestate:new('SongSelect')
local util = require("song_select_reimagined.util")
local UI = require("song_select_reimagined.ui")
local Library = require("song_select_reimagined.library")

for name, fn in pairs(Library) do
	st[name] = fn
end

-- settings saved to our own save.json
local SAVE_DEFAULT = {
	sort = 'default',
	source = 'all',
	darkMode = true,
	favorites = {},
	variants = {},
}
-- sort modes and source tabs used by the top bar
local SORTS = {
	{ id = 'default', label = 'Source' },
	{ id = 'name', label = 'Name' },
	{ id = 'artist', label = 'Artist' },
	{ id = 'charter', label = 'Charter' },
	{ id = 'difficulty', label = 'Difficulty' },
}
local FILTER_TABS = {
	{ id = 'all', label = 'All' },
	{ id = 'official', label = 'Official' },
	{ id = 'custom', label = 'Custom' },
	{ id = 'workshop', label = 'Workshop' },
	{ id = 'marathon', label = 'Marathon' },
	{ id = 'favorites', label = 'Favorites' },
}

-- find an entry in an option list by id
-- params:
--   list - list of allowed values
--   id - option/filter/action id string
-- returns: the option table or nil
local function findOption(list, id)
	for _, opt in ipairs(list) do
		if opt.id == id then
			return opt
		end
	end
	return nil
end

-- get the display label for an option id
-- params:
--   list - list of allowed values
--   id - option/filter/action id string
-- returns: label string
local function optionLabel(list, id)
	local opt = findOption(list, id)
	return opt and opt.label or tostring(id)
end

local SOURCE_RANK = { official = 1, custom = 2, workshop = 3, marathon = 4 }


local COL = UI.COL
local applyTheme = UI.applyTheme
local difficultyColor = UI.difficultyColor
local difficultyText = UI.difficultyText
local burningColor = UI.burningColor
local drawBurnEmbers = UI.drawBurnEmbers
local variantLabel = UI.variantLabel
local entryName = UI.entryName
local entryArtist = UI.entryArtist
local mouseInRect = UI.mouseInRect
local rtfPlainText = UI.rtfPlainText

local SWIPE_W = 294

-- max content area: top bar takes the first 52px in the library view and slides away in the level view
local CONTENT_TOP = 52
local CONTENT_BOTTOM = 360

-- wheel layout
local WHEEL_BASE_H = 46
local WHEEL_SELECT_SCALE = 1.4
local WHEEL_OUTER_CX = 470
local WHEEL_OUTER_R = 440
local WHEEL_DISC_CX = 500
local WHEEL_DISC_R = 210
local WHEEL_ARC_BASE = 56

-- selected level layout
local DETAIL_X = 302
local DETAIL_W = 290
local SEL_DISC_CX = 96
local SEL_DISC_R = 200
local SEL_CX = 314
local SEL_CW = 266

-- horizontal padding used while sliding between screens
local TRANS_PAD = 128
local DRAW_OX = 0
-- set the scissor rect while accounting for horizontal draw offset
-- params:
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   w - width in pixels
--   h - height in pixels
local function setLogicalScissor(x, y, w, h)
	if x == nil then
		love.graphics.setScissor()
	else
		love.graphics.setScissor(x + DRAW_OX, y, w, h)
	end
end


local RTF_BANNED_TITLE = { 'offset', 'scale', 'scalex', 'scaley', 'input' }
local RTF_RESTRICTED_FONTS = { 'ancient', 'blowafuse', 'aucontraire', 'acgradient', 'fatale', 'fatalesolid', 'fataleoutline', 'notosans', 'leipziger' }

-- draw the lock icon with theme fallback background
-- params:
--   cx - center x position
--   cy - center y position (or row center y for wheel arcs)
--   scale - scale multiplier
--   col - color table used for drawing
--   bgCol - background color of the lock cutout
local function drawLockIcon(cx, cy, scale, col, bgCol)
	util.drawLockIcon(cx, cy, scale, col, bgCol or COL.bg)
end

-- build a fresh copy of default mod settings
-- returns: settings table
local function getSettingsDefaults()
	return {
		sort = SAVE_DEFAULT.sort,
		source = SAVE_DEFAULT.source,
		darkMode = SAVE_DEFAULT.darkMode,
		favorites = {},
		variants = {},
	}
end

-- load mod settings from save.json
-- returns: settings table
local function loadSettingsFromDisk()
	return util.loadSettings(util.getModSavePath(), getSettingsDefaults())
end

-- write current mod settings to save.json
function st:saveSettings()
	util.saveSettingsFile(util.getModSavePath(), self.settings)
end

-- show a temporary message in the top bar
-- params:
--   msg - status message text
--   duration - how long the status message stays, in ticks
function st:setStatus(msg, duration)
	self.statusMessage = msg
	self.statusTimer = duration or 180
end

-- flush game option changes to the base save when dirty
function st:persistOptions()
	if self.optionsDirty then
		self.optionsDirty = false
		if sdfunc and sdfunc.save then
			pcall(sdfunc.save)
		end
	end
end

st:setInit(function(self)
	_G.__songSelectReimaginedUid = (_G.__songSelectReimaginedUid or 0) + 1
	self.uid = _G.__songSelectReimaginedUid

	cs.isEditor = nil
	mouse:disableGameplay()
	shuv.disableUntilNewState()
	shuv.showBadColors = false

	self.p = em.init('Player', {
		x = project.res.cx,
		y = project.res.cy,
		playerId = 1,
		parent = PlayerData.players[1],
	})
	self.p.skipRender = true
	self.p.drawScale = 2
	self.p.lineWidth = 3

	self.topDirectory = self.topDirectory or 'levels/Songwheel/'
	self.currentDirectory = self.currentDirectory or self.topDirectory
	self.subfolderSelections = self.subfolderSelections or {}
	self.allowEditor = not EventModeManager.inEventMode
	self.goingToLevel = false

	self.settings = loadSettingsFromDisk()
	if type(self.bs_filter) == "string" and self.settings and findOption(FILTER_TABS, self.bs_filter) then
		self.settings.source = self.bs_filter
	end
	if type(self.bs_sort) == "string" and findOption(SORTS, self.bs_sort) then
		self.settings.sort = self.bs_sort
	end
	if self.settings.favorites == nil then
		self.settings.favorites = {}
	end
	if self.settings.variants == nil then
		self.settings.variants = {}
	end
	if self.settings.sort == nil then
		self.settings.sort = 'default'
	end
	if self.settings.source == nil then
		self.settings.source = 'all'
	end
	if not findOption(SORTS, self.settings.sort) then
		self.settings.sort = 'default'
	end
	if type(self.settings.darkMode) ~= "boolean" then
		self.settings.darkMode = true
	end
	applyTheme(self.settings.darkMode)
	if not findOption(FILTER_TABS, self.settings.source) then
		self.settings.source = 'all'
	end

	self.searchQuery = type(self.bs_search) == "string" and self.bs_search or ""
	self.searchFocused = false
	self.pendingRestoreKey = type(self.bs_selectedKey) == "string" and self.bs_selectedKey or nil
	self.selectedKey = nil
	self.lastNotifiedKey = nil

	self.entries = {}
	self.entriesByKey = {}
	self.menuItems = {}
	self.view = {}
	self.viewDirty = true
	self.scanDone = false
	self.scanCoroutine = nil
	self.selection = 1
	self.rmbDragging = false
	self.rmbDraggedSelection = false
	self.dragVisualEntry = nil

	self.viewMode = 'list'
	self.panX = 0
	self.panTarget = 0
	self.panEase = nil
	self.levelActionIndex = 1
	self.levelHits = { buttons = {}, chips = {}, back = nil, link = nil, sourceLink = nil }
	self.wheelCanv = nil
	self.selDiscCanv = nil
	self.transDiscCanv = nil
	self.wheelEased = 1
	self.wheelPrevSel = nil
	self.wheelEase = nil

	-- options menu state (shown inside the selected level view)
	self.optionsOpen = false
	self.optionsSelection = 1
	self.optionsDirty = false

	-- ui hitboxes and cached background art for the selected level
	self.uiHits = { chips = {}, tabs = {}, link = nil, sourceLink = nil, rows = {} }
	self.detailImage = nil

	-- run modifiers
	self.rateMod = 1.0
	self.restartOn = 'none'

	-- preload + preview audio state
	self.previewVolume = 0
	self.previewEase = nil
	self.preloadGeneration = 0
	self.preloadDelay = 0
	self.preloadedKey = nil
	self.activeLoad = nil
	self.audioCache = {}
	self.audioCacheOrder = {}

	-- base game scores
	self.playedLevelsJson = self.playedLevelsJson or LevelManager:loadPlayedLevels()

	-- fishing + tts special summaries
	self.fishCount = 0
	self.moddedFishCount = 0
	local fishJson = nil
	pcall(function() fishJson = dpf.loadJson("data/fish.json") end)
	self.fishMax = type(fishJson) == "table" and #fishJson or 0
	if savedata.fishing and savedata.fishing.individualFish then
		for k in pairs(savedata.fishing.individualFish) do
			local fishModded = true
			if type(fishJson) == "table" then
				for i = 1, #fishJson do
					if fishJson[i].id == k then
						fishModded = false
						break
					end
				end
			end
			if fishModded then
				self.moddedFishCount = self.moddedFishCount + 1
			else
				self.fishCount = self.fishCount + 1
			end
		end
	end
	self.fishStr = ''
	if self.moddedFishCount > 0 then
		self.fishStr = util.safeLocGet('fishingFishCaughtModded', { tostring(self.fishCount), tostring(self.moddedFishCount), tostring(self.fishMax) })
	else
		self.fishStr = util.safeLocGet('fishingFishCaught', { tostring(self.fishCount), tostring(self.fishMax) })
	end

	self.mineDiffNameTable = { 'Easy', 'Hard', 'Expert', 'Tangent', 'Phantasm', 'Apocrypha' }
	self.mineDiffName = 'Unknown'
	if savedata.ttsSpecial.highestClearedDifficulty > -1 then
		local idx = savedata.ttsSpecial.highestClearedDifficulty + 1
		self.mineDiffName = self.mineDiffNameTable[idx] or 'Unknown'
	end

	-- small timers used for status text and animations
	self.statusMessage = nil
	self.statusTimer = 0
	self.animTime = 0

	-- menu music is shared between states
	if not self.menuMusicManager then
		self.menuMusicManager = em.init('MenuMusicManager')
		self.menuMusicManager:play()
	end

	if EventModeManager.inEventMode then
		EventModeManager.currentTimer = EventModeManager.eventTimers.songSelect * 60
		EventModeManager.timerActive = true
		self.eventExtraStage = EventModeManager.currentSong > EventModeManager.finalSong
		self.forceSelectingSong = false
	else
		self.eventExtraStage = false
	end

	-- enable text input right away for the search bar
	pcall(love.keyboard.setTextInput, true)

	if not _G.__songSelectReimaginedTextHook then
		_G.__songSelectReimaginedTextHook = true
		local previousTextInput = love.textinput
		love.textinput = function(t)
			pcall(previousTextInput, t)
			local cur = cs
			if cur and cur.onTextInput then
				local ok, handled = pcall(cur.onTextInput, cur, t)
				if ok and handled then
					tinput = ""
				end
			end
		end
	end

	-- build the first slice right away so the wheel is not empty on frame one
	self:startScan()
	self:stepScan(0.008)
	self:rebuildView()
end)

-- reset library lists and start a new coroutine scan
function st:startScan()
	self.scanGen = (self.scanGen or 0) + 1
	local gen = self.scanGen
	self.entries = {}
	self.entriesByKey = {}
	self.viewDirty = true
	self.scanDone = false
	self.selectedKey = nil
	self.lastNotifiedKey = nil
	if self.detailImage then
		pcall(function() self.detailImage:release() end)
		self.detailImage = nil
	end
	self:cancelPreload()
	self.scanCoroutine = coroutine.create(function()
		self:scanAll(gen)
	end)
end

-- rescan all level folders, keeping current selection if possible
function st:refreshLibrary()
	local keep = self:selectedEntry()
	if keep then
		self.pendingRestoreKey = keep.key
	end
	self:cancelPreload()
	self.audioCache = {}
	self.audioCacheOrder = {}
	self:startScan()
end

-- advance the library scan coroutine for a time budget
-- params:
--   budget - seconds allowed for this scan slice
function st:stepScan(budget)
	if not self.scanCoroutine or self.scanDone then
		return
	end
	local started = love.timer.getTime()
	while self.scanCoroutine and coroutine.status(self.scanCoroutine) == "suspended" do
		local ok, entry = coroutine.resume(self.scanCoroutine)
		if not ok then
			log("SongSelectReimagined: scan failed: " .. tostring(entry), "warning")
			self.scanCoroutine = nil
			self.scanDone = true
			self.viewDirty = true
			break
		end
		if entry then
			self:addEntry(entry)
		end
		if love.timer.getTime() - started >= budget then
			break
		end
	end
	if self.scanCoroutine and coroutine.status(self.scanCoroutine) == "dead" then
		self.scanCoroutine = nil
		self.scanDone = true
		if self.pendingRestoreKey and not self.entriesByKey[self.pendingRestoreKey] then
			self.pendingRestoreKey = nil
			self.preloadDelay = 2
		end
		self.viewDirty = true
		log("SongSelectReimagined: library scan finished, " .. tostring(#self.entries) .. " entries", "info")
	end
end

-- append a scanned entry to the library
-- params:
--   entry - scanned level entry to add
function st:addEntry(entry)
	if not entry then
		return
	end
	if self.entriesByKey[entry.key] then
		return
	end
	table.insert(self.entries, entry)
	self.entriesByKey[entry.key] = entry
	self.viewDirty = true
end

-- get the currently selected variant table for an entry
-- params:
--   entry - level entry table
-- returns: variant table or nil
function st:currentVariant(entry)
	if not entry or entry.locked then
		return nil
	end
	if not entry.variants or #entry.variants == 0 then
		return nil
	end
	return entry.variants[entry.variantIndex or 1]
end

-- check whether a charter string is empty or placeholder text
-- params:
--   c - color table {r,g,b}
-- returns: boolean
local function isPlaceholderCharter(c)
	if type(c) ~= "string" then
		return true
	end
	c = util.trim(c)
	if c == "" or c == "unknown" or c == "???" then
		return true
	end
	return c:find("NOT YET IMPLEMENTED", 1, true) ~= nil
end

-- pick the charter to show from variant or metadata, hiding placeholders
-- params:
--   entry - level entry table
-- returns: charter string
function st:displayCharter(entry)
	if not entry or entry.locked then
		return ""
	end
	local v = self:currentVariant(entry)
	local variantCharter = v and v.charter or nil
	local metaCharter = entry.charter
	if not isPlaceholderCharter(variantCharter) then
		return util.trim(util.singleLine(util.safeLocTry(variantCharter)))
	end
	if not isPlaceholderCharter(metaCharter) then
		return util.trim(util.singleLine(util.safeLocTry(metaCharter)))
	end
	return ""
end

-- get variant info to pass into gameplay
-- params:
--   entry - level entry table
-- returns: variant table or nil
function st:gameVariant(entry)
	if not entry or entry.locked or entry.invalid then
		return nil
	end
	if entry.legacy or entry.isMarathon then
		return nil
	end
	return self:currentVariant(entry)
end

-- get current variant name for keys and preloads
-- params:
--   entry - level entry table
-- returns: variant name string
function st:variantName(entry)
	if not entry then
		return ""
	end
	if entry.isMarathon then
		return entry.currVariant or ""
	end
	if entry.legacy then
		return ""
	end
	local v = self:currentVariant(entry)
	return v and v.name or ""
end

-- get save key used for an entry variant score
-- params:
--   entry - level entry table
--   variant - variant table
-- returns: score key string
function st:scoreKeyFor(entry, variant)
	if not entry then
		return ""
	end
	if entry.isMarathon then
		local saveName = "MarathonResults_" .. (entry.currVariant or 'noVariant')
		for _, lv in ipairs(entry.levels or {}) do
			saveName = saveName .. "_" .. tostring(lv.level or "?")
		end
		return saveName
	end
	local key = nil
	local ok, res = pcall(function()
		if entry.legacy then
			return LevelManager:getMenuItemSaveName(entry, nil)
		end
		return LevelManager:getMenuItemSaveName(entry, variant or self:currentVariant(entry))
	end)
	if ok then
		key = res
	end
	return key or ""
end

-- load best score, misses, barelies and rank onto an entry
-- params:
--   entry - level entry table
function st:refreshEntryScore(entry)
	if not entry or entry.locked then
		return
	end
	local variant = nil
	if not entry.legacy and not entry.isMarathon then
		variant = self:currentVariant(entry)
	end
	local key = self:scoreKeyFor(entry, variant)
	entry.scoreKey = key
	local played = self.playedLevelsJson and self.playedLevelsJson[key] or nil
	entry.played = played
	if played then
		local sn, ch = "f", "none"
		local okGrade, g1, g2 = pcall(function()
			return GameManager:gradeCalc(played.pctGrade or 0)
		end)
		if okGrade then
			sn, ch = g1 or "f", g2 or "none"
		end
		entry.rank = played.gearshiftSkip and "gearshift" or (tostring(sn) .. tostring(ch))
		entry.misses = played.misses or 0
		entry.barelies = played.barelies or 0
		entry.pctGrade = string.format("%.2f", played.pctGrade or 0)
		entry.gotShinyPRank = played.gotShinyPRank == true
	else
		entry.rank = "none"
		entry.misses = 0
		entry.barelies = 0
		entry.pctGrade = 0
		entry.gotShinyPRank = false
	end
end

-- get the entry currently selected in the view
-- returns: entry table or nil
function st:selectedEntry()
	local view = self.view or self.menuItems
	if not view then
		return nil
	end
	return view[self.selection]
end

-- entry whose art/palette/hideCranky is currently shown (held during right-drag)
-- returns: entry table or nil
function st:visualEntry()
	if self.rmbDragging and self.dragVisualEntry then
		return self.dragVisualEntry
	end
	return self:selectedEntry()
end

-- top of the content area, shifts up as the top bar leaves
-- returns: number
function st:contentTop()
	local pan = self.panX or 0
	if pan < 0 then
		pan = 0
	elseif pan > 1 then
		pan = 1
	end
	return CONTENT_TOP * (1 - pan)
end

-- height of the content area
-- returns: number
function st:contentH()
	return CONTENT_BOTTOM - self:contentTop()
end

-- vertical center of the content area
-- returns: number
function st:contentCY()
	return (self:contentTop() + CONTENT_BOTTOM) / 2
end

-- filter and sort entries into the current wheel view
function st:rebuildView()
	local query = util.trim(self.searchQuery or ""):lower()
	local filter = self.settings.source
	local sortMode = self.settings.sort
	local favorites = self.settings.favorites or {}
	local list = {}
	for _, entry in ipairs(self.entries) do
		local matches = true
		if filter == "favorites" then
			matches = favorites[entry.key] == true and not entry.locked
		elseif filter ~= "all" then
			matches = entry.source == filter
		end
		if matches and query ~= "" then
			if entry.locked then
				matches = false
			else
				matches = (entry.searchText or ""):find(query, 1, true) ~= nil
			end
		end
		if matches then
			table.insert(list, entry)
		end
	end

	-- sort comparator for current sort mode
	-- params:
	--   a - first entry to compare
	--   b - second entry to compare
	-- returns: boolean
	local function compareEntries(a, b)
		local aLocked = a.locked == true
		local bLocked = b.locked == true
		if sortMode == "name" then
			if aLocked ~= bLocked then
				return bLocked
			end
			local an, bn = (entryName(a)):lower(), (entryName(b)):lower()
			if an == bn then
				return (a.order or 0) < (b.order or 0)
			end
			return an < bn
		elseif sortMode == "artist" then
			if aLocked ~= bLocked then
				return bLocked
			end
			local aa, ba = (entryArtist(a)):lower(), (entryArtist(b)):lower()
			if aa == ba then
				local an, bn = (entryName(a)):lower(), (entryName(b)):lower()
				if an == bn then
					return (a.order or 0) < (b.order or 0)
				end
				return an < bn
			end
			return aa < ba
		elseif sortMode == "charter" then
			if aLocked ~= bLocked then
				return bLocked
			end
			local ac, bc = (a.charter or ""):lower(), (b.charter or ""):lower()
			if ac == bc then
				local an, bn = (entryName(a)):lower(), (entryName(b)):lower()
				if an == bn then
					return (a.order or 0) < (b.order or 0)
				end
				return an < bn
			end
			return ac < bc
		elseif sortMode == "difficulty" then
			if aLocked ~= bLocked then
				return bLocked
			end
			local av = self:currentVariant(a)
			local bv = self:currentVariant(b)
			local ad = (av and type(av.difficulty) == "number") and av.difficulty or -999
			local bd = (bv and type(bv.difficulty) == "number") and bv.difficulty or -999
			if ad == bd then
				local an, bn = (entryName(a)):lower(), (entryName(b)):lower()
				if an == bn then
					return (a.order or 0) < (b.order or 0)
				end
				return an < bn
			end
			return ad < bd
		else
			local ar = SOURCE_RANK[a.source] or 99
			local br = SOURCE_RANK[b.source] or 99
			if ar ~= br then
				return ar < br
			end
			if (a.order or 0) ~= (b.order or 0) then
				return (a.order or 0) < (b.order or 0)
			end
			return (a.key or "") < (b.key or "")
		end
	end
	table.sort(list, compareEntries)

	local oldKey = self.selectedKey
	if not oldKey and self.view and self.view[self.selection] then
		oldKey = self.view[self.selection].key
	end
	-- find index of a key in the list
	-- params:
	--   k - value used by findKey
	-- returns: index or nil
	local function findKey(k)
		if not k then
			return nil
		end
		for i, e in ipairs(list) do
			if e.key == k then
				return i
			end
		end
		return nil
	end

	local idx = nil
	local pendingCleared = false
	if self.pendingRestoreKey then
		idx = findKey(self.pendingRestoreKey)
		if idx then
			self.selectedKey = self.pendingRestoreKey
			self.pendingRestoreKey = nil
			self.selection = idx
			pendingCleared = true
		elseif self.scanDone or self.entriesByKey[self.pendingRestoreKey] then
			-- saved key is gone or filtered out, stop blocking preload
			self.pendingRestoreKey = nil
			pendingCleared = true
		end
	end
	if not idx then
		idx = findKey(self.selectedKey) or findKey(oldKey)
		if idx then
			self.selection = idx
			self.selectedKey = list[idx].key
		elseif #list > 0 then
			local clampIdx = math.max(1, math.min(#list, self.selection or 1))
			self.selection = clampIdx
			self.selectedKey = list[clampIdx].key
		else
			self.selection = 1
			self.selectedKey = nil
		end
	end
	self.view = list
	self.menuItems = list
	self.viewDirty = false
	if pendingCleared then
		self.preloadDelay = 2
	end
	self.wheelEased = self.selection or 1
	self.wheelPrevSel = nil
	if self.wheelEase then
		pcall(function() self.wheelEase:stop() end)
		self.wheelEase = nil
	end
end

-- reset selection and rebuild the view
function st:rebuildAndResetList()
	self.selection = 1
	self.selectedKey = nil
	self.viewDirty = true
end

-- append typed text into the search query
-- params:
--   text - newly typed text
-- returns: true if consumed
function st:onTextInput(text)
	if not self.searchFocused or self.optionsOpen or self.goingToLevel or self.viewMode == 'level' then
		return false
	end
	if type(text) ~= "string" or text == "" then
		return false
	end
	local clean = text:gsub("[%c]", "")
	if clean == "" then
		return false
	end
	if #self.searchQuery < 48 then
		self.searchQuery = util.limitText(self.searchQuery .. clean, 48)
		self:rebuildAndResetList()
	end
	return true
end

-- remove the last character from a string
-- params:
--   text - input string
-- returns: string without its last utf8 character
local function trimLastChar(text)
	if #text == 0 then
		return text
	end
	local ok, cut = pcall(function()
		local off = utf8.offset(text, -1)
		if off and off > 1 then
			return text:sub(1, off - 1)
		end
		return ""
	end)
	return (ok and cut) or text:sub(1, -2)
end

-- remove the last word (and spaces before it) from a string
-- params:
--   text - input string
-- returns: string without its last word
local function trimLastWord(text)
	local i = #text
	while i > 0 and text:sub(i, i):match("%s") do
		i = i - 1
	end
	while i > 0 and not text:sub(i, i):match("%s") do
		i = i - 1
	end
	return text:sub(1, i)
end

-- refresh view after search text changes
function st:onSearchChanged()
	self:rebuildAndResetList()
end

-- select a wheel index with animated wheel tween
-- params:
--   newSel - new selection index
--   silent - true to skip the click sound
--   immediate - true to skip the tween and snap the wheel
-- returns: true if changed
function st:setWheelSelection(newSel, silent, immediate)
	local count = #(self.view or {})
	if count <= 0 then
		return false
	end
	newSel = math.max(1, math.min(count, newSel or 1))
	local oldSel = self.selection or 1
	if newSel == oldSel then
		return false
	end
	self.selection = newSel
	local entry = self.view[newSel]
	self.selectedKey = entry and entry.key or nil

	if immediate then
		self.wheelPrevSel = nil
		if self.wheelEase then
			pcall(function() self.wheelEase:stop() end)
		end
		self.wheelEase = nil
		self.wheelEased = newSel
	else
		self.wheelPrevSel = oldSel
		if self.wheelEased == nil then
			self.wheelEased = oldSel
		end
		if self.wheelEase then
			pcall(function() self.wheelEase:stop() end)
		end
		self.wheelEase = flux.to(self, 16, { wheelEased = newSel }):ease('outExpo')
	end

	if not silent then
		te.play(sounds.click, "static", 'sfx', 0.5)
	end
	return true
end

-- move selection by delta
-- params:
--   delta - selection change amount
function st:moveSelection(delta)
	local count = #(self.view or {})
	if count <= 0 then
		return
	end
	local newSel = math.max(1, math.min(count, (self.selection or 1) + delta))
	self:setWheelSelection(newSel, false)
end

-- cycle through top bar library tabs
-- params:
--   dir - direction step, usually 1 or -1
function st:cycleFilter(dir)
	local curIdx = 1
	for i, opt in ipairs(FILTER_TABS) do
		if opt.id == self.settings.source then
			curIdx = i
			break
		end
	end
	curIdx = ((curIdx - 1 + dir) % #FILTER_TABS) + 1
	self.settings.source = FILTER_TABS[curIdx].id
	self:saveSettings()
	self:rebuildAndResetList()
	if self.settings.source == "workshop" and not project.mountedWorkshop and #(self.entries or {}) == 0 then
		self:setStatus("No Workshop levels installed. Use the Workshop page button.", 220)
	end
	te.play(sounds.click, "static", 'sfx', 0.5)
end

-- set the active library filter if valid
-- params:
--   filter - filter id to activate
function st:setFilter(filter)
	if not findOption(FILTER_TABS, filter) then
		return
	end
	if self.settings.source ~= filter then
		self.settings.source = filter
		self:saveSettings()
		self:rebuildAndResetList()
		te.play(sounds.click, "static", 'sfx', 0.5)
	end
end

-- cycle through sort modes
function st:cycleSort()
	local idx = 1
	for i, opt in ipairs(SORTS) do
		if opt.id == self.settings.sort then
			idx = i
			break
		end
	end
	idx = (idx % #SORTS) + 1
	self.settings.sort = SORTS[idx].id
	self:saveSettings()
	self.viewDirty = true
	self:rebuildView()
	te.play(sounds.click, "static", 'sfx', 0.5)
end

-- toggle favorite flag for an entry and update view
-- params:
--   entry - level entry table
function st:toggleFavorite(entry)
	if not entry or entry.locked then
		return
	end
	if self.settings.favorites[entry.key] then
		self.settings.favorites[entry.key] = nil
		self:setStatus("Removed from favorites")
	else
		self.settings.favorites[entry.key] = true
		self:setStatus("Added to favorites")
	end
	self:saveSettings()
	te.play(sounds.optionsMenu.clickSounds[1], "static", "sfx", 0.5)
	if self.settings.source == "favorites" then
		self:rebuildView()
	end
end

-- cycle the selected entry variant and refresh score/preload
-- params:
--   entry - level entry table
--   dir - direction step, usually 1 or -1
function st:cycleVariant(entry, dir)
	if not entry or entry.locked or entry.invalid then
		return
	end
	local count = entry.variants and #entry.variants or 0
	if count < 2 then
		return
	end
	entry.variantIndex = ((entry.variantIndex or 1) - 1 + dir) % count + 1
	local v = entry.variants[entry.variantIndex]
	entry.currVariant = v.name or ""
	self.settings.variants[entry.key] = v.name
	self:saveSettings()
	self:refreshEntryScore(entry)
	if self.settings.sort == "difficulty" then
		self.viewDirty = true
		self:rebuildView()
	end
	if entry == self:selectedEntry() then
		te.playOne(sounds.optionsMenu.moveSounds, "static", "sfx", 0.5, math.random(90, 110) / 100)
		self:cancelPreload()
		self.preloadDelay = 2
	end
end

-- set variant by index for an entry
-- params:
--   entry - level entry table
--   idx - variant index to switch to
function st:setVariant(entry, idx)
	if not entry or entry.locked or entry.invalid then
		return
	end
	local count = entry.variants and #entry.variants or 0
	if idx < 1 or idx > count then
		return
	end
	if idx == entry.variantIndex then
		return
	end
	local dir = idx > entry.variantIndex and 1 or -1
	local steps = math.abs(idx - (entry.variantIndex or 1))
	for _ = 1, steps do
		self:cycleVariant(entry, dir)
	end
end

--------------------------------------------------------------------------------
-- preload / preview
--------------------------------------------------------------------------------

-- stop current preview track
function st:stopPreview()
	if self.previewEase then
		pcall(function() self.previewEase:stop() end)
		self.previewEase = nil
	end
	self.previewVolume = 0
	if cs and cs.source then
		pcall(function()
			cs.source:stop()
			cs.source:setVolume(0)
		end)
	end
	if self.menuMusicManager then
		pcall(function() self.menuMusicManager:forceUnmute() end)
	end
end

-- hand a thread to global cleanup or release it
-- params:
--   thread - thread object to clean up
--   channelName - thread channel name to clean up
function st:retireThread(thread, channelName)
	util.retireThreadGlobal(thread, channelName)
end

-- cancel any active preload threads and clear preload state
function st:cancelPreload()
	self.preloadGeneration = (self.preloadGeneration or 0) + 1
	self.preloadDelay = 0
	local al = self.activeLoad
	if al then
		if al.levelThread then
			self:retireThread(al.levelThread, al.levelChannel)
		end
		if al.audioThread then
			self:retireThread(al.audioThread, al.audioChannel)
		end
		self.activeLoad = nil
	end
	self.preloadedKey = nil
	self.levelData = nil
	self.preloadSoundData = nil
	self:stopPreview()
end

-- build cache/preload key for an entry variant
-- params:
--   entry - level entry table
-- returns: key string
function st:preloadKeyFor(entry)
	if not entry then
		return nil
	end
	local vName = self:variantName(entry)
	local scarlet = ""
	local v = self:gameVariant(entry)
	if v and v.scarlet then
		scarlet = "|scarlet"
	end
	return entry.key .. "|" .. vName .. scarlet
end

-- start background level data load for selected entry
function st:startPreloadForSelected()
	local entry = self:selectedEntry()
	if not entry or entry.locked or entry.invalid or entry.isMarathon then
		return
	end
	if self.pendingRestoreKey and entry.key ~= self.pendingRestoreKey then
		return
	end
	if entry.loadError then
		return
	end
	local v = self:gameVariant(entry)
	local variantArg = v
	if entry.legacy then
		variantArg = nil
	end
	if entry.source == "official" and v == nil and not entry.legacy then
		return
	end
	local key = self:preloadKeyFor(entry)
	if self.preloadedKey == key or (self.activeLoad and self.activeLoad.key == key) then
		return
	end
	self.preloadGeneration = (self.preloadGeneration or 0) + 1
	local gen = self.preloadGeneration
	local levelChannel = "BetterSS_" .. tostring(self.uid) .. "_" .. tostring(gen) .. "_level"
	local okThread, thread = pcall(love.thread.newThread, "threads/loadLevel.lua")
	if not okThread or not thread then
		log("SongSelectReimagined: could not create level load thread", "warning")
		return
	end
	local started = pcall(function()
		thread:start(project, savedata, TheFunnyIsActivated, entry.path, entry.path, variantArg, levelChannel)
	end)
	if not started then
		util.threadRelease(thread)
		return
	end
	self.activeLoad = {
		gen = gen,
		key = key,
		entry = entry,
		variantName = self:variantName(entry),
		variant = v,
		stage = "level",
		levelThread = thread,
		levelChannel = levelChannel,
		timingInfo = nil,
		songFile = nil,
	}
	self.preloadedKey = key
end

-- parse loaded level events, fill BPM and start audio preload
-- params:
--   al - active preload state table
--   levelData - parsed level events table returned by load thread
function st:handleLevelData(al, levelData)
	local entry = al.entry
	if type(levelData) == "string" then
		entry.loadError = levelData
		entry.invalid = true
		entry.invalidReason = util.safeLocGet('invalidLevel') .. "\n" .. levelData
		self.activeLoad = nil
		log("SongSelectReimagined: failed to load " .. tostring(entry.path) .. ": " .. tostring(levelData), "warning")
		return
	end
	if type(levelData) ~= "table" then
		self.activeLoad = nil
		return
	end
	local timingInfo = { initial = {}, timingPoints = {} }
	local songFile = nil
	local songVolume = 0
	for _, ev in ipairs(levelData.events or {}) do
		if ev.type == "play" then
			songFile = ev.file
			songVolume = ev.volume or 1
			timingInfo.initial = { bpm = ev.bpm, timeOffsetSeconds = ev.offset, beatOffset = ev.time }
		elseif ev.type == "setBPM" then
			table.insert(timingInfo.timingPoints, { beat = ev.time, bpm = ev.bpm })
		end
	end
	self.levelData = levelData
	-- fill in the BPM we deliberately skipped during the library scan
	local bpms = {}
	for _, ev in ipairs(levelData.events or {}) do
		if ev.type == "play" or ev.type == "setBPM" then
			if ev.bpm ~= nil then
				table.insert(bpms, ev.bpm)
			end
		end
	end
	if #bpms == 0 then
		entry.bpm = "???"
	elseif #bpms == 1 then
		local val = math.floor(bpms[1] * 1000 + 0.5) / 1000
		entry.bpm = util.safeLocGet('bpm', { val })
	else
		local minB, maxB = bpms[1], bpms[1]
		for i = 2, #bpms do
			if bpms[i] < minB then
				minB = bpms[i]
			end
			if bpms[i] > maxB then
				maxB = bpms[i]
			end
		end
		minB = math.floor(minB * 1000 + 0.5) / 1000
		maxB = math.floor(maxB * 1000 + 0.5) / 1000
		entry.bpm = util.safeLocGet('bpm', { tostring(minB) .. "-" .. tostring(maxB) })
	end
	al.timingInfo = timingInfo
	al.songFile = songFile
	if not songFile then
		self.activeLoad = nil
		return
	end
	local cacheKey = al.key .. "|" .. tostring(al.variantName)
	local cached = self.audioCache[cacheKey]
	if cached and cached.data and cached.path == songFile then
		self.preloadSoundData = cached.data
		self:startPreview(entry, cached.data, cached.timingInfo or timingInfo)
		self.activeLoad = nil
		return
	end
	local audioChannel = "BetterSS_" .. tostring(self.uid) .. "_" .. tostring(al.gen) .. "_audio"
	local okThread, audioThread = pcall(love.thread.newThread, "threads/audioPreload.lua")
	if not okThread or not audioThread then
		self.activeLoad = nil
		return
	end
	local started = pcall(function()
		audioThread:start(entry.path, songFile, songVolume, audioChannel)
	end)
	if not started then
		util.threadRelease(audioThread)
		self.activeLoad = nil
		return
	end
	al.stage = "audio"
	al.audioThread = audioThread
	al.audioChannel = audioChannel
	al.cacheKey = cacheKey
end

-- store preloaded audio in the small cache
-- params:
--   cacheKey - cache key for the loaded audio
--   data - audio data object
--   timingInfo - BPM timing info table
function st:cacheAudio(cacheKey, data, timingInfo)
	self.audioCache[cacheKey] = { data = data, path = data.path, timingInfo = timingInfo }
	local found = false
	for _, k in ipairs(self.audioCacheOrder) do
		if k == cacheKey then
			found = true break
		end
	end
	if not found then
		table.insert(self.audioCacheOrder, cacheKey)
	end
	while #self.audioCacheOrder > 3 do
		local oldKey = table.remove(self.audioCacheOrder, 1)
		if oldKey then
			self.audioCache[oldKey] = nil
		end
	end
end

-- start looping preview track at entry volume
-- params:
--   entry - selected level entry
--   preloadData - preloaded audio data table
--   timingInfo - BPM timing info table
function st:startPreview(entry, preloadData, timingInfo)
	if not preloadData or not preloadData.data then
		return
	end
	if self.menuMusicManager then
		pcall(function() self.menuMusicManager:forceMute() end)
	end
	local ok = pcall(function()
		if cs.source then
			cs.source
				:load(preloadData.data)
				:setTiming(timingInfo)
				:setLooping(true)
				:setVolume(0)
				:setPitch(self.rateMod)
				:play()
		else
			cs.source = lovebpm.newTrack()
				:load(preloadData.data)
				:setTiming(timingInfo)
				:setLooping(true)
				:setVolume(0)
				:setPitch(self.rateMod)
				:play()
		end
		local meta = (self.levelData and self.levelData.metadata) or {}
		if meta.loopPointsEnable then
			if meta.startLoop ~= meta.endLoop then
				cs.source:setBeat(meta.startLoop)
				cs.source.startLoop = meta.startLoop
				cs.source.endLoop = meta.endLoop
			else
				cs.source.startLoop = nil
				cs.source.endLoop = nil
			end
		else
			cs.source.startLoop = nil
			cs.source.endLoop = nil
		end
	end)
	if not ok then
		log("SongSelectReimagined: preview failed for " .. tostring(entry and entry.path), "warning")
		self:stopPreview()
		return
	end
	self.previewVolume = 0
	if cs.source then
		cs.source:setVolume(0)
	end
	if self.previewEase then
		pcall(function() self.previewEase:stop() end)
	end
	local targetVol = (preloadData.volume or 1) * (savedata.options.audio.musicvolume / 10)
	self.previewEase = flux.to(self, 6, { previewVolume = targetVol }):ease("linear")
end

-- poll preload thread channels and advance loading steps
function st:updatePreload()
	local entry = self:selectedEntry()
	if self.preloadDelay > 0 and not self.activeLoad and not self.preloadedKey then
		self.preloadDelay = self.preloadDelay - 1
		if self.preloadDelay <= 0 then
			self:startPreloadForSelected()
		end
	end
	local al = self.activeLoad
	if not al then
		return
	end
	if entry ~= al.entry then
		self:cancelPreload()
		return
	end
	if al.stage == "level" then
		local data = util.channelPop(al.levelChannel)
		if data ~= nil then
			self:retireThreadNowOrRelease(al.levelThread)
			al.levelThread = nil
			self:handleLevelData(al, data)
		elseif not util.threadIsRunning(al.levelThread) then
			local data2 = util.channelPop(al.levelChannel)
			if data2 ~= nil then
				self:retireThreadNowOrRelease(al.levelThread)
				al.levelThread = nil
				self:handleLevelData(al, data2)
			else
				local err = nil
				pcall(function() err = al.levelThread:getError() end)
				entry.loadError = tostring(err or "Level load thread failed")
				entry.invalid = true
				entry.invalidReason = util.safeLocGet('invalidLevel') .. "\n" .. tostring(entry.loadError)
				log("SongSelectReimagined: level load thread failed for " .. tostring(entry.path) .. ": " .. tostring(entry.loadError), "warning")
				util.threadRelease(al.levelThread)
				al.levelThread = nil
				self.activeLoad = nil
					end
		end
	elseif al.stage == "audio" then
		local data = util.channelPop(al.audioChannel)
		if data ~= nil then
			self:retireThreadNowOrRelease(al.audioThread)
			al.audioThread = nil
			if type(data) == "table" then
				self:cacheAudio(al.cacheKey, data, al.timingInfo)
				if self.activeLoad == al and al.gen == self.preloadGeneration and self:selectedEntry() == al.entry then
					self.preloadSoundData = data
					self:startPreview(al.entry, data, al.timingInfo)
				end
			else
				log("SongSelectReimagined: audio preload failed for " .. tostring(entry.path), "warning")
			end
			self.activeLoad = nil
			elseif not util.threadIsRunning(al.audioThread) then
			local data2 = util.channelPop(al.audioChannel)
			if data2 ~= nil then
				self:retireThreadNowOrRelease(al.audioThread)
				al.audioThread = nil
				if type(data2) == "table" then
					self:cacheAudio(al.cacheKey, data2, al.timingInfo)
					if self.activeLoad == al and al.gen == self.preloadGeneration and self:selectedEntry() == al.entry then
						self.preloadSoundData = data2
						self:startPreview(al.entry, data2, al.timingInfo)
					end
				end
				self.activeLoad = nil
					else
				local err = nil
				pcall(function() err = al.audioThread:getError() end)
				log("SongSelectReimagined: audio thread failed for " .. tostring(entry.path) .. ": " .. tostring(err), "warning")
				util.threadRelease(al.audioThread)
				al.audioThread = nil
				self.activeLoad = nil
					end
		end
	end
end

-- retire running thread or release stopped thread
-- params:
--   thread - thread object to clean up
function st:retireThreadNowOrRelease(thread)
	if not thread then
		return
	end
	if util.threadIsRunning(thread) then
		util.retireThreadGlobal(thread, nil)
	else
		util.threadRelease(thread)
	end
end

-- cancel old preload, load new background image, schedule preview
-- params:
--   entry - level entry table
function st:onSelectionChanged(entry)
	self:cancelPreload()
	if self.detailImage then
		pcall(function() self.detailImage:release() end)
		self.detailImage = nil
	end
	if entry and not entry.locked and entry.bgImagePath then
		local ok, img = pcall(love.graphics.newImage, entry.bgImagePath)
		if ok and img then
			self.detailImage = img
		end
	end
	if entry and not entry.locked and not entry.invalid and not entry.isMarathon and not self.pendingRestoreKey then
		self.preloadDelay = 2
	end
end

--------------------------------------------------------------------------------
-- options
--------------------------------------------------------------------------------

local NOTE_DISPLAY = {
	['default'] = 'optionsNotesDefault',
	['lenient'] = 'optionsNotesLenient',
	['strict'] = 'optionsNotesStrict',
	['auto'] = 'optionsNotesAuto',
}
local RESTART_DISPLAY = {
	['none'] = 'optionsVFXNone',
	['miss'] = 'optionsRestartOnMiss',
	['barely'] = 'optionsRestartOnBarely',
}
local TAPS_VALUES = { 'default', 'lenient', 'strict', 'auto' }
local SIDES_VALUES = { 'default', 'lenient', 'auto' }
local BARELIES_VALUES = { 'default', 'lenient', 'strict' }
local RESTART_VALUES = { 'none', 'miss', 'barely' }

-- map note mode value to localization key
-- params:
--   value - note mode setting value
-- returns: loc key
function st:noteModeKey(value)
	local key = NOTE_DISPLAY[value] or 'optionsNotesDefault'
	return util.safeLocGet(key)
end

-- build rows shown in the options menu
-- returns: options row list
function st:getOptionDefs()
	local defs = {}
	local acc = savedata.options.accessibility
	table.insert(defs, {
		id = 'rate',
		label = util.safeLocGet('ratemod', { string.format("%.1f", self.rateMod) }),
		kind = 'number',
	})
	table.insert(defs, {
		id = 'dim',
		label = util.safeLocGet('optionsFocusModePct', { tostring(acc.backgroundDim or 0) }),
		kind = 'number',
	})
	table.insert(defs, {
		id = 'taps',
		label = util.safeLocGet('optionsTaps', { self:noteModeKey(acc.taps) }),
		kind = 'enum',
	})
	table.insert(defs, {
		id = 'sides',
		label = util.safeLocGet('optionsSides', { self:noteModeKey(acc.sides) }),
		kind = 'enum',
	})
	table.insert(defs, {
		id = 'barelies',
		label = util.safeLocGet('optionsBarelies', { self:noteModeKey(acc.barelies) }),
		kind = 'enum',
	})
	if not EventModeManager.inEventMode then
		local restartKey = RESTART_DISPLAY[self.restartOn] or 'optionsVFXNone'
		table.insert(defs, {
			id = 'restartOn',
			label = util.safeLocGet('restartOn', { util.safeLocGet(restartKey) }),
			kind = 'enum',
		})
	end
	table.insert(defs, {
		id = 'theme',
		label = 'Theme: ' .. (self.settings.darkMode ~= false and 'Dark' or 'Light'),
		kind = 'enum',
	})
	local entry = self:selectedEntry()
	if entry and not entry.locked and not entry.invalid then
		table.insert(defs, {
			id = 'deleteScore',
			label = 'Delete score for selected variant',
			kind = 'action',
		})
	end
	table.insert(defs, {
		id = 'back',
		label = util.safeLocGet('back'),
		kind = 'action',
	})
	return defs
end

-- cycle through allowed option values
-- params:
--   list - list of allowed values
--   current - current value in the list
--   dir - step direction, 1 or -1
-- returns: next value
function st:cycleValueList(list, current, dir)
	local idx = 1
	for i, v in ipairs(list) do
		if v == current then
			idx = i break
		end
	end
	idx = ((idx - 1 + dir) % #list) + 1
	return list[idx]
end

-- apply a left/right change to an option
-- params:
--   id - option/filter/action id string
--   dir - direction step, usually 1 or -1
function st:adjustOption(id, dir)
	if id == 'rate' then
		local minRate = EventModeManager.inEventMode and 1 or 0.5
		local maxRate = 5
		self.rateMod = self.rateMod + dir * 0.1
		self.rateMod = math.floor(self.rateMod * 10 + 0.5) / 10
		if self.rateMod < minRate then
			self.rateMod = minRate
		end
		if self.rateMod > maxRate then
			self.rateMod = maxRate
		end
		if cs.source then
			pcall(function() cs.source:setPitch(self.rateMod) end)
		end
	elseif id == 'dim' then
		local acc = savedata.options.accessibility
		acc.backgroundDim = math.max(0, math.min(100, (acc.backgroundDim or 0) + dir * 5))
		self.optionsDirty = true
	elseif id == 'taps' then
		local acc = savedata.options.accessibility
		acc.taps = self:cycleValueList(TAPS_VALUES, acc.taps, dir)
		self.optionsDirty = true
	elseif id == 'sides' then
		local acc = savedata.options.accessibility
		acc.sides = self:cycleValueList(SIDES_VALUES, acc.sides, dir)
		self.optionsDirty = true
	elseif id == 'barelies' then
		local acc = savedata.options.accessibility
		acc.barelies = self:cycleValueList(BARELIES_VALUES, acc.barelies, dir)
		self.optionsDirty = true
	elseif id == 'restartOn' then
		self.restartOn = self:cycleValueList(RESTART_VALUES, self.restartOn, dir)
	elseif id == 'theme' then
		self.settings.darkMode = not (self.settings.darkMode ~= false)
		applyTheme(self.settings.darkMode)
		self:saveSettings()
	end
end

-- compute options menu panel layout
-- returns: layout table
function st:getOptionsLayout()
	local defs = self:getOptionDefs()
	local n = #defs
	local rowH = 20
	local pw = DETAIL_W - 8
	local titleH = util.lineAdvance(fonts.digitalDisco, 2)
	local ph = 8 + titleH + 8 + n * rowH + 8 + 16 + 8
	local areaY = self:contentTop() + 2
	local areaH = self:contentH() - 4
	local px = DETAIL_X + math.floor((DETAIL_W - pw) / 2 + 0.5)
	local py = areaY + math.floor((areaH - ph) / 2 + 0.5)
	local titleY = py + 8
	local rowStartY = titleY + titleH + 8
	local footerY = py + ph - 20
	return {
		px = px, py = py, pw = pw, ph = ph,
		titleY = titleY, rowStartY = rowStartY, rowH = rowH,
		footerY = footerY, defs = defs,
	}
end

-- ask and delete selected entry score when confirmed
function st:promptDeleteScore()
	local entry = self:selectedEntry()
	if not entry or entry.locked or entry.invalid then
		return
	end
	if not entry.scoreKey then
		self:refreshEntryScore(entry)
	end
	local key = entry.scoreKey or self:scoreKeyFor(entry)
	if not key or not self.playedLevelsJson or not self.playedLevelsJson[key] then
		self:setStatus("No saved score for this variant")
		return
	end
	PopupManager.queuePopup('popupDeleteCurrentScoreTitle', 'popupDeleteCurrentScoreBody', 60, {
		{ label = 'popupDeleteCurrentScoreBack' },
		{ label = 'popupDeleteCurrentScoreAccept', func = function()
			if self.playedLevelsJson[key] then
				self.playedLevelsJson[key] = nil
				local okSave, err = pcall(dpf.saveJson, "savedata/playedlevels.json", self.playedLevelsJson)
				if not okSave then
					log("SongSelectReimagined: failed to save playedlevels: " .. tostring(err), "warning")
				end
				self:refreshEntryScore(entry)
				self:setStatus("Score deleted")
				log("DELETED SCORE for level " .. tostring(entry.name) .. " (" .. tostring(entry.key) .. ")", "warning")
			end
		end },
	}, { width = 400, height = 125 })
end

-- activate an options action row
-- params:
--   id - option/filter/action id string
function st:activateOption(id)
	if id == 'deleteScore' then
		self:promptDeleteScore()
	elseif id == 'back' then
		self:closeOptions()
	end
end

-- open options inside selected level view
function st:openOptions()
	if self.optionsOpen then
		return
	end
	self.optionsOpen = true
	self.optionsSelection = 1
	te.play(sounds.optionsMenu.openSound or sounds.click, "static", 'sfx', 0.5)
end

-- close options and return to level view
function st:closeOptions()
	self.optionsOpen = false
	self:persistOptions()
	te.play(sounds.click, "static", 'sfx', 0.5)
end

-- handle options menu navigation and mouse input
function st:updateOptionsInput()
	local layout = self:getOptionsLayout()
	local defs = layout.defs
	local count = #defs
	if count == 0 then
		return
	end
	if self.optionsSelection > count then
		self.optionsSelection = count
	end
	if self.optionsSelection < 1 then
		self.optionsSelection = 1
	end

	if maininput:pressed('menu_up') then
		self.optionsSelection = self.optionsSelection - 1
		if self.optionsSelection < 1 then
			self.optionsSelection = count
		end
		te.play(sounds.click, "static", 'sfx', 0.5)
	elseif maininput:pressed('menu_down') then
		self.optionsSelection = self.optionsSelection + 1
		if self.optionsSelection > count then
			self.optionsSelection = 1
		end
		te.play(sounds.click, "static", 'sfx', 0.5)
	end
	local def = defs[self.optionsSelection]
	if def then
		if maininput:pressed('menu_left') then
			if def.kind ~= 'action' then
				self:adjustOption(def.id, -1)
				te.playOne(sounds.optionsMenu.clickSounds[1], "static", "sfx", 0.5, 0.9)
			end
		elseif maininput:pressed('menu_right') then
			if def.kind ~= 'action' then
				self:adjustOption(def.id, 1)
				te.playOne(sounds.optionsMenu.clickSounds[1], "static", "sfx", 0.5, 1.1)
			end
		elseif maininput:pressed('accept') then
			if def.kind == 'action' then
				self:activateOption(def.id)
			else
				self:adjustOption(def.id, 1)
				te.playOne(sounds.optionsMenu.clickSounds[1], "static", "sfx", 0.5, 1.05)
			end
		end
	end
	if maininput:pressed('back') then
		self:closeOptions()
		te.play(sounds.click, "static", 'sfx', 0.5)
		return
	end
	if mouse.pressed == 1 then
		if mouse.rx >= layout.px and mouse.rx <= layout.px + layout.pw and mouse.ry >= layout.py and mouse.ry <= layout.py + layout.ph then
			local rowIdx = math.floor((mouse.ry - layout.rowStartY) / layout.rowH) + 1
			if rowIdx >= 1 and rowIdx <= count then
				self.optionsSelection = rowIdx
				local d = defs[rowIdx]
				if d.kind == 'action' then
					self:activateOption(d.id)
				else
					local dir = (mouse.rx < layout.px + layout.pw / 2) and -1 or 1
					self:adjustOption(d.id, dir)
					te.playOne(sounds.optionsMenu.clickSounds[1], "static", "sfx", 0.5, 1)
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- play / edit / leave
--------------------------------------------------------------------------------

-- stop any loading threads still running before switching states
-- stop any active preload threads before leaving
function st:retireActiveLoad()
	local al = self.activeLoad
	if al then
		if al.levelThread then
			self:retireThread(al.levelThread, al.levelChannel)
		end
		if al.audioThread then
			self:retireThread(al.audioThread, al.audioChannel)
		end
		self.activeLoad = nil
	end
end

-- silence menu music, preview track and the level track at once
-- stop menu music, preview and game track
function st:stopAllAudio()
	if self.menuMusicManager then
		self.menuMusicManager:stop()
	end
	self:stopPreview()
	if cs and cs.source then
		pcall(function() cs.source:stop() end)
	end
end

-- build vars passed back when this state is reloaded
-- returns: vars table
function st:makeReturnVars()
	local entry = self:selectedEntry()
	return {
		topDirectory = self.topDirectory or 'levels/Songwheel/',
		currentDirectory = self.currentDirectory or self.topDirectory or 'levels/Songwheel/',
		selection = self.selection or 1,
		subfolderSelections = self.subfolderSelections or {},
		allowEditor = self.allowEditor,
		bs_selectedKey = entry and entry.key or nil,
		bs_filter = self.settings and self.settings.source or 'all',
		bs_sort = self.settings and self.settings.sort or 'default',
		bs_search = self.searchQuery or "",
	}
end

-- get action buttons for the selected level
-- params:
--   entry - level entry table
-- returns: action list
function st:getLevelActions(entry)
	local actions = {
		{ id = 'play', label = util.safeLocGet('play') },
		{ id = 'options', label = util.safeLocGet('options') },
	}
	if entry and entry.source == "custom" and self.allowEditor then
		table.insert(actions, { id = 'edit', label = util.safeLocGet('edit') })
	end
	table.insert(actions, { id = 'back', label = util.safeLocGet('back') })
	return actions
end

-- swipe into a level with optional options open
-- params:
--   entry - entry to open
--   openOptions - true to open options right after swiping in
function st:openLevelView(entry, openOptions)
	if not entry or entry.locked or entry.invalid then
		if entry and entry.locked then
			te.play(sounds.mine, "static", 'sfx', 0.5)
			self:setStatus("Locked")
		end
		return
	end
	self.viewMode = 'level'
	self.searchFocused = false
	self.panTarget = 1
	self.levelActionIndex = 1
	self.optionsOpen = false
	if self.panEase then
		pcall(function() self.panEase:stop() end)
	end
	self.panEase = flux.to(self, 35, { panX = 1 }):ease('outExpo')
	if openOptions then
		self:openOptions()
	end
end

-- swipe into currently selected level if playable
-- params:
--   openOptions - true to open options right after swiping in
function st:openSelectedLevel(openOptions)
	local entry = self:selectedEntry()
	if not entry then
		return
	end
	if entry.locked then
		te.play(sounds.mine, "static", 'sfx', 0.5)
		self:setStatus("Locked")
		return
	end
	if entry.invalid then
		te.play(sounds.mine, "static", 'sfx', 0.5)
		self:setStatus(entry.invalidReason or "This level could not be loaded.")
		return
	end
	te.play(sounds.click, "static", 'sfx', 0.5)
	self:openLevelView(entry, openOptions)
end

-- swipe back to library or close options first
function st:closeLevelView()
	if self.optionsOpen then
		self:closeOptions()
		return
	end
	self.viewMode = 'list'
	self.panTarget = 0
	if self.panEase then
		pcall(function() self.panEase:stop() end)
	end
	self.panEase = flux.to(self, 35, { panX = 0 }):ease('outExpo')
	self:persistOptions()
	te.play(sounds.click, "static", 'sfx', 0.5)
end

-- run a level action button by id
-- params:
--   id - option/filter/action id string
function st:activateLevelAction(id)
	local entry = self:selectedEntry()
	if id == 'play' then
		self:playSelected()
	elseif id == 'options' then
		self:openOptions()
	elseif id == 'edit' then
		if entry and entry.source == "custom" and self.allowEditor then
			self:editLevel(entry, false)
		end
	elseif id == 'back' then
		self:closeLevelView()
	end
end

-- handle level view keyboard and mouse input
function st:updateLevelViewInput()
	local entry = self:selectedEntry()
	local actions = self:getLevelActions(entry)
	local count = #actions
	if count == 0 then
		return
	end
	if self.levelActionIndex < 1 then
		self.levelActionIndex = 1
	end
	if self.levelActionIndex > count then
		self.levelActionIndex = count
	end

	local canClick = math.abs((self.panX or 0) - (self.panTarget or 0)) < 0.12

	if maininput:pressed('menu_up') then
		self.levelActionIndex = self.levelActionIndex - 1
		if self.levelActionIndex < 1 then
			self.levelActionIndex = count
		end
		te.play(sounds.click, "static", 'sfx', 0.5)
	elseif maininput:pressed('menu_down') then
		self.levelActionIndex = self.levelActionIndex + 1
		if self.levelActionIndex > count then
			self.levelActionIndex = 1
		end
		te.play(sounds.click, "static", 'sfx', 0.5)
	end

	if maininput:pressed('menu_left') then
		if entry then
			self:cycleVariant(entry, -1)
		end
	elseif maininput:pressed('menu_right') then
		if entry then
			self:cycleVariant(entry, 1)
		end
	end

	if maininput:pressed('accept') then
		local action = actions[self.levelActionIndex]
		if action then
			self:activateLevelAction(action.id)
		end
	elseif maininput:pressed('e') then
		if entry and entry.source == "custom" and self.allowEditor then
			self:editLevel(entry, false)
		end
	elseif maininput:pressed('q') then
		self:openOptions()
	elseif maininput:pressed('f') then
		self:toggleFavorite(entry)
	end

	if maininput:pressed('back') then
		self:closeLevelView()
		return
	end

	if mouse.pressed == 1 and canClick and not (mouse.altpress and mouse.altpress > 0) then
		if self.levelHits.back and mouseInRect(self.levelHits.back.x, self.levelHits.back.y, self.levelHits.back.w, self.levelHits.back.h) then
			self:closeLevelView()
			return
		end
		if self.levelHits.link then
			local hit = self.levelHits.link
			if mouseInRect(hit.x, hit.y, hit.w, hit.h) then
				if hit.url and hit.url ~= "" then
					pcall(function() helpers.openURLSafe(hit.url) end)
				end
				return
			end
		end
		if self.levelHits.sourceLink then
			local hit = self.levelHits.sourceLink
			if mouseInRect(hit.x, hit.y, hit.w, hit.h) then
				if hit.url and hit.url ~= "" then
					pcall(function() helpers.openURLSafe(hit.url) end)
				end
				return
			end
		end
		for _, hit in ipairs(self.levelHits.chips or {}) do
			if mouseInRect(hit.x, hit.y, hit.w, hit.h) then
				if entry then
					self:setVariant(entry, hit.index)
				end
				return
			end
		end
		for idx, hit in ipairs(self.levelHits.buttons or {}) do
			if mouseInRect(hit.x, hit.y, hit.w, hit.h) then
				self.levelActionIndex = idx
				local action = actions[idx]
				if action then
					self:activateLevelAction(action.id)
				end
				return
			end
		end
	end
end

-- start the selected level or marathon
function st:playSelected()
	local entry = self:selectedEntry()
	if not entry then
		return
	end
	if entry.locked then
		te.play(sounds.mine, "static", 'sfx', 0.5)
		self:setStatus("Locked")
		return
	end
	if entry.invalid then
		te.play(sounds.mine, "static", 'sfx', 0.5)
		self:setStatus(entry.invalidReason or "This level could not be loaded.")
		return
	end
	te.play(sounds.hold, "static", 'sfx', 0.5)
	if entry.isMarathon then
		self:playMarathon(entry)
	else
		self:playLevel(entry)
	end
end

-- launch normal level with current variant and preload data
-- params:
--   entry - level entry table
function st:playLevel(entry)
	if not entry or entry.locked or entry.invalid or entry.isMarathon then
		return
	end
	self:persistOptions()
	self.goingToLevel = true
	self:stopAllAudio()

	local v = self:gameVariant(entry)
	local variantInfo = entry.legacy and nil or v
	if variantInfo and variantInfo.scarlet then
		variantInfo.difficulty = variantInfo.difficultyOld
		variantInfo.forcedScene = 'ScarletIntro'
	end
	local doTransition = true
	if variantInfo and variantInfo.scarlet then
		doTransition = false
	end

	local wipeArg = entry.wipe
	if entry.useWipe and entry.wipe and entry.hasWipeImage then
		local okImg, img = pcall(love.graphics.newImage, entry.path .. entry.wipe)
		if okImg then
			wipeArg = img
		end
	end

	local levelDataToPass = nil
	if self.preloadedKey == self:preloadKeyFor(entry) then
		levelDataToPass = self.levelData
	end
	local soundDataToPass = levelDataToPass and self.preloadSoundData or nil

	self:retireActiveLoad()

	-- load next state after wipe transition
	local function goNext()
		cLevel = entry.path
		local vars = self:makeReturnVars()
		returnData = { state = 'SongSelect', vars = vars }
		self:deletePlayer()

		if variantInfo and variantInfo.forcedScene then
			cs = bs.load(variantInfo.forcedScene)
			if variantInfo.scarlet then
				cs.transitionData = {
					myfilename = entry.path,
					variantInfo = variantInfo,
					levelData = levelDataToPass,
					preloadSoundData = soundDataToPass,
				}
			end
			cs.fromSongSelect = true
			cs.lastcanv = love.graphics.newCanvas(project.res.x, project.res.y)
			cs.lastcanv:renderTo(function()
				color()
				love.graphics.draw(shuv.canvasShaded, 0, 0, 0)
			end)
			cs.returnData = { state = 'SongSelect', vars = vars }
			cs:init()
			return
		end

		cs = bs.load('Game')
		GameManager:transferStateData(cs, self)
		cs:init(entry.path, variantInfo, levelDataToPass, soundDataToPass)
	end

	local raw = entry.rawMetadata or {}
	local useWipeTransition = (raw.useWipe or entry.hideCranky) and savedata.options.graphics.wipeTransitions ~= 'off' and doTransition and self.p ~= nil
	if self.p then
		pcall(function() self.p.forceSprite = 'happy' end)
	end
	if useWipeTransition and self.p then
		self.p:shrinkTransition(function()
			wipes.fadeIn(wipeArg, raw.wipeDur, raw.wipeColor, raw.wipeEase, goNext)
		end)
	else
		if not doTransition or not self.p then
			goNext()
		else
			self.p:growTransition(function()
				wipes.fadeIn(nil, nil, nil, nil, goNext)
			end)
		end
	end
end

-- launch marathon with its queue and variant
-- params:
--   entry - level entry table
function st:playMarathon(entry)
	if not entry or entry.locked or entry.invalid or not entry.isMarathon then
		return
	end
	self:persistOptions()
	self.goingToLevel = true
	self:stopAllAudio()

	local raw = entry.rawMetadata or {}
	local wipeArg = entry.wipe

	local levelQueue = helpers.copy(entry.levels or {})
	-- load next state after wipe transition
	local function goNext()
		local vars = self:makeReturnVars()
		returnData = { state = 'SongSelect', vars = vars }
		cs = bs.load('Marathon')
		GameManager:transferStateData(cs, self)
		cs.marathonData = {
			levelQueue = entry.levels or {},
			variant = entry.currVariant,
			originalLevelQueue = levelQueue,
			currentLevel = 0,
			perfects = {},
			misses = {},
			barelies = {},
			grades = {},
			offsets = {},
			bg = {},
			names = {},
			missesTotal = 0,
			bareliesTotal = 0,
			perfectsTotal = 0,
		}
		cs:init()
		self:leave()
	end

	self:retireActiveLoad()

	local useWipeTransition = (raw.useWipe or entry.hideCranky) and savedata.options.graphics.wipeTransitions ~= 'off'
	if self.p and useWipeTransition then
		pcall(function() self.p.forceSprite = 'happy' end)
		self.p:shrinkTransition(function()
			wipes.fadeIn(wipeArg, raw.wipeDur, raw.wipeColor, raw.wipeEase, goNext)
		end)
	else
		if self.p then
			pcall(function() self.p.forceSprite = 'happy' end)
			self.p:growTransition(function()
				wipes.fadeIn(nil, nil, nil, nil, goNext)
			end)
		else
			goNext()
		end
	end
end

-- open editor for custom level or create new one
-- params:
--   entry - level entry to edit, or nil for new level
--   newLevel - true when creating a new level in editor
function st:editLevel(entry, newLevel)
	if not self.allowEditor then
		return
	end
	local path
	if newLevel then
		if not util.lfsExists("Custom Levels", "directory") then
			pcall(love.filesystem.createDirectory, "Custom Levels")
		end
		path = "Custom Levels/"
	else
		if not entry or entry.locked or entry.source ~= "custom" then
			return
		end
		path = entry.path
	end
	self:persistOptions()
	if self.menuMusicManager then
		self.menuMusicManager:stop()
	end
	self:cancelPreload()
	if cs and cs.source then
		pcall(function() cs.source:stop() end)
		cs.source = nil
	end
	cLevel = path
	self:deletePlayer()
	returnData = { state = 'SongSelect', vars = self:makeReturnVars() }
	if savedata.seenEditorWarning then
		cs = bs.load('Editor')
	else
		cs = bs.load('EditorWarning')
	end
	cs.newLevel = newLevel
	cs:init()
end

-- fade back to the main menu
function st:quitToMenu()
	if EventModeManager.inEventMode then
		return
	end
	self:persistOptions()
	self:retireActiveLoad()
	self:stopPreview()
	wipes.fadeInOut(nil, nil, nil, nil, function()
		if cs and cs.source then
			pcall(function() cs.source:stop() end)
			cs.source = nil
		end
		cs = bs.load('Menu')
		if self.menuMusicManager then
			self.menuMusicManager:clearOnBeatHooks()
			self.menuMusicManager:forceUnmute()
		end
		cs.menuMusicManager = self.menuMusicManager
		cs:init()
	end, true)
end

-- clean preload/preview state when leaving SongSelect
function st:leave()
	_GLOBAL_PLAYER = self.p
	self:persistOptions()
	self:retireActiveLoad()
	self:stopPreview()
	if cs and cs.source then
		pcall(function() cs.source:stop() end)
		cs.source = nil
	end
	if self.menuMusicManager then
		self.menuMusicManager:stop()
	end
	self:deletePlayer()
end

-- remove cranky entity owned by this state
function st:deletePlayer()
	if self.p then
		self.p.delete = true
		self.p = nil
	end
end

--------------------------------------------------------------------------------
-- import / drag & drop
--------------------------------------------------------------------------------

-- clean folder name for imported level
-- params:
--   name - channel or folder name
-- returns: safe folder name
local function sanitizeFolderName(name)
	if type(name) ~= "string" then
		return ""
	end
	name = name:gsub('%.zip$', '')
	name = name:gsub('%.bbzip$', '')
	name = name:gsub('[<>:"/\\|?*%c]', '_')
	name = util.trim(name):gsub('%.+$', '')
	return name
end

-- derive a folder/display name from a dropped path
-- params:
--   path - filesystem path string
-- returns: name string
local function baseNameFromPath(path)
	if type(path) ~= "string" then
		return "imported_level"
	end
	path = path:gsub("\\", "/")
	path = path:gsub("/+$", "")
	local name = path:match("([^/]+)$") or "imported_level"
	return sanitizeFolderName(name)
end

-- pick free destination folder under Custom Levels
-- params:
--   baseName - base folder name to reuse
-- returns: folder path
function st:uniqueCustomDestFolder(baseName)
	if not baseName or baseName == "" then
		baseName = "imported_level"
	end
	local candidate = "Custom Levels/" .. baseName
	local n = 2
	while util.lfsExists(candidate, "directory") or util.lfsExists(candidate, "file") do
		candidate = "Custom Levels/" .. baseName .. "_" .. tostring(n)
		n = n + 1
		if n > 999 then
			break
		end
	end
	return candidate
end

-- mount dropped source, validate and copy it into Custom Levels
-- params:
--   pathForUnmount - original dropped path to unmount after import
--   displayName - friendly name for the imported level
--   tempMount - temporary mount name for import
-- returns: ok boolean, dest path or error
function st:importMountedSource(pathForUnmount, displayName, tempMount)
	if not util.lfsExists("Custom Levels", "directory") then
		pcall(love.filesystem.createDirectory, "Custom Levels")
	end
	local mounted = false
	pcall(function()
		mounted = love.filesystem.mountFullPath(pathForUnmount, tempMount)
	end)
	if not mounted then
		local okMount2 = pcall(function()
			mounted = love.filesystem.mount(pathForUnmount, tempMount)
		end)
		if not okMount2 then
			mounted = false
		end
	end
	if not mounted then
		return false, "Could not read dropped file"
	end
	local valid = util.lfsExists(tempMount .. "/manifest.json", "file")
		or util.lfsExists(tempMount .. "/level.json", "file")
	if not valid then
		pcall(love.filesystem.unmountFullPath, pathForUnmount)
		pcall(love.filesystem.unmount, tempMount)
		return false, "Not a valid Beatblock level"
	end
	local baseName = sanitizeFolderName(displayName or baseNameFromPath(pathForUnmount))
	local dest = self:uniqueCustomDestFolder(baseName)
	local okCreate = pcall(function()
		love.filesystem.createDirectory(dest)
		helpers.recursiveFolderCopy(dest, tempMount)
	end)
	pcall(love.filesystem.unmountFullPath, pathForUnmount)
	pcall(love.filesystem.unmount, tempMount)
	if not okCreate then
		return false, "Failed to copy level"
	end
	return true, dest
end

-- import a dropped directory and refresh library
-- params:
--   path - filesystem path string
function st:directorydropped(path)
	if type(path) ~= "string" then
		return
	end
	local ok, resOrErr = self:importMountedSource(path, baseNameFromPath(path), "bs_drop_dir")
	if ok then
		self:setStatus("Imported " .. tostring(resOrErr))
		self:refreshLibrary()
	else
		self:setStatus(resOrErr or "Import failed", 240)
	end
end

-- import a dropped zip/bbzip level and refresh library
-- params:
--   file - dropped file object
function st:filedropped(file)
	if not file then
		return
	end
	local path = nil
	pcall(function() path = file:getFilename() end)
	if not path then
		return
	end
	if path:lower():sub(-4) ~= ".zip" and path:lower():sub(-6) ~= ".bbzip" then
		self:setStatus("Drop a .zip or .bbzip level archive", 240)
		return
	end
	local ok, resOrErr = self:importMountedSource(path, baseNameFromPath(path), "bs_drop_file")
	if ok then
		self:setStatus("Imported " .. tostring(resOrErr))
		self:refreshLibrary()
	else
		self:setStatus(resOrErr or "Import failed", 240)
	end
end

-- open file dialog to import level archives
function st:openImportDialog()
	if not util.lfsExists("Custom Levels", "directory") then
		pcall(love.filesystem.createDirectory, "Custom Levels")
	end
	-- copy selected dialog files into Custom Levels
	-- params:
	--   files - list of selected archive file paths
	local function importLevel(files)
		if type(files) ~= "table" then
			return
		end
		local imported = 0
		local lastErr = nil
		for _, file in ipairs(files) do
			local base = baseNameFromPath(file)
			local ok, resOrErr = self:importMountedSource(file, base, "bs_import_temp")
			if ok then
				imported = imported + 1
			else
				lastErr = resOrErr
			end
		end
		if imported > 0 then
			if cs == self then
				self:setStatus("Imported " .. tostring(imported) .. " level(s)")
				if self.pendingRestoreKey then
					self.pendingRestoreKey = nil
				end
				self:refreshLibrary()
			end
		elseif lastErr and cs == self then
			self:setStatus(lastErr, 240)
		end
	end
	pcall(function()
		love.window.showFileDialog('openfile', importLevel, {
			title = util.safeLocGet("pickAFile"),
			multiselect = true,
			filters = { ['Beatblock Level Archive'] = 'bbzip;zip' },
		})
	end)
end

-- open Custom Levels folder in file browser
function st:openCustomsFolder()
	local dir = "Custom Levels"
	if not util.lfsExists(dir, "directory") then
		pcall(love.filesystem.createDirectory, dir)
	end
	pcall(function()
		love.system.openURL("file://" .. love.filesystem.getSaveDirectory() .. "/Custom Levels")
	end)
end

-- open steam workshop page or browser fallback
function st:openWorkshopPage()
	if steam and steam.Friends and steam.Friends.ActivateGameOverlayToWebPage then
		pcall(function()
			steam.Friends.ActivateGameOverlayToWebPage('https://steamcommunity.com/app/3045200/workshop/', 0)
		end)
	else
		pcall(function()
			love.system.openURL('https://steamcommunity.com/app/3045200/workshop/')
		end)
	end
end

--------------------------------------------------------------------------------
-- update
--------------------------------------------------------------------------------

local holding = nil
local holdingDurationBase = 20
local holdingTimer = holdingDurationBase
local holdingDuration = holdingDurationBase
local direction = 0

st:setUpdate(function(self, dt)
	if not self then
		return
	end
	self.animTime = (self.animTime or 0) + (dt or 1)

	-- tick timers and keep scanning the library in small slices
	if self.statusTimer and self.statusTimer > 0 then
		self.statusTimer = self.statusTimer - (dt or 1)
		if self.statusTimer <= 0 then
			self.statusMessage = nil
		end
	end

	if self.scanCoroutine and not self.scanDone then
		self:stepScan(0.006)
	end

	if self.viewDirty then
		self:rebuildView()
	end

	-- keep preload, preview audio and cached art synced with the selection
	local currentEntry = self:selectedEntry()
	local currentKey = currentEntry and currentEntry.key or nil
	if currentKey ~= self.lastNotifiedKey then
		self.lastNotifiedKey = currentKey
		self:onSelectionChanged(currentEntry)
	end

	if not self.goingToLevel then
		self:updatePreload()
	end
	if cs and cs.source then
		cs.source:setVolume(self.previewVolume or 0)
		cs.source:update()
	end
	if self.menuMusicManager then
		self.menuMusicManager:update(dt)
	end

	-- pause all input while popups or state transitions are active
	if PopupManager.status ~= "closed" then
		return
	end
	if self.goingToLevel then
		return
	end

	-- event mode timeout: auto-start even from options or level view
	if EventModeManager.inEventMode and EventModeManager.currentTimer <= 0 and not self.forceSelectingSong then
		local entry = self:selectedEntry()
		if entry and not entry.locked and not entry.invalid then
			self.forceSelectingSong = true
			EventModeManager.timerActive = false
			EventModeManager.currentTimer = 0
			self:playSelected()
			return
		end
	end

	if self.optionsOpen then
		self:updateOptionsInput()
		return
	end

	if self.viewMode == 'level' then
		self:updateLevelViewInput()
		return
	end

	-- search box typing (backspace / delete / escape)
	if self.searchFocused then
		local polled = tinput
		if type(polled) == "string" and polled ~= "" then
			tinput = ""
			self:onTextInput(polled)
		end
		local ctrlDown = love.keyboard.isDown('lctrl') or love.keyboard.isDown('rctrl')
		local backDown = love.keyboard.isDown('backspace')
		if maininput:pressed('backspace') then
			if #self.searchQuery > 0 then
				self.searchQuery = ctrlDown and trimLastWord(self.searchQuery) or trimLastChar(self.searchQuery)
				if self.searchQuery == "" then
					self.searchQuery = ""
				end
				self:onSearchChanged()
			end
			self.searchBackspaceTimer = 16
		elseif backDown and self.searchBackspaceTimer then
			self.searchBackspaceTimer = self.searchBackspaceTimer - (dt or 1)
			if self.searchBackspaceTimer <= 0 then
				if #self.searchQuery > 0 then
					self.searchQuery = ctrlDown and trimLastWord(self.searchQuery) or trimLastChar(self.searchQuery)
					self:onSearchChanged()
				end
				self.searchBackspaceTimer = 3
			end
		else
			self.searchBackspaceTimer = nil
		end
		if maininput:pressed('back') then
			self.searchFocused = false
			if self.searchQuery ~= "" then
				self.searchQuery = ""
				self:onSearchChanged()
			end
			return
		end
	end

	-- right mouse drag maps cursor height directly onto the wheel like osu
	local rmbDown = mouse.altpress and mouse.altpress > 0
	if rmbDown then
		if not self.rmbDragging then
			self.rmbDragging = true
			self.rmbDraggedSelection = false
			self.dragVisualEntry = self:selectedEntry()
		end
		local count = #(self.view or {})
		if count > 0 then
			local rel = helpers.clamp(mouse.y or 0, 0, 1)
			local newSel = math.floor(rel * (count - 1) + 0.5) + 1
			if newSel ~= self.selection then
				self:setWheelSelection(newSel, true, true)
				local cur = self:selectedEntry()
				self.lastNotifiedKey = cur and cur.key or nil
				self.rmbDraggedSelection = true
			end
		end
	elseif self.rmbDragging then
		self.rmbDragging = false
		self.dragVisualEntry = nil
		if self.rmbDraggedSelection then
			-- refresh art and preload once the drag settles
			self.lastNotifiedKey = nil
		end
		self.rmbDraggedSelection = false
	end

	-- mouse wheel moves the wheel selection
	if mouse.syInteger and mouse.syInteger ~= 0 and not self.searchFocused then
		local steps = helpers.clamp(mouse.syInteger, -3, 3)
		if steps ~= 0 then
			local dir = steps > 0 and -1 or 1
			for _ = 1, math.abs(steps) do
				self:moveSelection(dir)
			end
		end
	end

	-- keyboard shortcuts (not while typing)
	-- list view hotkeys
	if not self.searchFocused then
		if maininput:pressed('slash') then
			self.searchFocused = true
			pcall(love.keyboard.setTextInput, true)
			te.play(sounds.click, "static", 'sfx', 0.5)
		elseif maininput:pressed('tab') then
			self:cycleFilter(1)
			return
		elseif maininput:pressed('leftbracket') then
			self:cycleFilter(-1)
			return
		elseif maininput:pressed('rightbracket') then
			self:cycleFilter(1)
			return
		elseif maininput:pressed('s') then
			self:cycleSort()
		elseif maininput:pressed('f5') then
			self:refreshLibrary()
			self:setStatus("Refreshing library...")
		end
	end

	-- mouse clicks: header, tabs, action buttons, then wheel rows
	local mouseX, mouseY = mouse.rx, mouse.ry
	local clickHandled = false

	local inSearchBox = mouseX >= 8 and mouseX <= 174 and mouseY >= 4 and mouseY <= 24
	if mouse.pressed == 1 and not inSearchBox and self.searchFocused then
		self.searchFocused = false
	end
	if mouse.pressed == 1 and not rmbDown then
		if inSearchBox then
			self.searchFocused = true
			pcall(love.keyboard.setTextInput, true)
			clickHandled = true
			te.play(sounds.click, "static", 'sfx', 0.5)
		elseif mouseX >= 180 and mouseX <= 280 and mouseY >= 4 and mouseY <= 24 then
			self:cycleSort()
			clickHandled = true
		elseif mouseX >= 286 and mouseX <= 344 and mouseY >= 4 and mouseY <= 24 then
			self:refreshLibrary()
			self:setStatus("Refreshing library...")
			clickHandled = true
		else
			for _, hit in ipairs(self.uiHits.tabs or {}) do
				if mouseX >= hit.x and mouseX <= hit.x + hit.w and mouseY >= hit.y and mouseY <= hit.y + hit.h then
					self:setFilter(hit.id)
					clickHandled = true
					break
				end
			end
		end

		if not clickHandled and self.uiHits.link then
			local hit = self.uiHits.link
			if mouseX >= hit.x and mouseX <= hit.x + hit.w and mouseY >= hit.y and mouseY <= hit.y + hit.h then
				if hit.url and hit.url ~= "" then
					pcall(function() helpers.openURLSafe(hit.url) end)
				end
				clickHandled = true
			end
		end
		if not clickHandled and self.uiHits.sourceLink then
			local hit = self.uiHits.sourceLink
			if mouseX >= hit.x and mouseX <= hit.x + hit.w and mouseY >= hit.y and mouseY <= hit.y + hit.h then
				if hit.url and hit.url ~= "" then
					pcall(function() helpers.openURLSafe(hit.url) end)
				end
				clickHandled = true
			end
		end
		if not clickHandled then
			for _, hit in ipairs(self.uiHits.chips or {}) do
				if mouseX >= hit.x and mouseX <= hit.x + hit.w and mouseY >= hit.y and mouseY <= hit.y + hit.h then
					local entry = self:selectedEntry()
					if entry then
						self:setVariant(entry, hit.index)
					end
					clickHandled = true
					break
				end
			end
		end
		if not clickHandled then
			for _, hit in ipairs(self.uiHits.buttons or {}) do
				if mouseX >= hit.x and mouseX <= hit.x + hit.w and mouseY >= hit.y and mouseY <= hit.y + hit.h then
					if hit.id == 'openCustoms' then self:openCustomsFolder()
					elseif hit.id == 'import' then self:openImportDialog()
					elseif hit.id == 'create' then self:editLevel(nil, true)
					elseif hit.id == 'workshopPage' then self:openWorkshopPage()
					elseif hit.id == 'favorite' then self:toggleFavorite(self:selectedEntry())
					elseif hit.id == 'open' then self:openSelectedLevel()
					elseif hit.id == 'edit' then self:editLevel(self:selectedEntry(), false)
					end
					clickHandled = true
					break
				end
			end
		end
		-- wheel row click selects; clicking the selected row opens it
		if not clickHandled then
			local hit, item = self:wheelHitTest(mouseX, mouseY)
			if hit and item then
				local entry = item.entry
				if hit == 'star' and entry and not entry.locked then
					if self.selection ~= item.index then
						self:setWheelSelection(item.index, true)
					end
					self:toggleFavorite(entry)
				elseif entry then
					if item.index == self.selection then
						self:openSelectedLevel()
					else
						self:setWheelSelection(item.index, false)
					end
				end
				clickHandled = true
			end
		end
	end

	if clickHandled then
		return
	end

	-- keyboard navigation through the wheel
	if maininput:pressed('menu_up') then
		self:moveSelection(-1)
		holding = 'menu_up'
		direction = -1
		holdingTimer = holdingDurationBase
	elseif maininput:pressed('menu_down') then
		self:moveSelection(1)
		holding = 'menu_down'
		direction = 1
		holdingTimer = holdingDurationBase
	elseif holding then
		if maininput:down(holding) then
			if holdingTimer <= 0 then
				self:moveSelection(direction)
				holdingTimer = holdingDuration
				holdingDuration = math.max(holdingDuration * 0.8, 4)
			else
				holdingTimer = holdingTimer - (dt or 1)
			end
		else
			holding = nil
			holdingTimer = holdingDurationBase
			holdingDuration = holdingDurationBase
			direction = 0
		end
	end

	-- left/right cycles the variant on the selected row
	if maininput:pressed('menu_left') then
		local entry = self:selectedEntry()
		if entry then
			self:cycleVariant(entry, -1)
		end
	elseif maininput:pressed('menu_right') then
		local entry = self:selectedEntry()
		if entry then
			self:cycleVariant(entry, 1)
		end
	end

	if not self.searchFocused then
		if maininput:pressed('accept') then
			self:openSelectedLevel()
		elseif maininput:pressed('e') then
			local entry = self:selectedEntry()
			if entry and entry.source == "custom" and not entry.locked and not entry.invalid then
				self:editLevel(entry, false)
			end
		elseif maininput:pressed('f') then
			self:toggleFavorite(self:selectedEntry())
		elseif maininput:pressed('i') then
			self:openImportDialog()
		elseif maininput:pressed('c') then
			if self.allowEditor then
				self:editLevel(nil, true)
			end
		elseif maininput:pressed('q') then
			self:openSelectedLevel(true)
		end
	end

	if maininput:pressed('back') and not self.searchFocused then
		self:quitToMenu()
	end

end)

--------------------------------------------------------------------------------
-- draw
--------------------------------------------------------------------------------

-- draw top bar search, sort, refresh and action buttons
function st:drawHeader()
	self.uiHits = self.uiHits or {}
	self.uiHits.buttons = {}
	util.setCol(COL.header)
	love.graphics.rectangle("fill", 0, 0, 600, CONTENT_TOP)
	util.setCol(COL.borderSoft)
	love.graphics.rectangle("fill", 0, CONTENT_TOP - 1, 600, 1)

	-- search box (x=8..174)
	local searchActive = self.searchFocused
	util.setCol(COL.row)
	util.drawRoundRect("fill", 8, 4, 166, 20)
	util.setCol(searchActive and COL.text or COL.borderSoft)
	love.graphics.setLineWidth(1)
	util.drawRoundRect("line", 8, 4, 166, 20)
	love.graphics.setFont(fonts.mainUI)
	local searchText = self.searchQuery or ""
	local textY = math.floor(4 + (20 - util.lineAdvance(fonts.mainUI)) / 2 - 0.5)
	if searchText == "" then
		if not searchActive then
			util.setCol(COL.dim)
			love.graphics.print("Search [/]", 14, textY)
		end
	else
		util.setCol(COL.text)
		love.graphics.print(util.ellipsize(fonts.mainUI, searchText, 152), 14, textY)
	end
	if searchActive then
		local qw = math.min(fonts.mainUI:getWidth(searchText), 152)
		util.setCol(COL.text)
		love.graphics.rectangle("fill", 14 + qw + 1, math.floor(4 + (20 - 12) / 2 + 0.5), 1, 12)
	end

	-- sort button (x=180..280)
	local sortLabel = "Sort: " .. optionLabel(SORTS, self.settings.sort)
	sortLabel = util.ellipsize(fonts.mainUI, sortLabel, 90)
	UI.drawButton(sortLabel, 180, 4, 100, 20, false, mouseInRect(180, 4, 100, 20))

	-- refresh button (x=286..344)
	UI.drawButton("Refresh", 286, 4, 58, 20, false, mouseInRect(286, 4, 58, 20))

	-- library action buttons in the top bar
	local bx = 352
	local entry = self:selectedEntry()
	-- add a top bar action button
	-- params:
	--   id - option/filter/action id string
	--   label - value used by addTopBtn
	local function addTopBtn(id, label)
		local w = math.ceil(fonts.mainUI:getWidth(label)) + 10
		if bx + w > 592 then
			return
		end
		UI.drawButton(label, bx, 4, w, 20, false, mouseInRect(bx, 4, w, 20))
		table.insert(self.uiHits.buttons, { id = id, x = bx, y = 4, w = w, h = 20 })
		bx = bx + w + 4
	end
	if self.settings.source == "custom" or self.settings.source == "all" then
		addTopBtn('openCustoms', 'Folder')
		addTopBtn('import', 'Import')
		if self.allowEditor then
			addTopBtn('create', 'Create')
		end
	end
	if entry and not entry.locked and not entry.invalid and entry.source == "custom" and self.allowEditor then
		addTopBtn('edit', 'Edit')
	end
end

-- draw library filter tabs and status message
function st:drawFilterTabs()
	local y, h, x = 29, 17, 8
	self.uiHits.tabs = {}
	local counts = { all = 0, official = 0, custom = 0, workshop = 0, marathon = 0, favorites = 0 }
	for _, e in ipairs(self.entries or {}) do
		if counts[e.source] ~= nil then
			counts[e.source] = counts[e.source] + 1
		end
		if self.settings.favorites and self.settings.favorites[e.key] and not e.locked then
			counts.favorites = counts.favorites + 1
		end
	end
	counts.all = #(self.entries or {})
	love.graphics.setFont(fonts.mainUI)
	for _, opt in ipairs(FILTER_TABS) do
		local id = opt.id
		local label = opt.label .. " " .. tostring(counts[id] or 0)
		local w = fonts.mainUI:getWidth(label) + 12
		if x + w > 592 then
			break
		end
		local active = self.settings.source == id
		local hovered = mouseInRect(x, y, w, h)
		UI.drawButton(label, x, y, w, h, active, hovered)
		table.insert(self.uiHits.tabs, { id = id, x = x, y = y, w = w, h = h })
		x = x + w + 4
	end

	local statusText = nil
	if not self.scanDone then
		statusText = "Scanning library..."
	elseif self.statusMessage and (self.statusTimer or 0) > 0 then
		statusText = self.statusMessage
	end
	if statusText then
		local textY = math.floor(y + (h - util.lineAdvance(fonts.mainUI)) / 2 - 0.5)
		util.drawTextRight(fonts.mainUI, util.ellipsize(fonts.mainUI, statusText, 180), 592, textY, 1, self.scanDone and COL.text or COL.muted)
	end
end

-- get inner disc arc x position at a row center
-- params:
--   cy - center y position (or row center y for wheel arcs)
-- returns: x position
function st:wheelArcRight(cy)
	local dy = cy - self:contentCY()
	if math.abs(dy) < WHEEL_DISC_R then
		return WHEEL_DISC_CX - math.sqrt(WHEEL_DISC_R * WHEEL_DISC_R - dy * dy)
	end
	return WHEEL_DISC_CX
end

-- get outer circle left arc x position at a row center
-- params:
--   cy - center y position (or row center y for wheel arcs)
-- returns: x position
function st:wheelArcLeft(cy)
	local dy = cy - self:contentCY()
	if math.abs(dy) < WHEEL_OUTER_R then
		return WHEEL_OUTER_CX - math.sqrt(WHEEL_OUTER_R * WHEEL_OUTER_R - dy * dy)
	end
	return WHEEL_OUTER_CX
end

-- where every visible wheel row sits this frame (also used for mouse hit testing)
-- compute visible wheel row rects and positions
-- returns: item list
function st:getWheelLayout()
	local view = self.view or {}
	local sel = self.selection or 1
	local prev = self.wheelPrevSel
	local eased = self.wheelEased or sel
	local baseH = WHEEL_BASE_H
	local easeProgress = 1
	if prev and prev ~= sel then
		local denom = math.abs(sel - prev)
		if denom > 0 then
			easeProgress = helpers.clamp(math.abs(eased - prev) / denom, 0, 1)
		end
	end
	local cyCent = self:contentCY()
	local topY = self:contentTop()
	local yTop = cyCent - ((eased - 1) * baseH) - (baseH * WHEEL_SELECT_SCALE * 0.5)
	local items = {}
	local yTotal = 0
	for i, entry in ipairs(view) do
		local myHeight = baseH
		local selectProgress = 0
		if prev and prev ~= sel then
			if i == sel then
				myHeight = baseH * (1 + easeProgress * (WHEEL_SELECT_SCALE - 1))
				selectProgress = easeProgress
			elseif i == prev then
				myHeight = baseH * (WHEEL_SELECT_SCALE - easeProgress * (WHEEL_SELECT_SCALE - 1))
				selectProgress = 1 - easeProgress
			end
		elseif i == sel then
			myHeight = baseH * WHEEL_SELECT_SCALE
			selectProgress = 1
		end
		local cy = yTop + yTotal + myHeight * 0.5
		yTotal = yTotal + myHeight
		local y0, y1 = cy - myHeight * 0.5, cy + myHeight * 0.5
		if y1 >= topY - myHeight and y0 <= CONTENT_BOTTOM + myHeight then
			local x = WHEEL_ARC_BASE + math.sin(((cy - cyCent) / (30 * math.pi)) - (math.pi * 0.5)) * 30
			local arcRight = self:wheelArcRight(cy)
			local arcLeft = self:wheelArcLeft(cy)
			local dTxt = ""
			local v = self:currentVariant(entry)
			if entry.invalid then
				dTxt = "!"
			elseif entry.isMarathon then
				dTxt = tostring(#(entry.levels or {})) .. "s"
			else
				dTxt = difficultyText(entry, v)
			end
			local badgeW = dTxt ~= "" and math.max(22, fonts.mainUI:getWidth(dTxt) + 8) or 0
			local right = arcRight - 8
			local starX = right - 5
			local starY = cy
			local badgeX = starX - 11 - badgeW
			table.insert(items, {
				index = i, entry = entry,
				yTop = y0, yBot = y1, cy = cy, h = myHeight,
				x = x, arcLeft = arcLeft, arcRight = arcRight,
				selectProgress = selectProgress,
				dTxt = dTxt, badgeX = badgeX, badgeW = badgeW,
				badgeY = math.floor(cy - 7.5 + 0.5),
				starX = starX, starY = starY,
			})
		end
	end
	return items, sel, prev, eased
end

-- returns "row" or "star" to tell what part of the wheel is under the cursor
-- find wheel row or star under mouse
-- params:
--   mx - mouse x position
--   my - mouse y position
-- returns: hit kind, item
function st:wheelHitTest(mx, my)
	if self.viewMode ~= 'list' or self.optionsOpen then
		return nil, nil
	end
	if my < self:contentTop() or my > CONTENT_BOTTOM then
		return nil, nil
	end
	local items = self:getWheelLayout()
	for _, item in ipairs(items) do
		if my >= item.yTop and my <= item.yBot and mx >= item.arcLeft and mx <= item.arcRight then
			local entry = item.entry
			if entry and not entry.locked then
				local dx, dy = mx - item.starX, my - item.starY
				if dx * dx + dy * dy <= 81 then
					return 'star', item
				end
			end
			return 'row', item
		end
	end
	return nil, nil
end

-- library screen: crescent list on the left, art disc on the right
-- draw wheel library screen, optional disc/backdrop for transitions
-- params:
--   ox - horizontal draw offset
--   omitDisc - true to skip drawing the disc during transition
--   skipBackdrop - true when backdrop was already drawn
function st:drawWheelScreen(ox, omitDisc, skipBackdrop)
	ox = ox or 0
	local prevOX = DRAW_OX
	DRAW_OX = ox
	love.graphics.push()
	love.graphics.translate(ox, 0)
	if not skipBackdrop then
		UI.drawBackdrop(self)
	end
	if not self.wheelCanv then
		local okC, canv = pcall(love.graphics.newCanvas, project.res.x + TRANS_PAD, project.res.y)
		if okC and canv then
			self.wheelCanv = canv
		end
	end
	if not self.wheelCanv then
		love.graphics.pop()
		DRAW_OX = prevOX
		return
	end

	if #(self.view or {}) == 0 then
		local msg = self.scanDone and "No levels match your filters." or "Scanning library..."
		util.drawWrappedLimited(fonts.mainUI, msg, 0, self:contentTop() + self:contentH() / 2 - 6, 600, 1, 1, COL.muted, "center")
		love.graphics.pop()
		DRAW_OX = prevOX
		return
	end

	local items = self:getWheelLayout()
	local selected = self:visualEntry()
	local target = love.graphics.getCanvas()
	-- reset stencil/scissor and restore previous canvas
	local function restore()
		love.graphics.setStencilTest()
		love.graphics.setScissor()
		if target then
			love.graphics.setCanvas(target)
		else
			love.graphics.setCanvas()
		end
	end
	local pushedInner = false
	local ok = pcall(function()
		love.graphics.push()
		love.graphics.origin()
		pushedInner = true
		love.graphics.setCanvas({ self.wheelCanv, stencil = true })
		love.graphics.setScissor()
		love.graphics.clear(0, 0, 0, 0)
		love.graphics.stencil(function()
			love.graphics.circle("fill", WHEEL_OUTER_CX, self:contentCY(), WHEEL_OUTER_R)
		end, "replace", 1, true)
		love.graphics.stencil(function()
			love.graphics.circle("fill", WHEEL_DISC_CX, self:contentCY(), WHEEL_DISC_R)
		end, "replace", 2, true)
		love.graphics.setStencilTest("equal", 1)

		util.setCol(COL.panel)
		love.graphics.rectangle("fill", 0, 0, 600, 360)

		local hoveredIdx = nil
		local hit, hitItem = self:wheelHitTest(mouse.rx, mouse.ry)
		if hit and hitItem then
			hoveredIdx = hitItem.index
		end

		for _, item in ipairs(items) do
			local entry = item.entry
			local inv = item.selectProgress or 0
			if hoveredIdx == item.index and inv <= 0.5 then
				util.setCol(COL.rowHover, 0.45)
				love.graphics.rectangle("fill", 0, item.yTop, 600, item.h)
			end
			if inv > 0.01 then
				util.setCol(COL.text, inv)
				love.graphics.rectangle("fill", 0, item.yTop, 600, item.h)
			end
			local fg = inv > 0.5 and COL.bg or COL.text
			local fgMuted = inv > 0.5 and COL.bg or COL.muted
			local fgDim = inv > 0.5 and COL.bg or COL.dim
			love.graphics.setLineWidth(1.5 + inv * 1.5)
			util.setCol(COL.text, 0.95)
			love.graphics.line(0, item.yTop, 600, item.yTop)
			love.graphics.line(0, item.yBot, 600, item.yBot)
			local tx = item.x + 10
			if entry.locked then
				drawLockIcon(item.x + 18, item.cy, 1, fgDim, inv > 0.5 and COL.text or COL.panel)
				love.graphics.setFont(fonts.mainUI)
				util.setCol(fgDim)
				love.graphics.print("LOCKED", item.x + 34, math.floor(item.cy - util.lineAdvance(fonts.mainUI) / 2 - 0.5))
			else
				local textRight = item.arcRight - 8
				if item.dTxt ~= "" then
					local curVar = self:currentVariant(entry)
					local isMax = not entry.invalid and curVar and type(curVar.difficulty) == "number" and curVar.difficulty > 14
					local bx, by, bw = item.badgeX, item.badgeY, item.badgeW
					if isMax then
						local f1 = burningColor(self.animTime, 0)
						local f2 = burningColor(self.animTime, 2.2)
						util.setCol(f1, 0.26)
						util.drawRoundRect("fill", bx, by, bw, 15)
						util.setCol(f1)
						love.graphics.setLineWidth(1)
						util.drawRoundRect("line", bx, by, bw, 15)
						util.drawTextCentered(fonts.mainUI, item.dTxt, bx + bw / 2, by + math.floor((15 - util.lineAdvance(fonts.mainUI)) / 2 - 0.5), 1, f2)
						drawBurnEmbers(bx, by, bw, self.animTime)
					else
						local dc = entry.invalid and fg or difficultyColor(entry, curVar)
						if inv > 0.5 then
							dc = fg
						end
						util.setCol(dc, inv > 0.5 and 0.22 or 0.24)
						util.drawRoundRect("fill", bx, by, bw, 15)
						util.setCol(dc)
						love.graphics.setLineWidth(1)
						util.drawRoundRect("line", bx, by, bw, 15)
						util.drawTextCentered(fonts.mainUI, item.dTxt, bx + bw / 2, by + math.floor((15 - util.lineAdvance(fonts.mainUI)) / 2 - 0.5), 1, dc)
					end
					textRight = bx - 6
				end
				local fav = self.settings.favorites and self.settings.favorites[entry.key] == true
				local starImg = fav and sprites.star_filled or sprites.star_empty
				local sw, sh = starImg:getDimensions()
				love.graphics.setColor(1, 1, 1, 1)
				love.graphics.draw(starImg, math.floor(item.starX - sw / 2), math.floor(item.starY - sh / 2))
				local availW = math.max(24, textRight - tx)
				local rawTitle = entry.nameRaw or entry.name or "Unknown"
				local plainTitle = entry.name or rtfPlainText(rawTitle)
				local titleW = fonts.digitalDisco:getWidth(plainTitle) * 2
				local titleDx = 0
				if titleW > availW and item.index == (self.selection or 1) then
					local span = titleW - availW + 26
					local cycle = span + 60
					local phase = ((self.animTime or 0) * 0.5) % cycle
					if phase > span then
						titleDx = -span
					else
						titleDx = -phase
					end
				end
				local scX = math.max(0, tx)
				local scY = math.max(0, math.floor(item.cy - 24))
				local scW = math.min(600, tx + availW - scX)
				local scH = math.min(360, math.floor(item.cy + 20)) - scY
				if scW > 0 and scH > 0 then
					love.graphics.setScissor(scX, scY, scW, scH)
					local drewTitle = pcall(function()
						rtf:drawRich({
							text = rawTitle,
							x = tx + titleDx,
							y = item.cy - 23,
							font = fonts.digitalDisco,
							xscale = 2,
							yscale = 2,
							colour = { fg[1], fg[2], fg[3], 1 },
							wrapLen = -1,
							justification = 'left',
							bannedTags = RTF_BANNED_TITLE,
							restrictedFonts = RTF_RESTRICTED_FONTS,
						})
					end)
					if not drewTitle then
						love.graphics.setFont(fonts.digitalDisco)
						util.setCol(fg)
						love.graphics.print(util.ellipsize(fonts.digitalDisco, plainTitle, availW / 2), tx + titleDx, item.cy - 23, 0, 2, 2)
					end
					love.graphics.setScissor(scX, scY, scW, scH)
					local rawArtist = entry.artistRaw or entry.artist or ""
					local plainArtist = entry.artist or rtfPlainText(rawArtist)
					local drewArtist = false
					if rawArtist ~= "" then
						drewArtist = pcall(function()
							rtf:drawRich({
								text = rawArtist,
								x = tx,
								y = item.cy + 5,
								font = fonts.digitalDisco,
								xscale = 1,
								yscale = 1,
								colour = { fgMuted[1], fgMuted[2], fgMuted[3], 1 },
								wrapLen = -1,
								justification = 'left',
							})
						end)
					end
					if not drewArtist then
						love.graphics.setFont(fonts.mainUI)
						util.setCol(fgMuted)
						love.graphics.print(util.ellipsize(fonts.mainUI, plainArtist, availW), tx, math.floor(item.cy + 8))
					end
					love.graphics.setScissor()
				end
			end
		end

		love.graphics.setStencilTest("equal", 2)
		if not omitDisc then
			util.setCol(COL.panel)
			love.graphics.rectangle("fill", 0, 0, 600 + TRANS_PAD, 360)
			local discDrawn = false
			if selected and not selected.locked and self.detailImage then
				local okDim, iw, ih = pcall(function() return self.detailImage:getDimensions() end)
				if okDim and iw and ih and iw > 0 and ih > 0 then
					local diam = WHEEL_DISC_R * 2
					local sc = math.max(diam / iw, diam / ih)
					local dw, dh = iw * sc, ih * sc
					local dx, dy = WHEEL_DISC_CX - dw / 2, self:contentCY() - dh / 2
					-- draw art image with current scale/position
					local function drawArt()
						love.graphics.setColor(1, 1, 1, 1)
						love.graphics.draw(self.detailImage, dx, dy, 0, sc, sc)
					end
					local palOk = pcall(function()
						shuv.drawWithPalette(drawArt, selected.bgPalette, false)
					end)
					if not palOk then
						drawArt()
					end
					discDrawn = true
				end
			end
			if not discDrawn then
				local cx, cy = WHEEL_DISC_CX, self:contentCY()
				UI.drawEmptyThumbRings(cx, cy)
				if selected and selected.locked then
					drawLockIcon(cx, cy, 3, COL.muted, COL.panel)
				end
			end
		end
		love.graphics.setStencilTest()
		pcall(function() love.graphics.setShader() end)
		if not omitDisc then
			UI.drawDiscRings(WHEEL_DISC_CX, self:contentCY(), WHEEL_DISC_R)
		end
		util.setCol(COL.border, 0.85)
		love.graphics.circle("line", WHEEL_OUTER_CX, self:contentCY(), WHEEL_OUTER_R)
		love.graphics.setLineWidth(1)
		restore()
		love.graphics.pop()
		pushedInner = false
		return true
	end)
	if pushedInner then
		pcall(function() love.graphics.pop() end)
	end
	if not ok then
		restore()
	end
	pcall(function() love.graphics.setShader() end)
	if not ok then
		love.graphics.pop()
		DRAW_OX = prevOX
		return
	end
	love.graphics.setScissor(0, self:contentTop(), 600 + TRANS_PAD * 2, self:contentH())
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.draw(self.wheelCanv, 0, 0)
	love.graphics.setScissor()
	love.graphics.pop()
	DRAW_OX = prevOX
	love.graphics.setColor(1, 1, 1, 1)
end

local DESCRIPTION_WRAP = 230
local DESCRIPTION_SIDE_PAD = 18

-- draw white description paper with wrapped RTF text
-- params:
--   entry - selected level entry
--   px - panel x position
--   py - panel y position
--   pw - panel width
--   ph - panel height
function st:drawDescriptionPaper(entry, px, py, pw, ph)
	love.graphics.setColor(1, 1, 1, 1)
	util.drawRoundRect("fill", px, py, pw, ph)
	love.graphics.setColor(0, 0, 0, 0.70)
	love.graphics.setLineWidth(1)
	util.drawRoundRect("line", px, py, pw, ph)
	local raw = entry.descriptionRaw
	if raw == nil or raw == "" then
		raw = entry.description or entry.invalidReason or ""
	end
	local maxTextW = math.max(120, pw - DESCRIPTION_SIDE_PAD * 2)
	local wrapW = math.min(DESCRIPTION_WRAP, maxTextW)
	local textX = px + math.floor((pw - wrapW) / 2)
	local textY = py + 12
	if raw == "" then
		util.drawWrappedPlain(fonts.digitalDisco, "No description.", textX, textY, wrapW, ph - 24, { 0, 0, 0, 1 }, "left")
		return
	end
	setLogicalScissor(px + 4, py + 4, pw - 8, ph - 8)
	local ok = pcall(function()
		love.graphics.setFont(fonts.digitalDisco)
		rtf:drawRich(raw, textX, textY, fonts.digitalDisco, 1, 1, { 0, 0, 0, 1 }, wrapW)
	end)
	if not ok then
		util.drawWrappedPlain(fonts.digitalDisco, util.limitText(entry.description or raw, 420), textX, textY, wrapW, ph - 24, { 0, 0, 0, 1 }, "left")
	end
	setLogicalScissor()
end

-- big palette-correct art disc used on the selected level screen
-- render circular art disc for selected level screen
-- params:
--   entry - selected level entry
-- returns: boolean
function st:renderSelectedDisc(entry)
	if not self.selDiscCanv then
		local okC, canv = pcall(love.graphics.newCanvas, 300 + TRANS_PAD, 360)
		if not okC or not canv then
			return false
		end
		self.selDiscCanv = canv
	end
	local localCX, localCY = SEL_DISC_CX + TRANS_PAD, self:contentCY()
	local target = love.graphics.getCanvas()
	-- reset stencil/scissor and restore previous canvas
	local function restore()
		love.graphics.setStencilTest()
		love.graphics.setScissor()
		if target then
			love.graphics.setCanvas(target)
		else
			love.graphics.setCanvas()
		end
	end
	local pushedInner = false
	local ok, _ = pcall(function()
		love.graphics.push()
		love.graphics.origin()
		pushedInner = true
		love.graphics.setCanvas({ self.selDiscCanv, stencil = true })
		love.graphics.setScissor()
		love.graphics.clear(0, 0, 0, 0)
		love.graphics.stencil(function()
			love.graphics.circle("fill", localCX, localCY, SEL_DISC_R)
		end, "replace", 1, true)
		love.graphics.setStencilTest("equal", 1)
		util.setCol(COL.panel)
		love.graphics.rectangle("fill", 0, 0, 300 + TRANS_PAD, 360)
		local drew = false
		if entry and not entry.locked and self.detailImage then
			local okDim, iw, ih = pcall(function() return self.detailImage:getDimensions() end)
			if okDim and iw and ih and iw > 0 and ih > 0 then
				local diam = SEL_DISC_R * 2
				local sc = math.max(diam / iw, diam / ih)
				local dw, dh = iw * sc, ih * sc
				local dx, dy = localCX - dw / 2, localCY - dh / 2
				-- draw art image with current scale/position
				local function drawArt()
					love.graphics.setColor(1, 1, 1, 1)
					love.graphics.draw(self.detailImage, dx, dy, 0, sc, sc)
				end
				local palOk = pcall(function()
					shuv.drawWithPalette(drawArt, entry.bgPalette, false)
				end)
				if not palOk then
					drawArt()
				end
				drew = true
			end
		end
		if not drew then
			UI.drawEmptyThumbRings(localCX, localCY)
		end
		restore()
		love.graphics.pop()
		pushedInner = false
		return true
	end)
	if pushedInner then
		pcall(function() love.graphics.pop() end)
	end
	if not ok then
		restore()
	end
	pcall(function() love.graphics.setShader() end)
	return ok
end

-- selected level screen: art disc on the left, title/buttons/description on the right
-- draw selected level screen with disc and info column
-- params:
--   ox - horizontal draw offset
--   omitDisc - true to skip drawing the disc during transition
--   skipBackdrop - true when backdrop was already drawn
function st:drawLevelScreen(ox, omitDisc, skipBackdrop)
	ox = ox or 0
	local prevOX = DRAW_OX
	DRAW_OX = ox
	love.graphics.push()
	love.graphics.translate(ox, 0)
	if not skipBackdrop then
		UI.drawBackdrop(self)
	end
	local entry = self:selectedEntry()
	local discReady = false
	if not omitDisc then
		discReady = self:renderSelectedDisc(entry)
	end
	love.graphics.setScissor(0, self:contentTop(), 600 + TRANS_PAD * 2, self:contentH())
	if not omitDisc then
		if discReady then
			love.graphics.setColor(1, 1, 1, 1)
			love.graphics.draw(self.selDiscCanv, -TRANS_PAD, 0)
		end
		UI.drawDiscRings(SEL_DISC_CX, self:contentCY(), SEL_DISC_R)
	end
	self.levelHits = { buttons = {}, chips = {}, back = nil, link = nil, sourceLink = nil }
	if not entry then
		local scanLabel = self.scanDone and "No levels match your filters." or "Scanning library..."
		util.drawWrappedLimited(fonts.mainUI, scanLabel, SEL_CX, self:contentTop() + 120, SEL_CW, 1, 1, COL.muted, "center")
		setLogicalScissor()
		love.graphics.pop()
		DRAW_OX = prevOX
		return
	end
	local cx, cw = SEL_CX, SEL_CW
	local y = self:contentTop() + 8
	local titleRaw = entry.nameRaw or entry.name or "Unknown"
	local titleLineH = util.lineAdvance(fonts.digitalDisco, 2) * 1.02
	local titleLines = 1
	local okCount, count = pcall(function() return rtf:getLineCount(titleRaw, cw / 2, fonts.digitalDisco) end)
	if okCount and type(count) == "number" then
		titleLines = math.max(1, math.min(2, count))
	else
		titleLines = math.max(1, math.min(2, #util.wrappedLines(fonts.digitalDisco, entry.name or titleRaw, cw / 2)))
	end
	local titleH = math.ceil(titleLineH * titleLines) + 2
	setLogicalScissor(cx, y, cw, titleH)
	local drewTitle = pcall(function()
		rtf:drawRich({
			text = titleRaw,
			x = cx,
			y = y,
			font = fonts.digitalDisco,
			xscale = 2,
			yscale = 2,
			colour = { COL.text[1], COL.text[2], COL.text[3], 1 },
			wrapLen = cw,
			justification = 'left',
			bannedTags = RTF_BANNED_TITLE,
			restrictedFonts = RTF_RESTRICTED_FONTS,
		})
	end)
	setLogicalScissor(0, self:contentTop(), 600, self:contentH())
	if not drewTitle then
		util.drawWrappedLimited(fonts.digitalDisco, entry.name or titleRaw, cx, y, cw, 2, 2, COL.text)
	end
	y = y + titleLineH * titleLines + 2

	love.graphics.setFont(fonts.mainUI)
	local artistText = util.ellipsize(fonts.mainUI, entry.artist or "", cw)
	util.setCol(entry.artistLink ~= "" and COL.text or COL.muted)
	love.graphics.print(artistText, cx, y)
	if entry.artistLink ~= "" then
		self.levelHits.link = { x = cx, y = y, w = fonts.mainUI:getWidth(artistText), h = 12, url = entry.artistLink }
	end
	y = y + util.lineAdvance(fonts.mainUI) + 1

	local metaParts = {}
	table.insert(metaParts, util.sourceLabel(entry.source))
	local charter = self:displayCharter(entry)
	if charter ~= "" then
		table.insert(metaParts, "Charter: " .. charter)
	end
	if entry.bpm and entry.bpm ~= "" and entry.bpm ~= "???" then
		table.insert(metaParts, tostring(entry.bpm))
	end
	if entry.isMarathon then
		table.insert(metaParts, tostring(#(entry.levels or {})) .. " songs")
	end
	util.setCol(COL.muted)
	love.graphics.print(util.ellipsize(fonts.mainUI, table.concat(metaParts, "   "), cw), cx, y)
	y = y + 12

	if entry.sourceName ~= "" and entry.sourceName ~= "beatblock" and entry.collabInfo then
		local info = entry.collabInfo
		local text = "Source: " .. util.sourceLabel(entry.sourceName)
		if info[2] ~= "" then
			text = text .. " (link)"
		end
		util.setCol(info[2] ~= "" and COL.text or COL.muted)
		local shown = util.ellipsize(fonts.mainUI, text, cw)
		love.graphics.print(shown, cx, y)
		if info[2] ~= "" then
			self.levelHits.sourceLink = { x = cx, y = y, w = fonts.mainUI:getWidth(shown), h = 12, url = info[2] }
		end
		y = y + 12
	end

	if entry.lightWarning or entry.lyricsWarning then
		local wx = cx
		-- draw a warning label pill and advance cursor
		-- params:
		--   text - text string to draw or process
		local function warningPill(text)
			local w = fonts.mainUI:getWidth(text) + 8
			util.setCol(COL.text)
			util.drawRoundRect("fill", wx, y, w, 14)
			love.graphics.setFont(fonts.mainUI)
			util.setCol(COL.bg)
			love.graphics.print(text, wx + 4, y + math.floor((14 - util.lineAdvance(fonts.mainUI)) / 2 - 0.5))
			wx = wx + w + 4
		end
		if entry.lightWarning then
			warningPill(util.safeLocGet('seizureWarning'))
		end
		if entry.lyricsWarning then
			warningPill(util.safeLocGet('explicitLyrics'))
		end
		y = y + 17
	end

	y = y + 2
	local actions = self:getLevelActions(entry)
	local actionCount = #actions
	local actionGap = 4
	local actionH = 22
	local btnW = math.floor((cw - (actionCount - 1) * actionGap) / math.max(1, actionCount))
	for i, action in ipairs(actions) do
		local bx = cx + (i - 1) * (btnW + actionGap)
		local active = (i == self.levelActionIndex)
		local hovered = mouseInRect(bx, y, btnW, actionH)
		UI.drawButton(action.label, bx, y, btnW, actionH, active, hovered)
		table.insert(self.levelHits.buttons, { x = bx, y = y, w = btnW, h = actionH })
	end
	y = y + actionH + 5

	local variants = entry.variants or {}
	if #variants > 1 then
		local chipX, rowY = cx, y
		local rows = 0
		for idx, v in ipairs(variants) do
			local label = variantLabel(entry, v)
			love.graphics.setFont(fonts.mainUI)
			local w = math.min(cw, fonts.mainUI:getWidth(label) + 12)
			if chipX + w > cx + cw and chipX > cx then
				chipX = cx
				rowY = rowY + 20
				rows = rows + 1
				if rows >= 2 then
					break
				end
			end
			local active = (idx == entry.variantIndex)
			local hovered = mouseInRect(chipX, rowY, w, 17)
			local isMaxVar = type(v.difficulty) == "number" and v.difficulty > 14
			UI.drawVariantChip(self, label, chipX, rowY, w, 17, active, hovered, difficultyColor(entry, v), isMaxVar)
			table.insert(self.levelHits.chips, { x = chipX, y = rowY, w = w, h = 17, index = idx })
			chipX = chipX + w + 5
		end
		y = rowY + 20
	end

	local v = self:currentVariant(entry)
	if entry.isMarathon or entry.legacy or v then
		local scoreY = y
		local rank = entry.rank or "none"
		local iconKey = rank
		if rank == "perfectnone" and not entry.gotShinyPRank then
			iconKey = "almostperfectnone"
		end
		local drewIcon = false
		local iconW, iconH = 0, 0
		local img = sprites.songselect.grades[iconKey]
		if img and rank ~= "none" then
			local okD, iw, ih = pcall(function() return img:getDimensions() end)
			if okD and iw and ih and iw > 0 and ih > 0 then
				love.graphics.setColor(1, 1, 1, 1)
				love.graphics.draw(img, math.floor(cx), math.floor(scoreY), 0, 1, 1)
				drewIcon = true
				iconW, iconH = iw, ih
			end
		end
		local sx = drewIcon and (cx + iconW + 6) or cx
		love.graphics.setFont(fonts.mainUI)
		if entry.played then
			local textY = scoreY + 2
			if drewIcon then
				textY = scoreY + math.max(2, math.floor((iconH - 22) / 2) + 2)
			end
			util.setCol(COL.text)
			love.graphics.print("Best " .. tostring(entry.pctGrade) .. "%", sx, textY)
			util.setCol(COL.muted)
			love.graphics.print("Misses " .. tostring(entry.misses) .. "   Barelies " .. tostring(entry.barelies), sx, textY + 12)
			scoreY = scoreY + math.max(iconH + 3, 20)
		else
			util.setCol(COL.dim)
			love.graphics.print(util.safeLocGet('unplayed'), sx, scoreY + 4)
			scoreY = scoreY + 18
		end
		if entry.songNameRaw == "gone fishin'" and v and (v.name == "Ocean" or v.name == "Special") then
			util.setCol(COL.muted)
			local fstr = util.safeLocGet('fishingEnergy', { string.format("%.3f", savedata.fishing.fishingPower or 0), 5 })
			love.graphics.print(util.ellipsize(fonts.mainUI, fstr, cw), cx, scoreY)
			scoreY = scoreY + 11
			love.graphics.print(util.ellipsize(fonts.mainUI, self.fishStr or "", cw), cx, scoreY)
			scoreY = scoreY + 11
		elseif entry.songNameRaw == "Through the Static" and v and v.name == "Special" then
			if savedata.ttsSpecial.highestClearedDifficulty > -1 then
				util.setCol(COL.muted)
				local t1 = util.safeLocGet('ttsHealth', { tostring(savedata.ttsSpecial.clearHealth or 0), tostring(savedata.ttsSpecial.clearHealthMax or 0) })
				local t2 = util.safeLocGet('ttsMaxDifficultyCleared', { self.mineDiffName or 'Unknown' })
				love.graphics.print(util.ellipsize(fonts.mainUI, t1, cw), cx, scoreY)
				scoreY = scoreY + 11
				love.graphics.print(util.ellipsize(fonts.mainUI, t2, cw), cx, scoreY)
				scoreY = scoreY + 11
			end
		end
		y = scoreY
	end

	local paperY = y + 2
	local paperH = (CONTENT_BOTTOM - 8) - paperY
	if paperH >= 28 then
		self:drawDescriptionPaper(entry, cx, paperY, cw, paperH)
	end
	setLogicalScissor()
	love.graphics.setColor(1, 1, 1, 1)
	if self.optionsOpen then
		self:drawOptionsOverlay()
	end
	love.graphics.pop()
	DRAW_OX = prevOX
end

-- options panel shown inside the right column of the selected level screen
-- draw options panel over right column
function st:drawOptionsOverlay()
	love.graphics.setColor(0, 0, 0, 0.35)
	util.drawRoundRect("fill", DETAIL_X, self:contentTop() + 2, DETAIL_W, self:contentH() - 4)
	local layout = self:getOptionsLayout()
	local px, py, pw, ph = layout.px, layout.py, layout.pw, layout.ph
	util.setCol(COL.panel)
	util.drawRoundRect("fill", px, py, pw, ph)
	util.setCol(COL.border)
	love.graphics.setLineWidth(1)
	util.drawRoundRect("line", px, py, pw, ph)
	util.drawTextCentered(fonts.digitalDisco, util.safeLocGet('optionsMenuHeader'), px + pw / 2, layout.titleY, 2, COL.text)

	local defs = layout.defs
	for i, def in ipairs(defs) do
		local ry = layout.rowStartY + (i - 1) * layout.rowH
		local rx = px + 8
		local rw = pw - 16
		local rh = layout.rowH - 2
		local selected = (i == self.optionsSelection)
		local hovered = mouseInRect(rx, ry, rw, rh)
		local inverted = selected or hovered
		if inverted then
			util.setCol(COL.text)
			util.drawRoundRect("fill", rx, ry, rw, rh)
		end
		local fg = inverted and COL.bg or COL.text
		love.graphics.setFont(fonts.mainUI)
		local text = util.ellipsize(fonts.mainUI, def.label or "", rw - 36)
		util.drawTextCentered(fonts.mainUI, text, px + pw / 2, math.floor(ry + (rh - util.lineAdvance(fonts.mainUI)) / 2 - 0.5), 1, fg)
		if def.kind ~= 'action' then
			util.setCol(fg)
			local ay = math.floor(ry + (rh - util.lineAdvance(fonts.mainUI)) / 2 - 0.5)
			love.graphics.print("<", rx + 6, ay)
			love.graphics.print(">", rx + rw - 14, ay)
		end
	end
	util.drawTextCentered(fonts.mainUI, "Up/Down select  Left/Right change  Esc close", px + pw / 2, layout.footerY, 1, COL.dim)
end

-- one disc that travels from the wheel position to the level screen position during the swipe
-- render moving disc used during swipe transition
-- params:
--   pan - transition progress from 0 to 1
-- returns: boolean
function st:renderTransitionDisc(pan)
	local entry = self:selectedEntry()
	if not self.transDiscCanv then
		local okC, canv = pcall(love.graphics.newCanvas, project.res.x, 360)
		if not okC or not canv then
			return false
		end
		self.transDiscCanv = canv
	end
	local cx = WHEEL_DISC_CX + (SEL_DISC_CX - WHEEL_DISC_CX) * pan
	local cy = self:contentCY()
	local r = WHEEL_DISC_R + (SEL_DISC_R - WHEEL_DISC_R) * pan
	local target = love.graphics.getCanvas()
	-- reset stencil/scissor and restore previous canvas
	local function restore()
		love.graphics.setStencilTest()
		love.graphics.setScissor()
		if target then
			love.graphics.setCanvas(target)
		else
			love.graphics.setCanvas()
		end
	end
	local ok = pcall(function()
		love.graphics.setCanvas({ self.transDiscCanv, stencil = true })
		love.graphics.setScissor()
		love.graphics.clear(0, 0, 0, 0)
		love.graphics.stencil(function()
			love.graphics.circle("fill", cx, cy, r)
		end, "replace", 1, true)
		love.graphics.setStencilTest("equal", 1)
		util.setCol(COL.panel)
		love.graphics.rectangle("fill", 0, 0, 600, 360)
		local drew = false
		if entry and not entry.locked and self.detailImage then
			local okDim, iw, ih = pcall(function() return self.detailImage:getDimensions() end)
			if okDim and iw and ih and iw > 0 and ih > 0 then
				local diam = r * 2
				local sc = math.max(diam / iw, diam / ih)
				local dw, dh = iw * sc, ih * sc
				local dx, dy = cx - dw / 2, cy - dh / 2
				-- draw art image with current scale/position
				local function drawArt()
					love.graphics.setColor(1, 1, 1, 1)
					love.graphics.draw(self.detailImage, dx, dy, 0, sc, sc)
				end
				local palOk = pcall(function()
					shuv.drawWithPalette(drawArt, entry.bgPalette, false)
				end)
				if not palOk then
					drawArt()
				end
				drew = true
			end
		end
		if not drew then
			UI.drawEmptyThumbRings(cx, cy)
			if entry and entry.locked then
				drawLockIcon(cx, cy, 3, COL.muted, COL.panel)
			end
		end
		love.graphics.setStencilTest()
		pcall(function() love.graphics.setShader() end)
		UI.drawDiscRings(cx, cy, r)
		restore()
		return true
	end)
	if not ok then
		restore()
	end
	pcall(function() love.graphics.setShader() end)
	return ok
end

-- cranky sits on top of the art disc and makes a > < face when hovered
-- draw cranky on disc, changing face when hovered
-- params:
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   entry - selected level entry, nil hides cranky
function st:drawCrankyAt(x, y, entry)
	if not self.p or not entry or entry.hideCranky then
		return
	end
	self.p.x = x
	self.p.y = y
	local dx, dy = mouse.rx - x, mouse.ry - y
	local hovered = dx * dx + dy * dy <= 40 * 40
	if hovered then
		self.p.forceSprite = '><'
	elseif self.p.forceSprite == '><' then
		self.p.forceSprite = ''
	end
	pcall(function() self.p:draw() end)
end

st:setBgDraw(function(self)
	local pan = self.panX or 0
	if pan <= 0.001 then
		self:drawWheelScreen()
		self:drawCrankyAt(450, self:contentCY(), self:visualEntry())
		self:drawHeader()
		self:drawFilterTabs()
	elseif pan >= 0.999 then
		self:drawLevelScreen()
		self:drawCrankyAt(150, self:contentCY(), self:selectedEntry())
	else
		-- swipe frame: slide wheel + info layers, move the disc and header separately
		UI.drawBackdrop(self)
		self:drawWheelScreen(-pan * SWIPE_W, true, true)
		self:drawLevelScreen((1 - pan) * SWIPE_W, true, true)
		local discReady = self:renderTransitionDisc(pan)
		if discReady then
			love.graphics.setColor(1, 1, 1, 1)
			love.graphics.setScissor(0, self:contentTop(), 600, self:contentH())
			love.graphics.draw(self.transDiscCanv, 0, 0)
			self:drawCrankyAt(450 - 300 * pan, self:contentCY(), self:selectedEntry())
			love.graphics.setScissor()
		else
			self:drawCrankyAt(450 - 300 * pan, self:contentCY(), self:selectedEntry())
		end
		love.graphics.setScissor(0, 0, 600, CONTENT_TOP)
		love.graphics.push()
		love.graphics.translate(0, -pan * CONTENT_TOP)
		self:drawHeader()
		self:drawFilterTabs()
		love.graphics.pop()
		love.graphics.setScissor()
	end
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.setScissor()
end)

st:setFgDraw(function(self)
end)

return st
