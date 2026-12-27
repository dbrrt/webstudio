/** Colors to choose from. They stay in the browser, and can be shared as files. */
import type { App } from "./app.svelte.ts";
import { fromHex, toHex, type Color } from "./color.ts";
import { MOST_SWATCHES, readPalette, writePalette, type Swatch } from "./palette.ts";
import { tr } from "./i18n.ts";
import { readStore, writeStore } from "./store.ts";

const START = ["#000000", "#ffffff", "#808080", "#c0392b", "#e67e22", "#f1c40f", "#27ae60", "#16a085", "#2980b9", "#2c3e8f", "#8e44ad", "#d35f8d", "#6d4c33", "#e8cfa9"];

export class Swatches {
  list: Swatch[] = $state.raw([]);

  constructor(readonly app: App) {
    let kept: Swatch[] | null = null;
    try {
      const text = readStore("swatches");
      if (text) kept = readPalette(text);
    } catch {
      // What is stored cannot be read any more.
    }
    this.list = kept ?? START.map((name) => ({ name, color: fromHex(name) }));
  }

  #set(list: Swatch[]): void {
    this.list = list;
    try {
      writeStore("swatches", this.file());
    } catch {
      this.app.notice(tr("This browser cannot keep the swatches after the page closes. Save them as a file to keep them."), "error");
    }
  }

  file(): string {
    return writePalette(tr("WebStudio"), this.list);
  }

  /** Adds a color, unless it is there. */
  add(color: Color, name = toHex(color)): void {
    if (this.list.some((s) => toHex(s.color) === toHex(color))) return this.app.notice(tr`${toHex(color)} is already among the swatches.`);
    if (this.list.length === MOST_SWATCHES) return this.app.notice(tr`There is room for ${MOST_SWATCHES} swatches. Remove one first.`, "error");
    this.#set([...this.list, { name, color: [...color] }]);
  }

  remove(index: number): void {
    // The file format has no empty palettes.
    if (this.list.length === 1) return this.app.notice(tr("The last swatch stays. Add another one first."));
    this.#set(this.list.toSpliced(index, 1));
  }

  reset(): void {
    this.#set(START.map((name) => ({ name, color: fromHex(name) })));
  }

  /** Adds the colors in a file that are not there yet, and returns how many that were. */
  open(text: string): number {
    const have = new Set(this.list.map((s) => toHex(s.color)));
    const more = readPalette(text).filter((s) => !have.has(toHex(s.color)) && have.add(toHex(s.color)));
    if (this.list.length + more.length > MOST_SWATCHES) throw new Error(tr`There is room for ${MOST_SWATCHES} swatches. Remove some first.`);
    this.#set([...this.list, ...more]);
    return more.length;
  }
}
