#!/usr/bin/env python3
"""Fetch & cache Google's official public Thai Holidays (.ics) feed as JSON.
- Zero OAuth, zero API keys.
- Prints cached JSON immediately when fresh (< 7 days); refreshes atomically when stale/missing.
- Falls back cleanly to existing cache on network errors.
"""
import json
import os
import re
import time
import urllib.request

FEED_URL = "https://calendar.google.com/calendar/ical/th.th%23holiday%40group.v.calendar.google.com/public/basic.ics"
CACHE_PATH = os.path.expanduser("~/.cache/nova-th-holidays.json")
MAX_AGE_SECS = 7 * 24 * 3600  # refresh weekly


def fetch_and_parse():
    req = urllib.request.Request(FEED_URL, headers={"User-Agent": "NOVA-Shell/1.0"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        raw = resp.read().decode("utf-8", errors="replace")
    # Unfold RFC 5545 folded lines
    raw = raw.replace("\r\n ", "").replace("\n ", "").replace("\r\n\t", "").replace("\n\t", "")
    out = {}
    for ev in raw.split("BEGIN:VEVENT")[1:]:
        m_d = re.search(r"DTSTART;VALUE=DATE:(\d{4})(\d{2})(\d{2})", ev)
        m_s = re.search(r"SUMMARY:(.*)", ev)
        m_desc = re.search(r"DESCRIPTION:(.*)", ev)
        if not (m_d and m_s):
            continue
        dk = f"{m_d.group(1)}-{m_d.group(2)}-{m_d.group(3)}"
        name = m_s.group(1).strip().replace("\\,", ",").replace("\\;", ";")
        desc = m_desc.group(1).strip() if m_desc else ""
        is_public = "วันหยุดนักขัตฤกษ์" in desc
        prev = out.get(dk)
        # Prefer public holiday if multiple events share a date
        if prev is None or (is_public and not prev.get("isPublic")):
            out[dk] = {"name": name, "isPublic": is_public}
    return out


def main():
    needs_fetch = True
    cached_raw = ""
    if os.path.exists(CACHE_PATH):
        try:
            age = time.time() - os.path.getmtime(CACHE_PATH)
            with open(CACHE_PATH, "r", encoding="utf-8") as f:
                cached_raw = f.read()
            if age < MAX_AGE_SECS and cached_raw.strip():
                needs_fetch = False
        except OSError:
            pass

    if needs_fetch:
        try:
            data = fetch_and_parse()
            if data:
                os.makedirs(os.path.dirname(CACHE_PATH), exist_ok=True)
                tmp = CACHE_PATH + ".tmp"
                serialized = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
                with open(tmp, "w", encoding="utf-8") as f:
                    f.write(serialized)
                os.replace(tmp, CACHE_PATH)
                cached_raw = serialized
        except Exception:
            pass

    print(cached_raw if cached_raw.strip() else "{}")


if __name__ == "__main__":
    main()
