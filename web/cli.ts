#!/usr/bin/env bun
/** Plays recordings on files, without a browser. It uses the same engine, so the pixels are the same. */
import { mkdir, stat } from "node:fs/promises";
import { basename, extname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { Engine, EngineError, type Doc } from "./src/engine.ts";
import { fileNames } from "./src/export.ts";
import { needsFonts, parse, play, type Recording } from "./src/recording.ts";

const HELP = `Plays a recording on image files. Your files stay as they are.

  bun web/cli.ts recordings.json [options] files...

  --recording <name>   which recording, when the file has several
  --list               only shows the recordings in the file
  --as <format>        png (as it is without this), jpeg, webp, tiff, psd, svg or webstudio
  --quality <1-100>    for jpeg and webp; 90 without this
  --to <folder>        where the results go; this folder without this
  --font <file>        a font for text, .ttf or .otf; can be there several times
  --replace            replaces results that are there already
  --help               shows this

Recordings are made in the editor: File menu, Recordings, Record steps. Save them as a file under Manage recordings.
`;
const TYPES = { png: "png", jpeg: "jpg", webp: "webp", tiff: "tif", psd: "psd", svg: "svg", webstudio: "webstudio" } as const;
type Type = keyof typeof TYPES;

/** Something the person can put right. */
class Wrong extends Error {}

const built = join(import.meta.dir, "../dist");
const say = (text: string) => void process.stderr.write(`${text}\n`);

async function read(path: string): Promise<Uint8Array<ArrayBuffer>> {
  try {
    return new Uint8Array(await Bun.file(path).arrayBuffer());
  } catch (e) {
    throw new Wrong(`${path} cannot be read${(e as { code?: string }).code === "ENOENT" ? ", because it is not there" : ""}.`);
  }
}

/** Opens a file as a document, and returns what could not be kept. */
async function open(engine: Engine, bytes: Uint8Array<ArrayBuffer>, name: string): Promise<string[]> {
  const { format, width, height } = engine.probe(bytes);
  if (format !== "jpeg" && format !== "webp" && format !== "avif") return engine.open(bytes, name);
  let image: Uint8Array;
  try {
    // This keeps the color profile, which the engine follows then.
    image = await new Bun.Image(bytes, { maxPixels: width * height }).png({ compressionLevel: 1 }).bytes();
  } catch (e) {
    throw new Error((e as { code?: string }).code === "ERR_IMAGE_FORMAT_UNSUPPORTED" ? `This computer cannot read ${format.toUpperCase()} files here.` : "This image is damaged or incomplete, or has colors for print.");
  }
  return engine.open(image, name);
}

async function save(engine: Engine, type: Type, quality: number): Promise<Uint8Array | Blob> {
  if (type === "webstudio") return new Blob(await engine.native());
  if (type !== "jpeg" && type !== "webp") return engine.job(type, { ...(type === "svg" ? {} : { bits: 16 }) });
  // JPEG has no transparency.
  const image = new Bun.Image(await engine.job("png", type === "jpeg" ? { fill: [255, 255, 255] } : {}));
  return (type === "jpeg" ? image.jpeg({ quality }) : image.webp({ quality })).bytes();
}

/** Plays on the newest document. Returns why it stopped, or null. */
async function run(engine: Engine, r: Recording, titles: Map<string, string>): Promise<string | null> {
  let reason = "";
  const stop = await play(r, () => engine.state().active as Doc, async (name, params) => {
    try {
      return await engine.change(name, params, { coalesce: "play" });
    } catch (e) {
      if (!(e instanceof EngineError)) throw e;
      reason = e.message;
      return false;
    }
  });
  if (!stop) return null;
  const { step, missing } = stop;
  return `“${r.name}” stopped at step ${step + 1} of ${r.steps.length} (${titles.get(r.steps[step]!.name)}). ${missing === null ? reason : `There is no layer named “${missing}”.`}`;
}

async function main(): Promise<number> {
  let args;
  try {
    args = parseArgs({ args: Bun.argv.slice(2), allowPositionals: true, options: {
      recording: { type: "string" }, list: { type: "boolean" }, as: { type: "string", default: "png" }, quality: { type: "string", default: "90" },
      to: { type: "string", default: "." }, font: { type: "string", multiple: true, default: [] }, replace: { type: "boolean" }, help: { type: "boolean", short: "h" } } });
  } catch (e) {
    throw new Wrong((e as Error).message);
  }
  const { values: o, positionals: [source, ...files] } = args;
  if (o.help) {
    process.stdout.write(HELP);
    return 0;
  }
  if (!source) throw new Wrong("Name a file of recordings first.");
  if (!Object.hasOwn(TYPES, o.as)) throw new Wrong(`There is no format “${o.as}”. Choose ${Object.keys(TYPES).join(", ")}.`);
  const type = o.as as Type;
  const quality = Number(o.quality);
  if (!(Number.isInteger(quality) && quality >= 1 && quality <= 100)) throw new Wrong("The quality is a whole number from 1 to 100.");
  if (!(await Bun.file(join(built, "engine.wasm")).exists())) throw new Wrong("The engine is not built yet. Run: bun run build");

  const engine = await Engine.load(await read(join(built, "engine.wasm")));
  const titles = new Map(engine.commands().map((c) => [c.name, c.title]));
  let list: Recording[];
  try {
    list = parse(new TextDecoder().decode(await read(source)), (name) => titles.has(name));
  } catch (e) {
    throw e instanceof Wrong ? e : new Wrong(`${source}: ${(e as Error).message}`);
  }
  if (o.list) {
    for (const r of list) process.stdout.write(`${r.name} (${r.steps.length} ${r.steps.length === 1 ? "step" : "steps"})\n`);
    return 0;
  }
  const names = list.map((r) => `“${r.name}”`).join(", ");
  const recording = o.recording === undefined ? list[0] : list.find((r) => r.name === o.recording);
  if (!recording) throw new Wrong(list.length ? `${source} has no recording named “${o.recording}”, but ${names}.` : `${source} has no recordings.`);
  if (o.recording === undefined && list.length > 1) throw new Wrong(`${source} has several recordings. Choose one with --recording: ${names}.`);
  if (!files.length) throw new Wrong("Name the files to play it on.");

  for (const f of o.font) {
    try {
      engine.addFont(await read(f));
    } catch (e) {
      throw e instanceof Wrong ? e : new Wrong(`${f}: ${(e as Error).message}`);
    }
  }
  const fonts = async () => {
    for await (const f of new Bun.Glob("*.ttf").scan(join(built, "fonts"))) engine.addFont(await read(join(built, "fonts", f)));
  };
  let ready = needsFonts(recording);
  if (ready) await fonts();

  await mkdir(o.to, { recursive: true });
  const inputs = new Set(files.map((f) => resolve(f)));
  const results = fileNames(files.map((f) => basename(f, extname(f)))).map((n) => join(o.to, `${n}.${TYPES[type]}`));
  let good = 0;
  for (const [i, file] of files.entries()) {
    const to = results[i]!;
    try {
      if (inputs.has(resolve(to))) throw new Error(`The result would replace one of your files. Choose another folder with --to.`);
      if (!o.replace && (await stat(to).then(() => true, () => false))) throw new Error(`${to} is there already. Replace it with --replace, or choose another folder with --to.`);
      const lost = await open(engine, await read(file), basename(file, extname(file)));
      try {
        if (lost.length) say(`${file}: Some of it could not be kept. ${lost.join(" ")}`);
        // Text in the file itself also needs them, once it changes.
        if (!ready && engine.state().active!.layers.some((l) => l.text)) {
          ready = true;
          await fonts();
        }
        const stopped = await run(engine, recording, titles);
        if (stopped) throw new Error(stopped);
        await Bun.write(to, await save(engine, type, quality));
      } finally {
        engine.command("document.close", { id: engine.state().active!.id });
      }
      process.stdout.write(`${to}\n`);
      good++;
    } catch (e) {
      say(`${file}: ${(e as Error).message}`);
    }
  }
  if (files.length > 1 || good < files.length) say(`${good} of ${files.length} images were saved.`);
  return good === files.length ? 0 : 1;
}

try {
  process.exit(await main());
} catch (e) {
  if (!(e instanceof Wrong)) throw e;
  say(`${e.message}\nSee: bun web/cli.ts --help`);
  process.exit(2);
}
