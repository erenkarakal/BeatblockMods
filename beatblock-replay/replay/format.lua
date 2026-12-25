local format = {}

format.magic = "BBRP"
format.version = 22
-- Per frame: beat f32, song time f32, wall time f32, angle u16 (x100),
-- mouse x u16, mouse y u16
format.stride = 18

local function u16le(value)
	value = math.floor(value) % 65536
	return string.char(value % 256, math.floor(value / 256))
end

local function u32le(value)
	value = math.floor(value) % 4294967296
	return string.char(
		value % 256,
		math.floor(value / 256) % 256,
		math.floor(value / 65536) % 256,
		math.floor(value / 16777216) % 256
	)
end

local function readU32(text, position)
	local a, b, c, d = text:byte(position, position + 3)
	if not d then
		return nil
	end
	return a + b * 256 + c * 65536 + d * 16777216
end

function format.encode(recording)
	local count = recording.n
	local blobSize = count * format.stride
	local buffer = ffi.new("uint8_t[?]", blobSize + 1)
	local pointer = ffi.cast("uint8_t *", buffer)

	if count > 0 then
		ffi.copy(pointer, recording.beat, 4 * count)
		ffi.copy(pointer + 4 * count, recording.src, 4 * count)
		ffi.copy(pointer + 8 * count, recording.time, 4 * count)
		ffi.copy(pointer + 12 * count, recording.ang, 2 * count)
		ffi.copy(pointer + 14 * count, recording.mx, 2 * count)
		ffi.copy(pointer + 16 * count, recording.my, 2 * count)
	end

	local blob = ffi.string(pointer, blobSize)

	local header = {
		fmt = format.version,
		mod = recording.modVersion,
		level = recording.meta.level,
		variant = recording.meta.variant,
		variantDisplay = recording.meta.variantDisplay,
		song = recording.meta.song,
		difficulty = recording.meta.difficulty,
		date = os.time(),
		duration = recording.duration,
		frames = count,
		startBeat = recording.startBeat,
		signature = recording.meta.signature,
		score = recording.meta.score,
		taps = recording.taps,
		judges = recording.judges,
		sounds = recording.sounds,
	}

	local headerText = json.encode(header)
	local data = format.magic
		.. u16le(format.version)
		.. u32le(#headerText)
		.. u32le(#blob)
		.. headerText
		.. blob

	return data, header
end

function format.readHeader(path)
	local info = love.filesystem.getInfo(path, "file")
	if not info then
		return nil
	end

	local file = love.filesystem.newFile(path)
	if not file or not file:open("r") then
		return nil
	end

	local prefix = file:read(14)
	if not prefix or #prefix < 14 or prefix:sub(1, 4) ~= format.magic then
		file:close()
		return nil
	end

	local version = prefix:byte(5) + prefix:byte(6) * 256
	if version ~= format.version then
		file:close()
		return nil, version
	end

	local headerLength = readU32(prefix, 7)
	local header = nil

	if headerLength and headerLength > 0 and headerLength < 8000000 then
		local text = file:read(headerLength)
		if text and #text == headerLength then
			header = json.decode(text)
		end
	end

	file:close()

	if not header then
		return nil, version
	end

	header.version = version
	return header
end

function format.read(path)
	local data = love.filesystem.read(path)
	if not data or #data < 14 or data:sub(1, 4) ~= format.magic then
		return nil
	end

	local version = data:byte(5) + data:byte(6) * 256
	if version ~= format.version then
		return nil
	end

	local headerLength = readU32(data, 7)
	local blobLength = readU32(data, 11)
	if not headerLength or not blobLength then
		return nil
	end

	local header = json.decode(data:sub(15, 14 + headerLength))
	if not header then
		return nil
	end

	local blob = data:sub(15 + headerLength, 14 + headerLength + blobLength)
	local count = math.floor(#blob / format.stride)

	local recording = {
		header = header,
		blob = blob,
		n = count,
		version = version,
	}

	local base = ffi.cast("const char *", blob)
	recording.beat = ffi.cast("const float *", base)
	recording.src = ffi.cast("const float *", base + 4 * count)
	recording.time = ffi.cast("const float *", base + 8 * count)
	recording.ang = ffi.cast("const uint16_t *", base + 12 * count)
	recording.mx = ffi.cast("const uint16_t *", base + 14 * count)
	recording.my = ffi.cast("const uint16_t *", base + 16 * count)

	return recording
end

return format
