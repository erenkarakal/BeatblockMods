local gameui = {}

local function fitName(font, name, maxWidth)
	name = tostring(name or "?")
	if font:getWidth(name) <= maxWidth then
		return name
	end
	for n = 15, 1, -1 do
		local candidate = BBMP.protocol.shortName(name, n) .. ".."
		if font:getWidth(candidate) <= maxWidth then
			return candidate
		end
	end
	return ""
end

function gameui.drawWaitingOverlay(st)
	local text
	if not st.level then
		text = "LOADING..."
	elseif not st.mpBeginAt then
		text = "WAITING FOR PLAYERS..."
	else
		local remaining = math.max(0, math.ceil(st.mpBeginAt - love.timer.getTime()))
		text = "STARTING IN " .. remaining .. "..."
	end

	color(1)
	love.graphics.rectangle("fill", project.res.cx - 180, project.res.cy - 26, 360, 52)
	color(0)
	love.graphics.setLineWidth(2)
	love.graphics.rectangle("line", project.res.cx - 180, project.res.cy - 26, 360, 52)

	local font = fonts.digitalDisco
	local textScale = 1.5
	local textWidth = font:getWidth(text) * textScale
	local textHeight = font:getHeight() * textScale
	local textX = (project.res.x - textWidth) / 2
	local textY = project.res.cy - textHeight / 2
	love.graphics.setFont(font)
	love.graphics.print(text, textX, textY, 0, textScale, textScale)
	love.graphics.setFont(fonts.main)
end

function gameui.drawLeaderboard(st)
	local entries = st.mpEntries or {}
	if #entries == 0 then
		return
	end

	local x, y = 4, 20
	local w, pad = 100, 3

	-- big lobbies switch to terminal so 32 players still fit
	local font = fonts.terminalTall
	local rowH = 13
	if #entries > 25 then
		font = fonts.terminal
		rowH = 9
	end

	local h = pad * 2 + #entries * rowH

	color(1)
	love.graphics.rectangle("fill", x, y, w, h)
	color(0)
	love.graphics.setLineWidth(2)
	love.graphics.rectangle("line", x, y, w, h)

	love.graphics.setScissor(x, y, w, h)
	love.graphics.setFont(font)

	for i, e in ipairs(entries) do
		local pct = e.pct_grade or 0
		local suffix = ""
		if e.status == "finished" then
			suffix = string.format("%.1f", pct)
		elseif e.status ~= "dnf" and e.status ~= "disconnected" and pct > 0 then
			suffix = string.format("%.1f", pct)
		end

		local marker = (e.id == BBMP.store.playerID) and ">" or " "
		local maxNameWidth = w - pad * 2 - font:getWidth(marker) - font:getWidth(" ") - font:getWidth(suffix)
		local name = fitName(font, e.name, maxNameWidth)
		love.graphics.print(marker .. name .. " " .. suffix, x + pad, y + pad + (i - 1) * rowH)
	end

	love.graphics.setScissor()
	love.graphics.setFont(fonts.main)
end

function gameui.drawDisconnectBanner(reason)
	color(1)
	love.graphics.rectangle("fill", 0, 0, project.res.x, 22)
	color(0)
	love.graphics.setFont(fonts.digitalDisco)
	local text = "DISCONNECTED"
	if reason and reason ~= "" then
		text = text .. " - " .. reason
	end
	love.graphics.printf(text .. " - press Back to return to the menu", 0, 4, project.res.x, "center")
	love.graphics.setFont(fonts.main)
end

return gameui
