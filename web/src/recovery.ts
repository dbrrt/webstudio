/** Local recovery copies in IndexedDB. Each tile is stored once, under its generation number. */
import type { App } from "./app.svelte.ts";
import { tr } from "./i18n.ts";

const TABLE = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let i = 0; i < 8; i++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1;
  return n >>> 0;
});

export function crc32(data: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < data.length; i++) c = TABLE[(c ^ data[i]!) & 255]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

/** Joins a manifest and raw tiles into a native file. */
export function assemble(manifest: Uint8Array, tiles: { gen: number; data: Uint8Array }[]): Uint8Array<ArrayBuffer> {
  const out = new Uint8Array(manifest.length + 4 + tiles.reduce((n, t) => n + 14 + t.data.length, 0));
  const view = new DataView(out.buffer);
  out.set(manifest);
  let at = manifest.length;
  view.setUint32(at, tiles.length, true);
  at += 4;
  for (const t of tiles) {
    view.setUint32(at, t.gen, true);
    out[at + 4] = t.data.length / 65536;
    view.setUint32(at + 6, t.data.length, true);
    view.setUint32(at + 10, crc32(t.data), true);
    out.set(t.data, at + 14);
    at += 14 + t.data.length;
  }
  return out;
}

export interface Copy {
  key: string;
  session: string;
  name: string;
  time: number;
  manifest: Uint8Array;
  gens: number[];
}

function done(tx: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onerror = tx.onabort = () => reject(tx.error);
  });
}
function result<T>(r: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
}

export class Recovery {
  readonly session = crypto.randomUUID();
  #db: IDBDatabase | null = null;
  /** Tiles already stored, and the revision last stored for each document. */
  #stored = new Set<number>();
  #revisions = new Map<number, number>();
  #busy = false;
  #warned = false;
  #markOpen = () => {};
  #opened = new Promise<void>((resolve) => {
    this.#markOpen = resolve;
  });

  constructor(readonly app: App) {}

  async start(): Promise<Copy[]> {
    try {
      return await Promise.race([this.#open(), new Promise<Copy[]>((_, reject) => setTimeout(() => reject(new Error("timeout")), 3000))]);
    } catch {
      this.#db?.close();
      this.#db = null;
      this.#warn();
      return [];
    } finally {
      this.#markOpen();
    }
  }

  async #open(): Promise<Copy[]> {
    const open = indexedDB.open(this.app.kind === "paths" ? "vectorfool-recovery" : "photofool-recovery", 1);
    open.onupgradeneeded = () => {
      open.result.createObjectStore("copies", { keyPath: "key" });
      open.result.createObjectStore("tiles");
    };
    this.#db = await result(open);
    this.#db.onversionchange = () => this.#db?.close();
    addEventListener("pagehide", () => {
      this.#db?.close();
      this.#db = null;
    });
    // The lock lasts as long as this tab, so other tabs can tell that its copies are in use.
    if (navigator.locks) {
      void navigator.locks.request(`webstudio-${this.session}`, () => new Promise(() => {}));
    }
    setInterval(() => void this.store(), 10_000);
    document.addEventListener("visibilitychange", () => document.hidden && void this.store());
    const held = new Set((await navigator.locks?.query())?.held?.map((l) => l.name) ?? []);
    const all: Copy[] = await result(this.#db.transaction("copies").objectStore("copies").getAll());
    return all.filter((c) => !held.has(`webstudio-${c.session}`));
  }

  #warn(): void {
    if (this.#warned) return;
    this.#warned = true;
    this.app.notice(tr("Recovery copies cannot be stored in this browser right now. Save your work to a file often."), "error");
  }

  /** Stores the active document if it has changes, and drops copies that are no longer needed. */
  async store(): Promise<void> {
    if (!this.#db) await this.#opened;
    if (!this.#db || this.#busy) return;
    this.#busy = true;
    try {
      const { app } = this;
      const doc = app.doc;
      const info = app.state.documents.find((d) => d.id === doc?.id);
      if (doc && info && app.unsaved(doc.id) && this.#revisions.get(doc.id) !== info.revision) {
        const revision = info.revision;
        const manifest = app.engine.save(2);
        const list = app.engine.manifestTiles();
        const tx = this.#db.transaction(["copies", "tiles"], "readwrite");
        const fresh = list.filter((t) => !this.#stored.has(t.gen));
        for (const t of fresh) tx.objectStore("tiles").put(app.engine.bytes(t.ptr, 65536 * t.size).slice(), `${this.session}:${t.gen}`);
        const copy: Copy = { key: `${this.session}:${doc.id}`, session: this.session, name: info.name, time: Date.now(), manifest, gens: list.map((t) => t.gen) };
        tx.objectStore("copies").put(copy);
        await done(tx);
        for (const t of fresh) this.#stored.add(t.gen);
        this.#revisions.set(doc.id, revision);
      }
      await this.#clean();
    } catch {
      this.#warn();
    } finally {
      this.#busy = false;
    }
  }

  /** Removes this session's copies of closed or saved documents, and tiles that nothing uses. */
  async #clean(): Promise<void> {
    const db = this.#db!;
    const tx = db.transaction(["copies", "tiles"], "readwrite");
    const copies = tx.objectStore("copies");
    const mine = (await result<Copy[]>(copies.getAll())).filter((c) => c.session === this.session);
    const used = new Set<number>();
    for (const c of mine) {
      const id = Number(c.key.split(":")[1]);
      if (this.app.unsaved(id)) for (const g of c.gens) used.add(g);
      else {
        copies.delete(c.key);
        this.#revisions.delete(id);
      }
    }
    for (const g of this.#stored) {
      if (used.has(g)) continue;
      tx.objectStore("tiles").delete(`${this.session}:${g}`);
      this.#stored.delete(g);
    }
    await done(tx);
  }

  async load(copy: Copy): Promise<Uint8Array<ArrayBuffer>> {
    const store = this.#db!.transaction("tiles").objectStore("tiles");
    const tiles = await Promise.all(copy.gens.map(async (gen) => ({ gen, data: await result<Uint8Array>(store.get(`${copy.session}:${gen}`)) })));
    if (tiles.some((t) => !t.data)) throw new Error(tr("This recovery copy is incomplete."));
    return assemble(copy.manifest, tiles);
  }

  async remove(copies: Copy[]): Promise<void> {
    const tx = this.#db!.transaction(["copies", "tiles"], "readwrite");
    for (const c of copies) {
      tx.objectStore("copies").delete(c.key);
      tx.objectStore("tiles").delete(IDBKeyRange.bound(`${c.session}:`, `${c.session};`, false, true));
    }
    await done(tx);
  }
}
