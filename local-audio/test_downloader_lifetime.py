"""Test production owned-exec path using a private fake downloader, no network."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parent


def state_of(pid):
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].strip().split()
        return fields[0], fields[19]  # state, starttime
    except FileNotFoundError:
        return None


def wait_pidfile(path, timeout=4):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            pid = int(path.read_text())
            state = state_of(pid)
            if state is not None and state[0] != "Z":
                return pid, state[1]
        except (FileNotFoundError, ValueError):
            pass
        time.sleep(.02)
    raise AssertionError("fake downloader did not start")


def assert_gone(pid, starttime, timeout=4):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        state = state_of(pid)
        if state is None or state[0] == "Z" or state[1] != starttime:
            return
        time.sleep(.03)
    # Only clean up the exact synthetic process this test launched.
    state = state_of(pid)
    if state and state[1] == starttime and state[0] != "Z":
        os.kill(pid, signal.SIGKILL)
    raise AssertionError("fake downloader survived its resolver")


with tempfile.TemporaryDirectory(prefix="dux-owned-downloader-") as d:
    fake = Path(d) / "yt-dlp"
    fake.write_text("#!/bin/sh\nprintf '%s\\n' $$ > \"$DUX_TEST_PIDFILE\"\nexec /usr/bin/sleep 30\n")
    fake.chmod(0o700)
    pidfile = Path(d) / "pid"
    env = dict(os.environ, PATH=d + ':' + os.environ["PATH"], DUX_TEST_PIDFILE=str(pidfile))
    for murder in (True, False):
        code = """
const { resolve } = require('./resolver.cjs');
const controller = new AbortController();
if (process.argv[1] === 'abort') setTimeout(() => controller.abort(), 1000);
resolve('fixture', undefined, controller.signal).catch(() => {});
"""
        p = subprocess.Popen(["node", "-e", code, "kill" if murder else "abort"], cwd=root, env=env)
        try:
            pid, started = wait_pidfile(pidfile)
            if murder:
                p.kill()
            p.wait(timeout=5)
            assert_gone(pid, started)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait(timeout=3)
            pidfile.unlink(missing_ok=True)
print("PASS: direct resolver downloader terminates on parent SIGKILL and graceful AbortSignal")
