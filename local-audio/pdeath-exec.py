#!/usr/bin/env python3
"""Exec a child with a Linux parent-death signal, without adding a helper process."""
import ctypes
import os
import signal
import sys

if len(sys.argv) < 2:
    sys.exit(2)

parent = os.getppid()
if parent <= 1:
    sys.exit(125)

libc = ctypes.CDLL(None, use_errno=True)
PR_SET_PDEATHSIG = 1
if libc.prctl(PR_SET_PDEATHSIG, signal.SIGTERM, 0, 0, 0) != 0:
    sys.exit(126)

# Parent could have died between getppid and prctl. Fail closed.
if os.getppid() != parent:
    sys.exit(125)

os.execvp(sys.argv[1], sys.argv[1:])
