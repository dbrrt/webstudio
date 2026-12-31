/** Typed access to the Zig engine. */
import { language, tr, words } from "./i18n.ts";

export const MODES = [
  "normal", "multiply", "screen", "overlay", "darken", "lighten", "color_dodge", "color_burn",
  "hard_light", "soft_light", "difference", "exclusion", "hue", "saturation", "color", "luminosity",
  "add", "linear_burn",
  "vivid_light", "linear_light", "pin_light", "hard_mix",
  "subtract", "divide", "darker_color", "lighter_color",
] as const;
export type Mode = (typeof MODES)[number];

export type Point = { x: number; y: number };
export type Tones = { in_black: number; in_white: number; gamma: number; out_black: number; out_white: number };
export type GradientMap = { from: number[]; to: number[]; stops?: { at: number; color: number[] }[] };
export type Settings =
  | { levels: Tones & { channels?: Partial<Tones>[] } }
  | { curves: { points: Point[]; channels?: Point[][] } }
  | { hue_saturation: { hue: number; saturation: number; lightness: number; center?: number; width?: number; soft?: number } }
  | { brightness_contrast: { brightness: number; contrast: number } }
  | { invert: object }
  | { threshold: { level: number } }
  | { posterize: { levels: number } }
  | { exposure: { stops: number; offset: number; gamma: number } }
  | { vibrance: { vibrance: number; saturation: number } }
  | { temperature: { warmth: number; tint: number } }
  | { photo_filter: { color: number[]; density: number; keep: boolean } }
  | { color_balance: Record<`${"low" | "mid" | "high"}_${"red" | "green" | "blue"}`, number> }
  | { black_white: { red: number; green: number; blue: number } }
  | { channel_mixer: Record<string, number> }
  | { gradient_map: GradientMap }
  /** The colors are in the plane `table`. */
  | { lookup: { size: number; low: number[]; high: number[] } };

/** A point with where its two handles are from there: x, y, before x, before y, after x, after y. */
export type PathNode = [number, number, number, number, number, number];
export type ShapeOp = "add" | "subtract" | "intersect" | "exclude";
export interface Outline {
  /** What the outline does to those before it. With `same`, it belongs to the one before, as a hole does. */
  op: ShapeOp | "same";
  closed: boolean;
  nodes: PathNode[];
}

/** See `Shape` in the engine for what the settings mean. */
export interface Shape {
  kind: "rectangle" | "ellipse" | "line" | "polygon" | "star" | "arrow" | "path";
  width: number;
  height: number;
  radius?: number;
  sides?: number;
  inner?: number;
  head?: number;
  outlines?: Outline[];
  fill?: number[] | null;
  fade?: { end: number[]; opacity: number; end_opacity: number; angle: number; radial: boolean } | null;
  stroke?: number[] | null;
  stroke_width?: number;
  position?: "outside" | "center" | "inside";
  dash?: [number, number];
  cap?: "butt" | "round" | "square";
  join?: "miter" | "round" | "bevel";
}

/** Fills the canvas, whatever its size. Points and colors besides the first are for gradients. */
export interface Cover {
  kind: "solid" | "gradient" | "pattern";
  color: [number, number, number];
  end: [number, number, number];
  opacity: number;
  end_opacity: number;
  radial: boolean;
  from: [number, number];
  to: [number, number];
  size: [number, number];
}

export interface Text {
  text: string;
  /** Full name of a font given to `addFont`. */
  font: string;
  size: number;
  color: number[];
  alignment: "left" | "center" | "right" | "justify";
  line_height: number;
  spacing: number;
  /** Width of the box in which lines wrap, or 0. */
  width: number;
  indent: number;
  before: number;
  after: number;
  kerning: boolean;
  ligatures: boolean;
  styles: TextSpan[];
  /** The outline that the letters stand on, or nothing. */
  path: Outline[];
  start: number;
  flip: boolean;
}

/** How some letters differ from the rest. Positions count characters. */
export interface TextSpan {
  from: number;
  to: number;
  font?: string | null;
  size?: number | null;
  color?: number[] | null;
}

/** The effects of a layer. Those left out are off. See `Style` in the engine for what the settings mean. */
export interface Style {
  shadow?: Effected<{ angle: number; distance: number; size: number }>;
  glow?: Effected<{ size: number }>;
  stroke?: Effected<{ width: number; position?: "outside" | "center" | "inside" }>;
  overlay?: Effected<object>;
  inner_shadow?: Effected<{ angle: number; distance: number; size: number }>;
  inner_glow?: Effected<{ size: number }>;
  bevel?: { size: number; soft: number; strength: number; angle: number; light: number[]; light_opacity: number; light_mode?: Mode; shade: number[]; shade_opacity: number; shade_mode?: Mode } | null;
  gradient?: Effected<{ end: number[]; end_opacity: number; angle: number; radial: boolean }>;
  pattern?: { id: number; opacity: number; mode?: Mode } | null;
}
type Effected<T> = ({ color: number[]; opacity: number; mode?: Mode } & T) | null;

export interface Kept {
  /** The name of a filter with its settings. */
  filter: Record<string, Record<string, unknown>>;
  on: boolean;
}

export interface Layer {
  id: number;
  parent: number;
  kind: "pixel" | "group" | "adjustment";
  name: string;
  visible: boolean;
  locked: boolean;
  opacity: number;
  /** Opacity of a pixel layer without its effects. */
  fill: number;
  mode: Mode;
  /** Shows only where the layer below does; see `baseOf`. */
  clip: boolean;
  /** For groups: what is inside works directly on what lies below the group. */
  through: boolean;
  x: number;
  y: number;
  mask: boolean;
  mask_fill: number;
  mask_enabled: boolean;
  label: Label;
  /** Painting keeps the transparency, pixels stay, or the position stays. `locked` is all of that. */
  lock_alpha: boolean;
  lock_pixels: boolean;
  lock_position: boolean;
  /** Layers with the same number other than 0 move together. */
  link: number;
  /** How long the layer shows as a frame of an animation, in milliseconds, or 0. */
  delay: number;
  adjustment: Settings | null;
  /** What the pixels are drawn from, for layers that hold a shape or text. */
  shape: Required<Shape> | null;
  /** From the coordinates of the shape to those of the layer. */
  matrix: { a: number; b: number; c: number; d: number; e: number; f: number } | null;
  text: Text | null;
  cover: Cover | null;
  style: Style | null;
  /** The modes of the planes of effects behind the pixels, from the lowest. */
  behind: Mode[];
  /** Whether a group is drawn as one picture, which its effects are made from. */
  flat: boolean;
  /** Whether effects that lie on the pixels replace them. */
  face: boolean;
  /** Filters that stay editable, in the order in which they apply. */
  filters: Kept[];
  /** Whether filters replace the pixels on screen. */
  filtered: boolean;
  filter_mask: boolean;
}

export const LABELS = ["none", "red", "orange", "yellow", "green", "blue", "violet", "gray"] as const;
export type Label = (typeof LABELS)[number];

/** A line across the image. With x, it runs down at a distance from the left. */
export interface Guide { axis: "x" | "y"; at: number }

export interface Doc {
  id: number;
  width: number;
  height: number;
  /** For each channel. */
  bits: 8 | 16;
  layer: number;
  layers: Layer[];
  selection: boolean;
  /** Names of the selections that the document keeps. */
  saved: string[];
  /** Names of the versions of the layers that the document keeps. */
  versions: string[];
  guides: Guide[];
  slices: Slice[];
  /** Whether the photo information names a place, or null when there is none. */
  info: boolean | null;
  /** The states up to the current one that undo can still reach, oldest first. */
  states: { id: number; label: string }[];
  /** The states that redo can still reach, the next one first. */
  later: { id: number; label: string }[];
  undo: string | null;
  redo: string | null;
}

/** What a layer is clipped to, or null when it is not; see `Document.base` in the engine. */
export function baseOf(doc: Doc, layer: Layer): Layer | null {
  if (!layer.clip) return null;
  const siblings = doc.layers.filter((l) => l.parent === layer.parent);
  const base = siblings.slice(0, siblings.indexOf(layer)).findLast((l) => !l.clip);
  return base && base.kind !== "adjustment" ? base : null;
}

export interface State {
  documents: { id: number; name: string; revision: number }[];
  active: Doc | null;
}

export type Effect = "paint" | "clone" | "heal" | "dodge" | "burn" | "blur" | "sharpen" | "smudge" | "recolor" | "history" | "pattern" | "remove";

export type Target = "pixels" | "mask" | "filter_mask" | "selection";
export type PasteMode = "layer" | "document" | "into_selection" | "mask" | "filter_mask" | "selection";
const TARGETS: Record<Target, number> = { pixels: 0, mask: 1, filter_mask: 2, selection: 3 };
const PASTE_MODES: Record<PasteMode, number> = { layer: 0, document: 1, into_selection: 2, mask: 3, filter_mask: 4, selection: 5 };

export interface Brush {
  layer: number;
  target: Target;
  erase?: boolean;
  color?: number[];
  size?: number;
  hardness?: number;
  opacity?: number;
  pressure_size?: boolean;
  pressure_opacity?: boolean;
  effect?: Effect;
  /** Where clone and heal take pixels from, relative to where they put them. */
  offset?: [number, number];
  spacing?: number;
  angle?: number;
  roundness?: number;
  scatter?: number;
  vary?: number;
  seed?: number;
  flow?: number;
  airbrush?: boolean;
  smooth?: number;
  tip?: number;
  pencil?: boolean;
  mirror?: "none" | "across" | "down" | "both" | "turn";
  turns?: number;
  center?: [number, number];
  /** Which of `Doc.states` the history brush brings back. */
  past?: number;
  pattern?: number;
  /** How far colors can be from `color` for `remove` to take them away. */
  tolerance?: number;
  /** Takes `color` from where the stroke begins. */
  pick?: boolean;
}

/** Told about each change that was made: a command, or null for one that is not a command. */
export type OnStep = (name: string | null, params: object, how: { coalesce: string; replace: boolean }) => void;

export interface Tile {
  x: number;
  y: number;
  gen: number;
  ptr: number;
  /** Whether it has values that 8 bits cannot hold. */
  deep: boolean;
}

export type Probe = { format: "png" | "jpeg" | "webp" | "psd" | "native" | "svg" | "tiff" | "gif" | "avif"; width: number; height: number; /** Per channel. 16 only where the browser would lose some of them. */ bits: 8 | 16 };
export const PLANE = { pixels: 0, mask: 1, selection: 2, behind: 3, face: 4, table: 5, filtered: 6, filter_mask: 7, behind2: 8, behind3: 9 } as const;

export class EngineError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

export const NO_MEMORY = tr("There is not enough memory for this. Nothing was changed. Close other documents or clear the undo history to make room.");

const JOBS = ["png", "rgba", "save", "psd", "svg", "tiff", "gif"] as const;
export type Job = (typeof JOBS)[number];
/** A file or pixels, with the size of the picture. */
export type Sized = Uint8Array<ArrayBuffer> & { size: [number, number] };
export interface Area { x: number; y: number; width: number; height: number }
/** An area that is exported as a file of its own. */
export interface Slice extends Area { name: string }
export interface JobOptions {
  scale?: number;
  /** Put behind transparent areas. */
  fill?: readonly number[];
  /** Only this layer, with what is inside it. */
  layer?: number;
  area?: Area;
  /** Cuts off transparent edges. */
  trim?: boolean;
  /** For GIF: layers with a time are frames; without any, all visible layers are. */
  frames?: boolean;
  /** Milliseconds for frames without a time. */
  delay?: number;
  loop?: boolean;
  dither?: boolean;
  /** For PNG, TIFF and PSD. 16 has an effect only where the document has as many. */
  bits?: 8 | 16;
}

export interface Copied {
  x: number;
  y: number;
  width: number;
  height: number;
  png: Uint8Array<ArrayBuffer>;
}

const channel = new MessageChannel();
const waiting: (() => void)[] = [];
channel.port1.onmessage = () => waiting.shift()?.();
/** Lets input and drawing happen. Unlike a timer, this is not slowed down in background tabs. */
const pause = () => new Promise<void>((done) => {
  waiting.push(done);
  channel.port2.postMessage(0);
});

interface Exports {
  memory: WebAssembly.Memory;
  ws_abi_version(): number;
  ws_alloc(len: number): number;
  ws_free(ptr: number, len: number): void;
  ws_result_ptr(): number;
  ws_result_len(): number;
  ws_command(ptr: number, len: number): number;
  ws_change_start(ptr: number, len: number): number;
  ws_change_step(): number;
  ws_change_progress(): number;
  ws_change_cancel(): void;
  ws_commands(): number;
  ws_state(): number;
  ws_probe(ptr: number, len: number): number;
  ws_add_image(ptr: number, w: number, h: number, name: number, nameLen: number, file: number, fileLen: number, asDocument: number): number;
  ws_copy(id: number, merged: number, cut: number, target: number): number;
  ws_paste_png(ptr: number, len: number, name: number, nameLen: number, x: number, y: number, place: number, mode: number): number;
  ws_paste_image(ptr: number, w: number, h: number, name: number, nameLen: number, x: number, y: number, place: number, mode: number): number;
  ws_copy_layers(ptr: number, len: number, cut: number): number;
  ws_paste_layers(ptr: number, len: number): number;
  ws_add_info(ptr: number, len: number, location: number): number;
  ws_job_pixels(ptr: number, len: number, w: number, h: number, kind: number): number;
  ws_open(ptr: number, len: number, name: number, nameLen: number, asDocument: number): number;
  ws_save(encoding: number): number;
  ws_job_start(ptr: number, len: number, kind: number): number;
  ws_words(ptr: number, len: number): number;
  ws_limit(pages: number): number;
  ws_job_width(): number;
  ws_job_height(): number;
  ws_job_step(slot: number): number;
  ws_job_progress(slot: number): number;
  ws_job_cancel(slot: number): void;
  ws_export_png(scale: number): number;
  ws_composite(x: number, y: number, w: number, h: number): number;
  ws_histogram(x: number, y: number, w: number, h: number): number;
  ws_tiles(id: number, plane: number): number;
  ws_coarse(id: number, plane: number, level: number, x: number, y: number): number;
  ws_wide(id: number, plane: number, level: number, x: number, y: number): number;
  ws_lut(id: number): number;
  ws_add_font(ptr: number, len: number): number;
  ws_thumb(id: number, w: number, h: number): number;
  ws_manifest_tiles(): number;
  ws_tip_from_style(id: number): number;
  ws_extent(id: number): number;
  ws_trace(x0: number, y0: number, x1: number, y1: number, snap: number): number;
  ws_selected(x: number, y: number): number;
  ws_tip_from_document(kind: number): number;
  ws_tip_add(ptr: number, len: number, w: number, h: number): number;
  ws_tip(id: number): number;
  ws_stroke_begin(ptr: number, len: number): number;
  ws_stroke_point(x: number, y: number, pressure: number): number;
  ws_stroke_end(keep: number): number;
}

export class Engine {
  /** Goes up with every call that can change what is on screen. */
  version = 0;
  /** Like `version`, but points added to a stroke do not count. */
  structure = 0;
  /** Identifies the latest export and the latest save. */
  #jobs: object[] = [];
  /** Identifies the change in progress. */
  #change: object | null = null;
  #x: Exports;
  onStep: OnStep | null = null;
  /** The stroke in progress, while someone listens. */
  #stroke: { brush: Brush; points: number[][] } | null = null;

  private constructor(exports: Exports) {
    this.#x = exports;
  }

  static async load(source: BufferSource): Promise<Engine> {
    const { instance } = (await WebAssembly.instantiate(source, {})) as unknown as WebAssembly.WebAssemblyInstantiatedSource;
    const x = instance.exports as unknown as Exports;
    if (x.ws_abi_version() !== 19) throw new Error(tr("The engine and the interface are different versions. Reload the page."));
    const engine = new Engine(x);
    if (language !== "en") engine.#check(engine.#with([JSON.stringify(words)], x.ws_words));
    return engine;
  }

  #changed(): void {
    this.version++;
    this.structure++;
  }

  bytes(ptr: number, len: number): Uint8Array<ArrayBuffer> {
    // Addresses arrive as signed numbers, and an empty result has no meaningful address.
    return new Uint8Array(this.#x.memory.buffer as ArrayBuffer, len ? ptr >>> 0 : 0, len >>> 0);
  }

  #with<T>(inputs: (string | Uint8Array)[], call: (...args: number[]) => T): T {
    const buffers: [number, number][] = [];
    try {
      for (const input of inputs) {
        const data = typeof input === "string" ? new TextEncoder().encode(input) : input;
        const ptr = data.length ? this.#x.ws_alloc(data.length) : 0;
        if (data.length && !ptr) throw new EngineError("OutOfMemory", NO_MEMORY);
        buffers.push([ptr, data.length]);
        if (data.length) this.bytes(ptr, data.length).set(data);
      }
      return call(...buffers.flat());
    } finally {
      for (const [ptr, len] of buffers) if (len) this.#x.ws_free(ptr, len);
    }
  }

  /** A view that is only valid until the next call. */
  #result(): Uint8Array<ArrayBuffer> {
    return this.bytes(this.#x.ws_result_ptr(), this.#x.ws_result_len());
  }

  #check(status: number): void {
    if (status === 0) return;
    const text = new TextDecoder().decode(this.#result());
    const e = text ? JSON.parse(text) : { error: "OutOfMemory", message: NO_MEMORY };
    throw new EngineError(e.error, tr(e.message));
  }

  #json<T>(status: number): T {
    this.#check(status);
    return JSON.parse(new TextDecoder().decode(this.#result()));
  }

  command(name: string, params: object = {}, coalesce = ""): void {
    this.#changed();
    this.#check(this.#with([JSON.stringify({ name, params, coalesce })], this.#x.ws_command));
    this.onStep?.(name, params, { coalesce, replace: false });
  }

  /**
   * Makes a change like `command`, but in short steps between which the interface runs. The document
   * stays as it is until the end. With `replace`, the change starts from the state before the newest one
   * and takes its place. Returns false when it was canceled.
   */
  async change(name: string, params: object = {}, { replace = false, coalesce = "", progress }: { replace?: boolean; coalesce?: string; progress?: (part: number) => void } = {}): Promise<boolean> {
    const status = this.#with([JSON.stringify({ name, params, replace, coalesce })], this.#x.ws_change_start);
    if (status === 1) this.#check(status);
    if (!(await this.#finish(status, progress))) return false;
    this.#changed();
    this.onStep?.(name, params, { coalesce, replace });
    return true;
  }

  /** Works on the change that was started. Returns false when it was canceled. */
  async #finish(status: number, progress?: (part: number) => void, seen = false): Promise<boolean> {
    const mine = (this.#change = {});
    // Short changes finish at once, so that nothing else can come in between.
    for (let time = 30; ; time = 6) {
      const end = performance.now() + time;
      while (status === 2 && performance.now() < end) status = this.#x.ws_change_step();
      if (status !== 2) {
        this.#change = null;
        this.#check(status);
        return true;
      }
      progress?.(this.#x.ws_change_progress());
      if (seen) this.#changed();
      await pause();
      if (this.#change !== mine) return false;
    }
  }

  get changing(): boolean {
    return this.#change !== null;
  }

  /** Ends the change in progress, if there is one. The document stays as it was. */
  cancelChange(): void {
    this.#change = null;
    this.#x.ws_change_cancel();
  }

  commands(): { name: string; title: string }[] {
    return this.#json<{ name: string; title: string }[]>(this.#x.ws_commands()).map((c) => ({ ...c, title: tr(c.title) }));
  }

  state(): State {
    const s: State = this.#json(this.#x.ws_state());
    const { active: d } = s;
    // The engine names its commands in English.
    if (d) for (const x of [...d.states, ...d.later]) x.label = tr(x.label);
    if (d) [d.undo, d.redo] = [d.undo && tr(d.undo), d.redo && tr(d.redo)];
    return s;
  }

  probe(file: Uint8Array): Probe {
    return this.#json(this.#with([file], this.#x.ws_probe));
  }

  /** A new document takes over the photo information in the file that the pixels come from. */
  addImage(px: Uint8Array, w: number, h: number, name: string, asDocument: boolean, file = new Uint8Array()): void {
    this.#changed();
    this.#check(this.#with([px, name, file], (p, _n, s, sn, f, fn) => this.#x.ws_add_image(p!, w, h, s!, sn!, f!, fn!, asDocument ? 1 : 0)));
    if (!asDocument) this.onStep?.(null, {}, { coalesce: "", replace: false });
  }

  /** Copies the active layer, mask/selection plane, or merged visible image as PNG, optionally cutting it. */
  copy(id: number, merged = false, cut = false, target: Target = "pixels"): Copied {
    if (cut) this.#changed();
    this.#check(this.#x.ws_copy(id, merged ? 1 : 0, cut ? 1 : 0, TARGETS[target]));
    if (cut) this.onStep?.(null, {}, { coalesce: "", replace: false });
    const raw = this.#result();
    const view = new DataView(raw.buffer, raw.byteOffset, 16);
    return {
      x: view.getInt32(0, true),
      y: view.getInt32(4, true),
      width: view.getInt32(8, true),
      height: view.getInt32(12, true),
      png: raw.slice(16),
    };
  }

  /** Pastes a PNG image according to `mode` (new layer, new document, into selection, or into a mask/selection plane). */
  pastePng(bytes: Uint8Array, name: string, at: [number, number] | null, mode: PasteMode): void {
    this.#changed();
    this.#check(this.#with([bytes, name], (p, pl, s, sl) =>
      this.#x.ws_paste_png(p!, pl!, s!, sl!, at ? at[0] : 0, at ? at[1] : 0, at ? 1 : 0, PASTE_MODES[mode])));
    if (mode !== "document") this.onStep?.(null, {}, { coalesce: "", replace: false });
  }

  /** Pastes decoded 8-bit RGBA pixels according to `mode`. */
  pasteImage(px: Uint8Array, w: number, h: number, name: string, at: [number, number] | null, mode: PasteMode): void {
    this.#changed();
    this.#check(this.#with([px, name], (p, _n, s, sl) =>
      this.#x.ws_paste_image(p!, w, h, s!, sl!, at ? at[0] : 0, at ? at[1] : 0, at ? 1 : 0, PASTE_MODES[mode])));
    if (mode !== "document") this.onStep?.(null, {}, { coalesce: "", replace: false });
  }

  /** Copies one or more editable layers (shapes, paths, text, groups, styles, masks) in native format. */
  copyLayers(id: number, also: number[] = [], cut = false): Uint8Array<ArrayBuffer> {
    if (cut) this.#changed();
    this.#check(this.#with([JSON.stringify({ id, also })], (p, n) => this.#x.ws_copy_layers(p!, n!, cut ? 1 : 0)));
    if (cut) this.onStep?.(null, {}, { coalesce: "", replace: false });
    return this.#result().slice();
  }

  /** Pastes editable layers copied with `copyLayers` into the active document, returning the new root layer ids. */
  pasteLayers(bytes: Uint8Array): number[] {
    this.#changed();
    const ids = this.#json<number[]>(this.#with([bytes], this.#x.ws_paste_layers));
    this.onStep?.(null, {}, { coalesce: "", replace: false });
    return ids;
  }

  /** Pictures without layers can also go into the active document. */
  open(file: Uint8Array, name: string, asDocument = true): string[] {
    this.#changed();
    const { warnings } = this.#json<{ warnings: string[] }>(this.#with([file, name], (...at) => this.#x.ws_open(...(at as [number, number, number, number]), asDocument ? 1 : 0)));
    if (!asDocument) this.onStep?.(null, {}, { coalesce: "", replace: false });
    return warnings.map((w) => tr(w));
  }

  /** Returns a PNG, JPEG or WebP file with the photo information of the active document in it. */
  addInfo(file: Uint8Array, location: boolean): Uint8Array<ArrayBuffer> {
    this.#check(this.#with([file], (p, n) => this.#x.ws_add_info(p!, n!, location ? 1 : 0)));
    return this.#result().slice();
  }


  save(encoding: 0 | 1 | 2 = 0): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_save(encoding));
    return this.#result().slice();
  }

  exportPng(scale: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_export_png(scale));
    return this.#result().slice();
  }

  /**
   * Exports or saves the active document as it is now, in short steps between which the interface runs.
   * Starting another export ends the previous one, and the same goes for saves.
   */
  async job(kind: Job, { progress, ...options }: JobOptions & { progress?: (part: number) => void } = {}): Promise<Sized> {
    return this.#work(kind === "save" ? 1 : 0, () => this.#with([JSON.stringify(options)], (p, n) => this.#x.ws_job_start(p!, n!, JOBS.indexOf(kind))), progress);
  }

  /** Turns pixels into a file. This counts as an export. */
  async encode(kind: "png" | "tiff" | "gif", px: Uint8Array, w: number, h: number, progress?: (part: number) => void): Promise<Sized> {
    return this.#work(0, () => this.#with([px], (p, n) => this.#x.ws_job_pixels(p!, n!, w, h, JOBS.indexOf(kind))), progress);
  }

  /** Saves the active document. The file comes in pieces, because a large one may not fit into memory twice. */
  async native(progress?: (part: number) => void): Promise<Uint8Array<ArrayBuffer>[]> {
    const pieces: Uint8Array<ArrayBuffer>[] = [];
    const last = await this.#work(1, () => this.#with([JSON.stringify({ pieces: true })], (p, n) => this.#x.ws_job_start(p!, n!, JOBS.indexOf("save"))), progress, pieces);
    return [...pieces, last];
  }

  /** Limits the memory of the engine, in MB, and returns how many MB it has now. */
  limitMemory(most: number): number {
    return this.#x.ws_limit(most * 16) / 16;
  }

  async #work(slot: 0 | 1, start: () => number, progress?: (part: number) => void, pieces: Uint8Array<ArrayBuffer>[] = []): Promise<Sized> {
    const mine = (this.#jobs[slot] = {});
    this.#check(start());
    for (;;) {
      const end = performance.now() + 6;
      let status: number;
      do {
        status = this.#x.ws_job_step(slot);
        if (status === 3) pieces.push(this.#result().slice());
      } while (status >= 2 && performance.now() < end);
      if (status < 2) this.#check(status);
      if (status === 0) return Object.assign(this.#result().slice(), { size: [this.#x.ws_job_width(), this.#x.ws_job_height()] as [number, number] });
      progress?.(this.#x.ws_job_progress(slot));
      await pause();
      if (this.#jobs[slot] !== mine) throw new EngineError("Canceled", tr("This was replaced by a newer request."));
    }
  }

  /** Ends the export that is running, if there is one. */
  cancelExport(): void {
    this.#jobs[0] = {};
    this.#x.ws_job_cancel(0);
  }

  composite(x: number, y: number, w: number, h: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_composite(x, y, w, h));
    return this.#result().slice();
  }

  /** 256 numbers each for red, green, blue and lightness. */
  histogram(x: number, y: number, w: number, h: number): Uint32Array {
    this.#check(this.#x.ws_histogram(x, y, w, h));
    return new Uint32Array(this.#result().slice().buffer);
  }

  tiles(id: number, plane: number): Tile[] {
    this.#check(this.#x.ws_tiles(id, plane));
    const v = new Int32Array(this.#result().slice().buffer);
    const out: Tile[] = [];
    for (let i = 0; i < v.length; i += 5) out.push({ x: v[i]!, y: v[i + 1]!, gen: v[i + 2]! >>> 0, ptr: v[i + 3]! >>> 0, deep: v[i + 4] === 1 });
    return out;
  }

  /** Every tile that the manifest from `save(2)` names. `size` is in bytes for each pixel. */
  manifestTiles(): { gen: number; ptr: number; size: number }[] {
    this.#check(this.#x.ws_manifest_tiles());
    const v = new Uint32Array(this.#result().slice().buffer);
    return Array.from({ length: v.length / 3 }, (_, i) => ({ gen: v[i * 3]!, ptr: v[i * 3 + 1]!, size: v[i * 3 + 2]! }));
  }

  /** An averaged tile with premultiplied color. The view is only valid until the next call. */
  coarse(id: number, plane: number, level: number, x: number, y: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_coarse(id, plane, level, x, y));
    return this.#result();
  }

  /** The same as numbers in 0..1 that have all 16 bits. Level 0 is the tile with premultiplied colors, and -1 as it is. */
  wide(id: number, plane: number, level: number, x: number, y: number): Float32Array<ArrayBuffer> {
    this.#check(this.#x.ws_wide(id, plane, level, x, y));
    return new Float32Array(this.#result().slice().buffer);
  }

  /** The red, green and blue tables of an adjustment, 256 entries each, in 0..255. */
  lut(id: number): Float32Array<ArrayBuffer> {
    this.#check(this.#x.ws_lut(id));
    return new Float32Array(this.#result().slice().buffer);
  }

  /** Makes a TrueType font available to text, and returns its name. */
  addFont(file: Uint8Array): string {
    return this.#json<{ name: string }>(this.#with([file], this.#x.ws_add_font)).name;
  }

  /** A picture of a layer on the canvas. */
  thumb(id: number, w: number, h: number): Uint8ClampedArray<ArrayBuffer> {
    this.#check(this.#x.ws_thumb(id, w, h));
    return new Uint8ClampedArray(this.#result().slice().buffer);
  }

  /** The box around some layers, or null when they are empty. */
  extent(ids: number[]): { x: number; y: number; w: number; h: number } | null {
    let all: { x: number; y: number; w: number; h: number } | null = null;
    for (const id of ids) {
      const b: { x: number; y: number; w: number; h: number } | null = this.#json(this.#x.ws_extent(id));
      if (!b) continue;
      const a: { x: number; y: number; w: number; h: number } = all ?? b;
      const [x, y] = [Math.min(a.x, b.x), Math.min(a.y, b.y)];
      all = { x, y, w: Math.max(a.x + a.w, b.x + b.w) - x, h: Math.max(a.y + a.h, b.y + b.h) - y };
    }
    return all;
  }

  /** The way between two points that keeps to edges. Its end moves to the strongest one within `snap` pixels. */
  trace(from: [number, number], to: [number, number], snap: number): [number, number][] {
    return this.#json(this.#x.ws_trace(...from, ...to, snap));
  }

  /** Whether a pixel is at least half selected. False without a selection. */
  selected(x: number, y: number): boolean {
    const v = this.#x.ws_selected(x, y);
    return v >= 128 && v < 256;
  }

  /** Makes a brush tip or a pattern from what is visible in the selection. */
  tipFromDocument(pattern = false): { id: number; width: number; height: number } {
    return this.#json(this.#x.ws_tip_from_document(pattern ? 1 : 0));
  }

  /** The pattern of a layer's style, which other documents can use then. */
  tipFromStyle(id: number): { id: number; width: number; height: number } {
    return this.#json(this.#x.ws_tip_from_style(id));
  }

  addTip(px: Uint8Array, w: number, h: number): { id: number; width: number; height: number } {
    return this.#json(this.#with([px], (p, n) => this.#x.ws_tip_add(p!, n!, w, h)));
  }

  /** How much each pixel of a tip paints, or the colors of a pattern. */
  tip(id: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_tip(id >>> 0));
    return this.#result().slice();
  }

  strokeBegin(brush: Brush): void {
    this.#changed();
    this.#check(this.#with([JSON.stringify(brush)], this.#x.ws_stroke_begin));
    this.#stroke = this.onStep ? { brush, points: [] } : null;
  }

  strokePoint(x: number, y: number, pressure: number): void {
    this.version++;
    this.#check(this.#x.ws_stroke_point(x, y, pressure));
    this.#stroke?.points.push([x, y, pressure]);
  }

  /** Slow filters on the layer can take a while after a stroke. Until then it is only shown. */
  async strokeEnd(keep: boolean, progress?: (part: number) => void): Promise<boolean> {
    this.#changed();
    const stroke = this.#stroke;
    this.#stroke = null;
    const status = this.#x.ws_stroke_end(keep ? 1 : 0);
    if (status !== 2) this.#check(status);
    else if (!(await this.#finish(status, progress, true))) return false;
    this.#changed();
    // Another document has other states, so bringing one back cannot be repeated there.
    if (keep && stroke) this.onStep?.(stroke.brush.effect === "history" ? null : "paint.stroke", stroke, { coalesce: "", replace: false });
    return true;
  }
}
