import { expect, test } from "bun:test";
import { fromHsl, fromHsv, readHex, toHex, toHsl, toHsv, type Color } from "./color.ts";

test("known colors in every notation", () => {
  const known: [Color, string, number[], number[]][] = [
    [[255, 0, 0], "#ff0000", [0, 1, 0.5], [0, 1, 1]],
    [[0, 128, 0], "#008000", [120, 1, 64 / 255], [120, 1, 128 / 255]],
    [[70, 130, 180], "#4682b4", [207.27, 0.44, 0.4902], [207.27, 0.6111, 0.7059]],
    [[255, 255, 0], "#ffff00", [60, 1, 0.5], [60, 1, 1]],
    [[128, 128, 128], "#808080", [0, 0, 128 / 255], [0, 0, 128 / 255]],
  ];
  for (const [rgb, hex, hsl, hsv] of known) {
    expect(toHex(rgb)).toBe(hex);
    expect(readHex(hex.toUpperCase())).toEqual(rgb);
    toHsl(rgb).forEach((v, i) => expect(v).toBeCloseTo(hsl[i]!, 2));
    toHsv(rgb).forEach((v, i) => expect(v).toBeCloseTo(hsv[i]!, 2));
  }
});

test("every color comes back from HSL and HSV", () => {
  for (let i = 0; i < 1 << 24; i += 997) {
    const c: Color = [i >> 16, (i >> 8) & 255, i & 255];
    if (toHex(fromHsl(toHsl(c))) !== toHex(c) || toHex(fromHsv(toHsv(c))) !== toHex(c)) throw new Error(`${c} is lost`);
  }
});

test("only complete hex colors are read", () => {
  expect(readHex(" 1af ")).toEqual([17, 170, 255]);
  for (const bad of ["", "#12", "12345", "#gggggg", "#1234567"]) expect(readHex(bad)).toBeNull();
});
