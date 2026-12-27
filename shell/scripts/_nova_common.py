"""Shared utilities for NOVA shell helper scripts."""

from __future__ import annotations

import os
import sys
import tempfile
import urllib.request
from pathlib import Path


def log_err(msg: str) -> None:
    """Write a concise diagnostic message to stderr (keeps stdout protocol clean)."""
    sys.stderr.write(f"[nova] {msg}\n")
    sys.stderr.flush()


def xdg_cache_dir(name: str = "") -> Path:
    base = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache"))
    return base / name if name else base


def xdg_runtime_dir(name: str = "") -> Path:
    raw = os.environ.get("XDG_RUNTIME_DIR")
    base = Path(raw) if raw else Path(tempfile.gettempdir()) / f"nova-runtime-{os.getuid()}"
    target = base / name if name else base
    target.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(target, 0o700)
    except OSError as exc:
        log_err(f"chmod 0700 failed for {target}: {exc}")
    return target


def c_locale_env() -> dict[str, str]:
    env = os.environ.copy()
    env["LC_ALL"] = "C"
    env["LANG"] = "C"
    return env


def atomic_write_bytes(path: Path | str, data: bytes) -> None:
    dest = Path(path)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp_name = ""
    try:
        with tempfile.NamedTemporaryFile(dir=dest.parent, prefix=dest.name + ".", suffix=".tmp", delete=False) as tf:
            tmp_name = tf.name
            tf.write(data)
            tf.flush()
            os.fsync(tf.fileno())
        os.replace(tmp_name, dest)
    except Exception:
        if tmp_name:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
        raise


def atomic_write_text(path: Path | str, text: str, encoding: str = "utf-8") -> None:
    atomic_write_bytes(path, text.encode(encoding))


def bounded_http_get(
    url: str,
    timeout: float = 8.0,
    max_bytes: int = 2 * 1024 * 1024,
    headers: dict[str, str] | None = None,
) -> bytes:
    req = urllib.request.Request(url, headers=headers or {"User-Agent": "NOVA-Shell/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = resp.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise ValueError(f"HTTP response exceeded {max_bytes} bytes")
    return data


def prune_cache_dir(
    cache_dir: Path | str,
    max_files: int = 200,
    max_bytes: int = 50 * 1024 * 1024,
) -> None:
    d = Path(cache_dir)
    if not d.is_dir():
        return
    entries: list[tuple[float, int, Path]] = []
    total_bytes = 0
    try:
        for p in d.iterdir():
            if not p.is_file() or p.name.endswith(".tmp"):
                continue
            try:
                st = p.stat()
            except OSError:
                continue
            entries.append((st.st_mtime, st.st_size, p))
            total_bytes += st.st_size
    except OSError as exc:
        log_err(f"prune scan failed for {d}: {exc}")
        return

    if len(entries) <= max_files and total_bytes <= max_bytes:
        return

    entries.sort(key=lambda item: item[0])  # oldest first
    count = len(entries)
    for _mtime, size, p in entries:
        if count <= max_files and total_bytes <= max_bytes:
            break
        try:
            p.unlink()
            count -= 1
            total_bytes -= size
        except OSError:
            continue
