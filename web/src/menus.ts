/** Where each action sits in the menu bar. */
export type Entry = "-" | { id: string; text?: string } | Menu;
export interface Menu {
  title: string;
  items: Entry[];
}

const list = (...ids: string[]): Entry[] => ids.map((id) => (id === "-" ? "-" : { id }));

const ADJUSTMENTS: Entry[] = [
  { id: "add-levels", text: "Levels" },
  { id: "add-curves", text: "Curves" },
  { id: "add-hue-and-saturation", text: "Hue and saturation" },
  { id: "add-brightness-and-contrast", text: "Brightness and contrast" },
];

export const MENUS: Menu[] = [
  { title: "File", items: list("new", "open", "-", "close", "save", "-", "export", "place") },
  { title: "Edit", items: [
    ...list("undo", "redo", "-", "fill", "fill-back", "clear", "-"),
    { title: "Transform", items: list("transform", "-", "flip-h", "flip-v") },
    ...list("-", "colors-swap", "colors-reset"),
  ] },
  { title: "Image", items: [{ title: "Adjustments", items: ADJUSTMENTS }, ...list("-", "image-size", "canvas-size")] },
  { title: "Layer", items: [
    ...list("layer-add"),
    { title: "New adjustment layer", items: ADJUSTMENTS },
    ...list("layer-duplicate", "layer-delete", "-", "rename", "toggle-visible", "toggle-lock", "-"),
    { title: "Mask", items: list("mask-add", "mask-delete", "-", "mask-toggle", "mask-edit") },
    ...list("layer-group", "layer-out", "-"),
    { title: "Arrange", items: list("layer-up", "layer-down", "-", "nudge") },
  ] },
  { title: "Select", items: list("select-all", "select-none", "select-invert", "-", "select-feather") },
  { title: "View", items: list("zoom-in", "zoom-out", "zoom-fit", "zoom-100") },
  { title: "Window", items: list("panel-color", "panel-properties", "panel-layers") },
  { title: "Help", items: list("find") },
];
