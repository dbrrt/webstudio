import { expect, test } from "bun:test";
import { Glob } from "bun";
import { parse } from "svelte/compiler";
import { LABELS, MODES } from "./engine.ts";
import { GERMAN } from "./german.ts";
import { keyOf, tr } from "./i18n.ts";

const root = import.meta.dir;
const web = `${root}/..`;
const engine = `${root}/../../engine/src`;
const TEXT = ["label", "title", "placeholder", "aria-label", "text", "alt"];
/** Not texts: names of keys, files, fonts and errors, and the languages themselves. */
const NOT_TEXT = /^(#version[^]*|English|Deutsch|WebStudio|PhotoFool|VectorFool|SoundFool|FilmFool|FigFool|TextureFool|Docs|Layers|Paths|Liberation.*|GIMP Palette|Columns: 0|Shader error|Program error|Color \$\{|.*\b(url|matchMedia)\(.*|:scope .*|\(?px\)?|linear-gradient.*)$/;

interface Found { keys: Set<string>; bare: string[] }

/** Every text that is translated, and those that should be. */
async function interfaceTexts(): Promise<Found> {
  const [keys, bare] = [new Set<string>(), [] as string[]];
  const files = ["src", "home", "layers", "paths", "sound", "film", "fig", "texture"].flatMap((dir) => [...new Glob("**/*.{ts,svelte}").scanSync(`${web}/${dir}`)].map((file) => `${dir}/${file}`));
  for (const file of files.filter((f) => !/\.test\.ts$|\/(german|shaders|icons|gpu)\.ts$/.test(f))) {
    const code = await Bun.file(`${web}/${file}`).text();
    const tree = parse(file.endsWith(".ts") ? `<script lang="ts">\n${code}\n</script>` : code, { modern: true });
    const report = (s: string) => /\p{L}{2}/u.test(s) && !NOT_TEXT.test(s.trim()) && bare.push(`${file}: ${s.trim()}`);
    const walk = (x: any, attribute = "", wrapped = false): void => {
      if (!x || typeof x !== "object") return;
      if (Array.isArray(x)) return x.forEach((y) => walk(y, attribute, wrapped));
      const { type } = x;
      if (/^(TS(?!As|NonNull|Satisfies)|Import|Comment|Line$|Block$)/.test(type ?? "")) return;
      if (type === "Text" && (!attribute || TEXT.includes(attribute))) report(x.data);
      // A sentence, which has a capital letter, a space and no signs of code.
      if (type === "Literal" && typeof x.value === "string" && !wrapped && /^[A-Z“][^<>{}\n]* [^<>{}\n]*$/.test(x.value)) report(x.value);
      if (type === "TemplateElement" && !wrapped && /(^|[.“] ?)[A-Z][a-z]+ [a-z]+|[a-z]{2,} [a-z]{2,}/.test(x.value.cooked)) report(x.value.cooked);
      const direct = (type === "CallExpression" && x.callee.name === "tr") || (type === "TaggedTemplateExpression" && x.tag.name === "tr");
      if (type === "CallExpression" && direct && x.arguments[0].type === "Literal") keys.add(x.arguments[0].value);
      if (type === "TaggedTemplateExpression" && direct) keys.add(keyOf(x.quasi.quasis.map((q: any) => q.value.cooked)));
      for (const [k, v] of Object.entries(x)) {
        if (["loc", "css", "metadata", "comments", "leadingComments", "trailingComments"].includes(k)) continue;
        // The name of a field; where it is shown, it is translated.
        if (type === "Property" && k === "key") continue;
        // Texts inside of the values of a template are looked at by themselves.
        walk(v, type === "Attribute" ? x.name : attribute, direct || (wrapped && k === "quasis"));
      }
    };
    walk([tree.instance?.content, tree.module?.content, tree.fragment]);
  }
  return { keys, bare };
}

/** What the engine sends in English, and the names that it gives. */
async function engineTexts(): Promise<Set<string>> {
  const keys = new Set<string>();
  const all = (await Promise.all([...new Glob("**/*.zig").scanSync(engine)].filter((f) => !/tests?\.zig$/.test(f)).map((f) => Bun.file(`${engine}/${f}`).text()))).join("\n");
  for (const pattern of [/command\("[^"]+", "([^"]+)"/g, /error\.\w+(?:, error\.\w+)* => "([^"]+)"/g, /\.add\("([^"]+)"\)/g, /doc\.word\("([^"]+)"\)/g, /doc\.word\(if \(\w+\) "([^"]+)" else "([^"]+)"\)/g, /pub const ignored = "([^"]+)"/g, /\.commit\(d, "([^"]+)"/g, /label = "([^"]+)"/g])
    for (const [, ...found] of all.matchAll(pattern)) for (const k of found) keys.add(k);
  const strokes = all.slice(all.indexOf(".paint => if (s.brush.erase)")).split("};")[0]!;
  for (const [, k] of strokes.matchAll(/"([^"]+)"/g)) keys.add(k!);
  return keys;
}

const sentence = (s: string) => (s[0]!.toUpperCase() + s.slice(1)).replaceAll("_", " ");
/** Names that are made from what the code calls something. */
const NAMES = [...MODES, ...LABELS, "adjustment", "group", "navigator", "info", "history", "color", "swatches", "brush", "histogram", "properties", "layers"].map(sentence);

test("every text of the interface has a translation, and none is left over", async () => {
  const { keys, bare } = await interfaceTexts();
  expect(bare).toEqual([]);
  const actions = await Bun.file(`${root}/actions.ts`).text();
  const adjustments = [...actions.slice(actions.indexOf("NEW_ADJUSTMENTS")).split("\n};")[0]!.matchAll(/^  (?:"([^"]+)"|(\w+)): \{/gm)].map((m) => m[1] ?? m[2]!);
  const all = new Set([...keys, ...(await engineTexts()), ...NAMES, ...adjustments, "red", "green", "blue", "Screens", "Print", "Portraits", "Soft photos"]);
  if (process.env.LIST_TEXTS) await Bun.write(process.env.LIST_TEXTS, JSON.stringify([...all], null, 1));
  expect([...all].filter((k) => !Object.hasOwn(GERMAN, k)).sort()).toEqual([]);
  expect(Object.keys(GERMAN).filter((k) => !all.has(k)).sort()).toEqual([]);
  // Reads the whole source, which takes a while on a busy computer.
}, 30000);

test("translations keep every value and every special sign", () => {
  const wrong = Object.entries(GERMAN).filter(([en, de]) => {
    const values = (s: string) => [...s.matchAll(/\{\d\}/g)].map(String).sort().join();
    const ends = (s: string) => /[.?…:]?$/.exec(s.trim())![0];
    return !de.trim() || values(en) !== values(de) || ends(en) !== ends(de) || /^\s/.test(en) !== /^[\s,]/.test(de);
  });
  expect(wrong).toEqual([]);
});

test("texts are English outside of a page, and values go where they belong", () => {
  expect(tr("Undo")).toBe("Undo");
  expect(tr`Row ${3}, column ${"{0}"}`).toBe("Row 3, column {0}");
});
