/** The arithmetic behind rulers, snapping and measuring. */
import type { Box, Point } from "./handles.ts";

/** Places that things snap to, in each direction. */
export interface Places { x: number[]; y: number[] }

/** The distance in document pixels between two numbers on a ruler that are at least `apart` pixels of the page from each other. */
export function rulerStep(scale: number, apart: number): number {
  const least = Math.max(1, apart / scale);
  const ten = 10 ** Math.floor(Math.log10(least));
  return [1, 2, 5, 10].map((v) => v * ten).find((v) => v >= least - 1e-9)!;
}

/** How far to move so that one of the points of `mine` meets the closest place, or null when none is within `reach`. */
export function closest(mine: number[], places: number[], reach: number, grid = 0): { by: number; at: number } | null {
  let best: { by: number; at: number } | null = null;
  const look = (m: number, at: number) => {
    // Everything stays on whole pixels.
    const by = Math.round(at - m);
    if (Math.abs(at - m) <= reach && (!best || Math.abs(by) < Math.abs(best.by))) best = { by, at };
  };
  for (const m of mine) for (const at of places) look(m, at);
  if (grid) for (const m of mine) look(m, Math.round(m / grid) * grid);
  return best;
}

/** The edges and the middle of a box. */
export const edges = (b: Box): Places => ({ x: [b.x, b.x + b.w, b.x + b.w / 2], y: [b.y, b.y + b.h, b.y + b.h / 2] });

/** Angles go up counterclockwise from the right, from -180 to 180 degrees. */
export function measured([ax, ay]: Point, [bx, by]: Point): { width: number; height: number; distance: number; angle: number } {
  const [w, h] = [bx - ax, by - ay];
  const angle = w || h ? (Math.atan2(-h, w) * 180) / Math.PI : 0;
  return { width: Math.abs(w), height: Math.abs(h), distance: Math.hypot(w, h), angle: Object.is(angle, -0) ? 0 : angle === -180 ? 180 : angle };
}

/** The end of a line, moved so that its angle is a multiple of 45 degrees. */
export function straight([ax, ay]: Point, [bx, by]: Point): Point {
  const [w, h] = [bx - ax, by - ay];
  const turn = Math.round(Math.atan2(h, w) / (Math.PI / 4)) * (Math.PI / 4);
  const [c, s] = [Math.round(Math.cos(turn)), Math.round(Math.sin(turn))];
  const long = c && s ? Math.round((w * c + h * s) / 2) : Math.round(w * c + h * s);
  return [ax + c * long, ay + s * long];
}
