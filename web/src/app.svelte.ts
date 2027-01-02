import { flushSync } from "svelte";
import { SvelteMap } from "svelte/reactivity";
import { EngineError, NO_MEMORY, type Area, type Copied, type Doc, type Engine, type Layer, type PasteMode, type State, type Target } from "./engine.ts";
import { clampCrop } from "./crop.ts";
import type { Renderer, View } from "./renderer.ts";
import type { Color } from "./color.ts";
import { decode } from "./images.ts";
import { Brushes, START } from "./brushes.svelte.ts";
import { Pen } from "./pen.svelte.ts";
import { Presets } from "./presets.svelte.ts";
import { Swatches } from "./swatches.svelte.ts";
import { Shortcuts } from "./shortcuts.svelte.ts";
import { Styles } from "./styles.svelte.ts";
import { Thumbs } from "./thumbs.ts";
import { Recorder } from "./recorder.svelte.ts";
import { Aids } from "./aids.svelte.ts";
import type { Point } from "./handles.ts";
import { around, MAX_ZOOM, MIN_ZOOM, turnBy, wrapped, zoomAt } from "./view.ts";
import { tr } from "./i18n.ts";
import { asset } from "./root.ts";
import { readStore, writeStore } from "./store.ts";

/** The first one is used for new text. */
const FONTS = ["LiberationSans-Regular.ttf", "LiberationSans-Bold.ttf"];
export const DEFAULT_FONT = "Liberation Sans";

export type Look = "system" | "dark" | "light";
export type Kind = "layers" | "paths";
export type ProductKind = Kind | "sound" | "film" | "fig" | "texture";

export type ToolName = "hand" | "turn" | "measure" | "slice" | "move" | "transform" | "brush" | "eraser" | "fill" | "picker" | "rectangle" | "ellipse" | "lasso" | "polygon" | "magnetic" | "quick" | "similar" | "crop"
  | "pencil" | "smudge" | "recolor" | "history" | "pattern" | "wipe" | "clone" | "heal" | "dodge" | "burn" | "blur" | "sharpen" | "gradient" | "box" | "oval" | "line" | "sided" | "star" | "arrow" | "pen" | "text"
  | "select" | "direct";

/** What can be saved as a brush. */
export interface BrushOptions {
  size: number;
  hardness: number;
  opacity: number;
  pressureSize: boolean;
  pressureOpacity: boolean;
  spacing: number;
  angle: number;
  roundness: number;
  scatter: number;
  vary: number;
  flow: number;
  airbrush: boolean;
  smooth: number;
  /** The number of a tip in the engine, or 0 for a round one. */
  tip: number;
}

export interface Options extends BrushOptions {
  /** What the handles of the transform tool do. */
  shaping: "scale" | "corners" | "mesh";
  color: Color;
  /** The second color, which waits to be swapped with the first. */
  back: Color;
  mirror: "none" | "across" | "down" | "both" | "turn";
  turns: number;
  /** The state that the history brush brings back. */
  past: number;
  /** The number of a pattern in the engine, or 0 before one is chosen. */
  pattern: number;
  /** What the fill tool leaves. */
  filling: "color" | "pattern" | "erase";
  tolerance: number;
  contiguous: boolean;
  combine: "replace" | "add" | "subtract" | "intersect";
  gradient: "linear" | "radial";
  /** Whether gradients end in the second color or in nothing. */
  fade: boolean;
  /** Shapes are filled with the main color and outlined with the second one. */
  filled: boolean;
  outlined: boolean;
  outline: number;
  /** Corners of a polygon, or tips of a star. */
  sides: number;
  textSize: number;
  radius: number;
}

export interface Field {
  key: string;
  label: string;
  value: number | string | boolean;
  /** Shows a color field for a value such as "#ff0000". */
  color?: true;
  min?: number;
  max?: number;
  step?: number;
  options?: [string, string][];
}
export type Values = Record<string, number | string | boolean>;
export interface Question {
  title: string;
  submit: string;
  fields: Field[];
  note?: string;
  /** Called with every valid set of values while the form is open. */
  change?: (v: Values) => void;
}
export type Dialog = { kind: "ask"; question: Question; answer: (v: Values | null) => void } | { kind: "export" } | { kind: "finder" } | { kind: "shortcuts" };
export interface Notice {
  id: number;
  text: string;
  kind: "info" | "error";
}

/** Everything the interface shows. Components read it directly and Svelte tracks what they use. */
export class App {
  state: State = $state.raw({ documents: [], active: null });
  tool: ToolName = $state("hand");
  options: Options = $state({
    color: [38, 92, 140], back: [255, 255, 255], ...START, mirror: "none", turns: 6, past: 0, pattern: 0, filling: "color",
    shaping: "scale", tolerance: 24, contiguous: true, combine: "replace",
    gradient: "linear", fade: false, filled: true, outlined: false, outline: 6, sides: 5, textSize: 72, radius: 0,
  });
  /** The filter used last, with its settings. */
  lastFilter: { id: string; settings: object } | null = null;
  /** Whether new filters stay editable, when they go on the pixels of a layer. */
  keepFilters = $state(readStore("keep-filters") !== "off");
  /** Whether shortcuts that only type a character work. */
  typedKeys = $state(readStore("typed-keys") !== "off");
  /** Which panels are expanded. */
  panels = $state({ navigator: false, info: false, history: false, swatches: false, color: true, brush: false, histogram: false, properties: true, layers: true });
  /** Whether painting goes to the active layer's mask. */
  editMask = $state(false);
  /** Whether it goes to the mask of that layer's filters. */
  editFilterMask = $state(false);
  /** Whether painting changes the selection, which then shows as a red cover over what is not selected. */
  editSelection = $state(false);
  dialog: Dialog | null = $state.raw(null);
  notices: Notice[] = $state.raw([]);
  #noticeId = 0;
  /** Shortest time in milliseconds before a message goes away. Errors stay until they are dismissed. */
  noticeTime = 6000;
  renderer!: Renderer;
  views = new SvelteMap<number, View>();
  saved = new SvelteMap<number, number>();
  /** The change being made in steps, once it takes long enough to be worth showing. */
  working: { title: string; part: number } | null = $state.raw(null);
  /** Asks for the canvas to be drawn again. */
  onFrame: () => void = () => {};

  /** Goes up to ask for the focus in the text field of the active layer. */
  editText = $state(0);
  /** Names of the fonts that text can use. */
  fonts: string[] = $state.raw([]);
  #fonts: Promise<void> | null = null;
  /** Where the clone and heal tools take pixels from, in document coordinates. */
  source: { x: number; y: number } | null = $state.raw(null);
  /** From where these tools paint to where they take pixels, once the first stroke has started. */
  offset: [number, number] | null = null;
  /** The area chosen with the crop tool before it is applied. */
  crop: Area | null = $state.raw(null);

  readonly recorder: Recorder;
  readonly brushes: Brushes;
  readonly styles: Styles;
  readonly pen = new Pen(this);
  readonly swatches: Swatches;
  readonly presets: Presets;
  readonly shortcuts = new Shortcuts(this);
  readonly aids = new Aids(this);
  readonly thumbs = new Thumbs(this);
  /** The size of the area that shows the canvas, in pixels of the page. */
  room: Point = $state.raw([0, 0]);
  /** Whether the interface is dark or light. The system decides, unless a person does. */
  look: Look = $state((readStore("look") as Look | null) ?? "system");
  /** Which controls the color panel shows. */
  colorBy = $state(readStore("color-by") ?? "rgb");
  /** Where the pointer is over the canvas, in document pixels. */
  pointer: Point | null = $state.raw(null);
  /** Layers chosen together with the active one. */
  also: number[] = $state.raw([]);
  /** Goes up whenever the person cancels a change. */
  stops = 0;
  /** The last pixels copied in this tab, kept so pasting preserves position and 16-bit depth. */
  #clipboard: Copied | null = null;
  /** The last editable layers copied in VectorFool, stored in native format. */
  #layerClipboard: Uint8Array<ArrayBuffer> | null = null;
  /** True while the window has stayed focused since the last copy here. */
  clipboardOwn = false;
  /** What each engine command is called. */
  readonly titles: Map<string, string>;

  constructor(readonly engine: Engine, readonly kind: Kind = "layers") {
    this.titles = new Map(engine.commands().map((c) => [c.name, c.title]));
    this.recorder = new Recorder(this);
    this.brushes = new Brushes(this);
    this.styles = new Styles(this);
    this.swatches = new Swatches(this);
    this.presets = new Presets(this);
  }

  get doc(): Doc | null {
    return this.state.active;
  }
  get layer(): Layer | null {
    return this.doc?.layers.find((l) => l.id === this.doc!.layer) ?? null;
  }
  get view(): View {
    return (this.doc && this.views.get(this.doc.id)) ?? { x: 0, y: 0, scale: 1 };
  }
  set view(v: View) {
    if (this.doc) this.views.set(this.doc.id, v);
    this.onFrame();
  }
  get dpr(): number {
    return globalThis.devicePixelRatio || 1;
  }
  /** Where a document point is on the canvas, in pixels of the page. */
  screen = ([x, y]: Point): Point => {
    const { view, dpr } = this;
    return [((x - view.x) * view.scale) / dpr, ((y - view.y) * view.scale) / dpr];
  };
  /** The document point under a position in the window, also when the view is turned. */
  point = (e: { clientX: number; clientY: number }): Point => {
    const { view, dpr, renderer: { canvas } } = this;
    // The middle stays in place when the canvas is turned.
    const r = canvas.getBoundingClientRect();
    const [x, y] = turnBy([e.clientX - r.x - r.width / 2, e.clientY - r.y - r.height / 2], -(view.angle ?? 0));
    // The size that the canvas has before it is turned.
    const [w, h] = view.angle ? [canvas.clientWidth, canvas.clientHeight] : [r.width, r.height];
    return [view.x + ((x + w / 2) * dpr) / view.scale, view.y + ((y + h / 2) * dpr) / view.scale];
  };
  /** The layers that move together: the chosen ones and those linked to them. */
  get moving(): number[] {
    const { chosen } = this;
    return this.doc?.layers.filter((l) => chosen.includes(l) || chosen.some((c) => c.link && c.link === l.link)).map((l) => l.id) ?? [];
  }

  /** The active layer and those chosen with it, lowest first. */
  get chosen(): Layer[] {
    const active = this.doc?.layer;
    return this.doc?.layers.filter((l) => l.id === active || this.also.includes(l.id)) ?? [];
  }

  /** Makes a layer the active one. With `keep`, it joins or leaves those chosen. */
  choose(id: number, keep = false): void {
    const { doc } = this;
    if (!doc) return;
    if (!keep) {
      this.also = [];
      if (id !== doc.layer) this.run("layer.activate", { id });
    } else if (id !== doc.layer) this.also = this.also.includes(id) ? this.also.filter((x) => x !== id) : [...this.also, id];
    else if (this.also.length) {
      const [next, ...rest] = this.also;
      this.also = rest;
      this.run("layer.activate", { id: next });
    }
  }

  /** Changes a setting of every chosen layer. */
  setLayers(values: object, coalesce = ""): boolean {
    return this.each("layer.set", (l) => ({ id: l.id, ...values }), coalesce);
  }

  /** Runs a command for every chosen layer, in one step. */
  each(name: string, params: (l: Layer) => object, coalesce = "", layers = this.chosen): boolean {
    if (layers.length === 1) return this.run(name, params(layers[0]!), coalesce);
    return this.run("batch", { steps: layers.map((l) => ({ name, params: params(l) })) }, coalesce && `${coalesce}-all`);
  }

  get target(): Target {
    if (this.editSelection && this.doc?.selection) return "selection";
    if (this.editFilterMask && this.layer?.filter_mask) return "filter_mask";
    return this.editMask && this.layer?.mask ? "mask" : "pixels";
  }

  unsaved(id: number): boolean {
    const d = this.state.documents.find((x) => x.id === id);
    return !!d && d.revision !== (this.saved.get(id) ?? 0);
  }

  /** Chooses where painting goes. */
  paintOn(target: Target): void {
    // Without a selection there is nothing to show yet, so an empty one starts.
    if (target === "selection" && !this.doc?.selection && !this.run("select.empty")) return;
    this.editSelection = target === "selection";
    this.editMask = target === "mask";
    this.editFilterMask = target === "filter_mask";
  }

  setSource(x: number, y: number): void {
    this.source = { x: Math.round(x), y: Math.round(y) };
    this.offset = null;
  }

  setCrop(box: Area | null): void {
    this.crop = box && this.doc ? clampCrop(box, this.doc.width, this.doc.height) : null;
  }

  /** Crops the active document to the pending crop selection. */
  applyCrop(): boolean {
    const { doc, crop } = this;
    this.crop = null;
    if (!doc || !crop) return false;
    const box = clampCrop(crop, doc.width, doc.height);
    if (!box || !this.run("document.crop", box)) return false;
    this.fit();
    return true;
  }

  addFont(bytes: Uint8Array): string {
    const name = this.engine.addFont(bytes);
    if (!this.fonts.includes(name)) this.fonts = [...this.fonts, name].sort();
    return name;
  }

  /** Loads the fonts that come with the application, the first time that text is used. */
  loadFonts(): Promise<void> {
    return (this.#fonts ??= Promise.all(FONTS.map(async (file) => {
      const r = await fetch(asset(`fonts/${file}`));
      if (!r.ok) throw new Error(tr("The fonts could not be loaded. Check your connection and try again."));
      this.addFont(new Uint8Array(await r.arrayBuffer()));
    })).then(() => {}, (e) => {
      this.#fonts = null;
      this.fail(e);
    }));
  }

  refresh(): void {
    this.state = this.engine.state();
    if (!this.#fonts && this.doc?.layers.some((l) => l.text)) void this.loadFonts();
    if (!this.doc) this.crop = null;
    if (!this.doc?.selection) this.editSelection = false;
    if (this.also.length) this.also = this.also.filter((id) => id !== this.doc?.layer && this.doc?.layers.some((l) => l.id === id));
    if (!this.layer?.mask) this.editMask = false;
    if (!this.layer?.filter_mask) this.editFilterMask = false;
    if (this.doc && !this.views.has(this.doc.id)) {
      // The panels and tabs take room from the canvas, so they have to be in place before fitting.
      flushSync();
      this.fit();
    }
    this.onFrame();
  }

  notice(text: string, kind: "info" | "error" = "info"): void {
    const id = ++this.#noticeId;
    this.notices = [...this.notices, { id, text, kind }].slice(-3);
    if (kind === "info") setTimeout(() => this.dismiss(id), Math.max(this.noticeTime, this.noticeTime * text.length / 75));
  }

  dismiss(id: number): void {
    this.notices = this.notices.filter((n) => n.id !== id);
  }

  /** Shows a form. Resolves to null when dismissed. */
  ask(question: Question): Promise<Values | null> {
    return new Promise((answer) => (this.dialog = { kind: "ask", question, answer }));
  }

  fail(e: unknown): void {
    if (e instanceof EngineError && (e.code === "NothingToUndo" || e.code === "NothingToRedo" || e.code === "NothingToCopy")) return this.notice(e.message);
    // The browser also runs out of memory, for example for the pixels of a photo.
    const full = e instanceof RangeError && /alloc|memory/i.test(e.message);
    this.notice(full ? NO_MEMORY : e instanceof Error ? e.message : String(e), "error");
  }

  /** Runs an engine command. Returns whether it worked. */
  run(name: string, params: object = {}, coalesce = ""): boolean {
    try {
      this.engine.command(name, params, coalesce);
      this.refresh();
      return true;
    } catch (e) {
      this.fail(e);
      return false;
    }
  }

  /**
   * Runs an engine command that can take long, while the interface keeps working. Returns whether the
   * change was made, so not when it failed or was canceled.
   */
  async change(name: string, params: object = {}, replace = false, coalesce = ""): Promise<boolean> {
    return this.#wait(this.titles.get(name) ?? name, (progress) => this.engine.change(name, params, { replace, coalesce, progress }));
  }

  #waiting = new Map<string, [name: string, params: object, key: string]>();
  #following: Promise<void> | null = null;

  /**
   * For controls that move: runs a command with the newest values as soon as the one before is finished, and
   * leaves out those in between that have the same name and key. Resolves when nothing is left to do.
   */
  follow(name: string, params: object, key: string): Promise<void> {
    this.#waiting.set(`${name} ${key}`, [name, params, key]);
    return (this.#following ??= (async () => {
      try {
        for (let next; (next = this.#waiting.entries().next().value); ) {
          const [id, [n, p, k]] = next;
          this.#waiting.delete(id);
          await this.change(n, p, false, k);
        }
      } finally {
        this.#following = null;
      }
    })());
  }

  /** Ends a stroke, which can take a while on a layer with slow filters. */
  async endStroke(keep: boolean): Promise<void> {
    if (!(await this.#wait(tr("Filters"), (progress) => this.engine.strokeEnd(keep, progress)))) this.refresh();
  }

  async #wait(title: string, work: (progress: (part: number) => void) => Promise<boolean>): Promise<boolean> {
    const start = performance.now();
    try {
      const done = await work((part) => {
        this.onFrame();
        // Nothing flashes up for short work, and screen readers do not hear every step.
        const shown = Math.floor(part * 20) * 5;
        if (performance.now() - start > 250 && (this.working?.part !== shown || this.working.title !== title)) this.working = { title, part: shown };
      });
      if (!done) return false;
      this.working = null;
      this.refresh();
      return true;
    } catch (e) {
      // A change that was refused leaves the one in progress alone.
      if (!(e instanceof EngineError && e.code === "Working")) this.working = null;
      this.fail(e);
      return false;
    }
  }

  /** Ends the change in progress, which leaves the document as it was. */
  cancelChange(): void {
    this.stops++;
    this.engine.cancelChange();
    this.working = null;
  }

  setTypedKeys(on: boolean): void {
    this.typedKeys = on;
    this.#remember("typed-keys", on);
  }

  setKeepFilters(on: boolean): void {
    this.keepFilters = on;
    this.#remember("keep-filters", on);
  }

  setLook(look: Look): void {
    this.look = look;
    this.#remember("look", look);
  }

  setColorBy(what: string): void {
    this.colorBy = what;
    this.#remember("color-by", what);
  }

  #remember(key: string, value: boolean | string): void {
    try {
      writeStore(key, typeof value === "string" ? value : value ? "on" : "off");
    } catch {
      // Without storage the choice lasts until the page closes.
    }
  }

  setColors(color: Color, back: Color): void {
    Object.assign(this.options, { color, back });
  }

  fit(): void {
    const d = this.doc;
    if (!d) return;
    const { angle = 0 } = this.view;
    const [w, h] = this.#room();
    const [tall, wide] = around(d.height, d.width, angle);
    const scale = Math.max(MIN_ZOOM * this.dpr, Math.min((w * 0.92) / wide, (h * 0.94) / tall, this.dpr));
    this.view = this.#middle([d.width / 2, d.height / 2], scale, angle);
  }

  /** The size of the area that shows the canvas, in pixels of the screen. */
  #room(): Point {
    // Read from the page, because it can have changed a moment ago.
    const main = this.renderer.canvas.closest("main")!;
    this.room = [main.clientWidth, main.clientHeight];
    return [main.clientWidth * this.dpr, main.clientHeight * this.dpr];
  }

  /** The view with a document point in the middle. */
  #middle(p: Point, scale: number, angle: number): View {
    const [w, h] = this.#room();
    const [cw, ch] = around(w / this.dpr, h / this.dpr, angle);
    return { scale, x: p[0] - (cw * this.dpr) / 2 / scale, y: p[1] - (ch * this.dpr) / 2 / scale, ...(angle ? { angle } : {}) };
  }

  /** The document point in the middle of the window. */
  get middle(): Point {
    const { view, dpr, room } = this;
    const [w, h] = around(...room, view.angle ?? 0);
    return [view.x + (w * dpr) / 2 / view.scale, view.y + (h * dpr) / 2 / view.scale];
  }
  center(p: Point): void {
    this.view = this.#middle(p, this.view.scale, this.view.angle ?? 0);
  }

  /** Turns the view around its middle. The picture stays as it is. */
  turn(degrees: number): void {
    this.view = this.#middle(this.middle, this.view.scale, wrapped(degrees));
  }

  /** Goes back or forward to a state of the history. */
  goTo(id: number): void {
    const { doc } = this;
    if (!doc) return;
    const back = doc.states.length - 1 - doc.states.findIndex((s) => s.id === id);
    const on = doc.later.findIndex((s) => s.id === id) + 1;
    try {
      if (on) for (let i = 0; i < on; i++) this.engine.command("history.redo");
      else if (back < doc.states.length) for (let i = 0; i < back; i++) this.engine.command("history.undo");
    } catch (e) {
      this.fail(e);
    }
    this.refresh();
  }

  /** Moves the view by a distance on the page. */
  pan(dx: number, dy: number): void {
    const { view, dpr } = this;
    const [x, y] = turnBy([dx, dy], -(view.angle ?? 0));
    this.view = { ...view, x: view.x + (x * dpr) / view.scale, y: view.y + (y * dpr) / view.scale };
  }

  zoom(factor: number, px = this.renderer.canvas.width / 2, py = this.renderer.canvas.height / 2): void {
    this.view = zoomAt(this.view, px, py, this.view.scale * factor, this.dpr);
  }

  /** Puts a document point at a position in the window, at another scale. */
  hold(p: Point, at: { clientX: number; clientY: number }, scale: number): void {
    const { view, dpr } = this;
    this.view = { ...view, scale: Math.min(MAX_ZOOM * dpr, Math.max(MIN_ZOOM * dpr, scale)) };
    const [x, y] = this.point(at);
    this.view = { ...this.view, x: this.view.x + p[0] - x, y: this.view.y + p[1] - y };
  }

  zoomTo(scale: number): void {
    this.zoom((scale * this.dpr) / this.view.scale);
  }

  async openFiles(files: Iterable<File>, place: "document" | "layer"): Promise<void> {
    for (const file of files) {
      try {
        const bytes = new Uint8Array(await file.arrayBuffer());
        if (/\.(ttf|otf)$/i.test(file.name)) {
          this.notice(tr`You can now use the font ${this.addFont(bytes)}.`);
          continue;
        }
        if (/\.json$/i.test(file.name)) {
          const text = new TextDecoder().decode(bytes);
          if (text.startsWith('{"webstudio_brushes"')) {
            this.notice(tr`You can now use ${this.brushes.open(text).map((n) => `“${n}”`).join(", ")}, in the Brush panel.`);
            continue;
          }
          if (text.startsWith('{"webstudio_styles"')) {
            this.notice(tr`You can now use ${this.styles.open(text).map((n) => `“${n}”`).join(", ")}, in the Layer menu under Layer style.`);
            continue;
          }
          const names = this.recorder.open(text);
          this.notice(tr`You can now play ${names.map((n) => `“${n}”`).join(", ")}, in the File menu under Recordings.`);
          continue;
        }
        if (/\.gpl$/i.test(file.name)) {
          const n = this.swatches.open(new TextDecoder().decode(bytes));
          this.panels.swatches = true;
          this.notice(n ? n === 1 ? tr("1 color was added to the swatches.") : tr`${n} colors were added to the swatches.` : tr("All colors of this palette are already among the swatches."));
          continue;
        }
        const name = file.name.replace(/\.[^.]*$/, "") || tr("Untitled");
        if (/\.cube$/i.test(file.name)) {
          this.engine.command("layer.add_lookup", { name: name.slice(0, 60), text: new TextDecoder().decode(bytes) });
          this.panels.properties = true;
          this.refresh();
          continue;
        }
        const info = this.engine.probe(bytes);
        if (this.kind === "layers" && info.format === "svg") {
          this.notice(tr("This kind of file is not supported."), "error");
          continue;
        }
        if (info.format === "native" || info.format === "psd" || info.format === "svg" || info.format === "tiff" || info.format === "gif" || info.bits === 16) {
          const warnings = this.engine.open(bytes, name, place === "document" || !this.doc);
          if (warnings.length) this.notice(tr`Some of ${file.name} could not be kept. ${warnings.join(" ")}`);
        } else {
          const px = await decode(new Blob([bytes], { type: `image/${info.format}` }));
          this.engine.addImage(px.data, px.width, px.height, name, place === "document" || !this.doc, bytes);
        }
        this.refresh();
      } catch (e) {
        this.notice(`${file.name}: ${e instanceof Error ? e.message : e}`, "error");
      }
    }
  }

  /** Copies the active layer, mask/selection plane, merged visible image, or editable VectorFool layers. */
  copy(merged = false, cut = false): boolean {
    if (!this.doc) return false;
    try {
      if (this.kind === "paths") {
        if (!this.layer) return false;
        this.#layerClipboard = this.engine.copyLayers(this.layer.id, this.also, cut);
        this.#clipboard = null;
        this.clipboardOwn = true;
        if (cut) {
          this.also = [];
          this.refresh();
        }
        return true;
      }
      const target: Target = merged ? "pixels" : this.target;
      const id = merged ? 0 : (this.layer?.id ?? 0);
      const copied = this.engine.copy(id, merged, cut, target);
      this.#clipboard = copied;
      this.#layerClipboard = null;
      this.clipboardOwn = true;
      if (cut) this.refresh();
      if (typeof ClipboardItem !== "undefined" && navigator.clipboard?.write) {
        void navigator.clipboard.write([new ClipboardItem({ "image/png": new Blob([copied.png], { type: "image/png" }) })]).catch(() => {});
      }
      return true;
    } catch (e) {
      this.fail(e);
      return false;
    }
  }

  #pasteMode(intoSelection = false): PasteMode {
    if (!this.doc) return "document";
    if (intoSelection) return "into_selection";
    if (this.kind === "layers" && this.target !== "pixels") return this.target;
    return "layer";
  }

  /** Pastes from the system clipboard or from the last copy made here. */
  async paste(intoSelection = false): Promise<boolean> {
    if (this.kind === "paths") {
      if (this.doc && this.clipboardOwn && this.#layerClipboard) return this.#pasteLayers(this.#layerClipboard);
      const external = await this.#readClipboardImage();
      if (external) return this.#pasteBlob(external, "", this.#pasteMode(false));
      if (this.doc && this.#layerClipboard) return this.#pasteLayers(this.#layerClipboard);
      if (this.#clipboard) return this.#pasteCopied(this.#clipboard, this.#pasteMode(false));
      this.notice(tr("There is nothing on the clipboard to paste."));
      return false;
    }
    const mode = this.#pasteMode(intoSelection);
    if (this.clipboardOwn && this.#clipboard) return this.#pasteCopied(this.#clipboard, mode);
    const external = await this.#readClipboardImage();
    if (external) return this.#pasteBlob(external, "", mode);
    if (this.#clipboard) return this.#pasteCopied(this.#clipboard, mode);
    this.notice(tr("There is nothing on the clipboard to paste."));
    return false;
  }

  /** Pastes files from a browser paste event, falling back to what was copied here when none arrived. */
  async pasteFiles(files: File[]): Promise<void> {
    if (!files.length) {
      if (this.kind === "paths" && this.doc && this.#layerClipboard) this.#pasteLayers(this.#layerClipboard);
      else if (this.#clipboard) this.#pasteCopied(this.#clipboard, this.#pasteMode(false));
      else this.notice(tr("There is nothing on the clipboard to paste."));
      return;
    }
    const other: File[] = [];
    const mode = this.#pasteMode(false);
    for (const file of files) {
      if (/^image\/(png|jpeg|webp|gif|bmp|avif)$/i.test(file.type)) {
        // Screenshots from the browser are often called image.png; keep the default layer name for those.
        const name = /^image\.[a-z]+$/i.test(file.name) ? "" : file.name.replace(/\.[^.]*$/, "");
        await this.#pasteBlob(file, name, mode);
      } else {
        other.push(file);
      }
    }
    if (other.length) await this.openFiles(other, this.doc ? "layer" : "document");
  }

  #pasteLayers(bytes: Uint8Array<ArrayBuffer>): boolean {
    try {
      const ids = this.engine.pasteLayers(bytes);
      this.refresh();
      this.also = ids.slice(0, -1);
      return true;
    } catch (e) {
      this.fail(e);
      return false;
    }
  }

  #pasteCopied(c: Copied, mode: PasteMode): boolean {
    try {
      const at: [number, number] | null = mode === "document" || mode === "into_selection" ? null : [c.x, c.y];
      this.engine.pastePng(c.png, "", at, mode);
      this.refresh();
      return true;
    } catch (e) {
      this.fail(e);
      return false;
    }
  }

  async #pasteBlob(blob: Blob, name = "", mode: PasteMode = this.#pasteMode(false)): Promise<boolean> {
    try {
      const bytes = new Uint8Array(await blob.arrayBuffer());
      if (this.#clipboard && bytes.length === this.#clipboard.png.length && bytes.every((b, i) => b === this.#clipboard!.png[i])) {
        return this.#pasteCopied(this.#clipboard, mode);
      }
      const info = this.engine.probe(bytes);
      if (info.format === "png") {
        this.engine.pastePng(bytes, name, null, mode);
      } else {
        const px = await decode(new Blob([bytes], { type: blob.type || `image/${info.format}` }));
        this.engine.pasteImage(px.data, px.width, px.height, name, null, mode);
      }
      this.refresh();
      return true;
    } catch (e) {
      this.fail(e);
      return false;
    }
  }

  async #readClipboardImage(): Promise<Blob | null> {
    if (!navigator.clipboard?.read) return null;
    try {
      for (const item of await navigator.clipboard.read()) {
        const type = item.types.find((t) => t === "image/png") ?? item.types.find((t) => t.startsWith("image/"));
        if (type) return await item.getType(type);
      }
    } catch {
      // Without clipboard permission, pasting still works with what was copied here.
    }
    return null;
  }
}
