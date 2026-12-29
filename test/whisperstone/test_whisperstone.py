"""Whisperstone end to end, without the game.

Runs the real add-on in Lua 5.1 against fake_game.lua, paints its blocks into a picture,
and talks to the real whisperstone.exe as the phone does.

    pip install lupa pillow websockets
    cd companion && go build -o whisperstone.exe ./cmd/whisperstone
    python test/whisperstone/test_whisperstone.py        (Windows, with the game closed)
"""
import hashlib
import hmac
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import tempfile
import time
import unittest

import lupa.lua51
from PIL import Image
from websockets.exceptions import ConnectionClosed
from websockets.sync.client import connect

REPO = pathlib.Path(__file__).resolve().parents[2]
EXE = REPO / "companion" / "whisperstone.exe"
SPEED = 4  # game seconds per real second


class Game:
    """One run of the game's program: what it saw at launch stays known until it quits."""

    def __init__(self, addons, data, name):
        self.addons, self.data = addons, data
        self.at_launch = {str(p.relative_to(addons)).lower() for p in addons.rglob("*") if p.is_file()}
        self.played, self.saved = set(), None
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
        lua.execute((REPO / "test/whisperstone/fake_game.lua").read_text())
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

    @property
    def said(self):
        return list(self.fake.said.values())

    @property
    def prints(self):
        return "\n".join(self.fake.prints.values())

    def step(self):
        self.fake.Step()
        image = Image.new("RGB", (800, 48), (90, 120, 60))
        for cell in filter(None, (self.fake.Pixels() or "").split(";")):
            size, x, y, r, g, b = map(int, cell.split(","))
            # Not quite pure, as after a display's gamma.
            image.paste((20 + 200 * r, 20 + 200 * g, 20 + 200 * b), (x, y, x + size, y + size))
        image.save(self.data / "frame.tmp", "PNG")
        try:
            os.replace(self.data / "frame.tmp", self.data / "frame.png")
        except PermissionError:
            pass  # being read; the next frame will do


class Phone:
    def __init__(self, port, secret):
        self.key = bytes.fromhex(secret)
        self.ws = connect(f"ws://127.0.0.1:{port}/ws", origin=f"http://127.0.0.1:{port}", legacy=True)
        self.nonce = json.loads(self.ws.recv(5))["nonce"]
        self.ws.send(json.dumps({"type": "auth", "mac": self.mac("auth|" + self.nonce)}))
        self.results, self.messages, self.status, self.count = {}, [], {}, 0

    def mac(self, text):
        return hmac.new(self.key, text.encode(), hashlib.sha256).hexdigest()

    def act(self, kind, text, to="", id=None, age=0):
        self.count += 1
        id = id or f"m{self.count}"
        ts = int((time.time() - age) * 1000)
        mac = self.mac(f"act|{self.nonce}|{id}|{ts}|{kind}\n{to}\n{text}")
        self.ws.send(json.dumps({"type": "act", "id": id, "ts": ts, "kind": kind, "to": to, "text": text, "mac": mac}))
        return id

    def poll(self):
        while True:
            try:
                f = json.loads(self.ws.recv(0))
            except TimeoutError:
                return
            if f["type"] == "history":
                self.messages = f["messages"]
            elif f["type"] == "message":
                self.messages.append(f["message"])
            elif f["type"] == "status":
                self.status = f["status"]
            elif f["type"] == "send_result":
                self.results.setdefault(f["id"], []).append(f.get("reason") or f["outcome"])


class Whisperstone(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(self.tmp.cleanup)
        base = pathlib.Path(self.tmp.name)
        self.addons, self.data = base / "AddOns", base / "data"
        (self.addons / "SomebodyElse").mkdir(parents=True)
        self.data.mkdir()
        (self.data / "run.out").touch()
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        (self.data / "config.json").write_text(json.dumps(
            {"addons": str(self.addons), "listen": f"127.0.0.1:{self.port}"}))
        source = base / "source"
        shutil.copytree(REPO / "addon/Whisperstone", source, ignore=shutil.ignore_patterns("Pairing.lua"))
        self.command("install", source)
        self.secret = (self.data / "secret").read_text().strip()
        self.game = Game(self.addons, self.data, "game-1")
        self.phone = self.run = None

    def command(self, *args, fails=False):
        done = subprocess.run([EXE, *args], env=self.env(), capture_output=True, text=True)
        self.assertEqual(done.returncode != 0, fails, done.stdout + done.stderr)
        return done.stderr

    def env(self):
        return os.environ | {"WHISPERSTONE_TEST": str(self.data)}

    def program(self):
        self.out = open(self.data / "run.out", "a")
        self.addCleanup(self.out.close)
        self.run = subprocess.Popen([EXE, "run"], env=self.env(), stdout=self.out, stderr=subprocess.STDOUT)
        self.addCleanup(self.stop)

        def answers():
            with socket.socket() as s:
                return s.connect_ex(("127.0.0.1", self.port)) == 0
        self.until(answers)

    def stop(self):
        if self.run:
            self.run.kill()  # this one process; it starts no others
            self.run.wait()
            self.run = None

    def dial(self):
        self.phone = Phone(self.port, self.secret)
        self.addCleanup(self.phone.ws.close)

    def start(self):
        self.program()
        self.dial()
        self.game.slash("start")
        self.until(lambda: "Connected." in self.game.prints)
        self.until(lambda: self.phone.status.get("game") == "ready")

    def until(self, done, seconds=20):
        end = time.time() + seconds
        while not done():
            self.assertLess(time.time(), end, "timed out\n" + (self.data / "run.out").read_text() + self.game.prints
                            + str(self.phone and (self.phone.results, self.phone.status)))
            self.game.step()
            if self.phone:
                self.phone.poll()
            time.sleep(0.02)

    def quit(self):
        try:
            (self.data / "game.txt").unlink()
            return True
        except PermissionError:
            return False  # being read just now

    def result(self, id, *want):
        self.until(lambda: self.phone.results.get(id) == list(want))

    def wait(self, seconds):
        end = time.time() + seconds
        self.until(lambda: time.time() > end, seconds + 5)

    def test_party_whisper_guild_and_emote_need_no_press(self):
        self.start()
        self.game.fake.group = True
        self.result(self.phone.act("PARTY", "héllo | there"), "sent")
        self.result(self.phone.act("WHISPER", "hi", to="Test Person"), "sent")
        self.result(self.phone.act("GUILD", "evening"), "sent")
        self.result(self.phone.act("EMOTE", "WAVE"), "sent")
        self.assertEqual(self.game.said, ["PARTY: héllo | there", "WHISPER Test_Person: hi", "GUILD: evening", "EMOTE: WAVE"])
        self.until(lambda: len(self.phone.messages) == 4)
        self.assertEqual([m["channel"] for m in self.phone.messages], ["party", "whisper", "guild", "emote"])
        self.assertTrue(self.phone.messages[1]["outgoing"])
        self.game.fake.Hear("CHAT_MSG_EMOTE", "grins.", "Other Person")
        self.until(lambda: self.phone.messages[-1]["text"] == "Other Person grins.")

    def test_say_waits_for_a_button_and_each_press_says_one(self):
        self.start()
        one, two = self.phone.act("SAY", "one"), self.phone.act("SAY", "two")
        self.result(one, "held")
        self.result(two, "held")
        self.assertEqual(self.game.said, [])
        self.game.fake.PadButton()
        self.result(one, "held", "sent")
        self.assertEqual(self.game.said, ["SAY: one"])
        self.result(self.phone.act("CANCEL", "", to=two), "sent")
        self.result(two, "held", "cancelled")
        self.game.fake.PadButton()
        self.assertEqual(self.game.said, ["SAY: one"])

    def test_general_waits_for_a_button_and_only_our_lines_come_back(self):
        self.start()
        self.game.fake.Fire("CHAT_MSG_CHANNEL", "WTS", "Other_Person", "", "1. General - Test Woods", "", "", 0, 1, "", 0, 0, "them")
        hello = self.phone.act("CHANNEL", "hello", to="1")
        self.result(hello, "held")
        self.game.fake.PadButton()
        self.result(hello, "held", "sent")
        self.assertEqual(self.game.said, ["CHANNEL 1: hello"])
        self.until(lambda: self.phone.messages)
        self.assertEqual([(m["channel"], m["channel_name"], m["text"]) for m in self.phone.messages],
                         [("channel", "1. General - Test Woods", "hello")])
        away = self.phone.act("CHANNEL", "x", to="2")
        self.result(away, "held")
        self.game.fake.PadButton()
        self.result(away, "held", "no_channel")
        self.result(self.phone.act("CHANNEL", "x", to="12"), "invalid_text")

    def test_an_emote_the_game_blocks_waits_for_a_button(self):
        self.start()
        self.game.fake.emotePress = True
        wave = self.phone.act("EMOTE", "WAVE")
        self.result(wave, "held")
        self.game.fake.PadButton()
        self.result(wave, "held", "sent")

    def test_why_a_message_was_not_sent(self):
        self.start()
        self.result(self.phone.act("PARTY", "x"), "no_group")
        self.result(self.phone.act("WHISPER", "x", to="Nobody Here"), "no_player")
        self.result(self.phone.act("SAY", "/logout"), "invalid_text")
        self.result(self.phone.act("SAY", "x", age=30), "stale")
        held = self.phone.act("SAY", "never pressed")
        self.result(held, "held", "expired")
        self.game.fake.PadButton()
        self.game.fake.lockdown = True
        self.result(self.phone.act("GUILD", "x"), "locked")
        self.until(lambda: self.phone.status.get("locked"))
        self.assertEqual(self.game.said, [])

    def test_a_burst_both_ways_loses_nothing(self):
        self.start()
        ids = [self.phone.act("GUILD", f"message {n} " + "x" * 200) for n in range(30)]
        for n in range(30):
            self.game.fake.Hear("CHAT_MSG_PARTY", f"heard {n} " + "y" * 200, "Other_Person")
        for id in ids:
            self.result(id, "sent")
        self.assertEqual(len(self.game.said), 30)
        self.until(lambda: len(self.phone.messages) == 60)
        heard = [m["text"].split()[1] for m in self.phone.messages if m["sender"] == "Other_Person"]
        self.assertEqual(heard, [str(n) for n in range(30)])
        self.assertNotIn("missed", (self.data / "run.out").read_text())

    def test_a_phone_that_slept_learns_what_became_of_it(self):
        self.start()
        self.phone.act("SAY", "hello", id="same")
        self.result("same", "held")
        self.phone.ws.close()
        self.dial()
        self.phone.act("SAY", "hello", id="same", age=30)
        self.result("same", "held")
        self.game.fake.PadButton()
        self.result("same", "held", "sent")
        self.assertEqual(self.game.said, ["SAY: hello"])

    def test_reload_another_character_and_a_restarted_program(self):
        self.start()
        self.result(self.phone.act("GUILD", "one"), "sent")
        self.game.leave(reload=True)
        self.wait(1)
        self.result(self.phone.act("GUILD", "two"), "sent")
        self.assertEqual(self.game.said, ["GUILD: two"])  # and "one" wasn't said again
        self.game.leave(reload=False)  # connects by itself from now on
        self.until(lambda: "Connected." in self.game.prints)
        self.wait(1)
        self.result(self.phone.act("GUILD", "three"), "sent")
        self.stop()
        self.program()
        self.dial()
        self.until(lambda: self.phone.status.get("game") == "ready")
        self.phone.count = 10
        self.result(self.phone.act("GUILD", "four"), "sent")
        self.assertEqual(self.game.said, ["GUILD: three", "GUILD: four"])

    def test_the_program_started_after_the_game_and_the_game_quitting(self):
        self.game.slash("start")
        self.until(lambda: "didn't answer" in self.game.prints)
        self.start()
        held = self.phone.act("SAY", "x")
        self.result(held, "held")
        self.assertIn("quit World of Warcraft", self.command("uninstall", fails=True))
        self.until(self.quit)
        self.result(held, "held", "no_game")
        self.until(lambda: self.phone.status["game"] == "off")
        self.assertEqual(len(list((self.addons / "Whisperstone/bells").iterdir())), 300)
        self.assertFalse((self.addons / "Whisperstone/bells.parked").exists())
        self.stop()
        self.command("uninstall")
        self.assertEqual([p.name for p in self.addons.iterdir()], ["SomebodyElse"])

    def test_block_sizes_and_a_thin_line_when_nobody_speaks(self):
        self.start()
        for size in 1, 4, 2:
            self.game.slash(f"size {size}")
            self.game.fake.Hear("CHAT_MSG_PARTY", f"size {size} " + "z" * 300, "Other Person")
            self.until(lambda: self.phone.messages and self.phone.messages[-1]["text"].startswith(f"size {size}"))
            self.assertEqual({c.split(",")[0] for c in self.game.fake.Pixels().split(";")}, {str(size)})
        self.wait(2)  # eight seconds in the game
        self.assertEqual({c.split(",")[2] for c in self.game.fake.Pixels().split(";")}, {"0"})  # one row

    def test_letters_are_emptied_and_the_log_holds_no_chat(self):
        self.start()
        self.result(self.phone.act("GUILD", "secret words"), "sent")
        self.wait(1)
        text = "".join(p.read_text() for p in self.addons.rglob("Letter.lua"))
        self.assertNotIn("hex", text)
        log = (self.data / "run.out").read_text()
        self.assertNotIn("secret words", log)
        self.assertNotIn(self.secret, log)

    def test_pairing_and_signing_out(self):
        self.program()
        self.dial()
        self.until(lambda: self.phone.status)
        self.game.slash("pair")
        self.assertIsNotNone(self.game.lua.globals().WhisperstonePairFrame)
        self.assertIsNone(self.game.lua.globals().DeckChatPairing)
        code = self.game.lua.globals().WhisperstonePairFrame
        button = self.game.lua.globals().WhisperstoneMinimapButton
        self.assertEqual(round(button.x), -105)
        button.scripts.OnDragStart()
        button.scripts.OnUpdate()
        button.scripts.OnDragStop()
        self.assertEqual((round(button.x), round(button.y), button.scripts.OnUpdate), (0, 105, None))
        button.scripts.OnClick()
        self.assertFalse(code.shown)
        self.game.fake.menu.func()  # the menu by the minimap also connects
        self.assertTrue(code.shown)
        self.until(lambda: "Connected." in self.game.prints)
        self.command("unpair")
        with self.assertRaises(ConnectionClosed) as gone:  # the old phone is put out
            self.until(lambda: False, 10)
        self.assertEqual(gone.exception.rcvd.code, 1008)

    def test_a_letter_from_another_session_is_never_used(self):
        self.start()
        (self.addons / "Whisperstone_L001/Letter.lua").write_text(
            'Whisperstone_Letter = { token = "zzzz", n = 1, hex = "%s" }' % b"a\tGUILD\t\tx\n".hex())
        (self.addons / "Whisperstone/bells/001.wav").write_bytes(b"")
        self.until(lambda: re.search("could not read a letter.*stale", (self.data / "run.out").read_text()))
        self.assertEqual(self.game.said, [])


if __name__ == "__main__":
    unittest.main()
