local protocol = {
	version = 4,
}

local function trim(s)
	if type(s) ~= "string" then
		return ""
	end

	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function runeLen(s)
	if utf8 and utf8.len then
		local ok, n = pcall(utf8.len, s)
		if ok and n then
			return n
		end
	end

	return #s
end

local function truncateRunes(s, max)
	if runeLen(s) <= max then
		return s
	end

	if utf8 and utf8.offset then
		local ok, i = pcall(utf8.offset, s, max + 1)
		if ok and i then
			return s:sub(1, i - 1)
		end
	end

	return s:sub(1, max)
end

function protocol.encode(msg)
	local ok, data = pcall(json.encode, msg)

	if not ok then
		return nil, data
	end

	return data
end

function protocol.decode(data)
	local ok, msg = pcall(json.decode, data)

	if not ok then
		return nil, msg
	end

	return msg
end

function protocol.parseAddress(input)
	input = trim(input)
	if input == "" then
		return nil, "Enter a server address."
	end

	local host, port = input:match("^(.-):(%d+)$")
	if host then
		host = trim(host)
		port = tonumber(port)
	else
		host = input
		port = 25656
	end

	if host == "" then
		return nil, "Enter a server address."
	end

	if not port or port < 1 or port > 65535 then
		return nil, "Port must be between 1 and 65535."
	end

	return host, port
end

local function sanitize(raw, max)
	local s = trim(raw)
	s = s:gsub("%c", " ")
	s = s:gsub("%s+", " ")
	return truncateRunes(s, max)
end

function protocol.sanitizeName(raw)
	return sanitize(raw, 24)
end

function protocol.sanitizeChat(raw)
	return sanitize(raw, 300)
end

function protocol.shortName(name, max)
	if type(name) ~= "string" then
		return ""
	end

	return truncateRunes(name, max or 10)
end

return protocol
