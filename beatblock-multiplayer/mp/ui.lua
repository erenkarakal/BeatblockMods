local ffi = require("ffi")

local ui = {}
local buffers = {}

function ui.input(id, value, size, flags, hint)
	local buf = buffers[id]
	if not buf then
		buf = ffi.new("char[?]", size)
		buffers[id] = buf
	end

	ffi.fill(buf, size, 0)
	ffi.copy(buf, value, math.min(#value, size - 1))

	local changed
	if hint then
		changed = imgui.InputTextWithHint("##" .. id, hint, buf, size, flags or 0)
	else
		changed = imgui.InputText("##" .. id, buf, size, flags or 0)
	end
	return ffi.string(buf), changed
end

function ui.plainText(value)
	return rtf:sanitizeText(tostring(value or ""))
end

function ui.statusLabel(status)
	if status == "finished" then
		return "finished"
	elseif status == "dnf" then
		return "DNF"
	elseif status == "disconnected" then
		return "disconnected"
	elseif status == "playing" then
		return "playing"
	end
	return "in lobby"
end

return ui
