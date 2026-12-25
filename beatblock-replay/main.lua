local Replay = {
	version = "0.1.0",
	path = mod.path,
	config = mod.config,
}

_G.BeatblockReplay = Replay

log:defineEnvironment("BREPLAY", 2, 1)

Replay.util = require("bbrp.util")
Replay.format = require("bbrp.format")
Replay.ffmpeg = require("bbrp.ffmpeg")
Replay.library = require("bbrp.library")
Replay.recorder = require("bbrp.recorder")
Replay.playback = require("bbrp.playback")
Replay.audio = require("bbrp.audio")
Replay.export = require("bbrp.export")
Replay.exportui = require("bbrp.exportui")
Replay.cursor = require("bbrp.cursor")

Replay.ffmpegPath = Replay.ffmpeg.findOnPath()

if Replay.ffmpegPath then
	log("ffmpeg found: " .. Replay.ffmpegPath, "BREPLAY")
else
	log("ffmpeg was not found on PATH; video export is unavailable", "BREPLAY")
end

Replay.recorder.install(Replay)
Replay.playback.install(Replay)
Replay.export.install(Replay)

function Replay.attachResults(state)
	local pending = Replay.recorder.pending
	if not pending then
		return
	end

	local list = state.options.options[state.options.submenu]

	local bottom = 0
	for _, option in ipairs(list) do
		if (option.y or 0) > bottom then
			bottom = option.y
		end
	end

	local option
	option = state.options:addOption("Save Replay", function()
		if option.saved then
			return
		end

		local ok, result = Replay.library.save(pending)
		if ok then
			option.saved = true
			option.text = "Replay Saved"
			option.width = fonts.digitalDisco:getWidth(option.text)
			te.play(sounds.hold, "static", "sfx", 0.5)
			Replay.recorder.pending = nil
			log("saved replay " .. result.file, "BREPLAY")
		else
			option.text = "Save Failed"
			option.width = fonts.digitalDisco:getWidth(option.text)
			log("failed to save replay: " .. tostring(result), "BREPLAY")
		end
	end, bottom + 17)

	option.text = "Save Replay"
	option.width = fonts.digitalDisco:getWidth(option.text)
end

local originalSetInit = Gamestate.setInit

function Gamestate:setInit(initFunc)
	if self.name == "Results" then
		return originalSetInit(self, function(...)
			initFunc(...)
			Replay.attachResults(self)
		end)
	end
	return originalSetInit(self, initFunc)
end

log("loaded", "BREPLAY")
