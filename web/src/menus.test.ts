import { expect, test } from "bun:test";
import { actions } from "./actions.ts";
import type { App } from "./app.svelte.ts";
import { MENUS, type Entry } from "./menus.ts";

const ids = (list: Entry[]): string[] => list.flatMap((e) => (e === "-" ? [] : "items" in e ? ids(e.items) : [e.id]));

test("menus list every action except the tools, and nothing else", () => {
  const listed = new Set(MENUS.flatMap((m) => ids(m.items)));
  const all = actions({} as App).map((a) => a.id).filter((id) => !id.startsWith("tool-"));
  expect([...listed].sort()).toEqual(all.sort());
});

test("no two actions share a shortcut", () => {
  const keys = actions({} as App).flatMap((a) => a.keys ?? []);
  expect(new Set(keys).size).toBe(keys.length);
});
