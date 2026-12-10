import fs from "node:fs";
import path from "node:path";

const DEFAULT_EXTS = new Set([".ts", ".tsx", ".rs", ".css"]);

export function listFilesRecursive(relDir, exts = DEFAULT_EXTS) {
  const root = path.resolve(relDir);
  if (!fs.existsSync(root)) return [];
  const results = [];
  const walk = (dir) => {
    const entries = fs.readdirSync(dir, { withFileTypes: true });
    entries.sort((a, b) => a.name.localeCompare(b.name));
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        walk(full);
      } else if (!exts || exts.has(path.extname(entry.name))) {
        results.push(full);
      }
    }
  };
  walk(root);
  return results;
}

export function readModuleSource(...relPaths) {
  const parts = [];
  for (const rel of relPaths) {
    const abs = path.resolve(rel);
    if (!fs.existsSync(abs)) continue;
    const stat = fs.statSync(abs);
    if (stat.isDirectory()) {
      for (const file of listFilesRecursive(rel)) {
        parts.push(fs.readFileSync(file, "utf8"));
      }
    } else {
      parts.push(fs.readFileSync(abs, "utf8"));
    }
  }
  return parts.join("\n");
}
