local util = {}

-- set love color from an rgb table with optional alpha
-- params:
--   c - color table {r,g,b}
--   a - alpha value, defaults to 1
function util.setCol(c, a)
	love.graphics.setColor(c[1], c[2], c[3], a or 1)
end

-- safe wrapped love filesystem getInfo
-- params:
--   path - filesystem path string
--   kind - filesystem item type, like file or directory
-- returns: info table or nil
function util.lfsGetInfo(path, kind)
	local ok, info = pcall(love.filesystem.getInfo, path, kind)
	if ok then
		return info
	end
	return nil
end

-- check if a path exists with a kind
-- params:
--   path - filesystem path string
--   kind - filesystem item type, like file or directory
-- returns: boolean
function util.lfsExists(path, kind)
	return util.lfsGetInfo(path, kind) ~= nil
end

-- trim leading and trailing whitespace
-- params:
--   s - input string
-- returns: string
function util.trim(s)
	if type(s) ~= "string" then
		return ""
	end
	s = s:gsub("^%s+", "")
	s = s:gsub("%s+$", "")
	return s
end

-- strip rtf tags from text safely
-- params:
--   s - input string
-- returns: string
function util.sanitizeText(s)
	if s == nil then
		return ""
	end
	if type(s) ~= "string" then
		s = tostring(s)
	end
	local ok, out = pcall(function()
		return rtf:sanitizeText(s)
	end)
	if ok and type(out) == "string" then
		return out
	end
	return s
end

-- sanitize and collapse newlines into one line
-- params:
--   s - input string
-- returns: string
function util.singleLine(s)
	s = util.sanitizeText(s)
	s = s:gsub("[\r\n]+", " ")
	s = s:gsub("%s+", " ")
	return util.trim(s)
end

-- cut text to max length and append ellipsis
-- params:
--   s - input string
--   maxLen - maximum character count
-- returns: string
function util.limitText(s, maxLen)
	if type(s) ~= "string" then
		s = tostring(s or "")
	end
	if #s <= maxLen then
		return s
	end
	s = s:sub(1, maxLen)
	local ok, fixed = pcall(function()
		while #s > 0 and not utf8.len(s) do
			s = s:sub(1, -2)
		end
		return s
	end)
	if ok and fixed then
		s = fixed
	end
	return s .. "..."
end

-- try localizing text safely
-- params:
--   s - text or localization key to resolve
--   ins - optional localization inserts
-- returns: string
function util.safeLocTry(s, ins)
	if type(s) ~= "string" then
		return ""
	end
	local ok, out = pcall(loc.try, s, ins)
	if ok and type(out) == "string" then
		return out
	end
	return s
end

-- get localized string safely
-- params:
--   key - localization key
--   ins - optional localization inserts
-- returns: string
function util.safeLocGet(key, ins)
	local ok, out = pcall(loc.get, key, ins)
	if ok and type(out) == "string" then
		return out
	end
	return tostring(key)
end

-- shorten text to fit a width with ellipsis
-- params:
--   font - font object to draw or measure with
--   text - text string to draw or process
--   maxWidth - maximum width in pixels
-- returns: string
function util.ellipsize(font, text, maxWidth)
	if text == nil then
		return ""
	end
	text = tostring(text)
	if maxWidth <= 0 then
		return ""
	end
	if font:getWidth(text) <= maxWidth then
		return text
	end
	local suffix = "..."
	local limit = maxWidth - font:getWidth(suffix)
	if limit <= 0 then
		return suffix
	end
	local s = text
	local guard = 0
	while #s > 1 and font:getWidth(s) > limit and guard < 2000 do
		guard = guard + 1
		local ok, cut = pcall(function()
			local off = utf8.offset(s, -1)
			if off and off > 1 then
				return s:sub(1, off - 1)
			end
			return nil
		end)
		if ok and cut then
			s = cut
		else
			s = s:sub(1, -2)
		end
	end
	return s .. suffix
end

-- pop one value from a love thread channel
-- params:
--   name - channel or folder name
-- returns: value or nil
function util.channelPop(name)
	local ok, value = pcall(function()
		return love.thread.getChannel(name):pop()
	end)
	if ok then
		return value
	end
	return nil
end

-- clear queued values in a love thread channel
-- params:
--   name - channel or folder name
function util.channelClear(name)
	pcall(function() love.thread.getChannel(name):clear() end)
end

-- check if a thread is still running
-- params:
--   t - thread object to check
-- returns: boolean
function util.threadIsRunning(t)
	if not t then
		return false
	end
	local ok, res = pcall(function() return t:isRunning() end)
	return ok and res == true
end

-- release a thread object safely
-- params:
--   t - thread object to release
function util.threadRelease(t)
	if t then
		pcall(function() t:release() end)
	end
end

-- hand thread to global cleanup entity
-- params:
--   thread - thread object to clean up
--   channelName - thread channel name to clean up
function util.retireThreadGlobal(thread, channelName)
	if not thread and not channelName then
		return
	end
	if thread and util.threadIsRunning(thread) then
		local list = _G.__songSelectReimaginedRetiredThreads
		if not list then
			list = {}
			_G.__songSelectReimaginedRetiredThreads = list
		end
		table.insert(list, { thread = thread, channel = channelName })
		if not _G.__songSelectReimaginedCleanupEntity or _G.__songSelectReimaginedCleanupEntity.delete then
			local ent = { layer = 0, upLayer = 0, skipRender = true, skipUpdate = false }
			-- cleanup retired threads when they finish
			function ent:update()
				local retired = _G.__songSelectReimaginedRetiredThreads
				if not retired then
					self.delete = true
					return
				end
				for i = #retired, 1, -1 do
					local item = retired[i]
					if not item.thread or not util.threadIsRunning(item.thread) then
						if item.channel then
							util.channelClear(item.channel)
						end
						if item.thread then
							local okErr, err = pcall(function() return item.thread:getError() end)
							if okErr and err then
								log("SongSelectReimagined: retired thread error: " .. tostring(err), "warning")
							end
							util.threadRelease(item.thread)
						end
						table.remove(retired, i)
					end
				end
				if #retired == 0 then
					self.delete = true
					_G.__songSelectReimaginedCleanupEntity = nil
				end
			end
			pcall(function() table.insert(entities, ent) end)
			_G.__songSelectReimaginedCleanupEntity = ent
		end
	else
		if channelName then
			util.channelClear(channelName)
		end
		if thread then
			util.threadRelease(thread)
		end
	end
end

-- convert channel rgb fields to 0..1
-- params:
--   ch - channel table with r/g/b fields
-- returns: rgb table
function util.normalizeChannel(ch)
	if type(ch) == "table" then
		return { r = tonumber(ch.r) or 255, g = tonumber(ch.g) or 255, b = tonumber(ch.b) or 255 }
	end
	return { r = 255, g = 255, b = 255 }
end

-- read and decode a json file safely
-- params:
--   path - filesystem path string
-- returns: table or nil
function util.readJsonFile(path)
	local okRead, content = pcall(love.filesystem.read, path)
	if not okRead or type(content) ~= "string" then
		return nil
	end
	local okDecode, data = pcall(json.decode, content)
	if okDecode and type(data) == "table" then
		return data
	end
	return nil
end

-- get this mod save file path
-- returns: string
function util.getModSavePath()
	return mods["song-select-reimagined"].path .. "/save.json"
end

-- load saved settings merged over defaults
-- params:
--   path - filesystem path string
--   defaults - default settings table
-- returns: settings table
function util.loadSettings(path, defaults)
	local settings = {}
	for k, v in pairs(defaults or {}) do
		if type(v) == "table" then
			settings[k] = {}
		else
			settings[k] = v
		end
	end
	if util.lfsExists(path, "file") then
		local data = util.readJsonFile(path)
		if type(data) == "table" then
			for k, v in pairs(data) do
				if type(settings[k]) == "table" and type(v) == "table" then
					for kk, vv in pairs(v) do
						if vv then
							if type(settings[k][kk]) == "table" then
								settings[k][kk] = vv
							else
								settings[k][kk] = vv
							end
						end
					end
				elseif type(settings[k]) == "boolean" and type(v) == "boolean" then
					settings[k] = v
				elseif type(settings[k]) == "string" and type(v) == "string" then
					settings[k] = v
				end
			end
		end
	end
	return settings
end

-- save settings json to path
-- params:
--   path - filesystem path string
--   settings - settings table to save
-- returns: boolean/ok
function util.saveSettingsFile(path, settings)
	local ok, err = pcall(dpf.saveJson, path, settings)
	if not ok then
		log("SongSelectReimagined: could not save settings: " .. tostring(err), "warning")
		return false, err
	end
	return true
end

-- capitalize source name for display
-- params:
--   source - source id like official/custom/workshop/marathon
-- returns: string
function util.sourceLabel(source)
	if source == nil or source == "" then
		return ""
	end
	local s = tostring(source)
	return s:sub(1, 1):upper() .. s:sub(2)
end

-- draw filled/line rounded rect
-- params:
--   mode - love draw mode, fill or line
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   w - width in pixels
--   h - height in pixels
function util.drawRoundRect(mode, x, y, w, h)
	local x0 = math.floor(x + 0.5)
	local y0 = math.floor(y + 0.5)
	local x1 = math.floor(x + w + 0.5)
	local y1 = math.floor(y + h + 0.5)
	love.graphics.rectangle(mode, x0, y0, math.max(1, x1 - x0), math.max(1, y1 - y0))
end

-- draw lock icon
-- params:
--   cx - center x position
--   cy - center y position (or row center y for wheel arcs)
--   scale - scale multiplier
--   col - color table used for drawing
--   bgCol - background color of the lock cutout
function util.drawLockIcon(cx, cy, scale, col, bgCol)
	scale = scale or 1
	util.setCol(col)
	love.graphics.setLineWidth(2 * scale)
	local bw, bh = 14 * scale, 11 * scale
	util.drawRoundRect("fill", cx - bw / 2, cy - bh / 2 + 4 * scale, bw, bh)
	util.setCol(bgCol or { 0, 0, 0 })
	love.graphics.circle("fill", cx, cy + 4 * scale, 2 * scale)
	love.graphics.rectangle("fill", cx - scale, cy + 4 * scale, 2 * scale, 4 * scale)
	util.setCol(col)
	love.graphics.setLineWidth(2 * scale)
	love.graphics.arc("line", "open", cx, cy - bh / 2 + 4 * scale, 5 * scale, math.pi, 2 * math.pi)
end

-- split text into wrapped lines safely
-- params:
--   font - font object to draw or measure with
--   text - text string to draw or process
--   width - max line width in pixels
-- returns: line list
function util.wrappedLines(font, text, width)
	local ok, _, lines = pcall(function() return font:getWrap(text, width) end)
	if ok and lines then
		return lines
	end
	return { text }
end

-- get line height advance for font and scale
-- params:
--   font - font object to draw or measure with
--   scale - scale multiplier
-- returns: number
function util.lineAdvance(font, scale)
	return font:getHeight() * font:getLineHeight() * (scale or 1)
end

-- draw text centered on x
-- params:
--   font - font object to draw or measure with
--   text - text string to draw or process
--   cx - center x position
--   y - y coordinate
--   scale - scale multiplier
--   col - color table used for drawing
--   alpha - color alpha multiplier
function util.drawTextCentered(font, text, cx, y, scale, col, alpha)
	scale = scale or 1
	love.graphics.setFont(font)
	util.setCol(col, alpha)
	local w = font:getWidth(text) * scale
	love.graphics.print(text, math.floor(cx - w / 2 + 0.5), y, 0, scale, scale)
end

-- draw text right aligned to x
-- params:
--   font - font object to draw or measure with
--   text - text string to draw or process
--   rightX - x coordinate to align the right edge to
--   y - y coordinate
--   scale - scale multiplier
--   col - color table used for drawing
--   alpha - color alpha multiplier
function util.drawTextRight(font, text, rightX, y, scale, col, alpha)
	scale = scale or 1
	love.graphics.setFont(font)
	util.setCol(col, alpha)
	local w = font:getWidth(text) * scale
	love.graphics.print(text, math.floor(rightX - w + 0.5), y, 0, scale, scale)
end

-- draw wrapped text with max lines, returns next y
-- params:
--   font - font object to draw or measure with
--   text - text string to draw or process
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   width - max line width in pixels
--   maxLines - maximum number of wrapped lines
--   scale - scale multiplier
--   col - color table used for drawing
--   align - text alignment, left/right/center
-- returns: next y number
function util.drawWrappedLimited(font, text, x, y, width, maxLines, scale, col, align)
	scale = scale or 1
	love.graphics.setFont(font)
	util.setCol(col)
	local lines = util.wrappedLines(font, text, width / scale)
	local lineH = util.lineAdvance(font, scale) * 1.02
	local shown = math.min(#lines, maxLines or #lines)
	for i = 1, shown do
		local line = lines[i]
		if i == shown and #lines > shown then
			line = util.ellipsize(font, line, width / scale) .. "..."
		end
		local lx = x
		if align == "center" then
			lx = math.floor(x + (width - font:getWidth(line) * scale) / 2 + 0.5)
		elseif align == "right" then
			lx = math.floor(x + width - font:getWidth(line) * scale + 0.5)
		end
		love.graphics.print(line, lx, math.floor(y + (i - 1) * lineH + 0.5), 0, scale, scale)
	end
	return y + shown * lineH
end

-- draw wrapped plain text in max height
-- params:
--   font - font object to draw or measure with
--   text - text string to draw or process
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   width - max line width in pixels
--   maxHeight - maximum height allowed for wrapped text
--   col - color table used for drawing
--   align - text alignment, left/right/center
-- returns: used height number
function util.drawWrappedPlain(font, text, x, y, width, maxHeight, col, align)
	love.graphics.setFont(font)
	util.setCol(col)
	local lines = util.wrappedLines(font, text, width)
	local lineH = util.lineAdvance(font)
	local maxLines = math.floor(maxHeight / lineH)
	for i = 1, math.min(#lines, maxLines) do
		local line = lines[i]
		local lx = x
		if align == "center" then
			lx = math.floor(x + (width - font:getWidth(line)) / 2 + 0.5)
		elseif align == "right" then
			lx = math.floor(x + width - font:getWidth(line) + 0.5)
		end
		love.graphics.print(line, lx, y + (i - 1) * lineH)
	end
	return math.min(#lines, maxLines) * lineH
end

return util
