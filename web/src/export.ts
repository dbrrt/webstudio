/** Makes files from the document: the whole image, layers, slices, or a sheet of them. */
import { baseOf, EngineError, type Doc, type Engine, type JobOptions } from "./engine.ts";
import { fromHex } from "./color.ts";
import { canWrite, encode } from "./images.ts";
import { tr } from "./i18n.ts";

export const TYPES = {
  png: { title: tr("PNG"), mime: "image/png", end: "png" },
  jpeg: { title: tr("JPEG"), mime: "image/jpeg", end: "jpg" },
  webp: { title: tr("WebP"), mime: "image/webp", end: "webp" },
  avif: { title: tr("AVIF"), mime: "image/avif", end: "avif" },
  gif: { title: tr("GIF"), mime: "image/gif", end: "gif" },
  tiff: { title: tr("TIFF"), mime: "image/tiff", end: "tif" },
  psd: { title: tr("PSD (with layers)"), mime: "image/vnd.adobe.photoshop", end: "psd" },
  svg: { title: tr("SVG (sharp shapes)"), mime: "image/svg+xml", end: "svg" },
} as const;
export type FileType = keyof typeof TYPES;
export const typesOf = (kind: "layers" | "paths") =>
  kind === "paths" ? { svg: TYPES.svg, png: TYPES.png } : Object.fromEntries(Object.entries(TYPES).filter(([type]) => type !== "svg")) as typeof TYPES;
export const WHAT = { image: tr("The whole image"), layers: tr("Each layer as a file"), slices: tr("Each slice as a file"), sheet: tr("All layers side by side") } as const;

export interface Settings {
  type: FileType;
  what: keyof typeof WHAT;
  /** In percent. */
  scale: number;
  quality: number;
  /** Behind transparent areas, for formats without transparency. */
  fill: string;
  trim: boolean;
  /** Pixels between the pictures on a sheet. */
  gap: number;
  /** Whether photo information goes into the file. */
  info: boolean;
  location: boolean;
  frames: boolean;
  delay: number;
  loop: boolean;
  dither: boolean;
  /** Whether files keep the 16 bits of a document that has them. */
  deep: boolean;
}
export const START: Settings = { type: "png", what: "image", scale: 100, quality: 90, fill: "#ffffff", trim: true, gap: 2, info: true, location: false, frames: true, delay: 100, loop: true, dither: true, deep: true };
const LIMITS: Partial<Record<keyof Settings, [number, number]>> = { scale: [1, 400], quality: [1, 100], gap: [0, 200], delay: [20, 655350] };

/** These hold the whole document and always have its size. */
export const layered = (type: FileType) => type === "psd" || type === "svg";
export const informed = (s: Settings) => s.what === "image" && (s.type === "png" || s.type === "jpeg" || s.type === "webp");

/** Formats that can hold 16 bits for each channel. */
export const fine = (s: Settings) => s.what !== "sheet" && (s.type === "png" || s.type === "tiff" || s.type === "psd");

/** Takes the settings out of stored data. What is missing or wrong stays as it is at the start. */
export function readSettings(from: unknown): Settings {
  const s: Record<string, unknown> = { ...START };
  if (from && typeof from === "object") for (const [k, v] of Object.entries(from)) {
    if (!(k in START) || typeof v !== typeof s[k]) continue;
    const limit = LIMITS[k as keyof Settings];
    if (limit && !(Number(v) >= limit[0] && Number(v) <= limit[1])) continue;
    if (k === "type" && !Object.hasOwn(TYPES, v as string)) continue;
    if (k === "what" && !Object.hasOwn(WHAT, v as string)) continue;
    if (k === "fill" && !/^#[0-9a-f]{6}$/i.test(v as string)) continue;
    s[k] = v;
  }
  return s as unknown as Settings;
}

/** Turns names into file names that every system accepts, and that differ also where case does not count. */
export function fileNames(names: string[]): string[] {
  const used = new Set<string>();
  return names.map((name) => {
    let base = [...name.replace(/[\u0000-\u001f\u007f\\/:*?"<>|]+/g, "-").trim()].slice(0, 80).join("").replace(/^[. ]+|[. ]+$/g, "");
    if (!base) base = tr("Untitled");
    // Windows keeps these for devices.
    if (/^(con|prn|aux|nul|com\d|lpt\d)(\.|$)/i.test(base)) base = `_${base}`;
    let out = base;
    for (let n = 2; used.has(out.normalize().toLowerCase()); n++) out = `${base} ${n}`;
    used.add(out.normalize().toLowerCase());
    return out;
  });
}

const TABLE = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1;
  return n;
});
export function crc32(b: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < b.length; i++) c = TABLE[(c ^ b[i]!) & 255]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

/** Puts files into one ZIP file. Pictures are compressed already, so they are stored as they are. */
export function zip(files: { name: string; data: Uint8Array<ArrayBuffer> }[], date = new Date()): Blob {
  const parts: Uint8Array<ArrayBuffer>[] = [];
  const list: Uint8Array<ArrayBuffer>[] = [];
  const day = (Math.max(0, date.getFullYear() - 1980) << 9) | ((date.getMonth() + 1) << 5) | date.getDate();
  const time = (date.getHours() << 11) | (date.getMinutes() << 5) | (date.getSeconds() >> 1);
  const record = (name: Uint8Array, numbers: [2 | 4, number][]) => {
    const size = numbers.reduce((n, [bytes]) => n + bytes, 0);
    const out = new Uint8Array(size + name.length);
    const view = new DataView(out.buffer);
    let at = 0;
    for (const [bytes, v] of numbers) {
      if (bytes === 2) view.setUint16(at, v, true);
      else view.setUint32(at, v, true);
      at += bytes;
    }
    out.set(name, size);
    return out;
  };
  let at = 0;
  for (const f of files) {
    const name = new TextEncoder().encode(f.name);
    // Version 2, names in UTF-8, no compression.
    const same: [2 | 4, number][] = [[2, 20], [2, 0x800], [2, 0], [2, time], [2, day], [4, crc32(f.data)], [4, f.data.length], [4, f.data.length], [2, name.length], [2, 0]];
    const head = record(name, [[4, 0x04034b50], ...same]);
    list.push(record(name, [[4, 0x02014b50], [2, 20], ...same, [2, 0], [2, 0], [2, 0], [4, 0], [4, at]]));
    parts.push(head, f.data);
    at += head.length + f.data.length;
  }
  const size = list.reduce((n, l) => n + l.length, 0);
  if (at + size > 0xffffffff || files.length > 0xffff) throw new Error(tr("These files are too large for one ZIP file. Export fewer of them at a time."));
  const end = record(new Uint8Array(), [[4, 0x06054b50], [2, 0], [2, 0], [2, files.length], [2, files.length], [4, size], [4, at], [2, 0]]);
  return new Blob([...parts, ...list, end], { type: "application/zip" });
}

/** Places boxes in rows, high ones first, on a sheet that is about square. Returns their corners in the given order. */
export function pack(sizes: [number, number][], gap: number): { width: number; height: number; at: [number, number][] } {
  const area = sizes.reduce((n, [w, h]) => n + (w + gap) * (h + gap), 0);
  const most = Math.max(Math.ceil(Math.sqrt(area)), ...sizes.map(([w]) => w));
  const at: [number, number][] = sizes.map(() => [0, 0]);
  let [x, y, row, width, height] = [0, 0, 0, 0, 0];
  for (const i of sizes.map((_, i) => i).sort((a, b) => sizes[b]![1] - sizes[a]![1] || a - b)) {
    const [w, h] = sizes[i]!;
    if (x > 0 && x + w > most) [x, y, row] = [0, y + row + gap, 0];
    at[i] = [x, y];
    x += w + gap;
    row = Math.max(row, h);
    width = Math.max(width, x - gap);
    height = Math.max(height, y + h);
  }
  return { width, height, at };
}

/** The layers that become files: visible ones that are not inside a group or clipped to another one. */
export const separate = (doc: Doc) => doc.layers.filter((l) => !l.parent && l.visible && l.kind !== "adjustment" && !baseOf(doc, l));

export interface Made {
  blob: Blob;
  name: string;
  /** What is in it, for example its size in pixels. */
  about: string;
}

export async function make(engine: Engine, doc: Doc, name: string, s: Settings, progress: (part: number) => void): Promise<Made> {
  const { mime, end } = TYPES[s.type];
  if (s.type === "avif" && !(await canWrite(mime))) throw new Error(tr("This browser cannot write AVIF files. Choose WebP, which is also small."));
  const [title] = fileNames([name]) as [string];
  const scale = s.scale / 100;
  const one = async (options: JobOptions, progress: (part: number) => void) => {
    if (s.type === "jpeg" || s.type === "webp" || s.type === "avif") {
      const px = await engine.job("rgba", { ...options, progress, ...(s.type === "jpeg" ? { fill: fromHex(s.fill) } : {}) });
      return { size: px.size, data: new Uint8Array(await (await encode(new Uint8ClampedArray(px.buffer), ...px.size, mime, s.quality / 100)).arrayBuffer()) };
    }
    const data = await engine.job(s.type, { ...options, ...(fine(s) ? { bits: doc.bits === 16 && s.deep ? 16 : 8 } : {}), progress });
    return { size: data.size, data };
  };
  const pixels = ([w, h]: [number, number]) => `${w} × ${h} px`;

  if (s.what === "image" || layered(s.type)) {
    const animated = s.type === "gif" && s.frames;
    const out = await one(layered(s.type) ? {} : { scale, ...(animated ? { frames: true, delay: s.delay, loop: s.loop } : {}), ...(s.type === "gif" ? { dither: s.dither } : {}) }, progress);
    const data = doc.info !== null && informed(s) && s.info ? engine.addInfo(out.data, s.location) : out.data;
    return { blob: new Blob([data], { type: mime }), name: `${title}.${end}`, about: pixels(out.size) };
  }

  const items: { name: string; options: JobOptions }[] = s.what === "slices"
    ? doc.slices.map(({ name, ...area }) => ({ name, options: { area, scale } }))
    : separate(doc).map((l) => ({ name: l.name, options: { layer: l.id, scale, trim: s.trim } }));
  if (!items.length) throw new Error(s.what === "slices" ? tr("This document has no slices. Draw some with the slice tool first.") : tr("No layer is visible, so there is nothing to export."));
  const files: { name: string; data: Uint8Array<ArrayBuffer>; size: [number, number] }[] = [];
  let empty = 0;
  for (const [i, item] of items.entries()) {
    const part = (p: number) => progress((i + p) / items.length);
    try {
      // A sheet is put together from pixels.
      const made = s.what === "sheet" ? await engine.job("rgba", { ...item.options, progress: part }).then((data) => ({ data, size: data.size })) : await one(item.options, part);
      files.push({ name: item.name, ...made });
    } catch (e) {
      if (!(e instanceof EngineError && e.code === "NothingShown")) throw e;
      empty++;
    }
  }
  if (!files.length) throw new Error(tr("The visible layers are empty, so there is nothing to export."));
  const names = fileNames(files.map((f) => f.name));
  const without = empty ? ` ${empty === 1 ? tr("One empty layer was left out.") : tr`${empty} empty layers were left out.`}` : "";
  if (s.what !== "sheet") {
    return { blob: zip(files.map((f, i) => ({ name: `${names[i]}.${end}`, data: f.data }))), name: `${title}.zip`, about: (files.length === 1 ? tr("1 file in a ZIP file.") : tr`${files.length} files in a ZIP file.`) + without };
  }

  const { width, height, at } = pack(files.map((f) => f.size), s.gap);
  const sheet = new Uint8Array(width * height * 4);
  for (const [i, { data, size: [w, h] }] of files.entries()) {
    const [x, y] = at[i]!;
    for (let row = 0; row < h; row++) sheet.set(data.subarray(row * w * 4, (row + 1) * w * 4), ((y + row) * width + x) * 4);
  }
  if (s.type === "jpeg") cover(sheet, fromHex(s.fill));
  const image = s.type === "png" || s.type === "tiff" || s.type === "gif"
    ? await engine.encode(s.type, sheet, width, height, progress)
    : new Uint8Array(await (await encode(new Uint8ClampedArray(sheet.buffer), width, height, mime, s.quality / 100)).arrayBuffer());
  const areas = { image: `${title}.${end}`, width, height, areas: files.map((f, i) => ({ name: names[i], x: at[i]![0], y: at[i]![1], width: f.size[0], height: f.size[1] })) };
  return {
    blob: zip([{ name: `${title}.${end}`, data: image }, { name: `${title}.json`, data: new TextEncoder().encode(`${JSON.stringify(areas, null, 2)}\n`) }]),
    name: `${title}.zip`,
    about: (files.length === 1 ? tr`${pixels([width, height])} with 1 picture, and a list of its area.` : tr`${pixels([width, height])} with ${files.length} pictures, and a list of their areas.`) + without,
  };
}

function cover(px: Uint8Array, color: readonly number[]): void {
  for (let i = 0; i < px.length; i += 4) {
    const a = px[i + 3]!;
    for (let c = 0; c < 3; c++) px[i + c] = Math.round((px[i + c]! * a + color[c]! * (255 - a)) / 255);
    px[i + 3] = 255;
  }
}
