#!/usr/bin/env python3
"""Fetch & cache Google's official public Thai Holidays (.ics) feed as JSON.
- Zero OAuth, zero API keys.
- Validates cached JSON before reusing; refreshes atomically when stale/corrupt.
- Falls back cleanly to last valid cache on network errors.
"""
import json
import re
import time

from _nova_common import atomic_write_text, bounded_http_get, log_err, xdg_cache_dir

FEED_URL = "https://calendar.google.com/calendar/ical/th.th%23holiday%40group.v.calendar.google.com/public/basic.ics"
CACHE_PATH = xdg_cache_dir() / "nova-th-holidays.json"
MAX_AGE_SECS = 7 * 24 * 3600


def unescape_ics(value: str) -> str:
    return (
        value.replace("\\n", " ")
        .replace("\\N", " ")
        .replace("\\,", ",")
        .replace("\\;", ";")
        .replace("\\\\", "\\")
        .strip()
    )


def fetch_and_parse():
    raw = bounded_http_get(FEED_URL, timeout=10.0, max_bytes=2 * 1024 * 1024).decode("utf-8", errors="replace")
    # Unfold RFC 5545 folded lines
    raw = raw.replace("\r\n ", "").replace("\n ", "").replace("\r\n\t", "").replace("\n\t", "")
    out = {}
    for ev in raw.split("BEGIN:VEVENT")[1:]:
        m_d = re.search(r"DTSTART(?:;[^:\r\n]*)?:(\d{4})(\d{2})(\d{2})", ev)
        m_s = re.search(r"SUMMARY(?:;[^:\r\n]*)?:([^\r\n]*)", ev)
        m_desc = re.search(r"DESCRIPTION(?:;[^:\r\n]*)?:([^\r\n]*)", ev)
        if not (m_d and m_s):
            continue
        dk = f"{m_d.group(1)}-{m_d.group(2)}-{m_d.group(3)}"
        name = unescape_ics(m_s.group(1))
        desc = unescape_ics(m_desc.group(1)) if m_desc else ""
        is_public = "วันหยุดนักขัตฤกษ์" in desc
        prev = out.get(dk)
        if prev is None or (is_public and not prev.get("isPublic")):
            out[dk] = {"name": name, "isPublic": is_public}
    return out


def main():
    needs_fetch = True
    cached_raw = ""
    if CACHE_PATH.is_file():
        try:
            age = time.time() - CACHE_PATH.stat().st_mtime
            raw = CACHE_PATH.read_text(encoding="utf-8").strip()
            parsed = json.loads(raw) if raw else None
            if isinstance(parsed, dict) and parsed:
                cached_raw = raw
                if age < MAX_AGE_SECS:
                    needs_fetch = False
        except (OSError, ValueError) as exc:
            log_err(f"invalid holiday cache, will refetch: {exc}")

    if needs_fetch:
        try:
            data = fetch_and_parse()
            if data:
                serialized = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
                atomic_write_text(CACHE_PATH, serialized)
                cached_raw = serialized
        except Exception as exc:
            log_err(f"holiday fetch failed: {exc}")

    print(cached_raw if cached_raw.strip() else "{}")


if __name__ == "__main__":
    main()
