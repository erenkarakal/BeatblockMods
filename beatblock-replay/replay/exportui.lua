local exportui = {}

-- Each preset describes the full output frame. Native sizes are exact multiples
-- of 600x360, so the game fills the frame with whole pixels and no bars. The
-- plain sizes keep the game's aspect and pad the rest instead of stretching.
exportui.presets = {
	{ label = "720p native  (1200x720)", width = 1200, height = 720 },
	{ label = "1080p native (1800x1080)", width = 1800, height = 1080 },
	{ label = "1440p native (2400x1440)", width = 2400, height = 1440 },
	{ label = "2160p native (3600x2160)", width = 3600, height = 2160 },
	{ label = "720p bars    (1280x720)", width = 1280, height = 720 },
	{ label = "1080p bars   (1920x1080)", width = 1920, height = 1080 },
	{ label = "1440p bars   (2560x1440)", width = 2560, height = 1440 },
	{ label = "2160p bars   (3840x2160)", width = 3840, height = 2160 },
	{ label = "Tiktok / Reels (1080x1920)", width = 1080, height = 1920, band = 1.0 },
	{ label = "Custom", custom = true },
}

exportui.renderFpsValues = { 24, 30, 48, 60, 120, 144, 180, 240, 300, 360, 480 }
exportui.targetFpsValues = { 24, 30, 48, 60, 120, 144, 180, 240, 300, 360, 480 }
exportui.cursorLabels = { "off", "on" }
exportui.cursorSizeValues = { 1, 2, 3 }
exportui.cursorSizeLabels = { "1x", "2x", "3x" }
exportui.audioBitrateValues = { 16, 32, 48, 64, 96, 128, 192, 256, 320 }
exportui.rateControlValues = { "quality", "qualityMax", "bitrate" }
exportui.rateControlLabels = { "quality", "quality + cap", "bitrate" }
exportui.qualityValues = { 14, 16, 18, 20, 22, 24, 26, 28 }
exportui.bitrateValues = { 5, 10, 20, 40, 60, 100 }
exportui.resultsValues = { 0, 5, 8, 10, 12 }
exportui.resultsLabels = { "off", "5 s", "8 s", "10 s", "12 s" }

local encoderLabels = {
	libx264 = "libx264 (CPU)",
	h264_nvenc = "h264_nvenc (NVIDIA)",
	h264_vulkan = "h264_vulkan (GPU, experimental)",
	h264_qsv = "h264_qsv (Intel)",
	h264_amf = "h264_amf (AMD)",
	h264_vaapi = "h264_vaapi (Linux)",
	h264_videotoolbox = "h264_videotoolbox (macOS)",
}

function exportui.samples(values)
	local render = exportui.renderFpsValues[values.renderFps + 1] or 240
	local target = exportui.targetFpsValues[values.targetFps + 1] or 60

	local samples = math.floor(render / target + 0.5)
	if samples < 1 then
		samples = 1
	end
	if samples > 16 then
		samples = 16
	end

	return samples
end

local function cycle(values, key, delta, count)
	values[key] = (values[key] + delta) % count
end

-- Step 0 removes the -/+ buttons, leaving a plain text field.
local function inputInt(id, value)
	local pointer = ffi.new("int[1]", { value })
	imgui.SetNextItemWidth(90)
	imgui.InputInt(id, pointer, 0, 0, 0)
	return pointer[0]
end

local function option(id, label, text, previous, next)
	imgui.Text(label)
	imgui.SameLine(170)
	if imgui.Button("<##" .. id) then
		previous()
	end
	imgui.SameLine(210)
	imgui.Text(text)
	imgui.SameLine(460)
	if imgui.Button(">##" .. id) then
		next()
	end
end

local function toggle(id, label, value)
	imgui.Text(label)
	imgui.SameLine(210)
	return helpers.InputBool("##" .. id, value)
end

local function resolutionText(values)
	local preset = exportui.presets[values.preset + 1]
	if not preset then
		return "?"
	end
	if not preset.custom then
		return preset.label
	end
	return string.format("Custom (%dx%d)", values.customWidth, values.customHeight)
end

local function encoderRow(values, encoders)
	local index = 1
	for i, name in ipairs(encoders) do
		if name == values.encoder then
			index = i
		end
	end
	if not encoders[index] then
		index = 1
	end
	values.encoder = encoders[index]

	option("encoder", "Encoder", encoderLabels[encoders[index]] or encoders[index],
		function()
			values.encoder = encoders[(index - 2) % #encoders + 1]
		end,
		function()
			values.encoder = encoders[index % #encoders + 1]
		end)
end

-- Draws the export options. Only writes to the values table it is given.
-- Returns "start", "copy", "cancel" or nil.
function exportui.draw(values, item, encoders)
	encoders = encoders or { "libx264" }

	local header = item and item.header or {}
	local preset = exportui.presets[values.preset + 1] or exportui.presets[1]

	imgui.PushFont(nil, imgui.GetFontSize() * 2)
	imgui.Text("Export Replay")
	imgui.PopFont()
	imgui.Separator()

	imgui.TextWrapped(header.song or "replay")
	if header.variant then
		imgui.TextWrapped("[" .. tostring(header.variant) .. "]")
	end

	imgui.SeparatorText("Display")

	option("resolution", "Resolution", resolutionText(values),
		function() cycle(values, "preset", -1, #exportui.presets) end,
		function() cycle(values, "preset", 1, #exportui.presets) end)

	preset = exportui.presets[values.preset + 1] or exportui.presets[1]

	if preset.custom then
		imgui.Text("Width")
		imgui.SameLine(210)
		values.customWidth = inputInt("##custom_width", values.customWidth)

		imgui.Text("Height")
		imgui.SameLine(210)
		values.customHeight = inputInt("##custom_height", values.customHeight)
	end

	option("renderfps", "Render FPS", tostring(exportui.renderFpsValues[values.renderFps + 1]),
		function() cycle(values, "renderFps", -1, #exportui.renderFpsValues) end,
		function() cycle(values, "renderFps", 1, #exportui.renderFpsValues) end)

	option("targetfps", "Target FPS", tostring(exportui.targetFpsValues[values.targetFps + 1]),
		function() cycle(values, "targetFps", -1, #exportui.targetFpsValues) end,
		function() cycle(values, "targetFps", 1, #exportui.targetFpsValues) end)

	local samples = exportui.samples(values)
	imgui.Text("Motion blur")
	imgui.SameLine(210)
	if samples > 1 then
		imgui.Text(tostring(samples) .. " samples per frame")
	else
		imgui.Text("off")
	end

	option("results", "Results card", exportui.resultsLabels[values.results + 1],
		function() cycle(values, "results", -1, #exportui.resultsLabels) end,
		function() cycle(values, "results", 1, #exportui.resultsLabels) end)

	imgui.SeparatorText("Audio")

	values.hitSounds = toggle("hitsounds", "Hit sounds", values.hitSounds)
	values.chartSounds = toggle("chartsounds", "Chart sounds", values.chartSounds)

	option("audiobitrate", "Audio bitrate", tostring(exportui.audioBitrateValues[values.audioBitrate + 1]) .. " kbps",
		function() cycle(values, "audioBitrate", -1, #exportui.audioBitrateValues) end,
		function() cycle(values, "audioBitrate", 1, #exportui.audioBitrateValues) end)

	imgui.SeparatorText("Encoding")

	encoderRow(values, encoders)

	option("ratecontrol", "Rate control", exportui.rateControlLabels[values.rateControl + 1],
		function() cycle(values, "rateControl", -1, #exportui.rateControlLabels) end,
		function() cycle(values, "rateControl", 1, #exportui.rateControlLabels) end)

	local rateControl = exportui.rateControlValues[values.rateControl + 1] or "quality"

	if rateControl ~= "bitrate" then
		option("quality", "Quality", tostring(exportui.qualityValues[values.quality + 1]),
			function() cycle(values, "quality", -1, #exportui.qualityValues) end,
			function() cycle(values, "quality", 1, #exportui.qualityValues) end)
	end

	if rateControl ~= "quality" then
		option("bitrate", "Bitrate", tostring(exportui.bitrateValues[values.bitrate + 1]) .. " Mbps",
			function() cycle(values, "bitrate", -1, #exportui.bitrateValues) end,
			function() cycle(values, "bitrate", 1, #exportui.bitrateValues) end)

		local duration = (tonumber(header.duration) or 0)
			+ (exportui.resultsValues[values.results + 1] or 0)
		local megabytes = exportui.bitrateValues[values.bitrate + 1] * duration / 8
		imgui.Text("Estimated size")
		imgui.SameLine(210)
		imgui.Text(string.format("%.0f MB", megabytes))
	end

	imgui.SeparatorText("HUD")

	option("cursor", "Cursor", exportui.cursorLabels[values.cursor + 1],
		function() cycle(values, "cursor", -1, #exportui.cursorLabels) end,
		function() cycle(values, "cursor", 1, #exportui.cursorLabels) end)

	option("cursorsize", "Cursor size", exportui.cursorSizeLabels[values.cursorSize + 1],
		function() cycle(values, "cursorSize", -1, #exportui.cursorSizeLabels) end,
		function() cycle(values, "cursorSize", 1, #exportui.cursorSizeLabels) end)

	imgui.SeparatorText("Advanced")

	local action = nil
	if imgui.Button("Copy FFMPEG command") then
		action = "copy"
	end

	imgui.Separator()

	if imgui.Button("Start Export") then
		action = "start"
	end
	imgui.SameLine()
	if imgui.Button("Cancel") then
		action = "cancel"
	end

	return action
end

return exportui
