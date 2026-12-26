/** The arithmetic behind points and curves of paths. */
import type { Outline, PathNode } from "./engine.ts";
import type { Point } from "./handles.ts";

export interface Matrix { a: number; b: number; c: number; d: number; e: number; f: number }

export const mapped = (m: Matrix, [x, y]: Point): Point => [m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f];

export function inverse(m: Matrix): Matrix {
  const det = m.a * m.d - m.b * m.c;
  return {
    a: m.d / det, b: -m.b / det, c: -m.c / det, d: m.a / det,
    e: (m.c * m.f - m.d * m.e) / det, f: (m.b * m.e - m.a * m.f) / det,
  };
}

export const corner = ([x, y]: Point): PathNode => [x, y, 0, 0, 0, 0];
export const before = (n: PathNode): Point => [n[0] + n[2], n[1] + n[3]];
export const after = (n: PathNode): Point => [n[0] + n[4], n[1] + n[5]];
export const curved = (n: PathNode): boolean => n.slice(2).some((v) => v !== 0);

/** Whether both handles lie on one line through the point, so that the curve has no corner there. */
export function smooth(n: PathNode): boolean {
  const [, , bx, by, ax, ay] = n;
  const [p, q] = [Math.hypot(bx, by), Math.hypot(ax, ay)];
  return p > 0 && q > 0 && Math.abs(bx * ay - by * ax) < p * q * 1e-3 && bx * ax + by * ay < 0;
}

/** Moves one handle to a place. The other one keeps its length and stays opposite, unless `alone`. */
export function pulled(n: PathNode, which: "before" | "after", to: Point, alone: boolean): PathNode {
  const v: Point = [to[0] - n[0], to[1] - n[1]];
  let other: Point = which === "before" ? [n[4], n[5]] : [n[2], n[3]];
  const len = Math.hypot(...v);
  if (!alone && smooth(n) && len > 0) {
    const k = -Math.hypot(...other) / len;
    other = [v[0] * k, v[1] * k];
  }
  return which === "before" ? [n[0], n[1], ...v, ...other] : [n[0], n[1], ...other, ...v];
}

/** Gives a corner two handles along its neighbors, or takes the handles away. */
export function toggled(nodes: PathNode[], i: number, closed: boolean): PathNode {
  const n = nodes[i]!;
  if (curved(n)) return corner([n[0], n[1]]);
  const at = (j: number) => (closed ? nodes[(j + nodes.length) % nodes.length]! : (nodes[j] ?? n));
  const [p, q] = [at(i - 1), at(i + 1)];
  const [dx, dy] = [(q[0] - p[0]) / 6, (q[1] - p[1]) / 6];
  if (!dx && !dy) return n;
  return [n[0], n[1], -dx, -dy, dx, dy];
}

type Curve = [Point, Point, Point, Point];
const curve = (p: PathNode, q: PathNode): Curve => [[p[0], p[1]], after(p), before(q), [q[0], q[1]]];
const mix = (a: Point, b: Point, t: number): Point => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];

/** Adds a point on the curve after node `i`, which keeps the shape. */
export function split(o: Outline, i: number, t: number): Outline {
  const [p, q] = [o.nodes[i]!, o.nodes[(i + 1) % o.nodes.length]!];
  const nodes = [...o.nodes];
  if (!p[4] && !p[5] && !q[2] && !q[3]) {
    nodes.splice(i + 1, 0, corner(mix([p[0], p[1]], [q[0], q[1]], t)));
    return { ...o, nodes };
  }
  const [a, b, c, d] = curve(p, q);
  const [ab, bc, cd] = [mix(a, b, t), mix(b, c, t), mix(c, d, t)];
  const [abc, bcd] = [mix(ab, bc, t), mix(bc, cd, t)];
  const m = mix(abc, bcd, t);
  nodes[i] = [p[0], p[1], p[2], p[3], ab[0] - a[0], ab[1] - a[1]];
  nodes[(i + 1) % nodes.length] = [q[0], q[1], cd[0] - d[0], cd[1] - d[1], q[4], q[5]];
  nodes.splice(i + 1, 0, [m[0], m[1], abc[0] - m[0], abc[1] - m[1], bcd[0] - m[0], bcd[1] - m[1]]);
  return { ...o, nodes };
}

/** The place on a set of outlines that is closest to a point. */
export function closest(all: Outline[], to: Point): { outline: number; node: number; t: number; distance: number } | null {
  let best: { outline: number; node: number; t: number; distance: number } | null = null;
  all.forEach((o, outline) => {
    for (let node = 0; node < o.nodes.length - (o.closed ? 0 : 1); node++) {
      const [a, b, c, d] = curve(o.nodes[node]!, o.nodes[(node + 1) % o.nodes.length]!);
      for (let s = 0; s <= 64; s++) {
        const t = s / 64;
        const u = 1 - t;
        const [x, y] = [0, 1].map((k) => u * u * u * a[k]! + 3 * u * u * t * b[k]! + 3 * u * t * t * c[k]! + t * t * t * d[k]!) as Point;
        const distance = Math.hypot(x - to[0], y - to[1]);
        if (!best || distance < best.distance) best = { outline, node, t, distance };
      }
    }
  });
  return best;
}

/** The outlines without one point. An outline that has too few points left goes as well. */
export function without(all: Outline[], outline: number, node: number): Outline[] {
  const o = all[outline]!;
  const nodes = o.nodes.filter((_, i) => i !== node);
  if (nodes.length >= 2) return all.with(outline, { ...o, nodes });
  // The next one would lose what it is a hole in.
  const rest = all.filter((_, i) => i !== outline);
  if (rest[outline]?.op === "same" && o.op !== "same") rest[outline] = { ...rest[outline]!, op: o.op };
  return rest;
}

/** What an SVG path element draws. `place` gives where a point is on the page. */
export function drawn(all: Pick<Outline, "nodes" | "closed">[], place: (p: Point) => Point): string {
  const at = (p: Point) => place(p).map((v) => Number(v.toFixed(3))).join(" ");
  return all.map(({ nodes, closed }) => {
    let d = nodes.length ? `M${at([nodes[0]![0], nodes[0]![1]])}` : "";
    for (let i = 1; i < nodes.length + (closed ? 1 : 0); i++) {
      const [, b, c, e] = curve(nodes[i - 1]!, nodes[i % nodes.length]!);
      d += `C${at(b)} ${at(c)} ${at(e)}`;
    }
    return d + (closed ? "Z" : "");
  }).join("");
}
