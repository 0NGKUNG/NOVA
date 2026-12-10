import React from "react";
import ReactDOM from "react-dom/client";
import "@fontsource-variable/inter/standard.css";
import { App } from "./App";
import { resolveNovaSurface } from "./lib/surface";
import "./styles.css";
import "./styles/telemetry.css";
import "./styles/composer.css";
import "./styles/hub.css";
import "./styles/agy-admin.css";
import "./styles/chat.css";
import "./styles/history-overlays.css";
import "./styles/calendar.css";
import "./styles/notifications.css";
import "./styles/focus.css";
import "./styles/chat-settings.css";
import "./styles/codex-claude-admin.css";
import "./styles/worktree.css";
import "./styles/shelf.css";
import "./styles/dev.css";

const bootSurface = resolveNovaSurface();
document.documentElement.dataset.surface = bootSurface;
document.body.dataset.surface = bootSurface;

// Disable native WebView2 browser context menu, print dialog, and unwanted browser chrome shortcuts
// (right-click -> Print freezes the transparent always-on-top Island window).
window.addEventListener(
  "contextmenu",
  (event) => {
    event.preventDefault();
  },
  true
);

try {
  Object.defineProperty(window, "print", {
    configurable: true,
    value: () => {},
  });
} catch {
  window.print = () => {};
}

window.addEventListener(
  "keydown",
  (event) => {
    const key = event.key.toLowerCase();
    const mod = event.ctrlKey || event.metaKey;

    // Block native browser Print, Save, View Source, Find bar, and History navigation
    if (
      (mod && (key === "p" || key === "s" || key === "u" || key === "f" || key === "g")) ||
      key === "f3" ||
      (event.altKey && (event.key === "ArrowLeft" || event.key === "ArrowRight"))
    ) {
      event.preventDefault();
      return;
    }

    // Prevent accidental zoom distortion on the pixel-exact Dynamic Island
    if (
      bootSurface === "island" &&
      mod &&
      (key === "+" || key === "=" || key === "-" || key === "_" || key === "0")
    ) {
      event.preventDefault();
      return;
    }

    // In production builds, also block browser reload & DevTools shortcuts
    const isDev = Boolean((import.meta as ImportMeta & { env?: { DEV?: boolean } }).env?.DEV);
    if (!isDev) {
      if (
        key === "f5" ||
        key === "f12" ||
        (mod && key === "r") ||
        (mod && event.shiftKey && (key === "i" || key === "j" || key === "c"))
      ) {
        event.preventDefault();
      }
    }
  },
  true
);

if (bootSurface === "island") {
  window.addEventListener(
    "wheel",
    (event) => {
      if (event.ctrlKey || event.metaKey) {
        event.preventDefault();
      }
    },
    { passive: false, capture: true }
  );
}

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>
);
