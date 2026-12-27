/** The suite, its products, and the documentation. Names stay as they are in every language. */
import type { ProductKind as Kind } from "./app.svelte.ts";
import { root } from "./root.ts";

export const SUITE = { name: "WebStudio", path: "", icon: "icon.svg" } as const;
export const DOCS = { name: "Docs", path: "docs/", icon: "icon.svg" } as const;
export const PRODUCTS = [
  { kind: "layers" as const, name: "PhotoFool", path: "layers/", icon: "layers/layers.svg", local: "layers.svg" },
  { kind: "paths" as const, name: "VectorFool", path: "paths/", icon: "paths/paths.svg", local: "paths.svg" },
  { kind: "sound" as const, name: "SoundFool", path: "sound/", icon: "sound/sound.svg", local: "sound.svg" },
  { kind: "film" as const, name: "FilmFool", path: "film/", icon: "film/film.svg", local: "film.svg" },
  { kind: "fig" as const, name: "FigFool", path: "fig/", icon: "fig/fig.svg", local: "fig.svg" },
  { kind: "texture" as const, name: "TextureFool", path: "texture/", icon: "texture/texture.svg", local: "texture.svg" },
];

export const productOf = (kind: Kind) => PRODUCTS.find((p) => p.kind === kind)!;

/** A link from this page to a file at the site root, or to a product folder. */
export function href(path: string, here: Kind | "home" = "home"): string {
  if (here !== "home" && path === `${here}/`) return "./";
  const base = root();
  return base === "./" ? path || "./" : base + path;
}

export function iconHref(icon: string, here: Kind | "home" = "home"): string {
  const product = PRODUCTS.find((p) => p.icon === icon);
  if (product && here === product.kind) return product.local;
  return root() + icon;
}
