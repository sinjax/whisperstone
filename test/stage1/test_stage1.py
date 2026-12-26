"""Stage 1, end to end, without the game.

Runs the real add-on in Lua 5.1 against fake_game.lua, paints its blocks into a picture,
and runs the real install.ps1, probe.ps1 and uninstall.ps1 on a scratch folder.

    pip install lupa pillow
    python test/stage1/test_stage1.py        (Windows)
    python test/stage1/test_stage1.py -p     every test at once, each in its own process
"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest

import lupa.lua51
from PIL import Image

REPO = pathlib.Path(__file__).resolve().parents[2]
TOOLS = REPO / "tools" / "stage1"
SPEED = 4  # game seconds per real second


def powershell(script, *args):
    return ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(TOOLS / script), *map(str, args)]


class Game:
    """One run of the game's program: what it saw at launch stays known until it quits."""

    def __init__(self, addons, data, name):
        self.addons, self.data = addons, data
        self.at_launch = {str(p.relative_to(addons)).lower() for p in addons.rglob("*") if p.is_file()}
        self.played, self.saved, self.keys_done = set(), None, 0
        self.login(reload=False)
        (data / "game.txt").write_text(name)

    def path(self, name):
        return name.removeprefix("Interface\\AddOns\\")

    def login(self, reload):
        lua = self.lua = lupa.lua51.LuaRuntime(encoding="utf-8")
        g = lua.globals()
        g.host = lua.table_from({
            "now": lambda: time.time() * SPEED,
            "known": lambda p: self.path(p).lower() in self.at_launch,
            "exists": lambda p: (self.addons / self.path(p)).is_file(),
            "read": lambda p: (self.addons / self.path(p)).read_text(),
            "remember": lambda p: self.played.add(p),
        })
        lua.execute((REPO / "test/stage1/fake_game.lua").read_text())
        self.fake = g.FAKE
        for p in self.played:
            self.fake.played[p] = True
        if self.saved:
            lua.execute("WhisperstoneDB = " + self.saved)
        load = lua.eval("function(src, name, ns) assert(loadstring(src, name))('Whisperstone', ns) end")
        ns = lua.table()
        toc = (self.addons / "Whisperstone/Whisperstone.toc").read_text().splitlines()
        for file in (line for line in toc if line.endswith(".lua")):
            load((self.addons / "Whisperstone" / file).read_text(), "@" + file, ns)
        self.fake.Fire("ADDON_LOADED", "Whisperstone")
        self.fake.Fire("PLAYER_LOGIN")
        self.fake.Fire("PLAYER_ENTERING_WORLD", not reload, reload)

    def leave(self, reload):
        """/reload, or log out and in again. Either way the game saves the add-on's data."""
        self.saved = self.lua.eval("""(function()
            local function w(v)
                if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
                local out = {}
                for k, x in pairs(v) do out[#out + 1] = "[" .. w(k) .. "]=" .. w(x) end
                return "{" .. table.concat(out, ",") .. "}"
            end
            return w(WhisperstoneDB) end)()""")
        self.login(reload)

    def slash(self, text):
        self.lua.globals().SlashCmdList.WHISPERSTONE(text)

    def scores(self, test):
        row = self.lua.globals().WhisperstoneDB.scores[test]
        return dict(row.items()) if row else {}

    def step(self):
        self.fake.Step()
        keys = self.data / "keys.txt"
        if keys.exists():
            lines = keys.read_text().split("\n")[:-1]
            for line in lines[self.keys_done:]:
                self.fake.Key(line, (self.data / "clipboard.txt").read_text() if line == "17+86" else "")
            self.keys_done = len(lines)
        image = Image.new("RGB", (800, 48), (90, 120, 60))
        for cell in filter(None, (self.fake.Pixels() or "").split(";")):
            x, y, r, g, b = map(int, cell.split(","))
            # Not quite pure, as after a display's gamma.
            image.paste((20 + 200 * r, 20 + 200 * g, 20 + 200 * b), (x, y, x + 4, y + 4))
        image.save(self.data / "frame.tmp", "PNG")
        try:
            os.replace(self.data / "frame.tmp", self.data / "frame.png")
        except PermissionError:
            pass  # being read; the next frame will do


class Stage1(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        base = pathlib.Path(self.tmp.name)
        self.addons, self.data = base / "AddOns", base / "data"
        self.addons.mkdir(), self.data.mkdir()
        (self.addons / "SomebodyElse").mkdir()
        (self.addons / "SomebodyElse" / "keep.lua").write_text("-- keep")
        self.run_script("install.ps1")
        self.game = Game(self.addons, self.data, "game-1")
        self.probe = None

    def run_script(self, name):
        done = subprocess.run(powershell(name, "-AddOns", self.addons, "-TestDir", self.data),
                              capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def start(self, *args):
        self.out = open(self.data / "probe.out", "w+")
        self.probe = subprocess.Popen(powershell("probe.ps1", "-AddOns", self.addons, "-TestDir", self.data, *args),
                                      stdout=self.out, stderr=subprocess.STDOUT)
        self.addCleanup(self.out.close)
        self.addCleanup(self.stop_probe)
        self.until(lambda: "/ws start" in self.output(), 40)
        self.game.slash("start")
        self.until(lambda: "Connected to the game" in self.output(), 10)

    def stop_probe(self):
        if self.probe:
            self.probe.kill()
            self.probe.wait()

    def output(self):
        return (self.data / "probe.out").read_text(errors="replace")

    def until(self, done, seconds):
        end = time.time() + seconds
        while not done():
            self.assertLess(time.time(), end, "timed out\n" + (self.output() if self.probe else "") +
                            "\n".join(self.game.fake.prints.values()))
            if self.probe:
                self.assertIsNone(self.probe.poll(), self.output())
            self.game.step()
            time.sleep(0.02)

    def finish(self, test, seconds=60):
        self.until(lambda: f"Test {test} finished" in self.output(), seconds)

    def log(self):
        return [json.loads(line) for line in (self.data / "stage1.jsonl").read_text().splitlines()]

    def quit_game(self):
        (self.data / "game.txt").unlink()
        end = time.time() + 20
        while "The bells are back" not in self.output():
            self.assertLess(time.time(), end, self.output())
            time.sleep(0.05)
        self.stop_probe()
        self.probe = None

    def test_letters_whispers_reload_and_cleaning_up(self):
        self.start()
        self.game.slash("2")
        self.finish("2")
        self.assertEqual(self.game.scores("2"), {"ok": 10})
        self.game.leave(reload=True)  # letters 1 to 10 must not be read again
        self.until(lambda: self.output().count("Connected to the game") == 2, 10)
        self.game.slash("3")
        self.finish("3")
        self.assertEqual(self.game.scores("3"), {"ok": 5})
        said = list(self.game.fake.whispered.values())
        self.assertEqual(len(set(said)), 5)
        letters = [e for e in self.log() if "letter" in e]
        self.assertEqual([e["letter"] for e in letters], list(range(1, 16)))
        self.assertTrue(all(e["correct"] for e in letters))
        self.assertNotIn("missed", self.output())
        self.assertFalse((self.data / "keys.txt").exists())
        self.quit_game()
        self.assertEqual(len(list((self.addons / "Whisperstone/bells").iterdir())), 40)
        self.assertFalse((self.addons / "Whisperstone/bells.parked").exists())
        self.run_script("uninstall.ps1")
        self.assertEqual([p.name for p in self.addons.iterdir()], ["SomebodyElse"])

    def test_starting_before_the_probe_and_logging_in_again(self):
        self.game.slash("start")
        self.until(lambda: any("didn't answer" in p for p in self.game.fake.prints.values()), 10)
        self.start()
        self.game.slash("3")
        self.finish("3")
        self.game.leave(reload=False)  # to another character, in the same run of the game
        self.game.slash("start")
        self.until(lambda: any("35 letters left" in p for p in self.game.fake.prints.values()), 10)
        self.game.slash("3")
        self.until(lambda: self.game.scores("3") == {"ok": 10}, 30)

    def test_whisper_to_a_name_the_game_cannot_find(self):
        self.start()
        self.game.fake.online = "Somebody_Else"
        self.game.slash("3")
        self.finish("3")
        self.assertEqual(self.game.scores("3"), {"noplayer": 5})

    def test_say_by_jumping_still_jumps(self):
        self.start()
        self.game.slash("4a jump")
        for n in range(1, 4):
            self.until(lambda: self.game.lua.eval("#FAKE.prints") and
                       any(f"Say {n} of 3" in p for p in self.game.fake.prints.values()), 20)
            self.game.fake.Jump()
            self.game.fake.Jump()  # a second jump must not say it again
        self.finish("4a")
        self.assertEqual(self.game.scores("4a jump"), {"ok": 3})
        self.assertEqual(self.game.fake.jumps, 6)
        self.assertEqual(len(self.game.fake.said), 3)

    def test_say_by_gamepad_button_into_a_fight(self):
        self.start()
        self.game.slash("4a pad")
        for n in range(1, 9):
            self.until(lambda: any(f"Say {n} of 8" in p for p in self.game.fake.prints.values()), 20)
            self.game.fake.combat = n > 2
            self.game.fake.PadButton()
            self.game.fake.PadButton()  # a second press must not say it again
        self.finish("4a")
        self.assertEqual(sum(self.game.scores(name).get("ok", 0) for name in ("4a pad", "4a pad combat")), 8)
        self.assertEqual(len(self.game.fake.said), 8)
        presses = [e["detail"].split() for e in self.log() if e.get("mode") == "pad"]
        self.assertEqual([p[0] for p in presses], ["calm"] * 2 + ["fighting"] * 6)
        self.assertEqual({p[-1] for p in presses}, {"PAD1"})

    def test_say_by_tapped_key(self):
        self.start("-Keys")
        for mode in "key", "bind":
            self.game.slash("4b " + mode)
            self.until(lambda: self.game.scores("4b " + mode) == {"ok": 10}, 60)
            self.until(lambda: self.output().count("Test 4b finished") == (1 if mode == "key" else 2), 10)

    def test_paste_refuses_when_a_text_box_is_open(self):
        self.start("-Keys")
        self.game.fake.OpenMail(True)
        self.game.slash("4c")
        self.until(lambda: "refused: text box open" in self.output(), 20)
        self.assertFalse((self.data / "keys.txt").exists())
        self.game.fake.OpenMail(False)
        self.finish("4c")
        self.assertEqual(self.game.scores("4c"), {"nothing": 1, "ok": 9})

    def test_without_keys_nothing_is_pressed(self):
        self.start()
        self.game.slash("4c")
        self.until(lambda: "refused: keys not allowed" in self.output(), 20)
        self.assertFalse((self.data / "keys.txt").exists())

    def test_lockdown(self):
        self.start("-Keys")
        self.game.fake.lockdown = True
        self.game.slash("1")
        self.game.slash("3")
        self.finish("3")
        self.assertEqual(self.game.scores("3"), {"lockdown": 5})
        self.assertEqual(len(self.game.fake.whispered), 0)
        self.game.slash("4c")
        self.until(lambda: self.game.scores("4c").get("unconfirmed", 0) >= 2, 30)
        self.assertGreaterEqual(len(self.game.fake.said), 2)
        self.assertIn("chat is locked here: party", self.output())

    def test_blocks_count_every_line(self):
        self.start()
        self.game.slash("5")
        self.until(lambda: self.output() and time.time() > self.t0 + 8 if hasattr(self, "t0")
                   else setattr(self, "t0", time.time()), 20)
        self.game.slash("stop")
        self.until(lambda: "Test 5:" in self.output(), 10)
        done = [e for e in self.log() if e.get("test") == "5"][0]
        self.assertGreater(done["total"], 20)
        self.assertEqual((done["read"], done["missed"]), (done["total"], 0))

    def test_letter_from_another_session_is_never_used(self):
        self.start()
        for i in range(1, 41):
            (self.addons / f"Whisperstone_L{i:02}/Letter.lua").write_text(
                'Whisperstone_Letter = { token = "zzzz", n = %d, hex = "41" }' % i)
        (self.addons / "Whisperstone/bells/001.wav").write_bytes(b"")
        self.until(lambda: "letter 1 failed: stale" in self.output(), 10)
        self.assertEqual(len(self.game.fake.whispered), 0)


def side_by_side():
    names = unittest.TestLoader().getTestCaseNames(Stage1)
    runs = [(n, subprocess.Popen([sys.executable, __file__, "Stage1." + n], stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True)) for n in names]
    failed = 0
    for name, run in runs:
        output = run.communicate()[0]
        print("ok    " if run.returncode == 0 else "FAILED", name)
        if run.returncode:
            failed += 1
            print(output)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    side_by_side() if "-p" in sys.argv else unittest.main()
