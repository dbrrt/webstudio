/** Typed access to the SoundFool Zig engine. */
import { tr } from "./i18n.ts";

export interface Track {
  id: number;
  name: string;
  kind: "audio" | "instrument";
  volume: number;
  pan: number;
  mute: boolean;
  solo: boolean;
  arm: boolean;
  inserts: { kind: string; a: number; b: number; c: number }[];
}

export interface Clip {
  id: number;
  track: number;
  source: number;
  start: number;
  offset: number;
  length: number;
  gain: number;
}

export interface Note {
  id: number;
  track: number;
  pitch: number;
  start: number;
  length: number;
  velocity: number;
}

export interface Source {
  id: number;
  name: string;
  channels: number;
  rate: number;
  frames: number;
}

export interface SessionState {
  open: boolean;
  name: string;
  rate: number;
  playhead: number;
  playing: boolean;
  length: number;
  undo: boolean;
  redo: boolean;
  tracks: Track[];
  clips: Clip[];
  notes: Note[];
  sources: Source[];
}

type Exports = {
  memory: WebAssembly.Memory;
  sf_alloc: (len: number) => number;
  sf_free: (ptr: number, len: number) => void;
  sf_command: (ptr: number, len: number) => number;
  sf_import: (ptr: number, len: number, name: number, name_len: number) => number;
  sf_state: () => number;
  sf_result: () => number;
  sf_error_len: () => number;
  sf_error: () => number;
  sf_render: (frames: number, ptr: number) => void;
  sf_bounce: () => number;
  sf_peaks: (source: number, buckets: number, ptr: number) => number;
  sf_source_wav: (source: number) => number;
};

export class SoundError extends Error {}

export class SoundEngine {
  #x: Exports;

  private constructor(exports: Exports) {
    this.#x = exports;
  }

  static async load(source: BufferSource): Promise<SoundEngine> {
    const { instance } = (await WebAssembly.instantiate(source, {})) as unknown as WebAssembly.WebAssemblyInstantiatedSource;
    return new SoundEngine(instance.exports as unknown as Exports);
  }

  #bytes(ptr: number, len: number): Uint8Array {
    return new Uint8Array(this.#x.memory.buffer, ptr >>> 0, len);
  }

  #text(ptr: number, len: number): string {
    return new TextDecoder().decode(this.#bytes(ptr, len));
  }

  #fail(): never {
    const len = this.#x.sf_error_len();
    const text = len ? this.#text(this.#x.sf_error(), len) : tr("That value is not allowed here.");
    throw new SoundError(text);
  }

  #with(inputs: (string | Uint8Array)[], call: (...args: number[]) => number): number {
    const buffers: [number, number][] = [];
    try {
      for (const input of inputs) {
        const data = typeof input === "string" ? new TextEncoder().encode(input) : input;
        const ptr = data.length ? this.#x.sf_alloc(data.length) : 0;
        if (data.length && !ptr) throw new SoundError(tr("There is not enough memory for this. Nothing was changed."));
        buffers.push([ptr, data.length]);
        if (data.length) this.#bytes(ptr, data.length).set(data);
      }
      return call(...buffers.flat());
    } finally {
      for (const [ptr, len] of buffers) if (len) this.#x.sf_free(ptr, len);
    }
  }

  run(name: string, params: object = {}): void {
    const json = JSON.stringify({ name, params });
    if (this.#with([json], (ptr, len) => this.#x.sf_command(ptr, len))) this.#fail();
  }

  importWav(bytes: Uint8Array, name: string): number {
    const id = this.#with([bytes, name], (ptr, len, namePtr, nameLen) => this.#x.sf_import(ptr, len, namePtr, nameLen));
    if (!id) this.#fail();
    return id;
  }

  state(): SessionState {
    const len = this.#x.sf_state();
    if (!len) throw new SoundError(tr("The session could not be read."));
    return JSON.parse(this.#text(this.#x.sf_result(), len)) as SessionState;
  }

  render(frames: number): Float32Array {
    const ptr = this.#x.sf_alloc(frames * 2 * 4);
    if (!ptr) throw new SoundError(tr("There is not enough memory for this. Nothing was changed."));
    try {
      this.#x.sf_render(frames, ptr);
      return new Float32Array(this.#x.memory.buffer, ptr >>> 0, frames * 2).slice();
    } finally {
      this.#x.sf_free(ptr, frames * 2 * 4);
    }
  }

  bounce(): Uint8Array {
    const len = this.#x.sf_bounce();
    if (!len) this.#fail();
    return this.#bytes(this.#x.sf_result(), len).slice();
  }

  peaks(source: number, buckets: number): Float32Array {
    const ptr = this.#x.sf_alloc(buckets * 4);
    if (!ptr) throw new SoundError(tr("There is not enough memory for this. Nothing was changed."));
    try {
      const n = this.#x.sf_peaks(source, buckets, ptr);
      return new Float32Array(this.#x.memory.buffer, ptr >>> 0, n).slice();
    } finally {
      this.#x.sf_free(ptr, buckets * 4);
    }
  }

  sourceWav(source: number): Uint8Array {
    const len = this.#x.sf_source_wav(source);
    if (!len) this.#fail();
    return this.#bytes(this.#x.sf_result(), len).slice();
  }
}
