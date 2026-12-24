/** Bundles the shell into dist/ and generates a service worker that caches this exact build. */
import { cp, mkdir, readdir, rm } from "node:fs/promises";
import { join, relative } from "node:path";
import { svelte } from "./svelte-plugin.ts";

const root = join(import.meta.dir, "..");
const dist = join(root, "dist");
await rm(dist, { recursive: true, force: true });
await mkdir(dist, { recursive: true });
await cp(join(root, "web/public"), dist, { recursive: true });
await cp(join(root, "zig-out/bin/engine.wasm"), join(dist, "engine.wasm"));
const built = await Bun.build({ entrypoints: [join(root, "web/src/main.ts")], outdir: dist, target: "browser", minify: true, plugins: [svelte],
  define: { "process.env.NODE_ENV": '"production"' }, conditions: ["browser", "production"] });
if (!built.success) throw new AggregateError(built.logs);

await cp(join(root, "node_modules/svelte/LICENSE.md"), join(dist, "licenses.txt"));

await cp(join(root, "web/fonts-license.txt"), join(dist, "fonts/license.txt"));

const files = (await readdir(dist, { recursive: true, withFileTypes: true })).filter((f) => f.isFile()).map((f) => relative(dist, join(f.parentPath, f.name)).replaceAll("\\", "/")).sort();
const hash = new Bun.CryptoHasher("sha256");
let size = 0;
for (const f of files) {
  const data = await Bun.file(join(dist, f)).bytes();
  hash.update(f).update(data);
  size += Bun.gzipSync(data).length;
}
const version = hash.digest("hex").slice(0, 16);
await Bun.write(join(dist, "sw.js"), `const NAME = "webstudio-${version}";
const FILES = ${JSON.stringify(["./", ...files.filter((f) => f !== "index.html")])};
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
