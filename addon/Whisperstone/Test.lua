-- The stage 1 tests. A test is a row of jobs; each is announced on the strip as
-- "test:number.run", done once, and scored. Nothing is ever tried again.
local _, ns = ...

local Test = {}
ns.Test = Test

local TIMEOUT, GAP = 8, 2
local run -- the test in progress
local held -- a /say waiting for a hardware event
local pad -- the frame that catches a gamepad button for 4a pad

local JOBS = { ["2"] = 10, ["3"] = 5, ["4a"] = 3, ["4b"] = 10, ["4c"] = 10, ["6"] = 30 }
local PAD_JOBS = 8 -- enough to reach into a fight
local MODES = {
	["4a"] = { jump = true, action = true, pad = true },
	["4b"] = { key = true, bind = true },
}

local function sayText(r)
	return ("whisperstone test %s %d"):format(r.id, r.k)
end

---------------------------------------------------------------------------
-- Jobs and scores
---------------------------------------------------------------------------

local nextJob

local function finish(result, detail)
	local r = run
	if not r or not r.waiting then return end
	r.waiting, held, ns.job = nil, nil, nil
	local name = r.id .. (r.mode and " " .. r.mode or "") .. (r.combat and " combat" or "")
	local score = ns.db.scores[name] or {}
	ns.db.scores[name] = score
	score[result] = (score[result] or 0) + 1
	ns.Record("R", r.id, r.mode or "-", r.k, result, r.combat and "C" or "-",
		r.lockdown and "L" or "-", r.flips, detail or "")
	C_Timer.After(GAP, function()
		if run == r then nextJob() end
	end)
end

function nextJob()
	local r = run
	r.k = r.k + 1
	if r.k > (r.mode == "pad" and PAD_JOBS or JOBS[r.id]) then
		run = nil
		pad:Hide()
		ns.Record("E", r.id)
		ns.Print(("Test %s finished. /ws results shows the scores."):format(r.id))
		return
	end
	r.waiting, r.flips = true, 0
	r.combat, r.lockdown = InCombatLockdown(), ns.Lockdown()
	r.sent, r.press, r.since = nil, nil, GetTime()
	ns.job = ("%s:%d.%d"):format(r.id, r.k, r.number)
	if r.id == "4a" or r.id == "4b" then
		held = sayText(r)
		if r.id == "4a" then ns.Print(("Say %d of %d is waiting for your button."):format(r.k, r.mode == "pad" and PAD_JOBS or JOBS[r.id])) end
	end
	local k = r.k
	C_Timer.After(r.id == "4a" and 60 or TIMEOUT, function()
		if run ~= r or r.k ~= k then return end
		if r.lockdown and (r.id == "4c" or r.id == "6") then
			finish("unconfirmed") -- the echo is sealed: only the player can see it
		else
			finish(r.sent and "unseen" or "nothing")
		end
	end)
end

-- WoW Forever characters have a surname, which UnitName gives separately. A
-- whisper to the first name alone finds nobody, so join them as Blizzard does.
local function ownName()
	local first, surname = UnitName("player")
	if not surname or surname == "" then return first end
	return first .. Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR .. surname
end

local function send(text, kind, target)
	run.sent = text
	local ok, err = pcall(C_ChatInfo.SendChatMessage, text, kind, nil, target)
	if not ok then finish("error", err) end
end

-- Called from inside a button or key press.
local function release(by, button)
	if not held or not run or run.mode ~= by then return end
	local text = held
	held = nil
	-- What the fight and the wait were like at the press itself, not at the start.
	run.press = ("%s after %.0fs %s"):format(InCombatLockdown() and "fighting" or "calm", GetTime() - run.since, button or "")
	send(text, "SAY")
end

---------------------------------------------------------------------------
-- What happened
---------------------------------------------------------------------------

local function heard(text)
	if not run or not run.waiting or ns.Sealed(text) or type(text) ~= "string" then return end
	if run.sent and text == run.sent then finish("ok", run.press) end
	-- For 4c and 6 the PC types it, so the add-on never sent anything itself.
	if run and run.waiting and (run.id == "4c" or run.id == "6") and text == sayText(run) then finish("ok") end
end
ns.On("CHAT_MSG_SAY", heard)
ns.On("CHAT_MSG_WHISPER_INFORM", heard)

-- The game's answer to a whisper when the name is wrong.
ns.On("CHAT_MSG_SYSTEM", function(text)
	if not run or not run.waiting or run.id ~= "3" or not run.sent then return end
	if ns.Sealed(text) or type(text) ~= "string" then return end
	if text:lower() == ERR_CHAT_PLAYER_NOT_FOUND_S:format(ownName()):lower() then finish("noplayer") end
end)

local function blocked(addon, func)
	if addon == "Whisperstone" then finish("blocked", func) end
end
ns.On("ADDON_ACTION_BLOCKED", blocked)
ns.On("ADDON_ACTION_FORBIDDEN", blocked)

-- The interface swapping between gamepad and keyboard, which would be annoying.
local function flipped()
	if run and run.waiting then run.flips = run.flips + 1 end
end
ns.On("GAME_PAD_ACTIVE_CHANGED", flipped)
ns.On("INPUT_DEVICE_INTERFACE_TRANSITION", flipped)

function Test.OnLetter(n, text)
	local a, b = ns.Codec.Fletcher16({ text:byte(1, -1) }, 1, #text)
	ns.Record("G", n, #text, a * 256 + b) -- the PC checks this against what it wrote
	if not run or not run.waiting then return end
	if run.id == "2" then
		finish("ok")
	elseif run.id == "3" then
		if ns.Lockdown() then
			finish("lockdown")
		else
			send(text, "WHISPER", ownName())
		end
	end
end

---------------------------------------------------------------------------
-- Ways to catch a real press for /say
---------------------------------------------------------------------------

local hooked = {}
local function hook(func, by)
	if hooked[func] or type(_G[func]) ~= "function" then return end
	hooked[func] = true
	hooksecurefunc(func, function() release(by) end)
end

-- This one may take the press for itself: test 4a pad shows if passing it on works.
pad = CreateFrame("Frame", nil, UIParent)
pad:Hide()
pad:SetAllPoints(UIParent)
pad:EnableGamePadButton(true)
pad:SetPropagateKeyboardInput(true)
-- Topmost, to hear a button before the game's own controller bars can keep it.
pad:SetFrameStrata("TOOLTIP")
pad:SetScript("OnGamePadButtonDown", function(_, button) release("pad", button) end)

local keys = CreateFrame("Frame", nil, UIParent)
keys:Hide()
keys:EnableKeyboard(true)
keys:SetPropagateKeyboardInput(true)
keys:SetScript("OnKeyDown", function(_, key)
	if key == "F12" then release("key") end
end)

local tap = CreateFrame("Button", "WhisperstoneTap", UIParent)
tap:RegisterForClicks("AnyDown")
tap:SetScript("OnClick", function() release("bind") end)

---------------------------------------------------------------------------
-- Test 1: where chat is locked
---------------------------------------------------------------------------

local watcher, encounter
ns.On("ENCOUNTER_START", function() encounter = true end)
ns.On("ENCOUNTER_END", function() encounter = nil end)

local function place()
	local _, kind = IsInInstance()
	return ("%s, %s"):format(kind == "none" and "open world" or kind or "?",
		encounter and "boss" or InCombatLockdown() and "fighting" or "calm")
end

local function tally(key, field)
	local row = ns.db.lock[key] or { locked = 0, open = 0, sealed = 0, plain = 0 }
	ns.db.lock[key] = row
	row[field] = row[field] + 1
end

local last
local function watch()
	local key, locked = place(), ns.Lockdown()
	tally(key, locked and "locked" or "open")
	if last ~= key .. tostring(locked) then
		last = key .. tostring(locked)
		ns.Record("L", key, locked and "locked" or "open")
	end
end

for _, kind in ipairs({ "SAY", "YELL", "WHISPER", "PARTY", "PARTY_LEADER", "INSTANCE_CHAT", "RAID", "GUILD", "CHANNEL" }) do
	ns.On("CHAT_MSG_" .. kind, function(text)
		if watcher then tally(place(), ns.Sealed(text) and "sealed" or "plain") end
	end)
end

function Test.ShowLock()
	ns.Print("Chat, by place (seconds locked / open, lines sealed / readable):")
	for key, row in pairs(ns.db.lock) do
		ns.Print(("%s: %d / %d, %d / %d"):format(key, row.locked, row.open, row.sealed, row.plain))
	end
end

---------------------------------------------------------------------------
-- Test 5: an hour of blocks
---------------------------------------------------------------------------

local filler
local function fill()
	filler.k = filler.k + 1
	local parts = {}
	for i = 1, math.random(30, 60) do
		parts[i] = ("%03d"):format(math.random(0, 999))
	end
	ns.Record("F", filler.k, table.concat(parts))
	if filler.k >= 3600 then
		Test.StopFiller()
		ns.Print("Test 5 finished. probe.ps1 has the score.")
	end
end

function Test.StopFiller()
	if not filler then return end
	filler.ticker:Cancel()
	ns.Record("E", "5", filler.k)
	filler = nil
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------

local number = 0

function Test.Run(id, mode)
	if id == "1" then
		watcher = watcher or C_Timer.NewTicker(1, watch)
		ns.Print("Watching. Visit a city, fight outdoors, enter a dungeon, pull trash, fight a boss. Then /ws lock.")
		return true
	end
	if not JOBS[id] and id ~= "5" then return false end
	if not ns.db.active then
		ns.Print("Type /ws start first.")
		return true
	end
	if run or filler then
		ns.Print("A test is running. /ws stop ends it.")
		return true
	end
	if (id == "2" or id == "3") and not ns.lettersWork then
		ns.Print("Not connected yet, so letters can't arrive. Try /ws start.")
		return true
	end
	if MODES[id] and not MODES[id][mode] then
		ns.Print(id == "4a" and "Choose one: /ws 4a jump, /ws 4a action or /ws 4a pad"
			or "Choose one: /ws 4b key or /ws 4b bind")
		return true
	end
	if id == "5" then
		filler = { k = 0, ticker = C_Timer.NewTicker(1, fill) }
		ns.Print("An hour of blocks. Just play. /ws stop ends it early and still counts.")
		return true
	end
	if InCombatLockdown() and (mode == "pad" or mode == "key") then
		ns.Print("Start this one out of combat.")
		return true
	end
	if mode == "jump" then hook("JumpOrAscendStart", "jump") end
	if mode == "action" then hook("UseAction", "action") end
	keys:SetShown(mode == "key")
	pad:SetShown(mode == "pad") -- listens for the whole test: starting to in a fight seems not to work
	number = number + 1
	run = { id = id, mode = MODES[id] and mode or nil, k = 0, number = number }
	ns.Print(("Test %s starts."):format(id))
	nextJob()
	return true
end

function Test.Stop()
	run, held, ns.job = nil, nil, nil
	pad:Hide()
	Test.StopFiller()
	if watcher then watcher:Cancel() end
	watcher = nil
	ns.Print("Stopped.")
	-- Leave the last records up long enough to be read.
	C_Timer.After(2, function()
		if not run and not filler then ns.Letters.Stop() end
	end)
end

function Test.ShowResults()
	local any
	for name, score in pairs(ns.db.scores) do
		any = true
		local parts = {}
		for result, count in pairs(score) do parts[#parts + 1] = count .. " " .. result end
		ns.Print("Test " .. name .. ": " .. table.concat(parts, ", "))
	end
	if not any then ns.Print("No scores yet.") end
	Test.ShowLock()
end
