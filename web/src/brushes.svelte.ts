/** Brush tips, patterns and saved brushes. They stay in the browser, and can be shared as files. */
import type { App, BrushOptions } from "./app.svelte.ts";
import { tr } from "./i18n.ts";
import { readStore, writeStore } from "./store.ts";

export interface Tip {
  /** Follows from the content, so it is the same everywhere. */
  id: number;
  width: number;
  height: number;
  /** One byte for each pixel, or four for a pattern, in Base64. */
  data: string;
}
export interface SavedBrush {
  name: string;
  options: BrushOptions;
}

const VERSION = 1;
export const START: BrushOptions = {
  size: 40, hardness: 0.8, opacity: 1, pressureSize: true, pressureOpacity: false,
  spacing: 0.08, angle: 0, roundness: 1, scatter: 0, vary: 0, flow: 1, airbrush: false, smooth: 0, tip: 0,
};

const object = (v: unknown): v is Record<string, unknown> => typeof v === "object" && v !== null && !Array.isArray(v);

/** Reads what this version knows, and fails on anything of the wrong kind. */
export function parseBrushes(text: string): { brushes: SavedBrush[]; tips: Tip[] } {
  const bad = new Error(tr("This is not a file with brushes, or it is damaged."));
  let all: unknown;
  try {
    all = JSON.parse(text);
  } catch {
    throw bad;
  }
  if (!object(all) || !Array.isArray(all.brushes) || !Array.isArray(all.tips)) throw bad;
  if (all.webstudio_brushes !== VERSION) throw new Error(tr("These brushes were saved by a newer version of WebStudio."));
  const tips = all.tips.map((t: unknown): Tip => {
    if (!object(t) || typeof t.data !== "string" || ![t.id, t.width, t.height].every(Number.isInteger)) throw bad;
    return { id: t.id as number, width: t.width as number, height: t.height as number, data: t.data };
  });
  const brushes = all.brushes.map((b: unknown): SavedBrush => {
    if (!object(b) || typeof b.name !== "string" || !b.name || !object(b.options)) throw bad;
    const options: Record<string, unknown> = { ...START };
    for (const [k, v] of Object.entries(START)) {
      const own = b.options[k];
      if (own === undefined) continue;
      if (typeof own !== typeof v || (typeof own === "number" && !Number.isFinite(own))) throw bad;
      options[k] = own;
    }
    return { name: b.name.slice(0, 255), options: options as unknown as BrushOptions };
  });
  return { brushes, tips };
}

const encode = (b: Uint8Array) => {
  let s = "";
  for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode(...b.subarray(i, i + 8192));
  return btoa(s);
};
const decode = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

export class Brushes {
  list: SavedBrush[] = $state.raw([]);
  tips: Tip[] = $state.raw([]);
  patterns: Tip[] = $state.raw([]);

  constructor(readonly app: App) {
    // Patterns are kept on their own, because they can take much more room.
    for (const key of ["brushes", "patterns"]) try {
      const text = readStore(key);
      if (text) this.#add(text);
    } catch {
      // What is stored cannot be read any more, so there is nothing to offer.
    }
  }

  #store(): void {
    try {
      writeStore("brushes", this.#text(this.list, this.tips));
    } catch {
      this.app.notice(tr("This browser cannot keep the brushes after the page closes. Save them as a file to keep them."), "error");
    }
  }

  #storePatterns(): void {
    try {
      writeStore("patterns", this.#text([], this.patterns));
    } catch {
      this.app.notice(tr("This browser has no room to keep the pattern after the page closes. A smaller one takes less."), "error");
    }
  }

  #text(brushes: SavedBrush[], tips: Tip[]): string {
    return JSON.stringify({ webstudio_brushes: VERSION, brushes, tips });
  }

  #add(text: string): string[] {
    const from = parseBrushes(text);
    // The engine checks the tips, and says which number each one has.
    const numbers = new Map<number, number>();
    for (const t of from.tips) {
      const data = decode(t.data);
      const { id } = this.app.engine.addTip(data, t.width, t.height);
      if (data.length > t.width * t.height) {
        if (!this.patterns.some((x) => x.id === id)) this.patterns = [...this.patterns, { ...t, id }];
        continue;
      }
      numbers.set(t.id, id);
      if (!this.tips.some((x) => x.id === id)) this.tips = [...this.tips, { ...t, id }];
    }
    const names: string[] = [];
    for (const b of from.brushes) {
      let name = b.name;
      for (let i = 2; this.list.some((x) => x.name === name); i++) name = `${b.name} ${i}`;
      this.list = [...this.list, { name, options: { ...b.options, tip: numbers.get(b.options.tip) ?? 0 } }].sort((x, y) => x.name.localeCompare(y.name));
      names.push(name);
    }
    return names;
  }

  /** Makes a tip from what is visible in the selection, and uses it. */
  makeTip(): void {
    const tip = this.app.engine.tipFromDocument();
    if (!this.tips.some((t) => t.id === tip.id)) {
      this.tips = [...this.tips, { ...tip, data: encode(this.app.engine.tip(tip.id)) }];
      this.#store();
    }
    Object.assign(this.app.options, { tip: tip.id, size: Math.max(tip.width, tip.height), roundness: 1, angle: 0 });
  }

  /** Makes a pattern from what is visible in the selection, and chooses it. */
  makePattern(): void {
    const p = this.app.engine.tipFromDocument(true);
    this.keepPattern(p);
    this.app.options.pattern = p.id;
  }

  /** Keeps a pattern that the engine already knows. */
  keepPattern(p: Omit<Tip, "data">): void {
    if (this.patterns.some((t) => t.id === p.id)) return;
    this.patterns = [...this.patterns, { ...p, data: encode(this.app.engine.tip(p.id)) }];
    this.#storePatterns();
  }

  addPatterns(patterns: Tip[]): void {
    for (const p of patterns) this.keepPattern(this.app.engine.addTip(decode(p.data), p.width, p.height));
  }

  removePattern(id: number): void {
    this.patterns = this.patterns.filter((t) => t.id !== id);
    if (this.app.options.pattern === id) this.app.options.pattern = 0;
    this.#storePatterns();
  }

  removeTip(id: number): void {
    this.tips = this.tips.filter((t) => t.id !== id);
    this.list = this.list.map((b) => (b.options.tip === id ? { ...b, options: { ...b.options, tip: 0 } } : b));
    if (this.app.options.tip === id) this.app.options.tip = 0;
    this.#store();
  }

  /** Keeps the current settings, in place of an earlier brush with the same name. */
  save(name: string): void {
    const o = this.app.options;
    const options = Object.fromEntries(Object.keys(START).map((k) => [k, o[k as keyof BrushOptions]])) as unknown as BrushOptions;
    this.list = [...this.list.filter((b) => b.name !== name), { name, options }].sort((a, b) => a.name.localeCompare(b.name));
    this.#store();
  }

  use(b: SavedBrush): void {
    Object.assign(this.app.options, b.options);
  }

  remove(name: string): void {
    this.list = this.list.filter((b) => b.name !== name);
    this.#store();
  }

  file(brushes: SavedBrush[]): string {
    return this.#text(brushes, this.tips.filter((t) => brushes.some((b) => b.options.tip === t.id)));
  }

  /** Adds the brushes in a file. Those with a name that is taken get a number. */
  open(text: string): string[] {
    const names = this.#add(text);
    this.#store();
    return names;
  }
}
