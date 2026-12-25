import { expect, test } from "bun:test";
import { bend, BENDS, BEND_PARTS, convex, grid, place, STILL, stretch, turned, type Point } from "./handles.ts";

const box = { x: 10, y: 20, w: 40, h: 30 };
const near = (a: Point, b: Point) => a.forEach((v, i) => expect(v).toBeCloseTo(b[i]!, 5));

test("a handle goes where the pointer is, and the opposite side stays", () => {
  for (const rotate of [0, 33, 90]) for (const handle of [[1, 1], [-1, 1], [1, 0], [0, -1]] as Point[]) {
    const t = { ...STILL, rotate, dx: 3, dy: -2 };
    const at = place(box, t, handle);
    const away = place(box, t, [0, 0]);
    const to: Point = [at[0] + (at[0] - away[0]), at[1] + (at[1] - away[1])];
    const next = stretch(box, t, handle, to, false, false);
    near(place(box, next, [-handle[0], -handle[1]]), place(box, t, [-handle[0], -handle[1]]));
    near(place(box, next, handle), to);
    const both = stretch(box, t, handle, to, false, true);
    near(place(box, both, [0, 0]), away);
  }
});

test("keeping the proportions, whole pixels and mirroring", () => {
  const even = stretch(box, STILL, [1, 1], [70, 52], true, false);
  expect(even.sx).toBe(even.sy);
  expect(stretch(box, STILL, [1, 0], [60.4, 0], false, false)).toEqual({ sx: 50 / 40, sy: 1, rotate: 0, dx: 5, dy: 0 });
  expect(stretch(box, STILL, [1, 0], [-10, 0], false, false).sx).toBe(-0.5);
  // A layer never becomes nothing.
  expect(Math.abs(stretch(box, STILL, [1, 0], [10, 0], false, false).sx * box.w)).toBe(1);
});

test("turning follows the pointer, in steps when asked", () => {
  expect(turned(box, STILL, [100, 35], [30, 135], false).rotate).toBe(90);
  expect(turned(box, STILL, [100, 35], [96, 60], true).rotate).toBe(15);
  expect(turned(box, { ...STILL, rotate: 170 }, [100, 35], [30, 135], false).rotate).toBe(-100);
});

test("shapes that cannot be drawn are known, and no bend is an even mesh", () => {
  expect(convex([[0, 0], [10, 0], [10, 10], [0, 10]])).toBe(true);
  expect(convex([[0, 0], [10, 0], [2, 2], [0, 10]])).toBe(false);
  expect(convex([[0, 0], [10, 10], [10, 0], [0, 10]])).toBe(false);
  for (const kind of Object.keys(BENDS) as (keyof typeof BENDS)[]) bend(box, kind, 0).forEach((p, i) => near(p, grid(box, BEND_PARTS, BEND_PARTS)[i]!));
});
