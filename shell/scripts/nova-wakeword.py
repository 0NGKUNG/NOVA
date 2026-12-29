#!/usr/bin/env python3
"""Offline wake-word listener for NOVA using pw-record + openWakeWord.

Reads 16 kHz mono s16le PCM from PipeWire (zero cloud/API usage while idle)
and emits compact NDJSON events to stdout:
  {"event": "ready", "model": "..."}
  {"event": "wake", "model": "...", "score": 0.72}
  {"event": "error", "message": "..."}

Model selection order:
  1. $NOVA_WAKEWORD_MODEL (path to .onnx file or built-in openWakeWord name)
  2. ~/.local/share/nova/wakeword/hey_nova.onnx (if present)
  3. Repo-bundled shell/assets/wakeword/hey_nova.onnx (if present)
  4. Built-in "hey_jarvis" fallback
"""

from __future__ import annotations

import ctypes
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path


def _set_pdeathsig() -> None:
    """Terminate automatically when the parent process exits."""
    try:
        libc = ctypes.CDLL("libc.so.6")
        libc.prctl.argtypes = [ctypes.c_int, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong]
        libc.prctl.restype = ctypes.c_int
        libc.prctl(1, signal.SIGTERM, 0, 0, 0)  # PR_SET_PDEATHSIG = 1
    except Exception:
        pass

def load_voice_config() -> dict:
    xdg_config = os.environ.get("XDG_CONFIG_HOME", "").strip()
    cfg_base = Path(xdg_config) if xdg_config else (Path.home() / ".config")
    xdg_data = os.environ.get("XDG_DATA_HOME", "").strip()
    data_base = Path(xdg_data) if xdg_data else (Path.home() / ".local" / "share")
    for cfg_path in (
        cfg_base / "nova" / "voice.json",
        data_base / "nova" / "voice_config.json",
    ):
        try:
            if cfg_path.is_file():
                data = json.loads(cfg_path.read_text(encoding="utf-8"))
                if isinstance(data, dict):
                    return data
        except Exception:
            pass
    return {}


_VOICE_CFG = load_voice_config()
SAMPLE_RATE = 16000
CHUNK_SAMPLES = 1280  # 80 ms frame (native openWakeWord window)
CHUNK_BYTES = CHUNK_SAMPLES * 2  # s16le mono
THRESHOLD = float(
    os.environ.get("NOVA_WAKEWORD_THRESHOLD")
    or _VOICE_CFG.get("wakeWordThreshold")
    or 0.40
)
COOLDOWN_SEC = float(
    os.environ.get("NOVA_WAKEWORD_COOLDOWN")
    or _VOICE_CFG.get("wakeWordCooldownSec")
    or 2.5
)
VAD_THRESHOLD = float(os.environ.get("NOVA_WAKEWORD_VAD", "0.5"))
VERIFIER_THRESHOLD = float(os.environ.get("NOVA_WAKEWORD_VERIFIER_THRESHOLD", "0.10"))


def emit(payload: dict) -> None:
    print(json.dumps(payload), flush=True)


def pick_model(openwakeword_mod: object) -> tuple[str, str]:
    env_model = os.environ.get("NOVA_WAKEWORD_MODEL", "").strip()
    if env_model:
        return env_model, env_model
    cfg_model = str(_VOICE_CFG.get("wakeWordModel", "") or "").strip()
    if cfg_model:
        return cfg_model, cfg_model
    custom = Path.home() / ".local" / "share" / "nova" / "wakeword" / "hey_nova.onnx"
    if custom.is_file():
        return str(custom), str(custom)
    bundled_nova = Path(__file__).resolve().parent.parent / "assets" / "wakeword" / "hey_nova.onnx"
    if bundled_nova.is_file():
        return str(bundled_nova), str(bundled_nova)
    pkg_file = getattr(openwakeword_mod, "__file__", None)
    if pkg_file:
        bundled = Path(pkg_file).parent / "resources" / "models" / "hey_jarvis_v0.1.onnx"
        if bundled.is_file():
            return "hey_jarvis", str(bundled)
    return "hey_jarvis", "hey_jarvis"


def pick_verifier(model_path: str) -> dict[str, str]:
    env_ver = os.environ.get("NOVA_WAKEWORD_VERIFIER", "").strip()
    if env_ver.lower() in ("0", "false", "none", "off"):
        return {}
    model_stem = Path(model_path).stem
    if env_ver and Path(env_ver).is_file():
        return {model_stem: env_ver}
    if Path(model_path).is_file():
        candidate = Path(model_path).with_name(f"{model_stem}_verifier.pkl")
        if candidate.is_file():
            return {model_stem: str(candidate)}
    user_verifier = (
        Path.home() / ".local" / "share" / "nova" / "wakeword" / f"{model_stem}_verifier.pkl"
    )
    if user_verifier.is_file():
        return {model_stem: str(user_verifier)}
    return {}


def main() -> int:
    _set_pdeathsig()
    try:
        import numpy as np
        import openwakeword
        from openwakeword.model import Model
    except ImportError as exc:
        emit(
            {
                "event": "error",
                "message": (
                    f"Missing dependency ({exc.name}). "
                    "Install openwakeword inside ~/.local/share/nova/wakeword-venv."
                ),
            }
        )
        return 2

    model_label, model_path = pick_model(openwakeword)
    verifier_models = pick_verifier(model_path)
    model_kwargs: dict[str, object] = {}
    if VAD_THRESHOLD > 0:
        model_kwargs["vad_threshold"] = VAD_THRESHOLD
    if verifier_models:
        model_kwargs["custom_verifier_models"] = verifier_models
        model_kwargs["custom_verifier_threshold"] = VERIFIER_THRESHOLD

    try:
        try:
            oww = Model(wakeword_model_paths=[model_path], **model_kwargs)
        except TypeError:
            oww = Model(wakeword_models=[model_path], inference_framework="onnx", **model_kwargs)
    except Exception as exc:  # noqa: BLE001
        emit({"event": "error", "message": f"Failed to load model '{model_label}': {exc}"})
        return 3

    stop_requested = False
    rec_proc: subprocess.Popen[bytes] | None = None

    def _handle_stop(_signum: int, _frame: object) -> None:
        nonlocal stop_requested
        stop_requested = True
        if rec_proc is not None and rec_proc.poll() is None:
            rec_proc.terminate()

    signal.signal(signal.SIGTERM, _handle_stop)
    signal.signal(signal.SIGINT, _handle_stop)

    cmd = [
        "pw-record",
        "--raw",
        "--format",
        "s16",
        "--rate",
        str(SAMPLE_RATE),
        "--channels",
        "1",
        "-",
    ]
    try:
        rec_proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            preexec_fn=_set_pdeathsig,
        )
    except FileNotFoundError:
        emit({"event": "error", "message": "pw-record not found (install pipewire)."})
        return 4

    emit(
        {
            "event": "ready",
            "model": model_label,
            "verifier": bool(verifier_models),
            "vad": VAD_THRESHOLD,
        }
    )
    last_wake = 0.0
    assert rec_proc.stdout is not None

    try:
        while not stop_requested:
            raw = rec_proc.stdout.read(CHUNK_BYTES)
            if not raw or len(raw) < CHUNK_BYTES:
                break
            samples = np.frombuffer(raw, dtype=np.int16)
            scores = oww.predict(samples)
            if not scores:
                continue
            best_name, best_score = max(scores.items(), key=lambda kv: float(kv[1]))
            score = float(best_score)
            if "--debug" in sys.argv and score >= 0.05:
                emit({"event": "score", "model": best_name, "score": round(score, 3)})
            now = time.monotonic()
            if score >= THRESHOLD and (now - last_wake) >= COOLDOWN_SEC:
                last_wake = now
                oww.reset()
                emit({"event": "wake", "model": best_name, "score": round(score, 3)})
    finally:
        if rec_proc.poll() is None:
            rec_proc.terminate()
            try:
                rec_proc.wait(timeout=1.5)
            except subprocess.TimeoutExpired:
                rec_proc.kill()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
