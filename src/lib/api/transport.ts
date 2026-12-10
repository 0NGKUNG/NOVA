import { ChatStreamEvent, NovaSnapshot } from "../../types";
import { playNovaCue, SoundCue } from "../soundEngine";

export const NOVA_ISLAND_FOLD_EVENT = "nova-island-fold-request";
export const NOVA_CHAT_STREAM_EVENT = "nova:chat-stream";
export const NOVA_SHELF_UPDATED_EVENT = "nova:shelf-updated";
export const NOVA_DEV_EVENT = "nova:dev-event";

declare global {
  interface Window {
    __TAURI_INTERNALS__?: unknown;
    __TAURI__?: unknown;
  }
}

export function isTauriRuntime(): boolean {
  if (typeof window === "undefined") return false;
  return Boolean(
    window.__TAURI_INTERNALS__ ||
      window.__TAURI__ ||
      window.location.hostname === "tauri.localhost" ||
      window.location.protocol === "tauri:"
  );
}

export type InvokeFn = <T = unknown>(cmd: string, args?: Record<string, unknown>) => Promise<T>;
export type ListenFn = <T = unknown>(
  event: string,
  handler: (event: { payload: T }) => void
) => Promise<() => void>;

let cachedInvoke: InvokeFn | null = null;
let cachedListen: ListenFn | null = null;
let coreLoadPromise: Promise<InvokeFn | null> | null = null;
let eventLoadPromise: Promise<ListenFn | null> | null = null;

export function createReloadSafeSeqBase(storageKey: string): number {
  const clockBase = Date.now() * 1000;
  if (typeof window === "undefined") return clockBase;
  try {
    const prev = Number(window.sessionStorage.getItem(storageKey) || "0");
    const next = Number.isFinite(prev) && prev >= clockBase ? prev + 1000 : clockBase;
    window.sessionStorage.setItem(storageKey, String(next));
    return next;
  } catch {
    return clockBase;
  }
}

export function bumpSeq(current: number, storageKey: string): number {
  const next = current + 1;
  if (typeof window !== "undefined") {
    try {
      window.sessionStorage.setItem(storageKey, String(next));
    } catch {
      // ignore
    }
  }
  return next;
}

export function getCachedInvoke(): InvokeFn | null {
  return cachedInvoke;
}

export function getCachedListen(): ListenFn | null {
  return cachedListen;
}

export function getTauriInvoke(): Promise<InvokeFn | null> {
  if (cachedInvoke) return Promise.resolve(cachedInvoke);
  if (!isTauriRuntime()) return Promise.resolve(null);
  if (!coreLoadPromise) {
    coreLoadPromise = import("@tauri-apps/api/core")
      .then((m) => {
        cachedInvoke = m.invoke as InvokeFn;
        return cachedInvoke;
      })
      .catch(() => null);
  }
  return coreLoadPromise;
}

export function getTauriListen(): Promise<ListenFn | null> {
  if (cachedListen) return Promise.resolve(cachedListen);
  if (!isTauriRuntime()) return Promise.resolve(null);
  if (!eventLoadPromise) {
    eventLoadPromise = import("@tauri-apps/api/event")
      .then((m) => {
        cachedListen = m.listen as ListenFn;
        return cachedListen;
      })
      .catch(() => null);
  }
  return eventLoadPromise;
}

if (typeof window !== "undefined" && isTauriRuntime()) {
  void getTauriInvoke();
  void getTauriListen();
}

export function getApiBase(): string {
  if (typeof window === "undefined") return "http://127.0.0.1:47920";
  const { protocol, hostname, port } = window.location;
  if (hostname === "tauri.localhost" || protocol === "tauri:") {
    return "http://127.0.0.1:47920";
  }
  if (port === "1420") {
    return "";
  }
  return `${protocol}//${hostname}:${port || "47920"}`;
}

let cachedAuthToken: string | null = null;
let pendingTokenPromise: Promise<string> | null = null;

async function resolveAuthToken(forceRefresh = false): Promise<string> {
  if (!forceRefresh && cachedAuthToken) return cachedAuthToken;
  if (typeof window === "undefined") return "";

  const urlToken = new URLSearchParams(window.location.search).get("token") ?? "";
  if (urlToken) {
    cachedAuthToken = urlToken;
    try {
      localStorage.setItem("nova_token", urlToken);
    } catch {}
    return urlToken;
  }

  if (isTauriRuntime()) {
    if (!pendingTokenPromise) {
      pendingTokenPromise = getTauriInvoke()
        .then((invoke) => (invoke ? invoke<string>("get_ipc_token") : ""))
        .then((tok) => {
          cachedAuthToken = tok || "";
          if (tok) {
            try {
              localStorage.setItem("nova_token", tok);
            } catch {}
          }
          return cachedAuthToken;
        })
        .catch(() => "")
        .finally(() => {
          pendingTokenPromise = null;
        });
    }
    const ipcTok = await pendingTokenPromise;
    if (ipcTok) return ipcTok;
  }

  try {
    const saved = localStorage.getItem("nova_token");
    if (saved) {
      cachedAuthToken = saved;
      return saved;
    }
  } catch {}

  return "";
}

async function getWsUrl(): Promise<string> {
  if (typeof window === "undefined") return "ws://127.0.0.1:47920/ws";
  const { protocol, hostname, port } = window.location;
  const token = await resolveAuthToken();
  const qs = token ? `?token=${encodeURIComponent(token)}` : "";

  if (hostname === "tauri.localhost" || protocol === "tauri:") {
    return `ws://127.0.0.1:47920/ws${qs}`;
  }
  const wsProto = protocol === "https:" ? "wss:" : "ws:";
  return `${wsProto}//${hostname}:${port || "47920"}/ws${qs}`;
}

export async function postJson<T = Record<string, unknown>>(
  path: string,
  body: unknown
): Promise<T> {
  let token = await resolveAuthToken();
  let res = await fetch(`${getApiBase()}${path}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(token ? { "X-Nova-Token": token } : {}),
    },
    body: JSON.stringify(body),
  });
  if (res.status === 401 && isTauriRuntime()) {
    token = await resolveAuthToken(true);
    res = await fetch(`${getApiBase()}${path}`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        ...(token ? { "X-Nova-Token": token } : {}),
      },
      body: JSON.stringify(body),
    });
  }
  return (await res.json()) as T;
}

export async function getJson<T>(path: string): Promise<T> {
  let token = await resolveAuthToken();
  let res = await fetch(`${getApiBase()}${path}`, {
    headers: token ? { "X-Nova-Token": token } : undefined,
  });
  if (res.status === 401 && isTauriRuntime()) {
    token = await resolveAuthToken(true);
    res = await fetch(`${getApiBase()}${path}`, {
      headers: token ? { "X-Nova-Token": token } : undefined,
    });
  }
  if (!res.ok) {
    const payload = (await res.json().catch(() => null)) as { error?: string } | null;
    if (payload?.error) {
      throw new Error(payload.error);
    }
    throw new Error(`NOVA API ${path} failed with HTTP ${res.status}`);
  }
  return (await res.json()) as T;
}

export function connectNovaRealtime(handlers: {
  onSnapshot: (snap: NovaSnapshot) => void;
}) {
  let ws: WebSocket | null = null;
  let closed = false;
  let retryTimer: number | undefined;
  let soundEnabledRef = true;

  const connect = async () => {
    if (closed) return;
    try {
      const wsUrl = await getWsUrl();
      if (closed) return;
      ws = new WebSocket(wsUrl);
      ws.onmessage = (ev) => {
        try {
          const msg = JSON.parse(ev.data as string);
          if (msg.type === "snapshot" && msg.data) {
            const snap = msg.data as NovaSnapshot;
            soundEnabledRef = snap.settings.soundEnabled;
            handlers.onSnapshot(snap);
            if (msg.sound) {
              playNovaCue(msg.sound as SoundCue, soundEnabledRef);
            }
          } else if (msg.type === "chat_stream") {
            window.dispatchEvent(
              new CustomEvent<ChatStreamEvent>(NOVA_CHAT_STREAM_EVENT, {
                detail: msg as ChatStreamEvent,
              })
            );
          } else if (msg.type === "shelf_updated") {
            window.dispatchEvent(new CustomEvent(NOVA_SHELF_UPDATED_EVENT));
          } else if (msg.type === "dev_event" && msg.event) {
            window.dispatchEvent(new CustomEvent(NOVA_DEV_EVENT, { detail: msg.event }));
          }
        } catch {
          // ignore malformed frame
        }
      };
      ws.onclose = () => {
        if (!closed) {
          retryTimer = window.setTimeout(connect, 1500);
        }
      };
    } catch {
      retryTimer = window.setTimeout(connect, 2000);
    }
  };

  connect();

  return () => {
    closed = true;
    if (retryTimer) window.clearTimeout(retryTimer);
    ws?.close();
  };
}
