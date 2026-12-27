import QtQuick
import "../../config"
import "../../services"

// Extracts a 3-color palette from the current track's album art and publishes it to MediaViz
// so the collapsed notch bars match the song. Fixed HiDPI sampling via canvasSize: 24x24
// and artUrl-only caching to avoid redundant reloads across tracks on the same album.
Item {
    id: pal
    width: 0
    height: 0

    readonly property var pl: MediaViz.activePlayer
    property bool _directArtFailed: false
    property string _loadedUrl: ""

    readonly property string directArtUrl: {
        if (!pl) return "";
        const d = pl.trackArtUrl ? String(pl.trackArtUrl).trim() : "";
        if (d.length > 0) return d;
        const meta = pl.metadata;
        if (meta && meta["mpris:artUrl"]) {
            const m = String(meta["mpris:artUrl"]).trim();
            if (m.length > 0) return m;
        }
        return "";
    }
    readonly property string fallbackArtUrl: (pl && pl.metadata) ? MediaArtService.extractYoutubeFallback(pl.metadata["xesam:url"]) : ""
    readonly property string artUrl: (!_directArtFailed && directArtUrl.length > 0) ? directArtUrl : fallbackArtUrl

    onPlChanged: _directArtFailed = false
    onDirectArtUrlChanged: _directArtFailed = false
    onArtUrlChanged: sync(false)
    Component.onCompleted: sync(false)

    function hslToColor(h, s, l) {
        const hh = ((h % 360) + 360) % 360;
        const c = (1 - Math.abs(2 * l - 1)) * s;
        const x = c * (1 - Math.abs(((hh / 60) % 2) - 1));
        const m = l - c / 2;
        let r = 0, g = 0, b = 0;
        if (hh < 60) { r = c; g = x; }
        else if (hh < 120) { r = x; g = c; }
        else if (hh < 180) { g = c; b = x; }
        else if (hh < 240) { g = x; b = c; }
        else if (hh < 300) { r = x; b = c; }
        else { r = c; b = x; }
        return Qt.rgba(
            Math.max(0, Math.min(1, r + m)),
            Math.max(0, Math.min(1, g + m)),
            Math.max(0, Math.min(1, b + m)),
            1.0
        );
    }

    function resetDefault() {
        MediaViz.isMonochromeArt = false;
        MediaViz.artCol1 = Theme.accent;
        MediaViz.artCol2 = Theme.lavender;
        MediaViz.artCol3 = Theme.pink;
    }

    function resetMono() {
        MediaViz.isMonochromeArt = true;
        const white = Theme.alpha(Theme.textPrimary, 0.96);
        MediaViz.artCol1 = white;
        MediaViz.artCol2 = white;
        MediaViz.artCol3 = white;
    }

    function sync(force) {
        const url = pal.artUrl;
        if (!url) {
            if (_loadedUrl) { cv.unloadImage(_loadedUrl); _loadedUrl = ""; }
            resetDefault();
            return;
        }
        if (_loadedUrl && _loadedUrl === url && !force) {
            if (cv.isImageLoaded(url)) cv.requestPaint();
            return;
        }
        if (_loadedUrl && (_loadedUrl !== url || force)) cv.unloadImage(_loadedUrl);
        _loadedUrl = url;
        if (!force && cv.isImageLoaded(url)) cv.requestPaint();
        else cv.loadImage(url, Qt.size(48, 48));
    }

    Canvas {
        id: cv
        width: 24
        height: 24
        canvasSize: Qt.size(24, 24)
        opacity: 0

        onAvailableChanged: {
            const url = pal._loadedUrl;
            if (!available || !url) return;
            if (cv.isImageLoaded(url)) requestPaint();
            else if (!cv.isImageLoading(url)) cv.loadImage(url, Qt.size(48, 48));
        }

        onImageLoaded: {
            const url = pal._loadedUrl;
            if (!url || cv.isImageError(url)) {
                if (!pal._directArtFailed && pal.directArtUrl.length > 0 && url === pal.directArtUrl && pal.fallbackArtUrl.length > 0)
                    pal._directArtFailed = true;
                else
                    pal.resetDefault();
            } else {
                requestPaint();
            }
        }

        onPaint: {
            const url = pal._loadedUrl;
            if (!url || !cv.isImageLoaded(url)) return;
            try {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, 24, 24);
                ctx.drawImage(url, 0, 0, 24, 24);
                const data = ctx.getImageData(0, 0, 24, 24).data;

                const buckets = [];
                for (let bi = 0; bi < 12; bi++) buckets.push({ w: 0, sSum: 0, lSum: 0, cosSum: 0, sinSum: 0 });
                let colorfulCount = 0;

                for (let p = 0; p < data.length; p += 4) {
                    if (data[p + 3] < 128) continue;
                    const r = data[p] / 255.0, g = data[p + 1] / 255.0, b = data[p + 2] / 255.0;
                    const mx = Math.max(r, g, b), mn = Math.min(r, g, b);
                    const l = (mx + mn) * 0.5, d = mx - mn;
                    if (d < 0.001) continue;
                    const s = l > 0.5 ? d / (2.0 - mx - mn) : d / (mx + mn);
                    if (s < 0.16 || l < 0.10 || l > 0.90) continue;

                    let h;
                    if (mx === r) h = ((g - b) / d + (g < b ? 6 : 0)) * 60.0;
                    else if (mx === g) h = ((b - r) / d + 2) * 60.0;
                    else h = ((r - g) / d + 4) * 60.0;

                    const weight = s * s * Math.max(0.2, 1.0 - Math.abs(l - 0.5) * 1.4);
                    const bk = buckets[Math.floor(h / 30.0) % 12];
                    const rad = h * Math.PI / 180.0;
                    bk.w += weight;
                    bk.sSum += s * weight;
                    bk.lSum += l * weight;
                    bk.cosSum += Math.cos(rad) * weight;
                    bk.sinSum += Math.sin(rad) * weight;
                    colorfulCount++;
                }

                if (colorfulCount < 18) { pal.resetMono(); return; }

                const sorted = [];
                for (let i = 0; i < 12; i++) {
                    const bk = buckets[i];
                    if (bk.w > 0) {
                        sorted.push({
                            h: ((Math.atan2(bk.sinSum, bk.cosSum) * 180.0 / Math.PI) + 360.0) % 360.0,
                            s: bk.sSum / bk.w, l: bk.lSum / bk.w, w: bk.w
                        });
                    }
                }
                sorted.sort((x, y) => y.w - x.w);

                const hueDist = (a, b) => { const df = Math.abs(a - b) % 360.0; return df > 180.0 ? 360.0 - df : df; };
                const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));

                const c0 = sorted[0];
                let c1 = null, c2 = null;
                for (let i = 1; i < sorted.length; i++) {
                    const cand = sorted[i];
                    if (!c1 && hueDist(cand.h, c0.h) >= 30 && cand.w >= c0.w * 0.18) c1 = cand;
                    else if (c1 && !c2 && hueDist(cand.h, c0.h) >= 30 && hueDist(cand.h, c1.h) >= 30 && cand.w >= c0.w * 0.15) { c2 = cand; break; }
                }

                let stop1, stop2, stop3;
                if (c1 && c2) {
                    stop1 = c1; stop2 = c0; stop3 = c2;
                } else if (c1) {
                    stop1 = c0;
                    if (hueDist(c0.h, c1.h) > 75) {
                        stop2 = { h: c0.h, s: c0.s * 0.65, l: Math.min(0.86, c0.l + 0.14) };
                    } else {
                        stop2 = { h: (c0.h + c1.h) * 0.5, s: (c0.s + c1.s) * 0.5, l: (c0.l + c1.l) * 0.5 };
                        if (hueDist(c0.h, c1.h) !== Math.abs(c0.h - c1.h)) stop2.h = ((c0.h + c1.h + 360.0) * 0.5) % 360.0;
                    }
                    stop3 = c1;
                } else {
                    stop1 = { h: c0.h - 18, s: c0.s, l: c0.l };
                    stop2 = c0;
                    stop3 = { h: c0.h + 18, s: c0.s, l: c0.l };
                }

                MediaViz.isMonochromeArt = false;
                MediaViz.artCol1 = pal.hslToColor(stop1.h, clamp(stop1.s, 0.36, 0.72), clamp(stop1.l, 0.68, 0.80));
                MediaViz.artCol2 = pal.hslToColor(stop2.h, clamp(stop2.s, 0.36, 0.72), clamp(stop2.l, 0.70, 0.84));
                MediaViz.artCol3 = pal.hslToColor(stop3.h, clamp(stop3.s, 0.36, 0.72), clamp(stop3.l, 0.68, 0.80));
            } catch (e) {
                pal.resetDefault();
            }
        }
    }
}
