local st = Gamestate:new('Replays')

local Replay = _G.BeatblockReplay

local util
local library

local function refresh(self)
	self.items = library.list()

	if #self.items == 0 then
		self.selected = nil
	elseif not self.selected or self.selected > #self.items then
		self.selected = 1
	elseif self.selected < 1 then
		self.selected = 1
	end
end

local function notify(self, text)
	self.message = text
	self.messageTimer = 4
end

-- Menu:init starts the track only when it creates the manager; the manager is
-- carried across states, so restart it after anything stops it.
local function resumeMenuMusic(manager)
	if not manager then
		return
	end

	local track = manager.music
	if track and track.source and not track.source:isPlaying() then
		manager:play()
	end
end

local function isRegistered(entity)
	if not entity then
		return false
	end
	for _, other in ipairs(entities) do
		if other == entity then
			return true
		end
	end
	return false
end

local function backToMenu(self)
	cs = bs.load('Menu')
	if self.menuMusicManager then
		cs.menuMusicManager = self.menuMusicManager
	end
	-- Only hand back a background that is still registered. A deleted entity is
	-- never drawn, and Menu reuses whatever it is given.
	if isRegistered(self.bg) then
		cs.bg = self.bg
	end
	cs:init()

	resumeMenuMusic(cs.menuMusicManager)
end

local function even(value)
	value = math.floor(tonumber(value) or 0)
	if value < 16 then
		value = 16
	end
	if value > 7680 then
		value = 7680
	end
	return math.floor(value / 2) * 2
end

local function buildSettings(self)
	local ui = Replay.exportui
	local values = self.exportValues
	local preset = ui.presets[values.preset + 1] or ui.presets[1]

	local outWidth, outHeight, band
	if preset.custom then
		outWidth = even(values.customWidth)
		outHeight = even(values.customHeight)
	else
		outWidth, outHeight, band = preset.width, preset.height, preset.band
	end

	return {
		outWidth = outWidth,
		outHeight = outHeight,
		band = band,
		targetFps = ui.targetFpsValues[values.targetFps + 1] or 60,
		samples = ui.samples(values),
		encoder = values.encoder,
		rateControl = ui.rateControlValues[values.rateControl + 1] or "quality",
		quality = ui.qualityValues[values.quality + 1] or 18,
		bitrateMbps = ui.bitrateValues[values.bitrate + 1] or 10,
		audioBitrate = ui.audioBitrateValues[values.audioBitrate + 1] or 320,
		resultsSeconds = ui.resultsValues[values.results + 1] or 8,
		hitSounds = values.hitSounds ~= false,
		chartSounds = values.chartSounds ~= false,
		cursor = (values.cursor or 1) == 1,
		cursorScale = ui.cursorSizeValues[(values.cursorSize or 0) + 1] or 1,
	}
end

-- A saved index can outlive the list it points into when the options change
-- between versions, and an out-of-range value would crash the dialog.
local function validIndex(value, count, fallback)
	value = tonumber(value)
	if not value or value < 0 or value >= count or value % 1 ~= 0 then
		return fallback
	end
	return value
end

local function startExport(self)
	if not Replay.ffmpegPath then
		notify(self, "ffmpeg was not found on PATH")
		return false
	end

	Replay.export.pending = { settings = buildSettings(self) }

	pcall(dpf.saveJson, Replay.path .. "/config.json", Replay.config)

	local ok, err = Replay.playback.launch(self.exportItem, self.menuMusicManager, self.bg)
	if not ok then
		Replay.export.pending = nil
		notify(self, err or "could not start export")
	end

	return ok
end

local function apply(self)
	local action = self.pendingAction
	self.pendingAction = nil
	if not action then
		return false
	end

	if action.kind == "back" then
		backToMenu(self)
		return true
	end

	if action.kind == "exportStart" then
		return startExport(self)
	end

	local item = self.items[self.selected]
	if not item then
		return false
	end

	if action.kind == "play" then
		local ok, err = Replay.playback.launch(item, self.menuMusicManager, self.bg)
		if ok then
			return true
		end
		notify(self, err or "could not start playback")
	elseif action.kind == "delete" then
		library.remove(item.file)
		refresh(self)
		notify(self, "deleted " .. item.file)
	end

	return false
end

local function row(self, index, item, width)
	local header = item.header or {}

	local title = header.song or item.file
	if header.variant then
		title = title .. "  [" .. tostring(header.variant) .. "]"
	end

	local right = util.formatDate(header.date) .. "   " .. util.formatDuration(header.duration)
	local pct = header.score and header.score.pct
	if pct then
		right = right .. string.format("   %.1f%%", pct)
	end

	local selected = index == self.selected
	if selected then
		imgui.PushStyleColor_Vec4(imgui.ImGuiCol_ChildBg, imgui.ImVec4_Float(0.82, 0.82, 0.82, 1.00))
	end

	-- Two text lines plus the child's 8 px vertical padding and border. A height
	-- of 40 clipped the text and gave every row its own scrollbar.
	imgui.BeginChild_Str("replay_row_" .. index, imgui.ImVec2_Float(width, 58), 1)

	if imgui.IsWindowHovered() and imgui.IsMouseClicked(0) then
		self.selected = index
	end

	imgui.Text(title)
	imgui.Text(right)

	imgui.EndChild()

	if selected then
		imgui.PopStyleColor(1)
	end
end

local function detail(label, value)
	imgui.Text(label)
	imgui.SameLine(150)
	imgui.Text(value)
end

local function info(self, item)
	local header = item.header or {}
	local score = header.score or {}

	imgui.PushFont(nil, imgui.GetFontSize() * 2)
	imgui.TextWrapped(header.song or item.file)
	imgui.PopFont()

	if header.variant then
		detail("Variant", tostring(header.variant))
	end
	if header.difficulty then
		detail("Difficulty", tostring(header.difficulty))
	end
	detail("Played", util.formatDate(header.date))
	detail("Length", util.formatDuration(header.duration))
	detail("Frames", tostring(header.frames or "?"))

	if score.pct then
		detail("Accuracy", string.format("%.2f%%", score.pct))
	end
	if score.hits or score.misses then
		detail("Hits", tostring(score.hits or 0))
		detail("Misses", tostring(score.misses or 0))
		detail("Max combo", tostring(score.maxCombo or 0))
	end

	if header.level then
		imgui.Separator()
		imgui.TextWrapped(header.level)
	end
	if header.signature then
		detail("Chart", tostring(header.signature))
	end

	imgui.Separator()

	if imgui.Button("Play") then
		self.pendingAction = { kind = "play" }
	end
	imgui.SameLine()
	if imgui.Button("Export") then
		self.exportItem = item
		self.exportOpen = true
		self.exportRequested = true
		love.keyboard.setTextInput(true)
	end
	imgui.SameLine()
	if imgui.Button("Delete") then
		self.pendingAction = { kind = "delete" }
	end
end

st:setInit(function(self)
	-- Keep the menu background alive across this state; otherwise Menu gets handed
	-- a deleted entity when returning to it and never draws one.
	em.clear({ self.bg })

	util = Replay.util
	library = Replay.library

	self.items = {}
	self.selected = nil
	self.message = nil
	self.messageTimer = 0
	self.pendingAction = nil

	local config = Replay.config
	config.export = config.export or {}
	local ui = Replay.exportui
	local export = config.export

	export.preset = validIndex(export.preset, #ui.presets, 1)
	export.customWidth = export.customWidth or 1920
	export.customHeight = export.customHeight or 1080
	export.renderFps = validIndex(export.renderFps, #ui.renderFpsValues, 3)
	export.targetFps = validIndex(export.targetFps, #ui.targetFpsValues, 3)
	export.encoder = export.encoder or "libx264"
	export.rateControl = validIndex(export.rateControl, #ui.rateControlValues, 0)
	export.quality = validIndex(export.quality, #ui.qualityValues, 2)
	export.bitrate = validIndex(export.bitrate, #ui.bitrateValues, 2)
	export.audioBitrate = validIndex(export.audioBitrate, #ui.audioBitrateValues, 9)
	export.results = validIndex(export.results, #ui.resultsValues, 2)
	export.hitSounds = export.hitSounds ~= false
	export.chartSounds = export.chartSounds ~= false
	export.cursor = validIndex(export.cursor, #ui.cursorLabels, 1)
	export.cursorSize = validIndex(export.cursorSize, #ui.cursorSizeValues, 0)

	self.exportValues = export
	self.encoders = Replay.export.prepareEncoders()
	self.exportItem = nil
	self.exportOpen = false
	self.exportRequested = false

	love.mouse.setVisible(true)
	love.keyboard.setTextInput(true)

	refresh(self)

	-- Cancelling an export or finishing playback returns here with the menu track
	-- stopped, since launching a replay stops it. Restore it so the menu is not
	-- silent until the next state change.
	resumeMenuMusic(self.menuMusicManager)

	if Replay.export.notice then
		self.message = Replay.export.notice
		self.messageTimer = 4
		Replay.export.notice = nil
	end
end)

st:setUpdate(function(self, dt)
	if apply(self) then
		return
	end

	if self.messageTimer > 0 then
		self.messageTimer = self.messageTimer - dt
		if self.messageTimer <= 0 then
			self.message = nil
		end
	end

	if not self.exportOpen and (maininput:pressed("back") or imgui.IsKeyChordPressed(imgui.ImGuiKey_Escape)) then
		backToMenu(self)
	end
end)

st:setBgDraw(function(self)
	color()
	love.graphics.rectangle('fill', 0, 0, 600, 360)
end)

st:setFgDraw(function(self)
	local windowWidth = imgui.canvasScale and (project.res.x * imgui.canvasScale) or love.graphics.getWidth()
	local windowHeight = imgui.canvasScale and (project.res.y * imgui.canvasScale) or love.graphics.getHeight()

	helpers.SetNextWindowPos(0, 0)
	helpers.SetNextWindowSize(windowWidth, windowHeight)

	local styled = bbp.gui.pushStyle()

	imgui.Begin("Replays", true, 295)

	imgui.PushFont(nil, imgui.GetFontSize() * 2)
	imgui.Text("Replays")
	imgui.SameLine(220)
	imgui.Text(tostring(#self.items) .. " saved")
	imgui.PopFont()
	imgui.Separator()

	local bodyHeight = windowHeight - 120

	imgui.BeginChild_Str("replays_body", imgui.ImVec2_Float(windowWidth - 20, bodyHeight), 0)
	imgui.Columns(2, "replays_columns", true)
	imgui.SetColumnWidth(imgui.GetColumnIndex(), windowWidth * 0.36)

	imgui.BeginChild_Str("replay_list", imgui.ImVec2_Float(windowWidth * 0.33, bodyHeight - 8), 1)
	if #self.items == 0 then
		imgui.TextWrapped("No replays yet.")
		imgui.TextWrapped("Finish a run and choose Save Replay on the results screen.")
	else
		for index, item in ipairs(self.items) do
			row(self, index, item, windowWidth * 0.31)
		end
	end
	imgui.EndChild()

	imgui.NextColumn()

	imgui.BeginChild_Str("replay_info", imgui.ImVec2_Float(windowWidth * 0.60, bodyHeight - 8), 1)
	local selected = self.items[self.selected]
	if selected then
		info(self, selected)
	else
		imgui.TextWrapped("Select a replay.")
	end
	imgui.EndChild()

	imgui.Columns(1)
	imgui.EndChild()

	if imgui.Button("Open Replays Folder") then
		util.openDirectory(library.directory)
	end
	imgui.SameLine()
	if imgui.Button("Open Exports Folder") then
		util.openDirectory("Exports")
	end
	imgui.SameLine()
	if imgui.Button("Back") then
		self.pendingAction = { kind = "back" }
	end

	if Replay.ffmpegPath == nil then
		imgui.Text("ffmpeg was not found on PATH, export is unavailable")
	end

	if self.message then
		imgui.Separator()
		imgui.Text(self.message)
	end

	if self.exportOpen then
		if self.exportRequested then
			self.exportRequested = false
			imgui.OpenPopup_Str("export_options")
		end

		local popupFlags = imgui.ImGuiWindowFlags_AlwaysAutoResize
			+ imgui.ImGuiWindowFlags_NoResize
			+ imgui.ImGuiWindowFlags_NoMove
			+ imgui.ImGuiWindowFlags_NoSavedSettings
			+ imgui.ImGuiWindowFlags_NoTitleBar

		if imgui.BeginPopupModal("export_options", nil, popupFlags) then
			local size = imgui.GetWindowSize()
			imgui.SetWindowPos_Vec2(imgui.ImVec2_Float(
				(windowWidth - size.x) / 2,
				(windowHeight - size.y) / 2
			))

			local action = nil
			if imgui.IsKeyChordPressed(imgui.ImGuiKey_Escape) then
				action = "cancel"
			else
				action = Replay.exportui.draw(self.exportValues, self.exportItem, self.encoders)
			end

			if action == "start" then
				self.pendingAction = { kind = "exportStart" }
				self.exportOpen = false
				imgui.CloseCurrentPopup()
			elseif action == "copy" then
				love.system.setClipboardText(Replay.export.describe(buildSettings(self)))
			elseif action == "cancel" then
				self.exportOpen = false
				imgui.CloseCurrentPopup()
			end

			imgui.SetItemDefaultFocus()
			imgui.EndPopup()
		else
			self.exportOpen = false
		end
	end

	imgui.End()

	if styled ~= false then
		bbp.gui.popStyle()
	end
end)

return st
