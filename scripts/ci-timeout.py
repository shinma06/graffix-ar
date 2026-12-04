#!/usr/bin/env python3
"""Bound one CI attempt and terminate its process group on timeout (macOS/Linux)."""

import os
import signal
import subprocess
import sys
import time


def main():
    timeout = int(sys.argv[1])
    with subprocess.Popen(sys.argv[2:], start_new_session=True) as process:
        try:
            return process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            print(f"CI attempt timed out after {timeout}s: {sys.argv[2]}", file=sys.stderr, flush=True)
            for sig in (signal.SIGTERM, signal.SIGKILL):
                try:
                    os.killpg(process.pid, sig)
                except ProcessLookupError:
                    break
                if sig == signal.SIGTERM:
                    time.sleep(2)
            return 124


if __name__ == "__main__":
    sys.exit(main())
