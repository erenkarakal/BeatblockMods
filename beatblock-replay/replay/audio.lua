local audio = {}

local RATE = 48000
local CHANNELS = 2

local cache = setmetatable({}, { __mode = "k" })

local function soundToSamples(soundData)
	local cached = cache[soundData]
	if cached then
		return cached
	end

	local channels = soundData:getChannelCount()
	local rate = soundData:getSampleRate()
	local frames = soundData:getSampleCount()
	local total = frames * channels
	local data = ffi.new("float[?]", total + 1)

	local raw = nil
	if type(soundData.getString) == "function" then
		raw = soundData:getString()
	end

	if raw and soundData:getBitDepth() == 16 and #raw >= total * 2 then
		local pointer = ffi.cast("const int16_t *", raw)
		for i = 0, total - 1 do
			data[i] = pointer[i] / 32768
		end
	else
		for i = 0, frames - 1 do
			for channel = 0, channels - 1 do
				data[i * channels + channel] = soundData:getSample(i, channel)
			end
		end
	end

	local result = {
		data = data,
		frames = frames,
		channels = channels,
		rate = rate,
	}

	cache[soundData] = result
	return result
end

-- Resample once per target rate and cache the result on the sample. Linear
-- interpolation avoids the audible aliasing of nearest-neighbour sampling.
local function resampleToOutput(samples, targetRate)
	if samples.output and samples.output.rate == targetRate then
		return samples.output
	end

	if samples.rate == targetRate or samples.frames < 1 then
		samples.output = samples
		return samples
	end

	local channels = samples.channels
	local inputFrames = samples.frames
	local outputFrames = math.floor(inputFrames * targetRate / samples.rate)
	if outputFrames < 1 then
		samples.output = samples
		return samples
	end

	local data = ffi.new("float[?]", outputFrames * channels + 1)
	local step = samples.rate / targetRate
	local position = 0

	for i = 0, outputFrames - 1 do
		local index = math.floor(position)
		local frac = position - index
		local nextIndex = index + 1
		if nextIndex >= inputFrames then
			nextIndex = inputFrames - 1
		end

		for channel = 0, channels - 1 do
			local a = samples.data[index * channels + channel]
			local b = samples.data[nextIndex * channels + channel]
			data[i * channels + channel] = a + (b - a) * frac
		end

		position = position + step
	end

	samples.output = {
		data = data,
		frames = outputFrames,
		channels = channels,
		rate = targetRate,
	}

	return samples.output
end

local function findClip(name)
	if not name then
		return nil
	end

	if name:sub(1, 6) == "level:" then
		local key = name:sub(7)
		if cs and cs.soundEffects then
			return cs.soundEffects[key]
		end
		return nil
	end

	local node = sounds
	for part in name:gmatch("[^.]+") do
		if type(node) ~= "table" then
			return nil
		end
		node = node[part] or node[tonumber(part)]
	end

	return node
end

local function beatToTime(recording, beat)
	local count = recording.n
	if count < 2 then
		return 0
	end

	local low, high = 0, count - 1
	while low < high - 1 do
		local middle = math.floor((low + high) / 2)
		if recording.beat[middle] <= beat then
			low = middle
		else
			high = middle
		end
	end

	local from = recording.beat[low]
	local to = recording.beat[high]
	local frac = 0
	if to > from then
		frac = (beat - from) / (to - from)
		if frac < 0 then
			frac = 0
		elseif frac > 1 then
			frac = 1
		end
	end

	local times = recording.time
	return times[low] + (times[high] - times[low]) * frac
end

local function writeRaw(path, buffer, bytes)
	local handle, err = io.open(path, "wb")
	if not handle then
		return false, err
	end

	local pointer = ffi.cast("uint8_t *", buffer)
	local chunk = 1048576
	local offset = 0

	while offset < bytes do
		local size = math.min(chunk, bytes - offset)
		local ok, writeErr = handle:write(ffi.string(pointer + offset, size))
		if not ok then
			handle:close()
			return false, writeErr
		end
		offset = offset + size
	end

	handle:close()
	return true
end

function audio.buildMix(recording, absolutePath, duration, settings)
	settings = settings or {}

	duration = tonumber(duration) or 0
	if duration <= 0 then
		return false, "replay has no duration"
	end

	local state = cs
	local audio = savedata.options.audio
	local musicGain = (audio.musicvolume or 10) / 10
	local sfxGain = (audio.sfxvolume or 10) / 10

	local song = state.soundData
	local songSamples = song and soundToSamples(song) or nil

	-- Mix at the song's own rate so the music is read 1:1 and never resampled.
	local rate = RATE
	if songSamples and songSamples.rate and songSamples.rate >= 8000 and songSamples.rate <= 192000 then
		rate = songSamples.rate
	end

	local frames = math.floor(duration * rate)
	local buffer = ffi.new("float[?]", frames * CHANNELS + 1)

	local times = recording.time

	if songSamples and recording.n > 1 and (recording.src[recording.n - 1] or 0) > 0.05 then
		local count = recording.n
		local step = 1 / rate
		local songData = songSamples.data
		local songChannels = songSamples.channels
		local songFrames = songSamples.frames

		-- lovebpm's song clock runs on software time, so it wobbles by a few
		-- milliseconds per frame against the wall clock. Following it sample by sample
		-- changes the playback rate from frame to frame. Read from a straight-line fit
		-- instead: the pitch stays steady, and rate mods still appear as slope.
		local first = nil
		for i = 0, count - 1 do
			if recording.src[i] > 0.01 then
				first = i
				break
			end
		end

		local last = count - 1
		while last > (first or 0) and recording.src[last] <= recording.src[last - 1] do
			last = last - 1
		end

		local m, sx, sy, sxx, sxy = 0, 0, 0, 0, 0
		for i = first, last do
			local x = times[i]
			local y = recording.src[i]
			m = m + 1
			sx = sx + x
			sy = sy + y
			sxx = sxx + x * x
			sxy = sxy + x * y
		end

		local divisor = m * sxx - sx * sx
		local slope = divisor ~= 0 and (m * sxy - sx * sy) / divisor or 1
		local intercept = (sy - slope * sx) / m

		for index = 0, frames - 1 do
			local songTime = intercept + slope * (index * step)

			local exact = songTime * rate
			local sampleIndex = math.floor(exact)
			-- Before the song starts, src time is 0. Repeating sample 0 adds a DC
			-- offset and uses headroom, so render silence.
			if songTime > 0 and sampleIndex >= 0 and sampleIndex < songFrames then
				local blend = exact - sampleIndex
				local nextSample = sampleIndex + 1
				if nextSample >= songFrames then
					nextSample = songFrames - 1
				end

				local left = songData[sampleIndex * songChannels]
				local right = left
				if songChannels > 1 then
					right = songData[sampleIndex * songChannels + 1]
				end

				if blend > 0 then
					local nextLeft = songData[nextSample * songChannels]
					local nextRight = nextLeft
					if songChannels > 1 then
						nextRight = songData[nextSample * songChannels + 1]
					end
					left = left + (nextLeft - left) * blend
					right = right + (nextRight - right) * blend
				end

				buffer[index * 2] = buffer[index * 2] + left * musicGain
				buffer[index * 2 + 1] = buffer[index * 2 + 1] + right * musicGain
			end
		end
	end

	local events = recording.header.sounds
	if events then
		for _, event in ipairs(events) do
			local name = event.n or ""
			local levelSound = name:sub(1, 6) == "level:"
			local wanted = levelSound and settings.chartSounds ~= false
				or (not levelSound and settings.hitSounds ~= false)

			local clip = wanted and findClip(name) or nil
			local native = clip and soundToSamples(clip) or nil

			if native then
				local samples = resampleToOutput(native, rate)
				local data = samples.data
				local channels = samples.channels
				local total = samples.frames

				local start = math.floor(beatToTime(recording, event.beat or 0) * rate)
				local gain = (event.v or 1) * sfxGain
				local pitch = event.p or 1
				if pitch <= 0 then
					pitch = 1
				end

				local length = math.floor(total / pitch)

				for i = 0, length - 1 do
					local outIndex = start + i
					if outIndex >= frames then
						break
					end
					if outIndex >= 0 then
						local exact = i * pitch
						local sourceIndex = math.floor(exact)
						if sourceIndex >= total then
							break
						end

						local blend = exact - sourceIndex
						local nextIndex = sourceIndex + 1
						if nextIndex >= total then
							nextIndex = total - 1
						end

						local left = data[sourceIndex * channels]
						local right = left
						if channels > 1 then
							right = data[sourceIndex * channels + 1]
						end

						if blend > 0 then
							local nextLeft = data[nextIndex * channels]
							local nextRight = nextLeft
							if channels > 1 then
								nextRight = data[nextIndex * channels + 1]
							end
							left = left + (nextLeft - left) * blend
							right = right + (nextRight - right) * blend
						end

						buffer[outIndex * 2] = buffer[outIndex * 2] + left * gain
						buffer[outIndex * 2 + 1] = buffer[outIndex * 2 + 1] + right * gain
					end
				end
			end
		end
	end

	local peak = 0
	for index = 0, frames * CHANNELS - 1 do
		local value = buffer[index]
		if value > peak then
			peak = value
		elseif -value > peak then
			peak = -value
		end
	end

	-- AAC is lossy and overshoots its input peaks. A -1 dB target clipped after
	-- encoding; -3 dB leaves enough headroom.
	local limit = 0.708
	if peak > limit then
		local scale = limit / peak
		for index = 0, frames * CHANNELS - 1 do
			buffer[index] = buffer[index] * scale
		end
	end

	local ok, err = writeRaw(absolutePath, buffer, frames * CHANNELS * 4)
	if not ok then
		return false, err
	end

	return true, frames * CHANNELS * 4, rate
end

return audio
