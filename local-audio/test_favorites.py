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



# Local library tests: public-looking URLs are used only as identifiers, never played.
A = dict(url="https://soundcloud.com/artist/song?utm_source=share", title="A")
Equivalent = dict(url="https://www.soundcloud.com/artist/song/", title="A alternate")
B = dict(url="https://www.youtube.com/watch?v=A0000000000", title="B")
with tempfile.TemporaryDirectory(prefix="dux-favorites-") as d:
    c = Client(d)
    try:
        c.send("testImport", tracks=[A,Equivalent,B], append=True, requestId=1)
        s = c.until(lambda s:s["ackRequestId"]==1)
        assert s["queue"][0]["identity"] == s["queue"][1]["identity"]
        rev, f_rev = s["queueRevision"], s["favoritesRevision"]
        c.send("toggleFavorite", source="queue", index=0, queueRevision=rev, favoritesRevision=f_rev, requestId=2)
        s = c.until(lambda s:s["ackRequestId"]==2)
        assert len(s["favorites"]) == 1 and s["favoriteKeys"] == [s["queue"][0]["identity"]]
        c.send("toggleFavorite", source="queue", index=1, queueRevision=rev, favoritesRevision=f_rev, requestId=3)
        s = c.until(lambda s:s["ackRequestId"]==3)
        assert len(s["favorites"]) == 1 and "изменились" in s["message"]
        c.send("addTrackToPlaylist", source="queue", index=0, queueRevision=rev, name="My music", requestId=4)
        s = c.until(lambda s:s["ackRequestId"]==4)
        assert "My music" in s["playlists"] and len(s["queue"])==3
        c.send("addTrackToPlaylist", source="queue", index=1, queueRevision=rev, name="My music", requestId=5)
        s = c.until(lambda s:s["ackRequestId"]==5)
        assert "уже есть" in s["message"]
        c.send("addTrackToPlaylist", source="queue", index=2, queueRevision=rev, name="My music", requestId=6)
        s = c.until(lambda s:s["ackRequestId"]==6)
        c.send("remove",index=0,requestId=7)
        s = c.until(lambda s:s["ackRequestId"]==7)
        assert len(s["favorites"])==1 and len(s["queue"])==2
        c.send("selectFavorite",index=0, favoritesRevision=s["favoritesRevision"], append=True,requestId=8)
        s = c.until(lambda s:s["ackRequestId"]==8)
        assert len(s["queue"])==3 and s["idle"] and not s["running"]
    finally:
        c.close()
    assert len(json.loads((Path(d)/"library.json").read_text())["playlists"]["My music"])==2
    assert len(json.loads((Path(d)/"favorites.json").read_text())["favorites"])==1
    c = Client(d)
    try:
        s = c.states[-1]
        assert len(s["favorites"]) == 1 and "My music" in s["playlists"] and len(s["queue"])==3
        c.send("loadFavorites",favoritesRevision=s["favoritesRevision"],append=True,requestId=9)
        s = c.until(lambda s:s["ackRequestId"]==9)
        assert len(s["queue"])==4 and s["idle"] and not s["running"]
        c.send("toggleFavorite",source="favorites",index=0,favoritesRevision=s["favoritesRevision"],requestId=10)
        s = c.until(lambda s:s["ackRequestId"]==10)
        assert not s["favorites"] and len(s["queue"])==4
    finally:
        c.close()
    assert not json.loads((Path(d)/"favorites.json").read_text())["favorites"]

with tempfile.TemporaryDirectory(prefix="dux-favorites-recovery-") as d:
    original = json.dumps({"favorites":[A,Equivalent,{"title":42,"url":"https://soundcloud.com/artist/invalid"}]})
    file=Path(d)/"favorites.json"
    file.write_text(original)
    c = Client(d)
    try:
        s = c.states[-1]
        assert len(s["favorites"])==1 and s["storageWarning"]
        backups=list(Path(d).glob("favorites.json.recovery-*.bak"))
        assert len(backups)==1 and backups[0].read_text()==original
        c.send("toggleFavorite",source="favorites",index=0,favoritesRevision=s["favoritesRevision"],requestId=1)
        s = c.until(lambda s:s["ackRequestId"]==1)
        assert not s["favorites"]
    finally:
        c.close()
    assert backups[0].read_text()==original and not json.loads(file.read_text())["favorites"]

with tempfile.TemporaryDirectory(prefix="dux-favorites-invalid-") as d:
    file=Path(d)/"favorites.json"
    file.write_text("unreadable")
    c=Client(d)
    try:
        c.send("testImport",tracks=[A],append=True,requestId=1)
        s=c.until(lambda s:s["ackRequestId"]==1)
        c.send("toggleFavorite",source="queue",index=0,queueRevision=s["queueRevision"],
               favoritesRevision=s["favoritesRevision"],requestId=2)
        s=c.until(lambda s:s["ackRequestId"]==2)
        assert s["favorites"] and "только в текущем сеансе" in s["message"]
    finally:
        c.close()
    assert file.read_text()=="unreadable"

with tempfile.TemporaryDirectory(prefix="dux-collection-membership-") as d:
    c=Client(d)
    try:
        c.send("search",input="https://soundcloud.com/test/sets/fixture",requestId=1)
        s=c.until(lambda s:s["ackRequestId"]==1,7)
        assert len(s["searchResults"])==8 and not s["searchCollectionInQueue"] and not s["searchCollectionHidden"]
        c.send("selectSearchCollection",resultsRevision=s["resultsRevision"],append=True,requestId=2)
        s=c.until(lambda s:s["ackRequestId"]==2)
        assert len(s["queue"])==8 and s["searchCollectionInQueue"] and len(s["searchResults"])==8
        assert s["searchCollectionAccepted"] and s["searchCollectionHidden"]
        c.send("move",**{"from":0,"to":7,"requestId":3})
        s=c.until(lambda s:s["ackRequestId"]==3)
        assert s["searchCollectionInQueue"] and s["searchCollectionHidden"]
        c.send("remove",index=0,requestId=4)
        s=c.until(lambda s:s["ackRequestId"]==4)
        assert not s["searchCollectionInQueue"] and not s["searchCollectionHidden"] and len(s["searchResults"])==8
    finally:
        c.close()

# A full persisted queue must not pre-accept a newly found collection.
with tempfile.TemporaryDirectory(prefix="dux-collection-preview-") as d:
    c=Client(d)
    try:
        tracks=[dict(title="Fixture track "+str(i+1),url="https://soundcloud.com/test/track-"+str(i+1),
                     artist="Fixture Artist",duration=180+i) for i in range(8)]
        c.send("testImport",tracks=tracks,append=True,requestId=1)
        c.until(lambda s:s["ackRequestId"]==1)
    finally:
        c.close()
    c=Client(d)
    try:
        assert len(c.states[-1]["queue"])==8
        c.send("search",input="https://soundcloud.com/test/sets/fixture",requestId=2)
        s=c.until(lambda s:s["ackRequestId"]==2,7)
        assert s["searchCollectionInQueue"] and not s["searchCollectionAccepted"] and not s["searchCollectionHidden"]
        assert len(s["queue"])==8 and s["idle"] and not s["running"] and s["localPlaySerial"]==0
        c.send("selectSearchCollection",resultsRevision=s["resultsRevision"]-1,append=True,requestId=3)
        s=c.until(lambda s:s["ackRequestId"]==3)
        assert not s["searchCollectionHidden"] and len(s["queue"])==8
        c.send("selectSearchCollection",resultsRevision=s["resultsRevision"],append=True,requestId=4)
        s=c.until(lambda s:s["ackRequestId"]==4)
        assert s["searchCollectionAccepted"] and s["searchCollectionHidden"] and len(s["queue"])==16
        assert s["idle"] and not s["running"]
        c.send("search",input="https://soundcloud.com/test/sets/fixture",requestId=5)
        s=c.until(lambda s:s["ackRequestId"]==5,7)
        assert s["searchCollectionInQueue"] and not s["searchCollectionAccepted"] and not s["searchCollectionHidden"]
        assert len(s["queue"])==16 and s["idle"] and not s["running"]
        c.send("clearSearch",requestId=6)
        s=c.until(lambda s:s["ackRequestId"]==6)
        assert not s["searchResults"] and not s["searchCollectionHidden"]
    finally:
        c.close()

print("PASS: persistent local likes, canonical dedupe, stale toggles, named playlist additions, restore, queue independence, exact recovery backup and truthful storage warning, collection preview membership")
