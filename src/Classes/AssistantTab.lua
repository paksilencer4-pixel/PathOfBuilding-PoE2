-- Path of Building
--
-- Module: Assistant Tab
-- Thai build assistant: sends a summary of the current build to Claude (Anthropic API,
-- with the user's own API key) and shows the answer. Also helps with trade searches.
--
local t_insert = table.insert
local t_concat = table.concat
local m_max = math.max
local dkjson = require "dkjson"

local API_URL = "https://api.anthropic.com/v1/messages"
local MODELS = {
	{ label = "Claude Sonnet 5.5 (แนะนำ)", model = "claude-sonnet-5-5" },
	{ label = "Claude Opus 5.5 (ละเอียดสุด)", model = "claude-opus-5-5" },
	{ label = "Claude Haiku 5.5 (เร็ว/ถูก)", model = "claude-haiku-5-5" },
}
local LINE_HEIGHT = 16
local MAX_HISTORY = 12

local SYSTEM_PROMPT = [[คุณคือผู้ช่วยวางแผนบิลด์ Path of Exile 2 ที่อยู่ในโปรแกรม Path of Building (PoB) ภาษาไทย
- ตอบเป็นภาษาไทย แต่ใช้ชื่อสกิล ไอเทม ม็อด และศัพท์ในเกมเป็นภาษาอังกฤษตามที่เห็นในเกม
- ใช้ข้อมูลบิลด์และตัวเลขที่ PoB คำนวณให้เป็นหลัก ห้ามแต่งตัวเลขที่ไม่มีในข้อมูล
- ถ้าไม่แน่ใจหรือข้อมูลไม่พอ ให้บอกตรง ๆ และบอกว่าต้องเช็คอะไรเพิ่ม
- ข้อมูลเกมใน PoB อาจยังไม่ตรงกับแพตช์ล่าสุด ให้เตือนเมื่อคำแนะนำขึ้นกับการเปลี่ยนแปลงล่าสุด
- ไม่รู้ราคาตลาดจริง: ถ้าพูดถึงราคา ให้บอกว่าเป็นการประมาณ และแนะนำให้เช็คในเว็บเทรดหรือฟีเจอร์เทรดของ PoB
- เขียนกระชับ จัดเป็นหัวข้อสั้น ๆ ใช้ขีด (-) นำรายการ ไม่ต้องใช้ตาราง ไม่ใช้ markdown ตัวหนา]]

local PROMPT_ANALYSE = [[วิเคราะห์บิลด์นี้ให้หน่อย:
1. สรุปบิลด์ใน 2-3 บรรทัด (สกิลหลัก วิธีทำดาเมจ ชั้นป้องกัน)
2. จุดแข็ง
3. จุดอ่อนที่น่าห่วงที่สุด เช่น Resistance ไม่เต็ม, EHP ต่ำ, ขาด ailment immunity, ทรัพยากรไม่พอ
4. สิ่งที่ควรปรับก่อน เรียงตามความคุ้มค่า (Passive, เจม, ไอเทม, การตั้งค่า)]]

local PROMPT_TRADE = [[ช่วยวางแผนอัปเกรดไอเทมและการเทรดสำหรับบิลด์นี้:
1. ช่องไหนควรอัปเกรดก่อน และเพราะอะไร
2. สำหรับแต่ละช่อง: base ที่ควรหา และม็อดที่ควรกรองในเว็บเทรด (ชื่อม็อดภาษาอังกฤษตามเว็บเทรด พร้อมค่าขั้นต่ำที่เหมาะสม)
3. ม็อดที่ไม่จำเป็นต้องจ่ายแพง
4. ยูนีคที่น่าลองถ้ามี บอกเงื่อนไขว่าเหมาะเมื่อไหร่]]

-- Thai has no spaces between words: wrap by display width, keeping marks with their base
-- character and never starting a line with a following vowel.
local function isThaiNoBreakBefore(ch)
	-- combining marks, and SARA A / AA / AM / LAKKHANGYAO, attach to the previous character
	return ch:match("^\224\184[\177\180-\186]") or ch:match("^\224\185[\135-\142]") or ch:match("^\224\184[\176\178\179]") or ch == "\224\185\133"
end
local function isThaiNoBreakAfter(ch)
	-- leading vowels SARA E .. SARA AI MAIMALAI stay with the next consonant
	return ch:match("^\224\185[\128-\132]")
end

local function wrapLine(line, width, font)
	if line == "" then
		return { "" }
	end
	if DrawStringWidthRaw(LINE_HEIGHT, font, line) <= width then
		return { line }
	end
	local chars = { }
	for ch in line:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		t_insert(chars, ch)
	end
	local out = { }
	local start = 1
	while start <= #chars do
		-- grow the line one character at a time, remembering the last good break point
		local lastBreak, lastSpace
		local i = start
		local current = ""
		while i <= #chars do
			local candidate = current .. chars[i]
			if DrawStringWidthRaw(LINE_HEIGHT, font, candidate) > width and i > start then
				break
			end
			current = candidate
			if chars[i] == " " then
				lastSpace = i
			end
			local nextCh = chars[i + 1]
			if nextCh and not isThaiNoBreakBefore(nextCh) and not isThaiNoBreakAfter(chars[i]) then
				lastBreak = i
			end
			i = i + 1
		end
		if i > #chars then
			t_insert(out, current)
			break
		end
		local stop = lastSpace or lastBreak or (i - 1)
		local piece = t_concat(chars, "", start, stop)
		t_insert(out, (piece:gsub("%s+$", "")))
		start = stop + 1
		while chars[start] == " " do
			start = start + 1
		end
	end
	return out
end

---@class AssistantTab: ControlHost, Control
local AssistantTabClass = newClass("AssistantTab", "ControlHost", "Control")

function AssistantTabClass:AssistantTab(build)
	self:ControlHost()
	self:Control()
	self.build = build
	self.history = { }
	self.transcript = { }
	self.busy = false
	self.wrapWidth = 0

	self.controls.intro = new("LabelControl"):LabelControl({ "TOPLEFT", self, "TOPLEFT" }, { 8, 8, 0, 16 }, "^7ผู้ช่วยบิลด์ ใช้ Claude ผ่าน API ด้วย API key ของคุณเอง (สมัครที่ console.anthropic.com คิดเงินตามการใช้งาน)")
	self.controls.keyLabel = new("LabelControl"):LabelControl({ "TOPLEFT", self.controls.intro, "BOTTOMLEFT" }, { 0, 10, 0, 16 }, "^7API key:")
	self.controls.apiKey = new("EditControl"):EditControl({ "LEFT", self.controls.keyLabel, "RIGHT" }, { 8, 0, 320, 20 }, main.assistantApiKey or "", nil, "%C", 200, function(buf)
		main.assistantApiKey = buf
		if main.assistantRememberKey then
			main:SaveSettings()
		end
	end)
	self.controls.apiKey:SetProtected(true)
	self.controls.rememberKey = new("CheckBoxControl"):CheckBoxControl({ "LEFT", self.controls.apiKey, "RIGHT" }, { 150, 0, 20 }, "^7จำ key ในเครื่องนี้:", function(state)
		main.assistantRememberKey = state
		main:SaveSettings()
	end)
	self.controls.rememberKey.tooltipText = "เก็บ API key ไว้ในไฟล์ Settings.xml ของ PoB ในเครื่องนี้ (ไม่เข้ารหัส) ถ้าไม่ติ๊ก ต้องใส่ใหม่ทุกครั้งที่เปิดโปรแกรม"
	self.controls.rememberKey.state = main.assistantRememberKey
	self.controls.modelLabel = new("LabelControl"):LabelControl({ "TOPLEFT", self.controls.keyLabel, "BOTTOMLEFT" }, { 0, 10, 0, 16 }, "^7โมเดล:")
	local modelList = { }
	local modelIndex = 1
	for i, m in ipairs(MODELS) do
		t_insert(modelList, m.label)
		if m.model == main.assistantModel then
			modelIndex = i
		end
	end
	self.controls.model = new("DropDownControl"):DropDownControl({ "LEFT", self.controls.modelLabel, "RIGHT" }, { 8, 0, 260, 20 }, modelList, function(index)
		main.assistantModel = MODELS[index].model
		main:SaveSettings()
	end)
	self.controls.model.selIndex = modelIndex

	self.controls.analyse = new("ButtonControl"):ButtonControl({ "TOPLEFT", self.controls.modelLabel, "BOTTOMLEFT" }, { 0, 12, 170, 22 }, "วิเคราะห์บิลด์", function()
		self:Ask(PROMPT_ANALYSE, true)
	end)
	self.controls.trade = new("ButtonControl"):ButtonControl({ "LEFT", self.controls.analyse, "RIGHT" }, { 8, 0, 200, 22 }, "แนะนำอัปเกรด/เทรด", function()
		self:Ask(PROMPT_TRADE, true)
	end)
	self.controls.openTrade = new("ButtonControl"):ButtonControl({ "LEFT", self.controls.trade, "RIGHT" }, { 8, 0, 150, 22 }, "เปิดเว็บเทรด", function()
		OpenURL("https://www.pathofexile.com/trade2")
	end)
	self.controls.openTrade.tooltipText = "เปิดเว็บเทรด PoE2 ในเบราว์เซอร์ ถ้าจะค้นหาจากไอเทมในบิลด์ ใช้ปุ่มเทรดในแท็บไอเทมของ PoB"
	self.controls.clear = new("ButtonControl"):ButtonControl({ "LEFT", self.controls.openTrade, "RIGHT" }, { 8, 0, 100, 22 }, "ล้างแชท", function()
		self.history = { }
		self.transcript = { }
		self:RebuildList()
	end)
	self.controls.copy = new("ButtonControl"):ButtonControl({ "LEFT", self.controls.clear, "RIGHT" }, { 8, 0, 120, 22 }, "คัดลอกคำตอบ", function()
		for i = #self.transcript, 1, -1 do
			if self.transcript[i].role == "assistant" then
				Copy(self.transcript[i].text)
				return
			end
		end
	end)

	self.controls.output = new("TextListControl"):TextListControl({ "TOPLEFT", self.controls.analyse, "BOTTOMLEFT" }, { 0, 12, 0, 0 }, nil, { })
	self.controls.output.width = function()
		return self.width - 16
	end
	self.controls.output.height = function()
		return self.height - 180
	end

	self.controls.question = new("EditControl"):EditControl({ "TOPLEFT", self.controls.output, "BOTTOMLEFT" }, { 0, 10, 0, 22 }, "", nil, "%C", 2000, nil, nil, nil, true)
	self.controls.question.placeholder = "พิมพ์คำถามเกี่ยวกับบิลด์นี้ เช่น ควรเปลี่ยนซัพพอร์ตตัวไหน / Resistance ขาดเท่าไหร่"
	self.controls.question.width = function()
		return self.width - 140
	end
	self.controls.send = new("ButtonControl"):ButtonControl({ "LEFT", self.controls.question, "RIGHT" }, { 8, 0, 100, 22 }, "ส่ง", function()
		local q = self.controls.question.buf
		if q:match("%S") then
			self.controls.question:SetText("")
			self:Ask(q, #self.history == 0)
		end
	end)
	self.controls.send.enabled = function()
		return not self.busy
	end
	self.controls.analyse.enabled = self.controls.send.enabled
	self.controls.trade.enabled = self.controls.send.enabled

	self:AddMessage("info", "กด \"วิเคราะห์บิลด์\" หรือพิมพ์คำถามด้านล่าง ผู้ช่วยจะได้รับสรุปบิลด์ (คลาส เลเวล สกิล เจม ไอเทม Passive และค่าที่ PoB คำนวณ) ไม่ได้ส่งไฟล์บิลด์ทั้งไฟล์")
	return self
end

-- Text summary of the current build, sent with the first question of a conversation
function AssistantTabClass:BuildSummary()
	local build = self.build
	local out = { }
	local function add(line)
		t_insert(out, line)
	end
	pcall(function()
		local spec = build.spec
		add(string.format("คลาส: %s / %s, เลเวล %d", spec.curClassName or "?", spec.curAscendClassName or "None", build.characterLevel or 0))
	end)
	pcall(function()
		local group = build.skillsTab.socketGroupList[build.mainSocketGroup]
		if group then
			add("สกิลหลัก: " .. (group.displayLabel or "?"))
		end
	end)
	pcall(function()
		local o = build.calcsTab.mainOutput
		local keys = { "FullDPS", "CombinedDPS", "TotalDPS", "TotalDot", "AverageHit", "Speed", "CritChance", "CritMultiplier", "HitChance",
			"Life", "LifeUnreserved", "EnergyShield", "Mana", "ManaUnreserved", "Spirit", "SpiritUnreserved", "Armour", "Evasion", "Ward",
			"FireResist", "ColdResist", "LightningResist", "ChaosResist", "FireResistOverCap", "ColdResistOverCap", "LightningResistOverCap",
			"BlockChance", "SpellBlockChance", "EffectiveMovementSpeedMod", "TotalEHP", "PhysicalMaximumHitTaken", "FireMaximumHitTaken",
			"ColdMaximumHitTaken", "LightningMaximumHitTaken", "ChaosMaximumHitTaken", "LifeRegenRecovery", "ManaRegenRecovery",
			"Str", "Dex", "Int" }
		local parts = { }
		for _, k in ipairs(keys) do
			local v = o[k]
			if type(v) == "number" and v ~= 0 then
				t_insert(parts, string.format("%s=%s", k, (v % 1 == 0) and tostring(v) or string.format("%.2f", v)))
			end
		end
		add("ค่าที่ PoB คำนวณ: " .. t_concat(parts, ", "))
	end)
	pcall(function()
		add("เจม:")
		for i, group in ipairs(build.skillsTab.socketGroupList) do
			local gems = { }
			for _, gem in ipairs(group.gemList or { }) do
				t_insert(gems, string.format("%s%s (lv%s q%s)", gem.enabled == false and "[ปิด] " or "", gem.nameSpec or "?", tostring(gem.level or "?"), tostring(gem.quality or 0)))
			end
			add(string.format("- กลุ่ม %d%s%s: %s", i, group.enabled == false and " [ปิด]" or "", (group.slot and group.slot ~= "") and (" ใน " .. group.slot) or "", t_concat(gems, ", ")))
		end
	end)
	pcall(function()
		add("ไอเทมที่ใส่:")
		for _, slot in ipairs(build.itemsTab.orderedSlots) do
			local item = slot.selItemId and build.itemsTab.items[slot.selItemId]
			if item and not slot.inactive then
				local raw = item:BuildRaw():gsub("\r", "")
				local lines = { }
				for line in raw:gmatch("[^\n]+") do
					if not line:match("^Unique ID:") and not line:match("^Item Level:") and not line:match("^LevelReq:") and not line:match("^Implicits:") then
						t_insert(lines, line)
					end
				end
				add(string.format("[%s] %s", slot.slotName, t_concat(lines, " | ")))
			end
		end
	end)
	pcall(function()
		local keystones, notables, count = { }, { }, 0
		for _, node in pairs(build.spec.allocNodes) do
			count = count + 1
			if node.type == "Keystone" then
				t_insert(keystones, node.dn)
			elseif node.type == "Notable" or node.isNotable then
				t_insert(notables, node.dn)
			end
		end
		table.sort(keystones)
		table.sort(notables)
		add(string.format("Passive ที่ลง: %d โหนด", count))
		if #keystones > 0 then
			add("Keystone: " .. t_concat(keystones, ", "))
		end
		if #notables > 0 then
			add("Notable: " .. t_concat(notables, ", "))
		end
	end)
	pcall(function()
		local parts = { }
		for k, v in pairs(build.configTab.input or { }) do
			if type(v) ~= "table" and not k:match("^quest") and not k:match("BypassCD$") and not k:match("Enable%u") then
				t_insert(parts, k .. "=" .. tostring(v))
			end
		end
		table.sort(parts)
		if #parts > 0 then
			add("การตั้งค่า (Config): " .. t_concat(parts, ", "))
		end
	end)
	return t_concat(out, "\n")
end

function AssistantTabClass:AddMessage(role, text)
	t_insert(self.transcript, { role = role, text = text })
	self:RebuildList()
end

function AssistantTabClass:RebuildList()
	local width = m_max(100, (self.controls.output:GetSize()) - 30)
	self.wrapWidth = width
	local list = { }
	local headers = { user = "^xE0C080คุณ:", assistant = "^x80C0FFผู้ช่วย:", error = "^xFF6060ผิดพลาด:", info = "^x909090" }
	for _, msg in ipairs(self.transcript) do
		if msg.role ~= "info" then
			t_insert(list, { height = LINE_HEIGHT, headers[msg.role] or "^7" })
		end
		local colour = msg.role == "info" and "^x909090" or "^7"
		for para in (msg.text .. "\n"):gmatch("(.-)\n") do
			for _, line in ipairs(wrapLine(para, width, "VAR")) do
				t_insert(list, { height = LINE_HEIGHT, colour .. line })
			end
		end
		t_insert(list, { height = 8, "" })
	end
	self.controls.output.list = list
	-- keep the newest text in view
	local total = 0
	for _, l in ipairs(list) do
		total = total + l.height
	end
	local _, height = self.controls.output:GetSize()
	self.controls.output.controls.scrollBar:SetContentDimension(total, height - 4)
	self.controls.output.controls.scrollBar:SetOffset(total)
end

function AssistantTabClass:Ask(question, includeBuild)
	if self.busy then
		return
	end
	local key = self.controls.apiKey.buf
	if not key or not key:match("%S") then
		self:AddMessage("error", "ยังไม่ได้ใส่ API key")
		return
	end
	local content = question
	if includeBuild or #self.history == 0 then
		content = "ข้อมูลบิลด์จาก PoB:\n" .. self:BuildSummary() .. "\n\nคำถาม:\n" .. question
	end
	t_insert(self.history, { role = "user", content = content })
	while #self.history > MAX_HISTORY do
		table.remove(self.history, 1)
	end
	while self.history[1] and self.history[1].role ~= "user" do
		table.remove(self.history, 1)
	end
	self:AddMessage("user", question)
	self.busy = true
	self:AddMessage("info", "กำลังถามผู้ช่วย...")
	local body = dkjson.encode({
		model = main.assistantModel or MODELS[1].model,
		max_tokens = 2500,
		system = SYSTEM_PROMPT,
		messages = self.history,
	})
	local header = "x-api-key: " .. key:gsub("%s", "") .. "\nanthropic-version: 2023-06-01\ncontent-type: application/json"
	launch:DownloadPage(API_URL, function(response, errMsg)
		self.busy = false
		-- drop the "asking..." line
		if self.transcript[#self.transcript] and self.transcript[#self.transcript].role == "info" then
			table.remove(self.transcript)
		end
		local data = response and response.body and dkjson.decode(response.body)
		if errMsg or not data or data.type == "error" then
			local detail = data and data.error and data.error.message or errMsg or "ไม่ได้รับข้อมูล"
			if tostring(errMsg):match("401") then
				detail = "API key ไม่ถูกต้อง (" .. detail .. ")"
			end
			-- forget the unanswered question so the conversation stays valid
			table.remove(self.history)
			self:AddMessage("error", detail)
			return
		end
		local texts = { }
		for _, block in ipairs(data.content or { }) do
			if block.type == "text" and block.text then
				t_insert(texts, block.text)
			end
		end
		local answer = t_concat(texts, "\n"):gsub("%*%*", "")
		t_insert(self.history, { role = "assistant", content = answer })
		self:AddMessage("assistant", answer)
	end, { header = header, body = body })
end

function AssistantTabClass:Draw(viewPort, inputEvents)
	self.x = viewPort.x
	self.y = viewPort.y
	self.width = viewPort.width
	self.height = viewPort.height

	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "RETURN" and self.controls.question.hasFocus then
			self.controls.send.onClick()
			inputEvents[id] = nil
		end
	end
	self:ProcessControlsInput(inputEvents, viewPort)

	-- re-wrap when the window is resized
	local width = m_max(100, (self.controls.output:GetSize()) - 30)
	if width ~= self.wrapWidth then
		self:RebuildList()
	end

	main:DrawBackground(viewPort)
	self:DrawControls(viewPort)
end

-- Opened from other tabs: right-click on an equipped item, Alt+right-click on a passive node,
-- or the "ถาม AI" buttons on the summary tab.
function AssistantTabClass:AskAbout(kind, detail, question)
	self.build.viewMode = "ASSISTANT"
	local q = question or ("ช่วยอธิบาย" .. kind .. "นี้ และบอกว่าเหมาะกับบิลด์ของฉันไหม ถ้าควรเปลี่ยนหรืออัปเกรด ควรหาแบบไหน")
	if detail and detail ~= "" then
		q = q .. "\n\n" .. kind .. ":\n" .. detail
	end
	self:Ask(q, true)
end

function AssistantTabClass:OpenAskMenu(kind, title, detail)
	local controls = { }
	controls.title = new("LabelControl"):LabelControl(nil, { 0, 22, 0, 16 }, "^7" .. title)
	controls.ask = new("ButtonControl"):ButtonControl(nil, { 0, 50, 300, 24 }, "ถาม AI เกี่ยวกับ" .. kind .. "นี้", function()
		main:ClosePopup()
		self:AskAbout(kind, detail)
	end)
	controls.trade = new("ButtonControl"):ButtonControl(nil, { 0, 80, 300, 24 }, "เปิดเว็บเทรดหาของที่ดีกว่า", function()
		main:ClosePopup()
		OpenURL("https://www.pathofexile.com/trade2")
	end)
	controls.cancel = new("ButtonControl"):ButtonControl(nil, { 0, 114, 100, 22 }, "ยกเลิก", function()
		main:ClosePopup()
	end)
	main:OpenPopup(m_max(340, DrawStringWidth(16, "VAR", title) + 40), 146, "ผู้ช่วย AI", controls, "ask", nil, "cancel")
end

return AssistantTabClass
