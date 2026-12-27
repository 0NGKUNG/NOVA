.pragma library

// Shared Canvas sparkline & multi-series chart helpers for Task Manager views.

var HISTORY_LEN = 36;

function computeCap(arr, minCap, headroom) {
    var m = (minCap !== undefined && minCap > 0) ? minCap : 4.0;
    var h = (headroom !== undefined && headroom >= 1.0) ? headroom : 1.25;
    var mx = 0.0;
    if (arr && typeof arr.length === "number") {
        for (var i = 0; i < arr.length; i++) {
            var v = Number(arr[i] || 0);
            if (!isNaN(v) && v > mx) mx = v;
        }
    }
    return Math.max(m, mx * h);
}

function computeDualCap(arrA, arrB, minCap, headroom) {
    var cA = computeCap(arrA, minCap, headroom);
    var cB = computeCap(arrB, minCap, headroom);
    return Math.max(cA, cB);
}

function drawSparkline(ctx, w, h, data, cap, strokeColor, fillColor, lineWidth) {
    ctx.clearRect(0, 0, w, h);
    if (!data || data.length < 2 || w <= 2 || h <= 2) return;
    var denom = Math.max(0.001, Number(cap || 100));
    var n = data.length;
    var padTop = 2;
    var padBot = 2;
    var usableH = Math.max(1, h - padTop - padBot);
    var stepX = w / Math.max(1, n - 1);

    ctx.beginPath();
    for (var i = 0; i < n; i++) {
        var val = Math.max(0, Math.min(denom, Number(data[i] || 0)));
        var x = i * stepX;
        var y = padTop + usableH * (1.0 - val / denom);
        if (i === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
    }

    ctx.strokeStyle = strokeColor;
    ctx.lineWidth = lineWidth || 1.4;
    ctx.lineJoin = "round";
    ctx.lineCap = "round";
    ctx.stroke();

    if (fillColor) {
        ctx.lineTo(w, h);
        ctx.lineTo(0, h);
        ctx.closePath();
        ctx.fillStyle = fillColor;
        ctx.fill();
    }
}

function drawMultiSeries(ctx, w, h, seriesList, cap, gridColor, gridLines) {
    ctx.clearRect(0, 0, w, h);
    if (w <= 4 || h <= 4) return;
    var rows = (gridLines !== undefined && gridLines >= 0) ? gridLines : 4;

    if (gridColor && rows > 0) {
        ctx.strokeStyle = gridColor;
        ctx.lineWidth = 1;
        for (var g = 1; g < rows; g++) {
            var gy = Math.round((h * g) / rows) + 0.5;
            ctx.beginPath();
            ctx.moveTo(0, gy);
            ctx.lineTo(w, gy);
            ctx.stroke();
        }
    }

    if (!seriesList || !seriesList.length) return;
    var denom = Math.max(0.001, Number(cap || 100));
    var padTop = 3;
    var padBot = 2;
    var usableH = Math.max(1, h - padTop - padBot);

    for (var s = 0; s < seriesList.length; s++) {
        var ser = seriesList[s];
        var arr = ser && ser.data ? ser.data : null;
        if (!arr || arr.length < 2) continue;
        var n = arr.length;
        var stepX = w / Math.max(1, n - 1);

        ctx.beginPath();
        for (var i = 0; i < n; i++) {
            var v = Math.max(0, Math.min(denom, Number(arr[i] || 0)));
            var x = i * stepX;
            var y = padTop + usableH * (1.0 - v / denom);
            if (i === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
        }
        ctx.strokeStyle = ser.color;
        ctx.lineWidth = ser.lineWidth || 1.6;
        ctx.lineJoin = "round";
        ctx.lineCap = "round";
        ctx.stroke();

        if (ser.fill) {
            ctx.lineTo(w, h);
            ctx.lineTo(0, h);
            ctx.closePath();
            ctx.fillStyle = ser.fill;
            ctx.fill();
        }
    }
}
