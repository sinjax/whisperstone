-- Letters: text from the PC into the game, with no key pressed.
--
-- Whisperstone_L01 to L40 are load-on-demand add-ons that exist before the game
-- starts. probe.ps1 rewrites the Lua file in the next one, then rings its bell by
-- putting back a sound file it had moved away. The game plays a file only if it was
-- there at launch, and once played it stays playable until the game restarts
-- (measured by wow-ai). So never ask about a bell before /ws start: the code is only
-- printed once the bells have been moved.
local _, ns = ...

local COUNT = 40
local PATH = "Interface\\AddOns\\Whisperstone\\"
local ticker

local function playable(file)
	local ok, will, handle = pcall(PlaySoundFile, PATH .. file, "Master")
	if ok and will and handle then pcall(StopSound, handle) end
	return ok and will and true or false
end

local function unhex(hex)
	return (hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end

local function check()
	local db = ns.db
	local n = db.nextLetter
	if n > COUNT or not playable(("bells\\%03d.wav"):format(n)) then return end
	db.nextLetter = n + 1 -- first, so an error can't deliver a letter twice
	Whisperstone_Letter = nil
	local loaded, why = C_AddOns.LoadAddOn(("Whisperstone_L%02d"):format(n))
	local letter = Whisperstone_Letter
	Whisperstone_Letter = nil
	if not loaded then
		ns.Record("X", "letter", n, why)
	elseif type(letter) ~= "table" or letter.token ~= db.token or letter.n ~= n
		or type(letter.hex) ~= "string" then
		ns.Record("X", "letter", n, "stale") -- written for another session: never use it
	else
		ns.Test.OnLetter(n, unhex(letter.hex))
	end
	if db.nextLetter > COUNT then
		ns.Print("All letters are used. Quit the game, let probe.ps1 put the bells back, start again.")
	end
end

ns.Letters = {}

function ns.Letters.Start(token)
	local db = ns.db
	if type(token) ~= "string" or not token:match("^%x%x%x%x$") then
		ns.Print("Run probe.ps1 on the PC first. It prints the code for /ws start.")
		return
	end
	if db.token ~= token then
		db.token, db.nextLetter = token, 1
	end
	db.active = true
	-- One bell was moved away and must be silent, one was put back and must ring.
	ns.lettersWork = not playable("ctl\\off.wav") and playable("ctl\\on.wav")
	ns.Record("S", ns.lettersWork and "bells" or "nobells", (select(4, GetBuildInfo())))
	ns.Strip.Start()
	if ticker then ticker:Cancel() end
	ticker = nil
	if ns.lettersWork then
		ticker = C_Timer.NewTicker(0.25, check)
		ns.Print("Connected. Letters can arrive.")
	else
		ns.Print("Connected, but the bells don't work, so tests 2 and 3 can't run. Was the game started after install.ps1?")
	end
end

function ns.Letters.Stop()
	if ticker then ticker:Cancel() end
	ticker = nil
	ns.db.active = nil
	ns.Strip.Stop()
end
