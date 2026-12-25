"""🔋 Record on battery, transcribe on AC.

On battery whisper runs in **capture-only** mode (`WHISPER_CAPTURE_ONLY=1`): the
microphones stay open, the 1.8 GB model is never loaded, and each channel's audio
goes to disk. When the charger is back, the full whisper process transcribes that
backlog and slots the lines into the day's transcript **at the minute they were
spoken**, then deletes the audio.

Why not simply keep transcribing on battery: the meeting that started this
(2026-11-03) was missed because whisper stops entirely off AC. Capturing costs an
audio callback and ~32 KB/s of disk per channel; transcribing costs the GPU on
every sentence. The text is only late, never lost.

Three pieces, all here so the runner only wires them:

* `SessionRecorder` — one channel's audio, a file per *continuous* stretch.
* `segment_offline` + `merge_into_transcript` — pure, tested functions.
* `BacklogTranscriber` — the AC-side thread that drains `battery-audio/`.
"""
from __future__ import annotations

import json
import os
import queue
import re
import threading
import time
from collections import deque
from dataclasses import dataclass
from datetime import datetime
from difflib import SequenceMatcher
from pathlib import Path

import numpy as np

from speaker_id import looks_like_noise

SAMPLE_RATE = 16000
DIR_NAME = "battery-audio"
SUFFIX = ".s16le16k.pcm"
# A jump in the callback clock larger than this starts a new file. Inside one
# file a sample's time is `start + offset / rate`; across a gap (a device reopen,
# a sleep, a stall) that arithmetic would drift, so the gap ends the file.
GAP_SEC = 2.0
_STAMP_RE = re.compile(r"^\[(\d{2}):(\d{2})\]")
MARKER = "--- 🔋 from battery audio ---"


# ── Capture side ─────────────────────────────────────────────────────────────
class VoiceSentinel:
    """👂 After `Stop ❌` on battery: is somebody talking around the Mac?

    Pure loudness, no words. A block counts as voiced when its RMS clears
    **both** the live gate's own threshold (the one that decides what gets
    transcribed) **and** twice the room's noise floor — the 20th percentile of
    the last `window_sec` of blocks. A plane, a train or a fan is loud but
    *steady*: it lifts the floor with it, so it never clears ×2 of itself.
    Speech is syllables and pauses: the pauses keep the floor down and the
    syllables stand above it.

    It trips once at least `need_sec` of voiced blocks fall inside the last
    `window_sec` — 30 s out of 2 min by default, so a cough, a door or one
    sentence to a colleague does not resume anything, a meeting does.

    Victor, 2026-11-24, after a `Stop ❌` pressed at 12:40 cost the whole
    12:30–13:30 meeting: *"dacă auzi vorbă în jurul tău … să nu ratăm cazul
    când intră într-o ședință pe neașteptate după ce am dat dismiss"*; and on
    the plane case: *"zgomotul de fond … declanșează înregistrarea vocilor care
    nu sunt voce"*.
    """

    FLOOR_PERCENTILE = 20
    FLOOR_FACTOR = 2.0          # ≈ +6 dB over the floor
    FLOOR_MIN_BLOCKS = 100      # 10 s of history before the floor is trusted

    def __init__(self, need_sec: float = 30.0, window_sec: float = 120.0):
        self.need_sec = need_sec
        self.window_sec = window_sec
        self._voiced: deque[tuple[float, float]] = deque()  # (at, seconds)
        self._total = 0.0
        self._levels: deque[tuple[float, float]] = deque()  # (at, rms)
        self.floor = 0.0

    def is_voiced(self, rms: float, threshold: float) -> bool:
        return rms >= threshold and rms >= self.floor * self.FLOOR_FACTOR

    def feed(self, at: float, seconds: float, rms: float, threshold: float) -> bool:
        self._levels.append((at, rms))
        while self._levels and self._levels[0][0] <= at - self.window_sec:
            self._levels.popleft()
        if len(self._levels) >= self.FLOOR_MIN_BLOCKS:
            self.floor = float(np.percentile([r for _, r in self._levels], self.FLOOR_PERCENTILE))
        else:
            # No history yet: assume the worst — nothing counts until the floor is known.
            self.floor = float("inf")
        if self.is_voiced(rms, threshold):
            self._voiced.append((at, seconds))
            self._total += seconds
        while self._voiced and self._voiced[0][0] <= at - self.window_sec:
            self._total -= self._voiced.popleft()[1]
        return self._total >= self.need_sec - 1e-6


class SessionRecorder:
    """One channel's battery audio, off the audio thread.

    The realtime discipline — the callback only does a
    non-blocking put, a writer thread owns the disk — with one difference that is
    the whole point: **a file knows when it started**. The name carries the wall
    clock of its first sample, and a sidecar JSON the device and the threshold the
    live gate would have used, so the AC side can cut the audio exactly as the
    live path would have and stamp each line with the minute it was spoken.
    """

    def __init__(self, out_dir: Path, label: str, log=None, queue_blocks: int = 600,
                 listening: bool = False, ring_sec: float = 600.0,
                 sentinel: VoiceSentinel | None = None, on_wake=None):
        """`listening=True` is the 👂 sentinel after `Stop ❌`: nothing reaches
        the disk, the last `ring_sec` stay in memory (int16, ~19 MB per
        channel for 10 min), and `sentinel` listens. When it trips, `on_wake`
        is called once with this channel's label; whoever owns the recorders
        then calls `record()` on every one of them, which writes the ring out
        — the minutes before the trip are kept, stamped as spoken — and goes
        on recording as if `Stop ❌` had never been pressed."""
        self._dir = out_dir
        self._label = re.sub(r"[^A-Za-z0-9]+", "-", label).strip("-") or "channel"
        self._log = log
        self._q: queue.Queue = queue.Queue(maxsize=queue_blocks)
        self._running = True
        self._fh = None
        self._path: Path | None = None
        self._start: float | None = None
        self._samples = 0
        self._device: str | None = None
        self.dropped = 0
        self._listening = listening
        self._record = threading.Event()
        self._ring: deque = deque(maxlen=max(1, int(ring_sec * 10)))  # 100 ms blocks
        self._sentinel = sentinel if sentinel is not None else VoiceSentinel()
        self._on_wake = on_wake
        self._woke = False
        self._thread = threading.Thread(
            target=self._supervised, daemon=True, name=f"batt-{self._label}"
        )
        self._thread.start()

    # Called from PortAudio's realtime callback: must not block, must not raise.
    def write(self, block: np.ndarray, device: str, threshold: float, at: float | None = None):
        try:
            self._q.put_nowait((time.time() if at is None else at, block.copy(), device, threshold))
        except BaseException:  # noqa: BLE001 — deliberately everything: nothing may escape into PortAudio
            self.dropped += 1

    def _say(self, level: str, msg: str):
        if self._log is not None:
            getattr(self._log, level)("transcript", msg)

    def _supervised(self):
        while self._running:
            try:
                self._loop()
                return
            except BaseException as exc:  # noqa: BLE001
                self._say("error", f"🔋 battery recorder crashed, restarting: {exc!r}")
                time.sleep(1)

    @property
    def listening(self) -> bool:
        return self._listening

    def record(self):
        """Leave the sentinel: the ring goes to disk, then everything after it.
        Safe from any thread; the writer thread does the flush."""
        self._record.set()

    def _loop(self):
        while self._running or not self._q.empty():
            if self._listening and self._record.is_set():
                self._flush_ring()
            try:
                at, block, device, threshold = self._q.get(timeout=0.5)
            except queue.Empty:
                continue
            if self._listening:
                self._listen(at, block, device, threshold)
            else:
                self._append(at, block, device, threshold)
        # A wake right before a stop still owes the disk its ring. Without a
        # wake the ring is simply dropped: nobody spoke, nothing to keep.
        if self._listening and self._record.is_set():
            self._flush_ring()

    def _listen(self, at: float, block: np.ndarray, device: str, threshold: float):
        self._ring.append((at, _to_int16(block), device, threshold))
        rms = float(np.sqrt(np.mean(block**2))) if len(block) else 0.0
        tripped = self._sentinel.feed(at, len(block) / SAMPLE_RATE, rms, threshold)
        if tripped and not self._woke:
            self._woke = True
            self._say("info", f"👂 {self._label}: voice for {self._sentinel.need_sec:.0f}s "
                              f"in {self._sentinel.window_sec:.0f}s — recording again")
            if self._on_wake is not None:
                try:
                    self._on_wake(self._label)
                except Exception as exc:  # noqa: BLE001
                    self._say("error", f"👂 wake callback failed: {exc!r}")

    def _flush_ring(self):
        kept = len(self._ring)
        while self._ring:
            at, pcm, device, threshold = self._ring.popleft()
            self._append(at, pcm, device, threshold)
        self._listening = False
        self._say("info", f"👂 {self._label}: {kept / 10:.0f}s kept from before the wake")

    def _append(self, at: float, block: np.ndarray, device: str, threshold: float):
        # `at` is when the callback ran, i.e. when the block *ended*.
        block_start = at - len(block) / SAMPLE_RATE
        expected = None if self._start is None else self._start + self._samples / SAMPLE_RATE
        if (
            self._fh is None
            or device != self._device
            or abs(block_start - expected) > GAP_SEC
        ):
            self._open(block_start, device, threshold)
        pcm = block if block.dtype == np.int16 else _to_int16(block)
        self._fh.write(pcm.tobytes())
        self._fh.flush()
        self._samples += len(block)

    def _open(self, start: float, device: str, threshold: float):
        self._close()
        self._dir.mkdir(parents=True, exist_ok=True)
        stamp = datetime.fromtimestamp(start).strftime("%Y-%m-%dT%H-%M-%S.%f")[:23]
        self._path = self._dir / f"{stamp}-{self._label}{SUFFIX}"
        meta = {"start": start, "label": self._label, "device": device, "threshold": threshold}
        # Sidecar first: a PCM without one would be unreadable, a sidecar
        # without a PCM is just skipped.
        self._path.with_suffix(".json").write_text(json.dumps(meta), encoding="utf-8")
        self._fh = open(self._path, "ab")
        self._start, self._samples, self._device = start, 0, device
        self._say("info", f"🔋 recording on battery → {self._path.name} ({device!r})")

    def _close(self):
        if self._fh is not None:
            try:
                self._fh.close()
            except Exception:  # noqa: BLE001
                pass
            self._fh = None

    def stop(self, timeout: float = 2.0):
        self._running = False
        self._thread.join(timeout)
        self._close()


def _to_int16(block: np.ndarray) -> np.ndarray:
    return (np.clip(block, -1.0, 1.0) * 32767).astype(np.int16)


# ── Pure helpers ─────────────────────────────────────────────────────────────
def segment_offline(
    samples: np.ndarray,
    threshold: float,
    *,
    rate: int = SAMPLE_RATE,
    chunk_sec: float = 12.0,
    overlap_sec: float = 2.0,
    silence_flush_sec: float = 0.6,
    min_flush_sec: float = 1.5,
    block_sec: float = 0.1,
) -> list[tuple[int, np.ndarray]]:
    """Cut a recording the way `_ChannelCapture._cb` cuts live audio.

    Same two exits — the 12 s clock (keeping a 2 s overlap) and a pause after
    enough new speech — and the same RMS gate on what is sent, so a backlog
    reads like the live transcript would have. Returns `(start_sample, audio)`.
    """
    block = max(1, int(rate * block_sec))
    chunk = int(rate * chunk_sec)
    overlap = int(rate * overlap_sec)
    out: list[tuple[int, np.ndarray]] = []

    def emit(start: int, audio: np.ndarray):
        if len(audio) and float(np.sqrt(np.mean(audio**2))) >= threshold:
            out.append((start, audio))

    buf_start = 0  # sample index of buf[0]
    buf_len = 0
    carried = 0
    silent_blocks = 0
    pos = 0
    n = len(samples)
    while pos < n:
        b = samples[pos : pos + block]
        pos += len(b)
        buf_len += len(b)
        while buf_len >= chunk:
            emit(buf_start, samples[buf_start : buf_start + chunk])
            buf_start += chunk - overlap
            buf_len -= chunk - overlap
            carried = overlap
        rms = float(np.sqrt(np.mean(b**2))) if len(b) else 0.0
        silent_blocks = silent_blocks + 1 if rms < threshold else 0
        speech = buf_len - carried - silent_blocks * block
        if silent_blocks * block_sec >= silence_flush_sec and speech >= int(rate * min_flush_sec):
            s = buf_start + carried
            emit(s, samples[s : buf_start + buf_len])
            buf_start += buf_len
            buf_len = 0
            carried = 0
            silent_blocks = 0
    # The end of a file is a pause by definition: flush what is left of it.
    tail = buf_start + carried
    if n - tail >= int(rate * min_flush_sec * 0.5):
        emit(tail, samples[tail:n])
    return out


def _minute(line: str) -> int | None:
    m = _STAMP_RE.match(line)
    return int(m.group(1)) * 60 + int(m.group(2)) if m else None


def merge_into_transcript(existing: list[str], new: list[str], marker: str = MARKER) -> list[str]:
    """Slot stamped `new` lines among `existing` ones, in minute order.

    A new line goes before the first existing stamped line of a *later* minute;
    at the same minute the existing line stays first. Unstamped lines (device
    markers) never move. Each run of inserted lines opens with `marker`, so a
    reader can tell text written live from text recovered later.
    """
    pending = sorted(((_minute(l) or 0, i, l) for i, l in enumerate(new)))
    out: list[str] = []
    in_run = False
    k = 0
    for line in existing:
        m = _minute(line)
        if m is not None:
            while k < len(pending) and pending[k][0] < m:
                if not in_run:
                    out.append(marker)
                    in_run = True
                out.append(pending[k][2])
                k += 1
        out.append(line)
        in_run = False
    if k < len(pending):
        out.append(marker)
        out.extend(p[2] for p in pending[k:])
    return out


# ── AC side ──────────────────────────────────────────────────────────────────
@dataclass
class _Recording:
    pcm: Path
    meta: dict

    @property
    def start(self) -> float:
        return float(self.meta["start"])

    @property
    def end(self) -> float:
        return self.start + self.pcm.stat().st_size / 2 / SAMPLE_RATE


def pending_recordings(folder: Path, settle_sec: float = 5.0) -> list[_Recording]:
    """Every finished battery recording, oldest first.

    `settle_sec` skips a file written to in the last few seconds — on AC nothing
    should be writing here, but a capture-only process that is still flushing
    on its way out must not have its file read half-done.
    """
    d = folder / DIR_NAME
    if not d.is_dir():
        return []
    now = time.time()
    out = []
    for pcm in d.glob(f"*{SUFFIX}"):
        side = pcm.with_suffix(".json")
        try:
            if now - pcm.stat().st_mtime < settle_sec:
                continue
            meta = json.loads(side.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        out.append(_Recording(pcm, meta))
    return sorted(out, key=lambda r: r.start)


def clusters(recs: list[_Recording]) -> list[list[_Recording]]:
    """Group recordings whose time ranges overlap — the two channels of one
    stretch — so the audience echo of Victor's words can be recognised."""
    groups: list[list[_Recording]] = []
    end = -1.0
    for r in recs:
        if groups and r.start <= end + GAP_SEC:
            groups[-1].append(r)
            end = max(end, r.end)
        else:
            groups.append([r])
            end = r.end
    return groups


def remove(rec: _Recording):
    for p in (rec.pcm, rec.pcm.with_suffix(".json")):
        try:
            p.unlink()
        except FileNotFoundError:
            pass


class BacklogTranscriber:
    """Drain `battery-audio/` on AC, one continuous stretch at a time.

    Runs inside the live whisper process so both share one loaded model, and it
    **always yields to live audio**: it only transcribes while the live queue is
    empty, and the model lock (`_transcribe` takes it) keeps the two from calling
    mlx at once. A stretch is committed all at once — lines into the transcript,
    then the audio deleted — so a whisper killed half-way through simply starts
    that stretch over next time, without duplicating a line.
    """

    def __init__(self, folder: Path, live_queue: queue.Queue, transcribe, write_lines,
                 is_garbage, me_label: str, log, poll_sec: float = 60.0,
                 on_status=None):
        self._folder = folder
        self._live = live_queue
        self._transcribe = transcribe
        self._write_lines = write_lines  # callable(day, [lines]) -> None
        self._is_garbage = is_garbage
        self._me = re.sub(r"[^A-Za-z0-9]+", "-", me_label).strip("-")
        self._log = log
        self._poll = poll_sec
        self._status = on_status or (lambda status: None)  # the 🎙️ menu's 🔋 row

    def start(self):
        threading.Thread(target=self._run, daemon=True, name="battery-backlog").start()

    def _run(self):
        while True:
            try:
                self.drain_once()
            except BaseException as exc:  # noqa: BLE001 — never die quietly
                self._log.error("transcript", f"🔋 backlog crashed: {exc!r}")
                self._status({"state": "failed"})
            time.sleep(self._poll)

    def _wait_for_idle_live(self):
        while self._live.qsize() > 0:
            time.sleep(0.5)

    def drain_once(self) -> int:
        """Transcribe every pending stretch. Returns how many were committed."""
        done = 0
        for group in clusters(pending_recordings(self._folder)):
            self._commit(group)
            done += 1
        return done

    def _commit(self, group: list[_Recording]):
        t0 = time.monotonic()
        items = []  # (abs_time, label, audio)
        for rec in group:
            raw = np.fromfile(rec.pcm, dtype=np.int16).astype(np.float32) / 32767.0
            thr = float(rec.meta.get("threshold", 0.018))
            for start, audio in segment_offline(raw, thr):
                items.append((rec.start + start / SAMPLE_RATE, rec.meta.get("label", ""), audio))
        items.sort(key=lambda x: x[0])
        minutes = sum(r.end - r.start for r in group) / 60
        self._log.info(
            "transcript",
            f"🔋 transcribing battery audio from "
            f"{datetime.fromtimestamp(group[0].start):%H:%M} — {len(group)} file(s), "
            f"{minutes:.1f} min, {len(items)} chunk(s)",
        )
        span = {"from": group[0].start, "to": max(r.end for r in group)}
        by_day: dict[str, list[str]] = {}
        prev: dict[str, str] = {}
        recent_me: list[tuple[float, str]] = []
        for done, (at, label, audio) in enumerate(items):
            self._status({"state": "running", **span, "done": done, "total": len(items)})
            self._wait_for_idle_live()
            result = self._transcribe(audio, initial_prompt=prev.get(label))
            text = (result.get("text") or "").strip()
            if result.get("language") not in ("ro", "en"):
                result = self._transcribe(audio, language="ro", initial_prompt=prev.get(label))
                text = (result.get("text") or "").strip()
            if not text or self._is_garbage(text):
                continue
            prev[label] = text[-200:]
            if label == self._me:
                recent_me.append((at, text))
            elif any(
                abs(at - t) < 15 and SequenceMatcher(None, text.lower(), s.lower()).ratio() > 0.5
                for t, s in recent_me
            ):
                continue  # the room channel's echo of what the mic already wrote
            when = datetime.fromtimestamp(at)
            # The loopback is only ever the other side of a call (Victor always
            # joins through this Mac), so its lines are 👥 here too; noise none.
            glyph = "👥 " if label != self._me and not looks_like_noise(text) else ""
            by_day.setdefault(when.strftime("%Y-%m-%d"), []).append(f"[{when:%H:%M}] {glyph}{text}")
        for day, lines in by_day.items():
            self._write_lines(day, lines)
        for rec in group:
            remove(rec)
        n = sum(len(v) for v in by_day.values())
        self._status({"state": "done", **span, "lines": n})
        self._log.info(
            "transcript",
            f"🔋 battery audio transcribed: {n} line(s) in {time.monotonic() - t0:.0f}s, audio deleted",
        )
