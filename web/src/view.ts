import type { View } from "./renderer.ts";

export const MIN_ZOOM = 0.05;
export const MAX_ZOOM = 32;

/** Keeps the document point under a screen position fixed while the scale changes. */
export function zoomAt(view: View, px: number, py: number, scale: number, dpr: number): View {
  const next = Math.min(MAX_ZOOM * dpr, Math.max(MIN_ZOOM * dpr, scale));
  return { scale: next, x: view.x + px / view.scale - px / next, y: view.y + py / view.scale - py / next };
}
