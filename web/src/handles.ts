import { tr } from "./i18n.ts";
/** The arithmetic behind the handles that change the shape of layers. */
export type Point = [number, number];
export interface Box { x: number; y: number; w: number; h: number }

/** The same numbers as in the form: scaled, then turned clockwise around the middle, then moved. */
export interface Turn { sx: number; sy: number; rotate: number; dx: number; dy: number }
export const STILL: Turn = { sx: 1, sy: 1, rotate: 0, dx: 0, dy: 0 };

const rad = (degrees: number) => (degrees * Math.PI) / 180;
const spin = ([x, y]: Point, degrees: number): Point => {
  const [s, c] = [Math.sin(rad(degrees)), Math.cos(rad(degrees))];
  return [x * c - y * s, x * s + y * c];
};
const middle = (b: Box): Point => [b.x + b.w / 2, b.y + b.h / 2];

/** Where a point of the box is, given as -1 to 1 in each direction. */
export function place(b: Box, t: Turn, [u, v]: Point): Point {
  const c = middle(b);
  const p = spin([(u * b.w * t.sx) / 2, (v * b.h * t.sy) / 2], t.rotate);
  return [c[0] + t.dx + p[0], c[1] + t.dy + p[1]];
}

/** The handle (u, v) goes to `to`, while the opposite side stays, or the middle when `center` is set. */
export function stretch(b: Box, t: Turn, [u, v]: Point, to: Point, even: boolean, center: boolean): Turn {
  const fixed = center ? place(b, t, [0, 0]) : place(b, t, [-u, -v]);
  const reach = spin([to[0] - fixed[0], to[1] - fixed[1]], -t.rotate);
  const parts = center ? 1 : 2;
  const size = (now: number, side: number, along: number, i: 0 | 1) => {
    if (!along) return now;
    let px = (reach[i] * along * 2) / parts;
    // Whole pixels stay sharp.
    if (t.rotate % 90 === 0) px = Math.round(px);
    return Math.abs(px) < 1 ? (px < 0 ? -1 : 1) / side : px / side;
  };
  let [sx, sy] = [size(t.sx, b.w, u, 0), size(t.sy, b.h, v, 1)];
  if (even) {
    const k = Math.max(u ? Math.abs(sx / t.sx) : 0, v ? Math.abs(sy / t.sy) : 0);
    [sx, sy] = [Math.sign(sx) * Math.abs(t.sx) * k, Math.sign(sy) * Math.abs(t.sy) * k];
  }
  const next = { ...t, sx, sy };
  const now = center ? place(b, next, [0, 0]) : place(b, next, [-u, -v]);
  return { ...next, dx: tidy(t.dx + fixed[0] - now[0]), dy: tidy(t.dy + fixed[1] - now[1]) };
}

/** Turns by as much as the pointer went around the middle. */
export function turned(b: Box, t: Turn, from: Point, to: Point, steps: boolean): Turn {
  const c = place(b, t, [0, 0]);
  const angle = (p: Point) => (Math.atan2(p[1] - c[1], p[0] - c[0]) * 180) / Math.PI;
  let r = t.rotate + angle(to) - angle(from);
  r = steps ? Math.round(r / 15) * 15 : Math.round(r * 10) / 10;
  return { ...t, rotate: ((((r + 180) % 360) + 360) % 360) - 180 };
}

const tidy = (v: number) => Math.round(v * 1e6) / 1e6;

/** An even mesh, row by row. */
export function grid(b: Box, columns: number, rows: number): Point[] {
  return Array.from({ length: (columns + 1) * (rows + 1) }, (_, i): Point => [b.x + (b.w * (i % (columns + 1))) / columns, b.y + (b.h * Math.floor(i / (columns + 1))) / rows]);
}

/** Whether four corners make a shape without a dent, going around clockwise or the other way. */
export function convex(p: Point[]): boolean {
  let sign = 0;
  for (let i = 0; i < 4; i++) {
    const [a, b, c] = [p[i]!, p[(i + 1) % 4]!, p[(i + 2) % 4]!];
    const turn = (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]);
    if (Math.abs(turn) <= 1e-3 || sign * turn < 0) return false;
    sign = turn;
  }
  return true;
}

/** Shapes to bend a layer into. `amount` goes from -1 to 1. */
export const BENDS = { arc: tr("Arc"), wave: tr("Wave"), bulge: tr("Bulge"), rise: tr("Rise to the right") } as const;
export const BEND_PARTS = 6;
export function bend(b: Box, kind: keyof typeof BENDS, amount: number): Point[] {
  return grid(b, BEND_PARTS, BEND_PARTS).map(([x, y]): Point => {
    const [u, v] = [((x - b.x) / b.w) * 2 - 1, ((y - b.y) / b.h) * 2 - 1];
    if (kind === "arc") return [x, y - (amount * b.h * (1 - u * u)) / 2];
    if (kind === "wave") return [x, y - (amount * b.h * Math.sin(u * Math.PI)) / 4];
    if (kind === "rise") return [x, y - (amount * b.h * ((u + 1) / 2) ** 2) / 2];
    const k = 1 + amount * 0.5 * (1 - u * u) * (1 - v * v);
    return [b.x + ((u * k + 1) * b.w) / 2, b.y + ((v * k + 1) * b.h) / 2];
  });
}
