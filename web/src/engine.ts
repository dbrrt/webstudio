/** Typed access to the Zig engine; see specs/001-layered-editor-core/contracts/engine-abi.md. */

export const MODES = [
  "normal", "multiply", "screen", "overlay", "darken", "lighten", "color_dodge", "color_burn",
  "hard_light", "soft_light", "difference", "exclusion", "hue", "saturation", "color", "luminosity",
] as const;
export type Mode = (typeof MODES)[number];

export type Point = { x: number; y: number };
export type Settings =
  | { levels: { in_black: number; in_white: number; gamma: number; out_black: number; out_white: number } }
  | { curves: { points: Point[] } }
  | { hue_saturation: { hue: number; saturation: number; lightness: number } }
  | { brightness_contrast: { brightness: number; contrast: number } };

export interface Layer {
  id: number;
  parent: number;
  kind: "pixel" | "group" | "adjustment";
  name: string;
  visible: boolean;
  locked: boolean;
  opacity: number;
  mode: Mode;
  x: number;
  y: number;
  mask: boolean;
  mask_fill: number;
  mask_enabled: boolean;
  adjustment: Settings | null;
}

export interface Doc {
  id: number;
  width: number;
  height: number;
  layer: number;
  layers: Layer[];
  selection: boolean;
  undo: string | null;
  redo: string | null;
}

export interface State {
  documents: { id: number; name: string; revision: number }[];
  active: Doc | null;
}

export interface Brush {
  layer: number;
  target: "pixels" | "mask";
  erase?: boolean;
  color?: number[];
  size?: number;
  hardness?: number;
  opacity?: number;
  pressure_size?: boolean;
  pressure_opacity?: boolean;
}

export interface Tile {
  x: number;
  y: number;
  gen: number;
  ptr: number;
}

export type Probe = { format: "png" | "jpeg" | "webp" | "psd" | "native"; width: number; height: number };
export const PLANE = { pixels: 0, mask: 1, selection: 2 } as const;

export class EngineError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

interface Exports {
  memory: WebAssembly.Memory;
  ws_abi_version(): number;
  ws_alloc(len: number): number;
  ws_free(ptr: number, len: number): void;
  ws_result_ptr(): number;
  ws_result_len(): number;
  ws_command(ptr: number, len: number): number;
  ws_commands(): number;
  ws_state(): number;
  ws_probe(ptr: number, len: number): number;
  ws_add_image(ptr: number, w: number, h: number, name: number, nameLen: number, asDocument: number): number;
  ws_open(ptr: number, len: number, name: number, nameLen: number): number;
  ws_save(encoding: number): number;
  ws_export_png(scale: number): number;
  ws_export_rgba(scale: number): number;
  ws_composite(x: number, y: number, w: number, h: number): number;
  ws_tiles(id: number, plane: number): number;
  ws_coarse(id: number, plane: number, level: number, x: number, y: number): number;
  ws_lut(id: number): number;
  ws_stroke_begin(ptr: number, len: number): number;
  ws_stroke_point(x: number, y: number, pressure: number): number;
  ws_stroke_end(keep: number): number;
}

export class Engine {
  /** Goes up with every call that can change what is on screen. */
  version = 0;
  /** Like `version`, but points added to a stroke do not count. */
  structure = 0;
  #x: Exports;

  private constructor(exports: Exports) {
    this.#x = exports;
  }

  static async load(source: BufferSource): Promise<Engine> {
    const { instance } = (await WebAssembly.instantiate(source, {})) as unknown as WebAssembly.WebAssemblyInstantiatedSource;
    const x = instance.exports as unknown as Exports;
    if (x.ws_abi_version() !== 1) throw new Error("The engine and the interface are different versions. Reload the page.");
    return new Engine(x);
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
        if (data.length && !ptr) throw new EngineError("OutOfMemory", "There is not enough memory for this. Nothing was changed.");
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
    const e = text ? JSON.parse(text) : { error: "OutOfMemory", message: "There is not enough memory for this." };
    throw new EngineError(e.error, e.message);
  }

  #json<T>(status: number): T {
    this.#check(status);
    return JSON.parse(new TextDecoder().decode(this.#result()));
  }

  command(name: string, params: object = {}, coalesce = ""): void {
    this.#changed();
    this.#check(this.#with([JSON.stringify({ name, params, coalesce })], this.#x.ws_command));
  }

  commands(): { name: string; title: string }[] {
    return this.#json(this.#x.ws_commands());
  }

  state(): State {
    return this.#json(this.#x.ws_state());
  }

  probe(file: Uint8Array): Probe {
    return this.#json(this.#with([file], this.#x.ws_probe));
  }

  addImage(px: Uint8Array, w: number, h: number, name: string, asDocument: boolean): void {
    this.#changed();
    this.#check(this.#with([px, name], (p, _n, s, sn) => this.#x.ws_add_image(p!, w, h, s!, sn!, asDocument ? 1 : 0)));
  }

  open(file: Uint8Array, name: string): string[] {
    this.#changed();
    return this.#json<{ warnings: string[] }>(this.#with([file, name], this.#x.ws_open)).warnings;
  }

  save(encoding: 0 | 1 | 2 = 0): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_save(encoding));
    return this.#result().slice();
  }

  exportPng(scale: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_export_png(scale));
    return this.#result().slice();
  }

  exportRgba(scale: number): Uint8ClampedArray<ArrayBuffer> {
    this.#check(this.#x.ws_export_rgba(scale));
    return new Uint8ClampedArray(this.#result().slice().buffer);
  }

  composite(x: number, y: number, w: number, h: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_composite(x, y, w, h));
    return this.#result().slice();
  }

  tiles(id: number, plane: number): Tile[] {
    this.#check(this.#x.ws_tiles(id, plane));
    const v = new Int32Array(this.#result().slice().buffer);
    const out: Tile[] = [];
    for (let i = 0; i < v.length; i += 4) out.push({ x: v[i]!, y: v[i + 1]!, gen: v[i + 2]! >>> 0, ptr: v[i + 3]! >>> 0 });
    return out;
  }

  /** An averaged tile with premultiplied color. The view is only valid until the next call. */
  coarse(id: number, plane: number, level: number, x: number, y: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_coarse(id, plane, level, x, y));
    return this.#result();
  }

  lut(id: number): Uint8Array<ArrayBuffer> {
    this.#check(this.#x.ws_lut(id));
    return this.#result().slice(0, 256);
  }

  strokeBegin(brush: Brush): void {
    this.#changed();
    this.#check(this.#with([JSON.stringify(brush)], this.#x.ws_stroke_begin));
  }

  strokePoint(x: number, y: number, pressure: number): void {
    this.version++;
    this.#check(this.#x.ws_stroke_point(x, y, pressure));
  }

  strokeEnd(keep: boolean): void {
    this.#changed();
    this.#check(this.#x.ws_stroke_end(keep ? 1 : 0));
  }
}
