import { expect, test } from "bun:test";
import { actions, matches, SHELL } from "./actions.ts";
import type { App } from "./app.svelte.ts";
import { menusOf, type Entry } from "./menus.ts";

const ids = (list: Entry[]): string[] => list.flatMap((e) => (e === "-" ? [] : "items" in e ? ids(e.items) : [e.id]));

test("menus list every action except the tools, and nothing else", () => {
  for (const kind of ["layers", "paths"] as const) {
    const listed = new Set(menusOf(kind).flatMap((m) => ids(m.items)));
    const all = actions({ kind } as App).map((a) => a.id).filter((id) => !id.startsWith("tool-"));
    expect(all.filter((id) => !listed.has(id) && !SHELL.includes(id)).sort()).toEqual([]);
    expect([...listed].filter((id) => !all.includes(id)).sort()).toEqual([]);
  }
});

test("no two actions share a shortcut", () => {
  for (const kind of ["layers", "paths"] as const) {
    const keys = actions({ kind } as App).flatMap((a) => a.keys ?? []);
    expect(new Set(keys).size).toBe(keys.length);
  }
});
test("the plus key works as a shortcut, with or without Shift", () => {
  for (const shiftKey of [true, false]) expect(matches({ key: "+", shiftKey, ctrlKey: false, metaKey: false, altKey: false } as KeyboardEvent, "+")).toBe(true);
});
