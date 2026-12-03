import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import ts from "typescript";

async function loadFileAttachmentsModule() {
  const tsPath = path.resolve("src/lib/fileAttachments.ts");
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

// Minimal FileReader polyfill for Node unit tests
function installNodeFileReader() {
  if (typeof globalThis.FileReader !== "undefined") return;
  globalThis.FileReader = class {
    constructor() {
      this.result = null;
      this.onload = null;
      this.onerror = null;
    }
    readAsDataURL(blob) {
      blob
        .arrayBuffer()
        .then((buf) => {
          const b64 = Buffer.from(buf).toString("base64");
          const mime = blob.type || "application/octet-stream";
          this.result = `data:${mime};base64,${b64}`;
          this.onload?.();
        })
        .catch(() => this.onerror?.());
    }
  };
}

test("classifyFileNameAndType, isLikelyTextBytes, and formatFileSize classify files cleanly", async () => {
  const { classifyFileNameAndType, isLikelyTextBytes, formatFileSize } =
    await loadFileAttachmentsModule();

  assert.equal(classifyFileNameAndType("screenshot.png", "image/png"), "image");
  assert.equal(classifyFileNameAndType("photo.JPEG", ""), "image");
  assert.equal(classifyFileNameAndType("diagram.svg", "image/svg+xml"), "text");
  assert.equal(classifyFileNameAndType("main.rs", ""), "text");
  assert.equal(classifyFileNameAndType("Makefile", ""), "text");
  assert.equal(classifyFileNameAndType("spec.pdf", "application/pdf"), "file");
  assert.equal(classifyFileNameAndType("archive.zip", "application/zip"), "file");

  assert.equal(isLikelyTextBytes(new TextEncoder().encode("hello\nworld\t!")), true);
  assert.equal(isLikelyTextBytes(new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x00, 0x01])), false);

  assert.equal(formatFileSize(512), "512 B");
  assert.equal(formatFileSize(4096), "4.0 KB");
  assert.equal(formatFileSize(2.5 * 1024 * 1024), "2.5 MB");
});

test("readFilesToAttachments reads images, text/code, unknown UTF-8 files, PDFs, and enforces limits", async () => {
  installNodeFileReader();
  const { readFilesToAttachments, MAX_TEXT_CHARS } = await loadFileAttachmentsModule();

  const imgFile = new File([new Uint8Array([1, 2, 3, 4])], "mock.png", { type: "image/png" });
  const tsFile = new File(["export const x = 42;\n"], "index.ts", { type: "text/plain" });
  const utf8Unknown = new File(["key=value\nmode=fast\n"], "config.custom", { type: "" });
  const pdfFile = new File(["%PDF-1.4\n"], "doc.pdf", { type: "application/pdf" });
  const binFile = new File([new Uint8Array([0x00, 0x01, 0x02, 0xff])], "blob.bin", {
    type: "application/octet-stream",
  });
  const hugeTxt = new File(["a".repeat(MAX_TEXT_CHARS + 50)], "big.log", { type: "text/plain" });

  // Agent / CLI mode (allows binary + PDF + text + image)
  const agentRes = await readFilesToAttachments([imgFile, tsFile, utf8Unknown, pdfFile, binFile], {
    maxCount: 8,
    allowBinary: true,
    allowPdf: true,
  });
  assert.equal(agentRes.warnings.length, 0);
  assert.equal(agentRes.items.length, 5);
  assert.equal(agentRes.items[0].kind, "image");
  assert.ok(agentRes.items[0].dataUrl.startsWith("data:image/png;base64,"));
  assert.equal(agentRes.items[1].kind, "text");
  assert.equal(agentRes.items[1].textContent, "export const x = 42;\n");
  assert.equal(agentRes.items[2].kind, "text");
  assert.equal(agentRes.items[3].kind, "file");
  assert.equal(agentRes.items[3].mimeType, "application/pdf");
  assert.equal(agentRes.items[4].kind, "file");

  // API Chat mode (rejects unknown binary, allows PDF + text + image, truncates > MAX_TEXT_CHARS)
  const apiRes = await readFilesToAttachments([hugeTxt, pdfFile, binFile], {
    maxCount: 6,
    allowBinary: false,
    allowPdf: true,
  });
  assert.equal(apiRes.items.length, 2);
  assert.equal(apiRes.items[0].kind, "text");
  assert.equal(apiRes.items[0].truncated, true);
  assert.equal(apiRes.items[0].textContent.length, MAX_TEXT_CHARS);
  assert.equal(apiRes.warnings.length, 1);
  assert.match(apiRes.warnings[0], /binary/);
});

test("pending dropped file queue hands off files safely across Island tab switches", async () => {
  const { enqueuePendingDroppedFiles, consumePendingDroppedFiles } =
    await loadFileAttachmentsModule();

  const f1 = new File(["hello"], "note.txt", { type: "text/plain" });
  const f2 = new File(["world"], "code.ts", { type: "text/plain" });
  enqueuePendingDroppedFiles("chat", [f1, f2]);

  const first = consumePendingDroppedFiles("chat");
  assert.equal(first.length, 2);
  assert.equal(first[0].name, "note.txt");
  assert.equal(consumePendingDroppedFiles("chat").length, 0);
  assert.equal(consumePendingDroppedFiles("agents").length, 0);
});

test("Chat & Agents UI wire whole-Island drop stage, AttachmentStrip files, and native dialog return rule", () => {
  const agentComposerTsx = fs.readFileSync(path.resolve("src/components/AgentComposer.tsx"), "utf8");
  const chatPanelTsx = fs.readFileSync(path.resolve("src/components/ChatPanel.tsx"), "utf8");
  const islandSurfaceTsx = fs.readFileSync(path.resolve("src/surfaces/IslandSurface.tsx"), "utf8");
  const nativeDialogTs = fs.readFileSync(path.resolve("src/lib/nativeDialog.ts"), "utf8");
  const css = fs.readFileSync(path.resolve("src/styles.css"), "utf8");

  assert.equal(agentComposerTsx.includes("AGENT_DROP_FILES_EVENT"), true);
  assert.equal(agentComposerTsx.includes("openNativeFilePicker"), true);
  assert.equal(agentComposerTsx.includes("files?: AttachedFileItem[]"), true);
  assert.equal(agentComposerTsx.includes("Attach files"), true);
  assert.equal(agentComposerTsx.includes("files: clearDraft"), true);

  assert.equal(chatPanelTsx.includes("CHAT_DROP_FILES_EVENT"), true);
  assert.equal(chatPanelTsx.includes("openNativeFilePicker"), true);
  assert.equal(chatPanelTsx.includes("nova-chat-file-chip"), true);
  assert.equal(chatPanelTsx.includes("readFilesToAttachments"), true);
  assert.equal(chatPanelTsx.includes("Attach files"), true);

  assert.equal(islandSurfaceTsx.includes("AGENT_DROP_FILES_EVENT"), true);
  assert.equal(islandSurfaceTsx.includes("CHAT_DROP_FILES_EVENT"), true);
  assert.equal(islandSurfaceTsx.includes("nova-island-drop-stage"), true);
  assert.equal(islandSurfaceTsx.includes("suppressCollapseUntilMainReturnRef.current = true"), true);
  assert.equal(islandSurfaceTsx.includes('e.dataTransfer?.types?.includes("Files")'), true);

  assert.equal(nativeDialogTs.includes("export function openNativeFilePicker"), true);

  assert.equal(css.includes(".nova-island-drop-stage"), true);
  assert.equal(css.includes(".cockpit-file-card"), true);
  assert.equal(css.includes(".nova-chat-file-chip"), true);
});
