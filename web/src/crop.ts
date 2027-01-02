import type { Area } from "./engine.ts";
import type { Point } from "./handles.ts";

/** Clips a crop rectangle to whole pixels inside a document, or returns null when empty. */
export function clampCrop(box: Area, width: number, height: number): Area | null {
  const x = Math.max(0, Math.min(width, Math.round(box.x)));
  const y = Math.max(0, Math.min(height, Math.round(box.y)));
  const x2 = Math.max(0, Math.min(width, Math.round(box.x + box.width)));
  const y2 = Math.max(0, Math.min(height, Math.round(box.y + box.height)));
  const [w, h] = [x2 - x, y2 - y];
  return w > 0 && h > 0 ? { x, y, width: w, height: h } : null;
}

/** Moves a crop rectangle by `(dx, dy)`, keeping its size inside the document. */
export function moveCrop(box: Area, dx: number, dy: number, width: number, height: number): Area {
  const w = Math.min(box.width, width);
  const h = Math.min(box.height, height);
  return {
    x: Math.max(0, Math.min(width - w, Math.round(box.x + dx))),
    y: Math.max(0, Math.min(height - h, Math.round(box.y + dy))),
    width: w,
    height: h,
  };
}

/** Moves one edge or corner of a crop rectangle to `to`, keeping at least 1 × 1 px inside the document. */
export function resizeCrop(box: Area, side: Point, to: Point, width: number, height: number): Area {
  let left = box.x;
  let top = box.y;
  let right = box.x + box.width;
  let bottom = box.y + box.height;
  if (side[0] === -1) left = Math.max(0, Math.min(right - 1, Math.round(to[0])));
  else if (side[0] === 1) right = Math.max(left + 1, Math.min(width, Math.round(to[0])));
  if (side[1] === -1) top = Math.max(0, Math.min(bottom - 1, Math.round(to[1])));
  else if (side[1] === 1) bottom = Math.max(top + 1, Math.min(height, Math.round(to[1])));
  return { x: left, y: top, width: right - left, height: bottom - top };
}

const RESIZE_CURSORS = ["ew-resize", "nwse-resize", "ns-resize", "nesw-resize"] as const;

/** The resize cursor for a handle `(u, v)`, turned with the view angle. */
export function handleCursor([u, v]: Point, angle = 0): string {
  const deg = (Math.atan2(v, u) * 180) / Math.PI + angle;
  const step = ((Math.round(deg / 45) % 4) + 4) % 4;
  return RESIZE_CURSORS[step]!;
}
