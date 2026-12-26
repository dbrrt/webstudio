/** The styles of single letters. Positions count characters, as in the engine, and not UTF-16 units. */
import type { Text, TextSpan } from "./engine.ts";

export type Look = Pick<Text, "font" | "size" | "color">;
const KEYS = ["font", "size", "color"] as const;

export const characters = (text: string, units = text.length): number => [...text.slice(0, units)].length;

const same = (a: unknown, b: unknown): boolean => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

/** Spans without styles are left out, and equal neighbors become one. */
function tidy(spans: TextSpan[]): TextSpan[] {
  const out: TextSpan[] = [];
  for (const s of spans) {
    if (s.to <= s.from || KEYS.every((k) => s[k] == null)) continue;
    const last = out.at(-1);
    if (last && last.to === s.from && KEYS.every((k) => same(last[k], s[k]))) out[out.length - 1] = { ...last, to: s.to };
    else out.push(s);
  }
  return out;
}

/** The text with other styles from one character to another, or everywhere if that covers all of it. */
export function restyle(text: Text, from: number, to: number, change: Partial<Look>): Text {
  const count = characters(text.text);
  const none = Object.fromEntries(Object.keys(change).map((k) => [k, null]));
  if (from >= to || (from <= 0 && to >= count)) return { ...text, ...change, styles: tidy(text.styles.map((s) => ({ ...s, ...none }))) };
  const spans: TextSpan[] = [];
  let at = from;
  for (const s of text.styles) {
    if (s.to <= from || s.from >= to) {
      if (s.from >= to && at < to) at = (spans.push({ from: at, to, ...change }), to);
      spans.push(s);
      continue;
    }
    if (s.from < from) spans.push({ ...s, to: from });
    if (s.from > at) spans.push({ from: at, to: s.from, ...change });
    at = Math.min(s.to, to);
    spans.push({ ...s, from: Math.max(s.from, from), to: at, ...change });
    if (s.to > to) spans.push({ ...s, from: to });
  }
  if (at < to) spans.push({ from: at, to, ...change });
  // What equals the rest of the text needs no style.
  return { ...text, styles: tidy(spans.map((s) => Object.fromEntries(Object.entries(s).map(([k, v]) => [k, KEYS.includes(k as "font") && same(v, text[k as "font"]) ? null : v])) as unknown as TextSpan)) };
}

/** The text after typing. New letters look like the one before them. */
export function retype(text: Text, next: string): Text {
  const [a, b] = [[...text.text], [...next]];
  const most = Math.min(a.length, b.length);
  let start = 0;
  while (start < most && a[start] === b[start]) start++;
  let end = 0;
  while (end < most - start && a[a.length - 1 - end] === b[b.length - 1 - end]) end++;
  const [cut, grown] = [a.length - end, b.length - a.length];
  const styles = text.styles.map((s) => ({
    ...s,
    from: s.from >= cut && s.from > start ? s.from + grown : s.from >= start && start > 0 && s.from > 0 ? Math.max(s.from, cut) + grown : s.from,
    to: s.to >= cut && s.to >= start ? s.to + grown : Math.min(s.to, start),
  }));
  return { ...text, text: next, styles: tidy(styles.map((s) => ({ ...s, from: Math.min(s.from, b.length), to: Math.min(s.to, b.length) }))) };
}

/** The style of some letters, with `null` for what differs between them. */
export function lookOf(text: Text, from: number, to: number): { [K in keyof Look]: Look[K] | null } {
  const looks: Look[] = [];
  let at = from;
  for (const s of text.styles) {
    if (s.to <= from || s.from >= to) continue;
    if (s.from > at) looks.push(text);
    looks.push({ font: s.font ?? text.font, size: s.size ?? text.size, color: s.color ?? text.color });
    at = s.to;
  }
  if (at < to || !looks.length) looks.push(text);
  const one = <K extends keyof Look>(k: K) => (looks.every((l) => same(l[k], looks[0]![k])) ? looks[0]![k] : null);
  return { font: one("font"), size: one("size"), color: one("color") };
}
