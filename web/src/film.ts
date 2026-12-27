/** Typed access to the FilmFool Zig engine. */
import { tr } from "./i18n.ts";

export interface Bin {
  id: number;
  name: string;
  group: string;
  kind: "still" | "video" | "audio";
  width: number;
  height: number;
  rate: number;
  frames: number;
}

export interface FilmClip {
  id: number;
  track: number;
  source: number;
  start: number;
  in: number;
  length: number;
  speed: number;
  exposure: number;
  opacity: number;
  volume: number;
}

export interface FilmTrack {
  id: number;
  name: string;
  kind: "video" | "audio";
  mute: boolean;
  target: boolean;
}

export interface FilmState {
  open: boolean;
  name: string;
  playhead: number;
  playing: boolean;
  undo: boolean;
  redo: boolean;
  hint: string;
  tool: string;
  bins: Bin[];
  selected: number;
  viewer: number;
  workspace?: string;
  sequence: null | { width: number; height: number; rate: number; tracks: FilmTrack[]; clips: FilmClip[]; markers: { at: number; name: string }[]; captions: { start: number; end: number; text: string }[]; titles?: { text: string; opacity: number }[] };
}

type Exports = {
  memory: WebAssembly.Memory;
  ff_alloc: (len: number) => number;
  ff_free: (ptr: number, len: number) => void;
  ff_command: (ptr: number, len: number) => number;
  ff_still: (ptr: number, len: number, name: number, name_len: number, w: number, h: number) => number;
  ff_video: (name: number, name_len: number, w: number, h: number, rate: number, frames: number) => number;
  ff_audio: (name: number, name_len: number, rate: number, frames: number) => number;
  ff_state: () => number;
  ff_result: () => number;
  ff_error_len: () => number;
  ff_error: () => number;
  ff_save: () => number;
  ff_open: (ptr: number, len: number) => number;
  ff_frame: (at: number, ptr: number) => number;
  ff_tick: () => void;
  ff_bin: (id: number, ptr: number) => number;
};

export class FilmError extends Error {}

export class FilmEngine {
  #x: Exports;

  private constructor(exports: Exports) {
    this.#x = exports;
  }

  static async load(source: BufferSource): Promise<FilmEngine> {
    const { instance } = (await WebAssembly.instantiate(source, {})) as unknown as WebAssembly.WebAssemblyInstantiatedSource;
    return new FilmEngine(instance.exports as unknown as Exports);
  }

  #bytes(ptr: number, len: number): Uint8Array {
    return new Uint8Array(this.#x.memory.buffer, ptr >>> 0, len);
  }

  #text(ptr: number, len: number): string {
    return new TextDecoder().decode(this.#bytes(ptr, len));
  }

  #fail(): never {
    const len = this.#x.ff_error_len();
    const text = len ? this.#text(this.#x.ff_error(), len) : tr("That value is not allowed here.");
    throw new FilmError(text);
  }

  #with(inputs: (string | Uint8Array)[], call: (...args: number[]) => number): number {
    const buffers: [number, number][] = [];
    try {
      for (const input of inputs) {
        const data = typeof input === "string" ? new TextEncoder().encode(input) : input;
        const ptr = data.length ? this.#x.ff_alloc(data.length) : 0;
        if (data.length && !ptr) throw new FilmError(tr("There is not enough memory for this. Nothing was changed."));
        buffers.push([ptr, data.length]);
        if (data.length) this.#bytes(ptr, data.length).set(data);
      }
      return call(...buffers.flat());
    } finally {
      for (const [ptr, len] of buffers) if (len) this.#x.ff_free(ptr, len);
    }
  }

  run(name: string, params: object = {}): void {
    const json = JSON.stringify({ name, params });
    if (this.#with([json], (ptr, len) => this.#x.ff_command(ptr, len))) this.#fail();
  }

  addStill(bytes: Uint8Array, name: string, width: number, height: number): number {
    const id = this.#with([bytes, name], (ptr, len, namePtr, nameLen) => this.#x.ff_still(ptr, len, namePtr, nameLen, width, height));
    if (!id) this.#fail();
    return id;
  }

  addVideo(name: string, width: number, height: number, rate: number, frames: number): number {
    const id = this.#with([name], (namePtr, nameLen) => this.#x.ff_video(namePtr, nameLen, width, height, rate, frames));
    if (!id) this.#fail();
    return id;
  }

  addAudio(name: string, rate: number, frames: number): number {
    const id = this.#with([name], (namePtr, nameLen) => this.#x.ff_audio(namePtr, nameLen, rate, frames));
    if (!id) this.#fail();
    return id;
  }

  state(): FilmState {
    const len = this.#x.ff_state();
    if (!len) throw new FilmError(tr("The project could not be read."));
    return JSON.parse(this.#text(this.#x.ff_result(), len)) as FilmState;
  }

  save(): Uint8Array {
    const len = this.#x.ff_save();
    if (!len) this.#fail();
    return this.#bytes(this.#x.ff_result(), len).slice();
  }

  open(bytes: Uint8Array): void {
    if (this.#with([bytes], (ptr, len) => this.#x.ff_open(ptr, len))) this.#fail();
  }

  frame(at: number, width: number, height: number): Uint8Array {
    const ptr = this.#x.ff_alloc(width * height * 4);
    if (!ptr) throw new FilmError(tr("There is not enough memory for this. Nothing was changed."));
    try {
      const n = this.#x.ff_frame(at, ptr);
      if (!n) throw new FilmError(tr("Make a sequence first."));
      return this.#bytes(ptr, n).slice();
    } finally {
      this.#x.ff_free(ptr, width * height * 4);
    }
  }

  tick(): void {
    this.#x.ff_tick();
  }

  still(id: number, width: number, height: number): Uint8Array {
    const n = width * height * 4;
    const ptr = this.#x.ff_alloc(n);
    if (!ptr) throw new FilmError(tr("There is not enough memory for this. Nothing was changed."));
    try {
      const wrote = this.#x.ff_bin(id, ptr);
      if (!wrote) return new Uint8Array(n);
      return this.#bytes(ptr, wrote).slice();
    } finally {
      this.#x.ff_free(ptr, n);
    }
  }
}
