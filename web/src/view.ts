import type { Point } from "./handles.ts";
import type { View } from "./renderer.ts";

export const MIN_ZOOM = 0.05;
export const MAX_ZOOM = 32;

/** Keeps the document point under a screen position fixed while the scale changes. */
export function zoomAt(view: View, px: number, py: number, scale: number, dpr: number): View {
  const next = Math.min(MAX_ZOOM * dpr, Math.max(MIN_ZOOM * dpr, scale));
  return { ...view, scale: next, x: view.x + px / view.scale - px / next, y: view.y + py / view.scale - py / next };
}

const parts = (degrees: number) => {
  const r = (degrees * Math.PI) / 180;
  return [Math.cos(r), Math.sin(r)] as const;
};

/** Turns a point clockwise around the origin. */
export function turnBy([x, y]: Point, degrees: number): Point {
  const [c, s] = parts(degrees);
  return [x * c - y * s, x * s + y * c];
}

/** The size of the box around a turned box. */
export function around(w: number, h: number, degrees: number): Point {
  const [c, s] = parts(degrees).map(Math.abs) as [number, number];
  // Without the small remainder that quarter turns leave.
  return [Math.ceil(w * c + h * s - 1e-6), Math.ceil(w * s + h * c - 1e-6)];
}

/** From -179 to 180. */
export const wrapped = (degrees: number) => {
  const d = ((degrees % 360) + 360) % 360;
  return d > 180 ? d - 360 : d;
};
