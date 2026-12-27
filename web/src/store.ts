/** Browser storage that belongs to one product. Language stays shared across the suite. */
import type { Kind } from "./app.svelte.ts";

let prefix = "photofool:";

export function useStore(kind: Kind): void {
  prefix = kind === "paths" ? "vectorfool:" : "photofool:";
}

export function readStore(key: string): string | null {
  try {
    return globalThis.localStorage?.getItem(prefix + key) ?? null;
  } catch {
    return null;
  }
}

export function writeStore(key: string, value: string): void {
  localStorage.setItem(prefix + key, value);
}

export function dropStore(key: string): void {
  localStorage.removeItem(prefix + key);
}
