#!/usr/bin/env python3
"""Fetch & cache exact synced lyrics from lrclib.net (free, zero API key).
Usage: fetch-lyrics.py "<title>" "<artist>" [duration_secs]
Outputs JSON: {"synced": [{"t": 12.34, "text": "..."}]}
"""
import hashlib
import json
import os
import re
import sys
import urllib.parse
import urllib.request

CACHE_DIR = os.path.expanduser("~/.cache/nova-lyrics")


def parse_lrc(lrc_text):
    out = []
    for line in str(lrc_text or "").splitlines():
        m = re.match(r"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]\s*(.*)$", line.strip())
        if not m:
            continue
        mins = int(m.group(1))
        secs = int(m.group(2))
        frac = m.group(3) or "0"
        ms = int(frac.ljust(3, "0")[:3])
        t = mins * 60.0 + secs + ms / 1000.0
        txt = m.group(4).strip()
        # Keep empty timestamp lines (LRC instrumental/break markers) so the previous lyric clears right on cue
        if txt:
            out.append({"t": round(t, 2), "text": txt})
        elif out and out[-1]["text"] != "":
            out.append({"t": round(t, 2), "text": ""})
    out.sort(key=lambda x: x["t"])
    # Trim leading blank markers
    while out and out[0]["text"] == "":
        out.pop(0)
    return out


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


def clean_artist(raw):
    parts = split_artists(raw)
    return parts[0] if parts else ""


def artist_matches(item, expected_artists):
    if not expected_artists:
        return True
    cand_artist = str((item or {}).get("artistName") or "").lower()
    cand_album = str((item or {}).get("albumName") or "").lower()
    cand_track = str((item or {}).get("trackName") or "").lower()
    for a in expected_artists:
        al = a.lower()
        if len(al) < 2:
            continue
        if al in cand_artist or cand_artist in al or al in cand_album or al in cand_track:
            return True
    return False


def query_exact(title, artist, target_dur):
    params = {"track_name": title, "artist_name": artist}
    if target_dur > 0:
        params["duration"] = int(round(target_dur))
    url = f"https://lrclib.net/api/get?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={"User-Agent": "NOVA-Shell/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=6) as resp:
            it = json.loads(resp.read().decode("utf-8", errors="replace"))
        if it and it.get("syncedLyrics"):
            return parse_lrc(it["syncedLyrics"])
    except Exception:
        pass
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
        # Reject mismatched versions/edits when track duration is known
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


def query_search(title, artist, target_dur, expected_artists=None):
    params = {"track_name": title}
    if artist:
        params["artist_name"] = artist
    url = f"https://lrclib.net/api/search?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={"User-Agent": "NOVA-Shell/1.0"})
    with urllib.request.urlopen(req, timeout=8) as resp:
        items = json.loads(resp.read().decode("utf-8", errors="replace"))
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

    # Never fetch vocal lyrics for instrumental / BGM / off-vocal / karaoke tracks
    if re.search(r"(?:^|[\s\(\[（【\-_])(?:instrumental|off[\s-]?vocal|karaoke|bgm|no[\s-]?vocal|minus[\s-]?one|inst\.)(?:$|[\s\)\]）】\-_])", raw_title, flags=re.I):
        print(json.dumps({"synced": []}))
        return

    os.makedirs(CACHE_DIR, exist_ok=True)
    dur_bucket = int(round(target_dur)) if target_dur > 0 else 0
    key = hashlib.sha1(f"v2|{raw_title.lower()}|{raw_artist.lower()}|{dur_bucket}".encode("utf-8")).hexdigest()[:16]
    cache_file = os.path.join(CACHE_DIR, key + ".json")

    if os.path.exists(cache_file):
        try:
            with open(cache_file, "r", encoding="utf-8") as f:
                data = f.read().strip()
                if data:
                    print(data)
                    return
        except OSError:
            pass

    synced = []
    t_clean = clean_title(raw_title)
    artists = split_artists(raw_artist)
    try:
        # 1. Exact duration-aware match against each artist token
        for a in artists:
            synced = query_exact(t_clean, a, target_dur)
            if synced:
                break
        # 2. Search with each artist token (verified against artist/album + duration <= 12s)
        if not synced:
            for a in artists:
                synced = query_search(t_clean, a, target_dur, expected_artists=artists)
                if synced:
                    break
        if not synced and t_clean != raw_title:
            for a in artists:
                synced = query_search(raw_title, a, target_dur, expected_artists=artists)
                if synced:
                    break
        # 3. Title-only search ONLY if artist/album still matches one of our artist tokens (or track has no artist)
        if not synced:
            synced = query_search(t_clean, "", target_dur, expected_artists=artists if artists else None)
    except Exception:
        pass

    payload = json.dumps({"synced": synced}, ensure_ascii=False, separators=(",", ":"))
    try:
        tmp = cache_file + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(payload)
        os.replace(tmp, cache_file)
    except OSError:
        pass

    print(payload)


if __name__ == "__main__":
    main()
