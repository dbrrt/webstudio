/** Everything a person can do, for the action finder, buttons and keyboard shortcuts. */
import type { App, Field, Question, Values } from "./app.svelte.ts";
import { START } from "./brushes.svelte.ts";
import { bend, BENDS, BEND_PARTS } from "./handles.ts";
import { addText, newShape, toolsOf } from "./tools.ts";
import { menusOf, type Entry, type Menu } from "./menus.ts";
import { fromHex, toHex, type Color } from "./color.ts";
import type { ImageType } from "./images.ts";
import { LABELS, baseOf, EngineError, type Guide, type Kept, type Layer, type Settings, type Shape, type Style } from "./engine.ts";
import { chooseLanguage, chosenLanguage, LANGUAGES, named, tr, type Language } from "./i18n.ts";
import { asset } from "./root.ts";

export interface Action {
  id: string;
  title: string;
  /** Such as "Mod+Shift+Z"; Mod is Command on a Mac and Control elsewhere. */
  keys?: string;
  needs?: "document" | "layer" | "selection" | "mask" | "undo" | "redo" | "history" | "pixels" | "looks" | "generated" | "shape" | "text" | "below" | "group" | "filters" | "filter-mask";
  /** Opens a form or file picker first, which menus show with an ellipsis. */
  asks?: true;
  /** For actions that turn something on and off. */
  on?: () => boolean;
  run: () => unknown;
}

export const MAC = typeof navigator !== "undefined" && /Mac|iP/.test(navigator.platform);

export function showKeys(keys: string): string {
  if (!MAC) return keys.replace("Mod", "Ctrl");
  // The plus key is also the separator, so a shortcut that is only “+” must stay visible.
  const plus = keys === "+" || keys.endsWith("++");
  const body = plus ? keys.slice(0, -1) : keys;
  return body.replace("Mod", "⌘").replace("Shift", "⇧").replaceAll("+", "") + (plus ? "+" : "");
}

export function matches(e: KeyboardEvent, keys: string): boolean {
  const parts = keys.split("+");
  // The plus key is also what separates the parts.
  const key = keys.endsWith("+") ? "+" : parts.pop()!;
  const mod = MAC ? e.metaKey : e.ctrlKey;
  return e.key.toLowerCase() === key.toLowerCase() && mod === parts.includes("Mod") && !e.altKey &&
    // For signs such as “?”, Shift is a part of typing them.
    (e.shiftKey === parts.includes("Shift") || (key.length === 1 && !/^[a-z]$/i.test(key)));
}

/** Whether a shortcut only types a character, which speech input can trigger by accident. */
export const typed = (keys: string) => !keys.includes("Mod") && (keys.endsWith("+") || keys.split("+").pop()!.length === 1);

export function available(app: App, a: Action): boolean {
  if (!a.needs) return true;
  if (!app.doc) return false;
  if (a.needs === "layer") return !!app.layer;
  if (a.needs === "selection") return app.doc.selection;
  if (a.needs === "pixels") return app.layer?.kind === "pixel";
  if (a.needs === "looks") return !!app.layer && app.layer.kind !== "adjustment";
  if (a.needs === "below") return !!app.layer && app.doc.layers.find((l) => l.parent === app.layer!.parent) !== app.layer;
  if (a.needs === "group") return !!app.layer && (app.layer.kind === "group" || !!(app.layer.style || app.layer.mask));
  if (a.needs === "generated") return !!(app.layer?.shape || app.layer?.text || app.layer?.cover);
  if (a.needs === "text") return !!app.layer?.text;
  if (a.needs === "shape") return !!app.layer?.shape && app.layer.shape.kind !== "path";
  if (a.needs === "mask") return !!app.layer?.mask;
  if (a.needs === "filters") return !!app.layer?.filters.length;
  if (a.needs === "filter-mask") return !!app.layer?.filter_mask;
  if (a.needs === "undo") return !!app.doc.undo;
  if (a.needs === "redo") return !!app.doc.redo;
  if (a.needs === "history") return !!(app.doc.undo || app.doc.redo);
  return true;
}

export function download(blob: Blob, name: string): void {
  const url = URL.createObjectURL(blob);
  Object.assign(document.createElement("a"), { href: url, download: name }).click();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

export const NEW_ADJUSTMENTS: Record<string, Settings> = {
  Levels: { levels: { in_black: 0, in_white: 255, gamma: 1, out_black: 0, out_white: 255 } },
  Curves: { curves: { points: [{ x: 0, y: 0 }, { x: 255, y: 255 }] } },
  "Hue and saturation": { hue_saturation: { hue: 0, saturation: 0, lightness: 0 } },
  "Brightness and contrast": { brightness_contrast: { brightness: 0, contrast: 0 } },
  Exposure: { exposure: { stops: 0, offset: 0, gamma: 1 } },
  Vibrance: { vibrance: { vibrance: 0, saturation: 0 } },
  "Warmth and tint": { temperature: { warmth: 0, tint: 0 } },
  "Color balance": { color_balance: { low_red: 0, low_green: 0, low_blue: 0, mid_red: 0, mid_green: 0, mid_blue: 0, high_red: 0, high_green: 0, high_blue: 0 } },
  "Black and white": { black_white: { red: 30, green: 59, blue: 11 } },
  "Photo filter": { photo_filter: { color: [236, 138, 0], density: 25, keep: true } },
  "Channel mixer": { channel_mixer: { red_red: 100, red_green: 0, red_blue: 0, green_red: 0, green_green: 100, green_blue: 0, blue_red: 0, blue_green: 0, blue_blue: 100, red_add: 0, green_add: 0, blue_add: 0 } },
  Invert: { invert: {} },
  Posterize: { posterize: { levels: 4 } },
  Threshold: { threshold: { level: 128 } },
  "Gradient map": { gradient_map: { from: [0, 0, 0], to: [255, 255, 255] } },
};

/** Settings for sharpening, by what the image is for. */
const SHARPEN: Record<string, object> = {
  Screens: { amount: 70, radius: 0.8, threshold: 2 },
  Print: { amount: 130, radius: 1.8, threshold: 3 },
  Portraits: { amount: 60, radius: 1.5, threshold: 10 },
  "Soft photos": { amount: 180, radius: 3, threshold: 4 },
};

/** Turns what a form holds into settings that the engine knows. */
function settings({ preset, weights, ...v }: Values): object {
  if (preset) Object.assign(v, SHARPEN[String(preset)]);
  for (const k of ["from", "to"]) if (typeof v[k] === "string") Object.assign(v, { [k]: fromHex(v[k]) });
  return weights === undefined ? v : { ...v, weights: String(weights).split(/[\s,;]+/).filter(Boolean).map(Number) };
}

export const FILTERS: { id: string; title: string; fields: Field[] }[] = [
  { id: "gaussian_blur", title: tr("Gaussian blur"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 4, min: 0.1, max: 250, step: 0.1 }] },
  { id: "motion_blur", title: tr("Motion blur"), fields: [
    { key: "distance", label: tr("Distance (px)"), value: 20, min: 1, max: 250 }, { key: "angle", label: tr("Angle (°)"), value: 0, min: -360, max: 360 }] },
  { id: "box_blur", title: tr("Box blur"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 4, min: 1, max: 250 }] },
  { id: "surface_blur", title: tr("Surface blur"), fields: [
    { key: "radius", label: tr("Radius (px)"), value: 5, min: 1, max: 50 }, { key: "threshold", label: tr("Keep edges stronger than"), value: 40, min: 1, max: 255 }] },
  { id: "radial_blur", title: tr("Radial blur"), fields: [
    { key: "way", label: tr("Direction"), value: "spin", options: [["spin", tr("Turning")], ["zoom", tr("Outward")]] }, { key: "amount", label: tr("Amount"), value: 20, min: 0, max: 100 },
    { key: "x", label: tr("Center from the left (%)"), value: 50, min: 0, max: 100 }, { key: "y", label: tr("Center from the top (%)"), value: 50, min: 0, max: 100 }] },
  { id: "lens_blur", title: tr("Lens blur"), fields: [
    { key: "radius", label: tr("Radius (px)"), value: 8, min: 1, max: 100 }, { key: "glow", label: tr("Bright spots (%)"), value: 40, min: 0, max: 100 }] },
  { id: "sharpen", title: tr("Sharpen"), fields: [
    { key: "preset", label: tr("Made for"), value: "", options: [["", tr("The values below")], ...Object.keys(SHARPEN).map((k): [string, string] => [k, tr(k)])] },
    { key: "amount", label: tr("Amount (%)"), value: 80, min: 0, max: 500 }, { key: "radius", label: tr("Radius (px)"), value: 1.5, min: 0.1, max: 250, step: 0.1 },
    { key: "threshold", label: tr("Ignore differences below"), value: 0, min: 0, max: 255 }] },
  { id: "smart_sharpen", title: tr("Smart sharpen"), fields: [
    { key: "amount", label: tr("Amount (%)"), value: 150, min: 0, max: 500 }, { key: "radius", label: tr("Radius (px)"), value: 1.5, min: 0.1, max: 250, step: 0.1 },
    { key: "halo", label: tr("Largest halo"), value: 4, min: 0, max: 255 }] },
  { id: "high_pass", title: tr("High pass"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 10, min: 0.1, max: 250, step: 0.1 }] },
  { id: "kernel", title: tr("Own kernel"), fields: [
    { key: "weights", label: tr("5 rows of 5 weights"), value: "0 0 0 0 0, 0 0 -1 0 0, 0 -1 5 -1 0, 0 0 -1 0 0, 0 0 0 0 0" },
    { key: "divisor", label: tr("Divide by"), value: 1, min: 0.001, max: 100000, step: 0.001 }, { key: "add", label: tr("Then add"), value: 0, min: -255, max: 255 }] },
  { id: "reduce_noise", title: tr("Reduce noise"), fields: [
    { key: "strength", label: tr("Lightness (%)"), value: 40, min: 0, max: 100 }, { key: "color", label: tr("Color (%)"), value: 60, min: 0, max: 100 }] },
  { id: "noise", title: tr("Add noise"), fields: [{ key: "amount", label: tr("Amount (%)"), value: 10, min: 0, max: 100 }, { key: "gray", label: tr("Same for all colors"), value: true }] },
  { id: "median", title: tr("Reduce specks"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 2, min: 1, max: 20 }] },
  { id: "pixelate", title: tr("Pixelate"), fields: [{ key: "size", label: tr("Block size (px)"), value: 12, min: 2, max: 1000 }] },
  { id: "shadows_highlights", title: tr("Shadows and highlights"), fields: [
    { key: "shadows", label: tr("Brighten shadows (%)"), value: 35, min: 0, max: 100 }, { key: "highlights", label: tr("Darken highlights (%)"), value: 0, min: 0, max: 100 },
    { key: "radius", label: tr("Radius (px)"), value: 30, min: 0.1, max: 250, step: 0.1 }] },
  { id: "find_edges", title: tr("Find edges"), fields: [] },
  { id: "drawn_edges", title: tr("Drawn edges"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 2, min: 1, max: 20 }, { key: "strength", label: tr("Darkness of lines (%)"), value: 60, min: 0, max: 100 }] },
  { id: "oil", title: tr("Oil paint"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 4, min: 1, max: 20 }, { key: "levels", label: tr("Tones"), value: 24, min: 2, max: 64 }] },
  { id: "halftone", title: tr("Halftone"), fields: [
    { key: "size", label: tr("Distance of dots (px)"), value: 8, min: 3, max: 200 }, { key: "angle", label: tr("Angle (°)"), value: 45, min: -360, max: 360 }, { key: "color", label: tr("In color"), value: false }] },
  { id: "dither", title: tr("Dither"), fields: [
    { key: "levels", label: tr("Levels per color"), value: 2, min: 2, max: 64 }, { key: "way", label: tr("Arrangement"), value: "pattern", options: [["pattern", tr("Pattern")], ["noise", tr("Random")]] }] },
  { id: "texture", title: tr("Clouds and noise"), fields: [
    { key: "kind", label: tr("Kind"), value: "clouds", options: [["clouds", tr("Clouds")], ["ridges", tr("Ridges")], ["grain", tr("Grain")]] },
    { key: "size", label: tr("Size (px)"), value: 150, min: 1, max: 4000 }, { key: "detail", label: tr("Detail"), value: 6, min: 1, max: 8 },
    { key: "from", label: tr("First color"), value: "#000000", color: true }, { key: "to", label: tr("Second color"), value: "#ffffff", color: true }] },
  { id: "twirl", title: tr("Twirl"), fields: [{ key: "angle", label: tr("Angle (°)"), value: 90, min: -1080, max: 1080 }, { key: "radius", label: tr("Radius (%)"), value: 100, min: 1, max: 200 }] },
  { id: "pinch", title: tr("Pinch"), fields: [{ key: "amount", label: tr("Amount, below 0 outward (%)"), value: 50, min: -100, max: 100 }] },
  { id: "spherize", title: tr("Spherize"), fields: [{ key: "amount", label: tr("Amount, below 0 hollow (%)"), value: 100, min: -100, max: 100 }] },
  { id: "wave", title: tr("Waves"), fields: [
    { key: "height", label: tr("Height (px)"), value: 10, min: 0, max: 500 }, { key: "length", label: tr("Length (px)"), value: 80, min: 2, max: 5000 },
    { key: "angle", label: tr("Direction (°)"), value: 0, min: -360, max: 360 }, { key: "phase", label: tr("Start (°)"), value: 0, min: -360, max: 360 }] },
  { id: "ripple", title: tr("Ripples"), fields: [{ key: "height", label: tr("Height (px)"), value: 8, min: 0, max: 500 }, { key: "length", label: tr("Length (px)"), value: 40, min: 2, max: 5000 }] },
  { id: "polar", title: tr("Polar coordinates"), fields: [{ key: "way", label: tr("Direction"), value: "wrap", options: [["wrap", tr("Bend into a circle")], ["unwrap", tr("Unroll a circle")]] }] },
  { id: "lens", title: tr("Lens correction"), fields: [
    { key: "bend", label: tr("Bend lines (%)"), value: 0, min: -100, max: 100 }, { key: "vignette", label: tr("Darken corners (%)"), value: 0, min: -100, max: 100 }] },
  { id: "offset", title: tr("Offset"), fields: [
    { key: "x", label: tr("Right (px)"), value: 100, min: -16384, max: 16384 }, { key: "y", label: tr("Down (px)"), value: 0, min: -16384, max: 16384 }] },
  { id: "emboss", title: tr("Emboss"), fields: [
    { key: "angle", label: tr("Light from (°)"), value: 135, min: -360, max: 360 }, { key: "height", label: tr("Height (px)"), value: 2, min: 1, max: 20 },
    { key: "amount", label: tr("Amount (%)"), value: 100, min: 0, max: 500 }] },
];

/** Shows a form whose values take effect on the image while it is open. */
async function withPreview(app: App, question: Question, command: string, params: (v: Values) => object): Promise<Values | null> {
  // The values on screen, and those being worked on.
  let shown = "";
  let next = "";
  let open = true;
  let timer = 0;
  const show = async (v: Values) => {
    const key = JSON.stringify(v);
    if (key === (next || shown)) return;
    if (next) app.cancelChange();
    next = key;
    // The preview on screen stays until the new one takes its place.
    const done = key === shown || (await app.change(command, params(v), !!shown));
    if (next !== key) return;
    next = "";
    if (done) shown = key;
    // Canceling after the form was accepted takes the last preview away as well.
    else if (!open && shown) app.run("history.undo");
  };
  const v = await app.ask({ ...question, change: (now) => {
    clearTimeout(timer);
    timer = window.setTimeout(() => show(now), 150);
  } });
  clearTimeout(timer);
  open = false;
  if (v) await show(v);
  else {
    if (next) app.cancelChange();
    next = "";
    if (shown) app.run("history.undo");
  }
  return v;
}

/** Turns settings back into what a form holds. */
function formValues(fields: Field[], from: Record<string, unknown>): Field[] {
  return fields.map((f) => {
    const v = from[f.key];
    if (v === undefined) return f;
    if (f.color) return { ...f, value: toHex(v as Color) };
    if (f.key === "weights") return { ...f, value: [0, 1, 2, 3, 4].map((y) => (v as number[]).slice(y * 5, y * 5 + 5).join(" ")).join(", ") };
    return { ...f, value: v as Field["value"] };
  });
}

/** How a filter goes on the active layer: into its list, or straight into what is painted on. */
function filterChange(app: App, id: string): [command: string, params: (settings: object) => object] {
  const layer = app.layer!;
  if (app.keepFilters && (app.target === "pixels" || app.target === "selection") && layer.kind === "pixel") return ["layer.add_filter", (v) => ({ id: layer.id, filter: { [id]: v } })];
  const on = { layer: layer.id, target: app.target === "selection" ? "pixels" : app.target };
  return [`filter.${id}`, (v) => ({ ...on, settings: v })];
}

async function filter(app: App, f: (typeof FILTERS)[number]): Promise<void> {
  const [command, params] = filterChange(app, f.id);
  const extra = f.id === "noise" || f.id === "texture" ? { seed: Math.floor(Math.random() * 2 ** 32) } : {};
  let last = {};
  if (f.fields.length) {
    const v = await withPreview(app, { title: f.title, submit: tr("Apply"), fields: f.fields }, command, (now) => params({ ...settings(now), ...extra }));
    if (!v) return;
    last = { ...settings(v), ...extra };
  } else if (!(await app.change(command, params({})))) return;
  app.lastFilter = { id: f.id, settings: last };
  if (command === "layer.add_filter") app.panels.properties = true;
}

/** The filter of a list, by what the engine calls it. */
export const filterOf = (k: Kept) => FILTERS.find((f) => f.id === Object.keys(k.filter)[0])!;

/** Opens the form of a filter that a layer keeps. */
export async function editFilter(app: App, layer: Layer, at: number): Promise<void> {
  const f = filterOf(layer.filters[at]!);
  const old = layer.filters[at]!.filter[f.id]!;
  const seed = "seed" in old ? { seed: old.seed } : {};
  await withPreview(app, { title: f.title, submit: tr("Change"), fields: formValues(f.fields, old) }, "layer.set_filters",
    (v) => ({ id: layer.id, filters: layer.filters.with(at, { ...layer.filters[at]!, filter: { [f.id]: { ...settings(v), ...seed } } }) }));
}

type Kind = { mime: string; ends: string[] };
const PICTURES: Kind[] = [
  { mime: "image/png", ends: [".png"] },
  { mime: "image/jpeg", ends: [".jpg", ".jpeg"] },
  { mime: "image/webp", ends: [".webp"] },
  { mime: "image/avif", ends: [".avif"] },
  { mime: "image/gif", ends: [".gif"] },
  { mime: "image/tiff", ends: [".tif", ".tiff"] },
  { mime: "image/vnd.adobe.photoshop", ends: [".psd"] },
  { mime: "image/x-photoshop", ends: [".psb"] },
  { mime: "application/x-webstudio", ends: [".webstudio"] },
  { mime: "application/x-cube", ends: [".cube"] },
];
const DRAWINGS: Kind[] = [
  { mime: "image/svg+xml", ends: [".svg"] },
  ...PICTURES.filter((k) => k.mime !== "application/x-cube"),
];
const FONT: Kind[] = [{ mime: "font/ttf", ends: [".ttf"] }, { mime: "font/otf", ends: [".otf"] }];
const JSON_FILES: Kind[] = [{ mime: "application/json", ends: [".json"] }];
const LOOKUP: Kind[] = [{ mime: "application/x-cube", ends: [".cube"] }];
const PALETTE: Kind[] = [{ mime: "application/x-gimp-palette", ends: [".gpl"] }];
const filesOf = (app: App) => (app.kind === "paths" ? DRAWINGS : PICTURES);
const kindsOf = (app: App, place: "document" | "layer" | "font" | "recording" | "brush" | "style" | "lookup" | "palette") =>
  place === "font" ? FONT : place === "recording" || place === "brush" || place === "style" ? JSON_FILES : place === "lookup" ? LOOKUP : place === "palette" ? PALETTE : filesOf(app);
const acceptOf = (kinds: Kind[]) => kinds.flatMap((k) => k.ends).join(",");
/** Chrome shows these descriptions in the Format menu, so the accepted extensions stay visible. */
const typesOf = (kinds: Kind[]) => {
  const one = (k: Kind) => ({ description: k.ends.join(", "), accept: { [k.mime]: k.ends } });
  return kinds.length === 1 ? [one(kinds[0]!)] : [{ description: kinds.flatMap((k) => k.ends).join(" "), accept: Object.fromEntries(kinds.map((k) => [k.mime, k.ends])) }, ...kinds.map(one)];
};

/** Lets the person pick files. Chrome can name each accepted extension; other browsers keep the file input. */
async function pickFiles(kinds: Kind[]): Promise<File[] | null> {
  const pick = (window as Window & { showOpenFilePicker?: (options: { multiple: boolean; types: ReturnType<typeof typesOf> }) => Promise<FileSystemFileHandle[]> }).showOpenFilePicker;
  if (pick) {
    try {
      return await Promise.all((await pick({ multiple: true, types: typesOf(kinds) })).map((h) => h.getFile()));
    } catch (e) {
      if (e instanceof DOMException && e.name === "AbortError") return [];
    }
  }
  return null;
}

function menuIds(items: Entry[], into = new Set<string>()): Set<string> {
  for (const item of items) {
    if (item === "-") continue;
    if ("items" in item) menuIds(item.items, into);
    else into.add(item.id);
  }
  return into;
}

/** Shared chrome still calls these, even when a product menu leaves them out. */
export const SHELL = ["new", "open", "undo", "redo", "find", "export", "colors-swap", "rename", "layer-add", "layer-group", "layer-duplicate", "layer-delete", "layer-up", "layer-down", "layer-clip", "mask-add", "mask-toggle", "mask-delete", "zoom-in", "zoom-out", "zoom-fit", "zoom-100", "swatch-add", "swatch-remove"];

function ofProduct(app: App, menus: Menu[], all: Action[]): Action[] {
  const ids = new Set([...SHELL, ...menus.flatMap((m) => [...menuIds(m.items)])]);
  for (const tool of toolsOf(app)) ids.add(`tool-${tool.name}`);
  return all.filter((a) => ids.has(a.id));
}

export async function openPicker(app: App, place: "document" | "layer" | "font" | "recording" | "brush" | "style" | "lookup" | "palette"): Promise<void> {
  const kinds = kindsOf(app, place);
  const picked = await pickFiles(kinds);
  if (picked) {
    if (picked.length) await app.openFiles(picked, place === "layer" ? "layer" : "document");
    return;
  }
  const input = Object.assign(document.createElement("input"), { type: "file", multiple: true, accept: acceptOf(kinds) });
  input.onchange = () => void app.openFiles(input.files ?? [], place === "layer" ? "layer" : "document");
  input.click();
}

export const documentName = (app: App) => app.state.documents.find((d) => d.id === app.doc?.id)?.name ?? tr("Untitled");

async function create(app: App): Promise<void> {
  const v = await app.ask({ title: tr("New document"), submit: tr("Create"), fields: [
    { key: "name", label: tr("Name"), value: tr("Untitled") },
    { key: "width", label: tr("Width (px)"), value: 1600, min: 1, max: 16384 },
    { key: "height", label: tr("Height (px)"), value: 1200, min: 1, max: 16384 },
    { key: "background", label: tr("Background"), value: "white", options: [["white", tr("White")], ["color", tr("Current color")], ["none", tr("Transparent")]] },
  ] });
  if (!v) return;
  const background = v.background === "white" ? [255, 255, 255] : v.background === "color" ? app.options.color : null;
  app.run("document.create", { name: v.name, width: v.width, height: v.height, background });
}

async function resize(app: App, image: boolean): Promise<void> {
  const d = app.doc!;
  const v = await app.ask({ title: image ? tr("Image size") : tr("Canvas size"), submit: tr("Resize"), fields: [
    { key: "width", label: tr("Width (px)"), value: d.width, min: 1, max: 16384 },
    { key: "height", label: tr("Height (px)"), value: d.height, min: 1, max: 16384 },
    ...(image ? [{ key: "keep", label: tr("Keep proportions, using the width"), value: true }] : []),
  ] });
  if (!v) return;
  const height = v.keep ? Math.max(1, Math.round((Number(v.width) * d.height) / d.width)) : v.height;
  if (app.run(image ? "document.resize_image" : "document.resize_canvas", { width: v.width, height })) app.fit();
}

/** What a layer effect looks like when it is turned on. */
export const EFFECTS: Record<keyof Style, { title: string; start: Required<Style>[keyof Style] }> = {
  shadow: { title: tr("Shadow"), start: { color: [0, 0, 0], opacity: 0.6, angle: 120, distance: 8, size: 12 } },
  glow: { title: tr("Glow"), start: { color: [255, 240, 170], opacity: 0.8, size: 20 } },
  stroke: { title: tr("Outline"), start: { color: [0, 0, 0], opacity: 1, width: 3 } },
  inner_shadow: { title: tr("Inner shadow"), start: { color: [0, 0, 0], opacity: 0.6, angle: 120, distance: 5, size: 8 } },
  inner_glow: { title: tr("Inner glow"), start: { color: [255, 240, 170], opacity: 0.8, size: 12 } },
  bevel: { title: tr("Bevel"), start: { size: 8, soft: 2, strength: 1, angle: 120, light: [255, 255, 255], light_opacity: 0.75, shade: [0, 0, 0], shade_opacity: 0.75 } },
  overlay: { title: tr("Color overlay"), start: { color: [200, 60, 40], opacity: 1 } },
  gradient: { title: tr("Gradient overlay"), start: { color: [0, 0, 0], end: [255, 255, 255], opacity: 1, end_opacity: 1, angle: 90, radial: false } },
  pattern: { title: tr("Pattern overlay"), start: { id: 0, opacity: 1 } },
};

export function toggleEffect(app: App, kind: keyof Style): void {
  const l = app.layer!;
  let { start } = EFFECTS[kind];
  if (kind === "pattern" && !l.style?.pattern) {
    const id = app.options.pattern || app.brushes.patterns[0]?.id;
    if (!id) return app.notice(tr("Make a pattern first: select an area and choose “Make a pattern from the selection”."));
    start = { id, opacity: 1 };
  }
  const style: Style = { ...l.style, [kind]: l.style?.[kind] ? null : start };
  app.panels.properties = true;
  void app.change("layer.set_style", { id: l.id, style: Object.values(style).some(Boolean) ? style : null });
}

async function matchColors(app: App): Promise<void> {
  const id = app.layer!.id;
  const others = app.doc!.layers.filter((l) => l.kind === "pixel" && l.id !== id);
  if (!others.length) return app.notice(tr("There is no other layer to take colors from."));
  const v = await app.ask({ title: tr("Match colors"), submit: tr("Match"), fields: [
    { key: "from", label: tr("Take colors from"), value: String(others[0]!.id), options: others.map((l) => [String(l.id), l.name]) }] });
  if (v) app.run("layer.match_colors", { id, from: Number(v.from) });
}

/** The pointer is not needed to draw a shape. */
async function shapeExact(app: App): Promise<void> {
  const d = app.doc!;
  const o = app.options;
  const v = await app.ask({ title: tr("Add shape by numbers"), submit: tr("Add"), fields: [
    { key: "kind", label: tr("Shape"), value: "rectangle", options: [["rectangle", tr("Box")], ["ellipse", tr("Oval")], ["line", tr("Line")], ["polygon", tr("Polygon")], ["star", tr("Star")], ["arrow", tr("Arrow")]] },
    { key: "sides", label: tr("Corners of a polygon, or tips of a star"), value: o.sides, min: 3, max: 200 },
    { key: "x", label: tr("Left (px)"), value: Math.round(d.width / 4), min: -16384, max: 16384 },
    { key: "y", label: tr("Top (px)"), value: Math.round(d.height / 4), min: -16384, max: 16384 },
    { key: "width", label: tr("Width (px)"), value: Math.round(d.width / 2), min: 0, max: 16384 },
    { key: "height", label: tr("Height (px)"), value: Math.round(d.height / 2), min: 0, max: 16384 },
    { key: "fill", label: tr("Fill with the main color"), value: o.filled || !o.outlined },
    { key: "stroke", label: tr("Outline with the second color"), value: o.outlined },
  ] });
  if (!v) return;
  const line = v.kind === "line" || v.kind === "arrow";
  if (line ? !v.width && !v.height : !v.width || !v.height) return app.notice(tr("A shape needs a width and a height. Nothing was added."), "error");
  const shape = newShape(app, v.kind as Shape["kind"], Number(v.width), Number(v.height));
  shape.sides = Number(v.sides);
  if (!line) Object.assign(shape, { fill: v.fill ? o.color : null, stroke: v.stroke ? o.back : null });
  app.run("layer.add_shape", { x: v.x, y: v.y, shape });
}

async function gradientExact(app: App): Promise<void> {
  const { width: w, height: h } = app.doc!;
  const layer = app.layer!.id;
  const target = app.target;
  await withPreview(app, { title: tr("Gradient over the layer"), submit: tr("Apply"), fields: [
    { key: "way", label: tr("Direction"), value: "down", options: [["down", tr("Top to bottom")], ["up", tr("Bottom to top")], ["right", tr("Left to right")], ["left", tr("Right to left")], ["out", tr("From the middle outward")]] },
    { key: "from", label: tr("First color"), value: toHex(app.options.color), color: true },
    { key: "to", label: tr("Last color"), value: toHex(app.options.back), color: true },
    { key: "fade", label: tr("End transparent"), value: false },
  ] }, "paint.gradient", (v) => {
    const [from, to] = { down: [[0, 0], [0, h]], up: [[0, h], [0, 0]], right: [[0, 0], [w, 0]], left: [[w, 0], [0, 0]], out: [[w / 2, h / 2], [w, h / 2]] }[v.way as "down"] as number[][];
    return { brush: { layer, target, color: fromHex(String(v.from)) }, kind: v.way === "out" ? "radial" : "linear", from, to, end: fromHex(String(v.to)), end_opacity: v.fade ? 0 : 1 };
  });
}

/** The pointer is not needed to select an area. */
async function selectExact(app: App): Promise<void> {
  const d = app.doc!;
  const v = await app.ask({ title: tr("Select an area by numbers"), submit: tr("Select"), fields: [
    { key: "shape", label: tr("Shape"), value: "rectangle", options: [["rectangle", tr("Box")], ["ellipse", tr("Oval")]] },
    { key: "x", label: tr("Left (px)"), value: 0, min: -16384, max: 16384 },
    { key: "y", label: tr("Top (px)"), value: 0, min: -16384, max: 16384 },
    { key: "width", label: tr("Width (px)"), value: d.width, min: 1, max: 32768 },
    { key: "height", label: tr("Height (px)"), value: d.height, min: 1, max: 32768 },
  ] });
  if (v) app.run(`select.${v.shape}`, { x: v.x, y: v.y, width: v.width, height: v.height });
}

async function transform(app: App): Promise<void> {
  const v = await app.ask({ title: tr("Scale and rotate"), submit: tr("Apply"), fields: [
    { key: "x", label: tr("Width (%)"), value: 100, min: 0.1, max: 10000, step: 0.1 },
    { key: "y", label: tr("Height (%)"), value: 100, min: 0.1, max: 10000, step: 0.1 },
    { key: "rotate", label: tr("Rotate clockwise (°)"), value: 0, min: -360, max: 360, step: 0.1 },
  ] });
  if (v) app.run("layer.transform", { id: app.layer!.id, scale_x: Number(v.x) / 100, scale_y: Number(v.y) / 100, rotate: v.rotate });
}

/** The chosen layers as commands take them, and the box around them. Says so when there is nothing in it. */
function boxed(app: App) {
  const { id, link } = app.layer!;
  const box = app.engine.extent([id, ...app.also, ...app.doc!.layers.filter((l) => l.link && l.link === link).map((l) => l.id)]);
  if (!box) app.notice(tr("This layer is empty."));
  return box && { box, layers: { id, ...(app.also.length ? { also: app.also } : {}) } };
}

async function distort(app: App): Promise<void> {
  const what = boxed(app);
  if (!what) return;
  const { x, y, w, h } = what.box;
  const corners = [[tr("Top left"), x, y], [tr("Top right"), x + w, y], [tr("Bottom right"), x + w, y + h], [tr("Bottom left"), x, y + h]] as const;
  await withPreview(app, { title: tr("Distort"), submit: tr("Apply"), note: tr("Where the corners go, from the top left of the canvas."), fields: corners.flatMap(([name, px, py], i) => [
    { key: `x${i}`, label: tr`${name}, across (px)`, value: px, min: -100000, max: 100000 }, { key: `y${i}`, label: tr`${name}, down (px)`, value: py, min: -100000, max: 100000 },
  ]) }, "layer.distort", (v) => ({ ...what.layers, corners: corners.map((_, i) => [Number(v[`x${i}`]), Number(v[`y${i}`])]) }));
}

async function bendLayer(app: App): Promise<void> {
  const what = boxed(app);
  if (!what) return;
  await withPreview(app, { title: tr("Bend"), submit: tr("Apply"), fields: [
    { key: "kind", label: tr("Shape"), value: "arc", options: Object.entries(BENDS) },
    { key: "amount", label: tr("Amount (%)"), value: 50, min: -100, max: 100 },
  ] }, "layer.warp", (v) => ({ ...what.layers, columns: BEND_PARTS, rows: BEND_PARTS, points: bend(what.box, v.kind as keyof typeof BENDS, Number(v.amount) / 100) }));
}

async function scaleContent(app: App): Promise<void> {
  const target = app.layer!.id;
  const box = app.engine.extent([target]);
  if (!box) return app.notice(tr("This layer is empty."));
  const v = await app.ask({ title: tr("Content-aware scale"), submit: tr("Scale"), note: app.doc!.selection ? tr("What is selected keeps its shape.") : tr("Plain areas change the most. Select an area first to keep its shape."), fields: [
    { key: "width", label: tr("Width (px)"), value: box.w, min: 1, max: 16384 }, { key: "height", label: tr("Height (px)"), value: box.h, min: 1, max: 16384 },
  ] });
  if (v) await app.change("layer.scale_content", { id: target, width: v.width, height: v.height });
}

export async function save(app: App): Promise<void> {
  const id = app.doc!.id;
  const name = documentName(app);
  // Changes made while the file is written are not in it, so they stay unsaved.
  const revision = app.state.documents.find((d) => d.id === id)!.revision;
  try {
    download(new Blob(await app.engine.native(), { type: "application/octet-stream" }), `${name}.webstudio`);
    app.saved.set(id, revision);
  } catch (e) {
    if (!(e instanceof EngineError && e.code === "Canceled")) app.fail(e);
  }
}

/** Joins layers. Asks first when hidden ones would be lost, which `among` are part of it. */
async function merge(app: App, command: string, params: object, among: Layer[]): Promise<void> {
  const all = app.doc!.layers;
  const inside = (l: Layer): boolean => among.includes(l) || all.some((g) => g.id === l.parent && inside(g));
  const lost = all.filter((l) => !l.visible && inside(l)).length;
  if (lost && !(await app.ask({ title: tr("Merge without the hidden layers?"), submit: tr("Merge"), fields: [], note: lost === 1 ? tr("One hidden layer will be deleted. You can undo this.") : tr`${lost} hidden layers will be deleted. You can undo this.` }))) return;
  await app.change(command, params);
}

/** What merging down joins; see `Merge.down` in the engine. */
function mergedDown(app: App): Layer[] {
  const [doc, layer] = [app.doc!, app.layer!];
  const siblings = doc.layers.filter((l) => l.parent === layer.parent);
  const below = siblings[siblings.indexOf(layer) - 1]!;
  if (baseOf(doc, layer)) return [below, layer];
  const base = baseOf(doc, below) ?? below;
  return siblings.filter((l) => l === base || l === layer || [base, layer].includes(baseOf(doc, l)!));
}

const COMBINE: Field = { key: "combine", label: tr("Combine"), value: "replace", options: [["replace", tr("New selection")], ["add", tr("Add")], ["subtract", tr("Subtract")], ["intersect", tr("Overlap")]] };

/** In degrees, and 0 for grays. */
function hueOf([r, g, b]: Color): number {
  const top = Math.max(r, g, b);
  const range = top - Math.min(r, g, b);
  if (!range) return 0;
  const sixth = top === r ? ((g - b) / range + 6) % 6 : top === g ? (b - r) / range + 2 : (r - g) / range + 4;
  return Math.round(sixth * 60);
}

async function amount(app: App, title: string, submit: string, command: string, label: string, key: string, value: number): Promise<void> {
  const v = await app.ask({ title, submit, fields: [{ key, label, value, min: 1, max: 500 }] });
  if (v) app.run(command, { [key]: v[key] });
}

/** Starts a recording, or ends it and asks what to do with it. */
async function record(app: App): Promise<void> {
  const { recorder } = app;
  if (!recorder.on) return recorder.start();
  if (!recorder.count) {
    recorder.stop();
    return app.notice(tr("The recording had no steps, so it was not kept."));
  }
  let n = 1;
  while (recorder.list.some((r) => r.name === `Recording ${n}`)) n++;
  const v = await app.ask({ title: tr("Stop recording"), submit: tr("Stop recording"), note: recorder.count === 1 ? tr("1 step was recorded.") : tr`${recorder.count} steps were recorded.`, fields: [
    { key: "name", label: tr("Name"), value: tr`Recording ${n}` },
    { key: "what", label: tr("The steps"), value: "keep", options: [["keep", tr("Keep them")], ["drop", tr("Delete them")]] },
  ] });
  if (!v || !recorder.on) return;
  const steps = recorder.stop();
  if (v.what === "keep") recorder.keep(String(v.name).slice(0, 255), steps);
}

/** Lets the person choose a recording, with more fields if needed. */
async function chosen(app: App, title: string, submit: string, more: Field[] = [], note?: string) {
  const { list, on } = app.recorder;
  if (on) return void app.notice(tr("Stop recording first."));
  if (!list.length) return void app.notice(tr("There are no recordings yet. Choose “Record steps” in the File menu under Recordings."));
  const v = await app.ask({ title, submit, note, fields: [{ key: "name", label: tr("Recording"), value: list[0]!.name, options: list.map((r) => [r.name, r.name]) }, ...more] });
  const recording = v && app.recorder.list.find((r) => r.name === v.name);
  return recording ? { v, recording } : undefined;
}

async function playFiles(app: App): Promise<void> {
  const c = await chosen(app, tr("Play a recording on files"), tr("Choose files"), [
    { key: "type", label: tr("Save as"), value: "png", options: [["png", tr("PNG")], ["jpeg", tr("JPEG")], ["webp", tr("WebP")]] },
    { key: "quality", label: tr("Quality of JPEG and WebP (%)"), value: 90, min: 1, max: 100 },
  ], tr("Your files stay as they are. The results are saved as downloads."));
  if (!c) return;
  const play = (files: File[]) => void app.recorder.playFiles(c.recording, files, { type: c.v.type as ImageType, quality: Number(c.v.quality) / 100 }, download);
  const picked = await pickFiles(filesOf(app));
  if (picked) {
    if (picked.length) play(picked);
    return;
  }
  const input = Object.assign(document.createElement("input"), { type: "file", multiple: true, accept: acceptOf(filesOf(app)) });
  input.onchange = () => play([...(input.files ?? [])]);
  input.click();
}

async function manageRecordings(app: App): Promise<void> {
  const c = await chosen(app, tr("Manage recordings"), tr("Continue"), [{ key: "what", label: tr("What to do"), value: "save", options: [["save", tr("Save as a file")], ["delete", tr("Delete")]] }]);
  if (!c) return;
  if (c.v.what === "delete") app.recorder.remove(c.recording.name);
  else download(new Blob([app.recorder.file(c.recording)], { type: "application/json" }), `${c.recording.name}.json`);
}

async function manageBrushes(app: App): Promise<void> {
  const { list } = app.brushes;
  if (!list.length) return app.notice(tr("There are no saved brushes yet. Choose “Save brush” in the Edit menu under Brushes."));
  const v = await app.ask({ title: tr("Manage brushes"), submit: tr("Continue"), fields: [
    { key: "name", label: tr("Brush"), value: "", options: [["", tr("All of them")], ...list.map((b): [string, string] => [b.name, b.name])] },
    { key: "what", label: tr("What to do"), value: "save", options: [["save", tr("Save as a file")], ["delete", tr("Delete")]] }] });
  if (!v) return;
  const chosen = list.filter((b) => !v.name || b.name === v.name);
  if (v.what === "delete") for (const b of chosen) app.brushes.remove(b.name);
  else download(new Blob([app.brushes.file(chosen)], { type: "application/json" }), `${v.name || "Brushes"}.json`);
}

async function manageStyles(app: App): Promise<void> {
  const { list } = app.styles;
  if (!list.length) return app.notice(tr("There are no saved styles yet. Choose “Save layer style” first."));
  const v = await app.ask({ title: tr("Manage saved styles"), submit: tr("Continue"), fields: [
    { key: "name", label: tr("Style"), value: "", options: [["", tr("All of them")], ...list.map((s): [string, string] => [s.name, s.name])] },
    { key: "what", label: tr("What to do"), value: "save", options: [["save", tr("Save as a file")], ["delete", tr("Delete")]] }] });
  if (!v) return;
  const chosen = list.filter((s) => !v.name || s.name === v.name);
  if (v.what === "delete") for (const s of chosen) app.styles.remove(s.name);
  else download(new Blob([app.styles.file(chosen)], { type: "application/json" }), `${v.name || "Styles"}.json`);
}

/** The chosen layers, without those inside a chosen group. */
export function roots(app: App): Layer[] {
  const { chosen, doc } = app;
  const ids = new Set(chosen.map((l) => l.id));
  const parent = (l: Layer) => doc!.layers.find((x) => x.id === l.parent);
  return chosen.filter((l) => {
    for (let p = parent(l); p; p = parent(p)) if (ids.has(p.id)) return false;
    return true;
  });
}

export async function closeDocument(app: App, id: number): Promise<void> {
  if (app.unsaved(id)) {
    const title = app.state.documents.find((d) => d.id === id)!.name;
    const v = await app.ask({ title: tr`Close “${title}” without saving?`, submit: tr("Close without saving"), fields: [], note: tr("Your changes since the last save will be lost.") });
    if (!v) return;
  }
  if (app.run("document.close", { id })) {
    app.views.delete(id);
    app.saved.delete(id);
  }
}

/** Moves the active layer one step among its siblings. */
function step(app: App, by: 1 | -1): void {
  const l = app.layer!;
  const siblings = app.doc!.layers.filter((s) => s.parent === l.parent);
  const to = siblings.indexOf(l) + by;
  if (to < 0 || to >= siblings.length) return;
  const others = siblings.filter((s) => s !== l);
  app.run("layer.arrange", { id: l.id, parent: l.parent, above: to === 0 ? 0 : others[to - 1]!.id });
}

export function sliceName(app: App): string {
  let n = 1;
  while (app.doc!.slices.some((s) => s.name === `Slice ${n}`)) n++;
  return tr`Slice ${n}`;
}

export async function changeSlice(app: App, index: number): Promise<void> {
  const s = app.doc!.slices[index];
  if (!s) return;
  const far = 2 ** 20;
  const v = await app.ask({ title: tr("Change slice"), submit: tr("Change"), fields: [
    { key: "name", label: tr("Name"), value: s.name },
    { key: "x", label: tr("From the left (px)"), value: s.x, min: -far, max: far }, { key: "y", label: tr("From the top (px)"), value: s.y, min: -far, max: far },
    { key: "width", label: tr("Width (px)"), value: s.width, min: 1, max: 30000 }, { key: "height", label: tr("Height (px)"), value: s.height, min: 1, max: 30000 },
    { key: "remove", label: tr("Remove this slice"), value: false }] });
  if (!v) return;
  const { remove, ...slice } = v;
  const { slices } = app.doc!;
  app.run("slices.set", { slices: remove ? slices.toSpliced(index, 1) : slices.with(index, slice as unknown as typeof s) });
}

export function actions(app: App): Action[] {
  const id = () => app.layer!.id;
  const run = (command: string, params: () => object = () => ({})) => () => app.run(command, params());
  const change = (command: string, params: () => object) => () => app.change(command, params());
  const brush = (color: Color) => ({ layer: id(), target: app.target, color, opacity: app.options.opacity });
  const all: Action[] = [
    { id: "find", title: tr("Find an action"), keys: "Mod+K", run: () => (app.dialog = { kind: "finder" }) },
    { id: "docs", title: tr("Open the documentation"), run: () => { location.href = asset("docs/"); } },
    { id: "open", title: tr("Open files"), asks: true, keys: "Mod+O", run: () => openPicker(app, "document") },
    { id: "place", title: tr("Add image as layer"), asks: true, needs: "document", run: () => openPicker(app, "layer") },
    { id: "new", title: tr("New document"), asks: true, keys: "Shift+N", run: () => create(app) },
    { id: "save", title: tr("Save document"), keys: "Mod+S", needs: "document", run: () => save(app) },
    { id: "export", title: tr("Export image"), asks: true, keys: "Mod+E", needs: "document", run: () => (app.dialog = { kind: "export" }) },
    { id: "close", title: tr("Close document"), needs: "document", run: () => closeDocument(app, app.doc!.id) },
    { id: "record", title: tr("Record steps"), needs: "document", on: () => app.recorder.on, run: () => record(app) },
    { id: "play", title: tr("Play a recording"), asks: true, needs: "document", run: async () => {
      const c = await chosen(app, tr("Play a recording"), tr("Play"));
      if (c) await app.recorder.play(c.recording);
    } },
    { id: "play-files", title: tr("Play a recording on files"), asks: true, run: () => playFiles(app) },
    { id: "recording-open", title: tr("Open recordings from a file"), asks: true, run: () => openPicker(app, "recording") },
    { id: "recording-manage", title: tr("Manage recordings"), asks: true, run: () => manageRecordings(app) },
    { id: "undo", title: tr("Undo"), keys: "Mod+Z", needs: "undo", run: () => (app.engine.changing ? app.cancelChange() : app.run("history.undo")) },
    { id: "redo", title: tr("Redo"), keys: "Mod+Shift+Z", needs: "redo", run: run("history.redo") },
    { id: "clear-history", title: tr("Clear undo history"), needs: "history", run: async () => {
      if (await app.ask({ title: tr("Clear undo history"), submit: tr("Clear"), note: tr("This makes room in memory. The image stays as it is, but you cannot undo earlier changes any more."), fields: [] })) app.run("history.clear");
    } },
    { id: "cut", title: tr("Cut"), keys: "Mod+X", needs: "layer", run: () => app.copy(false, true) },
    { id: "copy", title: tr("Copy"), keys: "Mod+C", needs: "layer", run: () => app.copy(false, false) },
    { id: "copy-merged", title: tr("Copy merged"), keys: "Mod+Shift+C", needs: "document", run: () => app.copy(true, false) },
    { id: "paste", title: tr("Paste"), keys: "Mod+V", run: () => app.paste() },
    { id: "paste-into", title: tr("Paste into selection"), keys: "Mod+Shift+V", needs: "selection", run: () => app.paste(true) },
    { id: "image-size", title: tr("Image size"), asks: true, needs: "document", run: () => resize(app, true) },
    { id: "canvas-size", title: tr("Canvas size"), asks: true, needs: "document", run: () => resize(app, false) },
    { id: "slice-selection", title: tr("Slice from the selection"), asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: tr("Slice from the selection"), submit: tr("Add"), fields: [{ key: "name", label: tr("Name"), value: sliceName(app) }] });
      if (v && app.run("slices.add_selection", v)) app.tool = "slice";
    } },
    { id: "slices-guides", title: tr("Slices between the guides"), needs: "document", run: () => {
      const { guides, width, height } = app.doc!;
      const along = (axis: "x" | "y", end: number) => [...new Set([0, ...guides.filter((g) => g.axis === axis && g.at > 0 && g.at < end).map((g) => g.at), end])].sort((a, b) => a - b);
      const [xs, ys] = [along("x", width), along("y", height)];
      if (xs.length + ys.length === 4) return app.notice(tr("No guide crosses the image. Drag one from a ruler, or choose “Add a guide” in the View menu."));
      const count = (xs.length - 1) * (ys.length - 1);
      if (count > 1000) return app.notice(tr`The guides would make ${count} slices, and there is room for 1000.`, "error");
      const slices = ys.slice(1).flatMap((bottom, r) => xs.slice(1).map((right, c) => ({ name: tr`Row ${r + 1}, column ${c + 1}`, x: xs[c]!, y: ys[r]!, width: right - xs[c]!, height: bottom - ys[r]! })));
      if (app.run("slices.set", { slices })) app.tool = "slice";
    } },
    { id: "slice-change", title: tr("Change or remove a slice"), asks: true, needs: "document", run: async () => {
      const { slices } = app.doc!;
      if (!slices.length) return app.notice(tr("This document has no slices. Draw one with the slice tool, or choose “Slice from the selection” in the Image menu."));
      const which = slices.length === 1 ? { which: "0" } : await app.ask({ title: tr("Change or remove a slice"), submit: tr("Continue"), fields: [{ key: "which", label: tr("Slice"), value: "0", options: slices.map((s, i): [string, string] => [String(i), s.name]) }] });
      if (which) await changeSlice(app, Number(which.which));
    } },
    { id: "slices-clear", title: tr("Remove all slices"), needs: "document", run: () => app.doc!.slices.length && app.run("slices.set", { slices: [] }) },
    { id: "crop-selection", title: tr("Crop to selection"), needs: "selection", run: () => app.run("document.crop_to_selection") && app.fit() },
    { id: "rotate-right", title: tr("Turn image to the right"), needs: "document", run: () => app.run("document.rotate", { turns: 1 }) && app.fit() },
    { id: "rotate-left", title: tr("Turn image to the left"), needs: "document", run: () => app.run("document.rotate", { turns: 3 }) && app.fit() },
    { id: "rotate-half", title: tr("Turn image upside down"), needs: "document", run: run("document.rotate", () => ({ turns: 2 })) },
    { id: "bits-8", title: tr("8 bits per channel"), needs: "document", on: () => app.doc?.bits === 8, run: run("document.set_depth", () => ({ bits: 8 })) },
    { id: "bits-16", title: tr("16 bits per channel"), needs: "document", on: () => app.doc?.bits === 16, run: run("document.set_depth", () => ({ bits: 16 })) },
    { id: "flip-image-h", title: tr("Flip image left to right"), needs: "document", run: run("document.flip", () => ({ axis: "horizontal" })) },
    { id: "flip-image-v", title: tr("Flip image top to bottom"), needs: "document", run: run("document.flip", () => ({ axis: "vertical" })) },
    { id: "flatten", title: tr("Flatten image"), needs: "layer", run: () => merge(app, "document.flatten", {}, app.doc!.layers) },
    { id: "zoom-in", title: tr("Zoom in"), keys: "+", needs: "document", run: () => app.zoom(1.25) },
    { id: "zoom-out", title: tr("Zoom out"), keys: "-", needs: "document", run: () => app.zoom(0.8) },
    { id: "zoom-fit", title: tr("Fit to window"), keys: "0", needs: "document", run: () => app.fit() },
    { id: "zoom-100", title: tr("Zoom to 100%"), keys: "1", needs: "document", run: () => app.zoomTo(1) },
    { id: "view-turn-right", title: tr("Turn the view to the right"), needs: "document", run: () => app.turn((app.view.angle ?? 0) + 15) },
    { id: "view-turn-left", title: tr("Turn the view to the left"), needs: "document", run: () => app.turn((app.view.angle ?? 0) - 15) },
    { id: "view-turn-back", title: tr("Turn the view back"), needs: "document", run: () => app.turn(0) },
    { id: "rulers", title: tr("Rulers"), keys: "Shift+R", on: () => app.aids.rulers, run: () => {
      app.aids.toggle("rulers");
      if (app.aids.rulers && app.view.angle) app.notice(tr("Rulers show again when the view is turned back."));
    } },
    { id: "guides", title: tr("Guides"), keys: "Shift+G", on: () => app.aids.guides, run: () => app.aids.toggle("guides") },
    { id: "grid", title: tr("Grid"), on: () => app.aids.grid, run: () => app.aids.toggle("grid") },
    { id: "grid-size", title: tr("Size of the grid"), asks: true, run: async () => {
      const v = await app.ask({ title: tr("Size of the grid"), submit: tr("Set"), fields: [{ key: "size", label: tr("Distance between lines"), value: app.aids.gridSize, min: 2, max: 1000 }] });
      if (!v) return;
      app.aids.setGrid(Number(v.size));
      if (!app.aids.grid) app.aids.toggle("grid");
    } },
    { id: "snap", title: tr("Snap to guides, grid and edges"), keys: "Shift+S", on: () => app.aids.snap, run: () => app.aids.toggle("snap") },
    { id: "guide-add", title: tr("Add a guide"), asks: true, needs: "document", run: async () => {
      const v = await app.ask({ title: tr("Add a guide"), submit: tr("Add"), fields: [
        { key: "axis", label: tr("Direction"), value: "x", options: [["x", tr("Down")], ["y", tr("Across")]] },
        { key: "at", label: tr("Distance from the left or top"), value: 0, min: -(2 ** 20), max: 2 ** 20 }] });
      if (v) app.aids.add({ axis: v.axis as Guide["axis"], at: Number(v.at) });
    } },
    { id: "guide-change", title: tr("Move or remove a guide"), asks: true, needs: "document", run: async () => {
      const { guides } = app.doc!;
      if (!guides.length) return app.notice(tr("This document has no guides. Drag one from a ruler, or choose “Add a guide” in the View menu."));
      const v = await app.ask({ title: tr("Move or remove a guide"), submit: tr("Continue"), fields: [
        { key: "which", label: tr("Guide"), value: "0", options: guides.map((g, i): [string, string] => [String(i), g.axis === "x" ? tr`Down at ${g.at} px` : tr`Across at ${g.at} px`]) },
        { key: "what", label: tr("What to do"), value: "move", options: [["move", tr("Move it")], ["remove", tr("Remove it")]] },
        { key: "at", label: tr("New distance from the left or top"), value: guides[0]!.at, min: -(2 ** 20), max: 2 ** 20 }] });
      if (!v) return;
      const i = Number(v.which);
      app.aids.setGuides(v.what === "remove" ? guides.toSpliced(i, 1) : guides.with(i, { ...guides[i]!, at: Number(v.at) }));
    } },
    { id: "guides-clear", title: tr("Remove all guides"), needs: "document", run: () => app.doc!.guides.length && app.aids.setGuides([]) },
    { id: "layer-add", title: tr("Add layer"), keys: "Shift+L", needs: "document", run: run("layer.add") },
    { id: "add-fill-color", title: tr("Add fill layer: Color"), needs: "document", run: run("layer.add_fill", () => ({ fill: { color: app.options.color } })) },
    { id: "add-fill-gradient", title: tr("Add fill layer: Gradient"), needs: "document", run: run("layer.add_fill", () => ({
      fill: { kind: "gradient", color: app.options.color, end: app.options.back, from: [0, 0], to: [0, app.doc!.height] },
    })) },
    { id: "add-fill-pattern", title: tr("Add fill layer: Pattern"), needs: "document", run: () => {
      const pattern = app.options.pattern || app.brushes.patterns[0]?.id;
      if (!pattern) return app.notice(tr("Make a pattern first: select an area and choose “Make a pattern from the selection”."));
      app.run("layer.add_fill", { fill: { kind: "pattern" }, pattern });
    } },
    ...Object.entries(NEW_ADJUSTMENTS).map(([title, settings]): Action => ({
      id: `add-${title.toLowerCase().replaceAll(" ", "-")}`, title: tr`Add adjustment: ${tr(title)}`, needs: "document",
      run: run("layer.add_adjustment", () => ({ settings })),
    })),
    { id: "add-lookup", title: tr("Add adjustment: Color lookup table"), asks: true, needs: "document", run: () => openPicker(app, "lookup") },
    ...([["levels", tr("Automatic levels")], ["contrast", tr("Automatic contrast")], ["color", tr("Automatic color")]] as const).map(([kind, title]): Action => ({
      id: `auto-${kind}`, title, needs: "document", run: run("layer.add_automatic", () => ({ kind })),
    })),
    { id: "match-colors", title: tr("Match colors of another layer"), asks: true, needs: "pixels", run: () => matchColors(app) },
    ...FILTERS.map((f): Action => ({ id: `filter-${f.id}`, title: f.title, needs: "layer", ...(f.fields.length ? { asks: true } : {}), run: () => filter(app, f) })),
    { id: "filter-last", title: tr("Repeat the last filter"), keys: "Mod+Shift+F", needs: "layer", run: () => {
      if (!app.lastFilter) return app.notice(tr("No filter was used yet."));
      const [command, params] = filterChange(app, app.lastFilter.id);
      return app.change(command, params(app.lastFilter.settings));
    } },
    { id: "keep-filters", title: tr("Keep new filters editable"), on: () => app.keepFilters, run: () => app.setKeepFilters(!app.keepFilters) },
    { id: "filters-apply", title: tr("Apply filters to the pixels"), needs: "filters", run: run("layer.apply_filters", () => ({ id: id() })) },
    { id: "filter-mask-add", title: tr("Add filter mask"), needs: "filters", run: run("layer.add_filter_mask", () => ({ id: id() })) },
    { id: "filter-mask-delete", title: tr("Delete filter mask"), needs: "filter-mask", run: run("layer.delete_filter_mask", () => ({ id: id() })) },
    { id: "filter-mask-edit", title: tr("Paint on filter mask or on layer"), needs: "filter-mask", run: () => app.paintOn(app.editFilterMask ? "pixels" : "filter_mask") },
    { id: "text-add", title: tr("Add text"), needs: "document", run: () => addText(app, Math.round(app.doc!.width / 10), Math.round(app.doc!.height / 10)) },
    { id: "text-shape", title: tr("Turn text into shape"), needs: "text", run: run("text.to_shape", () => ({ id: id() })) },
    { id: "text-path", title: tr("Put text on path"), needs: "layer", run: () => {
      const text = app.chosen.find((l) => l.text);
      const shape = app.chosen.find((l) => l.shape);
      if (!text || !shape) return app.notice(tr("Choose a text layer and a layer with a shape first. Ctrl+click in the Layers panel adds a layer."));
      if (app.run("text.on_path", { id: text.id, shape: shape.id })) app.choose(text.id);
    } },
    { id: "font-add", title: tr("Add a font"), asks: true, run: () => openPicker(app, "font") },
    { id: "shape-add", title: tr("Add shape by numbers"), asks: true, needs: "document", run: () => shapeExact(app) },
    { id: "shape-path", title: tr("Turn shape into path"), needs: "shape", run: run("shape.to_path", () => ({ id: id() })) },
    ...([["join", tr("Join shapes")], ["subtract", tr("Cut upper shapes out of the lowest")], ["intersect", tr("Keep where shapes overlap")], ["exclude", tr("Keep where shapes do not overlap")]] as const).map(([op, title]): Action => ({
      id: `shape-${op}`, title, needs: "layer", run: () => {
        const [first, ...also] = app.chosen.filter((l) => l.shape).map((l) => l.id);
        if (!also.length) return app.notice(tr("Choose two or more layers with shapes first. Ctrl+click or Shift+click in the Layers panel adds a layer."));
        app.run("shape.combine", { id: first, also, op: op === "join" ? "add" : op });
      },
    })),
    { id: "rasterize", title: tr("Turn shape, text or fill into pixels"), needs: "generated", run: run("layer.rasterize", () => ({ id: id() })) },
    ...(Object.keys(EFFECTS) as (keyof Style)[]).map((k): Action => ({
      id: `style-${k}`, title: tr`Layer style: ${EFFECTS[k].title}`, needs: "looks", on: () => !!app.layer?.style?.[k], run: () => toggleEffect(app, k),
    })),
    { id: "style-copy", title: tr("Copy layer style"), needs: "looks", run: () => {
      app.styles.copied = app.styles.of(app.layer!);
      app.notice(tr("The style is copied. Choose other layers, and paste it there."));
    } },
    { id: "style-paste", title: tr("Paste layer style"), needs: "layer", run: () => app.styles.copied ? void app.styles.use(app.styles.copied) : app.notice(tr("Copy the style of a layer first.")) },
    { id: "style-clear", title: tr("Remove layer style"), needs: "layer", run: () => void app.styles.use({ style: null, fill: 1 }) },
    { id: "style-save", title: tr("Save layer style"), asks: true, needs: "looks", run: async () => {
      if (!app.layer!.style) return app.notice(tr("This layer has no style to save."));
      let n = 1;
      while (app.styles.list.some((s) => s.name === `Style ${n}`)) n++;
      const v = await app.ask({ title: tr("Save style"), submit: tr("Save"), fields: [{ key: "name", label: tr("Name"), value: tr`Style ${n}` }] });
      if (v && app.layer) app.styles.save(String(v.name).slice(0, 255), app.layer);
    } },
    { id: "style-use", title: tr("Use a saved style"), asks: true, needs: "layer", run: async () => {
      const { list } = app.styles;
      if (!list.length) return app.notice(tr("There are no saved styles yet. Choose “Save layer style” first."));
      const v = await app.ask({ title: tr("Use a saved style"), submit: tr("Use"), fields: [{ key: "name", label: tr("Style"), value: list[0]!.name, options: list.map((s): [string, string] => [s.name, s.name]) }] });
      const s = v && list.find((x) => x.name === v.name);
      if (s) void app.styles.use(s);
    } },
    { id: "style-open", title: tr("Open styles from a file"), asks: true, run: () => openPicker(app, "style") },
    { id: "style-manage", title: tr("Manage saved styles"), asks: true, run: () => manageStyles(app) },
    { id: "layer-duplicate", title: tr("Duplicate layer"), keys: "Mod+J", needs: "layer", run: () => void app.each("layer.duplicate", (l) => ({ id: l.id }), "", roots(app)) },
    { id: "layer-group", title: tr("Group layers"), keys: "Mod+G", needs: "layer", run: () => {
      // The group takes the place of the topmost one.
      const top = roots(app).at(-1)!;
      const also = roots(app).slice(0, -1).map((l) => l.id);
      app.run("layer.group", { id: top.id, ...(also.length ? { also } : {}) });
    } },
    { id: "layer-clip", title: tr("Clip to layer below"), keys: "Mod+Shift+G", needs: "below", on: () => !!app.layer?.clip, run: run("layer.set", () => ({ id: id(), clip: !app.layer!.clip })) },
    { id: "merge-down", title: tr("Merge with layer below"), keys: "Mod+Shift+E", needs: "below", run: () => merge(app, "layer.merge_down", { id: id() }, mergedDown(app)) },
    { id: "merge-group", title: tr("Merge group, mask and effects"), needs: "group", run: () => merge(app, "layer.merge", { id: id() }, [app.layer!]) },
    { id: "merge-copy", title: tr("Add merged copy of everything"), needs: "layer", run: change("layer.add_merged", () => ({})) },
    { id: "selection-copy", title: tr("Copy selection to new layer"), needs: "selection", run: run("layer.copy_selection", () => ({ id: app.layer?.id ?? 0 })) },
    { id: "selection-cut", title: tr("Cut selection to new layer"), needs: "selection", run: run("layer.copy_selection", () => ({ id: app.layer?.id ?? 0, cut: true })) },
    { id: "layer-delete", title: tr("Delete layer"), keys: "Shift+Delete", needs: "layer", run: () => void app.each("layer.delete", (l) => ({ id: l.id }), "", roots(app)) },
    { id: "layer-up", title: tr("Move layer up"), keys: "Shift+ArrowUp", needs: "layer", run: () => step(app, 1) },
    { id: "layer-down", title: tr("Move layer down"), keys: "Shift+ArrowDown", needs: "layer", run: () => step(app, -1) },
    { id: "layer-out", title: tr("Move layer out of its group"), needs: "layer", run: () => {
      const g = app.doc!.layers.find((l) => l.id === app.layer!.parent);
      if (g) app.run("layer.arrange", { id: id(), parent: g.parent, above: g.id });
      else app.notice(tr("This layer is not in a group."));
    } },
    { id: "rename", title: tr("Rename layer"), asks: true, keys: "F2", needs: "layer", run: async () => {
      const target = id();
      const v = await app.ask({ title: tr("Rename layer"), submit: tr("Rename"), fields: [{ key: "name", label: tr("Name"), value: app.layer!.name }] });
      if (v) app.run("layer.set", { id: target, name: v.name });
    } },
    { id: "toggle-visible", title: tr("Show or hide layer"), needs: "layer", run: () => void app.setLayers({ visible: !app.layer!.visible }) },
    { id: "toggle-lock", title: tr("Lock or unlock layer"), needs: "layer", run: () => void app.setLayers({ locked: !app.layer!.locked }) },
    ...([["alpha", tr("Lock transparency of layer")], ["pixels", tr("Lock pixels of layer")], ["position", tr("Lock position of layer")]] as const).map(([k, title]): Action => ({
      id: `lock-${k}`, title, needs: "layer", on: () => !!app.layer?.[`lock_${k}`], run: () => void app.setLayers({ [`lock_${k}`]: !app.layer![`lock_${k}`] }),
    })),
    { id: "choose-all", title: tr("Choose all layers"), needs: "layer", run: () => (app.also = app.doc!.layers.map((l) => l.id).filter((x) => x !== id())) },
    { id: "choose-one", title: tr("Choose only the current layer"), needs: "layer", run: () => (app.also = []) },
    ...([["left", tr("Align left edges")], ["center", tr("Align centers across")], ["right", tr("Align right edges")], ["top", tr("Align top edges")], ["middle", tr("Align centers down")], ["bottom", tr("Align bottom edges")]] as const).map(([edge, title]): Action => ({
      id: `align-${edge}`, title, needs: "layer",
      // One layer has nothing to be aligned with but the selection or the canvas.
      run: () => void app.run("layer.align", { ids: roots(app).map((l) => l.id), edge, to: app.doc!.selection ? "selection" : app.also.length ? "layers" : "canvas" }),
    })),
    ...([["horizontal", tr("Even gaps across")], ["vertical", tr("Even gaps down")]] as const).map(([axis, title]): Action => ({
      id: `distribute-${axis}`, title, needs: "layer",
      run: () => roots(app).length < 3 ? app.notice(tr("Choose at least three layers first, with Ctrl and a click in the Layers panel.")) : void app.run("layer.distribute", { ids: roots(app).map((l) => l.id), axis }),
    })),
    { id: "layer-link", title: tr("Link layers, so that they move together"), needs: "layer", run: () =>
      app.also.length ? void app.run("layer.link", { ids: app.chosen.map((l) => l.id) }) : app.notice(tr("Choose at least two layers first, with Ctrl and a click in the Layers panel.")) },
    { id: "layer-unlink", title: tr("Unlink layers"), needs: "layer", run: () => void app.run("layer.unlink", { ids: app.chosen.map((l) => l.id) }) },
    { id: "layer-time", title: tr("Frame time of layer"), asks: true, needs: "layer", run: async () => {
      const v = await app.ask({ title: tr("Frame time"), submit: tr("Set"), note: tr("Layers with a time become the frames of an animation when you export a GIF file. With 0, a layer shows in all frames."), fields: [{ key: "delay", label: tr("Time (ms)"), value: app.layer!.delay || 100, min: 0, max: 655350, step: 10 }] });
      if (v) app.setLayers(v);
    } },
    { id: "layer-label", title: tr("Color label of layer"), asks: true, needs: "layer", run: async () => {
      const v = await app.ask({ title: tr("Color label"), submit: tr("Set"), fields: [{ key: "label", label: tr("Label"), value: app.layer!.label, options: LABELS.map((l): [string, string] => [l, named(l)]) }] });
      if (v) app.setLayers(v);
    } },
    { id: "version-save", title: tr("Save version of the layers"), asks: true, needs: "layer", run: async () => {
      let n = 1;
      while (app.doc!.versions.includes(`Version ${n}`)) n++;
      const v = await app.ask({ title: tr("Save version"), submit: tr("Save"), note: tr("Keeps which layers show, where they are, and how they are blended and styled. The same name replaces an earlier version."), fields: [{ key: "name", label: tr("Name"), value: tr`Version ${n}` }] });
      if (v) app.run("version.save", v);
    } },
    { id: "version-switch", title: tr("Switch to or delete a version"), asks: true, needs: "layer", run: async () => {
      const { versions } = app.doc!;
      if (!versions.length) return app.notice(tr("This document has no versions. Choose “Save version of the layers” in the Layer menu."));
      const v = await app.ask({ title: tr("Versions"), submit: tr("Continue"), fields: [
        { key: "name", label: tr("Version"), value: versions[0]!, options: versions.map((s): [string, string] => [s, s]) },
        { key: "what", label: tr("What to do"), value: "apply", options: [["apply", tr("Switch to it")], ["delete", tr("Delete it")]] }] });
      if (v) app.run(`version.${v.what}`, { name: v.name });
    } },
    { id: "transform", title: tr("Scale and rotate layer"), asks: true, keys: "Mod+T", needs: "layer", run: () => transform(app) },
    { id: "transform-handles", title: tr("Transform layer with handles"), needs: "layer", run: () => (app.tool = "transform") },
    { id: "distort", title: tr("Distort layer by numbers"), asks: true, needs: "layer", run: () => distort(app) },
    { id: "bend", title: tr("Bend layer"), asks: true, needs: "layer", run: () => bendLayer(app) },
    { id: "scale-content", title: tr("Content-aware scale"), asks: true, needs: "pixels", run: () => scaleContent(app) },
    { id: "flip-h", title: tr("Flip layer left to right"), needs: "layer", run: run("layer.transform", () => ({ id: id(), scale_x: -1, ...(app.also.length ? { also: app.also } : {}) })) },
    { id: "flip-v", title: tr("Flip layer top to bottom"), needs: "layer", run: run("layer.transform", () => ({ id: id(), scale_y: -1, ...(app.also.length ? { also: app.also } : {}) })) },
    { id: "nudge", title: tr("Move layer by an exact distance"), asks: true, needs: "layer", run: async () => {
      const target = id();
      const v = await app.ask({ title: tr("Move layer"), submit: tr("Move"), fields: [{ key: "dx", label: tr("Right (px)"), value: 0 }, { key: "dy", label: tr("Down (px)"), value: 0 }] });
      if (v) app.run("layer.move", { id: target, dx: v.dx, dy: v.dy, ...(app.also.length ? { also: app.also } : {}) });
    } },
    { id: "fill", title: tr("Fill with the current color"), keys: "Shift+F", needs: "layer", run: change("paint.fill", () => brush(app.options.color)) },
    { id: "fill-back", title: tr("Fill with the second color"), needs: "layer", run: change("paint.fill", () => brush(app.options.back)) },
    { id: "gradient", title: tr("Gradient over the layer"), asks: true, needs: "layer", run: () => gradientExact(app) },
    { id: "clone-source", title: tr("Set where to copy from"), asks: true, needs: "document", run: async () => {
      const v = await app.ask({ title: tr("Where clone and heal copy from"), submit: tr("Set"), fields: [{ key: "x", label: tr("From the left (px)"), value: app.source?.x ?? 0 }, { key: "y", label: tr("From the top (px)"), value: app.source?.y ?? 0 }] });
      if (v) app.setSource(Number(v.x), Number(v.y));
    } },
    { id: "brush-save", title: tr("Save brush"), asks: true, run: async () => {
      let n = 1;
      while (app.brushes.list.some((b) => b.name === `Brush ${n}`)) n++;
      const v = await app.ask({ title: tr("Save brush"), submit: tr("Save"), fields: [{ key: "name", label: tr("Name"), value: tr`Brush ${n}` }] });
      if (v) app.brushes.save(String(v.name).slice(0, 255));
    } },
    { id: "brush-tip", title: tr("Make a brush tip from the selection"), needs: "document", run: () => {
      try {
        app.brushes.makeTip();
        app.panels.brush = true;
      } catch (e) {
        app.fail(e);
      }
    } },
    { id: "brush-tip-delete", title: tr("Delete the brush tip in use"), run: () => app.options.tip ? app.brushes.removeTip(app.options.tip) : app.notice(tr("The brush in use has a round tip, which cannot be deleted.")) },
    { id: "pattern-make", title: tr("Make a pattern from the selection"), needs: "document", run: () => {
      try {
        app.brushes.makePattern();
        app.notice(tr("The pattern is ready. Paint with it, or choose it for the Fill tool."));
      } catch (e) {
        app.fail(e);
      }
    } },
    { id: "pattern-delete", title: tr("Delete the pattern in use"), run: () => app.options.pattern ? app.brushes.removePattern(app.options.pattern) : app.notice(tr("No pattern is chosen.")) },
    { id: "fill-pattern", title: tr("Fill with the current pattern"), needs: "pixels", run: () => {
      if (!app.options.pattern) return app.notice(tr("Choose a pattern first. To make one, select an area and choose “Make a pattern from the selection”."));
      void app.change("paint.fill", { layer: id(), effect: "pattern", pattern: app.options.pattern, opacity: app.options.opacity });
    } },
    { id: "brush-open", title: tr("Open brushes from a file"), asks: true, run: () => openPicker(app, "brush") },
    { id: "brush-manage", title: tr("Manage brushes"), asks: true, run: () => manageBrushes(app) },
    { id: "brush-reset", title: tr("Reset the brush"), run: () => void Object.assign(app.options, START) },
    { id: "shortcuts", title: tr("Change shortcuts"), asks: true, run: () => (app.dialog = { kind: "shortcuts" }) },
    ...([null, ...Object.keys(LANGUAGES)] as (Language | null)[]).map((l): Action => ({
      id: `language-${l ?? "own"}`, title: tr`Language: ${l ? LANGUAGES[l] : tr("Like the browser")}`, on: () => chosenLanguage() === l,
      run: () => chooseLanguage(l) ? app.notice(tr("The language changes when you open the editor the next time.")) : app.notice(tr("This browser does not keep settings, so the language stays as it is."), "error"),
    })),
    ...(["system", "dark", "light"] as const).map((l): Action => ({
      id: `look-${l}`, title: tr`Appearance: ${{ system: tr("Like the system"), dark: tr("Dark"), light: tr("Light") }[l]}`, on: () => app.look === l, run: () => app.setLook(l),
    })),
    { id: "typed-keys", title: tr("Shortcuts without Ctrl or Command"), on: () => app.typedKeys, run: () => app.setTypedKeys(!app.typedKeys) },
    { id: "swatch-add", title: tr("Add the main color to the swatches"), run: () => {
      app.swatches.add(app.options.color);
      app.panels.swatches = true;
    } },
    { id: "swatch-remove", title: tr("Remove a swatch"), asks: true, run: async () => {
      const { list } = app.swatches;
      const v = await app.ask({ title: tr("Remove a swatch"), submit: tr("Remove"), fields: [
        { key: "which", label: tr("Color"), value: String(Math.max(0, list.findIndex((s) => toHex(s.color) === toHex(app.options.color)))), options: list.map((s, i): [string, string] => [String(i), s.name || toHex(s.color)]) }] });
      if (v) app.swatches.remove(Number(v.which));
    } },
    { id: "swatches-save", title: tr("Save the swatches as a file"), run: () => download(new Blob([app.swatches.file()], { type: "text/plain" }), "swatches.gpl") },
    { id: "swatches-open", title: tr("Open swatches from a file"), asks: true, run: () => openPicker(app, "palette") },
    { id: "swatches-reset", title: tr("Reset the swatches"), run: () => app.swatches.reset() },
    { id: "colors-swap", title: tr("Swap colors"), keys: "X", run: () => app.setColors(app.options.back, app.options.color) },
    { id: "colors-reset", title: tr("Reset colors to black and white"), keys: "D", run: () => app.setColors([0, 0, 0], [255, 255, 255]) },
    { id: "clear", title: tr("Clear pixels"), keys: "Delete", needs: "layer", run: change("layer.clear", () => ({ id: id() })) },
    { id: "mask-add", title: tr("Add mask"), needs: "layer", run: run("mask.add", () => ({ id: id() })) },
    { id: "mask-delete", title: tr("Delete mask"), needs: "mask", run: run("mask.delete", () => ({ id: id() })) },
    { id: "mask-toggle", title: tr("Turn mask on or off"), needs: "mask", run: run("layer.set", () => ({ id: id(), mask_enabled: !app.layer!.mask_enabled })) },
    { id: "mask-edit", title: tr("Paint on mask or on layer"), needs: "mask", run: () => app.paintOn(app.editMask ? "pixels" : "mask") },
    { id: "select-all", title: tr("Select all"), keys: "Mod+A", needs: "document", run: run("select.all") },
    { id: "select-exact", title: tr("Select an area by numbers"), asks: true, needs: "document", run: () => selectExact(app) },
    { id: "select-none", title: tr("Clear selection"), keys: "Mod+D", needs: "document", run: run("select.none") },
    { id: "select-invert", title: tr("Invert selection"), keys: "Mod+I", needs: "selection", run: run("select.invert") },
    { id: "select-feather", title: tr("Feather selection"), asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: tr("Feather selection"), submit: tr("Feather"), fields: [{ key: "radius", label: tr("Radius (px)"), value: 10, min: 0.5, max: 500, step: 0.5 }] });
      if (v) app.run("select.feather", { radius: v.radius });
    } },
    { id: "select-grow", title: tr("Grow selection"), asks: true, needs: "selection", run: () => amount(app, tr("Grow selection"), tr("Grow"), "select.grow", tr("By (px)"), "radius", 5) },
    { id: "select-shrink", title: tr("Shrink selection"), asks: true, needs: "selection", run: () => amount(app, tr("Shrink selection"), tr("Shrink"), "select.shrink", tr("By (px)"), "radius", 5) },
    { id: "select-border", title: tr("Select a band along the edge"), asks: true, needs: "selection", run: () => amount(app, tr("Select a band along the edge"), tr("Select"), "select.border", tr("Width (px)"), "width", 10) },
    { id: "select-smooth", title: tr("Smooth selection"), asks: true, needs: "selection", run: () => withPreview(app, { title: tr("Smooth selection"), submit: tr("Smooth"), note: tr("Removes specks and rounds corners."),
      fields: [{ key: "radius", label: tr("Radius (px)"), value: 4, min: 1, max: 100 }] }, "select.smooth", (v) => v) },
    { id: "select-refine", title: tr("Refine edge of selection"), asks: true, needs: "selection", run: () => withPreview(app, { title: tr("Refine edge of selection"), submit: tr("Refine"), note: tr("Finds hair and other soft edges by their color. The radius has to reach over all of them."),
      fields: [{ key: "radius", label: tr("Radius (px)"), value: 12, min: 1, max: 100 }] }, "select.refine", (v) => v) },
    { id: "select-transform", title: tr("Scale and rotate selection"), asks: true, needs: "selection", run: async () => {
      await withPreview(app, { title: tr("Scale and rotate selection"), submit: tr("Apply"), fields: [
        { key: "x", label: tr("Width (%)"), value: 100, min: 1, max: 1000 }, { key: "y", label: tr("Height (%)"), value: 100, min: 1, max: 1000 },
        { key: "rotate", label: tr("Rotate (°)"), value: 0, min: -360, max: 360 }] }, "select.transform", (v) => ({ scale_x: Number(v.x) / 100, scale_y: Number(v.y) / 100, rotate: v.rotate }));
    } },
    { id: "select-move", title: tr("Move selection by an exact distance"), asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: tr("Move selection"), submit: tr("Move"), fields: [{ key: "dx", label: tr("Right (px)"), value: 0, min: -16384, max: 16384 }, { key: "dy", label: tr("Down (px)"), value: 0, min: -16384, max: 16384 }] });
      if (v) app.run("select.move", v);
    } },
    { id: "select-hue", title: tr("Select a hue"), asks: true, needs: "document", run: async () => {
      await withPreview(app, { title: tr("Select a hue"), submit: tr("Select"), note: tr("Starts with the hue of the main color. Grays are left out."), fields: [
        { key: "hue", label: tr("Hue (°)"), value: hueOf(app.options.color), min: 0, max: 360 }, { key: "width", label: tr("Range (°)"), value: 40, min: 1, max: 360 },
        { key: "softness", label: tr("Softness (°)"), value: 15, min: 0, max: 180 }, COMBINE] }, "select.hue", (v) => v);
    } },
    { id: "select-lightness", title: tr("Select by lightness"), asks: true, needs: "document", run: async () => {
      await withPreview(app, { title: tr("Select by lightness"), submit: tr("Select"), note: tr("From 0 for black to 100 for white."), fields: [
        { key: "from", label: tr("From (%)"), value: 70, min: 0, max: 100 }, { key: "to", label: tr("To (%)"), value: 100, min: 0, max: 100 },
        { key: "softness", label: tr("Softness (%)"), value: 20, min: 0, max: 100 }, COMBINE] }, "select.lightness", (v) => ({ ...v, from: Math.min(Number(v.from), Number(v.to)), to: Math.max(Number(v.from), Number(v.to)) }));
    } },
    { id: "select-subject", title: tr("Select the subject"), needs: "document", run: run("select.subject") },
    { id: "select-paint", title: tr("Paint on the selection"), needs: "document", on: () => app.target === "selection", run: () => app.paintOn(app.target === "selection" ? "pixels" : "selection") },
    { id: "select-save", title: tr("Save selection"), asks: true, needs: "selection", run: async () => {
      let n = 1;
      while (app.doc!.saved.includes(`Selection ${n}`)) n++;
      const v = await app.ask({ title: tr("Save selection"), submit: tr("Save"), note: tr("The document keeps it. The same name replaces an earlier one."), fields: [{ key: "name", label: tr("Name"), value: tr`Selection ${n}` }] });
      if (v) app.run("select.save", v);
    } },
    { id: "select-load", title: tr("Load or delete a saved selection"), asks: true, needs: "document", run: async () => {
      const { saved } = app.doc!;
      if (!saved.length) return app.notice(tr("This document has no saved selections. Choose “Save selection” in the Select menu."));
      const v = await app.ask({ title: tr("Saved selections"), submit: tr("Continue"), fields: [
        { key: "name", label: tr("Selection"), value: saved[0]!, options: saved.map((s): [string, string] => [s, s]) },
        { key: "what", label: tr("What to do"), value: "replace", options: [...COMBINE.options!, ["delete", tr("Delete it")]] }] });
      if (!v) return;
      if (v.what === "delete") app.run("select.delete_saved", { name: v.name });
      else app.run("select.load", { name: v.name, combine: v.what });
    } },
    { id: "select-layer", title: tr("Select the shape of the layer"), needs: "pixels", run: run("select.from_layer", () => ({ id: id() })) },
    { id: "select-mask", title: tr("Select what the mask shows"), needs: "mask", run: run("select.from_layer", () => ({ id: id(), from: "mask" })) },
    ...(["navigator", "info", "history", "color", "swatches", "brush", "histogram", "properties", "layers"] as const).map((p): Action => ({
      id: `panel-${p}`, title: tr`${named(p)} panel`, needs: "document",
      on: () => app.panels[p], run: () => (app.panels[p] = !app.panels[p]),
    })),
    ...toolsOf(app).map((t): Action => ({ id: `tool-${t.name}`, title: tr`Tool: ${t.label}`, ...(t.key ? { keys: t.key.toUpperCase() } : {}), run: () => (app.tool = t.name) })),
  ];
  const kept = ofProduct(app, menusOf(app.kind), all);
  // The keys are looked up each time, because a person can change them.
  for (const a of kept) {
    const { keys } = a;
    if (!app.shortcuts) continue; // without an application, as in tests
    if (keys) app.shortcuts.start(a.id, keys);
    Object.defineProperty(a, "keys", { get: () => app.shortcuts.of(a.id) });
  }
  return kept;
}
