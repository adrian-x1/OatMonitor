"""macOS only. Ephemeral, unprivileged launchd job with a fake fan device."""
import os
import plistlib
import re
import select
import subprocess as sp
import tempfile
import time
from pathlib import Path

fixtures = Path(__file__).resolve().parent
root = fixtures.parents[1]
label = f"local.nuomi.fanqa.p{os.getpid()}"
domain = f"gui/{os.getuid()}"
job = f"{domain}/{label}"


def run(*args, **kwargs):
    return sp.run(args, check=True, **kwargs)


def sign(name):
    run("codesign", "--force", "--options", "runtime", "--identifier",
        label + "." + name, "--sign", "-", name)
    info = run("codesign", "-dvvv", name, capture_output=True, text=True).stderr
    return re.search(r"^CDHash=(.*)$", info, flags=re.M).group(1)


def prepare(tmp):
    # Link only the mock implementation. The hardware writer is never built.
    core = root / "Sources/FanCore"
    service = (core / "FanService.swift").read_text()
    service = service.replace('"local.nuomi.OatMonitor.FanService"', f'"{label}"')
    service = service.replace('"/private/var/run/"', f'"{tmp}/"')
    assert "/private/var/run/" not in service and label in service
    Path("FanService.swift").write_text(service)
    worker = (root / "Sources/NuomiFanService/main.swift").read_text()
    worker = worker.replace("geteuid() == 0,", "geteuid() == getuid(),")
    Path("main.swift").write_text(worker)
    run("swiftc", "-emit-module", "-whole-module-optimization", "-parse-as-library",
        "-module-name", "FanCore", "-emit-object", "-o", "Core.o", "FanService.swift",
        core / "FanDevice.swift", core / "FanSession.swift", core / "TemperatureReader.swift")
    run("swiftc", "-I", ".", "Core.o", "main.swift", fixtures / "mock.swift", "-o", "worker")
    run("swiftc", "-I", ".", "Core.o", fixtures / "client.swift", "-o", "client")
    run("/bin/cp", "client", "wrong")


def wait_for(condition, timeout=10):
    start = time.monotonic()
    while time.monotonic() - start < timeout:
        if condition():
            print(f"verified in {time.monotonic() - start:.2f}s", flush=True)
            return
        time.sleep(.05)
    raise TimeoutError("Recovery check failed")


def verify(tmp):
    os.chdir(tmp)
    prepare(tmp)
    worker, client, _ = map(sign, ["worker", "client", "wrong"])
    log = tmp / "log"
    log.touch()
    marker = tmp / (label + ".active")
    plist = tmp / (label + ".plist")
    plist.write_bytes(plistlib.dumps({
        "Label": label,
        "ProgramArguments": [str(tmp / "worker"), str(os.getuid()), client],
        "MachServices": {label: True},
        "StandardOutPath": str(log), "StandardErrorPath": str(log),
        "ThrottleInterval": 2,
        "KeepAlive": {"Crashed": True, "PathState": {str(marker): True}},
    }))
    run("launchctl", "bootstrap", domain, plist)
    try:
        run("./client", worker, "mode", timeout=6)
        assert log.read_text().splitlines() == ["mode"] and not marker.exists()
        run("./client", worker, "normal", timeout=6)
        wait_for(lambda: "returned" in log.read_text() and not marker.exists())
        assert log.read_text().splitlines() == ["mode", "apply 3300 3700", "apply 7826 7826", "returned"]
        for mode in ["kill", "hung", "worker"]:
            print(mode, flush=True)
            with sp.Popen(["./client", worker, mode], stdout=sp.PIPE, text=True) as proc:
                try:
                    assert select.select([proc.stdout], [], [], 6)[0]
                    assert "ack" in proc.stdout.readline() and marker.exists()
                    if mode == "kill":
                        claim = marker.stat()
                        run("./client", worker, "mode", timeout=3)
                        assert marker.stat().st_ino == claim.st_ino and log.read_text().count("mode") == 2
                        print("Power-mode connection preserved the active lease", flush=True)
                        proc.kill()
                        proc.wait(timeout=3)
                        wait_for(lambda: log.read_text().count("returned") == 2 and not marker.exists())
                    elif mode == "hung":
                        wait_for(lambda: log.read_text().count("returned") == 3 and not marker.exists())
                    else:
                        run("launchctl", "kill", "SIGKILL", job)
                        wait_for(lambda: "recovered" in log.read_text() and not marker.exists())
                finally:
                    if proc.poll() is None:
                        proc.kill()
        bad = sp.run(["./wrong", worker, "normal"], capture_output=True, timeout=6)
        assert bad.returncode == 7 and log.read_text().count("apply") == 5 and not marker.exists()
        print("Wrong signature rejected")
    finally:
        print(log.read_text())
        run("launchctl", "bootout", job)
        assert sp.run(["launchctl", "print", job], capture_output=True).returncode != 0


if __name__ == "__main__":
    if os.getuid() == 0 or not __debug__:
        raise SystemExit("Run as an ordinary logged-in user, with assertions enabled.")
    with tempfile.TemporaryDirectory(prefix="nuomi-qa-") as folder:
        verify(Path(folder))
