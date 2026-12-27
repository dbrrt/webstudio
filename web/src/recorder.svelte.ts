/** Records commands, and plays them on other documents. */
import type { App } from "./app.svelte.ts";
import type { Doc } from "./engine.ts";
import { encodeDocument, type ImageType } from "./images.ts";
import { grown, layers, needsFonts, parse, play, session, VERSION, type Params, type Recording, type Ref, type Step } from "./recording.ts";
import { tr } from "./i18n.ts";
import { readStore, writeStore } from "./store.ts";

interface Entry {
  /** Null for a change that cannot be recorded, which undo still has to step over. */
  step: Step | null;
  coalesce: string;
  /** Layers that the recording had made before this step, in order. */
  made: number[];
}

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
      this.list = parse(JSON.stringify({ webstudio_recordings: VERSION, recordings: JSON.parse(readStore("recordings") ?? "[]") }), this.#known);
    } catch {
      // What is stored cannot be read any more, so there is nothing to offer.
    }
  }

  #known = (name: string) => this.app.titles.has(name);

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
    } else if (name === "history.clear") {
      this.#undone = [];
      this.#before = 0;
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
      writeStore("recordings", JSON.stringify(this.list));
    } catch {
      this.app.notice(tr("This browser cannot keep the recordings after the page closes. Save them as files to keep them."), "error");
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
    if (needsFonts(r)) await app.loadFonts();
    const coalesce = `play-${++this.#serial}`;
    const { stops } = app;
    const stop = await play(r, () => app.doc!, (name, params) => app.change(name, params, false, coalesce));
    if (!stop) return true;
    const { step, missing } = stop;
    if (step > 0) app.run("history.undo");
    if (app.stops === stops)
      app.notice([
        tr`“${r.name}” stopped at step ${step + 1} of ${r.steps.length} (${app.titles.get(r.steps[step]!.name)})`,
        missing === null ? "" : tr` because there is no layer named “${missing}”`, tr(". Nothing was changed."),
      ].join(""), "error");
    return false;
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
        const title = tr`Image ${i + 1} of ${files.length}`;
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
    app.notice(tr`${good} of ${files.length} images were saved.`, good === files.length ? "info" : "error");
  }
}
