import { describe, expect, test } from "bun:test";
import type { Text } from "./engine.ts";
import { characters, lookOf, restyle, retype } from "./text.ts";

const RED = [255, 0, 0];
const text = (s: string, styles: object[] = []) => ({ text: s, font: "A", size: 10, color: [0, 0, 0], styles }) as unknown as Text;
/** Which letters are red, as a picture. */
const reds = (t: Text) => [...t.text].map((_, i) => (t.styles.some((s) => i >= s.from && i < s.to && s.color?.[0] === 255) ? "#" : ".")).join("");

test("characters outside the basic plane count once", () => expect(characters("a😀b", 3)).toBe(2));

describe("restyle", () => {
  test("styles some letters, and joins and splits what is there", () => {
    let t = restyle(text("abcdef"), 1, 3, { color: RED });
    expect(reds(t)).toBe(".##...");
    t = restyle(t, 3, 5, { color: RED });
    expect(t.styles).toEqual([{ from: 1, to: 5, color: RED }]);
    t = restyle(t, 2, 4, { size: 20 });
    expect(t.styles.map((s) => [s.from, s.to, s.size ?? null])).toEqual([[1, 2, null], [2, 4, 20], [4, 5, null]]);
    expect(reds(t)).toBe(".####.");
    expect(reds(restyle(t, 0, 3, { color: [0, 0, 0] }))).toBe("...##.");
    expect(restyle(t, 3, 6, { size: 20 }).styles.map((s) => [s.from, s.to, s.size ?? null])).toEqual([[1, 2, null], [2, 5, 20], [5, 6, 20]]);
  });
  test("changes the text itself for all letters", () => {
    const t = restyle(restyle(text("abc"), 0, 1, { color: RED, size: 5 }), 0, 3, { color: [1, 1, 1] });
    expect(t.color).toEqual([1, 1, 1]);
    expect(t.styles).toEqual([{ from: 0, to: 1, color: null, size: 5 } as never]);
  });
});

describe("retype", () => {
  const t = text("abcdef", [{ from: 2, to: 4, color: RED }]);
  for (const [next, want] of [
    ["Xabcdef", "...##.."], ["abXcdef", "...##.."], ["abcXdef", "..###.."], ["abcdXef", "..###.."], ["abcdeXf", "..##..."],
    ["abcd", "..##"], ["abef", "...."], ["bcdef", ".##.."], ["ab", ".."], ["", ""], ["abcdef!", "..##..."],
  ] as const) test(`${next || "nothing"}`, () => expect(reds(retype(t, next))).toBe(want));
  test("a style at the start grows with what is typed before it", () => {
    expect(reds(retype(text("ab", [{ from: 0, to: 1, color: RED }]), "xab"))).toBe("##.");
  });
});

test("lookOf tells what letters have in common", () => {
  const t = text("abcd", [{ from: 1, to: 2, size: 20 }, { from: 2, to: 3, size: 20, color: RED }]);
  expect(lookOf(t, 0, 1)).toEqual({ font: "A", size: 10, color: [0, 0, 0] });
  expect(lookOf(t, 1, 3)).toEqual({ font: "A", size: 20, color: null });
  expect(lookOf(t, 2, 4)).toEqual({ font: "A", size: null, color: null });
});
