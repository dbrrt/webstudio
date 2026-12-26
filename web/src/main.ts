import { flushSync, mount } from "svelte";
import { actions } from "./actions.ts";
import { App } from "./app.svelte.ts";
import Editor from "./components/Editor.svelte";
import { Engine } from "./engine.ts";
import { Recovery, type Copy } from "./recovery.ts";
import { language, tr } from "./i18n.ts";

async function start(): Promise<void> {
  document.documentElement.lang = language;
  const missing = [
    [typeof WebAssembly === "object", "WebAssembly"],
    [typeof OffscreenCanvas === "function", "OffscreenCanvas"],
    [typeof createImageBitmap === "function", tr("image decoding")],
    [typeof HTMLDialogElement === "function", tr("dialogs")],
    [!!document.createElement("canvas").getContext("webgl2"), "WebGL2"],
  ].filter(([ok]) => !ok).map(([, what]) => what);
  if (missing.length) throw new Error(tr`This browser lacks something WebStudio needs, or has it turned off: ${missing.join(", ")}. Update it, or try another one.`);

  const response = await fetch("engine.wasm");
  if (!response.ok) throw new Error(tr("The engine could not be loaded. Check your connection and reload the page."));
  const app = new App(await Engine.load(await response.arrayBuffer()));
  mount(Editor, { target: document.body, props: { app } });
  flushSync();
  if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js").catch(() => app.notice(tr("Offline use is not available in this browser right now.")));

  const recovery = new Recovery(app);
  Object.assign(globalThis, { webstudio: { app, recovery, actions: actions(app) } });
  const copies = await recovery.start();
  document.documentElement.dataset.ready = "true";
  if (copies.length) await offer(app, recovery, copies);
}

async function offer(app: App, recovery: Recovery, copies: Copy[]): Promise<void> {
  const v = await app.ask({
    title: tr("Recover unsaved work?"),
    submit: tr("Continue"),
    note: copies.map((c) => tr`“${c.name}” from ${new Date(c.time).toLocaleString(language)}`).join(", "),
    fields: [{ key: "what", label: tr("Recovered documents"), value: "open", options: [["open", tr("Open them")], ["delete", tr("Delete them")]] }],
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
  title.textContent = tr("WebStudio cannot start");
  const text = document.createElement("p");
  text.textContent = e instanceof Error ? e.message : String(e);
  box.append(title, text);
  document.body.replaceChildren(box);
});
