#!/usr/bin/env python3
"""Fetch & cache exact synced lyrics from lrclib.net (free, zero API key).
Usage: fetch-lyrics.py "<title>" "<artist>" [duration_secs]
Outputs JSON: {"synced": [{"t": 12.34, "text": "..."}]}
"""
import hashlib
import json
import re
import sys
import time
import urllib.parse

from _nova_common import atomic_write_text, bounded_http_get, log_err, prune_cache_dir, xdg_cache_dir

CACHE_DIR = xdg_cache_dir("nova-lyrics")
NEGATIVE_TTL_SECS = 7 * 24 * 3600
MAX_TOTAL_SECS = 10.0
TAG_RE = re.compile(r"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]")


def parse_lrc(lrc_text):
    out = []
    for raw_line in str(lrc_text or "").splitlines():
        line = raw_line.strip()
        timestamps = []
        while line:
            m = TAG_RE.match(line)
            if not m:
                break
            mins = int(m.group(1))
            secs = int(m.group(2))
            frac = m.group(3) or "0"
            ms = int(frac.ljust(3, "0")[:3])
            timestamps.append(round(mins * 60.0 + secs + ms / 1000.0, 2))
            line = line[m.end():].lstrip()
        if not timestamps:
            continue
        txt = line.strip()
        for t in timestamps:
            out.append({"t": t, "text": txt})
    out.sort(key=lambda x: x["t"])

    # Collapse consecutive blank markers and trim leading blank markers
    cleaned = []
    for item in out:
        if item["text"]:
            cleaned.append(item)
        elif cleaned and cleaned[-1]["text"] != "":
            cleaned.append(item)
    return cleaned


def clean_title(raw):
    t = str(raw or "").strip()
    t = re.sub(
        r"\s*[\(\[（【]\s*(?:official\s*)?(?:original\s+game\s+soundtrack|ost|music\s*video|m/?v|audio|lyric(?:s|\s*video)?|full\s*ver\.?|ver\.?|english\s*ver\.?|jp\s*ver\.?|japanese\s+ver(?:sion|\.)?|chinese\s+ver(?:sion|\.)?|korean\s+ver(?:sion|\.)?|hd|4k)[^\)\]）】]*[\)\]）】]",
        "",
        t,
        flags=re.I,
    )
    t = re.sub(r"\s*[（【][^）】]*[）】]\s*", " ", t)
    t = re.sub(r"\s*[|｜]\s*.*$", "", t)
    return re.sub(r"\s{2,}", " ", t).strip() or str(raw or "").strip()


def split_artists(raw):
    a = str(raw or "").strip()
    a = re.sub(r"\s*-\s*Topic$", "", a, flags=re.I)
    parts = re.split(r"และ|\s*(?:,|&|\bfeat\.?|\bft\.?|/|×)\s*", a, flags=re.I)
    out = []
    for p in parts:
        s = p.strip()
        if s and s.lower() not in [x.lower() for x in out]:
            out.append(s)
    return out


def artist_matches(item, expected_artists):
    if not expected_artists:
        return True
    cand_artist = str((item or {}).get("artistName") or "").strip().lower()
    cand_album = str((item or {}).get("albumName") or "").strip().lower()
    cand_track = str((item or {}).get("trackName") or "").strip().lower()
    for a in expected_artists:
        al = a.lower()
        if len(al) < 2:
            continue
        if (
            (cand_artist and (al in cand_artist or cand_artist in al))
            or (cand_album and al in cand_album)
            or (cand_track and al in cand_track)
        ):
            return True
    return False


def _remaining_timeout(deadline: float, cap: float) -> float:
    rem = deadline - time.monotonic()
    if rem <= 0.2:
        raise TimeoutError("Lyrics fetch budget exhausted")
    return min(cap, rem)


def query_exact(title, artist, target_dur, deadline):
    params = {"track_name": title, "artist_name": artist}
    if target_dur > 0:
        params["duration"] = int(round(target_dur))
    url = f"https://lrclib.net/api/get?{urllib.parse.urlencode(params)}"
    raw = bounded_http_get(url, timeout=_remaining_timeout(deadline, 4.5), max_bytes=1024 * 1024)
    it = json.loads(raw.decode("utf-8", errors="replace"))
    if it and it.get("syncedLyrics"):
        return parse_lrc(it["syncedLyrics"])
    return []


def pick_best_synced(items, target_dur, expected_artists=None):
    candidates = []
    for it in items:
        if not it or not it.get("syncedLyrics"):
            continue
        if expected_artists and not artist_matches(it, expected_artists):
            continue
        dur = float(it.get("duration") or 0)
        diff = abs(dur - target_dur) if (target_dur > 0 and dur > 0) else 9999.0
        if target_dur > 0 and dur > 0 and diff > 12.0:
            continue
        parsed = parse_lrc(it["syncedLyrics"])
        if not parsed:
            continue
        candidates.append((diff, parsed))
    if not candidates:
        return []
    candidates.sort(key=lambda x: x[0])
    return candidates[0][1]


def query_search(title, artist, target_dur, deadline, expected_artists=None):
    params = {"track_name": title}
    if artist:
        params["artist_name"] = artist
    url = f"https://lrclib.net/api/search?{urllib.parse.urlencode(params)}"
    raw = bounded_http_get(url, timeout=_remaining_timeout(deadline, 5.0), max_bytes=1024 * 1024)
    items = json.loads(raw.decode("utf-8", errors="replace"))
    if not isinstance(items, list) or not items:
        return []
    return pick_best_synced(items, target_dur, expected_artists=expected_artists)


def main():
    if len(sys.argv) < 2:
        print(json.dumps({"synced": []}))
        return
    raw_title = sys.argv[1].strip()
    raw_artist = sys.argv[2].strip() if len(sys.argv) > 2 else ""
    target_dur = 0.0
    if len(sys.argv) > 3:
        try:
            target_dur = float(sys.argv[3])
        except ValueError:
            target_dur = 0.0
    if not raw_title:
        print(json.dumps({"synced": []}))
        return

    if re.search(
        r"(?:^|[\s\(\[（【\-_])(?:instrumental|off[\s-]?vocal|karaoke|bgm|no[\s-]?vocal|minus[\s-]?one|inst\.)(?:$|[\s\)\]）】\-_])",
        raw_title,
        flags=re.I,
    ):
        print(json.dumps({"synced": []}))
        return

    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    dur_bucket = int(round(target_dur)) if target_dur > 0 else 0
    key = hashlib.sha1(f"v2|{raw_title.lower()}|{raw_artist.lower()}|{dur_bucket}".encode("utf-8")).hexdigest()[:16]
    cache_file = CACHE_DIR / f"{key}.json"

    if cache_file.is_file():
        try:
            cached = json.loads(cache_file.read_text(encoding="utf-8"))
            if isinstance(cached, dict) and isinstance(cached.get("synced"), list):
                synced_cached = cached["synced"]
                fetched_at = float(cached.get("fetched_at") or 0)
                # Return positive hits always; re-fetch negative hits after TTL
                if synced_cached or (fetched_at > 0 and (time.time() - fetched_at) < NEGATIVE_TTL_SECS):
                    print(json.dumps({"synced": synced_cached}, ensure_ascii=False, separators=(",", ":")))
                    return
        except (OSError, ValueError, TypeError) as exc:
            log_err(f"ignoring corrupt lyrics cache {cache_file}: {exc}")

    synced = []
    network_failed = False
    t_clean = clean_title(raw_title)
    artists = split_artists(raw_artist)
    search_artists = artists[:2]
    deadline = time.monotonic() + MAX_TOTAL_SECS

    def try_call(fn, *args, **kwargs):
        nonlocal network_failed
        try:
            return fn(*args, **kwargs)
        except Exception as exc:
            # HTTP 404 on /api/get simply means no exact match
            if getattr(exc, "code", None) != 404:
                network_failed = True
                log_err(f"lrclib query failed: {exc}")
            return []

    for a in search_artists:
        if time.monotonic() >= deadline:
            break
        synced = try_call(query_exact, t_clean, a, target_dur, deadline)
        if synced:
            break
    if not synced:
        for a in search_artists:
            if time.monotonic() >= deadline:
                break
            synced = try_call(query_search, t_clean, a, target_dur, deadline, expected_artists=artists)
            if synced:
                break
    if not synced and t_clean != raw_title:
        for a in search_artists:
            if time.monotonic() >= deadline:
                break
            synced = try_call(query_search, raw_title, a, target_dur, deadline, expected_artists=artists)
            if synced:
                break
    if not synced and time.monotonic() < deadline:
        synced = try_call(query_search, t_clean, "", target_dur, deadline, expected_artists=artists if artists else None)

    out_payload = json.dumps({"synced": synced}, ensure_ascii=False, separators=(",", ":"))
    # Never poison cache when a network/HTTP error prevented verification
    if synced or not network_failed:
        cache_payload = json.dumps(
            {"synced": synced, "fetched_at": int(time.time())},
            ensure_ascii=False,
            separators=(",", ":"),
        )
        try:
            atomic_write_text(cache_file, cache_payload)
            prune_cache_dir(CACHE_DIR, max_files=300, max_bytes=10 * 1024 * 1024)
        except OSError as exc:
            log_err(f"lyrics cache write failed: {exc}")

    print(out_payload)


if __name__ == "__main__":
    main()
