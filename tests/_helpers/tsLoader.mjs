import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import ts from "typescript";

export function loadTsModule(relEntry, { mocks = {} } = {}) {
  const entryAbs = path.resolve(relEntry);
  const cache = new Map();

  function resolveRelative(fromDir, spec) {
    const base = path.resolve(fromDir, spec);
    const candidates = [
      base,
      `${base}.ts`,
      `${base}.tsx`,
      `${base}.js`,
      `${base}.mjs`,
      path.join(base, "index.ts"),
      path.join(base, "index.tsx"),
    ];
    for (const c of candidates) {
      if (fs.existsSync(c) && fs.statSync(c).isFile()) return c;
    }
    return null;
  }

  function loadFile(absPath) {
    if (cache.has(absPath)) return cache.get(absPath).exports;
    const mod = { exports: {} };
    cache.set(absPath, mod);
    const dir = path.dirname(absPath);
    const source = fs.readFileSync(absPath, "utf8");
    const transpiled = ts.transpileModule(source, {
      compilerOptions: {
        module: ts.ModuleKind.CommonJS,
        target: ts.ScriptTarget.ES2022,
        esModuleInterop: true,
        jsx: ts.JsxEmit.ReactJSX,
      },
      fileName: absPath,
    }).outputText;

    const customRequire = (spec) => {
      if (Object.prototype.hasOwnProperty.call(mocks, spec)) {
        return mocks[spec];
      }
      if (spec.startsWith(".")) {
        const resolved = resolveRelative(dir, spec);
        if (resolved) return loadFile(resolved);
      }
      throw new Error(`Unexpected require inside ${path.basename(absPath)}: ${spec}`);
    };

    const fn = vm.runInThisContext(
      `(function (exports, require, module) { ${transpiled} })`,
      { filename: absPath }
    );
    fn(mod.exports, customRequire, mod);
    return mod.exports;
  }

  return loadFile(entryAbs);
}
