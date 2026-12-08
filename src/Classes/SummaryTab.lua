-- Path of Building
--
-- Module: Summary Tab
-- Thai build summary: the key numbers at a glance, resistances against the cap,
-- and a short list of what to fix first, each with a shortcut to the AI assistant.
--
local t_insert = table.insert
local t_concat = table.concat
local m_max = math.max
local m_min = math.min
local m_floor = math.floor

local RES_CAP = 75
local COLOR_BAD = { 0.97, 0.44, 0.44 }
local COLOR_WARN = { 0.98, 0.75, 0.14 }
local COLOR_GOOD = { 0.29, 0.87, 0.5 }
local COLOR_GOLD = { 0.83, 0.66, 0.31 }

local ELEMENTS = {
	{ key = "Fire", label = "ไฟ" },
	{ key = "Cold", label = "น้ำแข็ง" },
	{ key = "Lightning", label = "สายฟ้า" },
	{ key = "Chaos", label = "Chaos" },
}

-- Main equipment slots worth flagging when empty (the off-hand is left out: two-handed weapons and bows use it differently)
local MAIN_SLOTS = {
	{ slot = "Helmet", label = "หมวก" },
	{ slot = "Body Armour", label = "เกราะ" },
	{ slot = "Gloves", label = "ถุงมือ" },
	{ slot = "Boots", label = "รองเท้า" },
	{ slot = "Belt", label = "เข็มขัด" },
	{ slot = "Amulet", label = "สร้อยคอ" },
	{ slot = "Ring 1", label = "แหวน 1" },
	{ slot = "Ring 2", label = "แหวน 2" },
}

local function hex(c)
	return string.format("^x%02X%02X%02X", m_floor(c[1] * 255), m_floor(c[2] * 255), m_floor(c[3] * 255))
end

local function fmtNum(n)
	if not n then
		return "-"
	end
	local s = string.format("%d", m_floor(n + 0.5))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^(-?),", "%1"))
end

---@class SummaryTab: ControlHost, Control
local SummaryTabClass = newClass("SummaryTab", "ControlHost", "Control")

function SummaryTabClass:SummaryTab(build)
	self:ControlHost()
	self:Control()
	self.build = build
	self.issues = { }
	self.issueKey = nil
	return self
end

function SummaryTabClass:Collect()
	local output = self.build.calcsTab and self.build.calcsTab.mainOutput or { }
	local issues = { }

	-- Resistances
	local low, negative = { }, false
	for _, el in ipairs(ELEMENTS) do
		if el.key ~= "Chaos" then
			local res = output[el.key .. "Resist"] or 0
			if res < RES_CAP then
				t_insert(low, string.format("%s %d%%", el.label, res))
				negative = negative or res < 0
			end
		end
	end
	if #low > 0 then
		t_insert(issues, {
			severity = negative and "bad" or "warn",
			title = negative and "ค่าต้านทานธาตุติดลบ" or "ค่าต้านทานธาตุยังไม่ถึง 75%",
			detail = t_concat(low, ", ") .. " · ดาเมจธาตุจะโดนแรงขึ้น",
			action = "ai",
			question = "ค่าต้านทานธาตุของบิลด์นี้ยังไม่ถึง 75% (" .. t_concat(low, ", ") .. ") ควรหา Resist จากช่องไหนก่อน และมีทางไหนเพิ่มได้เร็วที่สุด",
		})
	end
	local chaos = output.ChaosResist or 0
	if chaos < 0 then
		t_insert(issues, {
			severity = "warn",
			title = "ต้านทาน Chaos ติดลบ",
			detail = string.format("Chaos %d%% · ไม่บังคับ แต่จะโดนดาเมจ Chaos แรงขึ้น", chaos),
			action = "ai",
			question = string.format("ค่าต้านทาน Chaos ของบิลด์นี้คือ %d%% ควรแก้ไหม และแก้ยังไงที่คุ้มที่สุด", chaos),
		})
	end

	-- Empty equipment slots
	local empty = { }
	local slots = self.build.itemsTab and self.build.itemsTab.slots or { }
	for _, s in ipairs(MAIN_SLOTS) do
		local slot = slots[s.slot]
		if slot and (not slot.selItemId or slot.selItemId == 0) then
			t_insert(empty, s.label)
		end
	end
	if #empty > 0 then
		t_insert(issues, {
			severity = #empty >= 3 and "bad" or "warn",
			title = string.format("ช่องว่าง %d ช่อง", #empty),
			detail = t_concat(empty, " ") .. " ยังไม่ได้ใส่",
			action = "trade",
		})
	end

	-- Reservation
	if (output.SpiritUnreserved or 0) < 0 then
		t_insert(issues, {
			severity = "bad",
			title = "Spirit ไม่พอ",
			detail = string.format("ใช้เกินไป %d · บางสกิลจะเปิดไม่ได้", -output.SpiritUnreserved),
			action = "ai",
			question = "Spirit ของบิลด์นี้ติดลบ ควรตัดอะไรออก หรือหา Spirit เพิ่มจากไหน",
		})
	end
	if (output.ManaUnreserved or 0) < 0 then
		t_insert(issues, {
			severity = "bad",
			title = "Mana ที่เหลือติดลบ",
			detail = "จอง Mana เกินกว่าที่มี",
			action = "ai",
			question = "Mana ที่เหลือหลังจองของบิลด์นี้ติดลบ ควรแก้ยังไง",
		})
	end

	if #issues == 0 then
		t_insert(issues, { severity = "good", title = "ไม่พบจุดที่ต้องรีบแก้", detail = "ค่าต้านทานถึงเป้าและใส่ไอเทมครบทุกช่องหลักแล้ว" })
	end
	return output, issues
end

function SummaryTabClass:RebuildIssueButtons(issues)
	for k in pairs(self.controls) do
		self.controls[k] = nil
	end
	for i, issue in ipairs(issues) do
		if issue.action == "ai" then
			self.controls["issue" .. i] = new("ButtonControl"):ButtonControl(nil, { 0, 0, 150, 24 }, "ถาม AI ว่าแก้ยังไง", function()
				self.build.assistantTab:AskAbout("ปัญหา", nil, issue.question)
			end)
		elseif issue.action == "trade" then
			self.controls["issue" .. i] = new("ButtonControl"):ButtonControl(nil, { 0, 0, 150, 24 }, "เปิดเว็บเทรด", function()
				OpenURL("https://www.pathofexile.com/trade2")
			end)
		end
	end
	self.controls.analyse = new("ButtonControl"):ButtonControl(nil, { 0, 0, 200, 26 }, "ให้ AI วิเคราะห์ทั้งบิลด์", function()
		self.build.assistantTab.controls.analyse.onClick()
		self.build.viewMode = "ASSISTANT"
	end)
end

local function box(x, y, w, h, bg, border)
	SetDrawColor(border[1], border[2], border[3])
	DrawImage(nil, x, y, w, h)
	SetDrawColor(bg[1], bg[2], bg[3])
	DrawImage(nil, x + 1, y + 1, w - 2, h - 2)
end

local PANEL_BG = { 0.094, 0.094, 0.106 }
local PANEL_BORDER = { 0.18, 0.18, 0.2 }

function SummaryTabClass:Draw(viewPort, inputEvents)
	self.x = viewPort.x
	self.y = viewPort.y
	self.width = viewPort.width
	self.height = viewPort.height

	local output, issues = self:Collect()
	local key = { }
	for _, issue in ipairs(issues) do
		t_insert(key, issue.title .. issue.detail)
	end
	key = t_concat(key, "|")
	if key ~= self.issueKey then
		self.issueKey = key
		self.issues = issues
		self:RebuildIssueButtons(issues)
	end

	-- Lay out the issue buttons before input is processed, so clicks land on them
	local pad = 16
	local x0, y0 = viewPort.x + pad, viewPort.y + pad
	local width = viewPort.width - pad * 2
	local cardsY = y0 + 36
	local cardH = 84
	local lowerY = cardsY + cardH + 16
	local resW = m_min(380, m_floor(width * 0.4))
	local listX = x0 + resW + 16
	local listW = width - resW - 16
	local rowH = 64
	for i in ipairs(self.issues) do
		local btn = self.controls["issue" .. i]
		if btn then
			btn.x = listX + listW - 12 - 150
			btn.y = lowerY + 40 + (i - 1) * (rowH + 8) + (rowH - 24) / 2
		end
	end
	self.controls.analyse.x = x0 + width - 200
	self.controls.analyse.y = y0 + 2

	self:ProcessControlsInput(inputEvents, viewPort)

	main:DrawBackground(viewPort)

	-- Title
	DrawString(x0, y0 + 2, "LEFT", 24, "VAR BOLD", "^7สรุปบิลด์")
	DrawString(x0 + DrawStringWidth(24, "VAR BOLD", "สรุปบิลด์") + 14, y0 + 8, "LEFT", 16, "VAR", "^8อ่านจากค่าที่ PoB คำนวณ ณ ตอนนี้")

	-- Key numbers
	local minHit, minHitEl = nil, nil
	for _, el in ipairs({ { "Physical", "กายภาพ" }, { "Fire", "ไฟ" }, { "Cold", "น้ำแข็ง" }, { "Lightning", "สายฟ้า" }, { "Chaos", "Chaos" } }) do
		local v = output[el[1] .. "MaximumHitTaken"]
		if v and (not minHit or v < minHit) then
			minHit, minHitEl = v, el[2]
		end
	end
	local dps = output.FullDPS and output.FullDPS > 0 and output.FullDPS or output.CombinedDPS or output.TotalDPS
	local life = output.Life or 0
	local es = output.EnergyShield or 0
	local speed = output.EffectiveMovementSpeedMod and (output.EffectiveMovementSpeedMod - 1) * 100
	local cards = {
		{ "ดาเมจต่อวินาที (DPS)", fmtNum(dps), "^8สกิลหลักตามที่ตั้งไว้" },
		{ "ความอึดรวม (EHP)", fmtNum(output.TotalEHP), "^8Life " .. fmtNum(life) .. (es > 0 and (" · ES " .. fmtNum(es)) or "") },
		{ "โดนตีหนักสุดที่รับได้", fmtNum(minHit), minHitEl and ("^8ต่ำสุดคือ " .. minHitEl) or "" },
		{ "ความเร็วเคลื่อนที่", speed and string.format("%+d%%", m_floor(speed + 0.5)) or "-", "^8รวมผลจากไอเทมและ passive" },
	}
	local cardW = (width - 3 * 12) / 4
	for i, c in ipairs(cards) do
		local cx = x0 + (i - 1) * (cardW + 12)
		box(cx, cardsY, cardW, cardH, PANEL_BG, PANEL_BORDER)
		DrawString(cx + 14, cardsY + 10, "LEFT", 16, "VAR", "^8" .. c[1])
		DrawString(cx + 14, cardsY + 30, "LEFT", 28, "VAR BOLD", "^7" .. c[2])
		DrawString(cx + 14, cardsY + 62, "LEFT", 14, "VAR", c[3])
	end

	-- Resistances
	local resH = 40 + 4 * 46 + 30
	box(x0, lowerY, resW, resH, PANEL_BG, PANEL_BORDER)
	DrawString(x0 + 16, lowerY + 12, "LEFT", 18, "VAR BOLD", "^7ค่าต้านทาน")
	DrawString(x0 + resW - 16, lowerY + 14, "RIGHT", 14, "VAR", "^8เป้าหมาย 75%")
	for i, el in ipairs(ELEMENTS) do
		local res = output[el.key .. "Resist"] or 0
		local by = lowerY + 44 + (i - 1) * 46
		local color, note
		if res >= RES_CAP then
			color, note = COLOR_GOOD, "ถึงเป้าแล้ว"
		elseif el.key == "Chaos" then
			color, note = res < 0 and COLOR_WARN or { 0.63, 0.63, 0.67 }, "ไม่บังคับ"
		else
			color, note = res < 0 and COLOR_BAD or COLOR_WARN, string.format("ขาด %d%%", RES_CAP - res)
		end
		DrawString(x0 + 16, by, "LEFT", 16, "VAR", "^7" .. el.label)
		DrawString(x0 + resW - 16, by, "RIGHT", 16, "VAR", hex(color) .. string.format("%d%%", res) .. "^8 · " .. note)
		local barX, barY, barW = x0 + 16, by + 22, resW - 32
		SetDrawColor(0.165, 0.165, 0.185)
		DrawImage(nil, barX, barY, barW, 8)
		local frac = m_max(0, m_min(1, res / RES_CAP))
		SetDrawColor(color[1], color[2], color[3])
		DrawImage(nil, barX, barY, m_max(4, barW * frac), 8)
	end
	DrawString(x0 + 16, lowerY + resH - 24, "LEFT", 14, "VAR", "^8แดง = อันตราย · เหลือง = ควรเพิ่ม · เขียว = ถึงเป้าแล้ว")

	-- What to fix first
	local listH = 40 + #self.issues * (rowH + 8) + 8
	box(listX, lowerY, listW, listH, PANEL_BG, PANEL_BORDER)
	DrawString(listX + 16, lowerY + 12, "LEFT", 18, "VAR BOLD", "^7ควรแก้อะไรก่อน")
	DrawString(listX + listW - 16, lowerY + 14, "RIGHT", 14, "VAR", "^8เรียงจากสำคัญที่สุด")
	for i, issue in ipairs(self.issues) do
		local ry = lowerY + 40 + (i - 1) * (rowH + 8)
		local color = issue.severity == "bad" and COLOR_BAD or issue.severity == "warn" and COLOR_WARN or COLOR_GOOD
		box(listX + 12, ry, listW - 24, rowH, { color[1] * 0.14 + 0.05, color[2] * 0.14 + 0.05, color[3] * 0.14 + 0.05 }, { color[1] * 0.4, color[2] * 0.4, color[3] * 0.4 })
		SetDrawColor(color[1], color[2], color[3])
		DrawImage(nil, listX + 24, ry + 20, 24, 24)
		DrawString(listX + 36, ry + 23, "CENTER_X", 16, "VAR BOLD", "^x141416" .. (issue.severity == "good" and "OK" or tostring(i)))
		local textW = listW - 24 - 48 - (self.controls["issue" .. i] and 170 or 16)
		DrawString(listX + 60, ry + 12, "LEFT", 18, "VAR BOLD", "^7" .. issue.title)
		local detail = issue.detail
		while #detail > 0 and DrawStringWidth(14, "VAR", detail) > textW do
			detail = detail:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
		end
		DrawString(listX + 60, ry + 36, "LEFT", 14, "VAR", "^xC4C4CC" .. detail)
	end

	self:DrawControls(viewPort)
end

return SummaryTabClass
