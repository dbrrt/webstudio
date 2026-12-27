import { flushSync, mount } from "svelte";
import { language, tr } from "./i18n.ts";
import { asset } from "./root.ts";
import { SoundApp } from "./sound-app.svelte.ts";
import { SoundEngine } from "./sound.ts";
import SoundEditor from "./components/SoundEditor.svelte";

export async function startSound(): Promise<void> {
  document.documentElement.lang = language;
  document.title = "SoundFool";
  const bright = matchMedia("(prefers-color-scheme: light)");
  const dress = () => { document.documentElement.dataset.look = bright.matches ? "light" : "dark"; };
  dress();
  bright.addEventListener("change", dress);
  if (typeof WebAssembly !== "object") throw new Error(tr("This browser lacks something WebStudio needs, or has it turned off: WebAssembly. Update it, or try another one."));
  const response = await fetch(asset("sound.wasm"));
  if (!response.ok) throw new Error(tr("The engine could not be loaded. Check your connection and reload the page."));
  const app = new SoundApp(await SoundEngine.load(await response.arrayBuffer()));
  mount(SoundEditor, { target: document.body, props: { app } });
  flushSync();
  Object.assign(globalThis, { soundfool: { app } });
  document.documentElement.dataset.ready = "true";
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
