import {
  DevGhOverview,
  DevGitRepoStatus,
  DevManagedTask,
  DevRuntimeOverview,
  ShelfItem,
  ShelfSection,
} from "../../types";
import {
  bumpSeq,
  createReloadSafeSeqBase,
  getCachedInvoke,
  getCachedListen,
  getJson,
  getTauriInvoke,
  getTauriListen,
  isTauriRuntime,
  NOVA_ISLAND_FOLD_EVENT,
  postJson,
} from "./transport";

let nextIslandRectSeq = createReloadSafeSeqBase("nova_island_rect_seq_base");
let nextIslandExpSeq = createReloadSafeSeqBase("nova_island_exp_seq_base");

export const shelfDevWindowApi = {
  captureScreenSnip: () =>
    postJson<{ ok: boolean; dataUrl?: string; error?: string }>("/api/context/snip", {}),
  captureVisionSnip: () =>
    postJson<{
      ok: boolean;
      cancelled?: boolean;
      dataUrl?: string;
      name?: string;
      savedPath?: string | null;
      error?: string;
    }>("/api/context/vision-snip", {}),
  readClipboardImage: () =>
    postJson<{ ok: boolean; dataUrl?: string; name?: string; error?: string }>(
      "/api/context/clipboard-image",
      {}
    ),
  readClipboardText: () =>
    postJson<{ ok: boolean; text?: string | null; error?: string }>(
      "/api/context/clipboard-text",
      {}
    ),
  copyToClipboard: (text: string) => postJson("/api/context/clipboard-copy", { text }),

  fetchShelfItems: () => getJson<{ ok: boolean; items: ShelfItem[] }>("/api/shelf"),
  shelfAdd: (payload: {
    section: ShelfSection;
    kind: "text" | "image" | "file";
    title?: string;
    textContent?: string;
    mimeType?: string;
    dataUrl?: string;
    source?: string;
    pinned?: boolean;
  }) => postJson<{ ok: boolean; item?: ShelfItem; error?: string }>("/api/shelf/add", payload),
  shelfPin: (id: string, pinned: boolean) =>
    postJson<{ ok: boolean; items?: ShelfItem[]; error?: string }>("/api/shelf/pin", {
      id,
      pinned,
    }),
  shelfDelete: (id: string) =>
    postJson<{ ok: boolean; items?: ShelfItem[]; error?: string }>("/api/shelf/delete", { id }),
  shelfClear: (section?: ShelfSection, ids?: string[]) =>
    postJson<{ ok: boolean; items?: ShelfItem[]; error?: string }>("/api/shelf/clear", {
      section,
      ids,
    }),
  shelfCopy: (id: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/shelf/copy", { id }),
  shelfCopyMany: (ids: string[]) =>
    postJson<{ ok: boolean; count?: number; error?: string }>("/api/shelf/copy-many", { ids }),
  shelfOpen: (id: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/shelf/open", { id }),
  shelfStartDrag: async (
    ids: string[]
  ): Promise<{ ok: boolean; dropped?: boolean; error?: string }> => {
    if (!isTauriRuntime()) {
      return { ok: false, error: "Native drag-out requires desktop runtime" };
    }
    try {
      const invoke = getCachedInvoke() ?? (await getTauriInvoke());
      if (!invoke) {
        return { ok: false, error: "Desktop drag bridge unavailable" };
      }
      const dropped = await invoke("start_shelf_drag", { ids });
      return { ok: true, dropped: Boolean(dropped) };
    } catch (e) {
      return {
        ok: false,
        error: e instanceof Error ? e.message : String(e || "Native drag-out failed"),
      };
    }
  },

  fetchDevRuntime: (workspacePath?: string, workspacePaths: string[] = []) =>
    postJson<{ ok: boolean; runtime?: DevRuntimeOverview; error?: string }>("/api/dev/runtime", {
      workspacePath,
      workspacePaths,
    }),
  killDevProcess: (pid: number) =>
    postJson<{ ok: boolean; error?: string }>("/api/dev/runtime/kill", { pid }),
  startDevScript: (workspacePath: string, scriptId: string) =>
    postJson<{ ok: boolean; task?: DevManagedTask; error?: string }>(
      "/api/dev/runtime/script/start",
      { workspacePath, scriptId }
    ),
  stopDevScript: (taskId: string) =>
    postJson<{ ok: boolean; error?: string }>("/api/dev/runtime/script/stop", { taskId }),
  runDockerAction: (containerId: string, action: "start" | "stop" | "restart" | "logs") =>
    postJson<{ ok: boolean; output?: string; error?: string }>(
      "/api/dev/runtime/docker/action",
      { containerId, action }
    ),
  fetchDevGitStatus: (workspacePaths: string[] = []) =>
    postJson<{ ok: boolean; repos?: DevGitRepoStatus[]; error?: string }>("/api/dev/git/status", {
      workspacePaths,
    }),
  fetchDevGitDiff: (workspacePath: string, filePath?: string) =>
    postJson<{ ok: boolean; diff?: string; error?: string }>("/api/dev/git/diff", {
      workspacePath,
      filePath,
    }),
  fetchDevGitFetch: (workspacePath: string) =>
    postJson<{ ok: boolean; message?: string; error?: string }>("/api/dev/git/fetch", {
      workspacePath,
    }),
  pruneDevGitWorktree: (workspacePath: string, worktreePath?: string) =>
    postJson<{ ok: boolean; message?: string; error?: string }>(
      "/api/dev/git/worktree/prune",
      { workspacePath, worktreePath }
    ),
  openInExplorer: (path: string, selectFile = false) =>
    postJson<{ ok: boolean; error?: string }>("/api/dev/git/open-explorer", {
      path,
      selectFile,
    }),
  fetchDevGhOverview: (workspacePath: string) =>
    postJson<{ ok: boolean; gh?: DevGhOverview; error?: string }>("/api/dev/gh/overview", {
      workspacePath,
    }),
  fetchDevGhRunLog: (workspacePath: string, runId: number) =>
    postJson<{ ok: boolean; log?: string; error?: string }>("/api/dev/gh/run-log", {
      workspacePath,
      runId,
    }),

  setIslandExpanded: async (expanded: boolean) => {
    if (!isTauriRuntime()) return;
    nextIslandExpSeq = bumpSeq(nextIslandExpSeq, "nova_island_exp_seq_base");
    const seq = nextIslandExpSeq;
    try {
      const invoke = getCachedInvoke() ?? (await getTauriInvoke());
      if (invoke) {
        await invoke("set_island_expanded", { expanded, seq });
      }
    } catch {
      // ignore
    }
  },
  setIslandRect: (
    x: number,
    y: number,
    w: number,
    h: number,
    extraRects?: Array<{ x: number; y: number; w: number; h: number }>,
    expanded?: boolean
  ): void => {
    if (!isTauriRuntime()) return;
    nextIslandRectSeq = bumpSeq(nextIslandRectSeq, "nova_island_rect_seq_base");
    const seq = nextIslandRectSeq;
    const args = { x, y, w, h, expanded, extraRects: extraRects ?? [], seq };
    const cached = getCachedInvoke();
    if (cached) {
      void cached("set_island_rect", args).catch(() => {});
      return;
    }
    void getTauriInvoke().then((invoke) => {
      if (invoke) void invoke("set_island_rect", args).catch(() => {});
    });
  },
  onIslandPointer: async (
    handler: (payload: {
      inside: boolean;
      on_main?: boolean;
      fullscreen?: boolean;
      x: number;
      y: number;
      proximity?: number;
    }) => void
  ): Promise<() => void> => {
    if (!isTauriRuntime()) return () => {};
    try {
      const listen = getCachedListen() ?? (await getTauriListen());
      if (!listen) return () => {};
      const unlisten = await listen<{
        inside: boolean;
        on_main?: boolean;
        fullscreen?: boolean;
        x: number;
        y: number;
        proximity?: number;
      }>("nova-island-pointer", (ev) => handler(ev.payload));
      return unlisten;
    } catch {
      return () => {};
    }
  },
  focusIslandWindow: async () => {
    if (!isTauriRuntime()) return;
    try {
      const invoke = getCachedInvoke() ?? (await getTauriInvoke());
      if (invoke) await invoke("focus_island_window");
    } catch {
      // ignore
    }
  },
  revealIslandWindow: async () => {
    if (!isTauriRuntime()) return;
    try {
      const invoke = getCachedInvoke() ?? (await getTauriInvoke());
      if (invoke) await invoke("reveal_island_window");
    } catch {
      // ignore
    }
  },
  openHubWindow: async (
    section?: "general" | "agents" | "chat" | "calendar" | "focus" | "agy_workspace" | "hooks"
  ) => {
    if (section) {
      try {
        localStorage.setItem(
          "nova_hub_target_section",
          JSON.stringify({ section, ts: Date.now() })
        );
      } catch {
        // ignore storage errors
      }
    }
    if (isTauriRuntime()) {
      try {
        const invoke = getCachedInvoke() ?? (await getTauriInvoke());
        if (invoke) {
          await invoke("show_hub_window");
          window.dispatchEvent(new CustomEvent(NOVA_ISLAND_FOLD_EVENT));
          return;
        }
      } catch {
        // fallback below
      }
    }
    window.open("/?surface=hub", "_blank");
    window.dispatchEvent(new CustomEvent(NOVA_ISLAND_FOLD_EVENT));
  },
};
