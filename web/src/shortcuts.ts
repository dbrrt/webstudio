/** The rules for shortcuts, such as that no two actions share one. */
import { tr } from "./i18n.ts";
/** What a key event is called in shortcuts, or why it cannot be one. */
export function pressed(e: Pick<KeyboardEvent, "key" | "ctrlKey" | "metaKey" | "altKey" | "shiftKey">, mac: boolean): { keys: string } | { problem: string } | null {
  if (["Shift", "Control", "Alt", "Meta", "AltGraph", "CapsLock", "Dead"].includes(e.key)) return null;
  if (e.altKey) return { problem: tr("Shortcuts with Alt are kept for the browser and for typing.") };
  if (mac ? e.ctrlKey : e.metaKey) return { problem: tr("This key belongs to the system.") };
  const mod = mac ? e.metaKey : e.ctrlKey;
  const fixed = ["Escape", "Tab", "Enter", " ", "Backspace"].includes(e.key) || (/^Arrow/.test(e.key) && !e.shiftKey && !mod);
  if (fixed) return { problem: tr("This key already has a fixed use, such as moving in the view or closing a form.") };
  // For signs such as “?”, Shift is a part of typing them.
  const shift = e.shiftKey && (e.key.length > 1 || /^[a-z]$/i.test(e.key));
  return { keys: [...(mod ? ["Mod"] : []), ...(shift ? ["Shift"] : []), e.key.length === 1 ? e.key.toUpperCase() : e.key].join("+") };
}

/** Keys by action. Among those that a person changed, an empty text means none. */
type Normal = ReadonlyMap<string, string>;
export type Changed = Readonly<Record<string, string>>;

export function keysOf(normal: Normal, changed: Changed, id: string): string | undefined {
  const own = changed[id];
  if (own !== undefined) return own || undefined;
  const keys = normal.get(id);
  // A later version can give an action keys that a person chose for something else.
  return keys && !Object.values(changed).includes(keys) ? keys : undefined;
}

/** Gives an action keys, or none with an empty text. `from` is the action that lost them. */
export function assign(normal: Normal, changed: Changed, id: string, keys: string): { changed: Changed; from: string | undefined } {
  const from = keys ? [...new Set([...normal.keys(), ...Object.keys(changed)])].find((k) => k !== id && keysOf(normal, changed, k) === keys) : undefined;
  const next = { ...changed, ...(from ? { [from]: "" } : {}), [id]: keys };
  return { changed: Object.fromEntries(Object.entries(next).filter(([k, v]) => v !== (normal.get(k) ?? ""))), from };
}
