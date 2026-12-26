import { expect, test } from "bun:test";
import type { Outline, PathNode } from "./engine.ts";
import { closest, corner, drawn, inverse, mapped, pulled, smooth, split, toggled, without } from "./path.ts";

const box: Outline = { op: "add", closed: true, nodes: [corner([0, 0]), corner([10, 0]), corner([10, 10]), corner([0, 10])] };
const wave: Outline = { op: "add", closed: false, nodes: [[0, 0, 0, 0, 10, 20], [40, 0, -10, 20, 0, 0]] };
const place = (o: Outline, i: number, t: number) => {
  const c = closest([split(o, i, t)], [0, 0]);
  return c;
};

test("a new point keeps the shape", () => {
  expect(split(box, 0, 0.5).nodes[1]).toEqual([5, 0, 0, 0, 0, 0]);
  expect(split(box, 3, 0.5).nodes).toHaveLength(5);
  const cut = split(wave, 0, 0.3);
  expect(cut.nodes).toHaveLength(3);
  // Points of the old curve lie on the new ones.
  for (const t of [0.1, 0.25, 0.5, 0.8]) {
    const u = 1 - t;
    const p: [number, number] = [3 * u * u * t * 10 + 3 * u * t * t * 30 + t ** 3 * 40, 3 * u * u * t * 20 + 3 * u * t * t * 20];
    expect(closest([cut], p)!.distance).toBeLessThan(0.5);
  }
  expect(place(box, 0, 0.5)!.distance).toBe(0);
});

test("handles stay opposite unless one moves alone", () => {
  const n: PathNode = [10, 10, -5, 0, 10, 0];
  expect(smooth(n)).toBe(true);
  const p = pulled(n, "after", [10, 20], false);
  expect(p.slice(4)).toEqual([0, 10]);
  expect(p[2]).toBeCloseTo(0);
  expect(p[3]).toBeCloseTo(-5);
  expect(pulled(n, "after", [10, 20], true).slice(2, 4)).toEqual([-5, 0]);
  expect(smooth(corner([1, 2]))).toBe(false);
});

test("corners become curves and back", () => {
  const round = toggled(box.nodes, 1, true);
  expect(smooth(round)).toBe(true);
  expect(toggled([box.nodes[0]!, round], 1, true)).toEqual([10, 0, 0, 0, 0, 0]);
});

test("removing points ends an outline with too few of them", () => {
  expect(without([box], 0, 1)[0]!.nodes).toHaveLength(3);
  const line: Outline = { op: "subtract", closed: false, nodes: box.nodes.slice(0, 2) };
  expect(without([line, { ...box, op: "same" }], 0, 0)).toEqual([{ ...box, op: "subtract" }]);
});

test("coordinates go to the page and back, and paths are drawn", () => {
  const m = { a: 2, b: 0.5, c: -1, d: 3, e: 7, f: -4 };
  const p = mapped(inverse(m), mapped(m, [12, 34]));
  expect(p[0]).toBeCloseTo(12);
  expect(p[1]).toBeCloseTo(34);
  expect(drawn([{ closed: false, nodes: box.nodes.slice(0, 2) }], (q) => q)).toBe("M0 0C0 0 10 0 10 0");
  expect(drawn([box], (q) => q).endsWith("Z")).toBe(true);
});
