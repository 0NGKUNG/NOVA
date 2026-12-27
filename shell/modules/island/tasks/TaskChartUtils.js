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
    const maxPts = 36;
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

function drawMainChart(canvas, s1, c1, f1, s2, c2, f2, cap, gridRgba) {
    if (!canvas || canvas.width <= 0 || canvas.height <= 0) return;
    const ctx = canvas.getContext("2d");
    const w = canvas.width;
    const h = canvas.height;
    ctx.clearRect(0, 0, w, h);

    ctx.strokeStyle = gridRgba;
    ctx.lineWidth = 1;
    for (let g = 1; g <= 3; g++) {
        const gy = Math.round((h * g) / 4) + 0.5;
        ctx.beginPath();
        ctx.moveTo(0, gy);
        ctx.lineTo(w, gy);
        ctx.stroke();
    }
    for (let gx = 1; gx <= 5; gx++) {
        const x = Math.round((w * gx) / 6) + 0.5;
        ctx.beginPath();
        ctx.moveTo(x, 0);
        ctx.lineTo(x, h);
        ctx.stroke();
    }

    function drawSeries(vals, stroke, fill) {
        if (!vals || vals.length < 2) return;
        const maxV = Math.max(1, Number(cap || 100));
        const stepX = w / 35.0;
        const ox = Math.max(0, w - (vals.length - 1) * stepX);
        ctx.beginPath();
        for (let i = 0; i < vals.length; i++) {
            const x = ox + i * stepX;
            const norm = Math.max(0, Math.min(1, Number(vals[i] || 0) / maxV));
            const y = h - norm * (h - 6) - 3;
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
        }
        ctx.strokeStyle = stroke;
        ctx.lineWidth = 2.0;
        ctx.lineJoin = "round";
        ctx.stroke();
        ctx.lineTo(w, h);
        ctx.lineTo(ox, h);
        ctx.closePath();
        ctx.fillStyle = fill;
        ctx.fill();
    }

    if (s1) drawSeries(s1, c1, f1);
    if (s2) drawSeries(s2, c2, f2);
}
