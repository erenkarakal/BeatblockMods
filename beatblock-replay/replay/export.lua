local export = {}

export.active = false
export.pending = nil
export.progress = 0
export.notice = nil

local CAPTURE_WIDTH = 600
local CAPTURE_HEIGHT = 360

local Replay
local capture

local function saveDirectory()
	return love.filesystem.getSaveDirectory()
end

local function ensureDirectory(path)
	if not love.filesystem.getInfo(path, "directory") then
		love.filesystem.createDirectory(path)
	end
end

local function even(value)
	return math.floor(value / 2) * 2
end

local ENCODERS = {
	libx264 = { quality = "crf", preset = { "-preset", "veryfast" } },
	h264_nvenc = { quality = "cq", preset = { "-preset", "p5" } },
	h264_vulkan = {
		quality = "vulkan",
		preset = { "-usage", "record", "-content", "rendered", "-tune", "hq", "-async_depth", "4" },
		hardware = "vulkan",
	},
	h264_qsv = { quality = "global", preset = { "-preset", "medium" } },
	h264_amf = { quality = "qp", preset = { "-quality", "balanced" } },
	h264_vaapi = { quality = "qp", preset = {} },
	h264_videotoolbox = { quality = "q", preset = {} },
}

local ENCODER_ORDER = {
	"libx264",
	"h264_nvenc",
	"h264_vulkan",
	"h264_qsv",
	"h264_amf",
	"h264_vaapi",
	"h264_videotoolbox",
}

local function encoderSpec(name)
	return ENCODERS[name] or ENCODERS.libx264
end

-- Vulkan exposes every GPU on the machine, but video encode is only available on
-- some of them, so the device index has to be probed.
local function vulkanDeviceArg(index)
	if index == nil then
		return "vulkan=vk"
	end
	return "vulkan=vk:" .. tostring(index)
end

local function videoFilter(settings)
	local chain = {}

	local samples = settings.samples or 1
	if samples > 1 then
		chain[#chain + 1] = "tmix=frames=" .. samples
	end

	chain[#chain + 1] = "fps=" .. settings.targetFps

	if settings.band and settings.band > 0 then
		local cropWidth = math.floor(CAPTURE_HEIGHT * settings.band + 0.5)
		if cropWidth > CAPTURE_WIDTH then
			cropWidth = CAPTURE_WIDTH
		end
		local cropX = math.floor((CAPTURE_WIDTH - cropWidth) / 2)

		local bandWidth = even(settings.outWidth)
		local bandHeight = even(bandWidth * CAPTURE_HEIGHT / cropWidth + 0.5)
		if bandHeight > settings.outHeight then
			bandHeight = even(settings.outHeight)
			bandWidth = even(bandHeight * cropWidth / CAPTURE_HEIGHT)
		end

		chain[#chain + 1] = string.format("crop=%d:%d:%d:0", cropWidth, CAPTURE_HEIGHT, cropX)
		chain[#chain + 1] = string.format("scale=%d:%d:flags=neighbor", bandWidth, bandHeight)
		chain[#chain + 1] = string.format(
			"pad=%d:%d:%d:%d:color=black",
			settings.outWidth,
			settings.outHeight,
			math.floor((settings.outWidth - bandWidth) / 2),
			math.floor((settings.outHeight - bandHeight) / 2)
		)
	else
		-- Scale to fit the frame and pad the rest, keeping the game's 5:3 aspect
		-- (pillarboxed in a 16:9 video).
		chain[#chain + 1] = string.format(
			"scale=%d:%d:force_original_aspect_ratio=decrease:force_divisible_by=2:flags=neighbor",
			settings.outWidth,
			settings.outHeight
		)
		chain[#chain + 1] = string.format(
			"pad=%d:%d:(ow-iw)/2:(oh-ih)/2:color=black",
			settings.outWidth,
			settings.outHeight
		)
	end

	if encoderSpec(settings.encoder).hardware == "vulkan" then
		chain[#chain + 1] = "format=nv12"
		chain[#chain + 1] = "hwupload"
	else
		chain[#chain + 1] = "format=yuv420p"
	end

	return table.concat(chain, ",")
end


local function encodeArgs(settings)
	local encoder = settings.encoder
	if not ENCODERS[encoder] then
		encoder = "libx264"
	end
	local spec = ENCODERS[encoder]

	local args = { "-c:v", encoder }
	for _, value in ipairs(spec.preset) do
		args[#args + 1] = value
	end

	local quality = tostring(settings.quality or 18)
	local mode = settings.rateControl or "quality"
	local bitrate = math.max(100000, math.floor((settings.bitrateMbps or 10) * 1000000))

	if spec.quality == "vulkan" then
		if mode == "bitrate" then
			args[#args + 1] = "-rc_mode"
			args[#args + 1] = "cbr"
			args[#args + 1] = "-b:v"
			args[#args + 1] = tostring(bitrate)
		elseif mode == "qualityMax" then
			args[#args + 1] = "-rc_mode"
			args[#args + 1] = "vbr"
			args[#args + 1] = "-b:v"
			args[#args + 1] = tostring(bitrate)
			args[#args + 1] = "-maxrate"
			args[#args + 1] = tostring(bitrate)
			args[#args + 1] = "-bufsize"
			args[#args + 1] = tostring(bitrate * 2)
		else
			args[#args + 1] = "-rc_mode"
			args[#args + 1] = "cqp"
			args[#args + 1] = "-qp"
			args[#args + 1] = quality
		end
	elseif mode == "bitrate" then
		args[#args + 1] = "-b:v"
		args[#args + 1] = tostring(bitrate)
		args[#args + 1] = "-maxrate"
		args[#args + 1] = tostring(bitrate)
		args[#args + 1] = "-bufsize"
		args[#args + 1] = tostring(bitrate * 2)
	elseif spec.quality == "crf" then
		args[#args + 1] = "-crf"
		args[#args + 1] = quality
	elseif spec.quality == "cq" then
		args[#args + 1] = "-rc"
		args[#args + 1] = "vbr"
		args[#args + 1] = "-cq"
		args[#args + 1] = quality
		args[#args + 1] = "-b:v"
		args[#args + 1] = mode == "quality" and "0" or tostring(bitrate)
	elseif spec.quality == "global" then
		args[#args + 1] = "-global_quality"
		args[#args + 1] = quality
	elseif spec.quality == "q" then
		args[#args + 1] = "-q:v"
		args[#args + 1] = quality
	else
		args[#args + 1] = "-rc"
		args[#args + 1] = "cqp"
		args[#args + 1] = "-qp_i"
		args[#args + 1] = quality
		args[#args + 1] = "-qp_p"
		args[#args + 1] = quality
	end

	if mode == "qualityMax" then
		-- QSV only enforces maxrate as a cap when a bitrate target is set.
		if spec.quality == "global" then
			args[#args + 1] = "-b:v"
			args[#args + 1] = tostring(bitrate)
		end
		args[#args + 1] = "-maxrate"
		args[#args + 1] = tostring(bitrate)
		args[#args + 1] = "-bufsize"
		args[#args + 1] = tostring(bitrate * 2)
	end

	args[#args + 1] = "-pix_fmt"
	args[#args + 1] = "yuv420p"
	args[#args + 1] = "-colorspace"
	args[#args + 1] = "bt709"
	args[#args + 1] = "-color_primaries"
	args[#args + 1] = "bt709"
	args[#args + 1] = "-color_trc"
	args[#args + 1] = "bt709"

	return args
end

local function buildArguments(settings, videoPath, audioPath, renderFps, audioRate)
	local args = {
		"-y",
		"-hide_banner",
		"-loglevel", "error",
	}

	if encoderSpec(settings.encoder).hardware == "vulkan" then
		args[#args + 1] = "-init_hw_device"
		args[#args + 1] = vulkanDeviceArg(export.vulkanDevice)
	end

	args[#args + 1] = "-f"
	args[#args + 1] = "rawvideo"
	args[#args + 1] = "-pix_fmt"
	args[#args + 1] = "rgba"
	args[#args + 1] = "-s"
	args[#args + 1] = CAPTURE_WIDTH .. "x" .. CAPTURE_HEIGHT
	args[#args + 1] = "-r"
	args[#args + 1] = tostring(renderFps)
	args[#args + 1] = "-i"
	args[#args + 1] = "pipe:0"

	if audioPath then
		args[#args + 1] = "-f"
		args[#args + 1] = "f32le"
		args[#args + 1] = "-ar"
		args[#args + 1] = tostring(audioRate or 48000)
		args[#args + 1] = "-ac"
		args[#args + 1] = "2"
		args[#args + 1] = "-i"
		args[#args + 1] = audioPath
	end

	args[#args + 1] = "-filter:v"
	args[#args + 1] = videoFilter(settings)
	args[#args + 1] = "-map"
	args[#args + 1] = "0:v:0"

	if audioPath then
		args[#args + 1] = "-map"
		args[#args + 1] = "1:a:0"
	else
		args[#args + 1] = "-an"
	end

	for _, value in ipairs(encodeArgs(settings)) do
		args[#args + 1] = value
	end

	if audioPath then
		args[#args + 1] = "-c:a"
		args[#args + 1] = "aac"
		args[#args + 1] = "-b:a"
		args[#args + 1] = (settings.audioBitrate or 320) .. "k"
		args[#args + 1] = "-shortest"
	end

	args[#args + 1] = "-movflags"
	args[#args + 1] = "+faststart"
	args[#args + 1] = videoPath

	return args
end

local function readText(path)
	local handle = io.open(path, "rb")
	if not handle then
		return nil
	end
	local text = handle:read("*a")
	handle:close()
	return text
end

local function failureReason(logPath)
	local text = readText(logPath)
	if not text then
		return nil
	end

	for line in text:gmatch("[^\r\n]+") do
		line = line:gsub("^%[[^%]]*%]%s*", ""):gsub("%s+$", "")
		if line ~= "" then
			return line
		end
	end

	return nil
end

local function probeEncoder(name, logPath, vulkanDevice)
	local spec = encoderSpec(name)
	local args = { "-hide_banner", "-loglevel", "error" }

	if spec.hardware == "vulkan" then
		args[#args + 1] = "-init_hw_device"
		args[#args + 1] = vulkanDeviceArg(vulkanDevice)
	end

	args[#args + 1] = "-f"
	args[#args + 1] = "lavfi"
	args[#args + 1] = "-i"
	args[#args + 1] = "color=c=black:s=64x64:d=0.1"

	if spec.hardware == "vulkan" then
		args[#args + 1] = "-vf"
		args[#args + 1] = "format=nv12,hwupload"
	end

	args[#args + 1] = "-frames:v"
	args[#args + 1] = "1"
	args[#args + 1] = "-c:v"
	args[#args + 1] = name
	args[#args + 1] = "-f"
	args[#args + 1] = "null"
	args[#args + 1] = "-"

	local pipe = Replay.ffmpeg.spawn(Replay.ffmpegPath, args, logPath)
	if not pipe then
		return false, "could not start ffmpeg"
	end
	if pipe:close() == 0 then
		return true
	end
	return false, failureReason(logPath)
end

function export.prepareEncoders()
	if export.encoders then
		return export.encoders
	end

	export.encoders = { "libx264" }
	if not Replay.ffmpegPath then
		return export.encoders
	end

	ensureDirectory("Exports")
	ensureDirectory("Exports/tmp")
	local logPath = saveDirectory() .. "/Exports/tmp/encoders.log"

	local pipe = Replay.ffmpeg.spawn(Replay.ffmpegPath, { "-hide_banner", "-encoders" }, logPath)
	local listed = {}
	if pipe then
		pipe:close()
		local text = readText(logPath) or ""
		for _, name in ipairs(ENCODER_ORDER) do
			if text:find(name, 1, true) then
				listed[#listed + 1] = name
			end
		end
	end

	export.encoderNotes = {}

	for index = #listed, 1, -1 do
		local name = listed[index]
		if name ~= "libx264" then
			local spec = encoderSpec(name)
			local ok, reason

			if spec.hardware == "vulkan" then
				for device = 0, 3 do
					local deviceOk, deviceReason = probeEncoder(name, logPath, device)
					if deviceOk then
						ok = true
						export.vulkanDevice = device
						break
					end
					reason = reason or deviceReason
				end
			else
				ok, reason = probeEncoder(name, logPath)
			end

			if not ok then
				table.remove(listed, index)
				export.encoderNotes[name] = reason or "probe failed"
				log("encoder " .. name .. " unavailable: " .. tostring(reason), "BREPLAY")
			end
		end
	end

	if #listed > 0 then
		export.encoders = listed
	end
	log("export encoders: " .. table.concat(export.encoders, ", "), "BREPLAY")

	os.remove(logPath)
	return export.encoders
end

function export.describe(settings)
	local renderFps = (settings.targetFps or 60) * (settings.samples or 1)
	local args = buildArguments(settings, "output.mp4", "audio.f32", renderFps, 48000)
	local parts = { Replay.ffmpegPath or "ffmpeg" }
	for _, arg in ipairs(args) do
		if arg:find('[%s"]') then
			parts[#parts + 1] = '"' .. arg .. '"'
		else
			parts[#parts + 1] = arg
		end
	end
	return table.concat(parts, " ")
end

local function drawCapture()
	local originalSetCanvas = love.graphics.setCanvas

	love.graphics.setCanvas = function(...)
		if select("#", ...) == 0 then
			originalSetCanvas(capture)
			return
		end
		return originalSetCanvas(...)
	end

	local scale, offsetX, offsetY = shuv.scale, shuv.xoffset, shuv.yoffset
	shuv.scale, shuv.xoffset, shuv.yoffset = 1, 0, 0

	-- The game's final no-argument setCanvas() is redirected into the capture, and
	-- shuv.scale is forced to 1 so the captured frame is exactly 600x360.
	originalSetCanvas(capture)
	love.graphics.clear(0, 0, 0, 1)
	export.capturing = true
	cs:draw()
	export.capturing = false

	local track = Replay.playback.track
	if export.settings.cursor then
		Replay.cursor.draw(track.recording, track.index, track.frac, export.settings.cursorScale)
	end

	shuv.scale, shuv.xoffset, shuv.yoffset = scale, offsetX, offsetY
	love.graphics.setCanvas = originalSetCanvas
	originalSetCanvas()
end

local GRADE_NAMES = {
	perfect = "PERFECT",
	what = "WHAT",
	almost = "ALMOST",
	s = "S",
	a = "A",
	b = "B",
	c = "C",
	d = "D",
	f = "F",
}

local GRADE_MODIFIERS = {
	plus = "+",
	minus = "-",
	none = "",
}

local function buildCard(header)
	header = header or {}
	local score = header.score or {}

	local maxHits = tonumber(score.maxHits) or 0
	local misses = tonumber(score.misses) or 0
	local barelies = tonumber(score.barelies) or 0

	-- Matches the results screen's formula: a barely-timed hit counts as a quarter
	-- of a miss.
	local pct
	if maxHits > 0 then
		pct = ((maxHits - misses - barelies / 4) / maxHits) * 100
		pct = math.floor(pct * 100) / 100
	else
		pct = tonumber(score.pct) or 0
	end
	pct = math.max(0, math.min(100, pct))

	local letter, modifier = GameManager:gradeCalc(pct)
	if (misses + barelies) == 1 then
		letter, modifier = "almost", "none"
	end

	return {
		song = header.song,
		variant = header.variantDisplay or header.variant,
		pct = pct,
		grade = (GRADE_NAMES[letter] or string.upper(tostring(letter)))
			.. (GRADE_MODIFIERS[modifier] or ""),
		hits = tonumber(score.hits) or 0,
		misses = misses,
		maxCombo = tonumber(score.maxCombo) or 0,
	}
end

-- Keep the cut on a UTF-8 character boundary; LÖVE errors on invalid text.
local function fitCardText(text, maxWidth, scale)
	local font = love.graphics.getFont()
	if font:getWidth(text) * scale <= maxWidth then
		return text
	end

	local suffix = "..."
	local budget = maxWidth - font:getWidth(suffix) * scale
	local cut = #text

	while cut > 0 do
		while cut > 0 do
			local nextByte = text:byte(cut + 1) or 0
			if nextByte < 0x80 or nextByte > 0xBF then
				break
			end
			cut = cut - 1
		end

		if font:getWidth(text:sub(1, cut)) * scale <= budget then
			return text:sub(1, cut) .. suffix
		end
		cut = cut - 1
	end

	return suffix
end

local function cardText(text, x, y, scale, align)
	local font = love.graphics.getFont()
	local width = font:getWidth(text) * scale

	if align == "center" then
		x = x - width / 2
	elseif align == "right" then
		x = x - width
	end
	x = math.floor(x + 0.5)

	local offsets = {
		{ -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
		{ -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 },
	}

	love.graphics.setColor(0, 0, 0, 1)
	for _, offset in ipairs(offsets) do
		love.graphics.print(text, x + offset[1] * scale, y + offset[2] * scale, 0, scale, scale)
	end

	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.print(text, x, y, 0, scale, scale)
end

local function drawResultsCard()
	if not export.cardReady then
		love.graphics.push("all")
		love.graphics.setCanvas(export.lastFrame)
		love.graphics.setShader()
		love.graphics.setBlendMode("alpha", "alphamultiply")
		love.graphics.setColor(1, 1, 1, 1)
		love.graphics.clear(0, 0, 0, 1)
		love.graphics.draw(capture)
		love.graphics.pop()
		export.cardReady = true
	end

	love.graphics.push("all")
	love.graphics.setCanvas(capture)
	love.graphics.setShader()
	love.graphics.setBlendMode("alpha", "alphamultiply")
	love.graphics.setLineStyle("rough")
	love.graphics.setLineWidth(1)
	love.graphics.setScissor()
	love.graphics.setStencilTest()
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.clear(0, 0, 0, 1)
	love.graphics.draw(export.lastFrame)

	love.graphics.setColor(0, 0, 0, 0.78)
	love.graphics.rectangle("fill", 0, 0, CAPTURE_WIDTH, CAPTURE_HEIGHT)

	local font = fonts.digitalDisco
	local filterMin, filterMag = font:getFilter()
	font:setFilter("nearest", "nearest")
	love.graphics.setFont(font)

	local card = export.card or {}

	cardText("RESULTS", 300, 68, 2, "center")

	love.graphics.setColor(0, 0, 0, 1)
	love.graphics.rectangle("fill", 180, 94, 240, 3)
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.rectangle("fill", 181, 95, 238, 1)

	cardText(fitCardText(card.song or "replay", 460, 1), 300, 110, 1, "center")
	if card.variant then
		cardText(fitCardText(tostring(card.variant), 460, 1), 300, 126, 1, "center")
	end

	cardText(card.grade or "", 300, 150, 4, "center")
	cardText(string.format("%.2f%%", card.pct or 0), 300, 206, 2, "center")
	cardText(string.format("HITS %d    MISSES %d    MAX COMBO %d",
		card.hits or 0, card.misses or 0, card.maxCombo or 0), 300, 250, 1, "center")

	font:setFilter(filterMin, filterMag)
	love.graphics.pop()
end

local function removeFile(path)
	if path then
		os.remove(path)
	end
end
local function fileExists(path)
	if not path then
		return false
	end
	local handle = io.open(path, "rb")
	if not handle then
		return false
	end
	handle:close()
	return true
end

local function ensureSongData(state)
	if state.soundData then
		return
	end

	local level = state.level
	if not level or not level.events then
		return
	end

	for _, event in ipairs(level.events) do
		if event.type == "play" then
			if event.file and event.file ~= "" then
				local ok, data = pcall(love.sound.newSoundData, (cLevel or "") .. event.file)
				if ok and data then
					state.soundData = data
					state.preloadSoundData = { path = event.file, data = data }
					log("export: preloaded " .. event.file, "BREPLAY")
				end
			end
			return
		end
	end
end

function export.start(recording, settings)
	local state = cs
	if not state or state.name ~= "Game" then
		return
	end

	-- A level's play event can fire well after the level starts, and the mix needs
	-- the song before that, so load it here if the event has not run yet.
	ensureSongData(state)

	if not capture then
		capture = love.graphics.newCanvas(CAPTURE_WIDTH, CAPTURE_HEIGHT)
		capture:setFilter("nearest", "nearest")
	end

	export.active = true
	export.cancel = false
	export.cancelRequested = false
	export.exitPending = false
	export.finishing = false
	export.frame = 0
	export.progress = 0
	export.recording = recording
	export.settings = settings

	local duration = Replay.util.duration(recording)
	local resultsSeconds = math.max(0, tonumber(settings.resultsSeconds) or 0)

	export.duration = duration
	export.resultsSeconds = resultsSeconds
	export.gameFrames = math.max(1, math.floor(duration * settings.targetFps + 0.5))
	export.resultsFrames = math.floor(resultsSeconds * settings.targetFps + 0.5)
	export.outFrames = export.gameFrames + export.resultsFrames
	export.samples = math.max(1, settings.samples or 1)
	export.renderFps = settings.targetFps * export.samples
	export.subframe = 0
	export.card = buildCard(recording.header)
	export.cardReady = false

	if not export.lastFrame then
		export.lastFrame = love.graphics.newCanvas(CAPTURE_WIDTH, CAPTURE_HEIGHT)
		export.lastFrame:setFilter("nearest", "nearest")
	end

	ensureDirectory("Exports")
	ensureDirectory("Exports/tmp")

	local stamp = os.date("%Y-%m-%d %H-%M-%S")
	local name = stamp .. ".mp4"
	local suffix = 2
	while love.filesystem.getInfo("Exports/" .. name) do
		name = stamp .. " (" .. suffix .. ").mp4"
		suffix = suffix + 1
	end

	export.videoPath = saveDirectory() .. "/Exports/" .. name
	export.videoName = name
	export.audioPath = saveDirectory() .. "/Exports/tmp/" .. stamp .. ".mix.raw"
	export.logPath = saveDirectory() .. "/Exports/tmp/" .. stamp .. ".log"

	local audioOk, audioBytes, audioRate = Replay.audio.buildMix(recording, export.audioPath, duration + resultsSeconds, settings)
	if not audioOk then
		removeFile(export.audioPath)
		export.audioPath = nil
	end

	local args = buildArguments(settings, export.videoPath, export.audioPath, export.renderFps, audioRate)
	local pipe, err = Replay.ffmpeg.spawn(Replay.ffmpegPath, args, export.logPath)
	if not pipe then
		export.active = false
		export.notice = "could not start ffmpeg: " .. tostring(err)
		if export.audioPath then
			removeFile(export.audioPath)
		end
		return
	end

	export.pipe = pipe

	log("export start: " .. settings.outWidth .. "x" .. settings.outHeight
		.. " @" .. tostring(settings.targetFps)
		.. " render=" .. tostring(export.renderFps)
		.. " frames=" .. tostring(export.outFrames)
		.. " results=" .. tostring(resultsSeconds) .. "s", "BREPLAY")
	log("export command: " .. export.describe(settings), "BREPLAY")

	local originalDelta = love.timer.getDelta
	love.timer.getDelta = function()
		return 1 / export.renderFps
	end
	export.originalDelta = originalDelta

	Replay.playback.exporting = true
end

local function finish(cancelled)
	if export.finishing then
		return
	end
	export.finishing = true

	export.active = false

	local code = 0

	if export.pipe then
		local pipe = export.pipe
		export.pipe = nil
		if cancelled then
			pipe:kill()
			code = -1
		else
			code = pipe:close() or 0
		end
	end

	if export.originalDelta then
		love.timer.getDelta = export.originalDelta
		export.originalDelta = nil
	end

	if export.audioPath then
		removeFile(export.audioPath)
		export.audioPath = nil
	end

	if cancelled then
		removeFile(export.videoPath)
		export.notice = "export cancelled"
	elseif code ~= 0 or not fileExists(export.videoPath) then
		removeFile(export.videoPath)
		export.notice = "ffmpeg failed (code " .. tostring(code) .. "), see " .. tostring(export.logPath)
	else
		removeFile(export.logPath)
		export.notice = "exported " .. export.videoName
	end

	export.videoPath = nil
	export.videoName = nil
	export.logPath = nil
	export.recording = nil
	export.card = nil
	export.cardReady = false
	export.lastResult = export.notice
	export.finishing = false
	export.exitPending = true
end

function export.tick()
	if not export.active then
		return
	end

	if export.cancelRequested or maininput:pressed("back") then
		finish(true)
		return
	end

	local deadline = love.timer.getTime() + 0.2

	repeat
		if export.frame >= export.outFrames then
			finish(false)
			return
		end

		local dt = 60 / export.renderFps
		local gameplay = export.frame < export.gameFrames

		for _ = 1, export.samples do
			if gameplay then
				cs:update(dt)
			end

			if export.cancelRequested or maininput:pressed("back") then
				finish(true)
				return
			end

			if gameplay then
				drawCapture()
			else
				drawResultsCard()
			end

			local okay, err = export.pipe:write(capture:newImageData():getString())
			if not okay then
				finish(false)
				export.notice = "ffmpeg stopped accepting frames: " .. tostring(err)
				return
			end
		end

		export.frame = export.frame + 1
		export.progress = export.frame / export.outFrames
	until love.timer.getTime() >= deadline
end

-- The export UI is drawn after the game's own draw, outside the palette and
-- accessibility shaders, so the level's palette cannot tint it.
local function outlinedPrint(text, y, scale)
	local font = love.graphics.getFont()
	local width = font:getWidth(text) * scale
	local x = math.floor((project.res.x - width) / 2 + 0.5)
	local offsets = {
		{ -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
		{ -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 },
	}

	love.graphics.setColor(0, 0, 0, 1)
	for _, offset in ipairs(offsets) do
		love.graphics.print(text, x + offset[1] * scale, y + offset[2] * scale, 0, scale, scale)
	end

	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.print(text, x, y, 0, scale, scale)
end

function export.drawOverlay()
	local progress = math.max(0, math.min(1, export.progress or 0))
	local frame = math.min(export.frame or 0, export.outFrames or 0)
	local total = export.outFrames or 0
	local dots = math.floor(love.timer.getTime() * 3) % 3 + 1

	local font = fonts.digitalDisco
	local filterMin, filterMag = font:getFilter()
	font:setFilter("nearest", "nearest")

	love.graphics.push("all")
	love.graphics.origin()
	love.graphics.setCanvas()
	love.graphics.setShader()
	love.graphics.setBlendMode("alpha", "alphamultiply")
	love.graphics.setLineStyle("rough")
	love.graphics.setLineWidth(1)
	love.graphics.setScissor()
	love.graphics.setStencilTest()
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.setFont(font)
	love.graphics.translate(shuv.xoffset or 0, shuv.yoffset or 0)
	love.graphics.scale(shuv.scale or 1)

	outlinedPrint("EXPORTING" .. string.rep(".", dots), 132, 2)

	local percent = math.floor(progress * 100 + 0.5)
	outlinedPrint(string.format("%d%%   %d / %d frames", percent, frame, total), 168, 1)

	local barWidth = 200
	local barHeight = 6
	local barX = math.floor((project.res.x - barWidth) / 2)
	local barY = 188

	love.graphics.setColor(0, 0, 0, 1)
	love.graphics.rectangle("fill", barX - 2, barY - 2, barWidth + 4, barHeight + 4)

	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.rectangle("fill", barX, barY, math.floor(barWidth * progress + 0.5), barHeight)
	love.graphics.rectangle("line", barX, barY, barWidth, barHeight)

	outlinedPrint("ESC cancels", 204, 1)

	love.graphics.pop()
	font:setFilter(filterMin, filterMag)
end

function export.install(replayModule)
	Replay = replayModule

	local originalUpdate = love.update
	love.update = function(dt)
		if export.active then
			export.tick()
			return
		end

		local result = originalUpdate(dt)

		-- Exit the replay on a normal update rather than inside export.tick(), so
		-- imgui has a live frame when the Replays state draws. A state swap during
		-- export would run love.draw without NewFrame.
		if export.exitPending then
			export.exitPending = false
			Replay.playback.exporting = false
			Replay.playback.exit()
		end

		return result
	end

	local originalDraw = love.draw
	love.draw = function(...)
		local result = originalDraw(...)
		if export.active then
			export.drawOverlay()
		end
		return result
	end

	local originalKeypressed = love.keypressed
	love.keypressed = function(key, ...)
		if export.active and key == "escape" then
			export.cancelRequested = true
			return
		end
		return originalKeypressed(key, ...)
	end

	-- Audio is mixed offline. Creating hundreds of throwaway sources would only
	-- stress OpenAL.
	local originalPlay = te.play
	te.play = function(...)
		if export.active then
			return
		end
		return originalPlay(...)
	end
end

return export
