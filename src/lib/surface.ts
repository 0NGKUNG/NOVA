export type NovaSurface = "island" | "hub";

export function resolveNovaSurface(): NovaSurface {
  if (typeof window === "undefined") return "hub";
  const param = new URLSearchParams(window.location.search).get("surface");
  if (param === "island" || param === "hub") {
    return param;
  }
  return "hub";
}
