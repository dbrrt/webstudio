import { FilmEngine, type FilmState } from "./film.ts";
import { tr } from "./i18n.ts";

const DB = "filmfool-recovery";

export class FilmApp {
  engine: FilmEngine;
  state: FilmState = $state(null!);
  notice = $state("");
  recover: string | null = $state(null);
  tool = $state("select");
  gpu = $state("webgl2");
  preview: () => Promise<Uint8Array> = async () => new Uint8Array();
  #play = 0;

  constructor(engine: FilmEngine) {
    this.engine = engine;
    this.engine.run("project.new", { name: tr("Untitled") });
    this.state = engine.state();
  }

  refresh(): void {
    this.state = this.engine.state();
    this.tool = this.state.tool || "select";
  }

  run(name: string, params: object = {}): void {
    try {
      this.engine.run(name, params);
      this.notice = "";
      this.refresh();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  inspect(): FilmState {
    this.refresh();
    return this.state;
  }

  async importFile(file: File): Promise<void> {
    try {
      if (!this.state.open) this.engine.run("project.new", { name: tr("Untitled") });
      const name = file.name;
      if (file.type.startsWith("image/") || /\.(png|jpe?g|webp|gif|bmp|tiff?)$/i.test(name)) {
        const bitmap = await createImageBitmap(file);
        const canvas = new OffscreenCanvas(bitmap.width, bitmap.height);
        const ctx = canvas.getContext("2d")!;
        ctx.drawImage(bitmap, 0, 0);
        const pixels = ctx.getImageData(0, 0, bitmap.width, bitmap.height).data;
        this.engine.addStill(new Uint8Array(pixels), name, bitmap.width, bitmap.height);
      } else if (file.type.startsWith("video/") || /\.(mp4|webm|mov|mkv)$/i.test(name)) {
        const meta = await videoMeta(file);
        this.engine.addVideo(name, meta.width, meta.height, meta.rate, meta.frames);
      } else if (file.type.startsWith("audio/") || /\.(wav|mp3|flac|aac|m4a)$/i.test(name)) {
        const meta = await audioMeta(file);
        this.engine.addAudio(name, meta.rate, meta.frames);
      } else throw new Error(tr("This kind of file is not supported."));
      this.refresh();
      await this.store();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  selectedClip(): number {
    const clips = this.state.sequence?.clips ?? [];
    return clips.find((c) => c.id === this.state.selected)?.id ?? clips[0]?.id ?? 0;
  }

  play(): void {
    if (this.state.playing) {
      this.run("transport.stop");
      cancelAnimationFrame(this.#play);
      return;
    }
    this.run("transport.play");
    const step = () => {
      if (!this.state.playing) return;
      this.engine.tick();
      this.refresh();
      this.#play = requestAnimationFrame(step);
    };
    this.#play = requestAnimationFrame(step);
  }

  save(): void {
    const bytes = this.engine.save();
    const blob = new Blob([bytes.slice()], { type: "application/octet-stream" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `${this.state.name || "project"}.filmfool`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  async openProject(file: File): Promise<void> {
    try {
      this.engine.open(new Uint8Array(await file.arrayBuffer()));
      this.refresh();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  async store(): Promise<void> {
    try {
      const db = await openDb();
      const bytes = this.engine.save();
      await req(db.transaction("copies", "readwrite").objectStore("copies").put({ id: 1, name: this.state.name, bytes, time: Date.now() }));
      db.close();
    } catch {
      /* Recovery is optional when IndexedDB does not answer. */
    }
  }

  async offerRecovery(): Promise<void> {
    try {
      const db = await Promise.race([openDb(), sleep(3000).then(() => null)]);
      if (!db) return;
      const row = await req<{ name: string; bytes: Uint8Array } | undefined>(db.transaction("copies").objectStore("copies").get(1));
      db.close();
      if (row?.bytes) this.recover = row.name;
    } catch {
      /* Ignore a missing store. */
    }
  }

  async takeRecovery(): Promise<void> {
    const db = await openDb();
    const row = await req<{ bytes: Uint8Array } | undefined>(db.transaction("copies").objectStore("copies").get(1));
    db.close();
    if (!row?.bytes) return;
    this.engine.open(row.bytes instanceof Uint8Array ? row.bytes : new Uint8Array(row.bytes as ArrayBuffer));
    this.recover = null;
    this.refresh();
  }
}

async function videoMeta(file: File): Promise<{ width: number; height: number; rate: number; frames: number }> {
  const url = URL.createObjectURL(file);
  try {
    const video = document.createElement("video");
    video.preload = "metadata";
    video.src = url;
    await new Promise<void>((ok, no) => {
      video.onloadedmetadata = () => ok();
      video.onerror = () => no(new Error(tr("This video could not be read.")));
    });
    const rate = 24;
    const frames = Math.max(1, Math.round((video.duration || 1) * rate));
    return { width: video.videoWidth || 320, height: video.videoHeight || 180, rate, frames };
  } finally {
    URL.revokeObjectURL(url);
  }
}

async function audioMeta(file: File): Promise<{ rate: number; frames: number }> {
  const ctx = new AudioContext();
  try {
    const buf = await ctx.decodeAudioData(await file.arrayBuffer());
    return { rate: buf.sampleRate, frames: buf.length };
  } finally {
    await ctx.close();
  }
}

function openDb(): Promise<IDBDatabase> {
  return new Promise((ok, no) => {
    const open = indexedDB.open(DB, 1);
    open.onupgradeneeded = () => open.result.createObjectStore("copies", { keyPath: "id" });
    open.onsuccess = () => ok(open.result);
    open.onerror = () => no(open.error);
  });
}

function req<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((ok, no) => {
    request.onsuccess = () => ok(request.result);
    request.onerror = () => no(request.error);
  });
}

function sleep(ms: number): Promise<void> {
  return new Promise((ok) => setTimeout(ok, ms));
}
