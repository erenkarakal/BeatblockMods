local Replay = _G.BeatblockReplay
local format = Replay.format

local library = {}

library.directory = "Replays"

function library.ensureDirectory()
	if not love.filesystem.getInfo(library.directory, "directory") then
		love.filesystem.createDirectory(library.directory)
	end
end

function library.list()
	library.ensureDirectory()

	local entries = {}

	for _, name in ipairs(love.filesystem.getDirectoryItems(library.directory)) do
		if name:sub(-4):lower() == ".bbr" then
			local path = library.directory .. "/" .. name
			local header = format.readHeader(path)
			if header then
				table.insert(entries, { file = name, path = path, header = header })
			end
		end
	end

	table.sort(entries, function(a, b)
		local aDate = tonumber(a.header.date) or 0
		local bDate = tonumber(b.header.date) or 0
		if aDate ~= bDate then
			return aDate > bDate
		end

		local aBase, aSuffix = a.file:match("^(.-) %((%d+)%)%.bbr$")
		local bBase, bSuffix = b.file:match("^(.-) %((%d+)%)%.bbr$")
		aBase = aBase or a.file
		bBase = bBase or b.file
		if aBase == bBase then
			return (tonumber(aSuffix) or 1) > (tonumber(bSuffix) or 1)
		end
		return a.file > b.file
	end)

	return entries
end

local function uniqueName()
	local base = os.date("%Y-%m-%d %H-%M-%S")
	local name = base .. ".bbr"
	local suffix = 2

	while love.filesystem.getInfo(library.directory .. "/" .. name) do
		name = base .. " (" .. suffix .. ").bbr"
		suffix = suffix + 1
	end

	return name
end

function library.save(recording)
	library.ensureDirectory()

	local data, header = format.encode(recording)
	local name = uniqueName()
	local path = library.directory .. "/" .. name

	local ok, err = love.filesystem.write(path, data)
	if not ok then
		return false, err
	end

	return true, { file = name, path = path, header = header }
end

function library.remove(file)
	return love.filesystem.remove(library.directory .. "/" .. file)
end

return library
