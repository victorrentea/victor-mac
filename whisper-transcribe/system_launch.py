"""Run whisper_runner.py so that macOS 27 draws no orange microphone pill for it.

Control Center draws the pill for the app it holds *responsible* for the
microphone, and responsibility is inherited from whoever spawned the process.
When launchd starts an Apple tool that stays alive above the recorder, the use
is filed under "System" (`mic:System` in Control Center's log) and no pill is
asked for. The orange dot beside the clock stays. The idea is Unpill's
(github.com/FirasAleem/unpill); measured here on 27.3.1, 2026-12-29:

  app -> python                          mic:<the app>   pill
  app -> /bin/sh (disclaimed) -> python  mic:<the app>   pill
  launchd -> /bin/sh -> python           mic:System      no pill

So this script stays the app's child and stands in for the runner: it copies the
runner's output to its own stdout, forwards SIGTERM / SIGINT / SIGUSR1, and
leaves with the runner's exit status. If launchd refuses the job it becomes the
runner itself: a pill is better than no transcript.

Usage: system_launch.py <whisper_runner.py>
"""

from __future__ import annotations

import os
import plistlib
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time

LABEL = "ro.victorrentea.whisper"
# /bin/sh has to stay above the runner, hence the background job and the `wait`.
# The status is written aside and renamed, so it is never read half-written.
_SHELL = (
    'd="$1"; shift; exec >"$d/out" 2>&1; "$@" & p=$!; '
    'echo $p >"$d/pid.tmp"; mv "$d/pid.tmp" "$d/pid"; wait $p; '
    'echo $? >"$d/status.tmp"; mv "$d/status.tmp" "$d/status"'
)
_START_TIMEOUT = 10.0


def job(run_dir: str, command: list[str], env: dict[str, str]) -> dict:
    return {
        "Label": LABEL,
        "ProgramArguments": ["/bin/sh", "-c", _SHELL, "sh", run_dir, *command],
        "EnvironmentVariables": env,
        "WorkingDirectory": os.getcwd(),
        "RunAtLoad": True,
        "ProcessType": "Interactive",
    }


def _launchctl(*args: str) -> int:
    return subprocess.run(
        ["/bin/launchctl", *args], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    ).returncode


def _read_int(path: str) -> int | None:
    try:
        with open(path) as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return None


def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def _bootstrap(plist: str, domain: str) -> bool:
    """Replace a job left by an earlier run. launchd refuses the new one until it
    has let go of the old, so this retries for 3 s."""
    _launchctl("bootout", f"{domain}/{LABEL}")
    for _ in range(12):
        if _launchctl("bootstrap", domain, plist) == 0:
            return True
        time.sleep(0.25)
    return False


def run(command: list[str]) -> int | None:
    """The runner's exit status, or None when launchd never started it."""
    domain = f"gui/{os.getuid()}"
    run_dir = tempfile.mkdtemp(prefix="victor-whisper-")  # 0700: the plist holds our env
    pid_file, status_file = os.path.join(run_dir, "pid"), os.path.join(run_dir, "status")
    fifo = os.path.join(run_dir, "out")
    os.mkfifo(fifo, 0o600)
    # O_RDWR: never blocks waiting for the other end, and never reports EOF.
    out = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)

    state: dict = {"pid": None, "pending": []}

    def forward(signum, _frame):
        if state["pid"] is None:
            state["pending"].append(signum)
            return
        try:
            os.kill(state["pid"], signum)
        except ProcessLookupError:
            pass

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGUSR1):
        signal.signal(sig, forward)

    def pump(timeout: float) -> bool:
        if not select.select([out], [], [], timeout)[0]:
            return False
        try:
            data = os.read(out, 65536)
        except BlockingIOError:
            return False
        while data:
            data = data[os.write(1, data):]
        return True

    try:
        env = dict(os.environ)
        # The runner's parent is /bin/sh now, so it watches this pid instead.
        env["WHISPER_PARENT_PID"] = str(os.getpid())
        env["WHISPER_PARENT_DETACHED"] = "1"
        plist = os.path.join(run_dir, "job.plist")
        with open(plist, "wb") as f:
            plistlib.dump(job(run_dir, command, env), f)
        started = _bootstrap(plist, domain)
        os.unlink(plist)
        if not started:
            return None

        deadline = time.monotonic() + _START_TIMEOUT
        while state["pid"] is None:
            state["pid"] = _read_int(pid_file)
            if state["pid"] is None:
                if time.monotonic() > deadline:
                    return None
                time.sleep(0.05)
        for signum in state["pending"]:
            forward(signum, None)

        gone_since = None
        while True:
            pump(0.5)
            status = _read_int(status_file)
            if status is None and not _alive(state["pid"]):
                # /bin/sh was killed too, so nobody will write a status.
                gone_since = gone_since or time.monotonic()
                if time.monotonic() - gone_since > 2:
                    status = 137
            if status is not None:
                while pump(0):
                    pass
                return status
    finally:
        # Also clears a job that never reported its pid, so the fallback below
        # cannot end up as a second runner on the same microphone.
        _launchctl("bootout", f"{domain}/{LABEL}")
        os.close(out)
        shutil.rmtree(run_dir, ignore_errors=True)


def main() -> None:
    command = [sys.executable, "-u", *sys.argv[1:]]
    try:
        status = run(command)
    except BrokenPipeError:  # the app is gone; the runner notices on its own
        os._exit(0)
    if status is None:
        print("[launcher    ] launchd refused the job — running directly, macOS will show the mic pill", flush=True)
        for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGUSR1):
            signal.signal(sig, signal.SIG_DFL)
        os.environ["WHISPER_PARENT_PID"] = str(os.getppid())
        os.execv(sys.executable, command)
    sys.exit(status)


if __name__ == "__main__":
    main()
