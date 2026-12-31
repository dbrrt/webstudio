/** Where each action sits in the menu bar. */
import { tr } from "./i18n.ts";
export type Entry = "-" | { id: string; text?: string } | Menu;
export interface Menu {
  title: string;
  items: Entry[];
}

const list = (...ids: string[]): Entry[] => ids.map((id) => (id === "-" ? "-" : { id }));

const ADJUSTMENTS: Entry[] = [
  { id: "add-levels", text: tr("Levels") },
  { id: "add-curves", text: tr("Curves") },
  { id: "add-hue-and-saturation", text: tr("Hue and saturation") },
  { id: "add-brightness-and-contrast", text: tr("Brightness and contrast") },
  { id: "add-exposure", text: tr("Exposure") },
  "-",
  { id: "add-warmth-and-tint", text: tr("Warmth and tint") },
  { id: "add-vibrance", text: tr("Vibrance") },
  { id: "add-photo-filter", text: tr("Photo filter") },
  { id: "add-channel-mixer", text: tr("Channel mixer") },
  { id: "add-color-balance", text: tr("Color balance") },
  { id: "add-black-and-white", text: tr("Black and white") },
  "-",
  { id: "add-invert", text: tr("Invert") },
  { id: "add-posterize", text: tr("Posterize") },
  { id: "add-threshold", text: tr("Threshold") },
  { id: "add-gradient-map", text: tr("Gradient map") },
  { id: "add-lookup", text: tr("Color lookup table") },
];

export const PATH_MENUS: Menu[] = [
  { title: tr("File"), items: list("new", "open", "-", "close", "save", "-", "export", "place") },
  { title: tr("Edit"), items: [
    ...list("undo", "redo", "clear-history", "-", "cut", "copy", "paste", "-", "colors-swap", "colors-reset", "-"),
    { title: tr("Swatches"), items: list("swatch-add", "swatch-remove", "swatches-reset", "-", "swatches-open", "swatches-save") },
  ] },
  { title: tr("Object"), items: [
    ...list("text-add", "shape-add"),
    { title: tr("Text"), items: [{ id: "text-path", text: tr("Put on path") }, { id: "text-shape", text: tr("Turn into shape") }] },
    { title: tr("Shapes"), items: [{ id: "shape-join", text: tr("Join") }, { id: "shape-subtract", text: tr("Cut out") }, { id: "shape-intersect", text: tr("Overlap only") }, { id: "shape-exclude", text: tr("Without the overlap") }, "-", { id: "shape-path", text: tr("Turn into path") }] },
    ...list("layer-add", "layer-duplicate", "layer-delete", "-", "rename", "toggle-visible", "-", "layer-group", "layer-out", "-", "layer-up", "layer-down"),
  ] },
  { title: tr("View"), items: [...list("zoom-in", "zoom-out", "zoom-fit", "zoom-100", "-"),
    { title: tr("Appearance"), items: [{ id: "look-system", text: tr("Like the system") }, { id: "look-dark", text: tr("Dark") }, { id: "look-light", text: tr("Light") }] },
    { title: tr("Language"), items: [{ id: "language-own", text: tr("Like the browser") }, { id: "language-en", text: "English" }, { id: "language-de", text: "Deutsch" }] },
  ] },
  { title: tr("Help"), items: list("find", "docs") },
];

export const menusOf = (kind: "layers" | "paths") => (kind === "paths" ? PATH_MENUS : MENUS);

export const MENUS: Menu[] = [
  { title: tr("File"), items: [
    ...list("new", "open", "-", "close", "save", "-", "export", "place", "-"),
    { title: tr("Recordings"), items: list("record", "play", "play-files", "-", "recording-open", "recording-manage") },
  ] },
  { title: tr("Edit"), items: [
    ...list("undo", "redo", "clear-history", "-", "cut", "copy", "copy-merged", "paste", "paste-into", "-", "fill", "fill-back", "fill-pattern", "gradient", "clear", "-"),
    { title: tr("Transform"), items: list("transform", "transform-handles", "distort", "bend", "scale-content", "-", "flip-h", "flip-v") },
    { title: tr("Brushes"), items: list("brush-save", "brush-manage", "brush-open", "-", "brush-tip", "brush-tip-delete", "-", "pattern-make", "pattern-delete", "-", "brush-reset") },
    { title: tr("Swatches"), items: list("swatch-add", "swatch-remove", "swatches-reset", "-", "swatches-open", "swatches-save") },
    ...list("-", "clone-source", "font-add", "-", "colors-swap", "colors-reset", "-", "shortcuts", "typed-keys"),
  ] },
  { title: tr("Image"), items: [{ title: tr("Adjustments"), items: ADJUSTMENTS }, ...list("auto-levels", "auto-contrast", "auto-color", "match-colors", "-", "image-size", "canvas-size", "crop-selection"),
    { title: tr("Color depth"), items: list("bits-8", "bits-16") },
    { title: tr("Slices"), items: list("slice-selection", "slices-guides", "slice-change", "-", "slices-clear") },
    { title: tr("Turn image"), items: list("rotate-right", "rotate-left", "rotate-half", "-", "flip-image-h", "flip-image-v") }] },
  { title: tr("Layer"), items: [
    ...list("layer-add"),
    { title: tr("New adjustment layer"), items: ADJUSTMENTS },
    { title: tr("New fill layer"), items: [{ id: "add-fill-color", text: tr("Color") }, { id: "add-fill-gradient", text: tr("Gradient") }, { id: "add-fill-pattern", text: tr("Pattern") }] },
    ...list("text-add"),
    { title: tr("Text"), items: [{ id: "text-shape", text: tr("Turn into shape") }] },
    ...list("layer-duplicate", "selection-copy", "selection-cut", "layer-delete", "-", "rename", "toggle-visible", "-"),
    { title: tr("Layer style"), items: [
      { id: "style-shadow", text: tr("Shadow") }, { id: "style-glow", text: tr("Glow") }, { id: "style-stroke", text: tr("Outline") }, { id: "style-overlay", text: tr("Color overlay") },
      { id: "style-inner_shadow", text: tr("Inner shadow") }, { id: "style-inner_glow", text: tr("Inner glow") }, { id: "style-bevel", text: tr("Bevel") }, { id: "style-gradient", text: tr("Gradient overlay") }, { id: "style-pattern", text: tr("Pattern overlay") },
      ...list("-", "style-copy", "style-paste", "style-clear", "-", "style-save", "style-use", "style-manage", "style-open"),
    ] },
    { title: tr("Mask"), items: list("mask-add", "mask-delete", "-", "mask-toggle", "mask-edit") },
    ...list("layer-clip", "rasterize", "-", "layer-group", "layer-out"),
    { title: tr("Arrange"), items: list("layer-up", "layer-down", "-", "nudge") },
    { title: tr("Align"), items: list("align-left", "align-center", "align-right", "-", "align-top", "align-middle", "align-bottom", "-", "distribute-horizontal", "distribute-vertical") },
    { title: tr("Lock"), items: list("toggle-lock", "-", "lock-alpha", "lock-pixels", "lock-position") },
    { title: tr("Choose and link"), items: list("choose-all", "choose-one", "-", "layer-link", "layer-unlink", "layer-label", "layer-time") },
    { title: tr("Versions"), items: list("version-save", "version-switch") },
    ...list("-", "merge-down", "merge-group", "merge-copy", "flatten"),
  ] },
  { title: tr("Select"), items: list("select-all", "select-exact", "select-none", "select-invert", "-", "select-subject", "select-hue", "select-lightness", "select-layer", "select-mask", "-", "select-grow", "select-shrink", "select-border", "select-feather", "select-smooth", "select-refine", "-", "select-move", "select-transform", "select-paint", "-", "select-save", "select-load") },
  { title: tr("Filter"), items: [
    ...list("filter-last", "keep-filters", "-"),
    { title: tr("Blur"), items: list("filter-gaussian_blur", "filter-motion_blur", "filter-box_blur", "filter-surface_blur", "filter-radial_blur", "filter-lens_blur") },
    { title: tr("Noise"), items: list("filter-noise", "filter-reduce_noise", "filter-median") },
    { title: tr("Stylize"), items: list("filter-emboss", "filter-find_edges", "filter-drawn_edges", "filter-oil", "-", "filter-pixelate", "filter-halftone", "filter-dither") },
    { title: tr("Distort"), items: list("filter-twirl", "filter-pinch", "filter-spherize", "filter-wave", "filter-ripple", "filter-polar", "-", "filter-lens", "filter-offset") },
    { title: tr("Sharpen"), items: list("filter-sharpen", "filter-smart_sharpen", "filter-high_pass") },
    ...list("filter-texture", "filter-shadows_highlights", "filter-kernel", "-", "filters-apply"),
    { title: tr("Filter mask"), items: list("filter-mask-add", "filter-mask-delete", "-", "filter-mask-edit") },
  ] },
  { title: tr("View"), items: [...list("zoom-in", "zoom-out", "zoom-fit", "zoom-100", "-"),
    { title: tr("Turn view"), items: list("view-turn-right", "view-turn-left", "-", "view-turn-back") },
    ...list("-", "rulers", "guides", "grid", "snap", "-", "guide-add", "guide-change", "guides-clear", "grid-size", "-"),
    { title: tr("Appearance"), items: [{ id: "look-system", text: tr("Like the system") }, { id: "look-dark", text: tr("Dark") }, { id: "look-light", text: tr("Light") }] },
    { title: tr("Language"), items: [{ id: "language-own", text: tr("Like the browser") }, { id: "language-en", text: "English" }, { id: "language-de", text: "Deutsch" }] },
  ] },
  { title: tr("Window"), items: list("panel-navigator", "panel-info", "panel-history", "-", "panel-color", "panel-swatches", "panel-brush", "panel-histogram", "panel-properties", "panel-layers") },
  { title: tr("Help"), items: list("find", "docs") },
];
