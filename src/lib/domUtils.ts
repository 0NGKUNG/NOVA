/**
 * Grows or shrinks an auto-sizing textarea vertically between minHeight and maxHeight.
 */
export function autoResizeTextarea(
  el: HTMLTextAreaElement | null,
  minHeight = 48,
  maxHeight = 112
): void {
  if (!el) return;
  el.style.height = "auto";
  const next = Math.min(maxHeight, Math.max(minHeight, el.scrollHeight));
  el.style.height = `${next}px`;
}
