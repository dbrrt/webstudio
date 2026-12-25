/** The curve through some points at 0 to 255, as in `curve` in `engine/src/adjust.zig`. For drawing only. */
import type { Point } from "./engine.ts";

export function curve(p: Point[]): number[] {
  const slope = (k: number) => (p[k + 1]!.y - p[k]!.y) / (p[k + 1]!.x - p[k]!.x);
  const tangent = (k: number) => {
    if (k === 0) return slope(0);
    if (k === p.length - 1) return slope(k - 1);
    const [a, b] = [slope(k - 1), slope(k)];
    return a * b <= 0 ? 0 : (2 * a * b) / (a + b);
  };
  return Array.from({ length: 256 }, (_, x) => {
    if (x <= p[0]!.x) return Math.round(p[0]!.y);
    if (x >= p.at(-1)!.x) return Math.round(p.at(-1)!.y);
    const i = p.findIndex((q) => q.x >= x) - 1;
    const [a, b] = [p[i]!, p[i + 1]!];
    const h = b.x - a.x;
    const t = (x - a.x) / h;
    const [t2, t3] = [t * t, t * t * t];
    const y = (2 * t3 - 3 * t2 + 1) * a.y + (t3 - 2 * t2 + t) * h * tangent(i) + (3 * t2 - 2 * t3) * b.y + (t3 - t2) * h * tangent(i + 1);
    return Math.round(Math.min(255, Math.max(0, y)));
  });
}
