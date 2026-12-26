-- Just enough of the game to run the add-on outside it. test_stage1.py supplies
-- `host` (time and files) and drives it. Client rules here follow docs/plan.md.
local G = { frames = {}, timers = {}, events = {}, said = {}, whispered = {}, prints = {}, bindings = {},
	lockdown = false, combat = false, hardware = false, focus = nil, online = "Test_Person", played = {}, loaded = {} }
FAKE = G

local Frame = {}
local meta = { __index = function(_, key)
	return Frame[key] or (type(key) == "string" and key:match("^%u") and function() end) or nil
end }
local function object(kind, name)
	local o = setmetatable({ kind = kind, scripts = {}, shown = true, events = {}, textures = {} }, meta)
	if name then _G[name] = o end
	return o
end
function Frame.SetScript(f, name, fn) f.scripts[name] = fn end
function Frame.RegisterEvent(f, event) f.events[event] = true end
function Frame.Show(f) f.shown = true end
function Frame.Hide(f) f.shown = false end
function Frame.SetShown(f, on) f.shown = on and true or false end
function Frame.SetPoint(f, _, _, _, x, y) f.x, f.y = x, y end
function Frame.SetColorTexture(f, r, g, b) f.color = { r, g, b } end
function Frame.CreateTexture(f)
	local t = object("Texture")
	table.insert(f.textures, t)
	return t
end
function CreateFrame(kind, name)
	local f = object(kind, name)
	table.insert(G.frames, f)
	return f
end

UIParent = object("Frame")
DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) table.insert(G.prints, text) end }
SlashCmdList = {}
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
time = function() return host.now() end
GetTime = function() return host.now() end
GetBuildInfo = function() return "1.60.1", "71619", "x", 16001 end
GetPhysicalScreenSize = function() return 2560, 1600 end
InCombatLockdown = function() return G.combat end
IsInInstance = function() return G.lockdown, G.lockdown and "party" or "none" end
-- As in WoW Forever: the surname comes separately, and a whisper needs both names.
UnitName = function() return "Test", "Person" end
Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = "_" } }
ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
GetCurrentKeyBoardFocus = function() return G.focus end
SetOverrideBinding = function(_, _, key, action) assert(not G.combat); G.bindings[key] = action end
SetOverrideBindingClick = function(_, _, key, button) assert(not G.combat); G.bindings[key] = button end
StopSound = function() end

local SEALED = newproxy()
G.SEALED = SEALED
issecretvalue = function(v) return v == SEALED end

function hooksecurefunc(name, fn)
	local original = _G[name]
	_G[name] = function(...) original(...); fn(...) end
end
G.jumps = 0
function JumpOrAscendStart() G.jumps = G.jumps + 1 end
function UseAction() end

C_Timer = {}
function C_Timer.After(delay, fn) table.insert(G.timers, { at = host.now() + delay, fn = fn }) end
function C_Timer.NewTicker(every, fn)
	local t = { at = host.now() + every, every = every, fn = fn }
	function t.Cancel(self) self.dead = true end
	table.insert(G.timers, t)
	return t
end

-- Plays only what was there at launch; once played, always playable.
function PlaySoundFile(path)
	if not host.known(path) then return false end
	if G.played[path] or host.exists(path) then
		G.played[path] = true
		host.remember(path)
		return true, 1
	end
	return false
end

C_AddOns = {}
function C_AddOns.LoadAddOn(name)
	if not host.known(name .. "\\Letter.lua") then return false, "MISSING" end
	assert(not G.loaded[name], "loaded twice: " .. name)
	G.loaded[name] = true
	assert(loadstring(host.read(name .. "\\Letter.lua")))()
	return true
end

function G.Fire(event, ...)
	for _, f in ipairs(G.frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

C_ChatInfo = { InChatMessagingLockdown = function() return G.lockdown end }
function C_ChatInfo.SendChatMessage(text, kind, _, target)
	assert(#text <= 255)
	if G.lockdown or (kind == "SAY" and not G.hardware) then
		G.Fire("ADDON_ACTION_BLOCKED", "Whisperstone", "SendChatMessage")
	elseif kind == "SAY" then
		G.Say(text)
	elseif target ~= G.online then
		assert(kind == "WHISPER")
		G.Fire("CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format(target))
	else
		assert(kind == "WHISPER")
		table.insert(G.whispered, text)
		G.Fire("CHAT_MSG_WHISPER_INFORM", text, target)
	end
end
function G.Say(text)
	table.insert(G.said, text)
	G.Fire("CHAT_MSG_SAY", G.lockdown and SEALED or text, "Test Person")
end

function G.Step()
	local now, due = host.now(), {}
	for i = #G.timers, 1, -1 do
		local t = G.timers[i]
		if t.dead then
			table.remove(G.timers, i)
		elseif t.at <= now then
			table.insert(due, 1, t)
			if t.every then t.at = now + t.every else table.remove(G.timers, i) end
		end
	end
	for _, t in ipairs(due) do if not t.dead then t.fn() end end
end

local CHAT = { GetName = function() return "ChatFrame1EditBox" end }
local MAIL = { GetName = function() return "SendMailNameEditBox" end }
function G.OpenMail(open) G.focus = open and MAIL or nil end

-- Keys as probe.ps1 sends them.
function G.Key(keys, clipboard)
	G.hardware = true
	if keys == "17+16+122" and not G.focus then
		assert(G.bindings["CTRL-SHIFT-F11"] == "OPENCHAT")
		G.focus, G.typed = CHAT, ""
	elseif keys == "17+86" and G.focus then
		assert(G.focus == CHAT, "pasted into the wrong box")
		G.typed = G.typed .. clipboard
	elseif keys == "13" then
		assert(G.focus == CHAT, "Enter with no chat box")
		G.focus = nil
		G.Say((assert(G.typed:match("^/s (.+)$"))))
	elseif keys == "17+18+16+123" then
		for _, f in ipairs(G.frames) do
			if f.shown and f.scripts.OnKeyDown then f.scripts.OnKeyDown(f, "F12") end
		end
		_G[G.bindings["CTRL-ALT-SHIFT-F12"]].scripts.OnClick()
	end
	G.hardware = false
end

function G.Jump()
	G.hardware = true
	JumpOrAscendStart()
	G.hardware = false
end

-- A gamepad button, seen by every shown frame that listens for one.
function G.PadButton()
	G.hardware = true
	for _, f in ipairs(G.frames) do
		if f.shown and f.scripts.OnGamePadButtonDown then f.scripts.OnGamePadButtonDown(f, "PAD1") end
	end
	G.hardware = false
end

-- The painted cells as "x,y,r,g,b;", or nil.
function G.Pixels()
	for _, f in ipairs(G.frames) do
		if f.textures[1] and f.shown then
			local out = {}
			for _, t in ipairs(f.textures) do
				if t.shown and t.color then
					out[#out + 1] = ("%d,%d,%d,%d,%d"):format(t.x, -t.y, t.color[1], t.color[2], t.color[3])
				end
			end
			return table.concat(out, ";")
		end
	end
end
