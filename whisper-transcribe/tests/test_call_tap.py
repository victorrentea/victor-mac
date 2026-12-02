"""The Zoom/Teams tap as whisper's call channel (2026-12-02).

Victor Mac owns the process tap and streams float32 mono 16 kHz over a Unix
socket; whisper reads it with the same chunking as a microphone. With a tap the
echo rule turns around: the call line is the clean copy, the mic's is the leak.
"""
import queue
import shutil
import socket
import tempfile
import threading
import time
from pathlib import Path

import numpy as np

import whisper_runner as wr


class _Verdict:
    def __init__(self, label, score, reason="because"):
        self.label, self.score, self.reason = label, score, reason


def _lines(tmp_path):
    files = list(tmp_path.glob("*-transcription.txt"))
    text = files[0].read_text(encoding="utf-8") if files else ""
    return [l for l in text.splitlines() if l.strip()]


def _tap_runner(tmp_path):
    r = wr.WhisperTranscriptionRunner(tmp_path)
    r._call_tap = True
    return r


class TestTheSocketChannel:
    def test_samples_from_the_socket_become_a_chunk_on_the_queue(self, monkeypatch):
        # sun_path is capped at ~104 bytes: pytest's tmp_path is too long for it.
        d = Path(tempfile.mkdtemp(prefix="ct", dir="/tmp"))
        path = d / "s.sock"
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(str(path))
        server.listen(1)
        speech = (0.2 * np.sin(np.arange(wr._SAMPLE_RATE * 13) / 5)).astype(np.float32)

        def serve():
            conn, _ = server.accept()
            raw = speech.tobytes()
            try:
                for i in range(0, len(raw), 7_777):  # odd sizes: frames straddle reads
                    conn.sendall(raw[i : i + 7_777])
                time.sleep(1.0)
            except OSError:
                pass  # the reader may already have stopped
            finally:
                conn.close()

        threading.Thread(target=serve, daemon=True).start()
        q = queue.Queue()
        ch = wr._SocketChannelCapture(path, wr._AUD_SPEAKER, q)
        ch.start()
        try:
            label, chunk, tag = q.get(timeout=10)
        finally:
            ch.stop()
            server.close()
            shutil.rmtree(d, ignore_errors=True)
        assert label == wr._AUD_SPEAKER
        assert len(chunk) == int(wr._SAMPLE_RATE * wr._CHUNK_SEC)
        assert np.allclose(chunk[:1000], speech[:1000])

    def test_an_absent_socket_is_not_a_stall(self, tmp_path):
        ch = wr._SocketChannelCapture(tmp_path / "none.sock", wr._AUD_SPEAKER, queue.Queue())
        ch._last_block_at = time.monotonic() - 1000
        ch.start()
        try:
            time.sleep(0.3)
            assert time.monotonic() - ch._last_block_at < 5
        finally:
            ch.stop()


class TestTheEchoRuleWithATap:
    def test_a_call_line_is_audience_and_the_mic_echo_of_it_is_dropped(self, tmp_path):
        r = _tap_runner(tmp_path)
        r._on_segment(wr._AUD_SPEAKER, "en", "we use spec driven development here", "", _Verdict(None, 0.0))
        r._on_segment(wr._ME_SPEAKER, "en", "we use spec driven development hear", "🎙️", _Verdict("Audience", 0.05))
        lines = _lines(tmp_path)
        assert len(lines) == 1 and lines[0].endswith("] 👥 we use spec driven development here")

    def test_victors_own_short_answer_is_never_taken_for_an_echo(self, tmp_path):
        r = _tap_runner(tmp_path)
        r._on_segment(wr._AUD_SPEAKER, "ro", "da", "", _Verdict(None, 0.0))
        r._on_segment(wr._ME_SPEAKER, "ro", "da", "🎙️", _Verdict("Victor", 0.8))
        assert len(_lines(tmp_path)) == 2

    def test_a_call_line_repeating_victor_is_kept_because_the_tap_never_hears_him(self, tmp_path):
        r = _tap_runner(tmp_path)
        r._on_segment(wr._ME_SPEAKER, "ro", "hai să vedem codul acum", "🎙️", _Verdict("Victor", 0.8))
        r._on_segment(wr._AUD_SPEAKER, "ro", "hai să vedem codul acum", "", _Verdict(None, 0.0))
        assert len(_lines(tmp_path)) == 2

    def test_an_old_call_line_no_longer_matches(self, tmp_path):
        r = _tap_runner(tmp_path)
        r._on_segment(wr._AUD_SPEAKER, "en", "we use spec driven development here", "", _Verdict(None, 0.0))
        r._recent_call = [(t - 20, x) for t, x in r._recent_call]
        r._on_segment(wr._ME_SPEAKER, "en", "we use spec driven development here", "🎙️", _Verdict("Victor", 0.8))
        assert len(_lines(tmp_path)) == 2

    def test_without_a_tap_the_old_rule_still_holds(self, tmp_path):
        r = wr.WhisperTranscriptionRunner(tmp_path)
        r._on_segment(wr._ME_SPEAKER, "ro", "hai să vedem codul acum", "🎙️", _Verdict("Victor", 0.8))
        r._on_segment(wr._AUD_SPEAKER, "ro", "hai să vedem codul acum", "", _Verdict(None, 0.0))
        assert len(_lines(tmp_path)) == 1
