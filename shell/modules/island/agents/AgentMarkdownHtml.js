.pragma library

// Lightweight Markdown -> Qt RichText HTML converter tailored for Qt 6 QTextDocument.
// Avoids regex lookbehinds so Qt V4 JS engine executes cleanly.
// All colors are passed via opts (from Theme.mdHtmlColors()).

function escapeHtml(s) {
    return String(s || "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;");
}

function isSafeUrl(url) {
    const u = String(url || "").trim().toLowerCase();
    return u.indexOf("https://") === 0
        || u.indexOf("http://") === 0
        || u.indexOf("mailto:") === 0;
}

function formatInline(raw, palette) {
    let s = String(raw || "");
    if (!s) return "";
    const sc = String(palette.strongColor || "");
    const lc = String(palette.linkColor || "");
    const ic = String(palette.inlineCodeColor || "");
    const icBg = String(palette.inlineCodeBg || "");

    // 1. Stash inline code spans as placeholder tokens
    const codeTokens = [];
    s = s.replace(/`([^`\n]+)`/g, function(_, code) {
        const idx = codeTokens.length;
        codeTokens.push(escapeHtml(code));
        return "\u0000C" + idx + "\u0000";
    });

    // 2. Escape remaining HTML entities
    s = escapeHtml(s);

    // 3. Convert Markdown links and stash HTML anchors BEFORE emphasis regexes
    // so URLs containing `_` or `*` cannot be corrupted by <i>/<b>/<s> injection.
    const linkTokens = [];
    s = s.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, function(_, label, href) {
        const restoredLabel = label.replace(/\u0000C(\d+)\u0000/g, function(__, i) {
            return "<span style=\"font-family:'JetBrainsMono Nerd Font'; font-size:11px; color:" + lc + ";\">" + codeTokens[Number(i)] + "</span>";
        });
        if (!isSafeUrl(href)) return restoredLabel;
        const idx = linkTokens.length;
        linkTokens.push("<a href=\"" + href + "\" style=\"color:" + lc + "; text-decoration:none;\">" + restoredLabel + "</a>");
        return "\u0000L" + idx + "\u0000";
    });

    // 4. Bold (**text**)
    s = s.replace(/\*\*([^\n*]+?)\*\*/g, "<b style=\"color:" + sc + ";\">$1</b>");

    // 5. Strikethrough (~~text~~)
    s = s.replace(/~~([^\n~]+?)~~/g, "<s>$1</s>");

    // 6. Italic (*text*)
    s = s.replace(/\*([^\n*]+?)\*/g, "<i>$1</i>");

    // 7. Word-boundary italic (_text_) — never italicize snake_case_identifiers
    s = s.replace(/(^|[\s(\["'])_([^_\n]+?)_(?=$|[\s.,;:!?)\]"'])/g, "$1<i>$2</i>");

    // 8. Restore stashed link tokens and remaining inline code tokens
    s = s.replace(/\u0000L(\d+)\u0000/g, function(_, i) {
        return linkTokens[Number(i)];
    });
    s = s.replace(/\u0000C(\d+)\u0000/g, function(_, i) {
        return "<span style=\"font-family:'JetBrainsMono Nerd Font'; font-size:11px; color:" + ic + "; background-color:" + icBg + ";\">&nbsp;" + codeTokens[Number(i)] + "&nbsp;</span>";
    });

    return s;
}

function splitTableRow(line) {
    let t = String(line || "").trim();
    if (t.charAt(0) === "|") t = t.slice(1);
    if (t.charAt(t.length - 1) === "|") t = t.slice(0, -1);
    return t.split("|").map(function(cell) { return cell.trim(); });
}

function isTableSeparator(line) {
    const t = String(line || "").trim();
    if (t.indexOf("|") === -1) return false;
    return /^\|?[\s:-]+\|[\s|:-]*$/.test(t) && t.indexOf("-") !== -1;
}

function parseTableAlignments(sepLine) {
    return splitTableRow(sepLine).map(function(cell) {
        const left = cell.charAt(0) === ":";
        const right = cell.charAt(cell.length - 1) === ":";
        if (left && right) return "center";
        if (right) return "right";
        return "left";
    });
}

function renderTable(headerLine, sepLine, bodyLines, isFirst, palette) {
    const headers = splitTableRow(headerLine);
    const aligns = parseTableAlignments(sepLine);
    const bc = String(palette.bodyColor || "");
    const thFg = String(palette.tableHeaderText || "");
    const thBg = String(palette.tableHeaderBg || "");
    const stripeBg = String(palette.tableStripeBg || "");
    const mt = isFirst ? "0px" : "6px";
    let html = "<table width=\"100%\" cellspacing=\"0\" cellpadding=\"5\" border=\"0\" style=\"margin-top:" + mt + "; margin-bottom:6px;\">";
    html += "<tr>";
    for (let c = 0; c < headers.length; c++) {
        const al = aligns[c] || "left";
        html += "<th align=\"" + al + "\" style=\"color:" + thFg + "; font-weight:600; font-size:11px; background-color:" + thBg + "; padding:5px 8px;\">" + formatInline(headers[c], palette) + "</th>";
    }
    html += "</tr>";
    for (let r = 0; r < bodyLines.length; r++) {
        const cells = splitTableRow(bodyLines[r]);
        const bg = (r % 2 === 0) ? (" background-color:" + stripeBg + ";") : "";
        html += "<tr>";
        for (let c = 0; c < Math.max(headers.length, cells.length); c++) {
            const al = aligns[c] || "left";
            const val = c < cells.length ? cells[c] : "";
            html += "<td align=\"" + al + "\" style=\"color:" + bc + "; font-size:11.5px; padding:5px 8px;" + bg + "\">" + formatInline(val, palette) + "</td>";
        }
        html += "</tr>";
    }
    html += "</table>";
    return html;
}

function toRichHtml(md, opts) {
    const raw = String(md || "").replace(/\r\n/g, "\n");
    if (!raw.trim()) return "";
    const palette = opts || {};
    const sc = String(palette.strongColor || "");
    const hrBg = String(palette.hrBg || "");
    const quoteColor = String(palette.quoteColor || "");

    const lines = raw.split("\n");
    const blocks = [];
    let i = 0;

    while (i < lines.length) {
        const line = lines[i];
        const trimmed = line.trim();

        // Skip blank lines
        if (!trimmed) {
            i++;
            continue;
        }

        const isFirst = blocks.length === 0;

        // Horizontal rule
        if (/^([-*_])\1{2,}$/.test(trimmed)) {
            blocks.push("<p style=\"margin-top:" + (isFirst ? "0px" : "6px") + "; margin-bottom:6px; font-size:2px; background-color:" + hrBg + ";\">&nbsp;</p>");
            i++;
            continue;
        }

        // Heading (# .. ####)
        const hm = trimmed.match(/^(#{1,4})\s+(.*)$/);
        if (hm) {
            const lvl = hm[1].length;
            const sz = lvl === 1 ? "15px" : (lvl === 2 ? "13.5px" : (lvl === 3 ? "12.5px" : "12px"));
            const mt = isFirst ? "0px" : "8px";
            blocks.push("<p style=\"margin-top:" + mt + "; margin-bottom:3px; font-size:" + sz + "; font-weight:600; color:" + sc + ";\">" + formatInline(hm[2], palette) + "</p>");
            i++;
            continue;
        }

        // GFM Pipe Table
        if (line.indexOf("|") !== -1 && (i + 1) < lines.length && isTableSeparator(lines[i + 1])) {
            const headerLine = line;
            const sepLine = lines[i + 1];
            i += 2;
            const bodyLines = [];
            while (i < lines.length && lines[i].trim().length > 0 && lines[i].indexOf("|") !== -1) {
                bodyLines.push(lines[i]);
                i++;
            }
            blocks.push(renderTable(headerLine, sepLine, bodyLines, isFirst, palette));
            continue;
        }

        // Blockquote
        if (/^\s*>\s?/.test(line)) {
            const qLines = [];
            while (i < lines.length && /^\s*>\s?/.test(lines[i])) {
                qLines.push(formatInline(lines[i].replace(/^\s*>\s?/, ""), palette));
                i++;
            }
            const mt = isFirst ? "0px" : "4px";
            blocks.push("<div style=\"margin-top:" + mt + "; margin-bottom:4px; margin-left:10px; color:" + quoteColor + "; font-style:italic;\">" + qLines.join("<br/>") + "</div>");
            continue;
        }

        // Unordered list
        if (/^\s*[-*+]\s+/.test(line)) {
            const items = [];
            while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
                items.push("<li style=\"margin-bottom:2px;\">" + formatInline(lines[i].replace(/^\s*[-*+]\s+/, ""), palette) + "</li>");
                i++;
            }
            const mt = isFirst ? "0px" : "3px";
            blocks.push("<ul style=\"margin-top:" + mt + "; margin-bottom:5px; -qt-list-indent:1;\">" + items.join("") + "</ul>");
            continue;
        }

        // Ordered list
        if (/^\s*\d+\.\s+/.test(line)) {
            const items = [];
            while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
                items.push("<li style=\"margin-bottom:2px;\">" + formatInline(lines[i].replace(/^\s*\d+\.\s+/, ""), palette) + "</li>");
                i++;
            }
            const mt = isFirst ? "0px" : "3px";
            blocks.push("<ol style=\"margin-top:" + mt + "; margin-bottom:5px; -qt-list-indent:1;\">" + items.join("") + "</ol>");
            continue;
        }

        // Paragraph: consume contiguous plain lines
        const pLines = [];
        while (i < lines.length) {
            const l = lines[i];
            const lt = l.trim();
            if (!lt) break;
            if (/^(#{1,4})\s+/.test(lt)) break;
            if (/^([-*_])\1{2,}$/.test(lt)) break;
            if (/^\s*>\s?/.test(l)) break;
            if (/^\s*[-*+]\s+/.test(l)) break;
            if (/^\s*\d+\.\s+/.test(l)) break;
            if (l.indexOf("|") !== -1 && (i + 1) < lines.length && isTableSeparator(lines[i + 1])) break;
            pLines.push(formatInline(lt, palette));
            i++;
        }
        if (pLines.length > 0) {
            const mt = isFirst ? "0px" : "6px";
            blocks.push("<p style=\"margin-top:" + mt + "; margin-bottom:0px;\">" + pLines.join("<br/>") + "</p>");
        }
    }

    return blocks.join("");
}
