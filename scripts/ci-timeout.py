#!/usr/bin/env python3
"""Bound one CI attempt and terminate its process group on timeout (macOS/Linux).

Exit status: the child's own status, or 124 when the deadline passed.
"""

import os
import signal
import subprocess
import sys


def stop_group(process, sig, grace):
    """Signal the whole group, then give the group leader `grace` seconds to be reaped."""
    try:
        os.killpg(process.pid, sig)
    except (ProcessLookupError, PermissionError):
        # ESRCH: the group is gone. macOS reports EPERM instead once every member
        # has exited and only the unreaped leader (a zombie) remains.
        try:
            process.kill()  # no-op on a reaped child; reaches the leader if killpg could not
        except ProcessLookupError:
            pass
    try:
        process.wait(timeout=grace)
    except subprocess.TimeoutExpired:
        pass


def main():
    timeout = int(sys.argv[1])
    process = subprocess.Popen(sys.argv[2:], start_new_session=True)
    try:
        return process.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        print(f"CI attempt timed out after {timeout}s: {sys.argv[2]}", file=sys.stderr, flush=True)
        stop_group(process, signal.SIGTERM, 2)
        stop_group(process, signal.SIGKILL, 5)  # sweep members that ignored or outlived SIGTERM
        return 124


if __name__ == "__main__":
    sys.exit(main())
