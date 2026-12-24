/** Everything a person can do, for the action finder, buttons and keyboard shortcuts. */
import type { App } from "./app.svelte.ts";
import { TOOLS } from "./tools.ts";
import type { Color } from "./color.ts";
import type { Settings } from "./engine.ts";

export interface Action {
  id: string;
  title: string;
  /** Such as "Mod+Shift+Z"; Mod is Command on a Mac and Control elsewhere. */
  keys?: string;
  needs?: "document" | "layer" | "selection" | "mask" | "undo" | "redo";
  /** Opens a form or file picker first, which menus show with an ellipsis. */
  asks?: true;
  /** For actions that turn something on and off. */
  on?: () => boolean;
  run: () => unknown;
}

const MAC = typeof navigator !== "undefined" && /Mac|iP/.test(navigator.platform);

export function showKeys(keys: string): string {
  return keys.replace("Mod", MAC ? "⌘" : "Ctrl").replace("Shift", MAC ? "⇧" : "Shift").replaceAll("+", MAC ? "" : "+");
}

export function matches(e: KeyboardEvent, keys: string): boolean {
  const parts = keys.split("+");
  const key = parts.pop()!;
  const mod = MAC ? e.metaKey : e.ctrlKey;
  return e.key.toLowerCase() === key.toLowerCase() && mod === parts.includes("Mod") && !e.altKey &&
    (e.shiftKey === parts.includes("Shift") || !/^[a-z]$|^Arrow|^Delete/i.test(key));
}

export function available(app: App, a: Action): boolean {
  if (!a.needs) return true;
  if (!app.doc) return false;
  if (a.needs === "layer") return !!app.layer;
  if (a.needs === "selection") return app.doc.selection;
  if (a.needs === "mask") return !!app.layer?.mask;
  if (a.needs === "undo") return !!app.doc.undo;
  if (a.needs === "redo") return !!app.doc.redo;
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
};

export function openPicker(app: App, place: "document" | "layer"): void {
  const input = Object.assign(document.createElement("input"), { type: "file", multiple: true, accept: "image/png,image/jpeg,image/webp,.psd,.webstudio" });
  input.onchange = () => void app.openFiles(input.files ?? [], place);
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

async function transform(app: App): Promise<void> {
  const v = await app.ask({ title: "Scale and rotate", submit: "Apply", fields: [
    { key: "x", label: "Width (%)", value: 100, min: 0.1, max: 10000, step: 0.1 },
    { key: "y", label: "Height (%)", value: 100, min: 0.1, max: 10000, step: 0.1 },
    { key: "rotate", label: "Rotate clockwise (°)", value: 0, min: -360, max: 360, step: 0.1 },
  ] });
  if (v) app.run("layer.transform", { id: app.layer!.id, scale_x: Number(v.x) / 100, scale_y: Number(v.y) / 100, rotate: v.rotate });
}

export function save(app: App): void {
  const id = app.doc!.id;
  const revision = app.state.documents.find((d) => d.id === id)!.revision;
  download(new Blob([app.engine.save()], { type: "application/octet-stream" }), `${documentName(app)}.webstudio`);
  app.saved.set(id, revision);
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

export function actions(app: App): Action[] {
  const id = () => app.layer!.id;
  const run = (command: string, params: () => object = () => ({})) => () => app.run(command, params());
  const brush = (color: Color) => ({ layer: id(), target: app.target, color, opacity: app.options.opacity });
  return [
    { id: "find", title: "Find an action", keys: "Mod+K", run: () => (app.dialog = { kind: "finder" }) },
    { id: "open", title: "Open files", asks: true, keys: "Mod+O", run: () => openPicker(app, "document") },
    { id: "place", title: "Add image as layer", asks: true, needs: "document", run: () => openPicker(app, "layer") },
    { id: "new", title: "New document", asks: true, keys: "Shift+N", run: () => create(app) },
    { id: "save", title: "Save document", keys: "Mod+S", needs: "document", run: () => save(app) },
    { id: "export", title: "Export image", asks: true, keys: "Mod+E", needs: "document", run: () => (app.dialog = { kind: "export" }) },
    { id: "close", title: "Close document", needs: "document", run: () => closeDocument(app, app.doc!.id) },
    { id: "undo", title: "Undo", keys: "Mod+Z", needs: "undo", run: run("history.undo") },
    { id: "redo", title: "Redo", keys: "Mod+Shift+Z", needs: "redo", run: run("history.redo") },
    { id: "image-size", title: "Image size", asks: true, needs: "document", run: () => resize(app, true) },
    { id: "canvas-size", title: "Canvas size", asks: true, needs: "document", run: () => resize(app, false) },
    { id: "zoom-in", title: "Zoom in", keys: "+", needs: "document", run: () => app.zoom(1.25) },
    { id: "zoom-out", title: "Zoom out", keys: "-", needs: "document", run: () => app.zoom(0.8) },
    { id: "zoom-fit", title: "Fit to window", keys: "0", needs: "document", run: () => app.fit() },
    { id: "zoom-100", title: "Zoom to 100%", keys: "1", needs: "document", run: () => app.zoomTo(1) },
    { id: "layer-add", title: "Add layer", keys: "Shift+L", needs: "document", run: run("layer.add") },
    ...Object.entries(NEW_ADJUSTMENTS).map(([title, settings]): Action => ({
      id: `add-${title.toLowerCase().replaceAll(" ", "-")}`, title: `Add adjustment: ${title}`, needs: "document",
      run: run("layer.add_adjustment", () => ({ settings })),
    })),
    { id: "layer-duplicate", title: "Duplicate layer", keys: "Mod+J", needs: "layer", run: run("layer.duplicate", () => ({ id: id() })) },
    { id: "layer-group", title: "Group layer", keys: "Mod+G", needs: "layer", run: run("layer.group", () => ({ id: id() })) },
    { id: "layer-delete", title: "Delete layer", keys: "Shift+Delete", needs: "layer", run: run("layer.delete", () => ({ id: id() })) },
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
    { id: "toggle-visible", title: "Show or hide layer", needs: "layer", run: run("layer.set", () => ({ id: id(), visible: !app.layer!.visible })) },
    { id: "toggle-lock", title: "Lock or unlock layer", needs: "layer", run: run("layer.set", () => ({ id: id(), locked: !app.layer!.locked })) },
    { id: "transform", title: "Scale and rotate layer", asks: true, keys: "Mod+T", needs: "layer", run: () => transform(app) },
    { id: "flip-h", title: "Flip layer left to right", needs: "layer", run: run("layer.transform", () => ({ id: id(), scale_x: -1 })) },
    { id: "flip-v", title: "Flip layer top to bottom", needs: "layer", run: run("layer.transform", () => ({ id: id(), scale_y: -1 })) },
    { id: "nudge", title: "Move layer by an exact distance", asks: true, needs: "layer", run: async () => {
      const target = id();
      const v = await app.ask({ title: "Move layer", submit: "Move", fields: [{ key: "dx", label: "Right (px)", value: 0 }, { key: "dy", label: "Down (px)", value: 0 }] });
      if (v) app.run("layer.move", { id: target, dx: v.dx, dy: v.dy });
    } },
    { id: "fill", title: "Fill with the current color", keys: "Shift+F", needs: "layer", run: run("paint.fill", () => brush(app.options.color)) },
    { id: "fill-back", title: "Fill with the second color", needs: "layer", run: run("paint.fill", () => brush(app.options.back)) },
    { id: "colors-swap", title: "Swap colors", keys: "X", run: () => app.setColors(app.options.back, app.options.color) },
    { id: "colors-reset", title: "Reset colors to black and white", keys: "D", run: () => app.setColors([0, 0, 0], [255, 255, 255]) },
    { id: "clear", title: "Clear pixels", keys: "Delete", needs: "layer", run: run("layer.clear", () => ({ id: id() })) },
    { id: "mask-add", title: "Add mask", needs: "layer", run: run("mask.add", () => ({ id: id() })) },
    { id: "mask-delete", title: "Delete mask", needs: "mask", run: run("mask.delete", () => ({ id: id() })) },
    { id: "mask-toggle", title: "Turn mask on or off", needs: "mask", run: run("layer.set", () => ({ id: id(), mask_enabled: !app.layer!.mask_enabled })) },
    { id: "mask-edit", title: "Paint on mask or on layer", needs: "mask", run: () => (app.editMask = !app.editMask) },
    { id: "select-all", title: "Select all", keys: "Mod+A", needs: "document", run: run("select.all") },
    { id: "select-none", title: "Clear selection", keys: "Mod+D", needs: "document", run: run("select.none") },
    { id: "select-invert", title: "Invert selection", keys: "Mod+I", needs: "selection", run: run("select.invert") },
    { id: "select-feather", title: "Feather selection", asks: true, needs: "selection", run: async () => {
      const v = await app.ask({ title: "Feather selection", submit: "Feather", fields: [{ key: "radius", label: "Radius (px)", value: 10, min: 0.5, max: 500, step: 0.5 }] });
      if (v) app.run("select.feather", { radius: v.radius });
    } },
    ...(["color", "properties", "layers"] as const).map((p): Action => ({
      id: `panel-${p}`, title: `${p[0]!.toUpperCase()}${p.slice(1)} panel`, needs: "document",
      on: () => app.panels[p], run: () => (app.panels[p] = !app.panels[p]),
    })),
    ...TOOLS.map((t): Action => ({ id: `tool-${t.name}`, title: `Tool: ${t.label}`, keys: t.key.toUpperCase(), run: () => (app.tool = t.name) })),
  ];
}
