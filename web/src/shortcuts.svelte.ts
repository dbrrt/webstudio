/** Which keys run which action. Only what a person changed is stored. */
import type { App } from "./app.svelte.ts";
import { assign, keysOf, type Changed } from "./shortcuts.ts";
import { tr } from "./i18n.ts";
import { readStore, writeStore } from "./store.ts";

export class Shortcuts {
  /** By action. An empty text means that the action has none. */
  changed: Changed = $state.raw({});
  /** What each action has when nothing is changed. */
  readonly #normal = new Map<string, string>();

  constructor(readonly app: App) {
    try {
      const all: unknown = JSON.parse(readStore("shortcuts") ?? "{}");
      if (all && typeof all === "object") this.changed = Object.fromEntries(Object.entries(all).filter(([, v]) => typeof v === "string"));
    } catch {
      // What is stored cannot be read any more.
    }
  }

  /** Called once for every action that has keys from the start. */
  start(id: string, keys: string): void {
    this.#normal.set(id, keys);
  }

  of(id: string): string | undefined {
    return keysOf(this.#normal, this.changed, id);
  }

  /** Gives an action keys, or none. Returns the action that lost them. */
  set(id: string, keys: string): string | undefined {
    const { changed, from } = assign(this.#normal, this.changed, id, keys);
    this.#store(changed);
    return from;
  }

  reset(): void {
    this.#store({});
  }

  #store(changed: Changed): void {
    this.changed = changed;
    try {
      writeStore("shortcuts", JSON.stringify(changed));
    } catch {
      this.app.notice(tr("This browser cannot keep the shortcuts after the page closes."), "error");
    }
  }
}
