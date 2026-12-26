/** The language of the interface. English is written in the code, and other languages are looked up by it. */
import { GERMAN } from "./german.ts";

export const LANGUAGES = { en: "English", de: "Deutsch" } as const;
export type Language = keyof typeof LANGUAGES;

const isLanguage = (v: unknown): v is Language => typeof v === "string" && Object.hasOwn(LANGUAGES, v);

/** The language that was chosen, or null for that of the browser. */
export function chosenLanguage(): Language | null {
  try {
    const v = globalThis.localStorage?.getItem("language");
    return isLanguage(v) ? v : null;
  } catch {
    return null;
  }
}

/** Takes effect when the page loads the next time. Returns whether the browser keeps it. */
export function chooseLanguage(v: Language | null): boolean {
  try {
    if (v) localStorage.setItem("language", v);
    else localStorage.removeItem("language");
    return true;
  } catch {
    return false;
  }
}

function start(): Language {
  // Outside of a page, for example on the command line, texts are English.
  if (typeof document === "undefined") return "en";
  const own = navigator.languages.map((l) => l.slice(0, 2).toLowerCase()).find(isLanguage);
  return chosenLanguage() ?? own ?? "en";
}

export const language = start();
export const words: Record<string, string> = language === "de" ? GERMAN : {};

/** What the text is called in the dictionary: values are numbered, as in “Delete {0}”. */
export const keyOf = (parts: readonly string[]) => parts.reduce((all, part, i) => `${all}{${i - 1}}${part}`);

/** Translates a text, written as tr("Delete") or, with values in it, as tr`Delete ${name}`. */
export function tr(text: string | TemplateStringsArray, ...values: unknown[]): string {
  const key = typeof text === "string" ? text : keyOf(text);
  const found = Object.hasOwn(words, key) ? words[key]! : key;
  return typeof text === "string" ? found : found.replace(/\{(\d)\}/g, (_, i) => String(values[Number(i)]));
}

/** A number as people write it in this language. */
export const digits = (v: number, places: number) => v.toLocaleString(language, { minimumFractionDigits: places, maximumFractionDigits: places, useGrouping: false });

/** The name of something that the code calls, for example, color_dodge. */
export const named = (id: string) => tr((id[0]!.toUpperCase() + id.slice(1)).replaceAll("_", " "));
