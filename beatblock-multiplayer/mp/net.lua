return function(ctx)
	local protocol = ctx.protocol
	local store = ctx.store
	local modPath = ctx.path

	local net = {
		onEvent = nil,
		thread = nil,
		inChannel = love.thread.getChannel("bbmp_in"),
		outChannel = love.thread.getChannel("bbmp_out"),
	}

	local function logError(message)
		log("beatblock-multiplayer: " .. tostring(message), "BBMP")
	end

	local function ensureThread()
		if net.thread and net.thread:isRunning() then
			return
		end
		-- a dead thread never drains the channels, so clear stale events before replacing it
		net.inChannel:clear()
		net.outChannel:clear()
		net.thread = love.thread.newThread(modPath .. "/mp/net_thread.lua")
		net.thread:start()
	end

	function net.connect(host, port)
		store.connection = "connecting"
		store.server = host .. ":" .. port
		store.welcome = false
		net.inChannel:clear()
		net.outChannel:clear()
		ensureThread()
		net.outChannel:push({ type = "connect", host = host, port = port })
	end

	function net.send(message)
		local data, err = protocol.encode(message)
		if not data then
			logError("could not encode message: " .. tostring(err))
			return false
		end
		ensureThread()
		net.outChannel:push({ type = "send", data = data })
		return true
	end

	function net.disconnect()
		store.connection = "disconnected"
		if net.thread then
			net.outChannel:push({ type = "disconnect" })
		end
	end

	local function dispatch(message)
		if net.onEvent then
			local ok, err = pcall(net.onEvent, message)
			if not ok then
				logError("event handler failed: " .. tostring(err))
			end
		end
	end

	local function handleMessage(message)
		local typ = message.type

		if typ == "ping" then
			net.send({ type = "pong", t = os.time() * 1000 })
			return
		end

		if typ == "welcome" then
			store.playerID = message.player_id
			store.welcome = true
			store:setLobby(message.lobby)
			if message.history then
				for _, chat in ipairs(message.history) do
					store:appendChat(chat)
				end
			end
		elseif typ == "lobby" then
			store:setLobby(message.lobby)
		elseif typ == "chat" then
			store:appendChat(message.chat)
		elseif typ == "game_start" then
			store.game = { map = message.map }
			local entries = {}
			for _, p in ipairs(message.players or {}) do
				table.insert(entries, {
					id = p.id,
					name = p.name,
					status = "playing",
					pct_grade = 0,
				})
			end
			store.entries = entries
		elseif typ == "leaderboard" then
			store.entries = message.entries or {}
		elseif typ == "level_end" then
			store.entries = message.entries or {}
			store.game = nil
		elseif typ == "game_aborted" then
			store.game = nil
		end

		dispatch(message)
	end

	function net.poll()
		while true do
			local event = net.inChannel:pop()
			if not event then
				break
			end

			if event.type == "message" then
				local message, err = protocol.decode(event.data)
				if message then
					handleMessage(message)
				else
					logError("could not decode server message: " .. tostring(err))
				end
			elseif event.type == "connected" then
				store.connection = "connected"
				dispatch({ type = "connected" })
			elseif event.type == "connect_failed" then
				store.connection = "disconnected"
				dispatch({ type = "connect_failed", message = event.message })
			elseif event.type == "disconnected" then
				store.connection = "disconnected"
				dispatch({ type = "disconnected", message = event.message })
			elseif event.type == "thread_error" then
				store.connection = "disconnected"
				dispatch({ type = "thread_error", message = event.message })
			end
		end
	end

	return net
end
