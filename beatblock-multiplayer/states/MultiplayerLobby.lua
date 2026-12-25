local st = Gamestate:new('MultiplayerLobby')

local MAP_ROOTS = {
	{ path = 'levels/Finished levels/', tab = 'Official' },
	{ path = 'levels/Songwheel/', tab = 'Official' },
	{ path = 'Custom Levels/', tab = 'Custom' },
	{ path = 'Workshop/', tab = 'Workshop' },
}

local MAP_TABS = { "All", "Official", "Custom", "Workshop" }

local function findVariant(metadata, wanted)
	if not wanted or wanted == "" then
		wanted = metadata.defaultVariant or ""
	end
	for _, v in ipairs(metadata.variants or {}) do
		if string.lower(v.name or "") == string.lower(wanted) then
			return v
		end
	end
	return nil
end

function st:onEvent(msg)
	if msg.type == "game_start" then
		self.mapPickerOpen = false
		BBMP.setJoinable(false)
		if love.window.requestAttention then
			pcall(love.window.requestAttention, true)
		end
		if not self.transitioning then
			self:goToGame()
		end
		return
	end

	if msg.type == "chat" then
		self.chatScroll = true
		return
	end

	if msg.type == "level_end" then
		self.chatScroll = true
		return
	end

	if msg.type == "lobby" then
		if msg.lobby and msg.lobby.state == "lobby" then
			self.transitioning = false
		end
		if not BBMP.store:isHost() then
			self.mapPickerOpen = false
		end
		self:refreshMapInfo()
		return
	end

	if msg.type == "game_aborted" then
		self.transitioning = false
		self.abortText = msg.reason or "The round was aborted."
		return
	end

	if msg.type == "error" then
		self.error = msg.message or "The server returned an error."
		self.errorAt = love.timer.getTime()
		return
	end

	if msg.type == "disconnected" or msg.type == "thread_error" or msg.type == "connect_failed" then
		self.connected = false
		BBMP.setJoinable(false)
		local recentError = self.errorAt and love.timer.getTime() - self.errorAt < 3
		if not recentError then
			self.error = msg.message or "Disconnected from the server."
		end
		return
	end
end

function st:refreshMapInfo()
	local map = BBMP.store.lobby and BBMP.store.lobby.map
	local path = (map and map.path) or ""
	local variantName = (map and map.variant) or ""

	local key = path .. "|" .. variantName
	if key == self.mapInfoKey then
		return
	end
	self.mapInfoKey = key
	self.mapInfo = nil

	if path == "" then
		return
	end

	local ok, metadata = pcall(LevelManager.loadMetadata, LevelManager, path)
	if not ok or type(metadata) ~= "table" then
		return
	end

	local variant = findVariant(metadata, variantName)

	local charter = variant and variant.charter or ""
	if charter == "" then
		charter = (metadata.metadata and metadata.metadata.charter) or ""
	end

	self.mapInfo = {
		variant = BBMP.ui.plainText(variant and (loc.try(variant.display) or variant.name) or variantName),
		difficulty = variant and variant.difficulty or nil,
		charter = BBMP.ui.plainText(charter),
	}
end

function st:goToGame()
	self.transitioning = true
	self.mapPickerOpen = false

	local game = BBMP.store.game
	if not game or not game.map or not game.map.path then
		self.transitioning = false
		self.error = "The server did not send a map."
		return
	end

	if self.menuMusicManager then
		self.menuMusicManager:clearOnBeatHooks()
		self.menuMusicManager:stop()
	end

	em.clear()
	self.bg = nil

	cLevel = game.map.path
	returnData = { state = "MultiplayerLobby", vars = {} }

	local variant
	local ok, metadata = pcall(LevelManager.loadMetadata, LevelManager, game.map.path)
	if ok and metadata then
		variant = findVariant(metadata, game.map.variant)
	end

	cs = bs.load("MultiplayerGame")
	cs.menuMusicManager = self.menuMusicManager
	cs:init(game.map.path, variant)
end

function st:leaveLobby()
	BBMP.net.disconnect()
	BBMP.net.onEvent = nil
	BBMP.setJoinable(false)
	BBMP.store:reset()
	love.keyboard.setTextInput(false)

	cs = bs.load("Menu")
	cs.menuMusicManager = self.menuMusicManager
	if self.bg and not self.bg.delete then
		cs.bg = self.bg
	end
	cs:init()
end

function st:sendChat(raw)
	local text = BBMP.protocol.sanitizeChat(raw)
	if text == "" then
		return
	end
	BBMP.net.send({ type = "chat", text = text })
end

function st:startGame()
	BBMP.net.send({ type = "start" })
end

function st:readMapMetadata(path)
	local entry = nil
	local hasManifest = love.filesystem.getInfo(path .. "manifest.json", "file")
	local hasLevel = love.filesystem.getInfo(path .. "level.json", "file")

	if hasManifest then
		local ok, manifest = pcall(dpf.loadJson, path .. "manifest.json")
		if ok and type(manifest) == "table" then
			entry = {
				name = (manifest.metadata and (manifest.metadata.songNameDisplay or manifest.metadata.songName)) or nil,
				defaultVariant = manifest.defaultVariant or "",
				variants = {},
			}
			for _, v in ipairs(manifest.variants or {}) do
				if not v.hidden and v.name then
					table.insert(entry.variants, {
						name = v.name,
						display = v.display or v.name,
					})
				end
			end
		end
	elseif hasLevel then
		local ok, level = pcall(dpf.loadJson, path .. "level.json")
		if ok and type(level) == "table" then
			entry = {
				name = (level.metadata and (level.metadata.songNameDisplay or level.metadata.songName)) or nil,
				defaultVariant = "",
				variants = {},
			}
		end
	end

	if not entry then
		return nil
	end

	local found = entry.defaultVariant == ""
	for _, v in ipairs(entry.variants) do
		if v.name == entry.defaultVariant then
			found = true
			break
		end
	end

	if not found then
		entry.defaultVariant = entry.variants[1] and entry.variants[1].name or ""
	end

	return entry
end

function st:buildMapList()
	if self.mapLevels then
		return self.mapLevels
	end

	local out = {}

	for _, root in ipairs(MAP_ROOTS) do
		if love.filesystem.getInfo(root.path, "directory") then
			for _, item in ipairs(love.filesystem.getDirectoryItems(root.path)) do
				local path = root.path .. item .. "/"
				local meta = self:readMapMetadata(path)
				if meta then
					local name = meta.name
					if type(name) ~= "string" or name == "" then
						name = item:gsub("_", " ")
					end
					-- the editor's placeholder title hides the folder name
					-- that custom maps are usually known by
					if root.tab == "Custom" and name == "Song name" then
						name = item
					end
					name = loc.try(name) or name
					table.insert(out, {
						path = path,
						name = name,
						folder = item,
						tab = root.tab,
						variants = meta.variants,
						defaultVariant = meta.defaultVariant,
					})
				end
			end
		end
	end

	table.sort(out, function(a, b)
		local an, bn = string.lower(a.name), string.lower(b.name)
		if an == bn then
			return a.path < b.path
		end
		return an < bn
	end)

	self.mapLevels = out
	return out
end

function st:selectMapLevel(level)
	self.mapPickerLevel = level
	self.mapPickerVariant = level.defaultVariant or ""
	if self.mapPickerVariant == "" and level.variants[1] then
		self.mapPickerVariant = level.variants[1].name
	end
end

function st:filteredMapLevels()
	local tab = self.mapPickerTab or "All"
	local query = string.lower(self.mapPickerSearch or "")
	local out = {}

	for _, level in ipairs(self:buildMapList()) do
		if tab == "All" or level.tab == tab then
			if query == ""
				or string.find(string.lower(level.name), query, 1, true)
				or string.find(string.lower(level.folder or ""), query, 1, true) then
				table.insert(out, level)
			end
		end
	end

	return out
end

function st:openMapPicker()
	local levels = self:buildMapList()
	if #levels == 0 then
		self.error = "No maps were found."
		return
	end

	self.mapPickerOpen = true
	self.mapPickerScroll = true
	self.mapPickerTab = "All"
	self.mapPickerSearch = ""
	self.error = nil

	local current = BBMP.store.lobby and BBMP.store.lobby.map
	if current then
		for _, level in ipairs(levels) do
			if level.path == current.path then
				self.mapPickerLevel = level
				self.mapPickerVariant = (current.variant ~= "" and current.variant) or level.defaultVariant
				break
			end
		end
	end

	if not self.mapPickerLevel then
		self:selectMapLevel(levels[1])
	end
end

function st:setSelectedMap()
	local level = self.mapPickerLevel
	if not level then
		return
	end

	BBMP.net.send({
		type = "set_map",
		map = {
			path = level.path,
			name = level.name,
			variant = self.mapPickerVariant or "",
		},
	})
	self.mapPickerOpen = false
end

function st:drawMapPicker(windowWidth, windowHeight)
	local s = windowWidth / project.res.x

	imgui.SetNextWindowPos(imgui.ImVec2_Float(windowWidth * 0.5, windowHeight * 0.5), imgui.ImGuiCond_Always, imgui.ImVec2_Float(0.5, 0.5))
	imgui.SetNextWindowSize(imgui.ImVec2_Float(520 * s, 270 * s))
	imgui.Begin("##mp_map_picker", true, bit.bor(
		imgui.ImGuiWindowFlags_NoTitleBar,
		imgui.ImGuiWindowFlags_NoResize,
		imgui.ImGuiWindowFlags_NoMove,
		imgui.ImGuiWindowFlags_NoSavedSettings
	))

	imgui.Text("CHANGE MAP")
	imgui.Separator()
	imgui.TextWrapped("Choose a level and variant. Every player must have the selected level installed.")

	for i, tab in ipairs(MAP_TABS) do
		if i > 1 then
			imgui.SameLine()
		end
		local tabW = imgui.CalcTextSize(tab).x + 14 * s
		if imgui.Selectable_Bool(tab, self.mapPickerTab == tab, 0, imgui.ImVec2_Float(tabW, 0)) then
			self.mapPickerTab = tab
			self.mapPickerResetScroll = true
		end
	end

	imgui.PushItemWidth(-1)
	local query, queryChanged = BBMP.ui.input("mp_map_search", self.mapPickerSearch, 64, 0, "Search levels")
	imgui.PopItemWidth()
	if queryChanged then
		self.mapPickerSearch = query
		self.mapPickerResetScroll = true
	end

	local levels = self:filteredMapLevels()
	if #levels > 0 then
		local visible = false
		for _, level in ipairs(levels) do
			if level == self.mapPickerLevel then
				visible = true
				break
			end
		end
		if not visible then
			self:selectMapLevel(levels[1])
		end
	end

	local spacing = imgui.GetStyle().ItemSpacing.y
	local listH = imgui.GetContentRegionAvail().y - (spacing + 1 + spacing + imgui.GetFrameHeight())

	imgui.BeginChild_Str("##mp_map_levels", imgui.ImVec2_Float(300 * s, listH), 1)
	if self.mapPickerResetScroll then
		imgui.SetScrollY(0)
		self.mapPickerResetScroll = false
	end
	for _, level in ipairs(levels) do
		local label = BBMP.ui.plainText(level.name)
		local selected = self.mapPickerLevel == level
		if imgui.Selectable_Bool(label, selected) then
			self:selectMapLevel(level)
		end
		if selected and self.mapPickerScroll then
			imgui.SetScrollHereY(0.5)
		end
	end
	if #levels == 0 then
		imgui.Text("No maps match.")
	end
	self.mapPickerScroll = false
	imgui.EndChild()

	imgui.SameLine(0, 8 * s)

	imgui.BeginChild_Str("##mp_map_variants", imgui.ImVec2_Float(0, listH), 1)
	imgui.Text("VARIANTS")
	imgui.Separator()
	local level = self.mapPickerLevel
	if level and #level.variants > 0 then
		for _, variant in ipairs(level.variants) do
			local label = BBMP.ui.plainText(loc.try(variant.display) or variant.name)
			if imgui.Selectable_Bool(label, self.mapPickerVariant == variant.name) then
				self.mapPickerVariant = variant.name
			end
		end
	else
		imgui.Text("Default")
	end
	imgui.EndChild()

	imgui.Separator()
	if imgui.Button("Set Map") then
		self:setSelectedMap()
	end
	imgui.SameLine()
	if imgui.Button("Cancel") then
		self.mapPickerOpen = false
	end

	imgui.End()
end

st:setInit(function(self)
	love.keyboard.setTextInput(true)
	love.mouse.setVisible(true)

	self.menuMusicManager = self.menuMusicManager or em.init("MenuMusicManager")
	if not self.menuMusicManager.music.isPlaying then
		self.menuMusicManager:play()
	end
	self.bg = self.bg or em.init("MenuBackground")

	self.chatInput = ""
	self.chatScroll = true
	self.chatRefocus = false
	self.menuPlayerID = nil
	self.error = nil
	self.errorAt = nil
	self.abortText = nil
	self.transitioning = false
	self.connected = BBMP.store.connection == "connected"

	self.mapLevels = nil
	self.mapPickerOpen = false
	self.mapPickerLevel = nil
	self.mapPickerVariant = ""
	self.mapPickerTab = "All"
	self.mapPickerSearch = ""
	self.mapPickerResetScroll = false
	self.mapInfo = nil
	self.mapInfoKey = nil
	self:refreshMapInfo()

	BBMP.setJoinable(true)

	BBMP.net.onEvent = function(msg)
		self:onEvent(msg)
	end

	if not BBMP.store.welcome then
		self.connected = false
		self.error = "Not connected to a server."
	end
end)

st:setUpdate(function(self, dt)
	if self.menuMusicManager then
		self.menuMusicManager:update()
	end

	if self.mapPickerOpen then
		if maininput:pressed("back") then
			self.mapPickerOpen = false
		end
		return
	end

	if maininput:pressed("back") then
		self:leaveLobby()
	end
end)

st:setBgDraw(function(self)
	color(0)
	love.graphics.rectangle("fill", 0, 0, project.res.x, project.res.y)
end)

st:setFgDraw(function(self)
	bbp.gui.pushStyle()
	local windowWidth = imgui.canvasScale and (project.res.x * imgui.canvasScale) or love.graphics.getWidth()
	local windowHeight = imgui.canvasScale and (project.res.y * imgui.canvasScale) or love.graphics.getHeight()
	local s = windowWidth / project.res.x

	helpers.SetNextWindowPos(0, 0)
	helpers.SetNextWindowSize(windowWidth, windowHeight)
	imgui.Begin("##beatblock-multiplayer-lobby", true, bit.bor(
		imgui.ImGuiWindowFlags_NoTitleBar,
		imgui.ImGuiWindowFlags_NoResize,
		imgui.ImGuiWindowFlags_NoMove,
		imgui.ImGuiWindowFlags_NoSavedSettings
	))

	local lobbyCode = BBMP.store.lobby and BBMP.store.lobby.code or ""
	imgui.PushFont(nil, imgui.GetFontSize() * 2)
	if lobbyCode ~= "" then
		imgui.Text("MULTIPLAYER LOBBY  [" .. lobbyCode .. "]")
	else
		imgui.Text("MULTIPLAYER LOBBY")
	end
	imgui.PopFont()

	local lobby = BBMP.store.lobby
	local players = (lobby and lobby.players) or {}
	local state = (lobby and lobby.state) or "lobby"
	local mapName = BBMP.ui.plainText((lobby and lobby.map and lobby.map.name) or "Tutorial")

	imgui.Separator()

	local style = imgui.GetStyle()
	local avail = imgui.GetContentRegionAvail()
	local spacing = style.ItemSpacing.y
	local lineH = imgui.GetTextLineHeight()
	local frameH = imgui.GetFrameHeight()
	local reserve = spacing + 1 + spacing + frameH
	if self.error then
		reserve = reserve + spacing + 1 + spacing + lineH
	end
	if self.abortText then
		reserve = reserve + spacing + 1 + spacing + lineH
	end

	local workshopID = ((lobby and lobby.map and lobby.map.path) or ""):match("^Workshop/(%d+)/")

	local listW = 260 * s
	local listH = math.max(80 * s, avail.y - reserve)
	local mapBoxH = lineH * 7 + spacing * 6 + frameH + 1 + style.WindowPadding.y * 2
	local playerListH = math.max(80 * s, listH - mapBoxH - spacing)

	local startPos = imgui.GetCursorPos()
	local startX, startY = startPos.x, startPos.y

	local listOpen = imgui.BeginChild_Str("##mp_player_list", imgui.ImVec2_Float(listW, playerListH), 1)
	if listOpen then
		imgui.Text("PLAYERS (" .. tostring(#players) .. ")")
		imgui.Separator()

		local isHost = BBMP.store:isHost()

		for _, p in ipairs(players) do
			local isSelf = p.id == BBMP.store.playerID
			local label = BBMP.protocol.shortName(p.name or "?", 16)
			if p.is_host then
				label = "[HOST] " .. label
			end
			if isSelf then
				label = label .. " (you)"
			end
			local status = BBMP.ui.statusLabel(p.status)
			imgui.Text(label .. "  [" .. status .. "]")

			local canProfile = not isSelf and p.steam_id and p.steam_id ~= ""
			local canModerate = isHost and not isSelf
			if (canProfile or canModerate) and imgui.IsItemHovered() and imgui.IsMouseClicked(1) then
				self.menuPlayerID = p.id
				imgui.OpenPopup_Str("##mp_player_menu")
			end
		end

		local menuTarget
		for _, p in ipairs(players) do
			if p.id == self.menuPlayerID then
				menuTarget = p
			end
		end

		if menuTarget and imgui.BeginPopup("##mp_player_menu") then
			imgui.Text(BBMP.protocol.shortName(menuTarget.name or "?", 16))

			if menuTarget.steam_id and menuTarget.steam_id ~= "" then
				if imgui.MenuItem_Bool("Open Steam Profile", "", false, true) then
					pcall(love.system.openURL, "https://steamcommunity.com/profiles/" .. menuTarget.steam_id)
				end
			end

			if isHost and menuTarget.id ~= BBMP.store.playerID then
				if imgui.MenuItem_Bool("Give Lobby Host", "", false, true) then
					BBMP.net.send({ type = "set_host", target = menuTarget.id })
				end
				if imgui.MenuItem_Bool("Kick from Lobby", "", false, true) then
					BBMP.net.send({ type = "kick", target = menuTarget.id })
				end
			end

			imgui.EndPopup()
		end
	end
	imgui.EndChild()

	local mapOpen = imgui.BeginChild_Str("##mp_map_box", imgui.ImVec2_Float(listW, mapBoxH), 1)
	if mapOpen then
		imgui.Text("MAP")
		imgui.Separator()
		imgui.TextWrapped(mapName)
		if self.mapInfo then
			if self.mapInfo.variant and self.mapInfo.variant ~= "" then
				imgui.Text("VARIANT  " .. self.mapInfo.variant)
			end
			if self.mapInfo.difficulty then
				imgui.Text("DIFFICULTY  " .. tostring(self.mapInfo.difficulty))
			end
			if self.mapInfo.charter and self.mapInfo.charter ~= "" then
				imgui.TextWrapped("CHARTER  " .. self.mapInfo.charter)
			end
		end

		if workshopID then
			if imgui.Button("View in Workshop") then
				local url = "https://steamcommunity.com/sharedfiles/filedetails/?id=" .. workshopID
				local ok = false
				if project.useSteamAPI then
					ok = pcall(steam.Friends.ActivateGameOverlayToWebPage, url, 0)
				end
				if not ok then
					pcall(love.system.openURL, url)
				end
			end
		end
	end
	imgui.EndChild()

	imgui.SetCursorPos(imgui.ImVec2_Float(startX + listW + 8 * s, startY))

	local chatOpen = imgui.BeginChild_Str("##mp_chat_panel", imgui.ImVec2_Float(0, listH), 1)
	if chatOpen then
		imgui.Text("CHAT")
		imgui.Separator()

		local logOpen = imgui.BeginChild_Str("##mp_chat_log", imgui.ImVec2_Float(0, -(imgui.GetFrameHeight() + style.ItemSpacing.y)), 1)
		if logOpen then
			local chat = BBMP.store.chat or {}
			local first = math.max(1, #chat - 80)
			for i = first, #chat do
				local msg = chat[i]
				if msg.system then
					imgui.TextWrapped(BBMP.ui.plainText(msg.text or ""))
				else
					imgui.TextWrapped(BBMP.ui.plainText((msg.name or "?") .. ": " .. (msg.text or "")))
				end
			end
			if self.chatScroll then
				imgui.SetScrollHereY(1.0)
				self.chatScroll = false
			end
		end
		imgui.EndChild()

		-- leave room for the Send button and its gap so the button ends at the panel edge.
		local sendW = imgui.CalcTextSize("Send").x + style.FramePadding.x * 2
		imgui.PushItemWidth(-(sendW + style.ItemSpacing.x))
		if self.chatRefocus then
			imgui.SetKeyboardFocusHere()
			self.chatRefocus = false
		end
		local submitted
		local text
		text, submitted = BBMP.ui.input("mp_chat_input", self.chatInput, 512, imgui.ImGuiInputTextFlags_EnterReturnsTrue)
		imgui.PopItemWidth()
		if submitted then
			self:sendChat(text)
			self.chatInput = ""
			self.chatScroll = true
			self.chatRefocus = true
		else
			self.chatInput = text or ""
		end

		imgui.SameLine()
		if imgui.Button("Send") then
			self:sendChat(self.chatInput)
			self.chatInput = ""
			self.chatScroll = true
			self.chatRefocus = true
		end
	end
	imgui.EndChild()

	imgui.SetCursorPosX(startX)

	imgui.Separator()

	if self.connected and state == "lobby" then
		if BBMP.store:isHost() then
			if imgui.Button("Start Game") then
				self:startGame()
			end
			imgui.SameLine()
			if imgui.Button("Change Map") then
				self:openMapPicker()
			end
		else
			imgui.Text("Waiting for the host to start...")
		end
	elseif self.connected and state == "playing" then
		imgui.Text("A round is in progress. You are in the lobby.")
	else
		imgui.Text("Disconnected.")
	end

	imgui.SameLine()
	if lobbyCode ~= "" then
		if imgui.Button("Copy Lobby Code") then
			pcall(love.system.setClipboardText, lobbyCode)
		end
		imgui.SameLine()
	end
	if project.useSteamAPI then
		if imgui.Button("Invite Friends") then
			BBMP.inviteFriends()
		end
		imgui.SameLine()
	end
	if imgui.Button("Leave Lobby") then
		self:leaveLobby()
	end

	if self.error then
		imgui.Separator()
		imgui.TextColored(imgui.ImVec4_Float(0.75, 0, 0, 1), tostring(self.error))
	end
	if self.abortText then
		imgui.Separator()
		imgui.TextColored(imgui.ImVec4_Float(0.6, 0.25, 0, 1), tostring(self.abortText))
	end

	imgui.End()

	if self.mapPickerOpen then
		self:drawMapPicker(windowWidth, windowHeight)
	end

	bbp.gui.popStyle()
end)

return st
