#!/usr/bin/env python3
"""WorkBuddy reply read-aloud daemon (macOS only).

- read-only tail of ~/.workbuddy/projects/*/*.jsonl (WorkBuddy's own session log)
- when an assistant turn has been quiet for QUIET seconds, speak it
- engine: edge-tts (free neural TTS, no API key); falls back to macOS `say`
- interrupted by: stop.signal from the middle-button app, a new user turn, or a click
- code blocks, tables and links are skipped
"""
import fcntl
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time

BASE = os.environ.get(
    "WB_BASE", os.path.expanduser("~/Library/Application Support/WorkBuddyVoice"))
LOG_DIR = os.environ.get("WB_LOG_DIR", os.path.expanduser("~/Library/Logs/WorkBuddyVoice"))
os.makedirs(LOG_DIR, exist_ok=True)

# single instance
_lock_file = open(os.path.join(LOG_DIR, "speaker.lock"), "w")
try:
    fcntl.flock(_lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError:
    sys.exit(0)

sys.stdout = open(os.path.join(LOG_DIR, "speaker.log"), "a", buffering=1)
sys.stderr = sys.stdout

PROJECTS = os.path.expanduser(
    os.environ.get("WB_PROJECTS", "~/.workbuddy/projects"))

VOICE = os.environ.get("WB_VOICE", "zh-CN-XiaoyiNeural")
RATE = os.environ.get("WB_RATE", "+8%")
PITCH = os.environ.get("WB_PITCH", "+0Hz")
FALLBACK_VOICE = os.environ.get("WB_FALLBACK_VOICE", "Tingting")

EDGE_BIN = os.path.join(BASE, "venv", "bin", "edge-tts")
APLAY = "/usr/bin/afplay"
SAY = "/usr/bin/say"

STOP_SIGNAL = os.path.join(BASE, "stop.signal")
MIDDLE_LOG = os.path.join(LOG_DIR, "middle.log")

QUIET = 1.6
MAXLEN = 1600
POLL = 0.4
CHUNK = 130

state = {"player": None, "gen": 0, "stop_mtime": 0.0, "log_pos": 0}


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def kill_speech(reason=""):
    state["gen"] += 1
    p = state["player"]
    if p and p.poll() is None:
        try:
            p.terminate()
        except Exception:
            pass
        log(f"speech interrupted {reason}".strip())


def watch_stop():
    """Stop when the trigger app touches stop.signal (covers afplay, which `killall say` cannot reach)."""
    try:
        m = os.path.getmtime(STOP_SIGNAL)
    except OSError:
        m = 0.0
    if m > state["stop_mtime"]:
        state["stop_mtime"] = m
        kill_speech("by stop.signal")
        return
    # fallback: parse the trigger app's log (older builds only write there)
    try:
        size = os.path.getsize(MIDDLE_LOG)
    except OSError:
        return
    if size < state["log_pos"]:
        state["log_pos"] = size
    if size == state["log_pos"]:
        return
    try:
        with open(MIDDLE_LOG, "rb") as f:
            f.seek(state["log_pos"])
            chunk = f.read(size - state["log_pos"])
            state["log_pos"] = f.tell()
    except OSError:
        return
    if b"middle DOWN" in chunk:
        kill_speech("by middle click")


def strip_md(t: str) -> str:
    t = re.sub(r"```.*?```", "。", t, flags=re.S)
    t = re.sub(r"`([^`]*)`", r"\1", t)
    t = re.sub(r"^\s*\|.*$", "", t, flags=re.M)
    t = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", t)
    t = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", t)
    t = re.sub(r"https?://\S+", "链接", t)
    t = re.sub(r"\*\*([^*]*)\*\*", r"\1", t)
    t = re.sub(r"^\s*[#>\-\*\+\d\.]+\s*", "", t, flags=re.M)
    t = re.sub(r"[\U0001F300-\U0001FAFF\u2600-\u27BF\uFE0F]", "", t)
    t = re.sub(r"[ \t]*\n\s*", "。", t)
    t = re.sub(r"[。，、]{2,}", "。", t)
    t = re.sub(r"\s{2,}", " ", t)
    return t.strip()


def split_chunks(text: str):
    parts = re.split(r"(?<=[。！？；!?;])", text)
    out, buf = [], ""
    for p in parts:
        p = p.strip()
        if not p:
            continue
        if len(buf) + len(p) <= CHUNK:
            buf += p
        else:
            if buf:
                out.append(buf)
            while len(p) > CHUNK:
                out.append(p[:CHUNK])
                p = p[CHUNK:]
            buf = p
    if buf:
        out.append(buf)
    return out or [text]


def synth_edge(text: str, out_path: str) -> bool:
    try:
        r = subprocess.run(
            [EDGE_BIN, "--voice", VOICE, "--rate", RATE, "--pitch", PITCH,
             "--text", text, "--write-media", out_path],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=25,
        )
        return r.returncode == 0 and os.path.exists(out_path) and os.path.getsize(out_path) > 800
    except Exception as e:
        log(f"edge synth error: {e}")
        return False


def wait_player(p, gen: int) -> int:
    """Block until playback ends, while still honouring stop signals."""
    while True:
        rc = p.poll()
        if rc is not None:
            return rc
        watch_stop()
        if gen != state["gen"] and p.poll() is None:
            try:
                p.terminate()
            except Exception:
                pass
        time.sleep(0.1)


def say_fallback(text: str, gen: int):
    if gen != state["gen"]:
        return
    p = subprocess.Popen([SAY, "-v", FALLBACK_VOICE, text],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    state["player"] = p
    wait_player(p, gen)


def speak(text: str):
    text = strip_md(text)
    if len(text) < 2:
        return
    if len(text) > MAXLEN:
        text = text[:MAXLEN] + "。以上是这次回复的前半部分。"
    kill_speech("by new reply")
    gen = state["gen"]

    chunks = split_chunks(text)
    log(f"SPEAK ({len(text)} chars / {len(chunks)} chunks, voice={VOICE}): {text[:34]}...")

    tmpdir = tempfile.mkdtemp(prefix="wbt_")
    queue, lock = [], threading.Lock()
    done = threading.Event()

    def producer():
        try:
            for idx, ch in enumerate(chunks):
                if gen != state["gen"]:
                    break
                path = os.path.join(tmpdir, f"{idx:03d}.mp3")
                ok = synth_edge(ch, path)
                with lock:
                    queue.append((path if ok else None, ch))
        finally:
            done.set()

    threading.Thread(target=producer, daemon=True).start()

    played = 0
    while True:
        if gen != state["gen"]:
            break
        item = None
        with lock:
            if queue:
                item = queue.pop(0)
        if item is None:
            if done.is_set():
                break
            time.sleep(0.08)
            continue
        path, ch = item
        if gen != state["gen"]:
            break
        if path is None:
            if played == 0:
                log("edge unavailable -> fallback to say")
            say_fallback(ch, gen)
        else:
            p = subprocess.Popen([APLAY, path], stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL)
            state["player"] = p
            rc = wait_player(p, gen)
            if rc != 0:
                log(f"playback aborted (rc={rc}), skip remaining {len(chunks) - played - 1} chunks")
                kill_speech("abort queue")
                break
        played += 1

    shutil.rmtree(tmpdir, ignore_errors=True)


def newest_jsonl():
    files = glob.glob(os.path.join(PROJECTS, "*", "*.jsonl"))
    return max(files, key=os.path.getmtime) if files else None


class Session:
    def __init__(self, path):
        self.path = path
        self.pos = os.path.getsize(path)
        self.buf = b""
        self.pending = []
        self.last_text_at = 0.0

    def read_new(self):
        try:
            size = os.path.getsize(self.path)
        except OSError:
            return []
        if size < self.pos:
            self.pos = 0
        if size == self.pos:
            return []
        with open(self.path, "rb") as f:
            f.seek(self.pos)
            chunk = f.read(size - self.pos)
            self.pos = f.tell()
        self.buf += chunk
        *lines, self.buf = self.buf.split(b"\n")
        out = []
        for raw in lines:
            raw = raw.strip()
            if not raw:
                continue
            try:
                out.append(json.loads(raw.decode("utf-8", "ignore")))
            except Exception:
                continue
        return out

    def handle(self, row):
        if row.get("type") != "message":
            return
        role = row.get("role")
        content = row.get("content") or []
        if role == "user":
            joined = " ".join(c.get("text", "") for c in content if isinstance(c, dict))
            if "<user_query>" in joined:
                self.pending.clear()
                self.last_text_at = 0.0
                kill_speech("by user turn")
        elif role == "assistant":
            for c in content:
                if isinstance(c, dict) and c.get("type") in ("output_text", "text"):
                    txt = (c.get("text") or "").strip()
                    if txt:
                        self.pending.append(txt)
                        self.last_text_at = time.time()

    def maybe_speak(self):
        if not self.pending or not self.last_text_at:
            return
        if time.time() - self.last_text_at >= QUIET:
            speak("\n".join(self.pending))
            self.pending.clear()
            self.last_text_at = 0.0


def main():
    engine = "edge" if os.path.exists(EDGE_BIN) else "say"
    try:
        state["stop_mtime"] = os.path.getmtime(STOP_SIGNAL)
    except OSError:
        state["stop_mtime"] = 0.0
    try:
        state["log_pos"] = os.path.getsize(MIDDLE_LOG)
    except OSError:
        state["log_pos"] = 0
    log(f"voice speaker ready (engine={engine}, voice={VOICE}, quiet={QUIET}s)")
    sess = None
    while True:
        watch_stop()
        target = newest_jsonl()
        if target and (sess is None or sess.path != target):
            sess = Session(target)
            log(f"following {os.path.basename(target)}")
        if sess:
            for row in sess.read_new():
                sess.handle(row)
            sess.maybe_speak()
        time.sleep(POLL)


if __name__ == "__main__":
    main()
