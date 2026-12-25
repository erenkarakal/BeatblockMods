local Replay = _G.BeatblockReplay

imgui.SeparatorText("ffmpeg")

if Replay.ffmpegPath then
	imgui.Text("found on PATH")
	imgui.SameLine(160)
	imgui.Text(Replay.ffmpegPath)
else
	imgui.Text("not found on PATH - video export is unavailable")
	imgui.Text("install ffmpeg and make sure ffmpeg.exe is on your PATH")
end
