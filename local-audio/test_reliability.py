"""Isolated silent integration test, no public streams, no user's persisted library."""
import json
import os
from pathlib import Path
import select
import socket
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parent.parent


class Client:
    def __init__(self, directory):
        self.directory = Path(directory)
        env = dict(os.environ, DUX_LOCAL_TEST="1", DUX_LOCAL_STATE_DIR=directory, XDG_RUNTIME_DIR=directory,
                   DUX_LOCAL_TEST_MPRIS="0", DUX_LOCAL_DELAY_RESOLVE="1", DUX_LOCAL_DELAY_COMMIT="1")
        self.proc = subprocess.Popen(
            ["node", str(root / "local-audio/player.cjs")],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env=env, bufsize=0,
        )
        self.buf = b""
        self.states = []
        self.until(lambda s: s["type"] == "state")

    def send(self, action, **args):
        if action in ("remove", "move", "playIndex"):
            args.setdefault("queueRevision", self.states[-1]["queueRevision"])
        if action == "selectSearchResult":
            args.setdefault("resultsRevision", self.states[-1]["resultsRevision"])
        self.proc.stdin.write((json.dumps(dict(action=action, **args)) + "\n").encode())
        self.proc.stdin.flush()

    def until(self, predicate, timeout=6):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                state = json.loads(line)
                self.states.append(state)
                if predicate(state):
                    return state
                continue
            if select.select([self.proc.stdout], [], [], min(.1, max(0, end-time.monotonic())))[0]:
                block = os.read(self.proc.stdout.fileno(), 65536)
                if not block:
                    break
                self.buf += block
        raise AssertionError("state timeout: " + json.dumps(self.states[-3:]))

    def ipc(self, command):
        sockets = list(self.directory.glob("mpv-*/ipc"))
        assert len(sockets) == 1, sockets
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(3)
            conn.connect(str(sockets[0]))
            conn.sendall((json.dumps(dict(command=command, request_id=991)) + "\n").encode())
            stream = conn.makefile("r")
            for line in stream:
                event = json.loads(line)
                if event.get("request_id") == 991:
                    assert event["error"] == "success", event
                    return event.get("data")
        raise AssertionError("missing IPC reply")

    def close(self):
        if self.proc.poll() is None:
            self.send("shutdown")
            self.proc.wait(timeout=5)
        if self.proc.returncode:
            raise AssertionError(self.proc.stderr.read().decode())


def titles(state):
    return [track["title"] for track in state["queue"]]


with tempfile.TemporaryDirectory(prefix="dux-test-") as d:
    client = Client(d)
    try:
        tracks = [
            dict(url=str(root / "test-silence.ogg"), title="A"),
            dict(url=str(root / "test-covered.mp3"), title="B"),
            dict(url=str(root / "test-silence.ogg"), title="C"),
        ]
        client.send("testImport", tracks=tracks, append=True)
        s = client.until(lambda s: titles(s) == ["A", "B", "C"])
        assert s["idle"] and not s["running"] and s["localPlaySerial"] == 0, s
        client.send("move", **{"from": 2, "to": 0})
        client.until(lambda s: titles(s) == ["C", "A", "B"])
        client.send("playIndex", index=1)
        s = client.until(lambda s: s["pos"] == 1 and not s["idle"] and s["localPlaySerial"] == 1)
        assert s["current"]["title"] == "A"
        before = client.ipc(["get_property", "playlist"])
        playing_id = next(entry["id"] for entry in before if entry.get("current"))
        client.send("move", **{"from": 1, "to": 2})
        s = client.until(lambda s: titles(s) == ["C", "B", "A"] and s["pos"] == 2)
        assert s["current"]["title"] == "A" and s["localPlaySerial"] == 1
        after = client.ipc(["get_property", "playlist"])
        assert [entry["id"] for entry in after] == [before[0]["id"], before[2]["id"], before[1]["id"]]
        assert next(entry["id"] for entry in after if entry.get("current")) == playing_id
        client.send("move", **{"from": 2, "to": 0})
        s = client.until(lambda s: titles(s) == ["A", "C", "B"] and s["pos"] == 0)
        assert s["current"]["title"] == "A"
        client.send("move", **{"from": 0, "to": 1})
        s = client.until(lambda s: titles(s) == ["C", "A", "B"] and s["pos"] == 1)
        assert s["current"]["title"] == "A"
        # Resolving is synthetic, deliberately delayed for three seconds.
        client.send("search", input="fixture")
        client.until(lambda s: s["resolverBusy"])
        started = time.monotonic()
        client.send("toggle")
        client.until(lambda s: s["paused"] and s["resolverBusy"], 1.5)
        assert time.monotonic() - started < 1.5
        client.send("cancelResolve")
        client.until(lambda s: not s["resolverBusy"])
        time.sleep(3.2)
        client.send("repeat")
        s = client.until(lambda s: s["loopMode"] == "queue")
        assert not s["searchResults"], s
        client.send("import", input="fixture", append=False)
        client.until(lambda s: s["resolverBusy"])
        client.send("stop")
        s = client.until(lambda s: s["idle"] and not s["resolverBusy"])
        assert titles(s) == ["C", "A", "B"]
        client.send("testImport", tracks=[tracks[1]], append=True)
        s = client.until(lambda s: titles(s) == ["C", "A", "B", "B"])
        assert s["idle"], s
        client.send("clear")
        s = client.until(lambda s: s["idle"] and not s["queue"])
        assert s["localPlaySerial"] == 1
    finally:
        client.close()

with tempfile.TemporaryDirectory(prefix="dux-corrupt-") as d:
    library = Path(d) / "library.json"
    library.write_text("not-json, must preserve")
    client = Client(d)
    try:
        assert client.states[-1]["storageWarning"]
        client.send("testImport", tracks=[dict(url=str(root/"test-silence.ogg"), title="A")], append=True)
        client.until(lambda s: titles(s) == ["A"])
    finally:
        client.close()
    assert library.read_text() == "not-json, must preserve"

print("PASS: idle append, idle/in-play drag reorder and stable MPV entry, responsive/cancelled search, stop cancels import, corrupt persistence preserved")


with tempfile.TemporaryDirectory(prefix="dux-audit-revision-") as d:
    client = Client(d)
    try:
        tracks = [dict(url=str(root / "test-silence.ogg"), title=x) for x in "ABCD"]
        client.send("testImport", tracks=tracks, append=True, requestId=1)
        s = client.until(lambda s: s["ackRequestId"] == 1)
        rev = s["queueRevision"]
        client.send("remove", index=0, queueRevision=rev, requestId=2)
        client.send("remove", index=0, queueRevision=rev, requestId=3)
        s = client.until(lambda s: s["ackRequestId"] == 3)
        assert titles(s) == ["B", "C", "D"] and "изменились" in s["message"], s
        rev = s["queueRevision"]
        client.send("move", **{"from": 0, "to": 2, "queueRevision": rev, "requestId": 4})
        client.send("move", **{"from": 0, "to": 2, "queueRevision": rev, "requestId": 5})
        s = client.until(lambda s: s["ackRequestId"] == 5)
        assert titles(s) == ["C", "D", "B"] and "изменились" in s["message"], s
        client.send("remove", index=0, queueRevision=None, requestId=6)
        s = client.until(lambda s: s["ackRequestId"] == 6)
        assert titles(s) == ["C", "D", "B"] and "изменились" in s["message"], s
        client.send("search", input="fixture", requestId=7)
        s = client.until(lambda s: s["ackRequestId"] == 7, 7)
        assert len(s["searchResults"]) == 1 and not s["busy"], s
        client.send("selectSearchResult", index=0, append=True, resultsRevision=s["resultsRevision"]-1, requestId=8)
        s = client.until(lambda s: s["ackRequestId"] == 8)
        assert titles(s) == ["C", "D", "B"] and "изменились" in s["message"], s
        # Deliberately pause in an isolated append-only atomic commit. Cancel is no longer
        # advertised/accepted once applying begins; the result is added without playing.
        client.send("import", input="fixture", append=True, requestId=9)
        s = client.until(lambda s: s["committing"], 7)
        assert s["busy"] and not s["resolverBusy"] and s["resolveAction"] == "import", s
        client.send("cancelResolve")
        s = client.until(lambda s: s["ackRequestId"] == 9, 7)
        assert titles(s) == ["C", "D", "B", "Fixture result"] and s["idle"] and not s["busy"], s
        assert not s["running"] and not s["committing"], s
    finally:
        client.close()

with tempfile.TemporaryDirectory(prefix="dux-invalid-row-") as d:
    library = Path(d) / "library.json"
    content = json.dumps({"queue": [
        {"title": "Valid", "url": "https://soundcloud.com/example/track"},
        {"title": 42, "url": "https://soundcloud.com/example/bad"}
    ], "playlists": {"Broken list": {"not": "an array"}}, "loopMode": "off"})
    library.write_text(content)
    client = Client(d)
    try:
        assert client.states[-1]["storageWarning"]
        backups = list(Path(d).glob("library.json.recovery-*.bak"))
        assert len(backups) == 1 and backups[0].read_text() == content, backups
        client.send("savePlaylist", name="Recovered", requestId=10)
        s = client.until(lambda s: s["ackRequestId"] == 10)
        assert s["storageWarning"] and "Список сохранён" in s["message"], s
    finally:
        client.close()
    assert len(json.loads(library.read_text())["queue"]) == 1
    assert backups[0].read_text() == content

with tempfile.TemporaryDirectory(prefix="dux-blocked-save-") as d:
    library = Path(d) / "library.json"
    library.write_text("not-json, cannot replace")
    client = Client(d)
    try:
        client.send("testImport", tracks=[dict(url=str(root/"test-silence.ogg"), title="A")], append=True)
        client.until(lambda s: titles(s) == ["A"])
        client.send("savePlaylist", name="Only in memory", requestId=11)
        s = client.until(lambda s: s["ackRequestId"] == 11)
        assert "сохранить на диск не удалось" in s["message"] and "Список сохранён:" not in s["message"], s
    finally:
        client.close()
    assert library.read_text() == "not-json, cannot replace"

print("PASS: stale/double commands rejected, acknowledgement, noncancellable commit stage, malformed row backup and truthful save message")
