import { flushSync, mount } from "svelte";
import { language, tr } from "./i18n.ts";
import { asset } from "./root.ts";
import { FigEngine, type FigState } from "./fig.ts";
import FigEditor from "./components/FigEditor.svelte";

export class FigApp {
  engine: FigEngine;
  state: FigState = $state(null!);
  notice = $state("");
  tool = $state("move");
  gpu = $state("webgl2");
  preview: () => Promise<Uint8Array> = async () => new Uint8Array();
  recover: string | null = $state(null);

  constructor(engine: FigEngine) {
    this.engine = engine;
    this.engine.run("document.new", { name: tr("Untitled") });
    this.state = engine.state();
  }

  refresh() {
    this.state = this.engine.state();
    this.tool = this.state.tool || "move";
  }

  run(name: string, params: object = {}) {
    try {
      this.engine.run(name, params);
      this.notice = "";
      this.refresh();
      void this.store();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  inspect() {
    this.refresh();
    return this.state;
  }

  save() {
    const bytes = this.engine.save();
    const a = document.createElement("a");
    a.href = URL.createObjectURL(new Blob([bytes.slice()]));
    a.download = `${this.state.name || "design"}.figfool`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  async openFile(file: File) {
    try {
      this.engine.open(new Uint8Array(await file.arrayBuffer()));
      this.refresh();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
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
    const open = indexedDB.open("figfool-recovery", 1);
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

export async function startFig(): Promise<void> {
  document.documentElement.lang = language;
  document.title = "FigFool";
  const bright = matchMedia("(prefers-color-scheme: light)");
  const dress = () => { document.documentElement.dataset.look = bright.matches ? "light" : "dark"; };
  dress();
  bright.addEventListener("change", dress);
  if (typeof WebAssembly !== "object") throw new Error(tr("This browser lacks something WebStudio needs, or has it turned off: WebAssembly. Update it, or try another one."));
  const response = await fetch(asset("fig.wasm"));
  if (!response.ok) throw new Error(tr("The engine could not be loaded. Check your connection and reload the page."));
  const app = new FigApp(await FigEngine.load(await response.arrayBuffer()));
  mount(FigEditor, { target: document.body, props: { app } });
  flushSync();
  Object.assign(globalThis, { figfool: { app } });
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
