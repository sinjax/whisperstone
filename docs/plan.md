# Whisperstone: the plan

Read and send World of Warcraft: Forever chat from a phone, while the game runs on a Windows PC
and is streamed to a handheld.

Written 2026-12-26, before any Whisperstone code. Later findings go under [Results](#results) with
a date. The plan above them is changed only by a commit that says why.

## What we want

- Send `/say` and `/whisper` from the phone's own keyboard, mid-game. Party and guild too.
- See incoming chat on the phone, and reply to the right person with one tap.
- Never interrupt the character, or as little as possible.

The player uses the game's native gamepad mode: the handheld arrives at the PC as a virtual Xbox
360 pad through a Moonlight client. There are almost no real keyboard presses. That matters for
`/say`, below.

Not wanted: guild chat through Discord (it carries no whispers, and we found nothing for say),
auto-replies, AI text, or anything that plays the game.

## Where we start

Whisperstone is a fork of [DeckChat](https://github.com/stevenpetroff/steamdeckforever) (MIT). It
is the same idea for a game running on Linux on the Steam Deck itself.

| Part of DeckChat | What happens to it |
|---|---|
| Phone page, server, hub, pairing | Keep, with small edits |
| Reading chat: toggles chat logging and tails `WoWChatLog.txt` | Replace. Others measured the file being written in 48 KB blocks, with the toggle doing nothing |
| Sending: opens the chat box from Lua, then paste and Enter | Replace. Add-on code that touches the chat box has been reported to block typed chat in fights |
| Linux keyboard, clipboard, window focus, installer | Replace with Windows versions |

Two pieces come from [wow-ai](https://github.com/chelinho139/wow-ai) (MIT, read at `6a2f24f`). Its
licence notice comes with them:

- **Coloured blocks, out of the game.** The add-on paints text as squares whose red, green and blue
  are each fully on or off, with a checksum. A program on the PC reads them off the screen.
- **Letters, into the game.** Load-on-demand add-on folders exist before the game starts. A program
  rewrites the Lua file in one, then puts back a silent sound file as a doorbell. The add-on sees
  that the sound can play, loads the folder and has the text. No key is pressed.

[TypeWhisper](https://github.com/TypeWhisper/typewhisper-wow) (add-on MIT) is the model for
dungeons: bind a chord to Blizzard's own `OPENCHAT`, then paste and Enter. The add-on never touches
the chat box.

## What the game allows

Forever 1.60.1 has the same chat API as current retail, including chat lockdown.

| Chat | Open world | In lockdown |
|---|---|---|
| Read | Yes, as text | No. The text and sender are sealed from add-ons |
| Whisper, party, guild | Should send with no key press (**test 3**) | Not from an add-on |
| Say, yell | Needs a hardware event, such as a key press (**test 4**) | Not from an add-on |

Lockdown covers boss fights, keystone runs and PvP matches. Blizzard's API text for this build also
says dungeon and raid maps. **Test 1** settles it.

## Rules

1. One message a person typed makes one message in game. No timers, retries or automatic text.
2. Chat only. It never moves, casts, targets or trades. The phone picks a channel from a list, and
   other slash commands are refused.
3. If it isn't sure a message went out, it says so and asks. It never sends twice by itself.
4. Letters carry text as hex, so a message can never run as Lua.
5. Incoming chat is always handled as plain text, never as markup.
6. Other people's chat is kept in memory only and never logged.
7. No memory reading, injection, drivers or network interception, and no attempt to hide.

**Account risk.** Blizzard has approved nothing like this. Its licence (section 1.C) is broad enough
to cover it, and support staff say they can't approve any program. We found no confirmed ban for
relaying human-typed chat, but such tools are only weeks old. Simulated keys are the riskier part,
so tests 4b, 4c and 6 are optional and each needs its own go-ahead at the keyboard.

---

## Stage 1: the test program

It answers the questions the design hangs on, before anything is ported. It is the first version of
the real add-on, with a small script standing in for the helper. The phone is not involved.

### What gets built

`addon/Whisperstone/`, beside `addon/DeckChat/`, which stays working until stage 2 replaces it:

| File | Job |
|---|---|
| `Whisperstone.lua` | Start-up, `/ws` commands. No chat log, and nothing that touches the chat box |
| `Codec.lua` | wow-ai's block encoder |
| `Strip.lua` | Paints the blocks. Repeats recent lines, each with a sequence number |
| `Letters.lua` | Watches the doorbell and loads the next letter |
| `Test.lua` | Runs the tests and keeps the scores |

`tools/stage1/`, PowerShell, run by the player in a normal window:

| File | Job |
|---|---|
| `install.ps1` | Copies the add-on, 40 letter folders and 40 silent sounds into the game's add-on folder. Refuses while the game runs |
| `probe.ps1` | Reads the blocks, writes letters and records scores. Presses a key only for tests 4b, 4c and 6, and asks first |
| `uninstall.ps1` | Removes exactly what `install.ps1` added |

Results are counts, times, versions and yes/no. No chat text or character names are recorded.

### The tests

Whispers go to the player's own character, so nobody else is bothered. `/say` tests belong
somewhere quiet.

| # | Question | How | Pass |
|---|---|---|---|
| 1 | Where is chat locked? | `/ws lock` records the state in a city, open-world combat, a dungeon entrance, trash, a boss | A clear answer for each place |
| 2 | Do letters arrive? | 10 letters, once standing and once in combat | All 20, each within 2 s, correct text |
| 3 | Does a whisper send with no key press? | 5 letters become whispers to self, once standing and once in combat | All 10 arrive, no "blocked" message |
| 4a | Does a gamepad button release a `/say`? | The add-on holds it and watches the game's own jump (`jump`) or action button (`action`) function. Last choice: catch the button itself (`pad`) | It goes out **and** the button still does its normal job |
| 4b | Does one tapped key release it? | The script taps Ctrl+Alt+Shift+F12, 10 times, while moving. Heard as a key (`key`) or a binding (`bind`) | 10 of 10, no display flicker, no lost button or movement |
| 4c | Does paste and Enter work? | `OPENCHAT` chord, paste, Enter, 10 times, while moving. Each step waits for the game to report that its chat box has the keyboard | 10 of 10, movement continues |
| 5 | Do the blocks survive real play? | One hour of numbered lines while streaming, at the player's normal display settings | At least 99.9% decoded, every loss noticed |
| 6 | Is paste and Enter safe? | 30 sends, some with chat or mail already open, some in a dungeon | Nothing in the wrong place. Unsafe moments refused |

Tests 1 to 3 come first, since they decide the most. Test 6 runs only if 4c works.

In lockdown the add-on can't read its own line back, so 4c and 6 score "unconfirmed" there and the
player checks by eye. The tests send on a timer once started, which the real tool never will.

How to run them: [tools/stage1/README.md](../tools/stage1/README.md).

### What each result means

| Result | Then |
|---|---|
| 2 and 3 pass | Whispers, party and guild go by letter, with no simulated keys |
| 2 or 3 fails | They use paste and Enter |
| 4a passes | `/say` waits for the next button press. No simulated keys in the open world |
| 4a fails, 4b passes | `/say` uses one tapped key |
| 4a and 4b fail | `/say` uses paste and Enter |
| 5 fails | The phone shows a live picture of the chat pane instead of text |
| 4c or 6 fails | No sending in lockdown. Dungeons are read-only |
| 3, 4b and 4c all fail | Stop. There is no acceptable way to send |

---

## Later stages

Each starts only when the one before has results written below.

**Stage 2: usable in the open world.** Port the helper to Windows, in Go like the rest of DeckChat:
screen reader, letter writer, focus and clipboard. Connect the phone page. Messages show queued,
sent and seen in game, where "seen" means our own line came back through the blocks. Unsent messages
expire after about a minute. Replies are tied to a person. DeckChat only answers plain local
addresses, so reaching it over a private network with HTTPS needs a change to its address checks.

**Stage 3: dungeons.** The page switches to a live picture of the chat pane when lockdown starts.
Sending is by paste and Enter, only when the game is in front, no key is held and no text box is
open.

**Stage 4: comfort.** Notifications for whispers, one-tap phrases, Trade and General. A native
Android app only if notifications from the web page disappoint.

Rough size: 1,200 to 1,700 new or changed lines plus tests, keeping about 4,000 of DeckChat's.

## Sources

- [Blizzard's interface code for Forever](https://github.com/Gethe/wow-ui-source/tree/forever): chat events and lockdown. Read directly
- [Forever API notes](https://warcraft.wiki.gg/wiki/Patch_1.60.1/API_changes/notes): the retail add-on limits apply
- [SendChatMessage](https://warcraft.wiki.gg/wiki/API_C_ChatInfo.SendChatMessage): which chat needs a hardware event
- [wow-ai `signals.js`](https://github.com/chelinho139/wow-ai/blob/main/bridge/signals.js): the doorbell, reported as measured on Windows Forever
- [FriendlyForever's notes](https://github.com/CKozanecki/FriendlyForever/blob/main/docs/forever-facts.md): a held `/say` released by a keyboard key
- [MessageQueue](https://github.com/LenweSaralonde/MessageQueue): releases on a gamepad button, but swallows the press
- [Deadly Boss Mods 2305](https://github.com/DeadlyBossMods/DeadlyBossMods/pull/2305): says add-on chat is blocked on Forever, which test 3 checks
- [WhatsAHanzi 12](https://github.com/ParogDev/WhatsAHanzi/pull/12): the 48 KB chat log blocks
- [wowlua 260](https://github.com/DomenikIrrgang/wowlua/issues/260): an add-on opening chat blocked typed messages
- [Blizzard's licence agreement](https://www.blizzard.com/en-us/legal/fba4d00f-c7e4-4883-b8b9-1b4500a402ea/blizzard-end-user-license-agreement)

## Results

### 2026-12-26, WoW Forever 1.60.1, out of combat

- **Out of the game works.** The PC found the blocks on the real screen and read them.
- **Test 2, standing still: 10 of 10** letters arrived with the right text, in 80 to 337 ms (248 ms on
  average), with no key press and no reload.
- **Test 3, first run: 0 of 5, a fault in the test.** The game answered "no player found". `UnitName`
  gives the first name and the surname separately here, and the test whispered to the first name
  alone. A whisper needs both, joined by `CHARACTERNAME_SURNAME_SEPARATOR`, as Blizzard's own code
  does. The add-on was not reported as blocked, but whether a whisper sends is still to be shown.
  Fixed; to be run again.
- **Test 3, second run, with the full name: 5 of 5** whispers sent with no key press.
- **Test 4a jump: 0 of 3, blocked each time.** The add-on saw each jump, but a hook on the game's jump
  function does not count as the player's press. `action` works the same way, so it will probably fail too.
  `pad` is next, now asking the game to pass the press on as well.
- **Test 4a pad: 3 of 3** `/say` messages sent from a Deck button press, with no simulated key. The press
  still did its normal job: B closed the chat box (which released the first message), and the character
  jumped on the other two. So outdoors and out of combat, `/say` waits for the next button press.
- **Test 3 in a fight outdoors: 5 of 5** whispers sent with no key press, chat never locked.
- **Test 4a pad into a fight: not settled.** The third message was held from the start of a fight and only
  went out about 45 s later, once the fight was over, though it was fought on the gamepad. The test
  switched its listener on again for each message, so this time during the fight. It now listens from
  before the fight to the end, sends 8, and records whether each press came in a fight.
- **Test 4a pad, second time with a fight: 7 of 7 sent before the player logged off, one of them during
  the fight** (1 s after it was held). So the game allows `/say` in a fight. But the next one waited 51 s,
  until the fight was over, and one outside a fight waited 23 s. Some presses may not reach the
  add-on: perhaps the game's own controller bars take the ability buttons first. Not checked.
- **Test 4a pad, listening above the controller bars: 8 of 8**, 5 of them during a fight, none waiting
  more than 3 s. B, X, A, right shoulder and left trigger each released one. The missed presses are
  gone. Whether every ability still fired is for the player to say.
- **Decision (the owner, 2026-12-26): enough is proved, build stage 2.** Tests 1 (dungeons) and 5 (an
  hour) happen in real use instead: the add-on tells the phone when chat is locked and logs what it
  misses. Tests 4b, 4c and 6 (simulated keys) are dropped unless dungeons need them.
- For stage 2: DeckChat's phone page treats the part after a hyphen as a realm. Names here have
  surnames, so whisper targets and replies need the full name.
- Known flaw, simulated test only: `test_say_by_tapped_key` failed 2 of 7 times in the full set, then
  passed in the next 3 full runs. Of 14 runs of its own, 11 passed and 3 (of ten at once) had not
  finished after 30 s, against the usual 14 s. Cause not found. One suspect: the PC script gives up on
  a tap after a single unreadable frame. Look into it before 4b or 4c is ever used.
- **Never run these tests while the game is open.** At 15:29:32 the 30 s limit cut those 3 runs off, and
  Battle.net and the game were ended in the same second. Very likely cause: Git Bash's `timeout` ends a
  program with its children, found by parent process number. Battle.net's own parent was long gone, and
  Windows had probably given its number to one of the many processes the tests start.

### 2026-12-26, stage 2 is written

- **First features, as the owner asked:** party chat, and a list of 58 of the game's own emotes, beside
  say, whisper, guild, raid and yell. Every emote name was checked against Blizzard's list.
- **Tested against a pretend game:** 86 page tests, the program's own, and 11 end to end, all pass. The owner agreed
  to running them with the game open; nothing starts a tree of processes or is cut off any more.
- **Party, whisper, guild, raid and emotes are sent at once; say and yell wait for a button press.**
  Party and emotes have not been tried in the real game yet. If the game blocks one without a press,
  the add-on holds it for the next button by itself.
- **300 letters for each run of the game**, not 40, and several messages can share one.
- **The phone comes in over Tailscale** (the owner's decision). The program listens on this PC only. The
  Tailscale node in the owner's WSL passes HTTPS to it, so nothing is open on the home network or
  the internet, and the pairing key is still needed. No UDP is involved: it is an ordinary web page.
- The stage 1 test program is gone from the tree; commit `bd34c2a` has it.
- `test/whisperstone` runs the real add-on and the real program against a pretend game.

### 2026-12-26, first evening of real use

- **Pairing, the program's own screen reader, party and whisper all work in the real game**, and party
  and whisper go out without a press. `/say` waits for one, as expected; the owner finds that annoying.
- **The strip was far too big** (800 pixels wide, and it kept showing old lines for ever). Blocks are now
  2 pixels instead of 4, and a line leaves after 5 seconds, so when nobody speaks it is one row 2 pixels
  high. `/ws size 1`, `2` or `4` changes it; the program finds the size by itself.
  Tested at all three sizes against the pretend game; not yet seen in the real one.
- Not tried yet in the real game: guild, raid, emotes, dungeons.

### 2026-12-27, no more console window

- The program had stopped: its console window was closed, which ends it (exit code 0xC000013A), and the
  task's restart setting did not bring it back. It is now built without a console, writes its own log
  (the run before is kept as `whisperstone.log.old`), and the task checks every minute that it runs.
- `tools/program.ps1` updates the program alone, with the game open.

### 2026-12-29, General and a pairing button

- **General (`/1`)** can be written to from the phone. It is held for a button press like `/say`: the game is
  known to ask that for numbered channels, though it was not measured in this version. Only our own
  lines come back to the phone; everybody else's would keep the strip thick.
- **"Whisperstone: pair a phone"** is in the game's own add-on menu by the minimap. It shows or hides the
  code, and connects if `/ws start` was never typed.
- Tested against the pretend game (13 of 13), not yet in the real one.

Later the same day: the menu entry was not found in the real game, only another add-on's round button on the
minimap. Whisperstone now has a round button of its own there too, which can be dragged round the edge.
