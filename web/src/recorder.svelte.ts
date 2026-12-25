/** Records commands, and plays them on other documents. */
import type { App } from "./app.svelte.ts";
import type { Doc } from "./engine.ts";
import { encodeDocument, type ImageType } from "./images.ts";

type Params = Record<string, unknown>;
export interface Step {
  name: string;
  /** Layers are written as `Ref`, because their numbers differ between documents. */
  params: Params;
}
export interface Recording {
  name: string;
  steps: Step[];
}
/** The chosen layer, the one chosen at the start, the n-th that the recording has made, or the topmost with a name. */
type Ref = { layer: "active" | "first" } | { made: number } | { named: string };

interface Entry {
  /** Null for a change that cannot be recorded, which undo still has to step over. */
  step: Step | null;
  coalesce: string;
  /** Layers that the recording had made before this step, in order. */
  made: number[];
}

const VERSION = 1;
const KEYS = ["id", "layer", "parent", "above", "from"];
const LISTS = ["ids", "also"];
/** Commands that do not change a document, or that change which one is open. */
const session = (name: string) => /^(history\.|document\.(create|activate|close)$)/.test(name);
const object = (v: unknown): v is Params => typeof v === "object" && v !== null && !Array.isArray(v);

/** Applies `f` to every place where a command names a layer. */
function layers(params: Params, f: (v: unknown) => unknown): Params {
  const out: Params = {};
  for (const [k, v] of Object.entries(params))
    if (LISTS.includes(k) && Array.isArray(v)) out[k] = v.map(f);
    else if (k === "steps" && Array.isArray(v)) out[k] = v.map((s) => (object(s) && object(s.params) ? { ...s, params: layers(s.params, f) } : s));
    else out[k] = k === "brush" && object(v) ? layers(v, f) : KEYS.includes(k) ? f(v) : v;
  return out;
}

/** Adds the layers of a document that were not there before, in the order in which they were made. */
const grown = (made: number[], first: Set<number>, doc: Doc | null) =>
  [...made, ...(doc?.layers ?? []).map((l) => l.id).filter((id) => !first.has(id) && !made.includes(id)).sort((a, b) => a - b)];

export class Recorder {
  /** Whether steps are being recorded. */
  on = $state(false);
  count = $state(0);
  list: Recording[] = $state.raw([]);
  #doc = 0;
  /** The layer that was chosen at the start, and all that there were. */
  #chosen = 0;
  #first = new Set<number>();
  #entries: Entry[] = [];
  #undone: Entry[] = [];
  /** How far undo went back before the start of the recording. */
  #before = 0;
  #serial = 0;

  constructor(readonly app: App) {
    try {
      this.list = parse(JSON.stringify({ webstudio_recordings: VERSION, recordings: JSON.parse(globalThis.localStorage?.getItem("recordings") ?? "[]") }), this.#known);
    } catch {
      // What is stored cannot be read any more, so there is nothing to offer.
    }
  }

  #known = (name: string) => this.app.titles.has(name) && !session(name);

  start(): void {
    const { doc } = this.app;
    if (!doc) return;
    this.#doc = doc.id;
    this.#chosen = doc.layer;
    this.#first = new Set(doc.layers.map((l) => l.id));
    this.#entries = [];
    this.#undone = [];
    this.#before = 0;
    this.count = 0;
    this.on = true;
    this.app.engine.onStep = (name, params, how) => this.#add(name, params as Params, how);
  }

  /** Ends the recording and returns its steps. */
  stop(): Step[] {
    this.on = false;
    this.app.engine.onStep = null;
    return this.#entries.flatMap((e) => e.step ?? []);
  }

  /** Called after each command, while the application still shows the state before it. */
  #add(name: string | null, params: Params, { coalesce, replace }: { coalesce: string; replace: boolean }): void {
    const { doc } = this.app;
    if (doc?.id !== this.#doc) return;
    if (name === "history.undo") {
      const e = this.#entries.pop();
      if (e) this.#undone.push(e);
      else this.#before++;
    } else if (name === "history.redo") {
      const e = this.#before ? undefined : this.#undone.pop();
      if (e) this.#entries.push(e);
      else if (this.#before) this.#before--;
    } else if (!name || !session(name)) {
      const last = this.#entries.at(-1);
      const made = grown(last?.made ?? [], this.#first, doc);
      this.#undone = [];
      this.#before = 0;
      // Values can be reactive proxies, which only JSON copies.
      const step = name === null ? null : { name, params: this.#refer(JSON.parse(JSON.stringify(params)), doc, made) };
      if (step && last?.step && coalesce && last.coalesce === coalesce && last.step.name === name) {
        // A drag sends many commands: distances add up, and other values replace each other.
        if (name === "layer.move") for (const k of ["dx", "dy"]) step.params[k] = Number(step.params[k]) + Number(last.step.params[k]);
        last.step = step;
      } else {
        if (replace) this.#entries.pop();
        this.#entries.push({ step, coalesce, made });
      }
    }
    this.count = this.#entries.filter((e) => e.step).length;
  }

  #refer(params: Params, doc: Doc, made: number[]): Params {
    return layers(params, (id): unknown => {
      // 0 stands for the top level or the lowest place.
      if (typeof id !== "number" || id === 0) return id;
      if (id === doc.layer) return { layer: "active" } satisfies Ref;
      if (made.includes(id)) return { made: made.indexOf(id) } satisfies Ref;
      if (id === this.#chosen) return { layer: "first" } satisfies Ref;
      return { named: doc.layers.find((l) => l.id === id)?.name ?? "" } satisfies Ref;
    });
  }

  #store(): void {
    try {
      localStorage.setItem("recordings", JSON.stringify(this.list));
    } catch {
      this.app.notice("This browser cannot keep the recordings after the page closes. Save them as files to keep them.", "error");
    }
  }

  /** Keeps a recording, in place of an earlier one with the same name. */
  keep(name: string, steps: Step[]): void {
    this.list = [...this.list.filter((r) => r.name !== name), { name, steps }].sort((a, b) => a.name.localeCompare(b.name));
    this.#store();
  }

  remove(name: string): void {
    this.list = this.list.filter((r) => r.name !== name);
    this.#store();
  }

  file(r: Recording): string {
    return JSON.stringify({ webstudio_recordings: VERSION, recordings: [r] });
  }

  /** Adds the recordings in a file. Those with a name that is taken get a number. */
  open(text: string): string[] {
    const names: string[] = [];
    for (const r of parse(text, this.#known)) {
      let name = r.name;
      for (let i = 2; this.list.some((x) => x.name === name); i++) name = `${r.name} ${i}`;
      this.keep(name, r.steps);
      names.push(name);
    }
    return names;
  }

  /** Runs every step on the open document, as one undo step. Returns false when it changed nothing. */
  async play(r: Recording): Promise<boolean> {
    const { app } = this;
    if (this.on || !app.doc) return false;
    if (r.steps.some((s) => /text$/.test(s.name))) await app.loadFonts();
    const coalesce = `play-${++this.#serial}`;
    const chosen = app.doc.layer;
    const first = new Set(app.doc.layers.map((l) => l.id));
    let made: number[] = [];
    for (const [i, step] of r.steps.entries()) {
      const doc: Doc = app.doc!;
      made = grown(made, first, doc);
      let missing = "";
      const params = layers(step.params, (v) => {
        if (!object(v)) return v;
        if ("made" in v) return made[Number(v.made)] ?? 0;
        if (!("named" in v)) return v.layer === "first" ? chosen : doc.layer;
        const found = doc.layers.findLast((l) => l.name === v.named);
        if (!found) missing = String(v.named);
        return found?.id ?? 0;
      });
      const stops = app.stops;
      if (!missing && (await app.change(step.name, params, false, coalesce))) continue;
      if (i > 0) app.run("history.undo");
      if (app.stops === stops)
        app.notice(`“${r.name}” stopped at step ${i + 1} of ${r.steps.length} (${app.titles.get(step.name)})${missing ? ` because there is no layer named “${missing}”` : ""}. Nothing was changed.`, "error");
      return false;
    }
    return true;
  }

  /** Plays a recording on each file, and passes on the results. */
  async playFiles(r: Recording, files: File[], to: { type: ImageType; quality: number }, save: (image: Blob, name: string) => void): Promise<void> {
    const { app } = this;
    const { stops } = app;
    const before = app.doc?.id;
    let good = 0;
    for (const [i, file] of files.entries()) {
      if (app.stops !== stops) break;
      const known = new Set(app.state.documents.map((d) => d.id));
      await app.openFiles([file], "document");
      const { doc } = app;
      if (!doc || known.has(doc.id)) continue;
      try {
        if (!(await this.play(r))) continue;
        const title = `Image ${i + 1} of ${files.length}`;
        const image = await encodeDocument(app.engine, app.doc!, to.type, { ...to, progress: (part) => (app.working = { title, part: Math.floor(part * 20) * 5 }) });
        if (app.stops !== stops) break;
        save(image, `${file.name.replace(/\.[^.]*$/, "")}.${to.type === "jpeg" ? "jpg" : to.type}`);
        good++;
      } catch (e) {
        app.fail(e);
      } finally {
        app.working = null;
        app.run("document.close", { id: doc.id });
        app.views.delete(doc.id);
      }
    }
    if (before && app.state.documents.some((d) => d.id === before)) app.run("document.activate", { id: before });
    app.notice(`${good} of ${files.length} images were saved.`, good === files.length ? "info" : "error");
  }
}

/** Reads a file of recordings. The engine checks the values of each step when it is played. */
function parse(text: string, known: (command: string) => boolean): Recording[] {
  const bad = new Error("This is not a file of WebStudio recordings, or it is damaged.");
  let v: unknown;
  try {
    v = JSON.parse(text);
  } catch {
    throw bad;
  }
  if (!object(v) || !Array.isArray(v.recordings)) throw bad;
  if (v.webstudio_recordings !== VERSION) throw new Error("This recording was made with another version of WebStudio.");
  return v.recordings.map((r: unknown) => {
    if (!object(r) || typeof r.name !== "string" || !r.name || r.name.length > 255 || !Array.isArray(r.steps)) throw bad;
    const steps = r.steps.map((s: unknown): Step => {
      if (!object(s) || typeof s.name !== "string" || !object(s.params)) throw bad;
      if (!known(s.name)) throw new Error(`This recording has a step that cannot be played here: ${s.name.slice(0, 60)}.`);
      return { name: s.name, params: s.params };
    });
    return { name: r.name, steps };
  });
}
