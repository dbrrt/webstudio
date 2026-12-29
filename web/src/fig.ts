import { tr } from "./i18n.ts";

export interface FigPage {
  id: number;
  name: string;
  bg: [number, number, number];
}

export interface FigLink {
  from: number;
  to: number;
  trigger: string;
  action: string;
  transition: string;
  when: string;
}

export interface FigGuide {
  axis: string;
  at: number;
}

export interface FigNote {
  text: string;
  x: number;
  y: number;
}

export interface FigLayer {
  id: number;
  name: string;
  kind: string;
  page: number;
  x: number;
  y: number;
  w: number;
  h: number;
  rotation: number;
  radius: number;
  clip: boolean;
  aspect_lock: boolean;
  text: string;
  hidden: boolean;
  locked: boolean;
  auto: string;
  gap: number;
  pad: number;
  size_mode: string;
  pin: string;
  grid_on: boolean;
  parent: number;
  fill: [number, number, number];
  fill2: [number, number, number];
  gradient: boolean;
  stroke: number;
  stroke_color: [number, number, number];
  opacity: number;
  blend: string;
  shadow: boolean;
  inner_shadow: boolean;
  blur: number;
  noise: number;
  glass: number;
  font_size: number;
  weight: number;
  list: string;
  rtl: boolean;
  main: number;
  override_fill: boolean;
  prop: string;
  ready: boolean;
  mode: string;
  closed: boolean;
  arrow: boolean;
  point_count: number;
  pts: number[];
}

export interface FigState {
  open: boolean;
  name: string;
  hint: string;
  tool: string;
  board: boolean;
  inspect: boolean;
  undo: boolean;
  redo: boolean;
  zoom: number;
  pan_x: number;
  pan_y: number;
  active_page: number;
  snap: boolean;
  pixel_grid: boolean;
  pixel_scale: number;
  show_links: boolean;
  present: number;
  start_frame: number;
  device: string;
  css: string;
  export_text: string;
  variable: string;
  var_kind: string;
  var_value: string;
  mode: string;
  dark_value: string;
  style_name: string;
  ready: boolean;
  measure: number;
  changed: boolean;
  pages: FigPage[];
  selection: number[];
  links: FigLink[];
  guides: FigGuide[];
  notes: FigNote[];
  layers: FigLayer[];
}

type Exports = {
  memory: WebAssembly.Memory;
  fg_alloc: (len: number) => number;
  fg_free: (ptr: number, len: number) => void;
  fg_command: (ptr: number, len: number) => number;
  fg_state: () => number;
  fg_result: () => number;
  fg_error_len: () => number;
  fg_error: () => number;
  fg_save: () => number;
  fg_open: (ptr: number, len: number) => number;
  fg_frame: (w: number, h: number, ox: number, oy: number, ptr: number) => number;
  fg_view: (w: number, h: number, ox: number, oy: number, zoom: number, ptr: number) => number;
  fg_pick: (x: number, y: number) => number;
  fg_export_bytes: () => number;
  fg_export_ptr: () => number;
};

export class FigEngine {
  #x: Exports;
  private constructor(exports: Exports) { this.#x = exports; }
  static async load(source: BufferSource): Promise<FigEngine> {
    const { instance } = (await WebAssembly.instantiate(source, {})) as unknown as WebAssembly.WebAssemblyInstantiatedSource;
    return new FigEngine(instance.exports as unknown as Exports);
  }
  #bytes(ptr: number, len: number) { return new Uint8Array(this.#x.memory.buffer, ptr >>> 0, len); }
  #text(ptr: number, len: number) { return new TextDecoder().decode(this.#bytes(ptr, len)); }
  #fail(): never {
    const len = this.#x.fg_error_len();
    throw new Error(len ? this.#text(this.#x.fg_error(), len) : tr("That value is not allowed here."));
  }
  #with(inputs: (string | Uint8Array)[], call: (...args: number[]) => number): number {
    const buffers: [number, number][] = [];
    try {
      for (const input of inputs) {
        const data = typeof input === "string" ? new TextEncoder().encode(input) : input;
        const ptr = data.length ? this.#x.fg_alloc(data.length) : 0;
        if (data.length && !ptr) throw new Error(tr("There is not enough memory for this. Nothing was changed."));
        buffers.push([ptr, data.length]);
        if (data.length) this.#bytes(ptr, data.length).set(data);
      }
      return call(...buffers.flat());
    } finally {
      for (const [ptr, len] of buffers) if (len) this.#x.fg_free(ptr, len);
    }
  }
  run(name: string, params: object = {}): void {
    if (this.#with([JSON.stringify({ name, params })], (ptr, len) => this.#x.fg_command(ptr, len))) this.#fail();
  }
  state(): FigState {
    const len = this.#x.fg_state();
    if (!len) throw new Error(tr("The document could not be read."));
    return JSON.parse(this.#text(this.#x.fg_result(), len)) as FigState;
  }
  save(): Uint8Array {
    const len = this.#x.fg_save();
    if (!len) this.#fail();
    return this.#bytes(this.#x.fg_result(), len).slice();
  }
  open(bytes: Uint8Array): void {
    if (this.#with([bytes], (ptr, len) => this.#x.fg_open(ptr, len))) this.#fail();
  }
  pick(x: number, y: number): number {
    return this.#x.fg_pick(x, y);
  }
  exportPng(scale = 1): Uint8Array {
    this.run("export.png", { scale });
    const len = this.#x.fg_export_bytes();
    if (!len) this.#fail();
    return this.#bytes(this.#x.fg_export_ptr(), len).slice();
  }
  frame(width: number, height: number, ox = 0, oy = 0): Uint8Array {
    const n = width * height * 4;
    const ptr = this.#x.fg_alloc(n);
    if (!ptr) throw new Error(tr("There is not enough memory for this. Nothing was changed."));
    try {
      const wrote = this.#x.fg_frame(width, height, ox, oy, ptr);
      if (!wrote) throw new Error(tr("The document could not be read."));
      return this.#bytes(ptr, n).slice();
    } finally {
      this.#x.fg_free(ptr, n);
    }
  }
  view(width: number, height: number, ox = 0, oy = 0, zoom = 1): Uint8Array {
    const n = width * height * 4;
    const ptr = this.#x.fg_alloc(n);
    if (!ptr) throw new Error(tr("There is not enough memory for this. Nothing was changed."));
    try {
      const wrote = this.#x.fg_view(width, height, ox, oy, zoom, ptr);
      if (!wrote) throw new Error(tr("The document could not be read."));
      return this.#bytes(ptr, n).slice();
    } finally {
      this.#x.fg_free(ptr, n);
    }
  }
}
