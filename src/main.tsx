import React from "react";
import ReactDOM from "react-dom/client";
import { App } from "./App";
import { resolveNovaSurface } from "./lib/surface";
import "./styles.css";

const bootSurface = resolveNovaSurface();
document.documentElement.dataset.surface = bootSurface;
document.body.dataset.surface = bootSurface;

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>
);
