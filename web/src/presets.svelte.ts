/** Export settings under a name. They stay in the browser. */
import type { App } from "./app.svelte.ts";
import { readSettings, START, type Settings } from "./export.ts";
import { tr } from "./i18n.ts";
import { readStore, writeStore } from "./store.ts";

export interface Preset { name: string; settings: Settings }
const MOST = 100;

export class Presets {
  list: Preset[] = $state.raw([]);
  readonly start: Settings;
  /** The newest settings, for the next export. */
  last: Settings;

  constructor(readonly app: App) {
    this.start = app.kind === "paths" ? { ...START, type: "svg" } : START;
    this.last = this.start;
    try {
      const kept: unknown = JSON.parse(readStore("export-presets") ?? "[]");
      if (Array.isArray(kept)) this.list = kept.filter((p) => typeof p?.name === "string" && p.name).slice(0, MOST).map((p) => ({ name: p.name.slice(0, 60), settings: readSettings(p.settings) }));
    } catch {
      // What is stored cannot be read any more.
    }
  }

  #set(list: Preset[]): void {
    this.list = list;
    try {
      writeStore("export-presets", JSON.stringify(list));
    } catch {
      this.app.notice(tr("This browser cannot keep the presets after the page closes."), "error");
    }
  }

  /** The same name replaces an earlier preset. Returns whether there was room. */
  save(name: string, settings: Settings): boolean {
    const others = this.list.filter((p) => p.name !== name);
    if (others.length === MOST) return this.app.notice(tr`There is room for ${MOST} presets. Delete one first.`, "error"), false;
    this.#set([...others, { name, settings: { ...settings } }].sort((a, b) => a.name.localeCompare(b.name)));
    return true;
  }

  remove(name: string): void {
    this.#set(this.list.filter((p) => p.name !== name));
  }
}
