#!/usr/bin/env python3
"""Bounded copy-only migration. Old files are never edited; readers see complete files."""
import contextlib
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tempfile

MIB = 1024**2
DIRECTORY = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
SKIPPED = (FileNotFoundError, NotADirectoryError)


@contextlib.contextmanager
def directory(root, relative):
    fd = os.open(root, DIRECTORY)
    try:
        for part in Path(relative).parts:
            nxt = os.open(part, DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = nxt
        yield fd
    finally:
        os.close(fd)


def read_regular(parent, name, maximum):
    # Pin the inode without opening a FIFO/device; re-open this same inode only
    # after validating its type. Linux procfs and O_PATH are available on Arch.
    try:
        fd = os.open(name, os.O_PATH | os.O_NOFOLLOW, dir_fd=parent)
    except FileNotFoundError:
        return None
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > maximum:
            return None
        with open(f"/proc/self/fd/{fd}", "rb") as src:
            data = src.read(maximum + 1)
        return data if len(data) <= maximum else None
    finally:
        os.close(fd)


def sync_directory(parent):
    fd = os.open(parent, DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def publish(dest, payload):
    # Temp and final are in the same directory. link() is atomic, never clobbers
    # an existing name, and an incomplete write never occupies the final path.
    with tempfile.NamedTemporaryFile(dir=dest.parent, prefix=".copy-") as f:
        f.write(payload)
        f.flush()
        os.fsync(f.fileno())
        try:
            os.link(f.name, dest)
        except FileExistsError:
            return
        sync_directory(dest.parent)


def lyric_offsets(payload, dest):
    if payload is None:
        return
    offsets = json.loads(payload).get("mediaLyricsOffsets")
    if not isinstance(offsets, dict):
        return
    result = {}
    for key, delay in list(offsets.items())[-200:]:
        if type(delay) not in (int, float) or (type(delay) is float and not math.isfinite(delay)):
            continue
        if not re.fullmatch(r"v2:[a-f0-9]{32}", key):
            key = "v2:" + hashlib.md5(key.encode(), usedforsecurity=False).hexdigest()
        result[key] = max(-30, min(30, delay))
    if result:
        publish(dest, json.dumps({"configVersion": 3, "mediaLyricsOffsets": result}).encode())


def offsets(root, dest):
    try:
        with directory(root, "cache/dms") as parent:
            # Restrict read access to legacy caches without following symlinks.
            if os.fstat(parent).st_uid == os.getuid():
                with contextlib.suppress(PermissionError):
                    os.fchmod(parent, 0o700)
            if not os.path.lexists(dest):
                lyric_offsets(read_regular(parent, "cache.json", 2 * MIB), dest)
    except SKIPPED:
        pass


def copy_group(root, rel, dest, spec, fragments=False):
    if os.path.lexists(dest):
        return
    try:
        group = directory(root, rel)
        parent = group.__enter__()
    except SKIPPED:
        return
    try:
        dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        stage = Path(tempfile.mkdtemp(dir=dest.parent, prefix=".migration-"))
        try:
            for name, maximum in spec.items():
                data = read_regular(parent, name, maximum)
                if data is not None:
                    publish(stage / name, data)
            if fragments:
                try:
                    sub = os.open("config.d", DIRECTORY, dir_fd=parent)
                except SKIPPED:
                    sub = None
                if sub is not None:
                    try:
                        total = 0
                        with os.scandir(sub) as entries:
                            for idx, entry in enumerate(entries):
                                if idx >= 128:
                                    raise ValueError("Too many configuration fragments")
                                if not entry.name.endswith(".json") or entry.name.startswith("."):
                                    continue
                                data = read_regular(sub, entry.name, MIB)
                                if data is not None:
                                    total += len(data)
                                    if total > 8 * MIB:
                                        raise ValueError("Configuration fragments too large")
                                    folder = stage / "config.d"
                                    folder.mkdir(mode=0o700, exist_ok=True)
                                    publish(folder / entry.name, data)
                    finally:
                        os.close(sub)
            if not os.path.lexists(dest):
                os.rename(stage, dest)
                sync_directory(dest.parent)
        finally:
            if stage.exists():
                shutil.rmtree(stage)
    finally:
        group.__exit__(None, None, None)


def main(args):
    if args[0] == "--state":
        root, cfg, state = map(Path, args[1:])
        copy_group(root, "config/dms", cfg / "dms", {"settings.json":4*MIB, "plugin_settings.json":MIB}, True)
        copy_group(root, "state/local-audio", state / "local-audio", {"library.json":64*MIB, "favorites.json":4*MIB})
        copy_group(root, "state/dms", state / "dms", {"session.json":4*MIB})
    elif args[0] == "--offsets":
        try:
            offsets(*map(Path, args[1:]))
        except (ValueError, AttributeError, UnicodeError, RecursionError):
            print("Ignored malformed legacy lyric metadata; the original remains intact.", file=sys.stderr)
    else:
        # Old two-path invocation retained for utilities and tests.
        source, dest = map(Path, args)
        if not os.path.lexists(dest):
            with directory(source.parent, ".") as parent:
                lyric_offsets(read_regular(parent, source.name, 2*MIB), dest)


if __name__ == "__main__":
    main(sys.argv[1:])
