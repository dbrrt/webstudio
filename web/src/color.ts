export type Color = [number, number, number];

export const toHex = (c: Color) => `#${c.map((v) => v.toString(16).padStart(2, "0")).join("")}`;
export const fromHex = (v: string) => [1, 3, 5].map((i) => parseInt(v.slice(i, i + 2), 16)) as Color;

/** Reads what a person types, such as "#1af", "11aaff" or "#11AAFF", or returns null. */
export function readHex(text: string): Color | null {
  const t = text.trim().replace(/^#/, "");
  if (!/^([0-9a-f]{3}|[0-9a-f]{6})$/i.test(t)) return null;
  return fromHex(`#${t.length === 3 ? [...t].map((c) => c + c).join("") : t}`);
}

/** A hue in degrees, and two parts from 0 to 1. */
export type Triple = [hue: number, saturation: number, last: number];

const hueOf = ([r, g, b]: Color): number => {
  const [most, least] = [Math.max(r, g, b), Math.min(r, g, b)];
  const d = most - least;
  if (!d) return 0;
  const h = most === r ? (g - b) / d : most === g ? 2 + (b - r) / d : 4 + (r - g) / d;
  return ((h * 60) + 360) % 360;
};
/** Each channel is full for a third of the circle around its own hue, and falls to nothing a sixth further on both sides. */
const made = (h: number, chroma: number, least: number): Color =>
  [0, 120, 240].map((own) => {
    const away = Math.abs(((h - own + 540) % 360) - 180);
    return Math.round(255 * (least + chroma * Math.max(0, Math.min(1, 2 - away / 60))));
  }) as Color;

/** Hue, saturation and lightness. */
export function toHsl(c: Color): Triple {
  const [most, least] = [Math.max(...c) / 255, Math.min(...c) / 255];
  const l = (most + least) / 2;
  return [hueOf(c), most === least ? 0 : (most - least) / (1 - Math.abs(2 * l - 1)), l];
}
export function fromHsl([h, s, l]: Triple): Color {
  const chroma = (1 - Math.abs(2 * l - 1)) * s;
  return made(h, chroma, l - chroma / 2);
}

/** Hue, saturation and value, which the color wheel shows. */
export function toHsv(c: Color): Triple {
  const [most, least] = [Math.max(...c), Math.min(...c)];
  return [hueOf(c), most ? (most - least) / most : 0, most / 255];
}
export const fromHsv = ([h, s, v]: Triple): Color => made(h, v * s, v - v * s);
