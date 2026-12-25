-- network worker thread
--
-- owns the only LuaSocket object. the main thread communicates over two love.thread channels:
-- * bbmp_out: {type="connect", host, port} | {type="send", data} | {type="disconnect"}
-- * bbmp_in:  {type="connected"} | {type="connect_failed", message}
--             {type="message", data} | {type="disconnected", message}
--
-- frames are uint32 big-endian length + JSON payload
--
local socket = require("socket")

local inCh = love.thread.getChannel("bbmp_in")
local outCh = love.thread.getChannel("bbmp_out")

local MAX_FRAME = 256 * 1024
local MAX_BUFFER = 512 * 1024
local IDLE_TIMEOUT = 75

local tcp = nil
local connected = false
local recvBuf = ""
local sendQueue = {}
local lastReceive = 0

local function push(event)
	inCh:push(event)
end

local function u32be(n)
	return string.char(
		math.floor(n / 16777216) % 256,
		math.floor(n / 65536) % 256,
		math.floor(n / 256) % 256,
		n % 256
	)
end

local function readU32(s, i)
	local b1, b2, b3, b4 = s:byte(i, i + 3)
	if not b4 then
		return nil
	end
	return ((b1 * 256 + b2) * 256 + b3) * 256 + b4
end

local function closeSocket(message, silent)
	if tcp then
		pcall(function()
			tcp:close()
		end)
		tcp = nil
	end
	recvBuf = ""
	sendQueue = {}
	if connected then
		connected = false
		if not silent then
			push({ type = "disconnected", message = message or "connection closed" })
		end
	end
end

local function flush()
	if not tcp then
		return
	end

	while #sendQueue > 0 do
		local data = sendQueue[1]
		local sent, err, last = tcp:send(data)
		if sent and sent > 0 then
			table.remove(sendQueue, 1)
		elseif sent == 0 then
			break
		elseif err == "timeout" then
			if last and last > 0 then
				sendQueue[1] = data:sub(last + 1)
			end
			break
		else
			closeSocket("send failed: " .. tostring(err))
			return
		end
	end
end

local function parseFrames()
	while #recvBuf >= 4 do
		local n = readU32(recvBuf, 1)
		if not n or n == 0 or n > MAX_FRAME then
			closeSocket("invalid frame")
			return
		end
		if #recvBuf < 4 + n then
			return
		end

		local payload = recvBuf:sub(5, 4 + n)
		recvBuf = recvBuf:sub(5 + n)
		push({ type = "message", data = payload })
	end
end

local function readAvailable()
	if not tcp then
		return
	end

	local data, err, partial = tcp:receive(4096)
	local chunk = data or partial
	if chunk and #chunk > 0 then
		recvBuf = recvBuf .. chunk
		lastReceive = socket.gettime()
	end

	if err == "closed" then
		closeSocket("server closed the connection")
		return
	end
	if err and err ~= "timeout" then
		closeSocket("receive failed: " .. tostring(err))
		return
	end
	if #recvBuf > MAX_BUFFER then
		closeSocket("receive buffer overflow")
		return
	end

	parseFrames()
end

local function connect(host, port)
	-- close the old socket silently, a reconnect must not surface as a disconnect on the new connection.
	closeSocket(nil, true)

	tcp = socket.tcp()
	if not tcp then
		push({ type = "connect_failed", message = "could not create a socket" })
		return
	end

	tcp:settimeout(4)
	local ok, err = tcp:connect(host, port)
	if not ok then
		pcall(function()
			tcp:close()
		end)
		tcp = nil
		push({ type = "connect_failed", message = tostring(err or "connection failed") })
		return
	end

	tcp:settimeout(0)
	pcall(function()
		tcp:setoption("tcp-nodelay", true)
	end)

	connected = true
	recvBuf = ""
	sendQueue = {}
	lastReceive = socket.gettime()
	push({ type = "connected" })
end

local function step()
	-- drain events first so a connect and the following hello are processed in the same tick.
	while true do
		local cmd = outCh:pop()
		if not cmd then
			break
		end

		if cmd.type == "connect" then
			connect(cmd.host, cmd.port)
		elseif cmd.type == "send" then
			if tcp and cmd.data then
				table.insert(sendQueue, u32be(#cmd.data) .. cmd.data)
			end
		elseif cmd.type == "disconnect" then
			closeSocket("client disconnected")
		end
	end

	if tcp then
		local ok, readable, writable = pcall(socket.select, { tcp }, { tcp }, 0.02)
		if not ok or type(readable) ~= "table" or type(writable) ~= "table" then
			closeSocket("select failed")
			return
		end

		if readable and #readable > 0 then
			readAvailable()
		end
		if tcp and writable and #writable > 0 then
			flush()
		end
		if tcp and (socket.gettime() - lastReceive) > IDLE_TIMEOUT then
			closeSocket("server timed out")
		end
	else
		socket.sleep(0.01)
	end
end

local ok, err = xpcall(function()
	while true do
		step()
	end
end, function(e)
	return tostring(e)
end)

if not ok then
	push({ type = "thread_error", message = tostring(err) })
end
