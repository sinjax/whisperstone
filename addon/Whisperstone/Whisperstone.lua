-- Whisperstone: start-up, shared state and the /ws commands. docs/plan.md has the design.
-- Until the player types /ws start once, nothing is painted and no file is asked about.
local _, ns = ...

local frame = CreateFrame("Frame")
local handlers = {}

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

ns.On("ADDON_LOADED", function(name)
	if name ~= "Whisperstone" then return end
	WhisperstoneDB = WhisperstoneDB or {}
	ns.db = WhisperstoneDB
	ns.db.scores, ns.db.lock = nil, nil -- left over from the stage 1 tests
	ns.boot = time()
end)

ns.On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
	if isReload and ns.db.active then
		ns.Letters.Resume()
	elseif isLogin and ns.db.auto then
		ns.Letters.Start()
	end
end)

SLASH_WHISPERSTONE1 = "/ws"
SLASH_WHISPERSTONE2 = "/whisperstone"
SlashCmdList.WHISPERSTONE = function(input)
	local cmd = strtrim(input or ""):lower()
	if cmd == "start" then
		ns.db.auto = true
		ns.Letters.Start()
	elseif cmd == "stop" then
		ns.db.auto = nil
		ns.Letters.Stop()
		ns.Print("Stopped. /ws start connects again.")
	elseif cmd:match("^size [124]$") then
		ns.Strip.Resize(tonumber(cmd:sub(-1)))
		ns.Print("Block size " .. cmd:sub(-1) .. ". If your phone says it can't see the game, go one size up.")
	elseif cmd == "pair" then
		ns.Pair()
	else
		ns.Print("/ws start - connect to your phone, now and at every login")
		ns.Print("/ws pair - show the code that connects a phone")
		ns.Print("/ws size 1, 2 or 4 - how big the coloured blocks are")
		ns.Print("/ws stop - disconnect and stay disconnected")
	end
end
