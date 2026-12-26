import { expect, test } from "bun:test";
import { closest, edges, measured, rulerStep, straight } from "./aids.ts";
import { around, turnBy, wrapped } from "./view.ts";

test("numbers on a ruler are round and far enough apart", () => {
  expect(rulerStep(1, 50)).toBe(50);
  expect(rulerStep(0.9, 50)).toBe(100);
  expect(rulerStep(4, 50)).toBe(20);
  expect(rulerStep(32, 50)).toBe(2);
  expect(rulerStep(100, 50)).toBe(1);
  expect(rulerStep(0.05, 50)).toBe(1000);
});

test("the closest place wins, and moves are whole pixels", () => {
  expect(closest([10, 30], [28, 13], 6)).toEqual({ by: -2, at: 28 });
  expect(closest([10], [17], 6)).toBeNull();
  expect(closest([10.5], [12], 6)!.by).toBe(2);
  expect(closest([47], [], 6, 50)).toEqual({ by: 3, at: 50 });
  expect(edges({ x: 10, y: 20, w: 5, h: 4 })).toEqual({ x: [10, 15, 12.5], y: [20, 24, 22] });
});

test("distances and angles", () => {
  expect(measured([10, 10], [40, 50])).toMatchObject({ width: 30, height: 40, distance: 50 });
  expect(measured([10, 10], [40, 50]).angle).toBeCloseTo(-53.1301, 3);
  expect(measured([0, 0], [10, -10]).angle).toBeCloseTo(45, 9);
  expect(measured([0, 0], [-5, 0]).angle).toBe(180);
  expect(measured([5, 5], [5, 5])).toEqual({ width: 0, height: 0, distance: 0, angle: 0 });
  for (const to of [[30, 28], [30, 2], [1, 30], [-30, -25]] as [number, number][]) expect(Math.abs(measured([0, 0], straight([0, 0], to)).angle) % 45).toBeCloseTo(0, 9);
});

test("the box around a turned view", () => {
  expect(around(300, 200, 0)).toEqual([300, 200]);
  expect(around(300, 200, 90)).toEqual([200, 300]);
  expect(around(300, 200, -180)).toEqual([300, 200]);
  expect(turnBy([1, 0], 90)[1]).toBeCloseTo(1, 9);
  expect([wrapped(190), wrapped(-180), wrapped(-540), wrapped(360)]).toEqual([-170, 180, 180, 0]);
});
