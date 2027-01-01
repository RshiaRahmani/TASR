#!/usr/bin/env python3
"""Persistent streaming STT helper for Mimiky macOS app.

Communicates over stdin/stdout using line-delimited JSON (UTF-8).
Automatically detects the spoken language across all downloaded TinyASR packs
and supports zero-delay live streaming translation.
"""

from __future__ import annotations

import base64
import http.client
import json
import re
import sys
import threading
import traceback
import urllib.parse
from collections import OrderedDict
from typing import Any

from tinyasr import Commit, Language, Model, Partial, StreamLimitError
from tinyasr import _models as _tinyasr_models

MAX_CHUNK_BYTES = 32000  # 1 second of 16 kHz mono Int16 LE PCM
DETECT_MIN_BYTES = 32000 * 2  # ~2.0 s of 16 kHz mono Int16 LE PCM
DETECT_MAX_BYTES = 32000 * 4  # cap replay buffer at ~4.0 s
MAX_CACHED_MODELS = 6

_emit_lock = threading.Lock()
_tls_local = threading.local()

# Expected Unicode script groups per language code
_SCRIPT_BY_LANG: dict[str, str] = {
    "fa": "arabic", "ar": "arabic", "ur": "arabic", "ku": "arabic",
    "he": "hebrew",
    "ru": "cyrillic", "uk": "cyrillic", "be": "cyrillic", "bg": "cyrillic",
    "sr": "cyrillic", "mk": "cyrillic", "kk": "cyrillic", "ky": "cyrillic",
    "tt": "cyrillic", "ba": "cyrillic", "mn": "cyrillic", "tg": "cyrillic",
    "zh": "cjk", "yue": "cjk", "ja": "cjk", "ko": "hangul",
    "el": "greek", "hy": "armenian", "ka": "georgian",
    "hi": "devanagari", "mr": "devanagari", "bn": "bengali", "gu": "gujarati",
    "pa": "gurmukhi", "ta": "tamil", "te": "telugu", "kn": "kannada",
    "ml": "malayalam", "th": "thai", "lo": "lao", "km": "khmer", "my": "myanmar",
    "am": "ethiopic",
}


def emit(payload: dict[str, Any]) -> None:
    line = json.dumps(payload, ensure_ascii=False) + "\n"
    with _emit_lock:
        sys.stdout.write(line)
        sys.stdout.flush()


def _model_cache_path(model_id: str) -> Any:
    meta = _tinyasr_models.ASSETS.get(model_id)
    if not meta:
        return None
    sha = meta.get("sha256")
    if not sha:
        return None
    return _tinyasr_models.user_cache_path("tinyasr") / f"{sha}.gz"


def list_downloaded_ids() -> list[str]:
    result: list[str] = []
    for model_id in sorted(_tinyasr_models.MODEL_IDS):
        cache_file = _model_cache_path(model_id)
        if cache_file and cache_file.exists():
            result.append(model_id)
    return result


def list_available_models(active_model: str | None) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    for model_id in sorted(_tinyasr_models.MODEL_IDS):
        meta = _tinyasr_models.ASSETS.get(model_id, {})
        cache_file = _model_cache_path(model_id)
        downloaded = bool(cache_file and cache_file.exists())
        size_bytes = int(meta.get("size", 0))
        items.append(
            {
                "id": model_id,
                "format": str(meta.get("format", "")),
                "size_mb": round(size_bytes / (1024 * 1024), 1) if size_bytes else 0.0,
                "downloaded": downloaded,
                "active": model_id == active_model,
            }
        )
    return items


def _deduplicate_candidates(downloaded: list[str], current: str | None) -> list[str]:
    """Skip single-language packs when a broader downloaded pack already covers them."""
    lang_sets = {mid: set(mid.split("-")) for mid in downloaded}
    kept: list[str] = []
    for mid in downloaded:
        langs = lang_sets[mid]
        covered_by_broader = any(
            other != mid and langs < lang_sets[other]
            for other in downloaded
        )
        if not covered_by_broader or mid == current:
            kept.append(mid)
    return kept


def _char_script(ch: str) -> str:
    cp = ord(ch)
    if 0x0600 <= cp <= 0x06FF or 0x0750 <= cp <= 0x077F or 0xFB50 <= cp <= 0xFEFF:
        return "arabic"
    if 0x0400 <= cp <= 0x04FF:
        return "cyrillic"
    if 0x0590 <= cp <= 0x05FF:
        return "hebrew"
    if 0x0370 <= cp <= 0x03FF:
        return "greek"
    if 0x0530 <= cp <= 0x058F:
        return "armenian"
    if 0x10A0 <= cp <= 0x10FF:
        return "georgian"
    if 0x4E00 <= cp <= 0x9FFF or 0x3040 <= cp <= 0x30FF:
        return "cjk"
    if 0xAC00 <= cp <= 0xD7AF:
        return "hangul"
    if 0x0900 <= cp <= 0x097F:
        return "devanagari"
    if 0x0980 <= cp <= 0x09FF:
        return "bengali"
    if 0x0E00 <= cp <= 0x0E7F:
        return "thai"
    if ch.isalpha() and cp < 0x0250:
        return "latin"
    return "other"


def _expected_scripts(model_id: str) -> set[str]:
    scripts: set[str] = set()
    for lang in model_id.split("-"):
        scripts.add(_SCRIPT_BY_LANG.get(lang, "latin"))
    return scripts


def _score_transcript(model_id: str, text: str, detected_lang: str | None) -> float:
    clean = text.strip()
    if not clean:
        return 0.0
    words = [w for w in re.split(r"\s+", clean) if w]
    if not words:
        return 0.0

    alpha_chars = [ch for ch in clean if ch.isalpha()]
    if not alpha_chars:
        return 0.0

    expected = _expected_scripts(model_id)
    script_matches = sum(1 for ch in alpha_chars if _char_script(ch) in expected)
    script_ratio = script_matches / len(alpha_chars)

    # Penalize heavily fragmented 1-char gibberish words
    single_char_words = sum(1 for w in words if len(w) == 1 and w.lower() not in {"a", "i", "و"})
    coherence = 1.0 - min(0.65, (single_char_words / max(1, len(words))) * 0.8)

    # Reward diverse words (penalize repetitive loops)
    unique_ratio = len({w.lower() for w in words}) / len(words)
    length_bonus = min(12.0, len(alpha_chars) * 0.35)

    score = (length_bonus * (0.35 + 0.65 * script_ratio) * coherence * (0.5 + 0.5 * unique_ratio))

    # Small bonus if TinyASR explicitly identified one of the pack's languages
    if detected_lang and detected_lang in model_id.split("-"):
        score += 1.2

    return round(score, 3)


def _get_translate_conn() -> http.client.HTTPSConnection:
    conn = getattr(_tls_local, "conn", None)
    if conn is None:
        conn = http.client.HTTPSConnection("translate.googleapis.com", timeout=3.0)
        _tls_local.conn = conn
    return conn


def _reset_translate_conn() -> None:
    conn = getattr(_tls_local, "conn", None)
    if conn is not None:
        try:
            conn.close()
        except Exception:
            pass
    _tls_local.conn = None


def translate_text(text: str, target_lang: str, timeout: float = 3.0) -> str:
    clean = text.strip()
    if not clean or not target_lang:
        return ""
    params = urllib.parse.urlencode(
        {
            "client": "gtx",
            "sl": "auto",
            "tl": target_lang,
            "dt": "t",
            "q": clean,
        }
    )
    path = f"/translate_a/single?{params}"
    headers = {"User-Agent": "Mozilla/5.0", "Connection": "keep-alive"}
    for attempt in range(2):
        try:
            conn = _get_translate_conn()
            conn.timeout = timeout
            conn.request("GET", path, headers=headers)
            resp = conn.getresponse()
            raw = resp.read()
            if resp.status != 200:
                raise RuntimeError(f"HTTP {resp.status}")
            data = json.loads(raw.decode("utf-8"))
            if not data or not data[0]:
                return ""
            return "".join(part[0] for part in data[0] if part and part[0]).strip()
        except Exception:
            _reset_translate_conn()
            if attempt == 1:
                raise
    return ""


def join_words(words: Any) -> str:
    if isinstance(words, str):
        return words.strip()
    parts: list[str] = []
    for w in words:
        if isinstance(w, str):
            parts.append(w)
        elif hasattr(w, "text"):
            parts.append(w.text)
        else:
            parts.append(str(w))
    return " ".join(p for p in parts if p).strip()


def _pcm_rms(raw: bytes) -> float:
    import array
    import math

    if len(raw) < 2:
        return 0.0
    samples = array.array("h")
    samples.frombytes(raw[: len(raw) - (len(raw) % 2)])
    if not samples:
        return 0.0
    sum_sq = sum(s * s for s in samples)
    return math.sqrt(sum_sq / len(samples)) / 32768.0


class Helper:
    def __init__(self, initial_model: str = "en-fa", threads: int = 2) -> None:
        self.model_id: str | None = None
        self.threads = threads
        self.model: Model | None = None
        self._model_cache: OrderedDict[str, Model] = OrderedDict()
        self._model_lock = threading.Lock()

        self._audio_lock = threading.Lock()
        self.stream_ctx: Any = None
        self.stream: Any = None
        self.committed_parts: list[str] = []
        self.last_partial: str = ""
        self.active_language: str | None = None
        self.active_detected_lang: str | None = None

        # Auto-detection state across all downloaded packs
        self._session_id: int = 0
        self._session_pcm = bytearray()
        self._speech_bytes: int = 0
        self._detect_triggered: bool = False
        self._detect_done: bool = False

        # Live streaming translation state (never drop in-flight progress while user keeps talking)
        self.translate_to: str | None = None
        self._translate_seq: int = 0
        self._translate_emitted_seq: int = 0
        self._translate_pending_text: str = ""
        self._translate_last_sent_text: str = ""
        self._translate_last_result: str = ""
        self._translate_lock = threading.Lock()
        self._translate_event = threading.Event()
        self._translate_thread = threading.Thread(target=self._translation_loop, daemon=True)
        self._translate_thread.start()

        if initial_model:
            self.load_model(initial_model)

    def _get_or_load_model(self, model_id: str, offline: bool = False) -> Model:
        with self._model_lock:
            cached = self._model_cache.get(model_id)
            if cached is not None:
                self._model_cache.move_to_end(model_id)
                return cached
        loaded = Model(model_id, threads=self.threads, offline=offline)
        with self._model_lock:
            self._model_cache[model_id] = loaded
            self._model_cache.move_to_end(model_id)
            while len(self._model_cache) > MAX_CACHED_MODELS:
                self._model_cache.popitem(last=False)
        return loaded

    def load_model(self, model_id: str, offline: bool = False) -> None:
        if self.model is not None and self.model_id == model_id:
            emit({"type": "ready", "model": model_id})
            return

        self.cancel_stream(silent=True)
        emit({"type": "status", "state": "loading", "model": model_id})
        try:
            self.model = self._get_or_load_model(model_id, offline=offline)
            self.model_id = model_id
            emit({"type": "ready", "model": model_id})
        except Exception as exc:
            self.model = None
            self.model_id = None
            emit({"type": "error", "stage": "load", "message": str(exc)})

    def _current_full_text(self) -> str:
        full_text = " ".join(self.committed_parts).strip()
        if self.last_partial:
            tail = self.last_partial.strip()
            if not full_text:
                full_text = tail
            elif not full_text.endswith(tail):
                full_text = f"{full_text} {tail}".strip()
        return full_text

    def _schedule_translation(self) -> None:
        if not self.translate_to:
            return
        text = self._current_full_text()
        if not text:
            return
        with self._translate_lock:
            if text == self._translate_pending_text or text == self._translate_last_sent_text:
                return
            self._translate_pending_text = text
            self._translate_seq += 1
        self._translate_event.set()

    def _translation_loop(self) -> None:
        while True:
            self._translate_event.wait()
            while True:
                self._translate_event.clear()

                with self._translate_lock:
                    target = self.translate_to
                    text = self._translate_pending_text
                    seq = self._translate_seq
                    if not target or not text or text == self._translate_last_sent_text:
                        break
                    self._translate_last_sent_text = text

                try:
                    translated = translate_text(text, target)
                except Exception as exc:
                    emit({"type": "translation_error", "message": str(exc)})
                    continue

                with self._translate_lock:
                    if self.translate_to == target and seq > self._translate_emitted_seq:
                        self._translate_emitted_seq = seq
                        self._translate_last_result = translated
                        emit(
                            {
                                "type": "translation",
                                "seq": seq,
                                "source": text,
                                "text": translated,
                                "target": target,
                            }
                        )
                    if self._translate_pending_text == text or not self.translate_to:
                        break

    def _handle_events(self, events: list[Any]) -> None:
        changed = False
        for ev in events:
            if isinstance(ev, Partial):
                open_txt = join_words(ev.open)
                tail_txt = join_words(ev.tail)
                draft = " ".join(p for p in (open_txt, tail_txt) if p).strip()
                if draft != self.last_partial:
                    changed = True
                self.last_partial = draft
                emit(
                    {
                        "type": "partial",
                        "open": open_txt,
                        "tail": tail_txt,
                        "text": draft,
                        "committed": " ".join(self.committed_parts).strip(),
                    }
                )
            elif isinstance(ev, Commit):
                chunk = join_words(ev.words)
                if chunk:
                    self.committed_parts.append(chunk)
                    changed = True
                self.last_partial = ""
                emit(
                    {
                        "type": "commit",
                        "text": chunk,
                        "committed": " ".join(self.committed_parts).strip(),
                    }
                )
            elif isinstance(ev, Language):
                self.active_detected_lang = ev.code
                emit({"type": "language", "code": ev.code})
        if changed:
            self._schedule_translation()

    def _probe_model(self, model_id: str, pcm_bytes: bytes) -> tuple[float, str | None]:
        """Run a fast offline probe of one downloaded model on buffered PCM."""
        try:
            mod = self._get_or_load_model(model_id, offline=True)
            committed: list[str] = []
            last_partial = ""
            det_lang: str | None = None
            with mod.stream() as st:
                for off in range(0, len(pcm_bytes), MAX_CHUNK_BYTES):
                    chunk = pcm_bytes[off : off + MAX_CHUNK_BYTES]
                    if len(chunk) % 2 == 1:
                        chunk = chunk[:-1]
                    if not chunk:
                        continue
                    for ev in st.push(chunk):
                        if isinstance(ev, Commit):
                            t = join_words(ev.words)
                            if t:
                                committed.append(t)
                            last_partial = ""
                        elif isinstance(ev, Partial):
                            last_partial = " ".join(
                                p for p in (join_words(ev.open), join_words(ev.tail)) if p
                            ).strip()
                        elif isinstance(ev, Language):
                            det_lang = ev.code
                for ev in st.finish():
                    if isinstance(ev, Commit):
                        t = join_words(ev.words)
                        if t:
                            committed.append(t)
                    elif isinstance(ev, Language):
                        det_lang = ev.code
            text = " ".join(committed).strip()
            if not text:
                text = last_partial
            return _score_transcript(model_id, text, det_lang), det_lang
        except Exception:
            return 0.0, None

    def _run_auto_detect(self, session_id: int, snapshot_pcm: bytes, current_model: str, current_text: str, current_lang: str | None) -> None:
        downloaded = list_downloaded_ids()
        candidates = _deduplicate_candidates(downloaded, current_model)
        others = [m for m in candidates if m != current_model]
        if not others:
            return

        current_score = _score_transcript(current_model, current_text, current_lang)
        best_model = current_model
        best_score = current_score
        best_lang = current_lang

        for mid in others:
            if session_id != self._session_id:
                return
            score, det_lang = self._probe_model(mid, snapshot_pcm)
            if score > best_score:
                best_score = score
                best_model = mid
                best_lang = det_lang

        # Require a meaningful margin so we don't flip-flop on ambiguous utterances
        if best_model == current_model or best_score < current_score + 1.8:
            return

        with self._audio_lock:
            if session_id != self._session_id or self.stream is None:
                return

            try:
                new_model = self._get_or_load_model(best_model, offline=True)
                new_ctx = new_model.stream()
                new_stream = new_ctx.__enter__()
            except Exception:
                return

            # Close old stream and swap cleanly
            try:
                if self.stream_ctx is not None:
                    self.stream_ctx.__exit__(None, None, None)
            except Exception:
                pass

            self.model = new_model
            self.model_id = best_model
            self.stream_ctx = new_ctx
            self.stream = new_stream
            self.committed_parts = []
            self.last_partial = ""
            self.active_detected_lang = best_lang

            # Reset translation sequence for the cleaner transcript
            with self._translate_lock:
                self._translate_seq += 1
                self._translate_emitted_seq = self._translate_seq
                self._translate_pending_text = ""
                self._translate_last_sent_text = ""
                self._translate_last_result = ""

            emit({"type": "model_switched", "model": best_model})
            if best_lang:
                emit({"type": "language", "code": best_lang})

            # Replay full session PCM captured so far so zero words are lost
            replay = bytes(self._session_pcm)
            for off in range(0, len(replay), MAX_CHUNK_BYTES):
                chunk = replay[off : off + MAX_CHUNK_BYTES]
                if len(chunk) % 2 == 1:
                    chunk = chunk[:-1]
                if not chunk:
                    continue
                try:
                    events = self.stream.push(chunk)
                    self._handle_events(events)
                except Exception:
                    break

    def start_stream(self, language: str | None, translate_to: str | None = None) -> None:
        if self.model is None:
            emit({"type": "error", "stage": "start", "message": "Model not loaded"})
            return

        self.cancel_stream(silent=True)
        with self._audio_lock:
            self._session_id += 1
            self.committed_parts = []
            self.last_partial = ""
            self.active_language = language or None
            self.active_detected_lang = None
            self._session_pcm.clear()
            self._speech_bytes = 0
            self._detect_triggered = False
            self._detect_done = False

            with self._translate_lock:
                self.translate_to = translate_to or None
                self._translate_seq += 1
                self._translate_emitted_seq = self._translate_seq
                self._translate_pending_text = ""
                self._translate_last_sent_text = ""
                self._translate_last_result = ""

            try:
                kwargs: dict[str, Any] = {}
                if self.active_language and self.active_language != "auto":
                    kwargs["language"] = self.active_language
                self.stream_ctx = self.model.stream(**kwargs)
                self.stream = self.stream_ctx.__enter__()
                emit(
                    {
                        "type": "started",
                        "model": self.model_id,
                        "language": self.active_language or "auto",
                        "target": self.translate_to,
                    }
                )
            except Exception as exc:
                self.stream_ctx = None
                self.stream = None
                emit({"type": "error", "stage": "start", "message": str(exc)})

    def push_audio(self, b64_pcm: str) -> None:
        try:
            raw = base64.b64decode(b64_pcm)
        except Exception as exc:
            emit({"type": "error", "stage": "audio", "message": f"Invalid base64: {exc}"})
            return

        detect_args: tuple[int, bytes, str, str, str | None] | None = None

        with self._audio_lock:
            if self.stream is None:
                return

            if len(self._session_pcm) < DETECT_MAX_BYTES:
                remaining_cap = DETECT_MAX_BYTES - len(self._session_pcm)
                self._session_pcm.extend(raw[:remaining_cap])

            if _pcm_rms(raw) > 0.012:
                self._speech_bytes += len(raw)

            offset = 0
            while offset < len(raw):
                chunk = raw[offset : offset + MAX_CHUNK_BYTES]
                offset += len(chunk)
                if len(chunk) % 2 == 1:
                    chunk = chunk[:-1]
                if not chunk:
                    continue
                try:
                    events = self.stream.push(chunk)
                    self._handle_events(events)
                except StreamLimitError as exc:
                    emit({"type": "limit", "message": str(exc)})
                    self.stop_stream()
                    return
                except Exception as exc:
                    emit({"type": "error", "stage": "audio", "message": str(exc)})
                    self.cancel_stream(silent=True)
                    return

            if (
                not self._detect_triggered
                and self.model_id is not None
                and self._speech_bytes >= DETECT_MIN_BYTES
                and len(list_downloaded_ids()) > 1
            ):
                self._detect_triggered = True
                detect_args = (
                    self._session_id,
                    bytes(self._session_pcm),
                    self.model_id,
                    self._current_full_text(),
                    self.active_detected_lang,
                )

        if detect_args is not None:
            threading.Thread(target=self._run_auto_detect, args=detect_args, daemon=True).start()

    def stop_stream(self) -> None:
        with self._audio_lock:
            self._session_id += 1
            if self.stream is None:
                emit({"type": "done", "text": " ".join(self.committed_parts).strip()})
                return

            try:
                events = self.stream.finish()
                self._handle_events(events)
            except Exception as exc:
                emit({"type": "error", "stage": "stop", "message": str(exc)})
            finally:
                try:
                    if self.stream_ctx is not None:
                        self.stream_ctx.__exit__(None, None, None)
                except Exception:
                    pass
                self.stream_ctx = None
                self.stream = None

            full_text = self._current_full_text()
            self.last_partial = ""

        with self._translate_lock:
            target = self.translate_to
            last_sent = self._translate_last_sent_text
            last_result = self._translate_last_result
            self.translate_to = None
            self._translate_seq += 1

        translated_final = ""
        if target and full_text:
            if full_text == last_sent and last_result:
                translated_final = last_result
            else:
                try:
                    translated_final = translate_text(full_text, target)
                except Exception as exc:
                    emit({"type": "translation_error", "message": str(exc)})
                    translated_final = last_result

        payload: dict[str, Any] = {"type": "done", "text": full_text}
        if target:
            payload["target"] = target
            payload["translated"] = translated_final
        emit(payload)

    def cancel_stream(self, silent: bool = False) -> None:
        with self._audio_lock:
            self._session_id += 1
            if self.stream_ctx is not None:
                try:
                    self.stream_ctx.__exit__(None, None, None)
                except Exception:
                    pass
            self.stream_ctx = None
            self.stream = None
            self.committed_parts = []
            self.last_partial = ""
            self.active_detected_lang = None
            self._session_pcm.clear()
            self._speech_bytes = 0
            self._detect_triggered = False

        with self._translate_lock:
            self.translate_to = None
            self._translate_seq += 1
            self._translate_emitted_seq = self._translate_seq
            self._translate_pending_text = ""
            self._translate_last_sent_text = ""
            self._translate_last_result = ""

        if not silent:
            emit({"type": "cancelled"})

    def download_model(self, model_id: str) -> None:
        if model_id not in _tinyasr_models.ASSETS:
            emit({"type": "download_error", "model": model_id, "message": f"Unknown model: {model_id}"})
            return

        def _worker() -> None:
            emit({"type": "download_started", "model": model_id})
            try:
                _tinyasr_models._cached(model_id, False)
                _tinyasr_models._cached(_tinyasr_models.VAD, False)
                emit({"type": "download_done", "model": model_id, "downloaded": True})
                emit(
                    {
                        "type": "models",
                        "active": self.model_id,
                        "models": list_available_models(self.model_id),
                    }
                )
            except Exception as exc:
                emit({"type": "download_error", "model": model_id, "message": str(exc)})

        threading.Thread(target=_worker, daemon=True).start()

    def emit_models(self) -> None:
        emit(
            {
                "type": "models",
                "active": self.model_id,
                "models": list_available_models(self.model_id),
            }
        )

    def run(self) -> None:
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except json.JSONDecodeError as exc:
                emit({"type": "error", "stage": "parse", "message": str(exc)})
                continue

            cmd = msg.get("cmd")
            if cmd == "load":
                self.load_model(str(msg.get("model", "en-fa")), bool(msg.get("offline", False)))
                self.emit_models()
            elif cmd == "list_models":
                self.emit_models()
            elif cmd == "download":
                target = str(msg.get("model", "")).strip()
                if target:
                    self.download_model(target)
            elif cmd == "start":
                lang = msg.get("language")
                translate_to = msg.get("translate_to")
                self.start_stream(
                    str(lang) if lang is not None else None,
                    str(translate_to).strip() if translate_to else None,
                )
            elif cmd == "audio":
                pcm = msg.get("pcm", "")
                if isinstance(pcm, str) and pcm:
                    self.push_audio(pcm)
            elif cmd == "stop":
                self.stop_stream()
            elif cmd == "cancel":
                self.cancel_stream()
            elif cmd == "ping":
                emit({"type": "pong"})
            elif cmd == "quit":
                self.cancel_stream(silent=True)
                emit({"type": "bye"})
                return
            else:
                emit({"type": "error", "stage": "cmd", "message": f"Unknown command: {cmd}"})


def main() -> None:
    model_id = sys.argv[1] if len(sys.argv) > 1 else "en-fa"
    threads = 2
    if len(sys.argv) > 2:
        try:
            threads = max(1, int(sys.argv[2]))
        except ValueError:
            threads = 2
    try:
        helper = Helper(initial_model=model_id, threads=threads)
        helper.run()
    except KeyboardInterrupt:
        pass
    except Exception:
        emit({"type": "error", "stage": "fatal", "message": traceback.format_exc()})
        sys.exit(1)


if __name__ == "__main__":
    main()
