/** Saved layer styles. They stay in the browser, and can be shared as files. */
import type { App } from "./app.svelte.ts";
import type { Tip } from "./brushes.svelte.ts";
import type { Layer, Style } from "./engine.ts";
import { tr } from "./i18n.ts";
import { readStore, writeStore } from "./store.ts";

/** A style with the fill opacity that belongs to it. */
export interface Look {
  style: Style | null;
  fill: number;
}
export interface SavedStyle extends Look {
  name: string;
}

const VERSION = 1;
const object = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);

/** The engine checks the settings themselves when a style is used. */
export function parseStyles(text: string): { styles: SavedStyle[]; patterns: Tip[] } {
  const bad = new Error(tr("This is not a file with styles, or it is damaged."));
  let all: unknown;
  try {
    all = JSON.parse(text);
  } catch {
    throw bad;
  }
  if (!object(all) || !Array.isArray(all.styles) || !Array.isArray(all.patterns)) throw bad;
  if (all.webstudio_styles !== VERSION) throw new Error(tr("These styles were saved by a newer version of WebStudio."));
  const styles = all.styles.map((s: unknown): SavedStyle => {
    if (!object(s) || typeof s.name !== "string" || !s.name || !object(s.style) || typeof s.fill !== "number" || !(s.fill >= 0 && s.fill <= 1)) throw bad;
    return { name: s.name.slice(0, 255), style: s.style as Style, fill: s.fill };
  });
  const patterns = all.patterns.map((t: unknown): Tip => {
    if (!object(t) || typeof t.data !== "string" || ![t.id, t.width, t.height].every(Number.isInteger)) throw bad;
    return { id: t.id as number, width: t.width as number, height: t.height as number, data: t.data };
  });
  return { styles, patterns };
}

export class Styles {
  list: SavedStyle[] = $state.raw([]);
  copied: Look | null = $state.raw(null);

  constructor(readonly app: App) {
    try {
      const text = readStore("styles");
      if (text) this.list = parseStyles(text).styles;
    } catch {
      // What is stored cannot be read any more, so there is nothing to offer.
    }
  }

  #store(): void {
    try {
      writeStore("styles", JSON.stringify({ webstudio_styles: VERSION, styles: this.list, patterns: [] }));
    } catch {
      this.app.notice(tr("This browser cannot keep the styles after the page closes. Save them as a file to keep them."), "error");
    }
  }

  /** How a layer looks. Its pattern becomes one of those in the browser, so that other documents can use it. */
  of(l: Layer): Look {
    const look = JSON.parse(JSON.stringify({ style: l.style, fill: l.fill })) as Look;
    if (look.style?.pattern) this.app.brushes.keepPattern(this.app.engine.tipFromStyle(l.id));
    return look;
  }

  save(name: string, l: Layer): void {
    this.list = [...this.list.filter((s) => s.name !== name), { name, ...this.of(l) }].sort((a, b) => a.name.localeCompare(b.name));
    this.#store();
  }

  remove(name: string): void {
    this.list = this.list.filter((s) => s.name !== name);
    this.#store();
  }

  /** Gives a look to every chosen layer or group, in one step. */
  use(look: Look): Promise<boolean> {
    const { app } = this;
    const to = app.chosen.filter((l) => l.kind !== "adjustment");
    if (!to.length) app.notice(tr("Adjustment layers have no style. Choose another layer."));
    return to.length ? app.change("batch", { steps: to.flatMap((l) => [
      { name: "layer.set_style", params: { id: l.id, style: look.style } }, { name: "layer.set", params: { id: l.id, fill: look.fill } },
    ]) }) : Promise.resolve(false);
  }

  file(styles: SavedStyle[]): string {
    return JSON.stringify({ webstudio_styles: VERSION, styles, patterns: this.app.brushes.patterns.filter((p) => styles.some((s) => s.style?.pattern?.id === p.id)) });
  }

  /** Adds the styles in a file. Those with a name that is taken get a number. */
  open(text: string): string[] {
    const from = parseStyles(text);
    this.app.brushes.addPatterns(from.patterns);
    const names: string[] = [];
    for (const s of from.styles) {
      let name = s.name;
      for (let i = 2; this.list.some((x) => x.name === name); i++) name = `${s.name} ${i}`;
      this.list = [...this.list, { ...s, name }].sort((a, b) => a.name.localeCompare(b.name));
      names.push(name);
    }
    this.#store();
    return names;
  }
}
