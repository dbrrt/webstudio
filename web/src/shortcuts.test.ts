import { expect, test } from "bun:test";
import { assign, keysOf, pressed, type Changed } from "./shortcuts.ts";

const event = (key: string, on: string[] = []) => ({ key, ctrlKey: on.includes("ctrl"), metaKey: on.includes("meta"), altKey: on.includes("alt"), shiftKey: on.includes("shift") });

test("key events have the names that shortcuts use", () => {
  expect(pressed(event("k", ["ctrl"]), false)).toEqual({ keys: "Mod+K" });
  expect(pressed(event("k", ["meta"]), true)).toEqual({ keys: "Mod+K" });
  expect(pressed(event("Z", ["ctrl", "shift"]), false)).toEqual({ keys: "Mod+Shift+Z" });
  expect(pressed(event("F5"), false)).toEqual({ keys: "F5" });
  expect(pressed(event("?", ["shift"]), false)).toEqual({ keys: "?" });
  expect(pressed(event("ArrowUp", ["shift"]), false)).toEqual({ keys: "Shift+ArrowUp" });
  expect(pressed(event("Shift", ["shift"]), false)).toBeNull();
  for (const bad of [event("Escape"), event("ArrowUp"), event("a", ["alt"]), event("a", ["meta"])]) expect(pressed(bad, false)).toHaveProperty("problem");
});

test("no two actions ever share keys", () => {
  const normal = new Map([["undo", "Mod+Z"], ["save", "Mod+S"], ["fit", "0"]]);
  let changed: Changed = {};
  const set = (id: string, keys: string) => {
    const r = assign(normal, changed, id, keys);
    changed = r.changed;
    return r.from;
  };
  const of = (id: string) => keysOf(normal, changed, id);
  expect(set("fit", "Mod+Z")).toBe("undo");
  expect([of("fit"), of("undo"), of("save")]).toEqual(["Mod+Z", undefined, "Mod+S"]);
  expect(set("export", "0")).toBeUndefined();
  // Another action has its first keys now, and loses them again.
  expect(set("fit", "0")).toBe("export");
  expect(changed).toEqual({ undo: "" });
  set("undo", "Mod+Z");
  expect(changed).toEqual({});
  // Keys that a later version uses for something new stay with the action that a person gave them to.
  set("fit", "Shift+Q");
  normal.set("new", "Shift+Q");
  expect([of("fit"), of("new")]).toEqual(["Shift+Q", undefined]);
});
