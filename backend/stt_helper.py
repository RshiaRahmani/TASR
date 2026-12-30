#!/usr/bin/env python3
"""Persistent streaming STT helper for TASR macOS app.

Communicates over stdin/stdout using line-delimited JSON (UTF-8).
Keeps the TinyASR model warm in memory for instant shortcut response.
"""

from __future__ import annotations

import base64
import http.client
import json
import sys
import threading
import traceback
import urllib.parse
from typing import Any

from tinyasr import Commit, Language, Model, Partial, StreamLimitError
from tinyasr import _models as _tinyasr_models

MAX_CHUNK_BYTES = 32000  # 1 second of 16 kHz mono Int16 LE PCM

_emit_lock = threading.Lock()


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


_tls_local = threading.local()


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


class Helper:
    def __init__(self, initial_model: str = "en-fa", threads: int = 2) -> None:
        self.model_id: str | None = None
        self.threads = threads
        self.model: Model | None = None
        self.stream_ctx: Any = None
        self.stream: Any = None
        self.committed_parts: list[str] = []
        self.last_partial: str = ""
        self.active_language: str | None = None

        # Live streaming translation state (latest-wins debounced worker)
        self.translate_to: str | None = None
        self._translate_seq: int = 0
        self._translate_pending_text: str = ""
        self._translate_last_sent_text: str = ""
        self._translate_last_result: str = ""
        self._translate_lock = threading.Lock()
        self._translate_event = threading.Event()
        self._translate_thread = threading.Thread(target=self._translation_loop, daemon=True)
        self._translate_thread.start()

        if initial_model:
            self.load_model(initial_model)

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
            # Zero delay: drain immediately and loop again right away if newer text arrived in flight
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
                    if seq == self._translate_seq and self.translate_to == target:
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
                    # If newer text arrived while this request was running, loop immediately with no wait
                    if self._translate_pending_text == text or not self.translate_to:
                        break

    def load_model(self, model_id: str, offline: bool = False) -> None:
        if self.model is not None and self.model_id == model_id:
            emit({"type": "ready", "model": model_id})
            return

        self.cancel_stream(silent=True)
        emit({"type": "status", "state": "loading", "model": model_id})
        try:
            self.model = Model(model_id, threads=self.threads, offline=offline)
            self.model_id = model_id
            emit({"type": "ready", "model": model_id})
        except Exception as exc:
            self.model = None
            self.model_id = None
            emit({"type": "error", "stage": "load", "message": str(exc)})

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
                emit({"type": "language", "code": ev.code})
        if changed:
            self._schedule_translation()

    def start_stream(self, language: str | None, translate_to: str | None = None) -> None:
        if self.model is None:
            emit({"type": "error", "stage": "start", "message": "Model not loaded"})
            return

        self.cancel_stream(silent=True)
        self.committed_parts = []
        self.last_partial = ""
        self.active_language = language or None
        with self._translate_lock:
            self.translate_to = translate_to or None
            self._translate_seq += 1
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
        if self.stream is None:
            return
        try:
            raw = base64.b64decode(b64_pcm)
        except Exception as exc:
            emit({"type": "error", "stage": "audio", "message": f"Invalid base64: {exc}"})
            return

        offset = 0
        while offset < len(raw):
            chunk = raw[offset : offset + MAX_CHUNK_BYTES]
            offset += len(chunk)
            # Ensure even byte count for Int16 PCM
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

    def stop_stream(self) -> None:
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
        if self.stream_ctx is not None:
            try:
                self.stream_ctx.__exit__(None, None, None)
            except Exception:
                pass
        self.stream_ctx = None
        self.stream = None
        self.committed_parts = []
        self.last_partial = ""
        with self._translate_lock:
            self.translate_to = None
            self._translate_seq += 1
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
