local Store = {}
Store.__index = Store

function Store.new()
	return setmetatable({
		playerID = nil,
		lobby = nil,
		chat = {},
		entries = {},
		game = nil,
		welcome = false,
		connection = "idle",
		server = nil,
	}, Store)
end

function Store:reset()
	self.playerID = nil
	self.lobby = nil
	self.chat = {}
	self.entries = {}
	self.game = nil
	self.welcome = false
	self.connection = "idle"
	self.server = nil
end

function Store:setLobby(lobby)
	if lobby then
		self.lobby = lobby
	end
end

function Store:appendChat(chat)
	if type(chat) ~= "table" then
		return
	end

	if chat.id then
		for _, existing in ipairs(self.chat) do
			if existing.id == chat.id then
				return
			end
		end
	end

	table.insert(self.chat, chat)
	if #self.chat > 200 then
		table.remove(self.chat, 1)
	end
end

function Store:isHost()
	return self.lobby ~= nil and self.lobby.host_id == self.playerID
end

return Store
