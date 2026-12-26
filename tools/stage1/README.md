# Running the stage 1 tests

What each test is for, and what its result decides, is in [docs/plan.md](../../docs/plan.md).
Windows only. Nothing here needs administrator rights.

1. **Quit the game**, then run `install.ps1`.
2. On the PC's desktop, run `probe.ps1` and leave it open. It can be minimised.
3. Start the game and log in to a character.
4. In the game, type `/ws start`. A small band of coloured blocks appears in the top left corner.
   Nothing may cover it. After a few seconds the add-on says it is connected.
5. Run the tests from the game, at the PC or on the handheld:

| Type | Where | Then |
|---|---|---|
| `/ws 1` | Anywhere | Play: a city, a fight, a dungeon entrance, trash, a boss. `/ws lock` shows the result |
| `/ws 2` | Standing, then again in a fight | Wait about 30 seconds |
| `/ws 3` | Standing, then again in a fight | It whispers your own character five times |
| `/ws 4a jump` | Outdoors, somewhere quiet, on the gamepad | Jump when told. Did it still jump? |
| `/ws 4a action` | Same | Use any ability when told. Did it still work? |
| `/ws 4a pad` | Same, only if both of those fail | Press any button |
| `/ws 5` | Anywhere, while streaming | Play for an hour |

`/ws stop` ends anything. `/ws results` shows the scores.

Tests 4b, 4c and 6 press keys, so they are off until you close the probe, run `probe.ps1 -Keys`
and type `yes`. Then `/ws 4b key`, `/ws 4b bind`, `/ws 4c` and `/ws 6`, moving about as they run.
Watch for lost movement, lost buttons, or the display switching between gamepad and keyboard.

If the add-on says the bells don't ring, quit the game, wait for the probe to say the bells are back,
and start the game again.

To remove everything: quit the game and run `uninstall.ps1`. Scores stay in
`%LOCALAPPDATA%\Whisperstone\stage1.jsonl`. They hold counts and times, no chat and no names.

## Testing the tests

    pip install lupa pillow
    python test/stage1/test_stage1.py -p

This runs the real add-on and scripts against a stand-in for the game. It can't check real screen
capture, real key presses, or whether the game behaves as we think. That is what stage 1 is for.
