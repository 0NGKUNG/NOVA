import { readModuleSource } from "./_helpers/readSources.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadShelfStoreModule() {
  const tsPath = path.resolve("src/lib/shelfStore.ts");
  const source = fs.readFileSync(tsPath, "utf8");
  const transpiled = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.ESNext,
      target: ts.ScriptTarget.ES2022,
    },
  });
  const dataUrl = `data:text/javascript;base64,${Buffer.from(
    transpiled.outputText,
    "utf8"
  ).toString("base64")}`;
  return import(dataUrl);
}

test("analyzeClipboardPeek detects URLs and leaves non-URL payloads as plain Text", async () => {
  const { analyzeClipboardPeek } = await loadShelfStoreModule();

  const urlPeek = analyzeClipboardPeek("https://github.com/tauri-apps/tauri");
  assert.equal(urlPeek?.kind, "url");
  assert.equal(urlPeek?.host, "github.com");

  assert.equal(analyzeClipboardPeek("#8b5cf6"), null);
  assert.equal(analyzeClipboardPeek("1700000000"), null);
  assert.equal(analyzeClipboardPeek('{"name":"nova","tabs":5}'), null);
  assert.equal(analyzeClipboardPeek("src/surfaces/IslandSurface.tsx:3510:12"), null);
  assert.equal(analyzeClipboardPeek("const x = 1;"), null);
  assert.equal(analyzeClipboardPeek("cargo test --workspace"), null);
  assert.equal(
    analyzeClipboardPeek(
      "TypeError: Cannot read properties of undefined\n    at renderPanel (src/components/ShelfPanel.tsx:42:5)"
    ),
    null
  );
});

test("sortShelfItems and filterShelfItems keep pinned first and filter by section/query", async () => {
  const { filterShelfItems } = await loadShelfStoreModule();
  const sample = [
    {
      id: "1",
      section: "clipboard",
      kind: "text",
      title: "older unpinned",
      preview: "hello",
      sizeBytes: 5,
      pinned: false,
      createdAt: "2026-01-01T10:00:00Z",
      contentHash: "a",
    },
    {
      id: "2",
      section: "clipboard",
      kind: "text",
      title: "pinned secret",
      preview: "token",
      sizeBytes: 5,
      pinned: true,
      createdAt: "2025-12-01T10:00:00Z",
      contentHash: "b",
    },
    {
      id: "3",
      section: "file",
      kind: "file",
      title: "spec.pdf",
      preview: "pdf",
      sizeBytes: 100,
      pinned: false,
      createdAt: "2026-01-02T10:00:00Z",
      contentHash: "c",
    },
  ];

  const clip = filterShelfItems(sample, "clipboard", "");
  assert.deepEqual(
    clip.map((x) => x.id),
    ["2", "1"]
  );

  const searched = filterShelfItems(sample, "clipboard", "token");
  assert.deepEqual(
    searched.map((x) => x.id),
    ["2"]
  );
});

test("Shelf routes, UI invariants, and Obsidian styling obey DESIGN_SYSTEM.md", () => {
  const serverRs = readModuleSource("src-tauri/src/server");
  const shelfPanel = readModuleSource("src/components/ShelfPanel.tsx", "src/components/shelf");
  const shelfCss = fs.readFileSync(path.resolve("src/styles/shelf.css"), "utf8");

  for (const route of [
    '"/shelf"',
    '"/shelf/add"',
    '"/shelf/pin"',
    '"/shelf/delete"',
    '"/shelf/clear"',
    '"/shelf/copy"',
    '"/shelf/copy-many"',
    '"/shelf/open"',
    '"/shelf/reveal"',
  ]) {
    assert.ok(serverRs.includes(route), `Missing Shelf route ${route}`);
  }
  assert.ok(shelfPanel.includes("nova-agents-context-bar"));
  assert.ok(
    shelfPanel.includes("nova-shelf-clip-rail") &&
      shelfPanel.includes("nova-shelf-card-overlay") &&
      shelfPanel.includes("nova-shelf-batch-bar"),
    "ShelfPanel must render unified item rail, shared hover overlay, and Batch Multi-Select Bar"
  );
  assert.ok(
    shelfPanel.includes("useIslandHoverRegion") &&
      shelfPanel.includes("createPortal(") &&
      shelfPanel.includes('data-nova-island-hover-region="true"') &&
      shelfPanel.includes("nova-shelf-preview-modal"),
    "ShelfPanel Quick-View modal must portal to body and track Island hover region"
  );
  assert.equal(shelfCss.includes("color-mix("), false);
  assert.equal(shelfCss.includes("#7dd3fc"), false);
  assert.equal(shelfCss.includes("56, 189, 248"), false);
  const previewTextCssMatch = shelfCss.match(/\.nova-shelf-preview-text\s*\{[\s\S]*?\}/);
  assert.ok(previewTextCssMatch && previewTextCssMatch[0].includes("var(--font-sans)"));
  assert.equal(Boolean(previewTextCssMatch && previewTextCssMatch[0].includes("var(--font-mono)")), false);
  assert.equal(
    shelfPanel.includes("stopPropagation()") && shelfPanel.includes("onDrop="),
    false,
    "ShelfPanel must not block IslandSurface shell onDrop with stopPropagation"
  );

  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");
  assert.ok(
    islandSrc.includes("islandDragOver && islandExpandedVisual") &&
      islandSrc.includes('window.addEventListener("dragend", clearDragOverlay, true)'),
    "IslandSurface must guard drop overlay on expanded visual state and clear on drop/dragend"
  );
  assert.ok(
    islandSrc.includes('import { ShelfPanel } from "../components/ShelfPanel"') &&
      !islandSrc.includes("<Suspense"),
    "ShelfPanel must be statically imported with zero Suspense blank flash"
  );
  const shelfStoreSrc = fs.readFileSync(path.resolve("src/lib/shelfStore.ts"), "utf8");
  assert.ok(shelfStoreSrc.includes("memoryShelfItems"));
});

test("classifyShelfFileVisual, classifyClipboardCard, and filterClipboardByCategory categorize cleanly", async () => {
  const {
    classifyShelfFileVisual,
    classifyClipboardCard,
    filterClipboardByCategory,
    analyzeClipboardPeek,
  } = await loadShelfStoreModule();

  assert.deepEqual(classifyShelfFileVisual("SF240-SRS.pdf", "application/pdf", "file"), {
    badge: "PDF",
    tone: "pdf",
  });
  assert.deepEqual(classifyShelfFileVisual("ShelfPanel.tsx", "text/plain", "text"), {
    badge: "TSX",
    tone: "code",
  });
  assert.deepEqual(classifyShelfFileVisual("budget.xlsx", "", "file"), {
    badge: "XLS",
    tone: "sheet",
  });
  assert.deepEqual(classifyShelfFileVisual("archive.zip", "", "file"), {
    badge: "ZIP",
    tone: "archive",
  });
  assert.deepEqual(classifyShelfFileVisual("demo.mp4", "", "file"), {
    badge: "MP4",
    tone: "media",
  });
  assert.deepEqual(classifyShelfFileVisual("shot.png", "image/png", "image"), {
    badge: "PNG",
    tone: "image",
  });

  const sample = [
    {
      id: "c-link",
      section: "clipboard",
      kind: "text",
      title: "https://nova.dev",
      preview: "https://nova.dev",
      textContent: "https://nova.dev/docs",
      sizeBytes: 21,
      pinned: false,
      createdAt: "2026-01-01T10:00:00Z",
      contentHash: "1",
    },
    {
      id: "c-json",
      section: "clipboard",
      kind: "text",
      title: "json",
      preview: '{"ok":true}',
      textContent: '{"ok":true}',
      sizeBytes: 11,
      pinned: false,
      createdAt: "2026-01-01T10:01:00Z",
      contentHash: "2",
    },
    {
      id: "c-img",
      section: "clipboard",
      kind: "image",
      title: "snip.png",
      preview: "Image",
      sizeBytes: 1200,
      pinned: false,
      createdAt: "2026-01-01T10:02:00Z",
      contentHash: "3",
    },
    {
      id: "c-txt",
      section: "clipboard",
      kind: "text",
      title: "note",
      preview: "hello world",
      textContent: "hello world",
      sizeBytes: 11,
      pinned: false,
      createdAt: "2026-01-01T10:03:00Z",
      contentHash: "4",
    },
  ];

  const linkMeta = classifyClipboardCard(sample[0], analyzeClipboardPeek(sample[0].textContent));
  assert.equal(linkMeta.category, "links");
  const jsonMeta = classifyClipboardCard(sample[1], analyzeClipboardPeek(sample[1].textContent));
  assert.equal(jsonMeta.category, "text");

  assert.deepEqual(filterClipboardByCategory(sample, "links", "").map((x) => x.id), ["c-link"]);
  assert.deepEqual(filterClipboardByCategory(sample, "images", "").map((x) => x.id), ["c-img"]);
  assert.deepEqual(filterClipboardByCategory(sample, "text", "").map((x) => x.id), ["c-txt", "c-json"]);

  const shelfPanel = readModuleSource("src/components/ShelfPanel.tsx", "src/components/shelf");
  assert.equal(shelfPanel.includes('{ id: "dev", label: "Dev" }'), false);
});

test("dedupeShelfDisplayItems keeps user-attached files separate and removes cross-section duplicates", async () => {
  const { dedupeShelfDisplayItems } = await loadShelfStoreModule();
  const sample = [
    {
      id: "legacy-snip",
      section: "file",
      kind: "image",
      title: "snip.png",
      preview: "Image",
      sizeBytes: 100,
      dataUrl: "data:image/png;base64,AAAA",
      source: "snip",
      pinned: false,
      createdAt: "2026-01-01T10:00:00Z",
      contentHash: "h-snip",
    },
    {
      id: "file-drop",
      section: "file",
      kind: "image",
      title: "shot.png",
      preview: "Image",
      sizeBytes: 200,
      dataUrl: "data:image/png;base64,BBBB",
      source: "drop",
      pinned: false,
      createdAt: "2026-01-01T10:01:00Z",
      contentHash: "h-file",
    },
    {
      id: "clip-dup",
      section: "clipboard",
      kind: "image",
      title: "clipboard.png",
      preview: "Image",
      sizeBytes: 200,
      dataUrl: "data:image/png;base64,BBBB",
      source: "clipboard",
      pinned: false,
      createdAt: "2026-01-01T10:02:00Z",
      contentHash: "h-clip",
    },
  ];
  const deduped = dedupeShelfDisplayItems(sample);
  assert.equal(deduped.length, 2);
  assert.equal(deduped.find((i) => i.id === "legacy-snip")?.section, "clipboard");
  assert.equal(deduped.find((i) => i.id === "file-drop")?.section, "file");
  assert.equal(deduped.some((i) => i.id === "clip-dup"), false);
});

test("unified shelf filters are strictly mutually exclusive across dropped images, files, links, and text", async () => {
  const {
    classifyShelfUnifiedCategory,
    countShelfUnifiedFilters,
    filterShelfUnifiedItems,
  } = await loadShelfStoreModule();

  const items = [
    {
      id: "dropped-img",
      section: "file",
      kind: "image",
      title: "Screenshot.png",
      preview: "Image · Screenshot.png",
      sizeBytes: 12000,
      dataUrl: "data:image/png;base64,AAAA",
      source: "drop",
      pinned: false,
      createdAt: "2026-01-01T10:04:00Z",
      contentHash: "h-img",
    },
    {
      id: "dropped-pdf",
      section: "file",
      kind: "file",
      title: "SRS.pdf",
      preview: "application/pdf",
      sizeBytes: 150000,
      source: "drop",
      pinned: false,
      createdAt: "2026-01-01T10:03:00Z",
      contentHash: "h-pdf",
    },
    {
      id: "clip-url",
      section: "clipboard",
      kind: "text",
      title: "https://youtube.com",
      preview: "https://youtube.com",
      textContent: "https://www.youtube.com/",
      sizeBytes: 24,
      source: "clipboard",
      pinned: false,
      createdAt: "2026-01-01T10:02:00Z",
      contentHash: "h-url",
    },
    {
      id: "clip-text",
      section: "clipboard",
      kind: "text",
      title: "hello",
      preview: "hello world",
      textContent: "hello world",
      sizeBytes: 11,
      source: "clipboard",
      pinned: false,
      createdAt: "2026-01-01T10:01:00Z",
      contentHash: "h-txt",
    },
  ];

  assert.equal(classifyShelfUnifiedCategory(items[0]), "images");
  assert.equal(classifyShelfUnifiedCategory(items[1]), "files");
  assert.equal(classifyShelfUnifiedCategory(items[2]), "links");
  assert.equal(classifyShelfUnifiedCategory(items[3]), "text");

  const counts = countShelfUnifiedFilters(items);
  assert.deepEqual(counts, {
    all: 4,
    files: 1,
    text: 1,
    links: 1,
    images: 1,
  });
  assert.equal(counts.files + counts.text + counts.links + counts.images, counts.all);

  assert.deepEqual(
    filterShelfUnifiedItems(items, "images", "").map((i) => i.id),
    ["dropped-img"]
  );
  assert.deepEqual(
    filterShelfUnifiedItems(items, "files", "").map((i) => i.id),
    ["dropped-pdf"]
  );
  assert.deepEqual(
    filterShelfUnifiedItems(items, "links", "").map((i) => i.id),
    ["clip-url"]
  );
  assert.deepEqual(
    filterShelfUnifiedItems(items, "text", "").map((i) => i.id),
    ["clip-text"]
  );
});

test("computeShelfPreviewModalLayout computes a flush max Shelf tab frame across all item types", async () => {
  const { computeShelfPreviewModalLayout } = await loadShelfStoreModule();

  // Full Shelf tab (760x424 on 1600x690 viewport) aligns flush with panelRect
  const fullShelf = computeShelfPreviewModalLayout({
    panelRect: { left: 420, top: 48, width: 760, height: 424 },
    viewportW: 1600,
    viewportH: 690,
  });
  assert.deepEqual(fullShelf, {
    left: 800,
    top: 48,
    width: 760,
    height: 424,
    extended: false,
  });

  // Short 1-row Shelf panel (height 175) still expands cleanly to max Shelf tab height with extended=true
  const shortShelf = computeShelfPreviewModalLayout({
    panelRect: { left: 420, top: 48, width: 760, height: 175 },
    viewportW: 1600,
    viewportH: 690,
  });
  assert.deepEqual(shortShelf, {
    left: 800,
    top: 48,
    width: 760,
    height: 424,
    extended: true,
  });

  // Compact viewport clamps width/height safely within viewport margins
  const tightViewport = computeShelfPreviewModalLayout({
    panelRect: { left: 10, top: 40, width: 760, height: 220 },
    viewportW: 640,
    viewportH: 480,
  });
  assert.equal(tightViewport.width, 640 - 48);
  assert.equal(tightViewport.height, Math.min(Math.round(480 * 0.56) + 38, 480 - 40 - 16));
  assert.equal(tightViewport.left, 320);
  assert.equal(tightViewport.extended, true);
  assert.ok(tightViewport.top + tightViewport.height <= 480 - 16);
});

test("applyShelfSelectionClick supports click-to-toggle multi-select and Shift contiguous union range", async () => {
  const { applyShelfSelectionClick } = await loadShelfStoreModule();
  const ids = ["a", "b", "c", "d", "e"];
  let state = { selectedIds: [], anchorId: null };

  // Plain click selects item without needing Ctrl
  state = applyShelfSelectionClick(ids, state, "b", {});
  assert.deepEqual(state, { selectedIds: ["b"], anchorId: "b" });

  // Plain clicking another item adds to multi-selection cleanly
  state = applyShelfSelectionClick(ids, state, "d", {});
  assert.deepEqual(state, { selectedIds: ["b", "d"], anchorId: "d" });

  // Clicking an already-selected item toggles it off without clearing the rest
  state = applyShelfSelectionClick(ids, state, "b", {});
  assert.deepEqual(state, { selectedIds: ["d"], anchorId: "b" });

  // Shift+click unions contiguous range between anchor (b) and target (a) in orderedIds order
  state = applyShelfSelectionClick(ids, state, "a", { shift: true });
  assert.deepEqual(state, { selectedIds: ["a", "b", "d"], anchorId: "b" });

  // Clicking selected item again toggles only that item off
  state = applyShelfSelectionClick(ids, state, "a", {});
  assert.deepEqual(state, { selectedIds: ["b", "d"], anchorId: "a" });

  // Unknown item ID leaves selection untouched
  assert.deepEqual(applyShelfSelectionClick(ids, state, "missing", {}), state);
});

test("resolveShelfDragItemIds drags multi-selection when dragged card is selected, or solo item otherwise", async () => {
  const { resolveShelfDragItemIds } = await loadShelfStoreModule();

  assert.deepEqual(resolveShelfDragItemIds(["b", "d"], "c"), ["c"]);
  assert.deepEqual(resolveShelfDragItemIds(["b", "d"], "b"), ["b", "d"]);
  assert.deepEqual(resolveShelfDragItemIds([], "a"), ["a"]);
});

test("Shelf Explorer interaction, native Windows drag-out, and Auto-clear setting are wired end-to-end", () => {
  const libRs = readModuleSource("src-tauri/src/lib.rs", "src-tauri/src/island_window.rs", "src-tauri/src/window_lifecycle.rs");
  const modelsRs = readModuleSource("src-tauri/src/models");
  const typesTs = fs.readFileSync(path.resolve("src/types.ts"), "utf8");
  const novaClient = readModuleSource("src/lib/novaClient.ts", "src/lib/api");
  const hubSrc = readModuleSource("src/surfaces/HubSurface.tsx", "src/surfaces/hub");
  const shelfPanel = readModuleSource("src/components/ShelfPanel.tsx", "src/components/shelf");
  const islandSrc = readModuleSource("src/surfaces/IslandSurface.tsx", "src/surfaces/island");

  assert.ok(libRs.includes("dragging_out") && libRs.includes("start_shelf_drag"));
  assert.ok(modelsRs.includes("shelf_auto_clear_selection"));
  assert.ok(typesTs.includes("shelfAutoClearSelection?: boolean"));
  assert.ok(hubSrc.includes("Auto-clear Shelf selection") && hubSrc.includes("shelfAutoClearSelection"));
  assert.ok(novaClient.includes("shelfStartDrag") && novaClient.includes('"start_shelf_drag"'));
  assert.ok(
    shelfPanel.includes("applyShelfSelectionClick") &&
      shelfPanel.includes("resolveShelfDragItemIds") &&
      shelfPanel.includes("onDoubleClick") &&
      shelfPanel.includes("shelfStartDrag") &&
      shelfPanel.includes("autoClearSelection") &&
      shelfPanel.includes("<span>Clear</span>") &&
      shelfPanel.includes("nova-shelf-preview-head-divider") &&
      shelfPanel.includes("nova-shelf-preview-counter") &&
      shelfPanel.includes("is-extended") &&
      shelfPanel.includes("is-flush") &&
      !shelfPanel.includes("nova-shelf-preview-foot") &&
      !shelfPanel.includes("nova-shelf-preview-copy-btn") &&
      !shelfPanel.includes("imageNaturalSize") &&
      !shelfPanel.includes("imageDimCacheRef") &&
      !shelfPanel.includes("previewMorphReady") &&
      shelfPanel.includes("onDragStart={(e) => e.preventDefault()}")
  );
  assert.ok(
    islandSrc.includes("shelfDragOutRef") &&
      islandSrc.includes("internalDragActiveRef") &&
      islandSrc.includes("shelfDragOutCooldownUntilRef") &&
      islandSrc.includes("onShelfDragOutChange") &&
      islandSrc.includes("autoClearSelection={settings.shelfAutoClearSelection !== false}")
  );
});
