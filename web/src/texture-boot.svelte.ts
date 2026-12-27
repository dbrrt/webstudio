import { flushSync, mount } from "svelte";
import { language, tr } from "./i18n.ts";
import { asset } from "./root.ts";
import TextureEditor from "./components/TextureEditor.svelte";

type State = { open: boolean; name: string; mesh: string; width: number; height: number; tool: string; baked: boolean; undo: boolean; redo: boolean; layers: { id: number; name: string; kind: string }[] };

class TextureEngine {
  #x: any;
  constructor(exports: any) { this.#x = exports; }
  static async load(source: BufferSource) {
    const { instance } = (await WebAssembly.instantiate(source, {})) as unknown as WebAssembly.WebAssemblyInstantiatedSource;
    return new TextureEngine(instance.exports);
  }
  #bytes(ptr: number, len: number) { return new Uint8Array(this.#x.memory.buffer, ptr >>> 0, len); }
  #text(ptr: number, len: number) { return new TextDecoder().decode(this.#bytes(ptr, len)); }
  #fail(): never {
    const len = this.#x.tf_error_len();
    throw new Error(len ? this.#text(this.#x.tf_error(), len) : tr("That value is not allowed here."));
  }
  run(name: string, params: object = {}) {
    const data = new TextEncoder().encode(JSON.stringify({ name, params }));
    const ptr = this.#x.tf_alloc(data.length);
    this.#bytes(ptr, data.length).set(data);
    const err = this.#x.tf_command(ptr, data.length);
    this.#x.tf_free(ptr, data.length);
    if (err) this.#fail();
  }
  state(): State {
    const len = this.#x.tf_state();
    return JSON.parse(this.#text(this.#x.tf_result(), len)) as State;
  }
  save(): Uint8Array {
    const len = this.#x.tf_save();
    return this.#bytes(this.#x.tf_result(), len).slice();
  }
  open(bytes: Uint8Array) {
    const ptr = this.#x.tf_alloc(bytes.length);
    this.#bytes(ptr, bytes.length).set(bytes);
    const err = this.#x.tf_open(ptr, bytes.length);
    this.#x.tf_free(ptr, bytes.length);
    if (err) this.#fail();
  }
  pixels(): Uint8Array {
    const state = this.state();
    const n = state.width * state.height * 4;
    const ptr = this.#x.tf_alloc(n);
    this.#x.tf_pixels(ptr);
    const out = this.#bytes(ptr, n).slice();
    this.#x.tf_free(ptr, n);
    return out;
  }
}

export class TextureApp {
  engine: TextureEngine;
  state: State = $state(null!);
  notice = $state("");
  tool = $state("paint");
  gpu = $state("webgl2");
  preview: () => Promise<Uint8Array> = async () => new Uint8Array();
  recover: string | null = $state(null);
  constructor(engine: TextureEngine) {
    this.engine = engine;
    this.engine.run("project.new", { name: tr("Untitled"), mesh: "cube" });
    this.state = engine.state();
  }
  refresh() { this.state = this.engine.state(); this.tool = this.state.tool || "paint"; }
  run(name: string, params: object = {}) {
    try { this.engine.run(name, params); this.notice = ""; this.refresh(); void this.store(); }
    catch (e) { this.notice = e instanceof Error ? e.message : String(e); }
  }
  inspect() { this.refresh(); return this.state; }
  save() {
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([this.engine.save().slice()]));
    a.download = `${this.state.name || "project"}.texturefool`;
    a.click();
  }
  async openFile(file: File) {
    try { this.engine.open(new Uint8Array(await file.arrayBuffer())); this.refresh(); }
    catch (e) { this.notice = e instanceof Error ? e.message : String(e); }
  }
  async store() {
    try {
      const db = await openDb();
      await req(db.transaction("copies", "readwrite").objectStore("copies").put({ id: 1, name: this.state.name, bytes: this.engine.save() }));
      db.close();
    } catch { /* optional */ }
  }
  async offerRecovery() {
    try {
      const db = await openDb();
      const row = await req<{ name: string } | undefined>(db.transaction("copies").objectStore("copies").get(1));
      db.close();
      if (row) this.recover = row.name;
    } catch { /* optional */ }
  }
  async takeRecovery() {
    const db = await openDb();
    const row = await req<{ bytes: Uint8Array } | undefined>(db.transaction("copies").objectStore("copies").get(1));
    db.close();
    if (!row?.bytes) return;
    this.engine.open(row.bytes instanceof Uint8Array ? row.bytes : new Uint8Array(row.bytes as ArrayBuffer));
    this.recover = null;
    this.refresh();
  }
}

function openDb(): Promise<IDBDatabase> {
  return new Promise((ok, no) => {
    const open = indexedDB.open("texturefool-recovery", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("copies", { keyPath: "id" });
    open.onsuccess = () => ok(open.result);
    open.onerror = () => no(open.error);
  });
}
function req<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((ok, no) => { request.onsuccess = () => ok(request.result); request.onerror = () => no(request.error); });
}

export async function startTexture(): Promise<void> {
  document.documentElement.lang = language;
  document.title = "TextureFool";
  const bright = matchMedia("(prefers-color-scheme: light)");
  const dress = () => { document.documentElement.dataset.look = bright.matches ? "light" : "dark"; };
  dress();
  bright.addEventListener("change", dress);
  if (typeof WebAssembly !== "object") throw new Error(tr("This browser lacks something WebStudio needs, or has it turned off: WebAssembly. Update it, or try another one."));
  const response = await fetch(asset("texture.wasm"));
  if (!response.ok) throw new Error(tr("The engine could not be loaded. Check your connection and reload the page."));
  const app = new TextureApp(await TextureEngine.load(await response.arrayBuffer()));
  mount(TextureEditor, { target: document.body, props: { app } });
  flushSync();
  Object.assign(globalThis, { texturefool: { app } });
  document.documentElement.dataset.ready = "true";
  await app.offerRecovery();
}

export function fail(e: unknown): void {
  console.error(e);
  const box = document.createElement("section");
  box.id = "start";
  const title = document.createElement("h1");
  title.textContent = tr("WebStudio cannot start");
  const text = document.createElement("p");
  text.textContent = e instanceof Error ? e.message : String(e);
  box.append(title, text);
  document.body.replaceChildren(box);
}
