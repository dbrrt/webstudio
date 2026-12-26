import { expect, test } from "bun:test";
import { MOST_SWATCHES, readPalette, writePalette, type Swatch } from "./palette.ts";

const some: Swatch[] = [{ name: "Deep sea", color: [0, 20, 200] }, { name: "", color: [255, 255, 255] }, { name: "12 o'clock # sun", color: [9, 8, 7] }];

test("palettes come back from a file", () => {
  expect(readPalette(writePalette("Mine", some))).toEqual(some);
  expect(readPalette(writePalette("Two\nlines", [{ name: "a\nb", color: [1, 2, 3] }]))).toEqual([{ name: "a b", color: [1, 2, 3] }]);
});

test("palettes from other programs", () => {
  expect(readPalette("GIMP Palette\r\nName: Test\r\n# note\r\n255   0  10 Red one\r\n\r\n  0 1 2\r\n")).toEqual([{ name: "Red one", color: [255, 0, 10] }, { name: "", color: [0, 1, 2] }]);
});

test("damaged palettes are refused", () => {
  for (const bad of ["", "RIFF", "GIMP Palette\n", "GIMP Palette\n1 2\n", "GIMP Palette\n1 2 300 x\n", "GIMP Palette\n-1 2 3 x\n", `GIMP Palette\n${"1 2 3 x\n".repeat(MOST_SWATCHES + 1)}`])
    expect(() => readPalette(bad)).toThrow(/palette/i);
});
