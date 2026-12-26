-- Whisperstone, stage 1: start-up, shared state and the /ws commands.
-- docs/plan.md says what each test is for. Nothing is sent to chat, no sound file is
-- asked about and no blocks are painted until the player types a /ws command.
local _, ns = ...

local frame = CreateFrame("Frame")
local handlers = {}
ns.frame = frame

function ns.Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage("|cffff8cf0Whisperstone|r " .. msg)
end

-- Events the client doesn't know raise an error, so ask politely.
function ns.On(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		pcall(frame.RegisterEvent, frame, event)
	end
	table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
	for _, fn in ipairs(handlers[event] or {}) do
		fn(...)
	end
end)

-- In lockdown the game hands add-ons sealed values. Comparing, matching or
-- measuring one is an error, so everything from chat passes through here first.
function ns.Sealed(value)
	return issecretvalue ~= nil and issecretvalue(value) and true or false
end

function ns.Lockdown()
	local fn = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
	if not fn then return false end
	local locked = fn()
	if ns.Sealed(locked) then return true end
	return locked and true or false
end

-- Which text box has the keyboard: 0 none, 1 the game's chat box, 2 anything else.
-- Only looks. Touching the chat box from an add-on can block typed chat.
function ns.Focus()
	local box = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
	if not box then return 0 end
	if box.IsForbidden and box:IsForbidden() then return 2 end
	local name = box.GetName and box:GetName()
	if type(name) == "string" and name:match("^ChatFrame%d+EditBox$") then return 1 end
	return 2
end

-- Records are what the program on the PC reads. Each has a number, so a gap shows
-- that one was lost. They hold scores and test filler, never anyone's chat.
ns.seq = 0
ns.records = {}
function ns.Record(kind, ...)
	ns.seq = ns.seq + 1
	local fields = { tostring(ns.seq), kind }
	for i = 1, select("#", ...) do
		fields[#fields + 1] = (tostring((select(i, ...))):gsub("[|\n]", "/"))
	end
	table.insert(ns.records, table.concat(fields, "|"))
	while #ns.records > 12 do
		table.remove(ns.records, 1)
	end
end

ns.On("ADDON_LOADED", function(name)
	if name ~= "Whisperstone" then return end
	WhisperstoneDB = WhisperstoneDB or {}
	ns.db = WhisperstoneDB
	ns.db.scores = ns.db.scores or {}
	ns.db.lock = ns.db.lock or {}
	ns.boot = time()
end)

ns.On("PLAYER_ENTERING_WORLD", function(_, isReload)
	-- After /reload carry on; after a login wait for /ws start.
	if isReload and ns.db.active then
		ns.Letters.Start(ns.db.token)
	end
end)

-- The binding is Blizzard's own, so the game opens its chat box itself. Bindings
-- can't change in combat.
local function bind()
	if InCombatLockdown() then
		ns.bindLater = true
		return
	end
	ns.bindLater = nil
	SetOverrideBinding(frame, true, "CTRL-SHIFT-F11", "OPENCHAT")
	SetOverrideBindingClick(frame, true, "CTRL-ALT-SHIFT-F12", "WhisperstoneTap", "LeftButton")
end
ns.On("PLAYER_LOGIN", bind)
ns.On("PLAYER_REGEN_ENABLED", function()
	if ns.bindLater then bind() end
end)

local HELP = {
	"/ws start CODE - connect to probe.ps1, which prints the code",
	"/ws 1 - watch where chat is locked (/ws lock shows it)",
	"/ws 2 - letters | /ws 3 - whispers to yourself",
	"/ws 4a jump, action or pad - say, sent by your next button press",
	"/ws 4b key or bind - say, sent by one tapped key",
	"/ws 4c - say, by paste and Enter | /ws 6 - the same, 30 times",
	"/ws 5 - an hour of blocks | /ws stop | /ws results | /ws reset",
}

SLASH_WHISPERSTONE1 = "/ws"
SLASH_WHISPERSTONE2 = "/whisperstone"
SlashCmdList.WHISPERSTONE = function(input)
	local cmd, arg = strtrim(input or ""):match("^(%S*)%s*(.-)$")
	cmd, arg = cmd:lower(), arg:lower()
	if cmd == "start" then
		ns.Letters.Start(arg)
	elseif cmd == "stop" then
		ns.Test.Stop()
	elseif cmd == "lock" then
		ns.Test.ShowLock()
	elseif cmd == "results" then
		ns.Test.ShowResults()
	elseif cmd == "reset" then
		ns.db.scores, ns.db.lock = {}, {}
		ns.Print("Results cleared.")
	elseif not ns.Test.Run(cmd, arg) then
		for _, line in ipairs(HELP) do ns.Print(line) end
	end
end
