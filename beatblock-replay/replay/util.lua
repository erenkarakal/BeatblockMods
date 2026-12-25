local util = {}

function util.signature(events)
	if not events then
		return "none"
	end

	local hash = 5381
	local checked = 0

	for _, event in ipairs(events) do
		local time = tonumber(event.time) or 0
		local angle = tonumber(event.angle) or 0
		local kind = event.type or "?"
		local weight = time * 7 + angle * 13 + #kind
		for i = 1, #kind do
			weight = weight + string.byte(kind, i) * i
		end
		hash = (hash * 31 + weight) % 2147483647
		checked = checked + 1
		if checked >= 100000 then
			break
		end
	end

	return string.format("%08x", hash)
end

function util.formatDuration(seconds)
	seconds = math.max(0, math.floor(tonumber(seconds) or 0))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

function util.formatDate(unix)
	if not unix then
		return "?"
	end
	return os.date("%Y-%m-%d %H:%M", unix)
end

function util.openDirectory(path)
	love.filesystem.createDirectory(path)

	local full = love.filesystem.getSaveDirectory() .. "/" .. path
	full = full:gsub("\\", "/")

	local url = "file:///" .. full:gsub("([^%w%._~:/%-])", function(character)
		return string.format("%%%02X", string.byte(character))
	end)

	love.system.openURL(url)
end

function util.duration(recording)
	local count = recording.n
	if count > 0 then
		local duration = recording.time[count - 1]
		if duration > 0 then
			return duration
		end
	end

	return tonumber(recording.header.duration) or (count / 60)
end

return util
