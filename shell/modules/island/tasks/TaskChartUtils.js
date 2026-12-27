.pragma library

// Pure Canvas chart helpers shared by TaskSparkStrip and TaskPerformanceView.
// All colors are passed in by callers using Theme.toCanvasRgba(...).

function dynamicCap(vals, minCap, mult) {
    let m = Number(minCap || 1);
    const factor = (mult !== undefined && mult !== null) ? Number(mult) : 1.2;
    if (vals) {
        for (let i = 0; i < vals.length; i++) {
            const v = Number(vals[i] || 0);
            if (v > m) m = v;
        }
    }
    return m * factor;
}

function drawSpark(canvas, vals, cap, strokeRgba, fillRgba, clipRadius) {
    if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
    const ctx = canvas.getContext("2d");
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    if (!vals || vals.length < 2) return;

    const w = canvas.width;
    const h = canvas.height;
    const maxV = Math.max(1, Number(cap || 100));
    const maxPts = 60;
    const stepX = w / (maxPts - 1);
    const startX = Math.max(0, w - (vals.length - 1) * stepX);
    const useClip = Number(clipRadius || 0) > 0;
    const padY = useClip ? 2 : 1;
    const spanY = Math.max(1, h - (useClip ? 4 : 2));

    if (useClip) {
        ctx.save();
        const r = Math.min(Number(clipRadius), w / 2, h);
        ctx.beginPath();
        ctx.moveTo(0, 0);
        ctx.lineTo(w, 0);
        ctx.lineTo(w, h - r);
        ctx.arcTo(w, h, w - r, h, r);
        ctx.lineTo(r, h);
        ctx.arcTo(0, h, 0, h - r, r);
        ctx.closePath();
        ctx.clip();
    }

    ctx.beginPath();
    for (let i = 0; i < vals.length; i++) {
        const x = startX + i * stepX;
        const norm = Math.max(0, Math.min(1, Number(vals[i] || 0) / maxV));
        const y = h - norm * spanY - padY;
        if (i === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
    }
    ctx.strokeStyle = strokeRgba;
    ctx.lineWidth = useClip ? 1.6 : 1.3;
    ctx.lineJoin = "round";
    ctx.stroke();

    ctx.lineTo(w, h);
    ctx.lineTo(startX, h);
    ctx.closePath();
    ctx.fillStyle = fillRgba;
    ctx.fill();

    if (useClip) ctx.restore();
}

function computeStats(vals) {
    if (!vals || vals.length === 0) return { min: 0, max: 0, avg: 0 };
    let mn = Number(vals[0] || 0);
    let mx = mn;
    let sum = 0;
    for (let i = 0; i < vals.length; i++) {
        const v = Number(vals[i] || 0);
        if (v < mn) mn = v;
        if (v > mx) mx = v;
        sum += v;
    }
    return { min: mn, max: mx, avg: sum / vals.length };
}

function drawMainChart(canvas, s1, c1, f1, s2, c2, f2, cap, gridRgba, opts) {
    if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
    const ctx = canvas.getContext("2d");
    const w = canvas.width;
    const h = canvas.height;
    ctx.clearRect(0, 0, w, h);

    const padTop = (opts && opts.padTop !== undefined) ? Number(opts.padTop) : 22;
    const padBot = (opts && opts.padBottom !== undefined) ? Number(opts.padBottom) : 18;
    const plotH = Math.max(8, h - padTop - padBot);
    const baseY = padTop + plotH;

    ctx.save();
    ctx.strokeStyle = gridRgba;
    ctx.lineWidth = 1;
    if (typeof ctx.setLineDash === "function") ctx.setLineDash([3, 3]);
    for (let g = 0; g <= 2; g++) {
        const gy = Math.round(padTop + (plotH * g) / 2) + 0.5;
        ctx.beginPath();
        ctx.moveTo(0, gy);
        ctx.lineTo(w, gy);
        ctx.stroke();
    }
    if (typeof ctx.setLineDash === "function") ctx.setLineDash([]);
    ctx.restore();

    const maxPts = (opts && opts.maxPts) ? Number(opts.maxPts) : 60;
    const maxV = Math.max(1, Number(cap || 100));
    const stepX = w / Math.max(1, maxPts - 1);

    function pointPos(vals, idx) {
        const ox = Math.max(0, w - (vals.length - 1) * stepX);
        const x = ox + idx * stepX;
        const norm = Math.max(0, Math.min(1, Number(vals[idx] || 0) / maxV));
        const y = baseY - norm * plotH;
        return { x: x, y: y };
    }

    function drawSeries(vals, stroke, fillTop) {
        if (!vals || vals.length < 2) return;
        const ox = Math.max(0, w - (vals.length - 1) * stepX);

        ctx.beginPath();
        for (let i = 0; i < vals.length; i++) {
            const pt = pointPos(vals, i);
            if (i === 0) ctx.moveTo(pt.x, pt.y);
            else ctx.lineTo(pt.x, pt.y);
        }
        ctx.strokeStyle = stroke;
        ctx.lineWidth = 2.0;
        ctx.lineCap = "round";
        ctx.lineJoin = "round";
        ctx.stroke();

        ctx.lineTo(w, baseY);
        ctx.lineTo(ox, baseY);
        ctx.closePath();
        if (typeof ctx.createLinearGradient === "function") {
            const grad = ctx.createLinearGradient(0, padTop, 0, baseY);
            grad.addColorStop(0.0, fillTop);
            grad.addColorStop(1.0, "rgba(0,0,0,0)");
            ctx.fillStyle = grad;
        } else {
            ctx.fillStyle = fillTop;
        }
        ctx.fill();
    }

    if (s1) drawSeries(s1, c1, f1);
    if (s2) drawSeries(s2, c2, f2);

    if (opts && Array.isArray(opts.spikeIndices) && s1 && s1.length > 0) {
        const sCol = opts.spikeColor || c1;
        for (let k = 0; k < opts.spikeIndices.length; k++) {
            const si = opts.spikeIndices[k];
            if (si < 0 || si >= s1.length) continue;
            const useS2 = !!(s2 && si < s2.length && Number(s2[si] || 0) > Number(s1[si] || 0));
            const spt = useS2 ? pointPos(s2, si) : pointPos(s1, si);
            ctx.beginPath();
            ctx.arc(spt.x, spt.y, 2.5, 0, Math.PI * 2);
            ctx.fillStyle = useS2 ? c2 : sCol;
            ctx.fill();
        }
    }

    if (opts && opts.activeIdx !== undefined && opts.activeIdx >= 0 && s1 && opts.activeIdx < s1.length) {
        const ai = opts.activeIdx;
        const p1 = pointPos(s1, ai);
        ctx.strokeStyle = opts.guideColor || gridRgba;
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.moveTo(Math.round(p1.x) + 0.5, padTop);
        ctx.lineTo(Math.round(p1.x) + 0.5, baseY);
        ctx.stroke();

        ctx.beginPath();
        ctx.arc(p1.x, p1.y, 5.5, 0, Math.PI * 2);
        ctx.fillStyle = f1;
        ctx.fill();

        ctx.beginPath();
        ctx.arc(p1.x, p1.y, 3.0, 0, Math.PI * 2);
        ctx.fillStyle = c1;
        ctx.fill();

        if (s2 && ai < s2.length) {
            const p2 = pointPos(s2, ai);
            ctx.beginPath();
            ctx.arc(p2.x, p2.y, 5.0, 0, Math.PI * 2);
            ctx.fillStyle = f2;
            ctx.fill();

            ctx.beginPath();
            ctx.arc(p2.x, p2.y, 2.8, 0, Math.PI * 2);
            ctx.fillStyle = c2;
            ctx.fill();
        }
    }
}
