import { expect, test } from "bun:test";
import { zoomAt } from "./view.ts";
import { crc32, assemble } from "./recovery.ts";
import { flatten } from "./images.ts";

test("zooming keeps the point under the pointer", () => {
  const a = { x: 12, y: -7, scale: 0.5 };
  const b = zoomAt(a, 300, 200, 3, 1);
  expect(b.x + 300 / b.scale).toBeCloseTo(a.x + 300 / a.scale, 9);
  expect(b.y + 200 / b.scale).toBeCloseTo(a.y + 200 / a.scale, 9);
});

test("zoom stays between 5% and 3200%", () => {
  expect(zoomAt({ x: 0, y: 0, scale: 1 }, 0, 0, 1e9, 2).scale).toBe(64);
  expect(zoomAt({ x: 0, y: 0, scale: 1 }, 0, 0, 0, 2).scale).toBe(0.1);
});

test("CRC-32 matches the published check value", () => {
  expect(crc32(new TextEncoder().encode("123456789"))).toBe(0xcbf43926);
});

test("a recovered file lists its tiles", () => {
  const file = assemble(new Uint8Array([1, 2]), [{ gen: 7, data: new Uint8Array(65536) }]);
  expect(file.length).toBe(2 + 4 + 14 + 65536);
  expect([...file.slice(2, 12)]).toEqual([1, 0, 0, 0, 7, 0, 0, 0, 1, 0]);
});

test("flattening fills transparency", () => {
  const px = new Uint8ClampedArray([0, 0, 0, 0, 100, 100, 100, 255]);
  flatten(px, [255, 0, 10]);
  expect([...px]).toEqual([255, 0, 10, 255, 100, 100, 100, 255]);
});
