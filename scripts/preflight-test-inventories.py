#!/usr/bin/env python3
"""Run both inventory checks locally before opening an integration PR."""
from pathlib import Path
import subprocess
import sys

SCRIPTS = Path(__file__).resolve().parent


def main():
    print("Checking UI test durations...", flush=True)
    durations = subprocess.run([
        sys.executable, "-B", str(SCRIPTS / "tests/test_ui_test_shards.py"),
        "RepositoryTests.test_everyClassHasADuration",
    ])
    print("Checking Remote parity...", flush=True)
    parity = subprocess.run([sys.executable, "-B", str(SCRIPTS / "check-remote-parity.py")])
    return 1 if durations.returncode or parity.returncode else 0


if __name__ == "__main__":
    sys.exit(main())
