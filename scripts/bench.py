#!/usr/bin/env python3
"""Sample one or more already-running macOS processes. No launches or settings changes."""
import argparse
import json
import math
import platform
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

FIELDS = ("pid", "start", "ns", "cpu_ns", "cpu_nj", "interrupts", "idle_wakeups",
          "instructions", "rss", "footprint", "performance_cpu_ns")


def sample(binary, pids):
    raw = subprocess.check_output([binary, *map(str, pids)], text=True)
    rows = [dict(zip(FIELDS, map(int, row.split(",")))) for row in raw.splitlines()]
    return {row["pid"]: row for row in rows}


def interval(a, b):
    if a["start"] != b["start"] or a["pid"] != b["pid"]:
        raise ValueError("PID changed during observation")
    delta = {key: b[key] - a[key] for key in FIELDS}
    seconds = delta["ns"] / 1e9
    if seconds <= 0 or min(delta["cpu_ns"], delta["interrupts"], delta["idle_wakeups"]) < 0:
        raise ValueError("non-monotonic process counters")
    return {
        "seconds": seconds,
        "cpu_ms_s": delta["cpu_ns"] / seconds / 1e6,
        "cpu_mW": delta["cpu_nj"] / seconds / 1e6 if delta["cpu_nj"] > 0 else None,
        "interrupts_s": delta["interrupts"] / seconds,
        "idle_wakeups_s": delta["idle_wakeups"] / seconds,
        "instructions_s": delta["instructions"] / seconds if delta["instructions"] > 0 else None,
        "performance_cpu_ms_s": delta["performance_cpu_ns"] / seconds / 1e6,
        "rss_MiB": b["rss"] / 2**20,
        "footprint_MiB": b["footprint"] / 2**20,
    }


def summarize(values):
    if None in values:
        return None
    return dict(mean=statistics.mean(values), median=statistics.median(values),
                stdev=statistics.stdev(values) if len(values) > 1 else None,
                min=min(values), max=max(values))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pids", nargs="+", type=int)
    parser.add_argument("--warmup", type=int, default=30)
    parser.add_argument("--seconds", type=int, default=60)
    parser.add_argument("--runs", type=int, default=10)
    parser.add_argument("--max-cpu-ms-s", type=float,
                        help="fail if any process exceeds this median CPU time per second")
    args = parser.parse_args()
    if args.seconds < 1 or args.runs < 1 or args.warmup < 0 or min(args.pids) < 1:
        parser.error("positive PIDs, seconds and runs required, warmup must be nonnegative")
    if len(set(args.pids)) != len(args.pids):
        parser.error("duplicate PID")
    if args.max_cpu_ms_s is not None and (not math.isfinite(args.max_cpu_ms_s) or args.max_cpu_ms_s < 0):
        parser.error("CPU budget must be finite and nonnegative")
    with tempfile.TemporaryDirectory() as folder:
        binary = Path(folder) / "counters"
        source = Path(__file__).with_name("energy-counters.c")
        subprocess.run(["xcrun", "clang", "-O2", "-Wall", "-Werror", source, "-o", binary], check=True)
        first = sample(binary, args.pids)
        time.sleep(args.warmup)
        observations = [sample(binary, args.pids)]
        for i in range(args.runs):
            time.sleep(args.seconds)
            order = args.pids[::-1] if i % 2 == 0 else args.pids
            observations.append(sample(binary, order))
            print(f"window {i+1}/{args.runs}", file=sys.stderr)
    results = {}
    for pid in args.pids:
        raw = [o[pid] for o in observations]
        if first[pid]["start"] != raw[0]["start"]:
            raise ValueError("PID changed during warmup")
        windows = [interval(a, b) for a, b in zip(raw, raw[1:])]
        results[pid] = dict(raw=raw, windows=windows,
                            stats={k: summarize([w[k] for w in windows]) for k in windows[0]})
    json.dump(dict(system=platform.platform(), settings=vars(args), results=results),
              sys.stdout, ensure_ascii=False, indent=2)
    print()
    if args.max_cpu_ms_s is not None:
        over = [str(pid) for pid, data in results.items()
                if data["stats"]["cpu_ms_s"]["median"] > args.max_cpu_ms_s]
        if over:
            sys.exit(f"CPU budget exceeded ({args.max_cpu_ms_s} ms/s): " + ", ".join(over))


if __name__ == "__main__":
    main()
