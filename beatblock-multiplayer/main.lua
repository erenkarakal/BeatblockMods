local protocol = require("bbmp.protocol")
local Store = require("bbmp.store")
local ui = require("bbmp.ui")
local gameui = require("bbmp.gameui")

local store = Store.new()

local net = require("bbmp.net")({
	protocol = protocol,
	store = store,
	path = mod.path,
})

BBMP = {
	proto = protocol.version,
	protocol = protocol,
	store = store,
	net = net,
	ui = ui,
	gameui = gameui,
	config = mod.config,
}

function BBMP.saveSettings(name, address, code)
	-- Keep auto-detected names out of the config so a changed Steam name is picked up on the next launch.
	local auto = BBMP.steamName() or os.getenv("USERNAME") or os.getenv("USER") or ""
	if name == auto then
		name = ""
	end
	BBMP.config.defaultName = name or ""
	BBMP.config.defaultServer = address or "bb.karak.al:25656"
	BBMP.config.defaultLobby = code or ""
	local ok, err = pcall(dpf.saveJson, mod.path .. "/config.json", BBMP.config)
	if not ok then
		log("beatblock-multiplayer: could not save config: " .. tostring(err), "BBMP")
	end
end

function BBMP.defaultName()
	local stored = BBMP.config.defaultName
	if type(stored) == "string" and stored ~= "" then
		local osName = os.getenv("USERNAME") or os.getenv("USER")
		if stored ~= osName then
			return stored
		end
	end

	return BBMP.steamName() or os.getenv("USERNAME") or os.getenv("USER") or "Player"
end

local cachedSteamName = nil
local steamNameChecked = false

function BBMP.steamName()
	if steamNameChecked then
		return cachedSteamName
	end
	steamNameChecked = true

	if not project.useSteamAPI then
		return nil
	end

	local ok, name = pcall(steam.Friends.GetPersonaName)
	if not ok or type(name) ~= "string" then
		return nil
	end

	name = protocol.sanitizeName(name)
	if name == "" or name == "[unknown]" then
		return nil
	end

	cachedSteamName = name
	return cachedSteamName
end

local cachedSteamID = nil
local steamIDChecked = false

function BBMP.steamID()
	if steamIDChecked then
		return cachedSteamID
	end
	steamIDChecked = true

	if not project.useSteamAPI then
		return nil
	end

	local ok, id = pcall(steam.User.GetSteamID)
	if not ok or id == nil then
		return nil
	end

	id = tostring(id):gsub("%D", "")
	if #id < 10 or #id > 20 then
		return nil
	end

	cachedSteamID = id
	return cachedSteamID
end

function BBMP.defaultServer()
	if BBMP.config.defaultServer and BBMP.config.defaultServer ~= "" then
		return BBMP.config.defaultServer
	end
	return "127.0.0.1:25656"
end

function BBMP.connectString()
	local server = BBMP.store.server
	if not server then
		return nil
	end
	local code = (BBMP.store.lobby and BBMP.store.lobby.code) or ""
	return "+connect " .. server .. "|" .. code
end

function BBMP.inviteFriends()
	local connect = BBMP.connectString()
	if not connect or not project.useSteamAPI then
		return
	end
	pcall(steam.Friends.ActivateGameOverlayInviteDialogConnectString, connect)
end

function BBMP.setJoinable(joinable)
	if not project.useSteamAPI then
		return
	end
	local connect = joinable and BBMP.connectString() or ""
	pcall(steam.Friends.SetRichPresence, "connect", connect or "")
end

local function connectField(data, name)
	local ok, value = pcall(function()
		return data[name]
	end)
	if ok and type(value) == "string" then
		return value
	end
	return nil
end

local function connectFromInvite(connect)
	local host, port, code = tostring(connect or ""):match("^%+connect%s+([^:|%s]+):(%d+)|(.*)$")
	if not host then
		return
	end

	local server = host .. ":" .. port
	if BBMP.store.connection == "connected" and BBMP.store.server == server then
		local current = (BBMP.store.lobby and BBMP.store.lobby.code) or ""
		if current == code then
			return
		end
	end

	if cs and cs.name == "MultiplayerGame" then
		return
	end

	BBMP.net.disconnect()
	BBMP.net.onEvent = nil
	BBMP.setJoinable(false)
	BBMP.store:reset()
	em.clear()

	local tc = bs.load("MultiplayerConnect")
	cs = tc
	tc:init()
	tc.name = BBMP.defaultName()
	tc.address = server
	tc.code = code
	tc:connect()
end

if project.useSteamAPI then
	steam.Friends.OnGameRichPresenceJoinRequested = function(data)
		local connect = connectField(data, "m_rgchConnect")
			or connectField(data, "m_rgchConnectString")
			or connectField(data, "connect")
		if connect then
			connectFromInvite(connect)
		end
	end
end

if not _G.__bbmpUpdateWrapped then
	_G.__bbmpUpdateWrapped = true
	local oldUpdate = love.update
	function love.update(dt)
		BBMP.net.poll()
		return oldUpdate(dt)
	end
end

if not _G.__bbmpQuitWrapped then
	_G.__bbmpQuitWrapped = true
	local oldQuit = love.quit
	function love.quit(...)
		BBMP.net.disconnect()
		if oldQuit then
			return oldQuit(...)
		end
	end
end

log:defineEnvironment("BBMP", 2, 2)

log("beatblock-multiplayer loaded", "BBMP")
