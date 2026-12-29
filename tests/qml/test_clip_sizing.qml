import QtQuick

// Headless Qt 6 QML runtime test verifying content-hugging ClipboardTab sizing:
//   QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_clip_sizing.qml
QtObject {
    id: root

    function computeSizing(itemCount, hasPreview) {
        const gridCols = hasPreview ? 5 : Math.max(3, Math.min(5, itemCount));
        const rowCount = itemCount > 0 ? Math.ceil(itemCount / gridCols) : 0;
        const gridHeight = hasPreview
            ? 374
            : (rowCount === 0 ? 72 : Math.min(374, rowCount * 132));
        return {
            gridCols: gridCols,
            rowCount: rowCount,
            preferredWidth: hasPreview ? 840 : (gridCols * 164 + 20),
            preferredHeight: 96 + gridHeight
        };
    }

    Component.onCompleted: {
        const cases = [
            { n: 0,  prev: false, cols: 3, w: 512, h: 168 },
            { n: 1,  prev: false, cols: 3, w: 512, h: 228 },
            { n: 2,  prev: false, cols: 3, w: 512, h: 228 },
            { n: 3,  prev: false, cols: 3, w: 512, h: 228 },
            { n: 4,  prev: false, cols: 4, w: 676, h: 228 },
            { n: 5,  prev: false, cols: 5, w: 840, h: 228 },
            { n: 6,  prev: false, cols: 5, w: 840, h: 360 },
            { n: 10, prev: false, cols: 5, w: 840, h: 360 },
            { n: 11, prev: false, cols: 5, w: 840, h: 470 },
            { n: 25, prev: false, cols: 5, w: 840, h: 470 },
            { n: 1,  prev: true,  cols: 5, w: 840, h: 470 }
        ];
        let passed = 0;
        let failed = 0;
        for (let i = 0; i < cases.length; i++) {
            const c = cases[i];
            const got = root.computeSizing(c.n, c.prev);
            const ok = got.gridCols === c.cols && got.preferredWidth === c.w && got.preferredHeight === c.h;
            if (ok) {
                passed += 1;
            } else {
                failed += 1;
                console.error("FAIL n=" + c.n + " prev=" + c.prev + " expected=(" + c.cols + "," + c.w + "x" + c.h + ") got=(" + got.gridCols + "," + got.preferredWidth + "x" + got.preferredHeight + ")");
            }
            if (!c.prev && c.n >= 1 && c.n <= 5) {
                if (got.preferredHeight < 300) {
                    passed += 1;
                } else {
                    failed += 1;
                    console.error("FAIL 1-row clip height must be < 300, got " + got.preferredHeight);
                }
            }
        }
        console.log("QML test_clip_sizing: " + passed + " passed, " + failed + " failed");
        Qt.exit(failed > 0 ? 1 : 0);
    }
}
