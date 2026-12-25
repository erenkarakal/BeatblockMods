local util = require("song_select_reimagined.util")
local UI = require("song_select_reimagined.ui")

local lfsGetInfo = util.lfsGetInfo
local lfsExists = util.lfsExists
local trim = util.trim
local singleLine = util.singleLine
local limitText = util.limitText
local safeLocTry = util.safeLocTry
local safeLocGet = util.safeLocGet
local readJsonFile = util.readJsonFile
local makeBgPalette = UI.makeBgPalette

local lib = {}

-- { icon index, store page/website, collabOpen postfix }
local SOURCE_INFO = {
	beatblock = { 0, "", "" },
	vividstasis = { 1, "https://store.steampowered.com/app/2093940/vividstasis/", "Steam" },
	ossembli = { 2, "https://0ssembli.neocities.org", "Website" },
	ossemblidelayed = { 2, "https://0ssembli.neocities.org", "Website" },
	spinrhythm = { 3, "https://store.steampowered.com/app/1058830/Spin_Rhythm_XD/", "Steam" },
	rhythmdoctor = { 4, "https://store.steampowered.com/app/774181/Rhythm_Doctor/", "Steam" },
	unbeatable = { 5, "https://store.steampowered.com/app/2240620/UNBEATABLE/", "Steam" },
	heavenstudio = { 6, "", "" },
	gambit = { 7, "https://store.steampowered.com/app/3263640/The_Gambit_Lost_to_Time/", "Steam" },
	soundodger = { 8, "https://store.steampowered.com/app/1400910/Soundodger_2/", "Steam" },
}

-- walk a folder tree and call onLeaf for folders containing one of leafFiles
-- walk folders recursively and call onLeaf for folders matching leaf files
-- params:
--   root - root folder to walk
--   leafFiles - list of marker file names that identify a level folder
--   maxDepth - deepest folder depth to walk
--   skipCostume - true to ignore folders with costume.json
--   onLeaf - callback run for each matching level folder
function lib.walkLevelTree(self, root, leafFiles, maxDepth, skipCostume, onLeaf)
	local stack = { { path = root, depth = 0 } }
	while #stack > 0 do
		local node = table.remove(stack)
		local dir = node.path
		if lfsExists(dir, "directory") then
			local isLeaf = false
			for _, leafFile in ipairs(leafFiles) do
				if lfsExists(dir .. leafFile, "file") then
					isLeaf = true
					break
				end
			end
			if isLeaf then
				onLeaf(dir)
			elseif not (skipCostume and lfsExists(dir .. "costume.json", "file")) then
				local items = love.filesystem.getDirectoryItems(dir)
				table.sort(items, function(a, b) return a:lower() > b:lower() end)
				for _, item in ipairs(items) do
					if item ~= "backup" and item ~= "tags" and item:sub(1, 1) ~= "." and node.depth < maxDepth then
						local full = dir .. item
						local info = lfsGetInfo(full)
						if info and info.type == "directory" then
							table.insert(stack, { path = full .. "/", depth = node.depth + 1 })
						end
					end
				end
			end
		end
	end
end

-- find official, custom, workshop and marathon levels, yielding entries
function lib.scanAll(self)
	local order = 0
	local seenEntries = {}

	-- dedupe and yield a scanned entry from the coroutine
	-- params:
	--   entry - level entry table
	local function yieldEntry(entry)
		if not entry then
			return
		end
		if seenEntries[entry.key] then
			return
		end
		seenEntries[entry.key] = true
		coroutine.yield(entry)
	end

	-- 1. official maps
	local unlockedLevels, unlockedVariants = {}, {}
	local maps = { 'levels/AtomMap.json', 'levels/Antimatter.json', 'levels/Collab.json' }
	local okUnlock, ul, uv = pcall(function()
		return UnlockManager.getUnlockedMapLevels(maps[1], maps[2], maps[3])
	end)
	if okUnlock then
		unlockedLevels = ul or {}
		unlockedVariants = uv or {}
	else
		log("SongSelectReimagined: getUnlockedMapLevels failed: " .. tostring(ul), "warning")
	end
	-- normalize slash style and ending slash on a level path
	-- params:
	--   p - value used by normPath
	-- returns: normalized path
	local function normPath(p)
		if type(p) ~= "string" then
			return ""
		end
		p = p:gsub("\\", "/")
		p = p:gsub("/+$", "")
		return p
	end
	local unlockedSet = {}
	for _, p in ipairs(unlockedLevels) do
		unlockedSet[normPath(p)] = true
	end
	local unlockedVariantMap = {}
	for k, v in pairs(unlockedVariants) do
		unlockedVariantMap[normPath(k)] = v
	end

	local mapPaths = {}
	local mapSeen = {}
	for _, mapFile in ipairs(maps) do
		if lfsExists(mapFile, "file") then
			local okMap, map = pcall(dpf.loadJson, mapFile)
			if okMap and type(map) == "table" and type(map.root) == "table" then
				local base = (type(map.metadata) == "table" and map.metadata.basePath) or "levels"
				-- walk a table/string to collect source paths and metadata
				-- params:
				--   o - value used by walkObject
				local function walkObject(o)
					if type(o) ~= "table" then
						return
					end
					if o.type == "Level" and o.level then
						local p = base .. "/" .. tostring(o.level)
						if not mapSeen[p] then
							mapSeen[p] = true
							table.insert(mapPaths, p)
						end
					end
					if o.type == "Atom" or o == map.root then
						if type(o.nucleus) == "table" then
							walkObject(o.nucleus)
						end
						if type(o.rings) == "table" then
							for _, ring in ipairs(o.rings) do
								if type(ring) == "table" and type(ring.objects) == "table" then
									for _, obj in ipairs(ring.objects) do
										walkObject(obj)
									end
								end
							end
						end
					end
				end
				walkObject(map.root)
			else
				log("SongSelectReimagined: could not load map " .. mapFile, "warning")
			end
		end
	end

	local eventMode = EventModeManager.inEventMode
	local extraFilter = nil
	if eventMode then
		extraFilter = self.eventExtraStage and "extra" or "normal"
	end

	for _, rawPath in ipairs(mapPaths) do
		local stem = normPath(rawPath)
		local path = stem .. "/"
		local unlocked = unlockedSet[stem] == true
		if eventMode and not unlocked then
			-- event mode only lists unlocked levels
		elseif unlocked then
			local variantData = unlockedVariantMap[stem]
			local entry = self:buildLevelEntry("official", path, order, {
				variantData = variantData,
				extraFilter = extraFilter,
			})
			order = order + 1
			if entry then
				if eventMode and entry.invalid and entry.emptyVariants then
					entry = nil
				end
				if entry then
					yieldEntry(entry)
				end
			end
		else
			local entry = self:buildLockedEntry("official", path, order)
			order = order + 1
			yieldEntry(entry)
		end
	end

	-- redirects (e.g. levels/Songwheel/zzz_fishing.redirect)
	local redirectDir = "levels/Songwheel/"
	if lfsExists(redirectDir, "directory") then
		local items = love.filesystem.getDirectoryItems(redirectDir)
		table.sort(items)
		for _, fileName in ipairs(items) do
			local isRedirect = fileName:match("%.redirect$") ~= nil
			if isRedirect then
				local okR, content = pcall(love.filesystem.read, redirectDir .. fileName)
				local target = nil
				if okR and type(content) == "string" then
					target = trim(content)
				end
				if target and target ~= "" then
					target = target:gsub("\\", "/")
					if target:sub(-1) ~= "/" then
						target = target .. "/"
					end
					local key = "official|" .. target
					if not seenEntries[key] then
						local locked = false
						if target == "levels/Other/fishing/" then
							local passed = false
							pcall(function()
								passed = UnlockManager.isLevelPassed({
									level = "Finished levels/Rhythmic Shield/",
									percent = 80,
								})
							end)
							if not passed then
								locked = true
							end
						end
						local entry
						if eventMode and locked then
							entry = nil
						elseif locked then
							entry = self:buildLockedEntry("official", target, order)
						else
							entry = self:buildLevelEntry("official", target, order, {
								extraFilter = extraFilter,
							})
						end
						order = order + 1
						if entry then
							if eventMode and entry.invalid and entry.emptyVariants then
								entry = nil
							end
							if entry then
								yieldEntry(entry)
							end
						end
					end
				end
			end
		end
	end

	-- 2. custom levels
	if not eventMode then
		-- scan a root folder and yield built entries
		-- params:
		--   root - root folder to walk
		--   source - source id like official/custom/workshop/marathon
		local function scanTree(root, source)
			self:walkLevelTree(root, { "manifest.json", "level.json" }, 5, true, function(dir)
				local entry = self:buildLevelEntry(source, dir, order, {})
				order = order + 1
				if entry then
					yieldEntry(entry)
				end
			end)
		end

		scanTree("Custom Levels/", "custom")
		scanTree("Workshop/", "workshop")

		-- 3. marathons
		local marathonUnlocked = false
		pcall(function()
			marathonUnlocked = UnlockManager.grabSaveValue("marathonUnlocked", false) == true
		end)
		local marathonRoot = "levels/Marathon/"
		if lfsExists(marathonRoot, "directory") then
			self:walkLevelTree(marathonRoot, { "marathon.json" }, 4, false, function(dir)
				local entry = self:buildMarathonEntry(dir, order, marathonUnlocked)
				order = order + 1
				if entry then
					yieldEntry(entry)
				end
			end)
		end
	end
end

-- create a hidden locked placeholder entry
-- params:
--   source - source id like official/custom/workshop/marathon
--   path - filesystem path string
--   order - scan order index for stable sorting
-- returns: entry table
function lib.buildLockedEntry(self, source, path, order)
	return {
		key = source .. "|" .. path,
		source = source,
		path = path,
		locked = true,
		order = order,
		variants = {},
		variantIndex = 1,
		invalid = false,
		legacy = false,
		isMarathon = false,
		name = nil,
		artist = nil,
		searchText = "",
	}
end

-- read manifest or legacy level metadata directly
-- params:
--   path - filesystem path string
-- returns: metadata table or nil, err
function lib.loadLevelMetadataFast(self, path)
	local manifestPath = path .. "manifest.json"
	if lfsExists(manifestPath, "file") then
		local manifest = readJsonFile(manifestPath)
		if type(manifest) ~= "table" then
			return nil
		end
		if project.hideVariants and type(LevelManager.hiddenVariants) == "table" and LevelManager.hiddenVariants[path] then
			for _, variant in ipairs(manifest.variants or {}) do
				for _, hiddenName in ipairs(LevelManager.hiddenVariants[path]) do
					if variant.name == hiddenName then
						variant.hidden = true
					end
				end
			end
		end
		if type(manifest.metadata) ~= "table" then
			manifest.metadata = {}
		end
		if manifest.metadata.bpm ~= nil then
			manifest.metadata.bpm = safeLocGet('bpm', { manifest.metadata.bpm })
		end
		return manifest
	end
	local levelPath = path .. "level.json"
	if lfsExists(levelPath, "file") then
		local level = readJsonFile(levelPath)
		if type(level) ~= "table" then
			return nil
		end
		local metadata = type(level.metadata) == "table" and level.metadata or level
		if metadata.bpm ~= nil then
			metadata.bpm = safeLocGet('bpm', { metadata.bpm })
		end
		return {
			metadata = metadata,
			variants = type(level.variants) == "table" and level.variants or nil,
			defaultVariant = level.defaultVariant,
		}
	end
	return nil
end

-- sanitize and store description raw and plain versions
-- params:
--   entry - level entry table
--   descRaw - value used by applyEntryDescription
local function applyEntryDescription(entry, descRaw)
	local okSan, desc = pcall(function() return rtf:sanitizeText(descRaw) end)
	if not okSan or type(desc) ~= "string" then
		desc = descRaw
	end
	entry.descriptionRaw = descRaw
	entry.description = limitText(desc, 460)
end

-- shared palette, background image and wipe setup for normal levels and marathons
-- set palette, background image, cranky visibility and wipe data on an entry
-- params:
--   entry - level entry table
--   path - filesystem path string
--   metadata - level metadata table
--   bgData - background art/color channel data
--   allowBg - whether background image should be loaded
function lib.applyEntryPresentation(self, entry, path, metadata, bgData, allowBg)
	entry.bgData = type(bgData) == "table" and bgData or {}
	entry.bgPalette = makeBgPalette(entry.bgData)

	entry.bgImagePath = nil
	if allowBg and type(entry.bgData.image) == "string" and entry.bgData.image ~= "" then
		local baseImage = path .. entry.bgData.image
		if lfsExists(baseImage, "file") then
			local chosen = baseImage
			if TheFunnyIsActivated and savedata.options.aprilFools.noCranky then
				local noCranky = baseImage:gsub("%.[^%.\\/]+$", "") .. "_noCranky.png"
				if lfsExists(noCranky, "file") then
					chosen = noCranky
				end
			end
			entry.bgImagePath = chosen
		end
	end

	entry.hideCranky = entry.bgData.hideCranky == true
	entry.useWipe = metadata.useWipe
	entry.wipe = metadata.wipe
end

-- build a normal level entry from its folder metadata
-- params:
--   source - source id like official/custom/workshop/marathon
--   path - filesystem path string
--   order - scan order index for stable sorting
--   opts - extra build options table
-- returns: entry table
function lib.buildLevelEntry(self, source, path, order, opts)
	opts = opts or {}
	local entry = {
		key = source .. "|" .. path,
		source = source,
		path = path,
		order = order,
		locked = false,
		isMarathon = false,
		legacy = false,
		invalid = false,
		emptyVariants = false,
		variants = {},
		variantIndex = 1,
	}

	local meta = nil
	local okMeta, metaErr = pcall(function()
		meta = self:loadLevelMetadataFast(path)
	end)
	if not okMeta or type(meta) ~= "table" then
		entry.invalid = true
		entry.invalidReason = (not okMeta and type(metaErr) == "string") and metaErr or "Could not load level metadata"
		local folderName = path:gsub("/+$", ""):match("([^/\\]+)$") or "Invalid level"
		entry.name = singleLine(folderName)
		entry.nameRaw = entry.name
		entry.artist = "Invalid level"
		entry.artistRaw = entry.artist
		entry.description = ""
		entry.descriptionRaw = entry.invalidReason or ""
		entry.charter = ""
		entry.bpm = ""
		entry.sourceName = ""
		entry.searchText = entry.name:lower()
		log("SongSelectReimagined: invalid level " .. tostring(path) .. " - " .. tostring(entry.invalidReason), "warning")
		return entry
	end

	local metadata = type(meta.metadata) == "table" and meta.metadata or {}
	entry.rawMetadata = metadata
	local rawName = metadata.songNameDisplay or metadata.songName or "Unknown"
	local resolvedName = safeLocTry(rawName)
	entry.nameRaw = type(resolvedName) == "string" and resolvedName or tostring(rawName or "Unknown")
	entry.name = singleLine(resolvedName)
	entry.songNameRaw = metadata.songName or ""
	local resolvedArtist = safeLocTry(metadata.artist or "Unknown Artist")
	entry.artistRaw = type(resolvedArtist) == "string" and resolvedArtist or tostring(metadata.artist or "Unknown Artist")
	entry.artist = singleLine(resolvedArtist)
	entry.artistLink = type(metadata.artistLink) == "string" and metadata.artistLink or ""
	entry.charter = singleLine(metadata.charter or "Unknown")
	entry.bpm = metadata.bpm or "???"
	if type(entry.bpm) ~= "string" then
		entry.bpm = tostring(entry.bpm)
	end
	applyEntryDescription(entry, safeLocTry(metadata.description or ""))
	entry.sourceName = type(metadata.source) == "string" and metadata.source or ""
	entry.collabInfo = SOURCE_INFO[entry.sourceName]
	self:applyEntryPresentation(entry, path, metadata, metadata.bgData, metadata.bg == true)
	entry.lightWarning = metadata.lightWarning == true
	entry.lyricsWarning = metadata.lyricsWarning == true
	entry.hasWipeImage = false
	if entry.useWipe and type(entry.wipe) == "string" and lfsExists(path .. entry.wipe, "file") then
		entry.hasWipeImage = true
	end

	local rawVariants = meta.variants
	local isLegacy = (type(rawVariants) ~= "table" or #rawVariants == 0)
	entry.legacy = isLegacy
	if isLegacy then
		local diff = tonumber(metadata.difficulty) or 0
		local v = {
			name = "",
			display = "Normal",
			difficulty = diff,
			charter = metadata.charter or "unknown",
			legacy = true,
		}
		table.insert(entry.variants, v)
		entry.variantIndex = 1
	else
		local variantData = opts.variantData
		local extraFilter = opts.extraFilter
		for _, rawV in ipairs(rawVariants) do
			if type(rawV) == "table" then
				local keep = true
				if rawV.hidden then
					keep = false
				end
				if keep and metadata.songName == 'DAMOCLISM' and rawV.difficulty == -2 then
					local unlockedPhantasm = false
					pcall(function() unlockedPhantasm = UnlockManager.grabSaveValue('damoclism_phantasm_unlocked') == true end)
					if not unlockedPhantasm then
						keep = false
					end
				end
				if keep and metadata.songName == "gone fishin'" and rawV.difficulty ~= -1 and self.fishCount < 10 then
					keep = false
				end
				if keep and extraFilter == "normal" and rawV.extra then
					keep = false
				end
				if keep and extraFilter == "extra" and not rawV.extra then
					keep = false
				end
				if keep and variantData then
					local allowed = false
					for _, vn in ipairs(variantData) do
						if vn == rawV.name then
							allowed = true break
						end
					end
					keep = allowed
				end
				if keep then
					local cv = {}
					for k, val in pairs(rawV) do
						cv[k] = val
					end
					if cv.difficulty == nil then
						cv.difficulty = metadata.difficulty or 0
					end
					if cv.charter == nil then
						cv.charter = "unknown"
					end
					if source == "official" and type(cv.difficulty) == "number" and cv.difficulty > 12 then
						local seenScarlet = false
						pcall(function() seenScarlet = UnlockManager.grabSaveValue('seen_scarlet') == true end)
						if not seenScarlet then
							cv.difficultyOld = cv.difficulty
							cv.difficulty = 12
							cv.scarlet = true
						end
					end
					local dispRaw = cv.display or cv.name or "?"
					cv.display = limitText(singleLine(safeLocTry(dispRaw)), 36)
					if cv.display == "" then
						cv.display = tostring(cv.name or "Normal")
					end
					cv.name = cv.name or cv.display
					table.insert(entry.variants, cv)
				end
			end
		end
		if #entry.variants == 0 then
			entry.invalid = true
			entry.emptyVariants = true
			entry.invalidReason = safeLocGet('allVariantsHidden')
			entry.description = entry.invalidReason
		else
			local savedName = self.settings and self.settings.variants and self.settings.variants[entry.key]
			local chosen = nil
			if savedName then
				for idx, v in ipairs(entry.variants) do
					if v.name == savedName then
						chosen = idx break
					end
				end
			end
			if not chosen then
				local defName = meta.defaultVariant
				for idx, v in ipairs(entry.variants) do
					if v.name == defName then
						chosen = idx break
					end
				end
			end
			if not chosen then
				chosen = 1
			end
			entry.variantIndex = chosen
		end
	end

	if entry.legacy then
		entry.currVariant = ""
	else
		local v = entry.variants[entry.variantIndex]
		entry.currVariant = (v and v.name) or ""
	end

	local searchParts = { entry.name or "", entry.artist or "", entry.charter or "" }
	for _, v in ipairs(entry.variants) do
		table.insert(searchParts, UI.variantSearchText(v))
		if v.charter and v.charter ~= "unknown" then
			table.insert(searchParts, tostring(v.charter))
		end
	end
	entry.searchText = table.concat(searchParts, " "):lower()

	self:refreshEntryScore(entry)
	return entry
end

-- build a marathon entry from marathon.json and its levels
-- params:
--   path - filesystem path string
--   order - scan order index for stable sorting
--   marathonUnlocked - whether marathons are unlocked in saves
-- returns: entry table or nil
function lib.buildMarathonEntry(self, path, order, marathonUnlocked)
	local entry = self:buildLockedEntry("marathon", path, order)
	entry.isMarathon = true
	if not marathonUnlocked then
		return entry
	end
	local data = readJsonFile(path .. "marathon.json")
	if type(data) ~= "table" then
		log("SongSelectReimagined: invalid marathon " .. tostring(path), "warning")
		return nil
	end
	local metadata = type(data.metadata) == "table" and data.metadata or {}
	entry.locked = false
	entry.rawMetadata = metadata
	local resolvedMName = safeLocTry(metadata.name or "Unnamed Marathon")
	entry.nameRaw = type(resolvedMName) == "string" and resolvedMName or tostring(metadata.name or "Unnamed Marathon")
	entry.name = singleLine(resolvedMName)
	local resolvedMArtist = safeLocTry(metadata.artist or "Various")
	entry.artistRaw = type(resolvedMArtist) == "string" and resolvedMArtist or tostring(metadata.artist or "Various")
	entry.artist = singleLine(resolvedMArtist)
	entry.artistLink = type(metadata.artistLink) == "string" and metadata.artistLink or ""
	entry.charter = singleLine(metadata.author or "")
	entry.bpm = ""
	applyEntryDescription(entry, safeLocTry(metadata.description or ""))
	entry.sourceName = type(metadata.source) == "string" and metadata.source or ""
	entry.collabInfo = SOURCE_INFO[entry.sourceName]
	self:applyEntryPresentation(entry, path, metadata, data.bgData, true)
	entry.levels = type(data.levels) == "table" and data.levels or {}

	if metadata.UnlockRequirements then
		local okCond, allowed = pcall(function()
			return UnlockManager.checkConditions(metadata.UnlockRequirements)
		end)
		if not okCond or not allowed then
			entry.locked = true
			return entry
		end
	end

	local mVersion = metadata.marathonVersion or 1
	entry.variants = {}
	if mVersion > 1 and type(metadata.variantNames) == "table" then
		for _, rawV in ipairs(metadata.variantNames) do
			if type(rawV) == "table" then
				local cv = {}
				for k, val in pairs(rawV) do
					cv[k] = val
				end
				cv.display = limitText(singleLine(safeLocTry(cv.display or cv.name or "?")), 36)
				if cv.display == "" then
					cv.display = tostring(cv.name or "Default")
				end
				table.insert(entry.variants, cv)
			end
		end
		local savedName = self.settings and self.settings.variants and self.settings.variants[entry.key]
		local chosen = nil
		if savedName then
			for idx, v in ipairs(entry.variants) do
				if v.name == savedName then
					chosen = idx break
				end
			end
		end
		if not chosen then
			chosen = 1
		end
		entry.variantIndex = chosen
		entry.currVariant = (entry.variants[chosen] and entry.variants[chosen].name) or ""
	else
		entry.variantIndex = 1
		entry.currVariant = nil
	end

	local searchParts = { entry.name or "", entry.artist or "", entry.charter or "" }
	for _, v in ipairs(entry.variants) do
		table.insert(searchParts, UI.variantSearchText(v))
	end
	entry.searchText = table.concat(searchParts, " "):lower()

	self:refreshEntryScore(entry)
	return entry
end

return lib
