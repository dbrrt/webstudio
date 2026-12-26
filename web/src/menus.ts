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
  { id: "add-exposure", text: "Exposure" },
  "-",
  { id: "add-warmth-and-tint", text: "Warmth and tint" },
  { id: "add-vibrance", text: "Vibrance" },
  { id: "add-photo-filter", text: "Photo filter" },
  { id: "add-channel-mixer", text: "Channel mixer" },
  { id: "add-color-balance", text: "Color balance" },
  { id: "add-black-and-white", text: "Black and white" },
  "-",
  { id: "add-invert", text: "Invert" },
  { id: "add-posterize", text: "Posterize" },
  { id: "add-threshold", text: "Threshold" },
  { id: "add-gradient-map", text: "Gradient map" },
  { id: "add-lookup", text: "Color lookup table" },
];

export const MENUS: Menu[] = [
  { title: "File", items: [
    ...list("new", "open", "-", "close", "save", "-", "export", "place", "-"),
    { title: "Recordings", items: list("record", "play", "play-files", "-", "recording-open", "recording-manage") },
  ] },
  { title: "Edit", items: [
    ...list("undo", "redo", "clear-history", "-", "fill", "fill-back", "fill-pattern", "gradient", "clear", "-"),
    { title: "Transform", items: list("transform", "transform-handles", "distort", "bend", "scale-content", "-", "flip-h", "flip-v") },
    { title: "Brushes", items: list("brush-save", "brush-manage", "brush-open", "-", "brush-tip", "brush-tip-delete", "-", "pattern-make", "pattern-delete", "-", "brush-reset") },
    { title: "Swatches", items: list("swatch-add", "swatch-remove", "swatches-reset", "-", "swatches-open", "swatches-save") },
    ...list("-", "clone-source", "font-add", "-", "colors-swap", "colors-reset", "-", "shortcuts", "typed-keys"),
  ] },
  { title: "Image", items: [{ title: "Adjustments", items: ADJUSTMENTS }, ...list("auto-levels", "auto-contrast", "auto-color", "match-colors", "-", "image-size", "canvas-size", "crop-selection"),
    { title: "Color depth", items: list("bits-8", "bits-16") },
    { title: "Slices", items: list("slice-selection", "slices-guides", "slice-change", "-", "slices-clear") },
    { title: "Turn image", items: list("rotate-right", "rotate-left", "rotate-half", "-", "flip-image-h", "flip-image-v") }] },
  { title: "Layer", items: [
    ...list("layer-add"),
    { title: "New adjustment layer", items: ADJUSTMENTS },
    { title: "New fill layer", items: [{ id: "add-fill-color", text: "Color" }, { id: "add-fill-gradient", text: "Gradient" }, { id: "add-fill-pattern", text: "Pattern" }] },
    ...list("text-add", "shape-add"),
    { title: "Text", items: [{ id: "text-path", text: "Put on path" }, { id: "text-shape", text: "Turn into shape" }] },
    { title: "Shapes", items: [{ id: "shape-join", text: "Join" }, { id: "shape-subtract", text: "Cut out" }, { id: "shape-intersect", text: "Overlap only" }, { id: "shape-exclude", text: "Without the overlap" }, "-", { id: "shape-path", text: "Turn into path" }] },
    ...list("layer-duplicate", "selection-copy", "selection-cut", "layer-delete", "-", "rename", "toggle-visible", "-"),
    { title: "Layer style", items: [
      { id: "style-shadow", text: "Shadow" }, { id: "style-glow", text: "Glow" }, { id: "style-stroke", text: "Outline" }, { id: "style-overlay", text: "Color overlay" },
      { id: "style-inner_shadow", text: "Inner shadow" }, { id: "style-inner_glow", text: "Inner glow" }, { id: "style-bevel", text: "Bevel" }, { id: "style-gradient", text: "Gradient overlay" }, { id: "style-pattern", text: "Pattern overlay" },
      ...list("-", "style-copy", "style-paste", "style-clear", "-", "style-save", "style-use", "style-manage", "style-open"),
    ] },
    { title: "Mask", items: list("mask-add", "mask-delete", "-", "mask-toggle", "mask-edit") },
    ...list("layer-clip", "rasterize", "-", "layer-group", "layer-out"),
    { title: "Arrange", items: list("layer-up", "layer-down", "-", "nudge") },
    { title: "Align", items: list("align-left", "align-center", "align-right", "-", "align-top", "align-middle", "align-bottom", "-", "distribute-horizontal", "distribute-vertical") },
    { title: "Lock", items: list("toggle-lock", "-", "lock-alpha", "lock-pixels", "lock-position") },
    { title: "Choose and link", items: list("choose-all", "choose-one", "-", "layer-link", "layer-unlink", "layer-label", "layer-time") },
    { title: "Versions", items: list("version-save", "version-switch") },
    ...list("-", "merge-down", "merge-group", "merge-copy", "flatten"),
  ] },
  { title: "Select", items: list("select-all", "select-exact", "select-none", "select-invert", "-", "select-subject", "select-hue", "select-lightness", "select-layer", "select-mask", "-", "select-grow", "select-shrink", "select-border", "select-feather", "select-smooth", "select-refine", "-", "select-move", "select-transform", "select-paint", "-", "select-save", "select-load") },
  { title: "Filter", items: [
    ...list("filter-last", "keep-filters", "-"),
    { title: "Blur", items: list("filter-gaussian_blur", "filter-motion_blur", "filter-box_blur", "filter-surface_blur", "filter-radial_blur", "filter-lens_blur") },
    { title: "Noise", items: list("filter-noise", "filter-reduce_noise", "filter-median") },
    { title: "Stylize", items: list("filter-emboss", "filter-find_edges", "filter-drawn_edges", "filter-oil", "-", "filter-pixelate", "filter-halftone", "filter-dither") },
    { title: "Distort", items: list("filter-twirl", "filter-pinch", "filter-spherize", "filter-wave", "filter-ripple", "filter-polar", "-", "filter-lens", "filter-offset") },
    { title: "Sharpen", items: list("filter-sharpen", "filter-smart_sharpen", "filter-high_pass") },
    ...list("filter-texture", "filter-shadows_highlights", "filter-kernel", "-", "filters-apply"),
    { title: "Filter mask", items: list("filter-mask-add", "filter-mask-delete", "-", "filter-mask-edit") },
  ] },
  { title: "View", items: [...list("zoom-in", "zoom-out", "zoom-fit", "zoom-100", "-"),
    { title: "Turn view", items: list("view-turn-right", "view-turn-left", "-", "view-turn-back") },
    ...list("-", "rulers", "guides", "grid", "snap", "-", "guide-add", "guide-change", "guides-clear", "grid-size", "-"),
    { title: "Appearance", items: [{ id: "look-system", text: "Like the system" }, { id: "look-dark", text: "Dark" }, { id: "look-light", text: "Light" }] },
  ] },
  { title: "Window", items: list("panel-navigator", "panel-info", "panel-history", "-", "panel-color", "panel-swatches", "panel-brush", "panel-histogram", "panel-properties", "panel-layers") },
  { title: "Help", items: list("find") },
];
