.pragma library

// Pure Canvas 2D drawing helpers for NOVA's native Screenshot Annotator.
// Zero QML imports and zero hardcoded hex colors — callers pass RGBA strings from Theme.

function toolIndex(t) {
    if (t === "box") return 1;
    if (t === "pen") return 2;
    if (t === "highlighter") return 3;
    if (t === "blur") return 4;
    if (t === "text") return 5;
    return 0;
}

function toolLabel(t) {
    if (t === "box") return "Box";
    if (t === "pen") return "Pen";
    if (t === "highlighter") return "Highlighter";
    if (t === "blur") return "Blur";
    if (t === "text") return "Text";
    return "Arrow";
}

function drawSmoothStroke(ctx, pts, w, h) {
    if (pts.length === 1) {
        ctx.beginPath();
        ctx.arc(pts[0].x * w, pts[0].y * h, ctx.lineWidth * 0.5, 0, Math.PI * 2);
        ctx.fill();
        return;
    }
    ctx.beginPath();
    ctx.moveTo(pts[0].x * w, pts[0].y * h);
    if (pts.length === 2) {
        ctx.lineTo(pts[1].x * w, pts[1].y * h);
    } else {
        for (let i = 1; i < pts.length - 1; i++) {
            const midX = ((pts[i].x + pts[i + 1].x) * 0.5) * w;
            const midY = ((pts[i].y + pts[i + 1].y) * 0.5) * h;
            ctx.quadraticCurveTo(pts[i].x * w, pts[i].y * h, midX, midY);
        }
        const last = pts[pts.length - 1];
        ctx.lineTo(last.x * w, last.y * h);
    }
    ctx.stroke();
}

function drawShape(ctx, s, w, h, isDraft, samplePixels, sampleW, sampleH, colors) {
    if (!s) return;
    ctx.save();
    if (s.kind === "box") {
        const x0 = Math.min(s.x0, s.x1) * w;
        const y0 = Math.min(s.y0, s.y1) * h;
        const rw = Math.abs(s.x1 - s.x0) * w;
        const rh = Math.abs(s.y1 - s.y0) * h;
        ctx.strokeStyle = s.color;
        ctx.lineWidth = s.size;
        ctx.lineJoin = "round";
        ctx.strokeRect(x0, y0, rw, rh);
    } else if (s.kind === "arrow") {
        const ax = s.x0 * w;
        const ay = s.y0 * h;
        const bx = s.x1 * w;
        const by = s.y1 * h;
        const angle = Math.atan2(by - ay, bx - ax);
        const head = Math.max(11, s.size * 3.6);
        const spread = Math.PI / 6.5;
        ctx.strokeStyle = s.color;
        ctx.fillStyle = s.color;
        ctx.lineWidth = s.size;
        ctx.lineCap = "round";
        ctx.beginPath();
        ctx.moveTo(ax, ay);
        ctx.lineTo(bx - Math.cos(angle) * head * 0.65, by - Math.sin(angle) * head * 0.65);
        ctx.stroke();

        ctx.beginPath();
        ctx.moveTo(bx, by);
        ctx.lineTo(bx - head * Math.cos(angle - spread), by - head * Math.sin(angle - spread));
        ctx.lineTo(bx - head * Math.cos(angle + spread), by - head * Math.sin(angle + spread));
        ctx.closePath();
        ctx.fill();
    } else if (s.kind === "pen" && Array.isArray(s.points) && s.points.length > 0) {
        ctx.strokeStyle = s.color;
        ctx.fillStyle = s.color;
        ctx.lineWidth = s.size;
        ctx.lineCap = "round";
        ctx.lineJoin = "round";
        drawSmoothStroke(ctx, s.points, w, h);
    } else if (s.kind === "highlighter" && Array.isArray(s.points) && s.points.length > 0) {
        ctx.globalAlpha = 0.36;
        ctx.strokeStyle = s.color;
        ctx.fillStyle = s.color;
        ctx.lineWidth = s.size * 3.4;
        ctx.lineCap = "round";
        ctx.lineJoin = "round";
        drawSmoothStroke(ctx, s.points, w, h);
    } else if (s.kind === "blur") {
        const nx0 = Math.min(s.x0, s.x1);
        const ny0 = Math.min(s.y0, s.y1);
        const nx1 = Math.max(s.x0, s.x1);
        const ny1 = Math.max(s.y0, s.y1);
        const rx = nx0 * w;
        const ry = ny0 * h;
        const rw = (nx1 - nx0) * w;
        const rh = (ny1 - ny0) * h;
        if (rw >= 2 && rh >= 2) {
            if (samplePixels && sampleW > 0 && sampleH > 0) {
                const block = Math.max(8, Math.round(s.size * 2.8));
                for (let py = ry; py < ry + rh; py += block) {
                    const bh = Math.min(block, ry + rh - py);
                    for (let px = rx; px < rx + rw; px += block) {
                        const bw = Math.min(block, rx + rw - px);
                        const cx = Math.min(sampleW - 1, Math.max(0, Math.floor(((px + bw * 0.5) / w) * sampleW)));
                        const cy = Math.min(sampleH - 1, Math.max(0, Math.floor(((py + bh * 0.5) / h) * sampleH)));
                        const off = (cy * sampleW + cx) * 4;
                        const r = samplePixels[off];
                        const g = samplePixels[off + 1];
                        const b = samplePixels[off + 2];
                        ctx.fillStyle = "rgb(" + r + "," + g + "," + b + ")";
                        ctx.fillRect(px, py, bw + 0.5, bh + 0.5);
                    }
                }
            } else {
                ctx.fillStyle = colors.blurFallback;
                ctx.fillRect(rx, ry, rw, rh);
            }
            if (isDraft) {
                ctx.save();
                ctx.setLineDash([4, 4]);
                ctx.lineWidth = 1;
                ctx.strokeStyle = colors.draftStroke;
                ctx.strokeRect(rx + 0.5, ry + 0.5, Math.max(0, rw - 1), Math.max(0, rh - 1));
                ctx.restore();
            }
        }
    } else if (s.kind === "text" && s.text) {
        const fsize = Math.round(14 + s.size * 2.2);
        ctx.font = "600 " + fsize + "px sans-serif";
        ctx.textBaseline = "top";
        ctx.lineWidth = 3.5;
        ctx.strokeStyle = colors.textStroke;
        ctx.strokeText(s.text, s.x * w, s.y * h);
        ctx.fillStyle = s.color;
        ctx.fillText(s.text, s.x * w, s.y * h);
    }
    ctx.restore();
}
