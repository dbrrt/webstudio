import { flushSync, mount } from "svelte";
import { actions } from "./actions.ts";
import { App } from "./app.svelte.ts";
import Editor from "./components/Editor.svelte";
import { Engine } from "./engine.ts";
import { Recovery, type Copy } from "./recovery.ts";

async function start(): Promise<void> {
  const missing = [
    [typeof WebAssembly === "object", "WebAssembly"],
    [typeof OffscreenCanvas === "function", "OffscreenCanvas"],
    [typeof createImageBitmap === "function", "image decoding"],
    [typeof HTMLDialogElement === "function", "dialogs"],
    [!!document.createElement("canvas").getContext("webgl2"), "WebGL2"],
  ].filter(([ok]) => !ok).map(([, what]) => what);
  if (missing.length) throw new Error(`This browser lacks something WebStudio needs, or has it turned off: ${missing.join(", ")}. Update it, or try another one.`);

  const response = await fetch("engine.wasm");
  if (!response.ok) throw new Error("The engine could not be loaded. Check your connection and reload the page.");
  const app = new App(await Engine.load(await response.arrayBuffer()));
  mount(Editor, { target: document.body, props: { app } });
  flushSync();
  if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js").catch(() => app.notice("Offline use is not available in this browser right now."));

  const recovery = new Recovery(app);
  Object.assign(globalThis, { webstudio: { app, recovery, actions: actions(app) } });
  const copies = await recovery.start();
  document.documentElement.dataset.ready = "true";
  if (copies.length) await offer(app, recovery, copies);
}

async function offer(app: App, recovery: Recovery, copies: Copy[]): Promise<void> {
  const v = await app.ask({
    title: "Recover unsaved work?",
    submit: "Continue",
    note: copies.map((c) => `“${c.name}” from ${new Date(c.time).toLocaleString()}`).join(", "),
    fields: [{ key: "what", label: "Recovered documents", value: "open", options: [["open", "Open them"], ["delete", "Delete them"]] }],
  });
  if (!v) return;
  const finished: Copy[] = [];
  for (const c of copies) {
    try {
      if (v.what === "open") {
        app.engine.open(await recovery.load(c), c.name);
        app.refresh();
        // It exists nowhere else yet, so it counts as unsaved.
        app.saved.set(app.doc!.id, -1);
        await recovery.store();
      }
      finished.push(c);
    } catch (e) {
      app.fail(e);
    }
  }
  await recovery.remove(finished);
}

start().catch((e) => {
  console.error(e);
  const box = document.createElement("section");
  box.id = "start";
  const title = document.createElement("h1");
  title.textContent = "WebStudio cannot start";
  const text = document.createElement("p");
  text.textContent = e instanceof Error ? e.message : String(e);
  box.append(title, text);
  document.body.replaceChildren(box);
});
