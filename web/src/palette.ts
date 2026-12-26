/** Reads and writes palettes as .gpl files, a text format that many programs share. */
import type { Color } from "./color.ts";
import { tr } from "./i18n.ts";

export interface Swatch { name: string; color: Color }
export const MOST_SWATCHES = 1000;

export function writePalette(name: string, swatches: Swatch[]): string {
  const line = (t: string) => t.replace(/[\r\n\t]+/g, " ").trim();
  const row = ({ color, name: n }: Swatch) => `${color.map((v) => String(v).padStart(3)).join(" ")}\t${line(n)}`;
  return ["GIMP Palette", `Name: ${line(name)}`, "Columns: 0", "#", ...swatches.map(row), ""].join("\n");
}

export function readPalette(text: string): Swatch[] {
  const [first, ...lines] = text.replace(/^\uFEFF/, "").split(/\r\n|\r|\n/);
  if (first?.trim() !== "GIMP Palette") throw new Error(tr("This is not a palette file, or it is damaged."));
  const all: Swatch[] = [];
  for (const line of lines) {
    if (!line.trim() || /^\s*#/.test(line) || /^(Name|Columns):/i.test(line)) continue;
    const m = /^\s*(\d+)\s+(\d+)\s+(\d+)(?:\s+(.*))?$/.exec(line);
    const color = m?.slice(1, 4).map(Number) as Color | undefined;
    if (!m || !color || color.some((v) => v > 255)) throw new Error(tr("This palette is damaged."));
    if (all.length === MOST_SWATCHES) throw new Error(tr`A palette can have ${MOST_SWATCHES} colors.`);
    all.push({ color, name: (m[4] ?? "").trim().slice(0, 100) });
  }
  if (!all.length) throw new Error(tr("This palette has no colors."));
  return all;
}
