import React, { Suspense, useEffect, useState } from "react";
import { NovaSnapshot } from "./types";
import { connectNovaRealtime, novaApi } from "./lib/novaClient";
import { resolveNovaSurface } from "./lib/surface";

const loadIslandSurface = () =>
  import("./surfaces/IslandSurface").then((m) => ({ default: m.IslandSurface }));
const loadHubSurface = () =>
  import("./surfaces/HubSurface").then((m) => ({ default: m.HubSurface }));

if (typeof window !== "undefined") {
  if (resolveNovaSurface() === "island") {
    void loadIslandSurface();
  } else {
    void loadHubSurface();
  }
}

const IslandSurface = React.lazy(loadIslandSurface);
const HubSurface = React.lazy(loadHubSurface);

export const App: React.FC = () => {
  const [snapshot, setSnapshot] = useState<NovaSnapshot | null>(null);
  const [bootTimedOut, setBootTimedOut] = useState(false);

  useEffect(() => {
    const timer = window.setTimeout(() => setBootTimedOut(true), 2500);
    return () => window.clearTimeout(timer);
  }, []);

  const surface = resolveNovaSurface();

  useEffect(() => {
    document.body.dataset.surface = surface;
    document.documentElement.dataset.surface = surface;
  }, [surface]);

  useEffect(() => {
    let mounted = true;
    let bootRetryTimer: number | undefined;

    const loadInitialSnapshot = async () => {
      try {
        const snap = await novaApi.fetchSnapshot();
        if (mounted && snap && snap.settings && Array.isArray(snap.sessions)) {
          setSnapshot(snap);
          return;
        }
      } catch {
        // Core HTTP server may still be binding during initial boot; retry shortly
      }
      if (mounted) {
        bootRetryTimer = window.setTimeout(loadInitialSnapshot, 600);
      }
    };

    void loadInitialSnapshot();

    const disconnect = connectNovaRealtime({
      onSnapshot: (snap) => {
        if (snap && snap.settings && Array.isArray(snap.sessions)) {
          if (bootRetryTimer) {
            window.clearTimeout(bootRetryTimer);
            bootRetryTimer = undefined;
          }
          setSnapshot(snap);
        }
      },
    });

    return () => {
      mounted = false;
      if (bootRetryTimer) window.clearTimeout(bootRetryTimer);
      disconnect();
    };
  }, []);

  if (!snapshot) {
    if (surface === "island" && !bootTimedOut) {
      return null;
    }
    return (
      <div className="nova-boot-screen">
        <div className="boot-pulse" />
        <span>Connecting to NOVA Core Engine...</span>
        {bootTimedOut && (
          <div style={{ marginTop: 12, textAlign: "center", maxWidth: 360 }}>
            <p style={{ fontSize: 11, color: "#8c8b9b", marginBottom: 8 }}>
              If opening in a browser, enter your IPC Token (found in <code>%LOCALAPPDATA%\NOVA\ipc.token</code>) or click Connect:
            </p>
            <div style={{ display: "flex", gap: 6 }}>
              <input
                type="text"
                placeholder="Paste IPC token..."
                id="manual-token-input"
                style={{
                  background: "#08080b",
                  border: "1px solid rgba(255,255,255,0.11)",
                  color: "#f4f3f0",
                  padding: "6px 9px",
                  borderRadius: 8,
                  fontSize: 11.5,
                  flex: 1,
                }}
              />
              <button
                type="button"
                onClick={() => {
                  const val = (document.getElementById("manual-token-input") as HTMLInputElement)?.value.trim();
                  if (val) {
                    try {
                      localStorage.setItem("nova_token", val);
                    } catch {}
                    window.location.search = `?surface=${surface}&token=${encodeURIComponent(val)}`;
                  }
                }}
                style={{
                  background: "#f4f3f0",
                  color: "#08080b",
                  border: "none",
                  padding: "6px 12px",
                  borderRadius: 8,
                  fontWeight: 600,
                  fontSize: 11.5,
                  cursor: "pointer",
                }}
              >
                Connect
              </button>
            </div>
          </div>
        )}
      </div>
    );
  }

  if (surface === "island") {
    return (
      <Suspense fallback={null}>
        <IslandSurface snapshot={snapshot} />
      </Suspense>
    );
  }

  return (
    <Suspense
      fallback={
        <div className="nova-boot-screen">
          <div className="boot-pulse" />
          <span>Loading Settings...</span>
        </div>
      }
    >
      <HubSurface snapshot={snapshot} />
    </Suspense>
  );
};
