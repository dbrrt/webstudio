import { tr } from "./i18n.ts";

export interface FigLayer {
  id: number;
  name: string;
  kind: string;
  x: number;
  y: number;
  w: number;
  h: number;
  text: string;
  hidden: boolean;
  auto: string;
  parent: number;
  fill: [number, number, number];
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
}
