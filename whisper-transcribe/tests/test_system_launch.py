"""End to end through launchd, with a stand-in for the runner and its own label."""
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, "whisper-transcribe")

HERE = os.path.dirname(os.path.abspath(__file__))
LAUNCH = os.path.join(HERE, "..", "system_launch.py")
CHILD = """
import os, signal, sys, time
print("ăîș env=" + os.environ["PROBE"], "pid", os.getpid(), flush=True)
signal.signal(signal.SIGUSR1, lambda *_: print("usr1", flush=True))
signal.signal(signal.SIGTERM, lambda *_: os._exit(7))
if sys.argv[1:] == ["quit"]: print("last line"); sys.exit(3)
while True: time.sleep(0.1)
"""
BOOT = "import sys; sys.path.insert(0, {d!r}); import system_launch as s; s.LABEL = 'ro.victorrentea.whisper.test.{n}'; {x}; s.main()"


class SystemLaunchTests(unittest.TestCase):
    def setUp(self):
        self.child = tempfile.NamedTemporaryFile("w", suffix=".py")
        self.child.write(CHILD)
        self.child.flush()

    def start(self, *args, extra="pass"):
        code = BOOT.format(d=os.path.dirname(LAUNCH), n=os.getpid(), x=extra)
        p = subprocess.Popen([sys.executable, "-u", "-c", code, self.child.name, *args],
                             stdout=subprocess.PIPE, text=True, env={**os.environ, "PROBE": "a b'\"c"})
        self.addCleanup(p.stdout.close)
        self.addCleanup(lambda: p.poll() is None and p.kill())
        return p

    def test_output_env_and_exit_status_come_through(self):
        p = self.start("quit")
        out, _ = p.communicate(timeout=20)
        self.assertIn("ăîș env=a b'\"c", out)
        self.assertIn("last line", out)
        self.assertEqual(p.returncode, 3)

    def test_signals_are_forwarded(self):
        p = self.start()
        p.stdout.readline()
        p.send_signal(signal.SIGUSR1)
        self.assertEqual(p.stdout.readline().strip(), "usr1")
        p.send_signal(signal.SIGTERM)
        self.assertEqual(p.wait(timeout=10), 7)

    def test_runs_directly_when_launchd_refuses(self):
        p = self.start("quit", extra="s._bootstrap = lambda *_: False")
        out, _ = p.communicate(timeout=20)
        self.assertIn("running directly", out)
        self.assertIn("last line", out)
        self.assertEqual(p.returncode, 3)

    def test_runner_notices_a_killed_launcher(self):
        import whisper_runner as wr
        gone = subprocess.Popen(["/usr/bin/true"])
        gone.wait()
        self.assertTrue(wr._parent_gone(gone.pid, True))
        self.assertFalse(wr._parent_gone(os.getpid(), True))
        self.assertFalse(wr._parent_gone(os.getppid(), False))


if __name__ == "__main__":
    sys.path.insert(0, os.path.join(HERE, ".."))
    unittest.main()
