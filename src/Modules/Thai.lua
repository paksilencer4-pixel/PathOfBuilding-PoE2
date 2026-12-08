-- Path of Building
--
-- Module: Thai
-- Thai interface layer. PoB keeps working in English internally (mod parsing,
-- saved builds and calculations are untouched); text is translated just before
-- it is drawn, by wrapping DrawString, DrawStringWidth and DrawStringCursorIndex.
--
-- Data:
--   Data/Thai/UI.lua    hand-translated interface text (tools/thai/*.th.json)
--   Data/Thai/Game.lua  official Thai item names and mod lines from GGG's trade data (optional)
-- Text typed by the user is drawn through the *Raw functions (see EditControl) and never translated.
--

local t_insert = table.insert

local thai = {
	enabled = true,
	suspend = 0,
}

local exact = { }
local names = { }
local formatRules = { }
local lineRules = { }
local statRules = { }
local statIndex = { }
local cache = { }
local cacheCount = 0

local function clearCache()
	cache = { }
	cacheCount = 0
end

-- Turns a printf-style format ("Cast Time: %.2f sec") into a Lua pattern and a list of
-- replacement slots, so "Cast Time: 1.25 sec" can be matched and rebuilt in Thai.
local function compileFormat(fmt, colourSlots)
	local pattern = { "^" }
	local i = 1
	while i <= #fmt do
		local c = fmt:sub(i, i)
		if c == "%" then
			local spec = fmt:match("^%%[-+ #0]*%d*%.?%d*[dsfgx%%]", i)
			if not spec then
				return nil
			end
			local kind = spec:sub(-1)
			if kind == "%" then
				t_insert(pattern, "%%")
			elseif kind == "d" or kind == "x" then
				t_insert(pattern, "([%-%+]?[%d,]+)")
			elseif kind == "s" then
				-- In whole-line rules %s is where PoB puts a colour code (marked by \1)
				t_insert(pattern, colourSlots and "(\1?)" or "(.-)")
			else
				t_insert(pattern, "([%-%+]?[%d,]*%.?%d+)")
			end
			i = i + #spec
		else
			if c:match("[%(%)%.%+%-%*%?%[%]%^%$]") then
				t_insert(pattern, "%" .. c)
			else
				t_insert(pattern, c)
			end
			i = i + 1
		end
	end
	t_insert(pattern, "$")
	return table.concat(pattern)
end

local function fillFormat(template, captures)
	local n = 0
	local out = template:gsub("%%[-+ #0]*%d*%.?%d*[dsfgx]", function()
		n = n + 1
		return captures[n] or ""
	end)
	return (out:gsub("%%%%", "%%"))
end

-- "# to maximum Life" -> pattern; first word indexes the rule for speed
local function addStatRule(en, th)
	local escaped = en:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0")
	local pattern = "^" .. escaped:gsub("#", "([%%-%%+]?[%%d,]*%%.?%%d+)") .. "$"
	local key = (en:gsub("^[#%+%-%s%%]+", "")):match("%a+")
	if not key then
		return
	end
	key = key:lower()
	statIndex[key] = statIndex[key] or { }
	t_insert(statIndex[key], { pattern = pattern, th = th })
end

local function loadData()
	local ok, ui = pcall(LoadModule, "Data/Thai/UI")
	if ok and type(ui) == "table" then
		for en, th in pairs(ui.exact or { }) do
			exact[en] = th
		end
		for _, pair in ipairs(ui.formats or { }) do
			if pair[1]:find("%%s") then
				local pattern = compileFormat(pair[1], true)
				if pattern then
					t_insert(lineRules, { pattern = pattern, th = pair[2] })
				end
			end
			-- Split on %s: PoB puts colour codes there, which separate the text into segments
			local enParts, thParts = { }, { }
			for part in (pair[1] .. "%s"):gmatch("(.-)%%s") do
				t_insert(enParts, part)
			end
			for part in (pair[2] .. "%s"):gmatch("(.-)%%s") do
				t_insert(thParts, part)
			end
			if #enParts == #thParts then
				for i, en in ipairs(enParts) do
					local trimmed = en:match("^%s*(.-)%s*$")
					local thTrimmed = thParts[i]:match("^%s*(.-)%s*$")
					if trimmed:find("%a") then
						if trimmed:find("%%") then
							local pattern = compileFormat(trimmed)
							if pattern then
								t_insert(formatRules, { pattern = pattern, th = thTrimmed })
							end
						else
							exact[trimmed] = thTrimmed
						end
					end
				end
			end
		end
	end
	local okGame, game = pcall(LoadModule, "Data/Thai/Game")
	if okGame and type(game) == "table" then
		for en, th in pairs(game.names or { }) do
			names[en] = th
		end
		for _, pair in ipairs(game.stats or { }) do
			addStatRule(pair[1], pair[2])
		end
	end
end

local function inner(s)
	return (s:gsub("%(if not maximum%)", "(ถ้าไม่เต็ม)")
		:gsub("Recently", "เมื่อเร็ว ๆ นี้")
		:gsub("on enemy", "บนศัตรู"))
end

-- Generic rules for the many yes/no questions on the Configuration tab
local patternRules = {
	{ "^# of (.+):$", function(x) return "จำนวน " .. inner(x) .. ":" end },
	{ "^Is the enemy (.+)%?$", function(x) return "ศัตรู " .. inner(x) .. " อยู่ไหม?" end },
	{ "^Do you have (.+)%?$", function(x) return "คุณมี " .. inner(x) .. " ไหม?" end },
	{ "^Are you (.+)%?$", function(x) return "คุณ " .. inner(x) .. " อยู่ไหม?" end },
	{ "^Have you (.+)%?$", function(x) return "คุณ " .. inner(x) .. " แล้วหรือยัง?" end },
	{ "^Enable (.+):$", function(x) return "เปิด " .. inner(x) .. ":" end },
	{ "^Enemy (.+):$", function(x) return (exact[x] or inner(x)) .. " ของศัตรู:" end },
}

local function translateCore(core)
	local t = exact[core] or names[core]
	if t then
		return t
	end
	local base = core:match("^(.-):$")
	if base then
		t = exact[base] or names[base]
		if t then
			return t .. ":"
		end
	end
	local key = (core:gsub("^[%d%s%+%-%.,%%%(%)]+", "")):match("%a+")
	if key then
		for _, rule in ipairs(statIndex[key:lower()] or { }) do
			local caps = { core:match(rule.pattern) }
			if caps[1] then
				local n = 0
				return (rule.th:gsub("(%+?)#", function(plus)
					n = n + 1
					local v = caps[n] or "#"
					if plus ~= "" and v:match("^[%+%-]") then
						return v
					end
					return plus .. v
				end))
			end
		end
	end
	for _, rule in ipairs(formatRules) do
		local caps = { core:match(rule.pattern) }
		if caps[1] then
			return fillFormat(rule.th, caps)
		end
	end
	for _, rule in ipairs(patternRules) do
		local x = core:match(rule[1])
		if x then
			return rule[2](x)
		end
	end
	return nil
end

local function translateSegment(seg)
	if not seg:find("%a") then
		return seg
	end
	local lead, core, trail = seg:match("^(%s*)(.-)(%s*)$")
	local t = translateCore(core)
	if t then
		return lead .. t .. trail
	end
	return seg
end

-- Whole-line format rules: colour codes are replaced by \1 markers, matched, and put back
local function translateLineByRule(line)
	if #lineRules == 0 or not line:find("%a") then
		return nil
	end
	local codes, pieces = { }, { }
	local pos = 1
	while true do
		local cs, ce = line:find("%^x%x%x%x%x%x%x", pos)
		local ds, de = line:find("%^%d", pos)
		if ds and (not cs or ds < cs) then
			cs, ce = ds, de
		end
		if not cs then
			break
		end
		t_insert(pieces, line:sub(pos, cs - 1))
		t_insert(pieces, "\1")
		t_insert(codes, line:sub(cs, ce))
		pos = ce + 1
	end
	t_insert(pieces, line:sub(pos))
	local marked = table.concat(pieces)
	for _, rule in ipairs(lineRules) do
		local caps = { marked:match(rule.pattern) }
		if caps[1] then
			local n, codeIdx = 0, 0
			local out = rule.th:gsub("%%[-+ #0]*%d*%.?%d*[dsfgx]", function(spec)
				n = n + 1
				local v = caps[n] or ""
				if spec == "%s" then
					if v == "\1" then
						codeIdx = codeIdx + 1
						return codes[codeIdx] or ""
					end
					return ""
				end
				return v
			end)
			return (out:gsub("%%%%", "%%"))
		end
	end
	return nil
end

local function translateLine(line)
	local whole = translateLineByRule(line)
	if whole then
		return whole
	end
	local parts = { }
	local pos, segStart = 1, 1
	while true do
		local s, e = line:find("%^x%x%x%x%x%x%x", pos)
		local s2, e2 = line:find("%^%d", pos)
		if s2 and (not s or s2 < s) then
			s, e = s2, e2
		end
		if not s then
			break
		end
		t_insert(parts, translateSegment(line:sub(segStart, s - 1)))
		t_insert(parts, line:sub(s, e))
		pos = e + 1
		segStart = pos
	end
	t_insert(parts, translateSegment(line:sub(segStart)))
	return table.concat(parts)
end

function thai.T(text)
	if not thai.enabled or thai.suspend > 0 or type(text) ~= "string" or not text:find("%a") then
		return text
	end
	local hit = cache[text]
	if hit then
		return hit
	end
	local out = text:gsub("[^\n]+", translateLine)
	if cacheCount > 20000 then
		clearCache()
	end
	cache[text] = out
	cacheCount = cacheCount + 1
	return out
end

function thai.SetEnabled(state)
	thai.enabled = state and true or false
	clearCache()
end

loadData()

-- Wrap the engine's text functions; the untranslated ones stay available as *Raw
DrawStringRaw = DrawStringRaw or DrawString
DrawStringWidthRaw = DrawStringWidthRaw or DrawStringWidth
DrawStringCursorIndexRaw = DrawStringCursorIndexRaw or DrawStringCursorIndex
local rawDraw, rawWidth, rawCursor = DrawStringRaw, DrawStringWidthRaw, DrawStringCursorIndexRaw
function DrawString(left, top, align, height, font, text)
	return rawDraw(left, top, align, height, font, thai.T(text))
end
function DrawStringWidth(height, font, text)
	return rawWidth(height, font, thai.T(text))
end
function DrawStringCursorIndex(height, font, text, cursorX, cursorY)
	return rawCursor(height, font, thai.T(text), cursorX, cursorY)
end

return thai
