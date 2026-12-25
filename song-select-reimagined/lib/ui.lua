local util = require("song_select_reimagined.util")

local ui = {}
local setCol = util.setCol

-- dark and light versions of the monochrome palette
local THEMES = {
	dark = {
		bg = { 0.035, 0.035, 0.035 },
		header = { 0.075, 0.075, 0.075 },
		panel = { 0.10, 0.10, 0.10 },
		row = { 0.145, 0.145, 0.145 },
		rowHover = { 0.24, 0.24, 0.24 },
		border = { 0.62, 0.62, 0.62 },
		borderSoft = { 0.26, 0.26, 0.26 },
		text = { 0.96, 0.96, 0.96 },
		muted = { 0.70, 0.70, 0.70 },
		dim = { 0.44, 0.44, 0.44 },
		accent = { 1, 1, 1 },
		accentSoft = { 0.72, 0.72, 0.72 },
		warn = { 1, 1, 1 },
		danger = { 1, 1, 1 },
		good = { 1, 1, 1 },
		star = { 1, 1, 1 },
		overlayA = 0.60,
		source = {
			official = { 1, 1, 1 },
			custom = { 0.82, 0.82, 0.82 },
			workshop = { 0.68, 0.68, 0.68 },
			marathon = { 0.56, 0.56, 0.56 },
		},
	},
	light = {
		bg = { 0.965, 0.965, 0.965 },
		header = { 0.88, 0.88, 0.88 },
		panel = { 0.915, 0.915, 0.915 },
		row = { 0.85, 0.85, 0.85 },
		rowHover = { 0.74, 0.74, 0.74 },
		border = { 0.22, 0.22, 0.22 },
		borderSoft = { 0.60, 0.60, 0.60 },
		text = { 0.05, 0.05, 0.05 },
		muted = { 0.25, 0.25, 0.25 },
		dim = { 0.48, 0.48, 0.48 },
		accent = { 0, 0, 0 },
		accentSoft = { 0.30, 0.30, 0.30 },
		warn = { 0, 0, 0 },
		danger = { 0, 0, 0 },
		good = { 0, 0, 0 },
		star = { 0, 0, 0 },
		overlayA = 0.64,
		source = {
			official = { 0.03, 0.03, 0.03 },
			custom = { 0.18, 0.18, 0.18 },
			workshop = { 0.32, 0.32, 0.32 },
			marathon = { 0.45, 0.45, 0.45 },
		},
	},
}

local COL = {}
ui.COL = COL

-- keep the same table around so existing COL references stay valid
-- copy dark or light theme colors into COL
-- params:
--   dark - true for dark mode, false for light
function ui.applyTheme(dark)
	local src = dark and THEMES.dark or THEMES.light
	for k, v in pairs(src) do
		if k == 'source' then
			COL.source = COL.source or {}
			for sk, sv in pairs(v) do
				COL.source[sk] = sv
			end
		else
			COL[k] = v
		end
	end
end
ui.applyTheme(true)

-- check if mouse is inside a rect
-- params:
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   w - width in pixels
--   h - height in pixels
-- returns: boolean
function ui.mouseInRect(x, y, w, h)
	return mouse.rx >= x and mouse.rx <= x + w and mouse.ry >= y and mouse.ry <= y + h
end

-- grade colors by difficulty bracket, darker in light mode so yellow stays readable
-- pick difficulty color for variant, darkened in light mode
-- params:
--   entry - level entry table
--   variant - variant table
-- returns: rgb table
function ui.difficultyColor(entry, variant)
	local c
	if entry and entry.isMarathon then
		c = { 0.70, 0.70, 0.70 }
	elseif not variant then
		return COL.dim
	else
		local d = variant.difficulty
		if type(d) ~= "number" then
			return COL.dim
		end
		if d <= 0 then c = { 0.62, 0.78, 0.95 }
		elseif d <= 6 then c = { 0.48, 0.88, 0.58 }
		elseif d <= 10 then c = { 0.86, 0.84, 0.38 }
		elseif d <= 14 then c = { 1.0, 0.62, 0.32 }
		else c = { 1.0, 0.4, 0.46 }
		end
	end
	if COL.bg[1] > 0.5 then
		local f = 0.58
		c = { c[1] * f, c[2] * f, c[3] * f }
	end
	return c
end

-- format difficulty number or special difficulty label
-- params:
--   entry - level entry table
--   variant - variant table
-- returns: label string
function ui.difficultyText(entry, variant)
	if entry and entry.isMarathon then
		return ""
	end
	if not variant then
		return ""
	end
	local d = variant.difficulty
	if type(d) ~= "number" then
		return ""
	end
	if d == -1 then
		return "?"
	end
	if d == -2 then
		return "PH"
	end
	if d == -3 then
		return ""
	end
	if d <= 0 then
		return ""
	end
	return tostring(d)
end

-- build display label for a variant
-- params:
--   entry - level entry table
--   variant - variant table
-- returns: label string
function ui.variantLabel(entry, variant)
	if not variant then
		return ""
	end
	local display = variant.display or variant.name or "Normal"
	if entry.legacy then
		display = "Normal"
	end
	local dTxt = ui.difficultyText(entry, variant)
	if entry.isMarathon then
		return display
	end
	if dTxt ~= "" and type(variant.difficulty) == "number" and variant.difficulty > 0 then
		return display .. " " .. dTxt
	end
	return display
end

-- get searchable text for a variant
-- params:
--   v - variant table
-- returns: string
function ui.variantSearchText(v)
	if not v then
		return ""
	end
	return tostring(v.name or "") .. " " .. tostring(v.display or "")
end

-- get display/search name for an entry
-- params:
--   entry - level entry table
-- returns: string
function ui.entryName(entry)
	if not entry then
		return ""
	end
	if entry.locked then
		return "Locked"
	end
	return entry.name or "Unknown"
end

-- get artist for sorting
-- params:
--   entry - level entry table
-- returns: string
function ui.entryArtist(entry)
	if not entry then
		return ""
	end
	if entry.locked then
		return ""
	end
	return entry.artist or ""
end

-- build palette table for shuv art recoloring
-- params:
--   bgData - background art/color channel data
-- returns: palette table
function ui.makeBgPalette(bgData)
	local white = { r = 255, g = 255, b = 255 }
	return {
		[0] = white,
		[1] = { r = 0, g = 0, b = 0 },
		[2] = util.normalizeChannel(bgData.redChannel),
		[3] = util.normalizeChannel(bgData.blueChannel),
		[4] = util.normalizeChannel(bgData.greenChannel),
		[5] = util.normalizeChannel(bgData.yellowChannel),
		[6] = util.normalizeChannel(bgData.magentaChannel),
		[7] = util.normalizeChannel(bgData.cyanChannel),
	}
end

-- strip RTF tags to plain text
-- params:
--   text - text that may contain rtf tags
-- returns: string
function ui.rtfPlainText(text)
	if type(text) ~= "string" then
		return tostring(text or "")
	end
	local ok, out = pcall(function() return rtf:sanitizeText(text) end)
	if ok and type(out) == "string" then
		return out
	end
	return text
end

-- slow cycling fire colors for max difficulty displays
-- get animated fire color for max difficulty
-- params:
--   t - animation time in ticks
--   phase - phase offset for the color wave
-- returns: rgb table
function ui.burningColor(t, phase)
	local wave = 0.5 + 0.5 * math.sin((t or 0) * 0.08 + (phase or 0))
	return { 1, 0.32 + wave * 0.5, 0.05 + wave * 0.14 }
end

-- draw rising ember particles above a badge
-- params:
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   w - width in pixels
--   t - animation time in ticks
function ui.drawBurnEmbers(x, y, w, t)
	for i = 1, 25 do
		local seed = (i * 0.61803398875) % 1
		local rise = ((t or 0) * 0.22 + i * 1.37) % 5
		local ex = x + w * (0.05 + 0.9 * seed) + math.sin((t or 0) * 0.08 + i * 1.9) * 1.5
		local ey = y - rise
		local col = ui.burningColor(t, i * 0.9)
		love.graphics.setColor(col[1], col[2], col[3], 0.9 - rise * 0.16)
		love.graphics.circle("fill", ex, ey, 1.0)
	end
end

-- draw themed button
-- params:
--   text - label text shown on the button
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   w - width in pixels
--   h - height in pixels
--   active - whether the button is currently active
--   hovered - whether the mouse is over the button
function ui.drawButton(text, x, y, w, h, active, hovered)
	local fill, fg, border
	if hovered or active then
		fill = COL.text
		fg = COL.bg
		border = COL.text
	else
		fill = COL.row
		fg = COL.text
		border = COL.borderSoft
	end
	setCol(fill, 0.95)
	util.drawRoundRect("fill", x, y, w, h)
	setCol(border)
	love.graphics.setLineWidth(1)
	util.drawRoundRect("line", x, y, w, h)
	love.graphics.setFont(fonts.mainUI)
	setCol(fg)
	local th = util.lineAdvance(fonts.mainUI)
	love.graphics.print(text, math.floor(x + (w - fonts.mainUI:getWidth(text)) / 2 + 0.5), math.floor(y + (h - th) / 2 - 0.5))
end

-- draw variant chip, burning style when max difficulty
-- params:
--   st - song select state object
--   text - label text shown on the chip
--   x - x coordinate (or position in pixels)
--   y - y coordinate
--   w - width in pixels
--   h - height in pixels
--   active - whether this variant is selected
--   hovered - whether the mouse is over the chip
--   dcol - difficulty color for the variant
--   isMax - true for burning max difficulty style
function ui.drawVariantChip(st, text, x, y, w, h, active, hovered, dcol, isMax)
	-- max difficulty chips keep their burning look even when active
	if isMax then
		local f1 = ui.burningColor(st.animTime, 0)
		local f2 = ui.burningColor(st.animTime, 2.4)
		setCol(f1, 0.22)
		util.drawRoundRect("fill", x, y, w, h)
		setCol(f1)
		love.graphics.setLineWidth(1)
		util.drawRoundRect("line", x, y, w, h)
		love.graphics.setFont(fonts.mainUI)
		setCol(f2)
		local th = util.lineAdvance(fonts.mainUI)
		love.graphics.print(text, math.floor(x + (w - fonts.mainUI:getWidth(text)) / 2 + 0.5), math.floor(y + (h - th) / 2 - 0.5))
		ui.drawBurnEmbers(x, y, w, st.animTime)
		return
	end

	local fill, fg, border
	if hovered then
		fill = COL.text
		fg = COL.bg
		border = COL.text
	elseif active then
		fill = dcol
		fg = { 0.05, 0.05, 0.05 }
		border = dcol
	else
		fill = COL.row
		fg = COL.text
		border = dcol
	end
	setCol(fill, 0.95)
	util.drawRoundRect("fill", x, y, w, h)
	setCol(border)
	love.graphics.setLineWidth(1)
	util.drawRoundRect("line", x, y, w, h)
	love.graphics.setFont(fonts.mainUI)
	setCol(fg)
	local th = util.lineAdvance(fonts.mainUI)
	love.graphics.print(text, math.floor(x + (w - fonts.mainUI:getWidth(text)) / 2 + 0.5), math.floor(y + (h - th) / 2 - 0.5))
end

-- inner placeholder rings shown when a level has no thumbnail
-- params:
--   cx - center x position
--   cy - center y position
function ui.drawEmptyThumbRings(cx, cy)
	setCol(COL.borderSoft, 0.35)
	love.graphics.setLineWidth(1)
	for _, rr in ipairs({ 90, 140, 180 }) do
		love.graphics.circle("line", cx, cy, rr)
	end
end

-- disc outer boundary plus fixed inner ring used by all level discs
-- params:
--   cx - center x position
--   cy - center y position
--   r - outer disc radius
function ui.drawDiscRings(cx, cy, r)
	setCol(COL.text, 0.92)
	love.graphics.setLineWidth(2)
	love.graphics.circle("line", cx, cy, r)
	setCol(COL.borderSoft, 0.8)
	love.graphics.setLineWidth(1)
	love.graphics.circle("line", cx, cy, 190)
end

-- moving diagonal grid behind everything
-- draw animated diagonal background grid
-- params:
--   st - song select state object
function ui.drawBackdrop(st)
	ui.applyTheme(st.settings and st.settings.darkMode ~= false)
	love.graphics.setFont(fonts.mainUI)
	setCol(COL.bg)
	love.graphics.rectangle("fill", 0, 0, 600, 360)

	local t = st.animTime or 0
	setCol(COL.borderSoft, 0.16)
	local lineGap = 32
	local lineOffset = (t * 0.3) % lineGap

	for gy = -lineGap, 360 + lineGap, lineGap do
		local yy = gy + lineOffset
		love.graphics.line(0, yy, 600, yy)
	end
	for gx = -lineGap, 600 + lineGap, lineGap do
		local xx = gx + lineOffset
		love.graphics.line(xx, 0, xx, 360)
	end
end

return ui
