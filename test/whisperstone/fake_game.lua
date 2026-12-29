-- Just enough of the game to run the add-on outside it. test_whisperstone.py supplies
-- `host` (time and files) and drives it. Client rules here follow docs/plan.md.
local G = { frames = {}, timers = {}, events = {}, said = {}, prints = {},
	lockdown = false, combat = false, hardware = false, group = false, emotePress = false,
	online = "Test_Person", played = {}, loaded = {} }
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
function Frame.SetFrameStrata(f, strata) f.strata = strata end
function Frame.Show(f) f.shown = true end
function Frame.Hide(f) f.shown = false end
function Frame.IsShown(f) return f.shown end
function Frame.SetShown(f, on) f.shown = on and true or false end
function Frame.SetPoint(f, _, _, _, x, y) f.x, f.y = x, y end
function Frame.SetSize(f, width) f.width = width end
function Frame.SetColorTexture(f, r, g, b) f.color = { r, g, b } end
function Frame.CreateTexture(f)
	local t = object("Texture")
	table.insert(f.textures, t)
	return t
end
function Frame.CreateFontString() return object("FontString") end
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
-- As in WoW Forever: the surname comes separately, and a whisper needs both names.
UnitName = function() return "Test", "Person" end
Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = "_" } }
ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
IsInGroup = function(category) return G.group and category == nil end
IsInRaid = function() return false end
IsInGuild = function() return true end
LE_PARTY_CATEGORY_INSTANCE = 2
GetChannelName = function(n) return n == 1 and 1 or 0, "General - Test Woods" end
AddonCompartmentFrame = { RegisterAddon = function(_, entry) G.menu = entry end }
Minimap = object("Frame")
Minimap.GetWidth = function() return 200 end
Minimap.GetHeight = Minimap.GetWidth
Minimap.GetCenter = function() return 900, 700 end
Minimap.GetEffectiveScale = function() return 1 end
GetCursorPosition = function() return 900, 800 end
UISpecialFrames = {}
UnitGUID = function() return "me" end
StopSound = function() end

local SEALED = newproxy()
G.SEALED = SEALED
issecretvalue = function(v) return v == SEALED end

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

-- Who says what is in G.said as "KIND target: text". Echoes come a moment later.
local function show(line, event, text, sender, guid, channel, index)
	table.insert(G.said, line)
	C_Timer.After(0.1, function()
		if G.lockdown then text, sender, guid = SEALED, SEALED, SEALED end
		G.Fire(event, text, sender, "", channel or "", "", "", 0, index or 0, "", 0, 0, guid)
	end)
end

C_ChatInfo = { InChatMessagingLockdown = function() return G.lockdown end }
function C_ChatInfo.SendChatMessage(text, kind, _, target)
	assert(#text <= 255)
	if G.lockdown or ((kind == "SAY" or kind == "CHANNEL") and not G.hardware) then
		return G.Fire("ADDON_ACTION_BLOCKED", "Whisperstone", "SendChatMessage")
	elseif kind == "CHANNEL" then
		return show("CHANNEL " .. target .. ": " .. text, "CHAT_MSG_CHANNEL", text, "Test_Person", "me",
			target .. ". General - Test Woods", target)
	elseif kind ~= "WHISPER" then
		return show(kind .. ": " .. text, "CHAT_MSG_" .. kind, text, "Test_Person", "me")
	elseif target ~= G.online then
		return G.Fire("CHAT_MSG_SYSTEM", ERR_CHAT_PLAYER_NOT_FOUND_S:format(target))
	end
	show(kind .. " " .. target .. ": " .. text, "CHAT_MSG_WHISPER_INFORM", text, target, "them")
end
function C_ChatInfo.PerformEmote(token)
	if G.emotePress and not G.hardware then
		return G.Fire("ADDON_ACTION_BLOCKED", "Whisperstone", "PerformEmote")
	end
	show("EMOTE: " .. token, "CHAT_MSG_TEXT_EMOTE", "You wave.", "Test_Person", "me")
end
-- Somebody else speaks.
function G.Hear(event, text, sender) G.Fire(event, text, sender, "", "", "", "", 0, 0, "", 0, 0, "them") end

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
		if f.textures[1] and f.shown and f.strata == "TOOLTIP" then
			local out = {}
			for _, t in ipairs(f.textures) do
				if t.shown and t.color then
					out[#out + 1] = ("%d,%d,%d,%d,%d,%d"):format(t.width, t.x, -t.y, t.color[1], t.color[2], t.color[3])
				end
			end
			return table.concat(out, ";")
		end
	end
end
