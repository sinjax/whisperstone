std = "lua51"
max_line_length = 120
exclude_files = { "DeckChat/Pairing.lua" }

-- Globals the add-on defines.
globals = {
	"DeckChat_Open",
	"DeckChat_PasteGuard",
	"DeckChat_Block",
	"DeckChatDB",
	"BINDING_HEADER_DECKCHAT",
	"BINDING_NAME_DECKCHAT_OPEN",
	"BINDING_NAME_DECKCHAT_PASTE_GUARD",
	"BINDING_NAME_DECKCHAT_BLOCK",
	"SLASH_DECKCHAT1",
	"SLASH_WHISPERSTONE1",
	"SLASH_WHISPERSTONE2",
	"Whisperstone_Letter", -- set by a letter, read and cleared by Letters.lua
	"WhisperstoneDB",
	"SlashCmdList",
}

-- WoW API used by the add-on.
read_globals = {
	"C_AddOns",
	"C_ChatInfo",
	"C_Timer",
	"ChatEdit_GetActiveWindow",
	"ChatEdit_GetLastActiveWindow",
	"ChatFrame_OpenChat",
	"ChatFrameUtil",
	"ClearOverrideBindings",
	"CreateFrame",
	"DEFAULT_CHAT_FRAME",
	"DeckChatPairing", -- from Pairing.lua, written by the deckchat service
	"GetBuildInfo",
	"GetCurrentKeyBoardFocus",
	"GetPhysicalScreenSize",
	"GetTime",
	"hooksecurefunc",
	"InCombatLockdown",
	"IsAltKeyDown",
	"IsControlKeyDown",
	"IsInInstance",
	"IsShiftKeyDown",
	"issecretvalue",
	"LAST_ACTIVE_CHAT_EDIT_BOX",
	"LoggingChat",
	"NUM_CHAT_WINDOWS",
	"PlaySoundFile",
	"SetOverrideBinding",
	"SetOverrideBindingClick",
	"StopSound",
	"UIParent",
	"UISpecialFrames",
	"strtrim",
	"time",
	"tinsert",
	"UnitName",
}
