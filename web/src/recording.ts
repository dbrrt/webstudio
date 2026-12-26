/** Recordings: what is in them, and how they are played. The interface and the command-line tool share this. */
import type { Doc } from "./engine.ts";
import { tr } from "./i18n.ts";

export type Params = Record<string, unknown>;
export interface Step {
  name: string;
  /** Layers are written as `Ref`, because their numbers differ between documents. */
  params: Params;
}
export interface Recording {
  name: string;
  steps: Step[];
}
/** The chosen layer, the one chosen at the start, the n-th that the recording has made, or the topmost with a name. */
export type Ref = { layer: "active" | "first" } | { made: number } | { named: string };

export const VERSION = 1;
const KEYS = ["id", "layer", "parent", "above", "from"];
const LISTS = ["ids", "also"];
/** Commands that do not change a document, or that change which one is open. */
export const session = (name: string) => /^(history\.|document\.(create|activate|close)$)/.test(name);
const object = (v: unknown): v is Params => typeof v === "object" && v !== null && !Array.isArray(v);

/** Applies `f` to every place where a command names a layer. */
export function layers(params: Params, f: (v: unknown) => unknown): Params {
  const out: Params = {};
  for (const [k, v] of Object.entries(params))
    if (LISTS.includes(k) && Array.isArray(v)) out[k] = v.map(f);
    else if (k === "steps" && Array.isArray(v)) out[k] = v.map((s) => (object(s) && object(s.params) ? { ...s, params: layers(s.params, f) } : s));
    else out[k] = k === "brush" && object(v) ? layers(v, f) : KEYS.includes(k) ? f(v) : v;
  return out;
}

/** Adds the layers of a document that were not there before, in the order in which they were made. */
export const grown = (made: number[], first: Set<number>, doc: Doc | null) =>
  [...made, ...(doc?.layers ?? []).map((l) => l.id).filter((id) => !first.has(id) && !made.includes(id)).sort((a, b) => a - b)];

/** Whether the fonts have to be there before it is played. */
export const needsFonts = (r: Recording) => r.steps.some((s) => /text$/.test(s.name));

/** What stopped a recording: the step, counted from 0, and the name of a layer that is not there. */
export interface Stop {
  step: number;
  missing: string | null;
}

/**
 * Runs every step on the open document. `change` makes one and returns whether that worked. Returns null at the
 * end, or where it stopped. The steps before that are still there then.
 */
export async function play(r: Recording, doc: () => Doc, change: (name: string, params: Params) => Promise<boolean>): Promise<Stop | null> {
  const { layer: chosen, layers: before } = doc();
  const first = new Set(before.map((l) => l.id));
  let made: number[] = [];
  for (const [step, { name, params }] of r.steps.entries()) {
    const now = doc();
    made = grown(made, first, now);
    let missing: string | null = null;
    const ready = layers(params, (v) => {
      if (!object(v)) return v;
      if ("made" in v) return made[Number(v.made)] ?? 0;
      if (!("named" in v)) return v.layer === "first" ? chosen : now.layer;
      const found = now.layers.findLast((l) => l.name === v.named);
      if (!found) missing = String(v.named);
      return found?.id ?? 0;
    });
    if (missing !== null || !(await change(name, ready))) return { step, missing };
  }
  return null;
}

/** Reads a file of recordings. The engine checks the values of each step when it is played. */
export function parse(text: string, known: (command: string) => boolean): Recording[] {
  const bad = new Error(tr("This is not a file of WebStudio recordings, or it is damaged."));
  let v: unknown;
  try {
    v = JSON.parse(text);
  } catch {
    throw bad;
  }
  if (!object(v) || !Array.isArray(v.recordings)) throw bad;
  if (v.webstudio_recordings !== VERSION) throw new Error(tr("This recording was made with another version of WebStudio."));
  return v.recordings.map((r: unknown) => {
    if (!object(r) || typeof r.name !== "string" || !r.name || r.name.length > 255 || !Array.isArray(r.steps)) throw bad;
    const steps = r.steps.map((s: unknown): Step => {
      if (!object(s) || typeof s.name !== "string" || !object(s.params)) throw bad;
      if (!known(s.name) || session(s.name)) throw new Error(tr`This recording has a step that cannot be played here: ${s.name.slice(0, 60)}.`);
      return { name: s.name, params: s.params };
    });
    return { name: r.name, steps };
  });
}
