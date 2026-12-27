import { afterEach, expect, test } from "bun:test";
import { GERMAN } from "../../web/src/german.ts";
import { command, fresh, page, reload, tool, useBrowser } from "./helpers.ts";

useBrowser();

const speak = async (language: string | null) => {
  await page.run((l) => (l ? localStorage.setItem("language", l) : localStorage.removeItem("language")), language);
  await reload();
};
afterEach(() => speak(null));

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);

/** Every text on the page, also those that only a screen reader or a pointer gets. */
const texts = () => page.run(() => {
  const out = new Set<string>();
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let n; (n = walk.nextNode()); ) if (!n.parentElement!.closest("script, style, .own-text")) out.add(n.textContent!.replace(/\s+/g, " ").trim());
  for (const e of document.querySelectorAll("*")) for (const a of ["aria-label", "title", "placeholder", "alt"]) if (e.hasAttribute(a)) out.add(e.getAttribute(a)!.replace(/\s+/g, " ").trim());
  return [...out].filter((t) => /\p{L}{2}/u.test(t));
});

const plain = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const pattern = (s: string) => new RegExp(`^${s.trim().split(/\{\d\}/).map(plain).join(".+")}$`, "u");
const known = new Set(Object.values(GERMAN).map((s) => s.trim()));
const patterns = Object.values(GERMAN).filter((s) => s.includes("{0}") && /\p{L}{2}/u.test(s.replace(/\{\d\}/g, ""))).map(pattern);
/** Names that stay as they are: of languages, fonts, keys and documents, and units. */
const NAMES = /^(#\w{6}|Test •|English|Deutsch|WebStudio|PhotoFool|VectorFool|SoundFool|Docs|Layers|Paths|Liberation Sans( Bold)?|(Ctrl|Shift|Alt|⌘|⇧|F\d+|Enter|Escape|Backspace|Delete|Tab|Arrow\w+)([+ ].*)?|⇧?(Delete|Arrow\w+)|[⌘⇧]+[\w+]*|Test|[-\d.,×% ]*(px|ms|KB|MB|dpi)?|\(px\)|[xy] ?\(px\))$/;
const german = (text: string): boolean => /^[A-Z]+ \(nicht in diesem Browser\)$/.test(text) || /^.+ \(((Ctrl|Shift)\+)*[\w+-]\)$/.test(text) || /^.+ \([⌘⇧][⌘⇧\w+-]*\)$/.test(text) ? german(text.slice(0, text.lastIndexOf(" ("))) : text.endsWith(" (px)") && known.has(text.slice(0, -5)) || (text.endsWith("…") && known.has(text.slice(0, -1))) || known.has(text) || NAMES.test(text) || patterns.some((p) => p.test(text))
  // Lists of several, such as what a layer has.
  || (/[,:] |\. /.test(text) && text.split(/(?<=[.])\s|[,:] /).every((part) => part !== text && (!/\p{L}{2}/u.test(part) || german(part))));

let wrong = new Map<string, string>();
const look = async (where: string) => {
  for (const t of await texts()) if (!german(t) && !wrong.has(t)) wrong.set(t, where);
};
const nothingLeft = () => expect([...wrong].map(([t, where]) => `${where}: ${t}`)).toEqual([]);

/** Starts the editor in German with a new document. */
async function start(): Promise<void> {
  wrong = new Map();
  await speak("de");
  expect(await page.run(() => document.documentElement.lang)).toBe("de");
  await look("start");
  await fresh(300, 200, [90, 140, 200]);
}

test("panels, layers, tools and menus are in German, with no text left out", async () => {
  await start();
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    for (const p of Object.keys(app.panels)) app.panels[p] = true;
  });

  // Every kind of layer, with what the panels show for it.
  await command("select.rectangle", { x: 10, y: 10, width: 50, height: 40 });
  await command("layer.add");
  await command("select.none");
  const adjustments = await page.run(() => (globalThis as any).webstudio.actions.filter((a: any) => /^add-/.test(a.id) && !/lookup|pattern/.test(a.id)).map((a: any) => a.id) as string[]);
  expect(adjustments.length).toBeGreaterThan(14);
  for (const id of adjustments) {
    await act(id);
    await look(id);
  }
  await command("layer.add_text", { x: 6, y: 8, text: { text: "0", font: "Liberation Sans", size: 9, color: [255, 255, 255] } });
  await look("text");
  for (const kind of ["rectangle", "ellipse", "line", "polygon", "star", "arrow"]) {
    await command("layer.add_shape", { x: 20, y: 20, shape: { kind, width: 60, height: 40, fill: [220, 60, 30], ...(kind === "line" || kind === "arrow" ? { stroke: [1, 2, 3], stroke_width: 3 } : {}) } });
    await look(kind);
  }
  const id = await page.run(() => (globalThis as any).webstudio.app.doc.layer as number);
  await command("layer.set_style", { id, style: { shadow: {}, inner_shadow: {}, glow: {}, inner_glow: {}, overlay: {}, gradient: {}, bevel: {}, stroke: {} } });
  await command("layer.set", { id, mode: "color_dodge", opacity: 0.5, label: "red", lock_position: true });
  await command("layer.add_mask", { id });
  await act("filter-twirl");
  await page.wait("the form", () => !!document.querySelector("dialog[open]"));
  await page.run(() => document.querySelector<HTMLElement>("dialog[open] [type=submit], dialog[open] button.primary")!.click());
  await page.wait("the form to close", () => !document.querySelector("dialog[open]") && !(globalThis as any).webstudio.app.engine.changing);
  await look("styles");
  await command("layer.group", { id });
  await look("group");

  // Every tool, by its place in the bar.
  const tools = await page.run(() => [...document.querySelectorAll("#tools button")].map((b) => b.getAttribute("aria-label")!));
  for (const t of tools) {
    await tool(t);
    await look(`tool ${t}`);
  }

  // Every menu with all that is inside.
  await page.run(async () => {
    for (const b of document.querySelectorAll<HTMLElement>("[aria-haspopup=menu]")) b.click();
  });
  await look("menus");
  for (const m of await page.run(() => [...document.querySelectorAll("[role=menubar] > button, [role=menubar] > * > button")].length)
    ? await page.run(() => [...document.querySelectorAll("[role=menubar] > button, [role=menubar] > * > button")].map((_, i) => i)) : []) {
    await page.run((i) => (([...document.querySelectorAll("[role=menubar] > button, [role=menubar] > * > button")][i] as HTMLElement).click()), m);
    await look(`menu ${m}`);
  }
  // Actions, also those that menus hide in deeper levels.
  for (const t of await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.title) as string[])) if (!german(t)) wrong.set(t, "action");
  nothingLeft();

  // What the engine says, and the names that it gives.
  await command("layer.delete", { id: 999 });
  expect(await page.run(() => document.querySelector("#notices")!.textContent)).toContain("Wählen Sie zuerst eine Ebene.");
  expect(await page.run(() => (globalThis as any).webstudio.app.doc.layers.slice(0, 2).map((l: any) => l.name))).toEqual(["Hintergrund", "Ebene 2"]);
}, 120000);

const PARTS = 4;
/** Opens a share of all forms, so that each share has its own time limit. */
async function forms(part: number): Promise<void> {
  await start();
  await command("select.rectangle", { x: 10, y: 10, width: 50, height: 40 });
  await command("select.save", { name: "A" });
  await command("layer.add_shape", { x: 20, y: 20, shape: { kind: "star", width: 60, height: 40, fill: [220, 60, 30] } });
  await command("layer.set_style", { id: await page.run(() => (globalThis as any).webstudio.app.doc.layer as number), style: { shadow: {} } });
  await command("layer.activate", { id: 1 });
  await command("version.save", { name: "B" });
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.recorder.keep("E", [{ name: "layer.add", params: {} }]);
    app.aids.add({ axis: "x", at: 30 });
    app.brushes.save("C");
    app.styles.save("D", app.doc.layers.find((l: any) => l.style));
  });
  const all = await page.run(() => (globalThis as any).webstudio.actions.filter((a: any) => a.asks || ["new", "export", "find", "shortcuts", "clear-history"].includes(a.id)).map((a: any) => a.id) as string[]);
  const share = all.filter((i) => !/open|place|lookup|font/.test(i)).filter((_, i) => i % PARTS === part);
  expect(share.length).toBeGreaterThan(15);
  let opened = 0;
  for (const f of share) {
    await act(f);
    await page.run(async () => {
      for (let i = 0; i < 40 && !document.querySelector("dialog[open], #notices .notice"); i++) await new Promise((r) => setTimeout(r, 25));
    });
    if (await page.run(() => !!document.querySelector("dialog[open]"))) opened++;
    else console.log("no form for", f, await page.run(() => document.querySelector("#notices")?.textContent ?? ""));
    await look(`form ${f}`);
    await page.run(() => {
      const form = document.querySelector<HTMLDialogElement>("dialog[open]");
      const button = [...(form?.querySelectorAll<HTMLElement>("button") ?? [])].find((b) => b.textContent!.trim() === "Abbrechen");
      if (button) button.click();
      else form?.close();
      const { app } = (globalThis as any).webstudio;
      for (const n of [...app.notices]) app.dismiss(n.id);
    });
    await page.wait("the form to close", () => {
      const { app } = (globalThis as any).webstudio;
      return !document.querySelector("dialog[open]") && !app.dialog && !app.engine.changing;
    });
  }
  // A few need what this document does not have, and say so.
  expect(share.length - opened).toBeLessThan(5);
  nothingLeft();
}

test("the first quarter of the forms is in German, with no text left out", () => forms(0), 120000);
test("the second quarter of the forms is in German, with no text left out", () => forms(1), 120000);
test("the third quarter of the forms is in German, with no text left out", () => forms(2), 120000);
test("the fourth quarter of the forms is in German, with no text left out", () => forms(3), 120000);

test("the language is chosen in the menu, and is used when the editor opens the next time", async () => {
  await act("language-de");
  expect(await page.run(() => [localStorage.getItem("language"), document.documentElement.lang])).toEqual(["de", "en"]);
  await reload();
  expect(await page.run(() => document.documentElement.lang)).toBe("de");
  await act("language-own");
  await reload();
  expect(await page.run(() => [localStorage.getItem("language"), document.documentElement.lang])).toEqual([null, "en"]);
});
