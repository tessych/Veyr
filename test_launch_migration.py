#!/usr/bin/env python3
"""Offline application entry-point/migration regression tests. Does not use a real session."""
import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("migrate", SOURCE / "migrate-offsets.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class Launcher(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)
        self.app = self.temp / "install"
        self.app.mkdir()
        for name in ("launch", "migrate-offsets.py"):
            shutil.copy(SOURCE/name, self.app/name)
        self.bin = self.temp/"bin"
        self.bin.mkdir()
        self.command = self.bin/"play"
        self.command.symlink_to(self.app/"launch")
        qs = self.bin/"qs"
        qs.write_text("""#!/bin/sh
case "$1" in
    ipc) [ "$MODE" = activate ] && echo dux-visible; exit 0;;
    list) if [ "$MODE" = other ]; then echo '[{"id":"other"}]'; else echo '[]'; fi; exit 0;;
    -n) printf '%s' "$3" > "$RESULT"; exit 0;;
esac
exit 1
""")
        qs.chmod(0o700)
        self.result = self.temp / "result"
        self.home = self.temp / "home"
        self.env = dict(HOME=str(self.home), PATH=str(self.bin)+":/usr/bin", RESULT=str(self.result))

    def run_app(self, mode="none"):
        return subprocess.run(["dbus-run-session", "--", str(self.command)], env={**self.env,"MODE":mode},
                              capture_output=True, timeout=10)

    def test_symlink_launch_and_synthetic_migration(self):
        old = self.app/"state/local-audio"
        old.mkdir(parents=True)
        (old/"library.json").write_bytes(b'{"v":1}')
        os.mkfifo(old/"favorites.json")
        (old/"private.bak").write_bytes(b'skip')
        cfg = self.app/"config/dms"
        cfg.mkdir(parents=True)
        (cfg/"settings.json").symlink_to(old/"private.bak")
        (cfg/"plugin_settings.json").mkdir()
        (cfg/"config.d").mkdir()
        (cfg/"config.d"/"safe.json").write_bytes(b"{}")
        cache = self.app/"cache/dms"
        cache.mkdir(parents=True)
        (cache/"cache.json").write_text('{"mediaLyricsOffsets":{"private_test":1.5}}')
        r = self.run_app()
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertEqual(self.result.read_text(),str(self.app/"app/shell.qml"))
        dest=self.home/".local/state/dux-media-standalone/local-audio"
        self.assertEqual(sorted(x.name for x in dest.iterdir()),["library.json"])
        self.assertEqual((dest/"library.json").stat().st_mode & 0o777,0o600)
        destcfg=self.home/".config/dux-media-standalone/dms"
        self.assertFalse((destcfg/"settings.json").is_symlink())
        self.assertFalse((destcfg/"plugin_settings.json").exists())
        self.assertEqual((destcfg/"config.d/safe.json").read_bytes(),b"{}")
        migrated=self.home/".cache/dux-media-standalone/dms/cache.json"
        self.assertIn("v2:",migrated.read_text())
        self.assertNotIn("private_test",migrated.read_text())
        (dest/"library.json").write_bytes(b'{"v":2}')
        self.assertEqual(self.run_app().returncode,0)
        self.assertEqual((dest/"library.json").read_bytes(),b'{"v":2}')
        self.assertEqual((old/"library.json").read_bytes(),b'{"v":1}')

    def test_existing_and_other_display(self):
        self.assertEqual(self.run_app("activate").returncode,0)
        self.assertEqual(self.run_app("other").returncode,75)
        self.assertFalse(self.result.exists())

    def test_atomic_publish_and_existing_destination(self):
        dest=self.temp/"cache.json"
        with patch.object(mod.os,"fsync",side_effect=OSError("synthetic failed write")):
            with self.assertRaises(OSError):
                mod.publish(dest,b'partial')
        self.assertFalse(dest.exists())
        self.assertFalse(list(self.temp.glob(".copy-*")))
        mod.publish(dest,b"good")
        mod.publish(dest,b"new")
        self.assertEqual(dest.read_bytes(),b"good")

    def test_lock_contention_is_reported(self):
        import fcntl
        state=self.home/".local/state/dux-media-standalone"
        state.mkdir(parents=True)
        with (state/".launch.lock").open("a") as lock:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            self.assertEqual(self.run_app().returncode,75)
        self.assertFalse(self.result.exists())


if __name__ == "__main__":
    unittest.main()
