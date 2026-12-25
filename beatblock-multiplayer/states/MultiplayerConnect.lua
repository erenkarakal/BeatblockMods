local st = Gamestate:new('MultiplayerConnect')

function st:onEvent(msg)
	if msg.type == "connected" then
		BBMP.net.send({
			type = "hello",
			proto = BBMP.proto,
			name = self.name,
			lobby = self.code,
			steam_id = BBMP.steamID() or "",
		})
		return
	end

	if msg.type == "welcome" then
		if self.transitioned then
			return
		end
		self.transitioned = true
		self.connecting = false
		local code = (msg.lobby and msg.lobby.code) or ""
		BBMP.saveSettings(self.name, self.address, code)
		BBMP.net.onEvent = nil
		love.keyboard.setTextInput(false)

		cs = bs.load("MultiplayerLobby")
		cs.menuMusicManager = self.menuMusicManager
		cs.bg = self.bg
		cs:init()
		return
	end

	if msg.type == "connect_failed" or msg.type == "disconnected" or msg.type == "thread_error" then
		self.connecting = false
		if not self.error then
			self.error = msg.message or "Connection failed."
		end
		return
	end

	if msg.type == "error" then
		self.connecting = false
		self.error = msg.message or "The server rejected the connection."
	end
end

function st:connect()
	if self.connecting then
		return
	end

	local name = BBMP.protocol.sanitizeName(self.name)
	if name == "" then
		self.error = "Enter a name."
		return
	end

	local host, port = BBMP.protocol.parseAddress(self.address)
	if not host then
		self.error = port
		return
	end

	self.name = name
	self.address = tostring(host) .. ":" .. tostring(port)
	self.error = nil
	self.connecting = true
	self.transitioned = false
	BBMP.net.connect(host, port)
end

function st:goBack()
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

st:setInit(function(self)
	love.keyboard.setTextInput(true)
	love.mouse.setVisible(true)

	self.menuMusicManager = self.menuMusicManager or em.init("MenuMusicManager")
	if not self.menuMusicManager.music.isPlaying then
		self.menuMusicManager:play()
	end
	self.bg = self.bg or em.init("MenuBackground")

	self.name = BBMP.defaultName()
	self.address = BBMP.defaultServer()
	self.code = BBMP.config.defaultLobby or ""
	self.error = nil
	self.connecting = false
	self.transitioned = false

	BBMP.store:reset()
	BBMP.net.onEvent = function(msg)
		self:onEvent(msg)
	end
end)

st:setUpdate(function(self, dt)
	if self.menuMusicManager then
		self.menuMusicManager:update()
	end

	if self.bg and self.bg.skipUpdate then
		self.bg:update(dt)
	end

	if not self.connecting then
		if maininput:pressed("back") then
			self:goBack()
		elseif maininput:pressed("accept") then
			self:connect()
		end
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
	local style = imgui.GetStyle()

	imgui.SetNextWindowPos(imgui.ImVec2_Float(windowWidth * 0.5, windowHeight * 0.5), imgui.ImGuiCond_Always, imgui.ImVec2_Float(0.5, 0.5))
	imgui.Begin("##beatblock-multiplayer-connect", true, bit.bor(
		imgui.ImGuiWindowFlags_NoTitleBar,
		imgui.ImGuiWindowFlags_AlwaysAutoResize,
		imgui.ImGuiWindowFlags_NoResize,
		imgui.ImGuiWindowFlags_NoMove,
		imgui.ImGuiWindowFlags_NoSavedSettings
	))

	local titleW = imgui.CalcTextSize("Join a Server").x * 2
	local fieldW = imgui.CalcTextSize(string.rep("W", 24)).x + style.FramePadding.x * 2 + 12 * s
	fieldW = math.max(fieldW, titleW)

	imgui.PushFont(nil, imgui.GetFontSize() * 2)
	imgui.Text("Join a Server")
	imgui.PopFont()

	imgui.PushItemWidth(fieldW)

	imgui.Text("Name")
	local name, nameChanged = BBMP.ui.input("mp_name", self.name, 64)
	if nameChanged then
		self.name = name
	end

	imgui.Text("Server IP:Port")
	local address, addressChanged = BBMP.ui.input("mp_address", self.address, 128)
	if addressChanged then
		self.address = address
	end

	imgui.Text("Lobby Code")
	local code, codeChanged = BBMP.ui.input("mp_lobby", self.code, 17)
	if codeChanged then
		self.code = code
	end

	imgui.PopItemWidth()

	if self.connecting then
		imgui.TextWrapped("Connecting...")
	else
		if imgui.Button("Connect") then
			self:connect()
		end
		imgui.SameLine()
		if imgui.Button("Back") then
			self:goBack()
		end
	end

	if self.error then
		imgui.TextColored(imgui.ImVec4_Float(0.75, 0, 0, 1), tostring(self.error))
	end

	imgui.End()
	bbp.gui.popStyle()
end)

return st
