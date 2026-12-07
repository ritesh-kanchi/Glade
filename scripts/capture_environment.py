#!/usr/bin/env python3
"""Record the machine, OS, toolchain and source revision a results run used.

Usage: python3 scripts/capture_environment.py <output.json>

Every reported number in a results folder is tied to this file. It holds only
hardware and software facts (no user name, host name, or paths).
"""
import json
import platform
import subprocess
import sys
from datetime import datetime, timezone


def run(*cmd: str) -> str:
    try:
        return subprocess.run(cmd, capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def sysctl(name: str) -> str:
    return run("sysctl", "-n", name)


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    xcode = run("xcodebuild", "-version").splitlines()
    swift = run("swift", "--version").splitlines()
    power = run("pmset", "-g", "batt")
    pmset = run("pmset", "-g")
    low_power = next((l.split()[-1] for l in pmset.splitlines() if "lowpowermode" in l), "")
    env = {
        "capturedAt": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "hardware": {
            "model": sysctl("hw.model"),
            "chip": sysctl("machdep.cpu.brand_string"),
            "cpuCores": int(sysctl("hw.ncpu") or 0),
            "performanceCores": int(sysctl("hw.perflevel0.physicalcpu") or 0),
            "efficiencyCores": int(sysctl("hw.perflevel1.physicalcpu") or 0),
            "memoryGB": round(int(sysctl("hw.memsize") or 0) / 2**30),
            "powerSource": "AC" if "AC Power" in power else ("battery" if "Battery Power" in power else "unknown"),
            "lowPowerMode": low_power == "1",
        },
        "software": {
            "os": f"macOS {run('sw_vers', '-productVersion')} ({run('sw_vers', '-buildVersion')})",
            "xcode": " ".join(xcode),
            "swift": swift[0] if swift else "",
            "python": platform.python_version(),
            "matplotlib": run(sys.executable, "-c", "import matplotlib; print(matplotlib.__version__)"),
        },
        "source": {
            "commit": run("git", "rev-parse", "HEAD"),
            "dirty": bool(run("git", "status", "--porcelain", "--untracked-files=no")),
        },
    }
    with open(sys.argv[1], "w") as f:
        json.dump(env, f, indent=2)
        f.write("\n")


if __name__ == "__main__":
    main()
