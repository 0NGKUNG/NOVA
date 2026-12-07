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

test("analyzeClipboardPeek detects colors, JWTs, timestamps, URLs, JSON, file:line, and stack traces", async () => {
  const { analyzeClipboardPeek } = await loadShelfStoreModule();

  const color = analyzeClipboardPeek("#8b5cf6");
  assert.equal(color?.kind, "color");
  assert.equal(color?.rgb, "rgb(139, 92, 246)");

  const header = Buffer.from(JSON.stringify({ alg: "HS256", typ: "JWT" })).toString("base64url");
  const payload = Buffer.from(JSON.stringify({ sub: "user_42", exp: 1893456000 })).toString("base64url");
  const jwt = analyzeClipboardPeek(`${header}.${payload}.sig123`);
  assert.equal(jwt?.kind, "jwt");
  assert.equal(jwt?.headerAlg, "HS256");
  assert.equal(jwt?.subject, "user_42");

  const tsPeek = analyzeClipboardPeek("1700000000");
  assert.equal(tsPeek?.kind, "timestamp");
  assert.equal(tsPeek?.isoUtc, "2023-11-14T22:13:20.000Z");

  const urlPeek = analyzeClipboardPeek("https://github.com/tauri-apps/tauri");
  assert.equal(urlPeek?.kind, "url");
  assert.equal(urlPeek?.host, "github.com");

  const jsonPeek = analyzeClipboardPeek('{"name":"nova","tabs":5}');
  assert.equal(jsonPeek?.kind, "json");
  assert.equal(jsonPeek?.keysOrLength, "2 keys");

  const fileLine = analyzeClipboardPeek("src/surfaces/IslandSurface.tsx:3510:12");
  assert.equal(fileLine?.kind, "file_line");
  assert.equal(fileLine?.line, 3510);

  const stack = analyzeClipboardPeek(
    "TypeError: Cannot read properties of undefined\n    at renderPanel (src/components/ShelfPanel.tsx:42:5)"
  );
  assert.equal(stack?.kind, "stack_trace");
  assert.equal(stack?.fileRef?.line, 42);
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
  const serverRs = fs.readFileSync(path.resolve("src-tauri/src/server.rs"), "utf8");
  const shelfPanel = fs.readFileSync(path.resolve("src/components/ShelfPanel.tsx"), "utf8");
  const shelfCss = fs.readFileSync(path.resolve("src/styles/shelf.css"), "utf8");

  for (const route of [
    '"/shelf"',
    '"/shelf/add"',
    '"/shelf/pin"',
    '"/shelf/delete"',
    '"/shelf/clear"',
    '"/shelf/copy"',
    '"/shelf/copy-many"',
    '"/shelf/reveal"',
  ]) {
    assert.ok(serverRs.includes(route), `Missing Shelf route ${route}`);
  }
  assert.ok(shelfPanel.includes("nova-agents-context-bar"));
  assert.ok(
    shelfPanel.includes("nova-shelf-file-grid") &&
      shelfPanel.includes("nova-shelf-clip-rail") &&
      shelfPanel.includes("nova-shelf-batch-bar"),
    "ShelfPanel must render visual File Tile Grid, Clipboard Carousel, and Batch Multi-Select Bar"
  );
  assert.equal(shelfCss.includes("color-mix("), false);
  assert.equal(
    shelfPanel.includes("stopPropagation()") && shelfPanel.includes("onDrop="),
    false,
    "ShelfPanel must not block IslandSurface shell onDrop with stopPropagation"
  );

  const islandSrc = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");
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
  assert.equal(jsonMeta.category, "dev");

  assert.deepEqual(filterClipboardByCategory(sample, "links", "").map((x) => x.id), ["c-link"]);
  assert.deepEqual(filterClipboardByCategory(sample, "dev", "").map((x) => x.id), ["c-json"]);
  assert.deepEqual(filterClipboardByCategory(sample, "images", "").map((x) => x.id), ["c-img"]);
  assert.deepEqual(filterClipboardByCategory(sample, "text", "").map((x) => x.id), ["c-txt"]);
});
