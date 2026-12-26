-- Letters: text from the PC into the game, with no key pressed.
--
-- Whisperstone_L01 to L40 are load-on-demand add-ons that exist before the game
-- starts. probe.ps1 rewrites the Lua file in the next one, then rings its bell by
-- putting back a sound file it had moved away. The game plays a file only if it was
-- there at launch, and once played it stays playable until the game restarts
-- (measured by wow-ai). So never ask about a bell until the PC has had time to move
-- them away, and first ask about one that only shows whether it did.
local _, ns = ...

local COUNT = 40
local PROOFS = 9
local WAIT = 4 -- seconds for the PC to see the blocks and move the bells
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

local function listen()
	if ticker then ticker:Cancel() end
	ticker = C_Timer.NewTicker(0.25, check)
	ns.lettersWork = true
	ns.Record("S", "bells", (select(4, GetBuildInfo())))
end

-- After /reload: same session, same letters, carry on from the next one.
function ns.Letters.Resume()
	ns.Strip.Start()
	if ns.db.works then listen() end
end

local starts = 0
function ns.Letters.Start()
	local db = ns.db
	starts = starts + 1
	local mine = starts
	-- A new name for this session, so a letter from an older one is never used.
	db.token = ("%04x"):format(math.random(0, 65535))
	db.nextLetter, db.active, db.works = 1, true, nil
	ns.lettersWork = nil
	if ticker then ticker:Cancel() end
	ticker = nil
	ns.Strip.Start()
	ns.Print("Looking for the PC...")
	C_Timer.After(WAIT, function()
		if mine ~= starts or not db.active then return end
		-- Each proof can be asked about once: if it plays, it plays until the game quits.
		db.proof = (db.proof or 0) % PROOFS + 1
		if playable(("ctl\\off%d.wav"):format(db.proof)) then
			ns.Record("S", "nobells", (select(4, GetBuildInfo())))
			ns.Print("The PC didn't answer. Is probe.ps1 running? Then /ws start again.")
			return
		end
		if not playable("ctl\\on.wav") then
			ns.Record("S", "nobells", (select(4, GetBuildInfo())))
			ns.Print("The bells don't ring, so tests 2 and 3 can't run. Quit the game, let probe.ps1 put them back, start again.")
			return
		end
		-- Bells rung earlier in this run of the game still play. Pass over them.
		while db.nextLetter <= COUNT and playable(("bells\\%03d.wav"):format(db.nextLetter)) do
			db.nextLetter = db.nextLetter + 1
		end
		db.works = true
		listen()
		ns.Print(("Connected, with %d letters left."):format(COUNT + 1 - db.nextLetter))
	end)
end

function ns.Letters.Stop()
	if ticker then ticker:Cancel() end
	ticker = nil
	ns.db.active, ns.db.works, ns.lettersWork = nil, nil, nil
	ns.Strip.Stop()
end
