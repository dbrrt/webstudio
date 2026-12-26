/** Everything a person can do, for the action finder, buttons and keyboard shortcuts. */
import type { App, Field, Question, Values } from "./app.svelte.ts";
import { START } from "./brushes.svelte.ts";
import { bend, BENDS, BEND_PARTS } from "./handles.ts";
import { addText, newShape, TOOLS } from "./tools.ts";
import { fromHex, toHex, type Color } from "./color.ts";
import type { ImageType } from "./images.ts";
import { LABELS, baseOf, EngineError, type Guide, type Kept, type Layer, type Settings, type Shape, type Style } from "./engine.ts";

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
  return keys.replace("Mod", MAC ? "⌘" : "Ctrl").replace("Shift", MAC ? "⇧" : "Shift").replaceAll("+", MAC ? "" : "+");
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
  { id: "gaussian_blur", title: "Gaussian blur", fields: [{ key: "radius", label: "Radius (px)", value: 4, min: 0.1, max: 250, step: 0.1 }] },
  { id: "motion_blur", title: "Motion blur", fields: [
    { key: "distance", label: "Distance (px)", value: 20, min: 1, max: 250 }, { key: "angle", label: "Angle (°)", value: 0, min: -360, max: 360 }] },
  { id: "box_blur", title: "Box blur", fields: [{ key: "radius", label: "Radius (px)", value: 4, min: 1, max: 250 }] },
  { id: "surface_blur", title: "Surface blur", fields: [
    { key: "radius", label: "Radius (px)", value: 5, min: 1, max: 50 }, { key: "threshold", label: "Keep edges stronger than", value: 40, min: 1, max: 255 }] },
  { id: "radial_blur", title: "Radial blur", fields: [
    { key: "way", label: "Direction", value: "spin", options: [["spin", "Turning"], ["zoom", "Outward"]] }, { key: "amount", label: "Amount", value: 20, min: 0, max: 100 },
    { key: "x", label: "Center from the left (%)", value: 50, min: 0, max: 100 }, { key: "y", label: "Center from the top (%)", value: 50, min: 0, max: 100 }] },
  { id: "lens_blur", title: "Lens blur", fields: [
    { key: "radius", label: "Radius (px)", value: 8, min: 1, max: 100 }, { key: "glow", label: "Bright spots (%)", value: 40, min: 0, max: 100 }] },
  { id: "sharpen", title: "Sharpen", fields: [
    { key: "preset", label: "Made for", value: "", options: [["", "The values below"], ...Object.keys(SHARPEN).map((k): [string, string] => [k, k])] },
    { key: "amount", label: "Amount (%)", value: 80, min: 0, max: 500 }, { key: "radius", label: "Radius (px)", value: 1.5, min: 0.1, max: 250, step: 0.1 },
    { key: "threshold", label: "Ignore differences below", value: 0, min: 0, max: 255 }] },
  { id: "smart_sharpen", title: "Smart sharpen", fields: [
    { key: "amount", label: "Amount (%)", value: 150, min: 0, max: 500 }, { key: "radius", label: "Radius (px)", value: 1.5, min: 0.1, max: 250, step: 0.1 },
    { key: "halo", label: "Largest halo", value: 4, min: 0, max: 255 }] },
  { id: "high_pass", title: "High pass", fields: [{ key: "radius", label: "Radius (px)", value: 10, min: 0.1, max: 250, step: 0.1 }] },
  { id: "kernel", title: "Own kernel", fields: [
    { key: "weights", label: "5 rows of 5 weights", value: "0 0 0 0 0, 0 0 -1 0 0, 0 -1 5 -1 0, 0 0 -1 0 0, 0 0 0 0 0" },
    { key: "divisor", label: "Divide by", value: 1, min: 0.001, max: 100000, step: 0.001 }, { key: "add", label: "Then add", value: 0, min: -255, max: 255 }] },
  { id: "reduce_noise", title: "Reduce noise", fields: [
    { key: "strength", label: "Lightness (%)", value: 40, min: 0, max: 100 }, { key: "color", label: "Color (%)", value: 60, min: 0, max: 100 }] },
  { id: "noise", title: "Add noise", fields: [{ key: "amount", label: "Amount (%)", value: 10, min: 0, max: 100 }, { key: "gray", label: "Same for all colors", value: true }] },
  { id: "median", title: "Reduce specks", fields: [{ key: "radius", label: "Radius (px)", value: 2, min: 1, max: 20 }] },
  { id: "pixelate", title: "Pixelate", fields: [{ key: "size", label: "Block size (px)", value: 12, min: 2, max: 1000 }] },
  { id: "shadows_highlights", title: "Shadows and highlights", fields: [
    { key: "shadows", label: "Brighten shadows (%)", value: 35, min: 0, max: 100 }, { key: "highlights", label: "Darken highlights (%)", value: 0, min: 0, max: 100 },
    { key: "radius", label: "Radius (px)", value: 30, min: 0.1, max: 250, step: 0.1 }] },
  { id: "find_edges", title: "Find edges", fields: [] },
  { id: "drawn_edges", title: "Drawn edges", fields: [{ key: "radius", label: "Radius (px)", value: 2, min: 1, max: 20 }, { key: "strength", label: "Darkness of lines (%)", value: 60, min: 0, max: 100 }] },
  { id: "oil", title: "Oil paint", fields: [{ key: "radius", label: "Radius (px)", value: 4, min: 1, max: 20 }, { key: "levels", label: "Tones", value: 24, min: 2, max: 64 }] },
  { id: "halftone", title: "Halftone", fields: [
    { key: "size", label: "Distance of dots (px)", value: 8, min: 3, max: 200 }, { key: "angle", label: "Angle (°)", value: 45, min: -360, max: 360 }, { key: "color", label: "In color", value: false }] },
  { id: "dither", title: "Dither", fields: [
    { key: "levels", label: "Levels per color", value: 2, min: 2, max: 64 }, { key: "way", label: "Arrangement", value: "pattern", options: [["pattern", "Pattern"], ["noise", "Random"]] }] },
  { id: "texture", title: "Clouds and noise", fields: [
    { key: "kind", label: "Kind", value: "clouds", options: [["clouds", "Clouds"], ["ridges", "Ridges"], ["grain", "Grain"]] },
    { key: "size", label: "Size (px)", value: 150, min: 1, max: 4000 }, { key: "detail", label: "Detail", value: 6, min: 1, max: 8 },
    { key: "from", label: "First color", value: "#000000", color: true }, { key: "to", label: "Second color", value: "#ffffff", color: true }] },
  { id: "twirl", title: "Twirl", fields: [{ key: "angle", label: "Angle (°)", value: 90, min: -1080, max: 1080 }, { key: "radius", label: "Radius (%)", value: 100, min: 1, max: 200 }] },
  { id: "pinch", title: "Pinch", fields: [{ key: "amount", label: "Amount, below 0 outward (%)", value: 50, min: -100, max: 100 }] },
  { id: "spherize", title: "Spherize", fields: [{ key: "amount", label: "Amount, below 0 hollow (%)", value: 100, min: -100, max: 100 }] },
  { id: "wave", title: "Waves", fields: [
    { key: "height", label: "Height (px)", value: 10, min: 0, max: 500 }, { key: "length", label: "Length (px)", value: 80, min: 2, max: 5000 },
    { key: "angle", label: "Direction (°)", value: 0, min: -360, max: 360 }, { key: "phase", label: "Start (°)", value: 0, min: -360, max: 360 }] },
  { id: "ripple", title: "Ripples", fields: [{ key: "height", label: "Height (px)", value: 8, min: 0, max: 500 }, { key: "length", label: "Length (px)", value: 40, min: 2, max: 5000 }] },
  { id: "polar", title: "Polar coordinates", fields: [{ key: "way", label: "Direction", value: "wrap", options: [["wrap", "Bend into a circle"], ["unwrap", "Unroll a circle"]] }] },
  { id: "lens", title: "Lens correction", fields: [
    { key: "bend", label: "Bend lines (%)", value: 0, min: -100, max: 100 }, { key: "vignette", label: "Darken corners (%)", value: 0, min: -100, max: 100 }] },
  { id: "offset", title: "Offset", fields: [
    { key: "x", label: "Right (px)", value: 100, min: -16384, max: 16384 }, { key: "y", label: "Down (px)", value: 0, min: -16384, max: 16384 }] },
  { id: "emboss", title: "Emboss", fields: [
    { key: "angle", label: "Light from (°)", value: 135, min: -360, max: 360 }, { key: "height", label: "Height (px)", value: 2, min: 1, max: 20 },
    { key: "amount", label: "Amount (%)", value: 100, min: 0, max: 500 }] },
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
    const v = await withPreview(app, { title: f.title, submit: "Apply", fields: f.fields }, command, (now) => params({ ...settings(now), ...extra }));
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
  await withPreview(app, { title: f.title, submit: "Change", fields: formValues(f.fields, old) }, "layer.set_filters",
    (v) => ({ id: layer.id, filters: layer.filters.with(at, { ...layer.filters[at]!, filter: { [f.id]: { ...settings(v), ...seed } } }) }));
}

export function openPicker(app: App, place: "document" | "layer" | "font" | "recording" | "brush" | "style" | "lookup" | "palette"): void {
  const input = Object.assign(document.createElement("input"), { type: "file", multiple: true, accept: place === "font" ? ".ttf,.otf" : place === "recording" || place === "brush" || place === "style" ? ".json" : place === "lookup" ? ".cube" : place === "palette" ? ".gpl" : "image/png,image/jpeg,image/webp,image/avif,image/gif,.tif,.tiff,.psd,.psb,.svg,.webstudio,.cube" });
  input.onchange = () => void app.openFiles(input.files ?? [], place === "layer" ? "layer" : "document");
  input.click();
}

export const documentName = (app: App) => app.state.documents.find((d) => d.id === app.doc?.id)?.name ?? "Untitled";

async function create(app: App): Promise<void> {
  const v = await app.ask({ title: "New document", submit: "Create", fields: [
    { key: "name", label: "Name", value: "Untitled" },
    { key: "width", label: "Width (px)", value: 1600, min: 1, max: 16384 },
    { key: "height", label: "Height (px)", value: 1200, min: 1, max: 16384 },
    { key: "background", label: "Background", value: "white", options: [["white", "White"], ["color", "Current color"], ["none", "Transparent"]] },
  ] });
  if (!v) return;
  const background = v.background === "white" ? [255, 255, 255] : v.background === "color" ? app.options.color : null;
  app.run("document.create", { name: v.name, width: v.width, height: v.height, background });
}

async function resize(app: App, image: boolean): Promise<void> {
  const d = app.doc!;
  const v = await app.ask({ title: image ? "Image size" : "Canvas size", submit: "Resize", fields: [
    { key: "width", label: "Width (px)", value: d.width, min: 1, max: 16384 },
    { key: "height", label: "Height (px)", value: d.height, min: 1, max: 16384 },
    ...(image ? [{ key: "keep", label: "Keep proportions, using the width", value: true }] : []),
  ] });
  if (!v) return;
  const height = v.keep ? Math.max(1, Math.round((Number(v.width) * d.height) / d.width)) : v.height;
  if (app.run(image ? "document.resize_image" : "document.resize_canvas", { width: v.width, height })) app.fit();
}

/** What a layer effect looks like when it is turned on. */
export const EFFECTS: Record<keyof Style, { title: string; start: Required<Style>[keyof Style] }> = {
  shadow: { title: "Shadow", start: { color: [0, 0, 0], opacity: 0.6, angle: 120, distance: 8, size: 12 } },
  glow: { title: "Glow", start: { color: [255, 240, 170], opacity: 0.8, size: 20 } },
  stroke: { title: "Outline", start: { color: [0, 0, 0], opacity: 1, width: 3 } },
  inner_shadow: { title: "Inner shadow", start: { color: [0, 0, 0], opacity: 0.6, angle: 120, distance: 5, size: 8 } },
  inner_glow: { title: "Inner glow", start: { color: [255, 240, 170], opacity: 0.8, size: 12 } },
  bevel: { title: "Bevel", start: { size: 8, soft: 2, strength: 1, angle: 120, light: [255, 255, 255], light_opacity: 0.75, shade: [0, 0, 0], shade_opacity: 0.75 } },
  overlay: { title: "Color overlay", start: { color: [200, 60, 40], opacity: 1 } },
  gradient: { title: "Gradient overlay", start: { color: [0, 0, 0], end: [255, 255, 255], opacity: 1, end_opacity: 1, angle: 90, radial: false } },
  pattern: { title: "Pattern overlay", start: { id: 0, opacity: 1 } },
};

export function toggleEffect(app: App, kind: keyof Style): void {
  const l = app.layer!;
  let { start } = EFFECTS[kind];
  if (kind === "pattern" && !l.style?.pattern) {
    const id = app.options.pattern || app.brushes.patterns[0]?.id;
    if (!id) return app.notice("Make a pattern first: select an area and choose “Make a pattern from the selection”.");
    start = { id, opacity: 1 };
  }
  const style: Style = { ...l.style, [kind]: l.style?.[kind] ? null : start };
  app.panels.properties = true;
  void app.change("layer.set_style", { id: l.id, style: Object.values(style).some(Boolean) ? style : null });
}

async function matchColors(app: App): Promise<void> {
  const id = app.layer!.id;
  const others = app.doc!.layers.filter((l) => l.kind === "pixel" && l.id !== id);
  if (!others.length) return app.notice("There is no other layer to take colors from.");
  const v = await app.ask({ title: "Match colors", submit: "Match", fields: [
    { key: "from", label: "Take colors from", value: String(others[0]!.id), options: others.map((l) => [String(l.id), l.name]) }] });
  if (v) app.run("layer.match_colors", { id, from: Number(v.from) });
}

/** The pointer is not needed to draw a shape. */
async function shapeExact(app: App): Promise<void> {
  const d = app.doc!;
  const o = app.options;
  const v = await app.ask({ title: "Add shape by numbers", submit: "Add", fields: [
    { key: "kind", label: "Shape", value: "rectangle", options: [["rectangle", "Box"], ["ellipse", "Oval"], ["line", "Line"], ["polygon", "Polygon"], ["star", "Star"], ["arrow", "Arrow"]] },
    { key: "sides", label: "Corners of a polygon, or tips of a star", value: o.sides, min: 3, max: 200 },
    { key: "x", label: "Left (px)", value: Math.round(d.width / 4), min: -16384, max: 16384 },
    { key: "y", label: "Top (px)", value: Math.round(d.height / 4), min: -16384, max: 16384 },
    { key: "width", label: "Width (px)", value: Math.round(d.width / 2), min: 0, max: 16384 },
    { key: "height", label: "Height (px)", value: Math.round(d.height / 2), min: 0, max: 16384 },
    { key: "fill", label: "Fill with the main color", value: o.filled || !o.outlined },
    { key: "stroke", label: "Outline with the second color", value: o.outlined },
  ] });
  if (!v) return;
  const line = v.kind === "line" || v.kind === "arrow";
  if (line ? !v.width && !v.height : !v.width || !v.height) return app.notice("A shape needs a width and a height. Nothing was added.", "error");
  const shape = newShape(app, v.kind as Shape["kind"], Number(v.width), Number(v.height));
  shape.sides = Number(v.sides);
  if (!line) Object.assign(shape, { fill: v.fill ? o.color : null, stroke: v.stroke ? o.back : null });
  app.run("layer.add_shape", { x: v.x, y: v.y, shape });
}

async function gradientExact(app: App): Promise<void> {
  const { width: w, height: h } = app.doc!;
  const layer = app.layer!.id;
  const target = app.target;
  await withPreview(app, { title: "Gradient over the layer", submit: "Apply", fields: [
    { key: "way", label: "Direction", value: "down", options: [["down", "Top to bottom"], ["up", "Bottom to top"], ["right", "Left to right"], ["left", "Right to left"], ["out", "From the middle outward"]] },
    { key: "from", label: "First color", value: toHex(app.options.color), color: true },
    { key: "to", label: "Last color", value: toHex(app.options.back), color: true },
    { key: "fade", label: "End transparent", value: false },
  ] }, "paint.gradient", (v) => {
    const [from, to] = { down: [[0, 0], [0, h]], up: [[0, h], [0, 0]], right: [[0, 0], [w, 0]], left: [[w, 0], [0, 0]], out: [[w / 2, h / 2], [w, h / 2]] }[v.way as "down"] as number[][];
    return { brush: { layer, target, color: fromHex(String(v.from)) }, kind: v.way === "out" ? "radial" : "linear", from, to, end: fromHex(String(v.to)), end_opacity: v.fade ? 0 : 1 };
  });
}

/** The pointer is not needed to select an area. */
async function selectExact(app: App): Promise<void> {
  const d = app.doc!;
  const v = await app.ask({ title: "Select an area by numbers", submit: "Select", fields: [
    { key: "shape", label: "Shape", value: "rectangle", options: [["rectangle", "Box"], ["ellipse", "Oval"]] },
    { key: "x", label: "Left (px)", value: 0, min: -16384, max: 16384 },
    { key: "y", label: "Top (px)", value: 0, min: -16384, max: 16384 },
    { key: "width", label: "Width (px)", value: d.width, min: 1, max: 32768 },
    { key: "height", label: "Height (px)", value: d.height, min: 1, max: 32768 },
  ] });
  if (v) app.run(`select.${v.shape}`, { x: v.x, y: v.y, width: v.width, height: v.height });
}

async function transform(app: App): Promise<void> {
  const v = await app.ask({ title: "Scale and rotate", submit: "Apply", fields: [
    { key: "x", label: "Width (%)", value: 100, min: 0.1, max: 10000, step: 0.1 },
    { key: "y", label: "Height (%)", value: 100, min: 0.1, max: 10000, step: 0.1 },
    { key: "rotate", label: "Rotate clockwise (°)", value: 0, min: -360, max: 360, step: 0.1 },
  ] });
  if (v) app.run("layer.transform", { id: app.layer!.id, scale_x: Number(v.x) / 100, scale_y: Number(v.y) / 100, rotate: v.rotate });
}

/** The chosen layers as commands take them, and the box around them. Says so when there is nothing in it. */
function boxed(app: App) {
  const { id, link } = app.layer!;
  const box = app.engine.extent([id, ...app.also, ...app.doc!.layers.filter((l) => l.link && l.link === link).map((l) => l.id)]);
  if (!box) app.notice("This layer is empty.");
  return box && { box, layers: { id, ...(app.also.length ? { also: app.also } : {}) } };
}

async function distort(app: App): Promise<void> {
  const what = boxed(app);
  if (!what) return;
  const { x, y, w, h } = what.box;
  const corners = [["Top left", x, y], ["Top right", x + w, y], ["Bottom right", x + w, y + h], ["Bottom left", x, y + h]] as const;
  await withPreview(app, { title: "Distort", submit: "Apply", note: "Where the corners go, from the top left of the canvas.", fields: corners.flatMap(([name, px, py], i) => [
    { key: `x${i}`, label: `${name}, across (px)`, value: px, min: -100000, max: 100000 }, { key: `y${i}`, label: `${name}, down (px)`, value: py, min: -100000, max: 100000 },
  ]) }, "layer.distort", (v) => ({ ...what.layers, corners: corners.map((_, i) => [Number(v[`x${i}`]), Number(v[`y${i}`])]) }));
}

async function bendLayer(app: App): Promise<void> {
  const what = boxed(app);
  if (!what) return;
  await withPreview(app, { title: "Bend", submit: "Apply", fields: [
    { key: "kind", label: "Shape", value: "arc", options: Object.entries(BENDS) },
    { key: "amount", label: "Amount (%)", value: 50, min: -100, max: 100 },
  ] }, "layer.warp", (v) => ({ ...what.layers, columns: BEND_PARTS, rows: BEND_PARTS, points: bend(what.box, v.kind as keyof typeof BENDS, Number(v.amount) / 100) }));
}

async function scaleContent(app: App): Promise<void> {
  const target = app.layer!.id;
  const box = app.engine.extent([target]);
  if (!box) return app.notice("This layer is empty.");
  const v = await app.ask({ title: "Content-aware scale", submit: "Scale", note: app.doc!.selection ? "What is selected keeps its shape." : "Plain areas change the most. Select an area first to keep its shape.", fields: [
    { key: "width", label: "Width (px)", value: box.w, min: 1, max: 16384 }, { key: "height", label: "Height (px)", value: box.h, min: 1, max: 16384 },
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
  if (lost && !(await app.ask({ title: "Merge without the hidden layers?", submit: "Merge", fields: [], note: `${lost === 1 ? "One hidden layer" : `${lost} hidden layers`} will be deleted. You can undo this.` }))) return;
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

const COMBINE: Field = { key: "combine", label: "Combine", value: "replace", options: [["replace", "New selection"], ["add", "Add"], ["subtract", "Subtract"], ["intersect", "Overlap"]] };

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
    return app.notice("The recording had no steps, so it was not kept.");
  }
  let n = 1;
  while (recorder.list.some((r) => r.name === `Recording ${n}`)) n++;
  const v = await app.ask({ title: "Stop recording", submit: "Stop recording", note: `${recorder.count} ${recorder.count === 1 ? "step was" : "steps were"} recorded.`, fields: [
    { key: "name", label: "Name", value: `Recording ${n}` },
    { key: "what", label: "The steps", value: "keep", options: [["keep", "Keep them"], ["drop", "Delete them"]] },
  ] });
  if (!v || !recorder.on) return;
  const steps = recorder.stop();
  if (v.what === "keep") recorder.keep(String(v.name).slice(0, 255), steps);
}

/** Lets the person choose a recording, with more fields if needed. */
async function chosen(app: App, title: string, submit: string, more: Field[] = [], note?: string) {
  const { list, on } = app.recorder;
  if (on) return void app.notice("Stop recording first.");
  if (!list.length) return void app.notice("There are no recordings yet. Choose “Record steps” in the File menu under Recordings.");
  const v = await app.ask({ title, submit, note, fields: [{ key: "name", label: "Recording", value: list[0]!.name, options: list.map((r) => [r.name, r.name]) }, ...more] });
  const recording = v && app.recorder.list.find((r) => r.name === v.name);
  return recording ? { v, recording } : undefined;
}

async function playFiles(app: App): Promise<void> {
  const c = await chosen(app, "Play a recording on files", "Choose files", [
    { key: "type", label: "Save as", value: "png", options: [["png", "PNG"], ["jpeg", "JPEG"], ["webp", "WebP"]] },
    { key: "quality", label: "Quality of JPEG and WebP (%)", value: 90, min: 1, max: 100 },
  ], "Your files stay as they are. The results are saved as downloads.");
  if (!c) return;
  const input = Object.assign(document.createElement("input"), { type: "file", multiple: true, accept: "image/png,image/jpeg,image/webp,image/avif,image/gif,.tif,.tiff,.psd,.psb,.svg,.webstudio" });
  input.onchange = () => void app.recorder.playFiles(c.recording, [...(input.files ?? [])], { type: c.v.type as ImageType, quality: Number(c.v.quality) / 100 }, download);
  input.click();
}

async function manageRecordings(app: App): Promise<void> {
  const c = await chosen(app, "Manage recordings", "Continue", [{ key: "what", label: "What to do", value: "save", options: [["save", "Save as a file"], ["delete", "Delete"]] }]);
  if (!c) return;
  if (c.v.what === "delete") app.recorder.remove(c.recording.name);
  else download(new Blob([app.recorder.file(c.recording)], { type: "application/json" }), `${c.recording.name}.json`);
}

async function manageBrushes(app: App): Promise<void> {
  const { list } = app.brushes;
  if (!list.length) return app.notice("There are no saved brushes yet. Choose “Save brush” in the Edit menu under Brushes.");
  const v = await app.ask({ title: "Manage brushes", submit: "Continue", fields: [
    { key: "name", label: "Brush", value: "", options: [["", "All of them"], ...list.map((b): [string, string] => [b.name, b.name])] },
    { key: "what", label: "What to do", value: "save", options: [["save", "Save as a file"], ["delete", "Delete"]] }] });
  if (!v) return;
  const chosen = list.filter((b) => !v.name || b.name === v.name);
  if (v.what === "delete") for (const b of chosen) app.brushes.remove(b.name);
  else download(new Blob([app.brushes.file(chosen)], { type: "application/json" }), `${v.name || "Brushes"}.json`);
}

async function manageStyles(app: App): Promise<void> {
  const { list } = app.styles;
  if (!list.length) return app.notice("There are no saved styles yet. Choose “Save layer style” first.");
  const v = await app.ask({ title: "Manage saved styles", submit: "Continue", fields: [
    { key: "name", label: "Style", value: "", options: [["", "All of them"], ...list.map((s): [string, string] => [s.name, s.name])] },
    { key: "what", label: "What to do", value: "save", options: [["save", "Save as a file"], ["delete", "Delete"]] }] });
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
    const v = await app.ask({ title: `Close “${title}” without saving?`, submit: "Close without saving", fields: [], note: "Your changes since the last save will be lost." });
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
  return `Slice ${n}`;
}

export async function changeSlice(app: App, index: number): Promise<void> {
  const s = app.doc!.slices[index];
  if (!s) return;
  const far = 2 ** 20;
  const v = await app.ask({ title: "Change slice", submit: "Change", fields: [
    { key: "name", label: "Name", value: s.name },
    { key: "x", label: "From the left (px)", value: s.x, min: -far, max: far }, { key: "y", label: "From the top (px)", value: s.y, min: -far, max: far },
    { key: "width", label: "Width (px)", value: s.width, min: 1, max: 30000 }, { key: "height", label: "Height (px)", value: s.height, min: 1, max: 30000 },
    { key: "remove", label: "Remove this slice", value: false }] });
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
    { id: "find", title: "Find an action", keys: "Mod+K", run: () => (app.dialog = { kind: "finder" }) },
    { id: "open", title: "Open files", asks: true, keys: "Mod+O", run: () => openPicker(app, "document") },
    { id: "place", title: "Add image as layer", asks: true, needs: "document", run: () => openPicker(app, "layer") },
    { id: "new", title: "New document", asks: true, keys: "Shift+N", run: () => create(app) },
    { id: "save", title: "Save document", keys: "Mod+S", needs: "document", run: () => save(app) },
    { id: "export", title: "Export image", asks: true, keys: "Mod+E", needs: "document", run: () => (app.dialog = { kind: "export" }) },
    { id: "close", title: "Close document", needs: "document", run: () => closeDocument(app, app.doc!.id) },
    { id: "record", title: "Record steps", needs: "document", on: () => app.recorder.on, run: () => record(app) },
    { id: "play", title: "Play a recording", asks: true, needs: "document", run: async () => {
      const c = await chosen(app, "Play a recording", "Play");
      if (c) await app.recorder.play(c.recording);
    } },
    { id: "play-files", title: "Play a recording on files", asks: true, run: () => playFiles(app) },
    { id: "recording-open", title: "Open recordings from a file", asks: true, run: () => openPicker(app, "recording") },
    { id: "recording-manage", title: "Manage recordings", asks: true, run: () => manageRecordings(app) },
    { id: "undo", title: "Undo", keys: "Mod+Z", needs: "undo", run: () => (app.engine.changing ? app.cancelChange() : app.run("history.undo")) },
    { id: "redo", title: "Redo", keys: "Mod+Shift+Z", needs: "redo", run: run("history.redo") },
    { id: "clear-history", title: "Clear undo history", needs: "history", run: async () => {
      if (await app.ask({ title: "Clear undo history", submit: "Clear", note: "This makes room in memory. The image stays as it is, but you cannot undo earlier changes any more.", fields: [] })) app.run("history.clear");
    } },
    { id: "image-size", title: "Image size", asks: true, needs: "document", run: () => resize(app, true) },
    { id: "canvas-size", title: "Canvas size", asks: true, needs: "document", run: () => resize(app, false) },
    { id: "slice-selection", title: "Slice from the selection", asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: "Slice from the selection", submit: "Add", fields: [{ key: "name", label: "Name", value: sliceName(app) }] });
      if (v && app.run("slices.add_selection", v)) app.tool = "slice";
    } },
    { id: "slices-guides", title: "Slices between the guides", needs: "document", run: () => {
      const { guides, width, height } = app.doc!;
      const along = (axis: "x" | "y", end: number) => [...new Set([0, ...guides.filter((g) => g.axis === axis && g.at > 0 && g.at < end).map((g) => g.at), end])].sort((a, b) => a - b);
      const [xs, ys] = [along("x", width), along("y", height)];
      if (xs.length + ys.length === 4) return app.notice("No guide crosses the image. Drag one from a ruler, or choose “Add a guide” in the View menu.");
      const count = (xs.length - 1) * (ys.length - 1);
      if (count > 1000) return app.notice(`The guides would make ${count} slices, and there is room for 1000.`, "error");
      const slices = ys.slice(1).flatMap((bottom, r) => xs.slice(1).map((right, c) => ({ name: `Row ${r + 1}, column ${c + 1}`, x: xs[c]!, y: ys[r]!, width: right - xs[c]!, height: bottom - ys[r]! })));
      if (app.run("slices.set", { slices })) app.tool = "slice";
    } },
    { id: "slice-change", title: "Change or remove a slice", asks: true, needs: "document", run: async () => {
      const { slices } = app.doc!;
      if (!slices.length) return app.notice("This document has no slices. Draw one with the slice tool, or choose “Slice from the selection” in the Image menu.");
      const which = slices.length === 1 ? { which: "0" } : await app.ask({ title: "Change or remove a slice", submit: "Continue", fields: [{ key: "which", label: "Slice", value: "0", options: slices.map((s, i): [string, string] => [String(i), s.name]) }] });
      if (which) await changeSlice(app, Number(which.which));
    } },
    { id: "slices-clear", title: "Remove all slices", needs: "document", run: () => app.doc!.slices.length && app.run("slices.set", { slices: [] }) },
    { id: "crop-selection", title: "Crop to selection", needs: "selection", run: () => app.run("document.crop_to_selection") && app.fit() },
    { id: "rotate-right", title: "Turn image to the right", needs: "document", run: () => app.run("document.rotate", { turns: 1 }) && app.fit() },
    { id: "rotate-left", title: "Turn image to the left", needs: "document", run: () => app.run("document.rotate", { turns: 3 }) && app.fit() },
    { id: "rotate-half", title: "Turn image upside down", needs: "document", run: run("document.rotate", () => ({ turns: 2 })) },
    { id: "bits-8", title: "8 bits per channel", needs: "document", on: () => app.doc?.bits === 8, run: run("document.set_depth", () => ({ bits: 8 })) },
    { id: "bits-16", title: "16 bits per channel", needs: "document", on: () => app.doc?.bits === 16, run: run("document.set_depth", () => ({ bits: 16 })) },
    { id: "flip-image-h", title: "Flip image left to right", needs: "document", run: run("document.flip", () => ({ axis: "horizontal" })) },
    { id: "flip-image-v", title: "Flip image top to bottom", needs: "document", run: run("document.flip", () => ({ axis: "vertical" })) },
    { id: "flatten", title: "Flatten image", needs: "layer", run: () => merge(app, "document.flatten", {}, app.doc!.layers) },
    { id: "zoom-in", title: "Zoom in", keys: "+", needs: "document", run: () => app.zoom(1.25) },
    { id: "zoom-out", title: "Zoom out", keys: "-", needs: "document", run: () => app.zoom(0.8) },
    { id: "zoom-fit", title: "Fit to window", keys: "0", needs: "document", run: () => app.fit() },
    { id: "zoom-100", title: "Zoom to 100%", keys: "1", needs: "document", run: () => app.zoomTo(1) },
    { id: "view-turn-right", title: "Turn the view to the right", needs: "document", run: () => app.turn((app.view.angle ?? 0) + 15) },
    { id: "view-turn-left", title: "Turn the view to the left", needs: "document", run: () => app.turn((app.view.angle ?? 0) - 15) },
    { id: "view-turn-back", title: "Turn the view back", needs: "document", run: () => app.turn(0) },
    { id: "rulers", title: "Rulers", keys: "Shift+R", on: () => app.aids.rulers, run: () => {
      app.aids.toggle("rulers");
      if (app.aids.rulers && app.view.angle) app.notice("Rulers show again when the view is turned back.");
    } },
    { id: "guides", title: "Guides", keys: "Shift+G", on: () => app.aids.guides, run: () => app.aids.toggle("guides") },
    { id: "grid", title: "Grid", on: () => app.aids.grid, run: () => app.aids.toggle("grid") },
    { id: "grid-size", title: "Size of the grid", asks: true, run: async () => {
      const v = await app.ask({ title: "Size of the grid", submit: "Set", fields: [{ key: "size", label: "Distance between lines", value: app.aids.gridSize, min: 2, max: 1000 }] });
      if (!v) return;
      app.aids.setGrid(Number(v.size));
      if (!app.aids.grid) app.aids.toggle("grid");
    } },
    { id: "snap", title: "Snap to guides, grid and edges", keys: "Shift+S", on: () => app.aids.snap, run: () => app.aids.toggle("snap") },
    { id: "guide-add", title: "Add a guide", asks: true, needs: "document", run: async () => {
      const v = await app.ask({ title: "Add a guide", submit: "Add", fields: [
        { key: "axis", label: "Direction", value: "x", options: [["x", "Down"], ["y", "Across"]] },
        { key: "at", label: "Distance from the left or top", value: 0, min: -(2 ** 20), max: 2 ** 20 }] });
      if (v) app.aids.add({ axis: v.axis as Guide["axis"], at: Number(v.at) });
    } },
    { id: "guide-change", title: "Move or remove a guide", asks: true, needs: "document", run: async () => {
      const { guides } = app.doc!;
      if (!guides.length) return app.notice("This document has no guides. Drag one from a ruler, or choose “Add a guide” in the View menu.");
      const v = await app.ask({ title: "Move or remove a guide", submit: "Continue", fields: [
        { key: "which", label: "Guide", value: "0", options: guides.map((g, i): [string, string] => [String(i), `${g.axis === "x" ? "Down" : "Across"} at ${g.at} px`]) },
        { key: "what", label: "What to do", value: "move", options: [["move", "Move it"], ["remove", "Remove it"]] },
        { key: "at", label: "New distance from the left or top", value: guides[0]!.at, min: -(2 ** 20), max: 2 ** 20 }] });
      if (!v) return;
      const i = Number(v.which);
      app.aids.setGuides(v.what === "remove" ? guides.toSpliced(i, 1) : guides.with(i, { ...guides[i]!, at: Number(v.at) }));
    } },
    { id: "guides-clear", title: "Remove all guides", needs: "document", run: () => app.doc!.guides.length && app.aids.setGuides([]) },
    { id: "layer-add", title: "Add layer", keys: "Shift+L", needs: "document", run: run("layer.add") },
    { id: "add-fill-color", title: "Add fill layer: Color", needs: "document", run: run("layer.add_fill", () => ({ fill: { color: app.options.color } })) },
    { id: "add-fill-gradient", title: "Add fill layer: Gradient", needs: "document", run: run("layer.add_fill", () => ({
      fill: { kind: "gradient", color: app.options.color, end: app.options.back, from: [0, 0], to: [0, app.doc!.height] },
    })) },
    { id: "add-fill-pattern", title: "Add fill layer: Pattern", needs: "document", run: () => {
      const pattern = app.options.pattern || app.brushes.patterns[0]?.id;
      if (!pattern) return app.notice("Make a pattern first: select an area and choose “Make a pattern from the selection”.");
      app.run("layer.add_fill", { fill: { kind: "pattern" }, pattern });
    } },
    ...Object.entries(NEW_ADJUSTMENTS).map(([title, settings]): Action => ({
      id: `add-${title.toLowerCase().replaceAll(" ", "-")}`, title: `Add adjustment: ${title}`, needs: "document",
      run: run("layer.add_adjustment", () => ({ settings })),
    })),
    { id: "add-lookup", title: "Add adjustment: Color lookup table", asks: true, needs: "document", run: () => openPicker(app, "lookup") },
    ...(["levels", "contrast", "color"] as const).map((kind): Action => ({
      id: `auto-${kind}`, title: `Automatic ${kind}`, needs: "document", run: run("layer.add_automatic", () => ({ kind })),
    })),
    { id: "match-colors", title: "Match colors of another layer", asks: true, needs: "pixels", run: () => matchColors(app) },
    ...FILTERS.map((f): Action => ({ id: `filter-${f.id}`, title: f.title, needs: "layer", ...(f.fields.length ? { asks: true } : {}), run: () => filter(app, f) })),
    { id: "filter-last", title: "Repeat the last filter", keys: "Mod+Shift+F", needs: "layer", run: () => {
      if (!app.lastFilter) return app.notice("No filter was used yet.");
      const [command, params] = filterChange(app, app.lastFilter.id);
      return app.change(command, params(app.lastFilter.settings));
    } },
    { id: "keep-filters", title: "Keep new filters editable", on: () => app.keepFilters, run: () => app.setKeepFilters(!app.keepFilters) },
    { id: "filters-apply", title: "Apply filters to the pixels", needs: "filters", run: run("layer.apply_filters", () => ({ id: id() })) },
    { id: "filter-mask-add", title: "Add filter mask", needs: "filters", run: run("layer.add_filter_mask", () => ({ id: id() })) },
    { id: "filter-mask-delete", title: "Delete filter mask", needs: "filter-mask", run: run("layer.delete_filter_mask", () => ({ id: id() })) },
    { id: "filter-mask-edit", title: "Paint on filter mask or on layer", needs: "filter-mask", run: () => app.paintOn(app.editFilterMask ? "pixels" : "filter_mask") },
    { id: "text-add", title: "Add text", needs: "document", run: () => addText(app, Math.round(app.doc!.width / 10), Math.round(app.doc!.height / 10)) },
    { id: "text-shape", title: "Turn text into shape", needs: "text", run: run("text.to_shape", () => ({ id: id() })) },
    { id: "text-path", title: "Put text on path", needs: "layer", run: () => {
      const text = app.chosen.find((l) => l.text);
      const shape = app.chosen.find((l) => l.shape);
      if (!text || !shape) return app.notice("Choose a text layer and a layer with a shape first. Ctrl+click in the Layers panel adds a layer.");
      if (app.run("text.on_path", { id: text.id, shape: shape.id })) app.choose(text.id);
    } },
    { id: "font-add", title: "Add a font", asks: true, run: () => openPicker(app, "font") },
    { id: "shape-add", title: "Add shape by numbers", asks: true, needs: "document", run: () => shapeExact(app) },
    { id: "shape-path", title: "Turn shape into path", needs: "shape", run: run("shape.to_path", () => ({ id: id() })) },
    ...([["join", "Join shapes"], ["subtract", "Cut upper shapes out of the lowest"], ["intersect", "Keep where shapes overlap"], ["exclude", "Keep where shapes do not overlap"]] as const).map(([op, title]): Action => ({
      id: `shape-${op}`, title, needs: "layer", run: () => {
        const [first, ...also] = app.chosen.filter((l) => l.shape).map((l) => l.id);
        if (!also.length) return app.notice("Choose two or more layers with shapes first. Ctrl+click or Shift+click in the Layers panel adds a layer.");
        app.run("shape.combine", { id: first, also, op: op === "join" ? "add" : op });
      },
    })),
    { id: "rasterize", title: "Turn shape, text or fill into pixels", needs: "generated", run: run("layer.rasterize", () => ({ id: id() })) },
    ...(Object.keys(EFFECTS) as (keyof Style)[]).map((k): Action => ({
      id: `style-${k}`, title: `Layer style: ${EFFECTS[k].title}`, needs: "looks", on: () => !!app.layer?.style?.[k], run: () => toggleEffect(app, k),
    })),
    { id: "style-copy", title: "Copy layer style", needs: "looks", run: () => {
      app.styles.copied = app.styles.of(app.layer!);
      app.notice("The style is copied. Choose other layers, and paste it there.");
    } },
    { id: "style-paste", title: "Paste layer style", needs: "layer", run: () => app.styles.copied ? void app.styles.use(app.styles.copied) : app.notice("Copy the style of a layer first.") },
    { id: "style-clear", title: "Remove layer style", needs: "layer", run: () => void app.styles.use({ style: null, fill: 1 }) },
    { id: "style-save", title: "Save layer style", asks: true, needs: "looks", run: async () => {
      if (!app.layer!.style) return app.notice("This layer has no style to save.");
      let n = 1;
      while (app.styles.list.some((s) => s.name === `Style ${n}`)) n++;
      const v = await app.ask({ title: "Save style", submit: "Save", fields: [{ key: "name", label: "Name", value: `Style ${n}` }] });
      if (v && app.layer) app.styles.save(String(v.name).slice(0, 255), app.layer);
    } },
    { id: "style-use", title: "Use a saved style", asks: true, needs: "layer", run: async () => {
      const { list } = app.styles;
      if (!list.length) return app.notice("There are no saved styles yet. Choose “Save layer style” first.");
      const v = await app.ask({ title: "Use a saved style", submit: "Use", fields: [{ key: "name", label: "Style", value: list[0]!.name, options: list.map((s): [string, string] => [s.name, s.name]) }] });
      const s = v && list.find((x) => x.name === v.name);
      if (s) void app.styles.use(s);
    } },
    { id: "style-open", title: "Open styles from a file", asks: true, run: () => openPicker(app, "style") },
    { id: "style-manage", title: "Manage saved styles", asks: true, run: () => manageStyles(app) },
    { id: "layer-duplicate", title: "Duplicate layer", keys: "Mod+J", needs: "layer", run: () => void app.each("layer.duplicate", (l) => ({ id: l.id }), "", roots(app)) },
    { id: "layer-group", title: "Group layers", keys: "Mod+G", needs: "layer", run: () => {
      // The group takes the place of the topmost one.
      const top = roots(app).at(-1)!;
      const also = roots(app).slice(0, -1).map((l) => l.id);
      app.run("layer.group", { id: top.id, ...(also.length ? { also } : {}) });
    } },
    { id: "layer-clip", title: "Clip to layer below", keys: "Mod+Shift+G", needs: "below", on: () => !!app.layer?.clip, run: run("layer.set", () => ({ id: id(), clip: !app.layer!.clip })) },
    { id: "merge-down", title: "Merge with layer below", keys: "Mod+Shift+E", needs: "below", run: () => merge(app, "layer.merge_down", { id: id() }, mergedDown(app)) },
    { id: "merge-group", title: "Merge group, mask and effects", needs: "group", run: () => merge(app, "layer.merge", { id: id() }, [app.layer!]) },
    { id: "merge-copy", title: "Add merged copy of everything", needs: "layer", run: change("layer.add_merged", () => ({})) },
    { id: "selection-copy", title: "Copy selection to new layer", needs: "selection", run: run("layer.copy_selection", () => ({ id: app.layer?.id ?? 0 })) },
    { id: "selection-cut", title: "Cut selection to new layer", needs: "selection", run: run("layer.copy_selection", () => ({ id: app.layer?.id ?? 0, cut: true })) },
    { id: "layer-delete", title: "Delete layer", keys: "Shift+Delete", needs: "layer", run: () => void app.each("layer.delete", (l) => ({ id: l.id }), "", roots(app)) },
    { id: "layer-up", title: "Move layer up", keys: "Shift+ArrowUp", needs: "layer", run: () => step(app, 1) },
    { id: "layer-down", title: "Move layer down", keys: "Shift+ArrowDown", needs: "layer", run: () => step(app, -1) },
    { id: "layer-out", title: "Move layer out of its group", needs: "layer", run: () => {
      const g = app.doc!.layers.find((l) => l.id === app.layer!.parent);
      if (g) app.run("layer.arrange", { id: id(), parent: g.parent, above: g.id });
      else app.notice("This layer is not in a group.");
    } },
    { id: "rename", title: "Rename layer", asks: true, keys: "F2", needs: "layer", run: async () => {
      const target = id();
      const v = await app.ask({ title: "Rename layer", submit: "Rename", fields: [{ key: "name", label: "Name", value: app.layer!.name }] });
      if (v) app.run("layer.set", { id: target, name: v.name });
    } },
    { id: "toggle-visible", title: "Show or hide layer", needs: "layer", run: () => void app.setLayers({ visible: !app.layer!.visible }) },
    { id: "toggle-lock", title: "Lock or unlock layer", needs: "layer", run: () => void app.setLayers({ locked: !app.layer!.locked }) },
    ...([["alpha", "transparency"], ["pixels", "pixels"], ["position", "position"]] as const).map(([k, what]): Action => ({
      id: `lock-${k}`, title: `Lock ${what} of layer`, needs: "layer", on: () => !!app.layer?.[`lock_${k}`], run: () => void app.setLayers({ [`lock_${k}`]: !app.layer![`lock_${k}`] }),
    })),
    { id: "choose-all", title: "Choose all layers", needs: "layer", run: () => (app.also = app.doc!.layers.map((l) => l.id).filter((x) => x !== id())) },
    { id: "choose-one", title: "Choose only the current layer", needs: "layer", run: () => (app.also = []) },
    ...(["left", "center", "right", "top", "middle", "bottom"] as const).map((edge): Action => ({
      id: `align-${edge}`, title: `Align ${{ left: "left edges", center: "centers across", right: "right edges", top: "top edges", middle: "centers down", bottom: "bottom edges" }[edge]}`, needs: "layer",
      // One layer has nothing to be aligned with but the selection or the canvas.
      run: () => void app.run("layer.align", { ids: roots(app).map((l) => l.id), edge, to: app.doc!.selection ? "selection" : app.also.length ? "layers" : "canvas" }),
    })),
    ...(["horizontal", "vertical"] as const).map((axis): Action => ({
      id: `distribute-${axis}`, title: `Even gaps ${axis === "horizontal" ? "across" : "down"}`, needs: "layer",
      run: () => roots(app).length < 3 ? app.notice("Choose at least three layers first, with Ctrl and a click in the Layers panel.") : void app.run("layer.distribute", { ids: roots(app).map((l) => l.id), axis }),
    })),
    { id: "layer-link", title: "Link layers, so that they move together", needs: "layer", run: () =>
      app.also.length ? void app.run("layer.link", { ids: app.chosen.map((l) => l.id) }) : app.notice("Choose at least two layers first, with Ctrl and a click in the Layers panel.") },
    { id: "layer-unlink", title: "Unlink layers", needs: "layer", run: () => void app.run("layer.unlink", { ids: app.chosen.map((l) => l.id) }) },
    { id: "layer-time", title: "Frame time of layer", asks: true, needs: "layer", run: async () => {
      const v = await app.ask({ title: "Frame time", submit: "Set", note: "Layers with a time become the frames of an animation when you export a GIF file. With 0, a layer shows in all frames.", fields: [{ key: "delay", label: "Time (ms)", value: app.layer!.delay || 100, min: 0, max: 655350, step: 10 }] });
      if (v) app.setLayers(v);
    } },
    { id: "layer-label", title: "Color label of layer", asks: true, needs: "layer", run: async () => {
      const v = await app.ask({ title: "Color label", submit: "Set", fields: [{ key: "label", label: "Label", value: app.layer!.label, options: LABELS.map((l): [string, string] => [l, l[0]!.toUpperCase() + l.slice(1)]) }] });
      if (v) app.setLayers(v);
    } },
    { id: "version-save", title: "Save version of the layers", asks: true, needs: "layer", run: async () => {
      let n = 1;
      while (app.doc!.versions.includes(`Version ${n}`)) n++;
      const v = await app.ask({ title: "Save version", submit: "Save", note: "Keeps which layers show, where they are, and how they are blended and styled. The same name replaces an earlier version.", fields: [{ key: "name", label: "Name", value: `Version ${n}` }] });
      if (v) app.run("version.save", v);
    } },
    { id: "version-switch", title: "Switch to or delete a version", asks: true, needs: "layer", run: async () => {
      const { versions } = app.doc!;
      if (!versions.length) return app.notice("This document has no versions. Choose “Save version of the layers” in the Layer menu.");
      const v = await app.ask({ title: "Versions", submit: "Continue", fields: [
        { key: "name", label: "Version", value: versions[0]!, options: versions.map((s): [string, string] => [s, s]) },
        { key: "what", label: "What to do", value: "apply", options: [["apply", "Switch to it"], ["delete", "Delete it"]] }] });
      if (v) app.run(`version.${v.what}`, { name: v.name });
    } },
    { id: "transform", title: "Scale and rotate layer", asks: true, keys: "Mod+T", needs: "layer", run: () => transform(app) },
    { id: "transform-handles", title: "Transform layer with handles", needs: "layer", run: () => (app.tool = "transform") },
    { id: "distort", title: "Distort layer by numbers", asks: true, needs: "layer", run: () => distort(app) },
    { id: "bend", title: "Bend layer", asks: true, needs: "layer", run: () => bendLayer(app) },
    { id: "scale-content", title: "Content-aware scale", asks: true, needs: "pixels", run: () => scaleContent(app) },
    { id: "flip-h", title: "Flip layer left to right", needs: "layer", run: run("layer.transform", () => ({ id: id(), scale_x: -1, ...(app.also.length ? { also: app.also } : {}) })) },
    { id: "flip-v", title: "Flip layer top to bottom", needs: "layer", run: run("layer.transform", () => ({ id: id(), scale_y: -1, ...(app.also.length ? { also: app.also } : {}) })) },
    { id: "nudge", title: "Move layer by an exact distance", asks: true, needs: "layer", run: async () => {
      const target = id();
      const v = await app.ask({ title: "Move layer", submit: "Move", fields: [{ key: "dx", label: "Right (px)", value: 0 }, { key: "dy", label: "Down (px)", value: 0 }] });
      if (v) app.run("layer.move", { id: target, dx: v.dx, dy: v.dy, ...(app.also.length ? { also: app.also } : {}) });
    } },
    { id: "fill", title: "Fill with the current color", keys: "Shift+F", needs: "layer", run: change("paint.fill", () => brush(app.options.color)) },
    { id: "fill-back", title: "Fill with the second color", needs: "layer", run: change("paint.fill", () => brush(app.options.back)) },
    { id: "gradient", title: "Gradient over the layer", asks: true, needs: "layer", run: () => gradientExact(app) },
    { id: "clone-source", title: "Set where to copy from", asks: true, needs: "document", run: async () => {
      const v = await app.ask({ title: "Where clone and heal copy from", submit: "Set", fields: [{ key: "x", label: "From the left (px)", value: app.source?.x ?? 0 }, { key: "y", label: "From the top (px)", value: app.source?.y ?? 0 }] });
      if (v) app.setSource(Number(v.x), Number(v.y));
    } },
    { id: "brush-save", title: "Save brush", asks: true, run: async () => {
      let n = 1;
      while (app.brushes.list.some((b) => b.name === `Brush ${n}`)) n++;
      const v = await app.ask({ title: "Save brush", submit: "Save", fields: [{ key: "name", label: "Name", value: `Brush ${n}` }] });
      if (v) app.brushes.save(String(v.name).slice(0, 255));
    } },
    { id: "brush-tip", title: "Make a brush tip from the selection", needs: "document", run: () => {
      try {
        app.brushes.makeTip();
        app.panels.brush = true;
      } catch (e) {
        app.fail(e);
      }
    } },
    { id: "brush-tip-delete", title: "Delete the brush tip in use", run: () => app.options.tip ? app.brushes.removeTip(app.options.tip) : app.notice("The brush in use has a round tip, which cannot be deleted.") },
    { id: "pattern-make", title: "Make a pattern from the selection", needs: "document", run: () => {
      try {
        app.brushes.makePattern();
        app.notice("The pattern is ready. Paint with it, or choose it for the Fill tool.");
      } catch (e) {
        app.fail(e);
      }
    } },
    { id: "pattern-delete", title: "Delete the pattern in use", run: () => app.options.pattern ? app.brushes.removePattern(app.options.pattern) : app.notice("No pattern is chosen.") },
    { id: "fill-pattern", title: "Fill with the current pattern", needs: "pixels", run: () => {
      if (!app.options.pattern) return app.notice("Choose a pattern first. To make one, select an area and choose “Make a pattern from the selection”.");
      void app.change("paint.fill", { layer: id(), effect: "pattern", pattern: app.options.pattern, opacity: app.options.opacity });
    } },
    { id: "brush-open", title: "Open brushes from a file", asks: true, run: () => openPicker(app, "brush") },
    { id: "brush-manage", title: "Manage brushes", asks: true, run: () => manageBrushes(app) },
    { id: "brush-reset", title: "Reset the brush", run: () => void Object.assign(app.options, START) },
    { id: "shortcuts", title: "Change shortcuts", asks: true, run: () => (app.dialog = { kind: "shortcuts" }) },
    ...(["system", "dark", "light"] as const).map((l): Action => ({
      id: `look-${l}`, title: `Appearance: ${{ system: "Like the system", dark: "Dark", light: "Light" }[l]}`, on: () => app.look === l, run: () => app.setLook(l),
    })),
    { id: "typed-keys", title: "Shortcuts without Ctrl or Command", on: () => app.typedKeys, run: () => app.setTypedKeys(!app.typedKeys) },
    { id: "swatch-add", title: "Add the main color to the swatches", run: () => {
      app.swatches.add(app.options.color);
      app.panels.swatches = true;
    } },
    { id: "swatch-remove", title: "Remove a swatch", asks: true, run: async () => {
      const { list } = app.swatches;
      const v = await app.ask({ title: "Remove a swatch", submit: "Remove", fields: [
        { key: "which", label: "Color", value: String(Math.max(0, list.findIndex((s) => toHex(s.color) === toHex(app.options.color)))), options: list.map((s, i): [string, string] => [String(i), s.name || toHex(s.color)]) }] });
      if (v) app.swatches.remove(Number(v.which));
    } },
    { id: "swatches-save", title: "Save the swatches as a file", run: () => download(new Blob([app.swatches.file()], { type: "text/plain" }), "swatches.gpl") },
    { id: "swatches-open", title: "Open swatches from a file", asks: true, run: () => openPicker(app, "palette") },
    { id: "swatches-reset", title: "Reset the swatches", run: () => app.swatches.reset() },
    { id: "colors-swap", title: "Swap colors", keys: "X", run: () => app.setColors(app.options.back, app.options.color) },
    { id: "colors-reset", title: "Reset colors to black and white", keys: "D", run: () => app.setColors([0, 0, 0], [255, 255, 255]) },
    { id: "clear", title: "Clear pixels", keys: "Delete", needs: "layer", run: change("layer.clear", () => ({ id: id() })) },
    { id: "mask-add", title: "Add mask", needs: "layer", run: run("mask.add", () => ({ id: id() })) },
    { id: "mask-delete", title: "Delete mask", needs: "mask", run: run("mask.delete", () => ({ id: id() })) },
    { id: "mask-toggle", title: "Turn mask on or off", needs: "mask", run: run("layer.set", () => ({ id: id(), mask_enabled: !app.layer!.mask_enabled })) },
    { id: "mask-edit", title: "Paint on mask or on layer", needs: "mask", run: () => app.paintOn(app.editMask ? "pixels" : "mask") },
    { id: "select-all", title: "Select all", keys: "Mod+A", needs: "document", run: run("select.all") },
    { id: "select-exact", title: "Select an area by numbers", asks: true, needs: "document", run: () => selectExact(app) },
    { id: "select-none", title: "Clear selection", keys: "Mod+D", needs: "document", run: run("select.none") },
    { id: "select-invert", title: "Invert selection", keys: "Mod+I", needs: "selection", run: run("select.invert") },
    { id: "select-feather", title: "Feather selection", asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: "Feather selection", submit: "Feather", fields: [{ key: "radius", label: "Radius (px)", value: 10, min: 0.5, max: 500, step: 0.5 }] });
      if (v) app.run("select.feather", { radius: v.radius });
    } },
    { id: "select-grow", title: "Grow selection", asks: true, needs: "selection", run: () => amount(app, "Grow selection", "Grow", "select.grow", "By (px)", "radius", 5) },
    { id: "select-shrink", title: "Shrink selection", asks: true, needs: "selection", run: () => amount(app, "Shrink selection", "Shrink", "select.shrink", "By (px)", "radius", 5) },
    { id: "select-border", title: "Select a band along the edge", asks: true, needs: "selection", run: () => amount(app, "Select a band along the edge", "Select", "select.border", "Width (px)", "width", 10) },
    { id: "select-smooth", title: "Smooth selection", asks: true, needs: "selection", run: () => withPreview(app, { title: "Smooth selection", submit: "Smooth", note: "Removes specks and rounds corners.",
      fields: [{ key: "radius", label: "Radius (px)", value: 4, min: 1, max: 100 }] }, "select.smooth", (v) => v) },
    { id: "select-refine", title: "Refine edge of selection", asks: true, needs: "selection", run: () => withPreview(app, { title: "Refine edge of selection", submit: "Refine", note: "Finds hair and other soft edges by their color. The radius has to reach over all of them.",
      fields: [{ key: "radius", label: "Radius (px)", value: 12, min: 1, max: 100 }] }, "select.refine", (v) => v) },
    { id: "select-transform", title: "Scale and rotate selection", asks: true, needs: "selection", run: async () => {
      await withPreview(app, { title: "Scale and rotate selection", submit: "Apply", fields: [
        { key: "x", label: "Width (%)", value: 100, min: 1, max: 1000 }, { key: "y", label: "Height (%)", value: 100, min: 1, max: 1000 },
        { key: "rotate", label: "Rotate (°)", value: 0, min: -360, max: 360 }] }, "select.transform", (v) => ({ scale_x: Number(v.x) / 100, scale_y: Number(v.y) / 100, rotate: v.rotate }));
    } },
    { id: "select-move", title: "Move selection by an exact distance", asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: "Move selection", submit: "Move", fields: [{ key: "dx", label: "Right (px)", value: 0, min: -16384, max: 16384 }, { key: "dy", label: "Down (px)", value: 0, min: -16384, max: 16384 }] });
      if (v) app.run("select.move", v);
    } },
    { id: "select-hue", title: "Select a hue", asks: true, needs: "document", run: async () => {
      await withPreview(app, { title: "Select a hue", submit: "Select", note: "Starts with the hue of the main color. Grays are left out.", fields: [
        { key: "hue", label: "Hue (°)", value: hueOf(app.options.color), min: 0, max: 360 }, { key: "width", label: "Range (°)", value: 40, min: 1, max: 360 },
        { key: "softness", label: "Softness (°)", value: 15, min: 0, max: 180 }, COMBINE] }, "select.hue", (v) => v);
    } },
    { id: "select-lightness", title: "Select by lightness", asks: true, needs: "document", run: async () => {
      await withPreview(app, { title: "Select by lightness", submit: "Select", note: "From 0 for black to 100 for white.", fields: [
        { key: "from", label: "From (%)", value: 70, min: 0, max: 100 }, { key: "to", label: "To (%)", value: 100, min: 0, max: 100 },
        { key: "softness", label: "Softness (%)", value: 20, min: 0, max: 100 }, COMBINE] }, "select.lightness", (v) => ({ ...v, from: Math.min(Number(v.from), Number(v.to)), to: Math.max(Number(v.from), Number(v.to)) }));
    } },
    { id: "select-subject", title: "Select the subject", needs: "document", run: run("select.subject") },
    { id: "select-paint", title: "Paint on the selection", needs: "document", on: () => app.target === "selection", run: () => app.paintOn(app.target === "selection" ? "pixels" : "selection") },
    { id: "select-save", title: "Save selection", asks: true, needs: "selection", run: async () => {
      let n = 1;
      while (app.doc!.saved.includes(`Selection ${n}`)) n++;
      const v = await app.ask({ title: "Save selection", submit: "Save", note: "The document keeps it. The same name replaces an earlier one.", fields: [{ key: "name", label: "Name", value: `Selection ${n}` }] });
      if (v) app.run("select.save", v);
    } },
    { id: "select-load", title: "Load or delete a saved selection", asks: true, needs: "document", run: async () => {
      const { saved } = app.doc!;
      if (!saved.length) return app.notice("This document has no saved selections. Choose “Save selection” in the Select menu.");
      const v = await app.ask({ title: "Saved selections", submit: "Continue", fields: [
        { key: "name", label: "Selection", value: saved[0]!, options: saved.map((s): [string, string] => [s, s]) },
        { key: "what", label: "What to do", value: "replace", options: [...COMBINE.options!, ["delete", "Delete it"]] }] });
      if (!v) return;
      if (v.what === "delete") app.run("select.delete_saved", { name: v.name });
      else app.run("select.load", { name: v.name, combine: v.what });
    } },
    { id: "select-layer", title: "Select the shape of the layer", needs: "pixels", run: run("select.from_layer", () => ({ id: id() })) },
    { id: "select-mask", title: "Select what the mask shows", needs: "mask", run: run("select.from_layer", () => ({ id: id(), from: "mask" })) },
    ...(["navigator", "info", "history", "color", "swatches", "brush", "histogram", "properties", "layers"] as const).map((p): Action => ({
      id: `panel-${p}`, title: `${p[0]!.toUpperCase()}${p.slice(1)} panel`, needs: "document",
      on: () => app.panels[p], run: () => (app.panels[p] = !app.panels[p]),
    })),
    ...TOOLS.map((t): Action => ({ id: `tool-${t.name}`, title: `Tool: ${t.label}`, ...(t.key ? { keys: t.key.toUpperCase() } : {}), run: () => (app.tool = t.name) })),
  ];
  // The keys are looked up each time, because a person can change them.
  for (const a of all) {
    const { keys } = a;
    if (!app.shortcuts) continue; // without an application, as in tests
    if (keys) app.shortcuts.start(a.id, keys);
    Object.defineProperty(a, "keys", { get: () => app.shortcuts.of(a.id) });
  }
  return all;
}
