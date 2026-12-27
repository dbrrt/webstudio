/** Bundles the suite into dist/ and generates a service worker that caches this exact build. */
import { cp, mkdir, readdir, rename, rm } from "node:fs/promises";
import { join, relative } from "node:path";
import { svelte } from "./svelte-plugin.ts";

const root = join(import.meta.dir, "..");
const dist = join(root, "dist");
await rm(dist, { recursive: true, force: true });
await mkdir(join(dist, "layers"), { recursive: true });
await mkdir(join(dist, "paths"), { recursive: true });
await mkdir(join(dist, "sound"), { recursive: true });
await mkdir(join(dist, "film"), { recursive: true });
await mkdir(join(dist, "fig"), { recursive: true });
await mkdir(join(dist, "texture"), { recursive: true });
await cp(join(root, "web/public"), dist, { recursive: true });
await cp(join(root, "web/home/index.html"), join(dist, "index.html"));
await cp(join(root, "web/home/icon.svg"), join(dist, "icon.svg"));
await cp(join(root, "web/home/app.webmanifest"), join(dist, "app.webmanifest"));
await cp(join(root, "web/layers/index.html"), join(dist, "layers/index.html"));
await cp(join(root, "web/layers/layers.svg"), join(dist, "layers/layers.svg"));
await cp(join(root, "web/layers/layers.webmanifest"), join(dist, "layers/layers.webmanifest"));
await cp(join(root, "web/paths/index.html"), join(dist, "paths/index.html"));
await cp(join(root, "web/paths/paths.svg"), join(dist, "paths/paths.svg"));
await cp(join(root, "web/paths/paths.webmanifest"), join(dist, "paths/paths.webmanifest"));
await cp(join(root, "web/sound/index.html"), join(dist, "sound/index.html"));
await cp(join(root, "web/sound/sound.svg"), join(dist, "sound/sound.svg"));
await cp(join(root, "web/sound/sound.webmanifest"), join(dist, "sound/sound.webmanifest"));
await cp(join(root, "web/film/index.html"), join(dist, "film/index.html"));
await cp(join(root, "web/film/film.svg"), join(dist, "film/film.svg"));
await cp(join(root, "web/film/film.webmanifest"), join(dist, "film/film.webmanifest"));
await cp(join(root, "web/fig/index.html"), join(dist, "fig/index.html"));
await cp(join(root, "web/fig/fig.svg"), join(dist, "fig/fig.svg"));
await cp(join(root, "web/fig/fig.webmanifest"), join(dist, "fig/fig.webmanifest"));
await cp(join(root, "web/texture/index.html"), join(dist, "texture/index.html"));
await cp(join(root, "web/texture/texture.svg"), join(dist, "texture/texture.svg"));
await cp(join(root, "web/texture/texture.webmanifest"), join(dist, "texture/texture.webmanifest"));
await cp(join(root, "zig-out/bin/engine.wasm"), join(dist, "engine.wasm"));
await cp(join(root, "zig-out/bin/sound.wasm"), join(dist, "sound.wasm"));
await cp(join(root, "zig-out/bin/film.wasm"), join(dist, "film.wasm"));
await cp(join(root, "zig-out/bin/fig.wasm"), join(dist, "fig.wasm"));
await cp(join(root, "zig-out/bin/texture.wasm"), join(dist, "texture.wasm"));
await buildDocs();

const built = await Bun.build({
  entrypoints: [join(root, "web/home/home.ts"), join(root, "web/layers/layers.ts"), join(root, "web/paths/paths.ts"), join(root, "web/sound/sound.ts"), join(root, "web/film/film.ts"), join(root, "web/fig/fig.ts"), join(root, "web/texture/texture.ts")],
  outdir: dist, target: "browser", minify: true, plugins: [svelte],
  define: { "process.env.NODE_ENV": '"production"' }, conditions: ["browser", "production"],
  naming: { entry: "[dir]/[name].[ext]", chunk: "[name]-[hash].[ext]", asset: "[name].[ext]" },
});
if (!built.success) throw new AggregateError(built.logs);
await rename(join(dist, "home/home.js"), join(dist, "home.js"));
await rm(join(dist, "home"), { recursive: true, force: true });

await cp(join(root, "node_modules/svelte/LICENSE.md"), join(dist, "licenses.txt"));
await cp(join(root, "web/fonts-license.txt"), join(dist, "fonts/license.txt"));

const files = (await readdir(dist, { recursive: true, withFileTypes: true })).filter((f) => f.isFile()).map((f) => relative(dist, join(f.parentPath, f.name)).replaceAll("\\", "/")).sort();
const appFiles = files.filter((f) => !f.startsWith("docs/"));
const hash = new Bun.CryptoHasher("sha256");
let size = 0;
for (const f of appFiles) {
  const data = await Bun.file(join(dist, f)).bytes();
  hash.update(f).update(data);
  size += Bun.gzipSync(data).length;
}
const version = hash.digest("hex").slice(0, 16);
await Bun.write(join(dist, "sw.js"), `const NAME = "webstudio-${version}";
const FILES = ${JSON.stringify(["./", "./layers/", "./paths/", "./sound/", "./film/", "./fig/", "./texture/", ...appFiles.filter((f) => f !== "index.html" && f !== "layers/index.html" && f !== "paths/index.html" && f !== "sound/index.html" && f !== "film/index.html" && f !== "fig/index.html" && f !== "texture/index.html")])};
addEventListener("install", (e) => e.waitUntil(caches.open(NAME).then((c) => c.addAll(FILES.map((f) => new Request(f, { cache: "reload" })))).then(() => skipWaiting())));
addEventListener("activate", (e) => e.waitUntil(caches.keys().then((all) => Promise.all(all.filter((k) => k.startsWith("webstudio-") && k !== NAME).map((k) => caches.delete(k)))).then(() => clients.claim())));
addEventListener("fetch", (e) => {
  if (e.request.method === "GET" && new URL(e.request.url).origin === location.origin)
    e.respondWith(caches.open(NAME).then((c) => c.match(e.request, { ignoreSearch: true })).then((r) => r ?? fetch(e.request)));
});
`);
const budget = 5 * 1024 * 1024;
console.log(`Built ${files.length + 1} files, ${(size / 1024).toFixed(0)} KB compressed`);
if (size > budget) throw new Error("The compressed download is over the 5 MB budget");

async function buildDocs(): Promise<void> {
  if (process.env.DOCS_BUILD === "0") return;
  const omint = process.env.OMINT ?? Bun.which("omint") ?? Bun.which("openmint");
  if (!omint) throw new Error("OpenMint is needed to build the docs. Install omint, or set OMINT to its path.");
  const out = join(dist, "docs");
  const base = process.env.DOCS_BASE ?? "/docs";
  const built = Bun.spawnSync([omint, "build", join(root, "docs"), "--out", out, "--base-path", base], { stdout: "inherit", stderr: "inherit" });
  if (built.exitCode) throw new Error("The documentation did not build");
}
