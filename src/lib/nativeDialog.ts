const NATIVE_DIALOG_STATE_EVENT = "nova:native-dialog-state";

export function setNativeDialogOpen(open: boolean): void {
  window.dispatchEvent(new CustomEvent(NATIVE_DIALOG_STATE_EVENT, { detail: { open } }));
}

/**
 * Opens an `<input type="file">` dialog while keeping NOVA's Island open and applying the
 * same "cursor must return inside main Island before collapse" rule once Explorer closes.
 */
export function openNativeFilePicker(inputEl: HTMLInputElement | null): void {
  if (!inputEl) return;
  let settled = false;
  let focusTimer: number | null = null;

  const cleanup = () => {
    if (settled) return;
    settled = true;
    if (focusTimer !== null) {
      window.clearTimeout(focusTimer);
      focusTimer = null;
    }
    inputEl.removeEventListener("change", settle);
    inputEl.removeEventListener("cancel", settle);
    window.removeEventListener("focus", onWindowFocus);
    setNativeDialogOpen(false);
  };

  const settle = () => cleanup();

  const onWindowFocus = () => {
    // Allow Windows WebView2 time to fire the input `change` event before clearing state
    if (focusTimer !== null) window.clearTimeout(focusTimer);
    focusTimer = window.setTimeout(cleanup, 350);
  };

  setNativeDialogOpen(true);
  inputEl.addEventListener("change", settle, { once: true });
  inputEl.addEventListener("cancel", settle, { once: true });
  window.addEventListener("focus", onWindowFocus, { once: true });
  inputEl.click();
}

export async function withNativeDialog<T>(showDialog: () => Promise<T>): Promise<T> {
  setNativeDialogOpen(true);
  try {
    return await showDialog();
  } finally {
    setNativeDialogOpen(false);
  }
}

export async function pickDirectoryDialog(title = "Select folder"): Promise<string | null> {
  try {
    const { open } = await import("@tauri-apps/plugin-dialog");
    const selected = await withNativeDialog(() =>
      open({
        directory: true,
        multiple: false,
        title,
      })
    );
    return typeof selected === "string" && selected.trim() ? selected : null;
  } catch {
    return null;
  }
}

export function listenForNativeDialogState(onChange: (open: boolean) => void): () => void {
  const handleState = (event: Event) => {
    onChange(Boolean((event as CustomEvent<{ open?: boolean }>).detail?.open));
  };
  window.addEventListener(NATIVE_DIALOG_STATE_EVENT, handleState);
  return () => window.removeEventListener(NATIVE_DIALOG_STATE_EVENT, handleState);
}
