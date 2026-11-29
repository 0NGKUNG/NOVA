import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  clearScreen: false,
  server: {
    port: 1420,
    strictPort: true,
    watch: {
      // Never watch Rust build outputs or crate dirs (avoids Windows EBUSY locks while Cargo links nova.exe)
      ignored: ["**/target/**", "**/src-tauri/**", "**/hook/**"],
    },
    proxy: {
      "/api": {
        target: "http://127.0.0.1:47920",
        changeOrigin: true,
      },
      "/ws": {
        target: "ws://127.0.0.1:47920",
        ws: true,
      },
    },
  },
  build: {
    target: "es2022",
    outDir: "dist",
    emptyOutDir: true,
  },
});
