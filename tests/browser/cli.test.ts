/** The command-line tool has to give the same pixels as the editor. */
import { cp, mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, beforeAll, expect, test } from "bun:test";
import { command, finished, fresh, page, tool, useBrowser } from "./helpers.ts";

useBrowser();

const root = join(import.meta.dir, "../..");
const samples = join(root, "engine/src/samples");
let dir = "";
beforeAll(async () => void (dir = await mkdtemp(join(tmpdir(), "webstudio-"))));
afterAll(() => rm(dir, { recursive: true }));

async function cli(...args: string[]) {
  const p = Bun.spawn([process.execPath, join(root, "web/cli.ts"), ...args], { cwd: dir, stdout: "pipe", stderr: "pipe" });
  const [out, err, code] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]);
  return { out, err, code };
}

/** Records a bit of everything, and saves the recording as a file. */
async function record(name: string, steps: () => Promise<void>): Promise<string> {
  await fresh(320, 200, [90, 140, 200]);
  await page.run(() => (globalThis as any).webstudio.app.recorder.start());
  await steps();
  const text = await page.run((n) => {
    const { recorder } = (globalThis as any).webstudio.app;
    recorder.keep(n, recorder.stop());
    return recorder.file(recorder.list.find((r: any) => r.name === n)) as string;
  }, name);
  const path = join(dir, `${name}.json`);
  await Bun.write(path, text);
  return path;
}

/** What the editor saves for each file, as base64. */
const edited = (recording: string, files: [string, string][], type: string) => page.run(async (name, all, type) => {
  const { recorder } = (globalThis as any).webstudio.app;
  const out: [string, string][] = [];
  const blobs: [Blob, string][] = [];
  const list = all.map(([n, b]) => new File([Uint8Array.from(atob(b), (c) => c.charCodeAt(0))], n));
  await recorder.playFiles(recorder.list.find((r: any) => r.name === name), list, { type, quality: 0.9 }, (b: Blob, n: string) => blobs.push([b, n]));
  for (const [blob, n] of blobs) {
    const b = new Uint8Array(await blob.arrayBuffer());
    let text = "";
    for (let i = 0; i < b.length; i += 8192) text += String.fromCharCode(...b.subarray(i, i + 8192));
    out.push([n, btoa(text)]);
  }
  return out;
}, recording, files, type);

test("a recording gives the same files as in the editor", async () => {
  const recording = await record("Look", async () => {
    await tool("Paint");
    await page.drag([[20, 30], [120, 90], [200, 20]]);
    await command("layer.add_adjustment", { settings: { curves: { points: [[0, 10], [120, 160], [255, 240]] } } });
    await command("select.ellipse", { x: 5, y: 5, width: 90, height: 60 });
    await command("layer.add");
    await command("paint.gradient", { brush: { layer: 3, color: [250, 30, 0] }, end: [0, 40, 255], from: [0, 0], to: [90, 60] });
    await command("layer.set", { id: 3, mode: "overlay", opacity: 0.8 });
    await command("select.none");
    await command("layer.add_text", { x: 6, y: 8, text: { text: "Ready", font: "Liberation Sans", size: 9, color: [255, 255, 255] } });
    await command("filter.gaussian_blur", { layer: 1, radius: 1.5 });
    await finished();
  });
  const names = ["png_deep_alpha.png", "alpha.tif", "deep.psd", "wide.tif", "plain.png", "frames.gif", "ink.tif"];
  await Promise.all(names.map((n) => cp(join(samples, n), join(dir, n))));
  const inputs = await Promise.all(names.map(async (n): Promise<[string, string]> => [n, Buffer.from(await Bun.file(join(samples, n)).arrayBuffer()).toString("base64")]));
  const want = await edited("Look", inputs, "png");
  expect(want.length).toBe(names.length);
  const { out, err, code } = await cli(recording, "--to", "out", ...names);
  expect(err).toContain(`${names.length} of ${names.length} images were saved.`);
  expect(code).toBe(0);
  expect(out.trim().split("\n")).toEqual(want.map(([n]) => join("out", n)));
  // The files are the same to the last byte.
  for (const [n, data] of want) expect([n, Buffer.from(await Bun.file(join(dir, "out", n)).arrayBuffer()).equals(Buffer.from(data, "base64"))]).toEqual([n, true]);
}, 60000);

test("photos come out nearly the same, although another program decodes them", async () => {
  const recording = await record("Invert", async () => void (await command("layer.add_adjustment", { settings: { invert: {} } })));
  const names = ["wide.jpg", "plain.jpg", "lossless.webp"];
  await Promise.all(names.map((n) => cp(join(samples, n), join(dir, n))));
  const inputs = await Promise.all(names.map(async (n): Promise<[string, string]> => [n, Buffer.from(await Bun.file(join(samples, n)).arrayBuffer()).toString("base64")]));
  const want = await edited("Invert", inputs, "png");
  expect((await cli(recording, "--to", "photos", ...names)).code).toBe(0);
  for (const [i, [, data]] of want.entries()) {
    const file = Buffer.from(await Bun.file(join(dir, "photos", `${names[i]!.replace(/\..*/, "")}.png`)).arrayBuffer()).toString("base64");
    const worst = await page.run(async (a, b) => {
      const read = async (s: string) => {
        const image = await createImageBitmap(new Blob([Uint8Array.from(atob(s), (c) => c.charCodeAt(0))], { type: "image/png" }));
        const ctx = new OffscreenCanvas(image.width, image.height).getContext("2d")!;
        ctx.drawImage(image, 0, 0);
        return ctx.getImageData(0, 0, image.width, image.height).data;
      };
      const [p, q] = [await read(a), await read(b)];
      return p.length === q.length ? p.reduce((m, v, k) => Math.max(m, Math.abs(v - q[k]!)), 0) : -1;
    }, data, file);
    console.log(names[i], "differs by", worst);
    expect(worst).toBeGreaterThanOrEqual(0);
    expect(worst).toBeLessThanOrEqual(3);
  }
  for (const [type, end, start] of [["jpeg", "jpg", "ffd8ff"], ["webp", "webp", "52494646"], ["tiff", "tif", "49492a00"], ["psd", "psd", "38425053"], ["webstudio", "webstudio", "5753545544"]] as const) {
    expect((await cli(recording, "--as", type, "--to", type, "plain.jpg")).code).toBe(0);
    expect(Buffer.from(await Bun.file(join(dir, type, `plain.${end}`)).arrayBuffer()).toString("hex").startsWith(start)).toBe(true);
  }
});

test("mistakes are explained, and no file is replaced by accident", async () => {
  const recording = await record("Rename", async () => {
    await command("layer.add");
    await command("layer.set", { id: 2, name: "Extra" });
    await command("filter.pixelate", { layer: 1 });
  });
  await cp(join(samples, "plain.png"), join(dir, "photo.png"));
  const before = await Bun.file(join(dir, "photo.png")).bytes();
  const same = await cli(recording, "photo.png");
  expect([same.code, same.err]).toEqual([1, expect.stringContaining("would replace one of your files")]);
  expect(await cli(recording, "photo.png", "--replace")).toMatchObject({ code: 1 });
  expect(await Bun.file(join(dir, "photo.png")).bytes()).toEqual(before);

  expect((await cli(recording, "--to", "twice", "photo.png")).code).toBe(0);
  expect(await cli(recording, "--to", "twice", "photo.png")).toMatchObject({ code: 1, err: expect.stringContaining("is there already") });
  expect((await cli(recording, "--to", "twice", "--replace", "photo.png")).code).toBe(0);

  // One damaged file does not stop the others, and a step that fails leaves nothing behind.
  await Bun.write(join(dir, "damaged.png"), before.slice(0, 60));
  const some = await cli(recording, "--to", "some", "damaged.png", "missing.png", "photo.png");
  expect(some.code).toBe(1);
  expect(some.err).toContain("damaged.png: This file is damaged or incomplete.");
  expect(some.err).toContain("missing.png cannot be read, because it is not there.");
  expect(some.err).toContain("1 of 3 images were saved.");
  expect(await readdir(join(dir, "some"))).toEqual(["photo.png"]);

  const file = JSON.parse(await Bun.file(recording).text());
  file.recordings.push({ name: "Named", steps: [{ name: "layer.add", params: {} }, { name: "layer.delete", params: { id: { named: "Sky" } } }] });
  await Bun.write(join(dir, "two.json"), JSON.stringify(file));
  expect(await cli("two.json", "--list")).toEqual({ code: 0, err: "", out: "Rename (3 steps)\nNamed (2 steps)\n" });
  expect(await cli("two.json", "photo.png")).toMatchObject({ code: 2, err: expect.stringContaining("Choose one with --recording: “Rename”, “Named”.") });
  expect(await cli("two.json", "--recording", "Named", "--to", "named", "photo.png")).toMatchObject({ code: 1, err: expect.stringContaining("stopped at step 2 of 2 (Delete layer). There is no layer named “Sky”.") });

  expect(await cli("photo.png", "photo.png")).toMatchObject({ code: 2, err: expect.stringContaining("not a file of WebStudio recordings") });
  expect(await cli()).toMatchObject({ code: 2 });
  expect(await cli(recording, "--as", "bmp", "photo.png")).toMatchObject({ code: 2, err: expect.stringContaining("There is no format “bmp”") });
  expect((await cli("--help")).out).toContain("--recording");
}, 60000);
