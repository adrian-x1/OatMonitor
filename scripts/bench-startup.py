#!/usr/bin/env python3
"""Measure the first valid menu bar temperature and memory update, without changing the app."""
import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from bench import summarize

# Only the temporary copy is instrumented. Wait until AppKit received the badge,
# then flush pending layer transactions. This is not a physical display timestamp.
MARK = """        defer {
            if badge.used != nil && badge.temperature != "—" {
                CATransaction.flush()
                print("ready", DispatchTime.now().uptimeNanoseconds)
                fflush(stdout)
                exit(0)
            }
        }
"""
RESOURCE_FIELDS = ("maximum resident set size", "page reclaims", "page faults",
                   "voluntary context switches", "involuntary context switches",
                   "peak memory footprint")


def build(root, temp):
    shutil.copy2(root / "Package.swift", temp)
    for name in ("Sources", "Tests"):
        shutil.copytree(root / name, temp / name)
    host = temp / "Sources/OatMonitor/MonitorHost.swift"
    code = host.read_text()
    anchor = "        lastBadge = badge\n"
    if code.count(anchor) != 1:
        raise RuntimeError("Review the measurement point in MonitorHost.updateStatus()")
    host.write_text(code.replace(anchor, MARK + anchor))
    subprocess.run(["swift", "build", "-c", "release", "--product", "OatMonitor"],
                   cwd=temp, stdout=sys.stderr, check=True)
    return temp / ".build/release/OatMonitor"


def measure(binary):
    command = ["/usr/bin/time", "-l", binary, "-statusShowMemory", "YES", "-statusShowFanRPM", "YES"]
    start = time.monotonic_ns()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          start_new_session=True, text=True) as proc:
        try:
            stdout, stderr = proc.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGTERM)
            proc.communicate()
            raise RuntimeError("No valid readings within 10 s. Check sensor support and GUI session.")
    ready = re.search(r"^ready (\d+)$", stdout, re.MULTILINE)
    if proc.returncode or not ready:
        raise RuntimeError(stderr)
    ms = (int(ready[1]) - start) / 1e6
    if not 0 < ms < 10000:
        raise RuntimeError("Incompatible monotonic clock")
    row = {"ms": ms}
    for key in RESOURCE_FIELDS:
        match = re.search(r"^\s*(\d+)\s+" + re.escape(key) + r"$", stderr, re.MULTILINE)
        if not match:
            raise RuntimeError("Missing time -l field: " + key)
        row[key] = int(match[1])
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="oat-start-") as tmp:
        binary = build(args.root.resolve(), Path(tmp))
        first = measure(binary)
        warmup = [measure(binary) for _ in range(3)]
        runs = [measure(binary) for _ in range(10)]
    stats = {key: summarize([r[key] for r in runs]) for key in first}
    json.dump(dict(first_launch=first, warmup=warmup, runs=runs, stats=stats), sys.stdout, indent=2)
    print()


if __name__ == "__main__":
    main()
