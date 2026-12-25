local cursor = {}

-- Recorded pointer positions are stored as u16, so negative coordinates wrap.
local function signed(value)
	if value > 32767 then
		return value - 65536
	end
	return value
end

function cursor.position(recording, index, frac)
	local count = recording.n
	if count < 1 then
		return nil
	end

	local from = math.max(0, math.min(count - 1, index))
	local to = math.min(count - 1, from + 1)
	local blend = frac or 0

	local ax = signed(recording.mx[from])
	local bx = signed(recording.mx[to])
	local ay = signed(recording.my[from])
	local by = signed(recording.my[to])

	return ax + (bx - ax) * blend, ay + (by - ay) * blend
end

function cursor.draw(recording, index, frac, scale)
	local x, y = cursor.position(recording, index, frac)
	if not x then
		return
	end

	local size = scale or 1

	color()
	love.graphics.draw(sprites.mouse, x, y, 0, size, size, 1, 1)
end

return cursor
