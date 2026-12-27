#!/usr/bin/env python3
"""Smartly detect and crop flat frame/border/letterbox regions around album artwork.

Handles:
- Solid black/white/colored letterbox or pillarbox bars
- Two-tone poster frames (e.g. dark header bar + mauve/white title panel at bottom)
- Thin outer bezels and rounded-corner outline borders with small header/footer text

Leaves normal full-bleed album covers untouched.

Usage: crop-art-border.py <file://path or /path/to/image>
Prints: file:// URL to cached cropped PNG (or original URL unchanged).
"""

import hashlib
import os
import subprocess
import sys
import tempfile
import urllib.parse
from pathlib import Path

from _nova_common import log_err, prune_cache_dir, xdg_cache_dir

CACHE_DIR = xdg_cache_dir("nova-art-crops")
ALGO_VER = "v3"
MAX_IMAGE_BYTES = 25 * 1024 * 1024
MAGICK_LIMITS = ["-limit", "memory", "128MiB", "-limit", "area", "32MP", "-limit", "time", "5"]


def to_local_path(raw: str) -> str:
    s = (raw or "").strip()
    if s.startswith("file://"):
        parsed = urllib.parse.urlparse(s)
        return urllib.parse.unquote(parsed.path)
    return s


def to_file_url(path: str) -> str:
    return "file://" + urllib.parse.quote(path)


def identify_size(path: str):
    out = subprocess.check_output(
        ["magick", "identify"] + MAGICK_LIMITS + ["-auto-orient", "-format", "%w %h", "--", path + "[0]"],
        stderr=subprocess.DEVNULL,
        text=True,
        timeout=4,
    ).strip()
    w, h = out.split()
    return int(w), int(h)


def load_rgb_small(path: str, max_dim: int = 180):
    import numpy as np

    w, h = identify_size(path)
    scale = min(1.0, max_dim / float(max(w, h)))
    sw = max(24, int(round(w * scale)))
    sh = max(24, int(round(h * scale)))
    raw = subprocess.check_output(
        ["magick"] + MAGICK_LIMITS + [
            path + "[0]",
            "-auto-orient", "-alpha", "remove", "-background", "#000000",
            "-resize", f"{sw}x{sh}!", "-depth", "8", "rgb:-",
        ],
        stderr=subprocess.DEVNULL,
        timeout=5,
    )
    arr = np.frombuffer(raw, dtype=np.uint8).reshape((sh, sw, 3)).astype(np.float32)
    return arr, w, h


def detect_art_crop(img):
    import numpy as np

    def dominant_color(pixels):
        q = (pixels // 16).astype(np.int32)
        keys = (q[:, 0] << 8) | (q[:, 1] << 4) | q[:, 2]
        vals, counts = np.unique(keys, return_counts=True)
        best = vals[np.argmax(counts)]
        return np.median(pixels[keys == best], axis=0)

    def match_fraction(block, ref_color, tol: float = 28.0) -> float:
        return float(np.mean(np.linalg.norm(block - ref_color, axis=-1) <= tol))

    def line_match_fracs(arr, ref_color, axis: int, tol: float = 28.0):
        return np.mean(np.linalg.norm(arr - ref_color, axis=-1) <= tol, axis=axis)

    def scan_border_run(fracs, from_end: bool, threshold: float, max_px: int, max_gap: int = 0) -> int:
        n = len(fracs)
        limit = min(n, max_px)
        seq = fracs[::-1] if from_end else fracs
        last_good = 0
        gap = 0
        for i in range(limit):
            if seq[i] >= threshold:
                last_good = i + 1
                gap = 0
            else:
                gap += 1
                if gap > max_gap:
                    break
        return last_good

    def strip_thin_outer_bezel(arr):
        sh, sw, _ = arr.shape
        max_y = int(sh * 0.12)
        max_x = int(sw * 0.12)

        def peel(edge_slice, get_fracs, from_end, limit):
            ref = dominant_color(edge_slice.reshape(-1, 3))
            if match_fraction(edge_slice.reshape(-1, 3), ref, 26.0) < 0.72:
                return 0
            return scan_border_run(get_fracs(ref), from_end, 0.70, limit, max_gap=1)

        top = peel(arr[:2, :], lambda c: line_match_fracs(arr, c, 1, 26.0), False, max_y)
        bot = peel(arr[-2:, :], lambda c: line_match_fracs(arr, c, 1, 26.0), True, max_y)
        lft = peel(arr[:, :2], lambda c: line_match_fracs(arr, c, 0, 26.0), False, max_x)
        rgt = peel(arr[:, -2:], lambda c: line_match_fracs(arr, c, 0, 26.0), True, max_x)
        return lft, top, sw - rgt, sh - bot

    def detect_side_panel(cur, side: str) -> int:
        ch, cw, _ = cur.shape
        if side == "top":
            band = cur[:max(3, int(ch * 0.10)), :]
            max_px = int(ch * 0.44)
            axis, from_end = 1, False
        elif side == "bot":
            band = cur[min(ch - 3, int(ch * 0.88)):, :]
            max_px = int(ch * 0.50)
            axis, from_end = 1, True
        elif side == "lft":
            band = cur[:, :max(3, int(cw * 0.08))]
            max_px = int(cw * 0.28)
            axis, from_end = 0, False
        else:
            band = cur[:, min(cw - 3, int(cw * 0.92)):]
            max_px = int(cw * 0.28)
            axis, from_end = 0, True

        ref = dominant_color(band.reshape(-1, 3))
        if match_fraction(band.reshape(-1, 3), ref, 30.0) < 0.52:
            return 0

        fracs = line_match_fracs(cur, ref, axis=axis, tol=34.0)
        seq = fracs[::-1] if from_end else fracs
        start_idx = 0
        while start_idx < min(3, max_px) and seq[start_idx] < 0.40:
            start_idx += 1
        if start_idx >= max_px or seq[start_idx] < 0.56:
            return 0

        last_good = start_idx
        gap = 0
        max_gap = max(2, int((ch if axis == 1 else cw) * (0.105 if side in ("top", "bot") else 0.05)))
        i = start_idx
        while i < min(len(seq), max_px):
            if seq[i] >= 0.56:
                last_good = i + 1
                gap = 0
            else:
                gap += 1
                if gap > max_gap:
                    break
            i += 1

        if last_good < 4:
            return 0
        if side == "top":
            slc = cur[:last_good, :]
        elif side == "bot":
            slc = cur[ch - last_good:, :]
        elif side == "lft":
            slc = cur[:, :last_good]
        else:
            slc = cur[:, cw - last_good:]

        if match_fraction(slc.reshape(-1, 3), ref, 38.0) < 0.58:
            return 0
        return last_good

    sh, sw, _ = img.shape
    x0, y0, x1, y1 = strip_thin_outer_bezel(img)

    cur = img[y0:y1, x0:x1]
    ch, cw, _ = cur.shape
    if ch < 20 or cw < 20:
        return None

    t = detect_side_panel(cur, "top")
    b = detect_side_panel(cur, "bot")
    vy0 = min(ch - 10, t)
    vy1 = max(vy0 + 10, ch - b)
    vcur = cur[vy0:vy1, :]
    l = detect_side_panel(vcur, "lft")
    r = detect_side_panel(vcur, "rgt")

    vsub = vcur[:, l:max(l + 10, cw - r)]
    if vsub.shape[1] >= 16:
        vx0, _, vx1, _ = strip_thin_outer_bezel(vsub)
        l += vx0
        r += (vsub.shape[1] - vx1)

    nx0 = x0 + l
    ny0 = y0 + t
    nx1 = x1 - r
    ny1 = y1 - b

    nh, nw = ny1 - ny0, nx1 - nx0
    if nh < sh * 0.28 or nw < sw * 0.30:
        return None
    area_kept = (nh * nw) / float(sh * sw)
    if area_kept < 0.26 or area_kept > 0.94:
        return None

    removed_top = ny0 / float(sh)
    removed_bot = (sh - ny1) / float(sh)
    removed_lft = nx0 / float(sw)
    removed_rgt = (sw - nx1) / float(sw)

    if (
        max(removed_top, removed_bot, removed_lft, removed_rgt) < 0.08
        and (removed_top + removed_bot) < 0.11
        and (removed_lft + removed_rgt) < 0.11
    ):
        return None

    inner = img[ny0:ny1, nx0:nx1]
    inner_std = float(np.mean(np.std(inner, axis=(0, 1))))
    inner_grad = float(np.mean(np.abs(np.diff(inner, axis=1)))) + float(np.mean(np.abs(np.diff(inner, axis=0))))
    if inner_std < 26.0 and inner_grad < 14.0:
        return None

    inset_y = max(1, int(round(sh * 0.012)))
    inset_x = max(1, int(round(sw * 0.012)))
    if ny0 > 0:
        ny0 = min(ny1 - 10, ny0 + inset_y)
    if ny1 < sh:
        ny1 = max(ny0 + 10, ny1 - inset_y)
    if nx0 > 0:
        nx0 = min(nx1 - 10, nx0 + inset_x)
    if nx1 < sw:
        nx1 = max(nx0 + 10, nx1 - inset_x)

    fx0, fy0, fx1, fy1 = nx0 / float(sw), ny0 / float(sh), nx1 / float(sw), ny1 / float(sh)
    if (fx1 - fx0) < 0.28 or (fy1 - fy0) < 0.25:
        return None
    return fx0, fy0, fx1, fy1


def main():
    if len(sys.argv) < 2:
        return
    raw_url = sys.argv[1].strip()
    if not raw_url:
        return
    if not (raw_url.startswith("file://") or raw_url.startswith("/")):
        print(raw_url)
        return

    src = os.path.realpath(to_local_path(raw_url))
    if not os.path.isfile(src):
        print(raw_url)
        return

    try:
        st = os.stat(src)
    except OSError:
        print(raw_url)
        return
    if st.st_size == 0 or st.st_size > MAX_IMAGE_BYTES:
        print(to_file_url(src))
        return

    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    key_raw = f"{ALGO_VER}|{src}|{st.st_size}|{st.st_mtime_ns}"
    digest = hashlib.sha1(key_raw.encode("utf-8")).hexdigest()[:18]
    out_png = CACHE_DIR / f"{digest}.png"
    nocrop_flag = CACHE_DIR / f"{digest}.nocrop"

    # Cache check runs BEFORE importing numpy
    if out_png.is_file():
        print(to_file_url(str(out_png)))
        return
    if nocrop_flag.is_file():
        print(to_file_url(src))
        return

    try:
        arr, ow, oh = load_rgb_small(src, 180)
        box = detect_art_crop(arr)
    except Exception as exc:
        log_err(f"crop analysis failed for {src}: {exc}")
        print(to_file_url(src))
        return

    if not box:
        try:
            nocrop_flag.write_text("", encoding="utf-8")
            prune_cache_dir(CACHE_DIR, max_files=200, max_bytes=50 * 1024 * 1024)
        except OSError as exc:
            log_err(f"nocrop marker failed: {exc}")
        print(to_file_url(src))
        return

    fx0, fy0, fx1, fy1 = box
    cx = max(0, int(round(fx0 * ow)))
    cy = max(0, int(round(fy0 * oh)))
    cw = max(16, int(round((fx1 - fx0) * ow)))
    ch = max(16, int(round((fy1 - fy0) * oh)))
    if cx + cw > ow:
        cw = ow - cx
    if cy + ch > oh:
        ch = oh - cy

    tmp_path = ""
    try:
        with tempfile.NamedTemporaryFile(dir=CACHE_DIR, prefix=f"{digest}.", suffix=".tmp.png", delete=False) as tf:
            tmp_path = tf.name
        subprocess.check_call(
            ["magick"] + MAGICK_LIMITS + [
                src + "[0]", "-auto-orient", "-crop", f"{cw}x{ch}+{cx}+{cy}", "+repage", tmp_path,
            ],
            stderr=subprocess.DEVNULL,
            timeout=6,
        )
        os.replace(tmp_path, out_png)
        tmp_path = ""
        prune_cache_dir(CACHE_DIR, max_files=200, max_bytes=50 * 1024 * 1024)
        print(to_file_url(str(out_png)))
    except Exception as exc:
        log_err(f"crop render failed for {src}: {exc}")
        if tmp_path:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
        print(to_file_url(src))


if __name__ == "__main__":
    main()
