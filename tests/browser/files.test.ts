import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "bun:test";
import { active, command, drop, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

const samples = join(import.meta.dir, "../../engine/src/samples");
const sample = async (name: string) => Buffer.from(await Bun.file(join(samples, name)).arrayBuffer()).toString("base64");
const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const box = (x: number, y: number, width: number, height: number, fill: number[], name: string) => command("batch", { steps: [
  { name: "layer.add_shape", params: { x, y, shape: { kind: "rectangle", width, height, radius: 0, fill, stroke: null, stroke_width: 1 } } }] })
  .then(async () => command("layer.set", { id: (await active()).layer, name }));

/** Sets a field of the open form, by its label. */
const field = (label: string, value: string | boolean) => page.run((l, v) => {
  const row = [...document.querySelectorAll("dialog label")].find((r) => r.textContent!.trim().startsWith(l));
  if (!row) throw new Error(`There is no field “${l}”.`);
  const f = row.querySelector<HTMLInputElement | HTMLSelectElement>("input, select")!;
  if (typeof v === "boolean") (f as HTMLInputElement).checked = v;
  else f.value = v;
  for (const type of ["input", "change"]) f.dispatchEvent(new Event(type, { bubbles: true }));
}, label, value);

/** Waits for the file, saves it, and returns its name and content. */
async function saved(): Promise<{ name: string; data: Buffer }> {
  await page.wait("the file", () => {
    const b = document.querySelector<HTMLButtonElement>("dialog button.primary")!;
    return !b.disabled && /[KM]B$/.test(document.querySelector("#export-status")!.textContent!);
  });
  const got = await page.run(async () => {
    let blob: Blob | null = null;
    let name = "";
    const [make, click] = [URL.createObjectURL, HTMLAnchorElement.prototype.click];
    URL.createObjectURL = (b: Blob) => ((blob = b), make.call(URL, b));
    HTMLAnchorElement.prototype.click = function () { name = this.download; };
    document.querySelector<HTMLButtonElement>("dialog button.primary")!.click();
    URL.createObjectURL = make;
    HTMLAnchorElement.prototype.click = click;
    const b = new Uint8Array(await blob!.arrayBuffer());
    let text = "";
    for (let i = 0; i < b.length; i += 8192) text += String.fromCharCode(...b.subarray(i, i + 8192));
    return { name, data: btoa(text) };
  });
  await page.wait("the dialog to close", () => !document.querySelector("dialog"));
  return { name: got.name, data: Buffer.from(got.data, "base64") };
}
/** Opens the form with the settings that it has at first. */
const open = async () => {
  await page.run(() => { const { presets } = (globalThis as any).webstudio.app; presets.last = presets.start; });
  await act("export");
  await page.wait("the dialog", () => document.querySelector("#export-type"));
};

/** Unpacks a ZIP file with another program. */
async function unzip(data: Buffer): Promise<Record<string, Buffer>> {
  const dir = await mkdtemp(join(tmpdir(), "webstudio-"));
  try {
    await Bun.write(join(dir, "a.zip"), data);
    const r = Bun.spawnSync(["python3", "-I", "-c", "import sys, json, zipfile, base64\nz = zipfile.ZipFile(sys.argv[1])\nassert z.testzip() is None\nprint(json.dumps({n: base64.b64encode(z.read(n)).decode() for n in z.namelist()}))", join(dir, "a.zip")]);
    expect(r.stderr.toString()).toBe("");
    return Object.fromEntries(Object.entries(JSON.parse(r.stdout.toString()) as Record<string, string>).map(([n, b]) => [n, Buffer.from(b, "base64")]));
  } finally {
    await rm(dir, { recursive: true });
  }
}
/** What the browser sees in an image file: its size, and some pixels. */
const look = (data: Buffer, type: string, points: [number, number][]) => page.run(async (b, t, ps) => {
  const image = await createImageBitmap(new Blob([Uint8Array.from(atob(b), (c) => c.charCodeAt(0))], { type: t }));
  const ctx = new OffscreenCanvas(image.width, image.height).getContext("2d")!;
  ctx.drawImage(image, 0, 0);
  return { size: [image.width, image.height], px: ps.map(([x, y]) => [...ctx.getImageData(x, y, 1, 1).data]) };
}, data.toString("base64"), type, points);

test("layers become files with names that differ, and presets keep the settings", async () => {
  await fresh(200, 100, null);
  await box(10, 20, 30, 40, [250, 0, 0], "Button");
  await box(60, 20, 50, 10, [0, 0, 250], "button");
  await box(120, 20, 5, 5, [0, 250, 0], "Hidden");
  await command("layer.set", { id: (await active()).layer, visible: false });
  await open();
  await field("What to export", "layers");
  await field("Scale", "200");
  await page.run(() => {
    const f = document.querySelector<HTMLInputElement>("dialog input[placeholder='Name of a preset']")!;
    f.value = "Buttons";
    f.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await page.wait("the button", () => [...document.querySelectorAll<HTMLButtonElement>("dialog button")].some((b) => b.textContent === "Save preset" && !b.disabled));
  await page.run(() => [...document.querySelectorAll<HTMLButtonElement>("dialog button")].find((b) => b.textContent === "Save preset")!.click());
  await page.wait("the preset", () => document.querySelector("dialog")!.textContent!.includes("Saved the preset “Buttons”."));
  // The empty layer at the bottom has nothing to show.
  await page.wait("the files", () => document.querySelector("#export-status")!.textContent!.startsWith("2 files in a ZIP file. One empty layer was left out."));
  const { name, data } = await saved();
  expect(name).toBe("Test.zip");
  const files = await unzip(data);
  expect(Object.keys(files)).toEqual(["Button.png", "button 2.png"]);
  expect(await look(files["Button.png"]!, "image/png", [[0, 0], [59, 79]])).toEqual({ size: [60, 80], px: [[250, 0, 0, 255], [250, 0, 0, 255]] });
  expect((await look(files["button 2.png"]!, "image/png", [])).size).toEqual([100, 20]);

  // The preset is there again after the page was loaded anew.
  const kept = await page.run(() => JSON.parse(localStorage.getItem("photofool:export-presets")!));
  expect(kept).toMatchObject([{ name: "Buttons", settings: { type: "png", what: "layers", scale: 200 } }]);
  await open();
  await field("What to export", "image");
  await field("Scale", "50");
  await field("Preset", "Buttons");
  expect(await page.run(() => [...document.querySelectorAll<HTMLInputElement>("#export-what, dialog input[type=number]")].map((f) => f.value))).toEqual(["layers", "200"]);
  await page.run(() => [...document.querySelectorAll<HTMLButtonElement>("dialog button")].find((b) => b.textContent === "Delete preset")!.click());
  expect(await page.run(() => localStorage.getItem("photofool:export-presets"))).toBe("[]");
  // The newest settings are there again.
  await saved();
  await act("export");
  await page.wait("the form", () => document.querySelector<HTMLSelectElement>("#export-what")?.value === "layers");
  await page.key("Escape");
  await page.wait("the dialog to close", () => !document.querySelector("dialog"));
});

test("slices are drawn, moved and exported with their exact areas", async () => {
  await fresh(200, 150, [255, 255, 255]);
  await box(20, 30, 40, 25, [200, 0, 0], "Red");
  await page.run(() => { const { app } = (globalThis as any).webstudio; app.aids.snap = false; app.view = { x: 0, y: 0, scale: 2 * app.dpr }; });
  await tool("Slice");
  await page.drag([[5, 5], [30, 30], [60, 55]]);
  await page.wait("the slice", () => (globalThis as any).webstudio.app.doc.slices.length === 1);
  expect((await active()).slices).toEqual([{ name: "Slice 1", x: 5, y: 5, width: 55, height: 50 }]);
  await page.drag([[25, 25], [30, 30], [40, 50]]);
  expect((await active()).slices[0]).toEqual({ name: "Slice 1", x: 20, y: 30, width: 55, height: 50 });
  expect(await page.run(() => document.querySelector("#aids [data-slice='0']")!.getBoundingClientRect().width)).toBeCloseTo(110, 0);
  // The form names it and gives it an exact size.
  await act("slice-change");
  await page.wait("the form", () => document.querySelector("dialog input"));
  await field("Name", "Red/box");
  await field("Width", "40");
  await field("Height", "25");
  await page.run(() => document.querySelector<HTMLFormElement>("dialog form")!.requestSubmit());
  await page.wait("the change", () => (globalThis as any).webstudio.app.doc.slices[0].width === 40);
  await command("select.rectangle", { x: 100, y: 100, width: 60, height: 30 });
  await command("slices.add_selection", { name: "Rest" });
  await open();
  await field("What to export", "slices");
  await field("Scale", "100");
  const files = await unzip((await saved()).data);
  expect(Object.keys(files)).toEqual(["Red-box.png", "Rest.png"]);
  expect(await look(files["Red-box.png"]!, "image/png", [[0, 0], [39, 24]])).toEqual({ size: [40, 25], px: [[200, 0, 0, 255], [200, 0, 0, 255]] });
  expect((await look(files["Rest.png"]!, "image/png", [])).size).toEqual([60, 30]);
  // Guides cut the whole image, without gaps.
  await command("guides.set", { guides: [{ axis: "x", at: 50 }, { axis: "y", at: 70 }, { axis: "x", at: 500 }] });
  await act("slices-guides");
  expect((await active()).slices.map((s: any) => [s.x, s.y, s.width, s.height])).toEqual([[0, 0, 50, 70], [50, 0, 150, 70], [0, 70, 50, 80], [50, 70, 150, 80]]);
});

test("a sheet lists where each picture is", async () => {
  await fresh(200, 150, null);
  const colors = [[250, 0, 0], [0, 250, 0], [0, 0, 250], [250, 250, 0]];
  for (const [i, c] of colors.entries()) await box(10 + i * 20, 5 + i * 10, 10 + i * 13, 40 - i * 9, c, `Part ${i + 1}`);
  await open();
  await field("What to export", "sheet");
  await field("Space between", "3");
  const files = await unzip((await saved()).data);
  const list = JSON.parse(files["Test.json"]!.toString());
  expect(list.image).toBe("Test.png");
  expect(list.areas.map((a: any) => [a.name, a.width, a.height])).toEqual([["Part 1", 10, 40], ["Part 2", 23, 31], ["Part 3", 36, 22], ["Part 4", 49, 13]]);
  const corners = list.areas.flatMap((a: any) => [[a.x, a.y], [a.x + a.width - 1, a.y + a.height - 1]]);
  const seen = await look(files["Test.png"]!, "image/png", corners);
  expect(seen.size).toEqual([list.width, list.height]);
  expect(seen.px).toEqual(colors.flatMap((c) => [[...c, 255], [...c, 255]]));
});

test("GIF files open with a layer for each frame, and keep their times", async () => {
  await fresh(10, 10);
  await drop("moving.gif", await sample("frames.gif"));
  await page.wait("the frames", () => (globalThis as any).webstudio.app.doc?.layers.length === 4);
  expect((await active()).layers.map((l: any) => [l.name, l.delay, l.visible])).toEqual([["Frame 1", 70, true], ["Frame 2", 250, false], ["Frame 3", 1000, false], ["Frame 4", 120, false]]);
  await act("layer-time");
  await page.wait("the form", () => document.querySelector("dialog input"));
  await field("Time", "200");
  await page.run(() => document.querySelector<HTMLFormElement>("dialog form")!.requestSubmit());
  await page.wait("the time", () => (globalThis as any).webstudio.app.doc.layers[0].delay === 200);
  await open();
  await field("Format", "gif");
  await page.wait("the note", () => document.querySelector("dialog")!.textContent!.includes("Layers with a frame time are the frames"));
  const { name, data } = await saved();
  expect(name).toBe("moving.gif");
  // The browser's own decoder counts the frames.
  const frames = await page.run(async (b) => {
    const d = new (globalThis as any).ImageDecoder({ type: "image/gif", data: Uint8Array.from(atob(b), (c) => c.charCodeAt(0)) });
    await d.tracks.ready;
    await d.completed;
    const { frameCount, repetitionCount } = d.tracks.selectedTrack;
    const times = [];
    for (let i = 0; i < frameCount; i++) times.push((await d.decode({ frameIndex: i })).image.duration / 1000);
    return { times, endless: repetitionCount === Infinity };
  }, data.toString("base64"));
  expect(frames).toEqual({ times: [200, 250, 1000, 120], endless: true });
});

test("TIFF files open, and go into a document as a layer", async () => {
  await fresh(100, 100);
  await drop("photo.tif", await sample("lzw.tif"));
  await page.wait("the picture", () => (globalThis as any).webstudio.app.doc?.width === 21);
  const want = Buffer.from(await sample("lzw.rgba"), "base64");
  expect(await pixel(20, 17)).toEqual([...want.subarray(-4)]);
  await open();
  await field("Format", "tiff");
  const { name, data } = await saved();
  expect(name).toBe("photo.tif");
  await page.run(async (b) => {
    const { app } = (globalThis as any).webstudio;
    await app.openFiles([new File([Uint8Array.from(atob(b), (c) => c.charCodeAt(0))], "again.tif")], "layer");
  }, data.toString("base64"));
  expect((await active()).layers.map((l: any) => l.name)).toEqual(["photo", "again"]);
  expect(await pixel(3, 4)).toEqual([...want.subarray((4 * 21 + 3) * 4, (4 * 21 + 3) * 4 + 4)]);
  await drop("cut.tif", Buffer.from(await sample("lzw.tif"), "base64").subarray(0, 700).toString("base64"));
  await page.wait("the notice", () => document.querySelector("#notices .error"));
  expect(await notices()).toContain("cut.tif: This file is damaged or incomplete.");
});

test("adjustment layers go into a PSD file and can be edited when it is opened again", async () => {
  await fresh(60, 40, [200, 100, 50]);
  await command("layer.add_adjustment", { settings: { levels: { in_black: 20, gamma: 1.3, out_white: 230 } } });
  await command("layer.add_adjustment", { settings: { exposure: { stops: 0.5 } } });
  const before = await pixel(30, 20);
  await open();
  await field("Format", "psd");
  expect(await page.run(() => document.querySelector("#losses")!.textContent)).toBe("Some adjustments can look a little different in other programs. Save the document as well to keep everything.");
  const { data } = await saved();
  await drop("again.psd", data.toString("base64"));
  await page.wait("the copy", () => (globalThis as any).webstudio.app.engine.state().documents.length === 2);
  const { layers } = await active();
  expect(layers.map((l: any) => l.kind)).toEqual(["pixel", "adjustment", "adjustment"]);
  expect(layers[1].adjustment.levels).toMatchObject({ in_black: 20, out_white: 230 });
  const after = await pixel(30, 20);
  for (const i of [0, 1, 2]) expect(Math.abs(after[i]! - before[i]!)).toBeLessThanOrEqual(2);
  // They are real settings: a change shows at once.
  await command("layer.set_adjustment", { id: layers[1].id, settings: { levels: { out_white: 0 } } });
  expect((await pixel(30, 20))[0]).toBeLessThan(before[0]! / 2);
});

test("AVIF files are written only where the browser can", async () => {
  await fresh(30, 20, [200, 40, 40]);
  const can = await page.run(async () => (await new OffscreenCanvas(1, 1).convertToBlob({ type: "image/avif" }).catch(() => null))?.type === "image/avif");
  await open();
  // The browser answers a moment after the form opens.
  if (!can) await page.wait("the answer", () => document.querySelector<HTMLOptionElement>("#export-type option[value=avif]")!.disabled);
  if (can) {
    await field("Format", "avif");
    expect((await saved()).data.subarray(4, 12).toString()).toBe("ftypavif");
  } else {
    expect(await page.run(() => document.querySelector("#export-type option[value=avif]")!.textContent)).toBe("AVIF (not in this browser)");
    // A preset from another browser can still ask for it.
    await page.run(() => { document.querySelector<HTMLOptionElement>("#export-type option[value=avif]")!.disabled = false; });
    await field("Format", "avif");
    await page.wait("the refusal", () => document.querySelector("#export-status")!.textContent === "This browser cannot write AVIF files. Choose WebP, which is also small.");
    expect(await page.run(() => document.querySelector<HTMLButtonElement>("dialog button.primary")!.disabled)).toBe(true);
    await page.key("Escape");
  }
});

test("photo information goes along without the place, unless that is wanted", async () => {
  // A camera, a location that names a degree, and a turned picture.
  const info = await page.run(async (b) => {
    const { app } = (globalThis as any).webstudio;
    for (const d of [...app.state.documents]) app.run("document.close", { id: d.id });
    const jpeg = Uint8Array.from(atob(b), (c) => c.charCodeAt(0));
    const text = (s: string) => [...s].map((c) => c.charCodeAt(0));
    const n16 = (v: number) => [v & 255, v >> 8];
    const n32 = (v: number) => [...n16(v & 65535), ...n16(v >>> 16)];
    const entry = (tag: number, kind: number, count: number, v: number) => [...n16(tag), ...n16(kind), ...n32(count), ...n32(v)];
    const tiff = [...text("II"), 42, 0, ...n32(8), ...n16(3), ...entry(0x10f, 2, 8, 50), ...entry(0x112, 3, 1, 6), ...entry(0x8825, 4, 1, 58), ...n32(0), ...text("Kamera1\0"),
      ...n16(1), ...entry(29, 2, 11, 76), ...n32(0), ...text("2024:05:06\0")];
    const block = [...text("Exif\0\0"), ...tiff];
    const file = new Uint8Array([...jpeg.subarray(0, 2), 0xff, 0xe1, (block.length + 2) >> 8, (block.length + 2) & 255, ...block, ...jpeg.subarray(2)]);
    await app.openFiles([new File([file], "trip.jpg")], "document");
    return { size: [app.doc.width, app.doc.height], info: app.doc.info };
  }, await sample("plain.jpg"));
  expect(info).toEqual({ size: [16, 24], info: true });
  for (const [type, start] of [["jpeg", "\xff\xd8"], ["webp", "RIFF"], ["png", "\x89PNG"]] as const) {
    await open();
    await field("Format", type);
    await field("Keep the place", false);
    const without = (await saved()).data;
    expect(without.toString("latin1").startsWith(start)).toBe(true);
    expect([without.includes("Kamera1"), without.includes("2024:05:06")]).toEqual([true, false]);
    // It is upright now, so nothing may turn it again.
    expect((await look(without, `image/${type}`, [])).size).toEqual([16, 24]);
    await open();
    await field("Keep the place", true);
    expect((await saved()).data.includes("2024:05:06")).toBe(true);
    await open();
    await field("Keep the place", false);
    await field("Keep photo information", false);
    expect((await saved()).data.includes("Kamera1")).toBe(false);
  }
});

/** Drops a file, and waits until it is open. */
async function opened(name: string, base64: string): Promise<void> {
  const count = () => page.run(() => (globalThis as any).webstudio.app.state.documents.length as number);
  const before = await count();
  await drop(name, base64);
  for (let i = 0; i < 200 && (await count()) === before; i++) await Bun.sleep(25);
  expect(await count()).toBe(before + 1);
}

/** All values of the only layer with 16 bits, without rounding, and of the whole picture with 8. */
const values = () => page.run(() => {
  const { app } = (globalThis as any).webstudio;
  const { width, height, layers: [layer], bits } = app.doc;
  const tile = app.engine.wide(layer.id, 0, -1, 0, 0) as Float32Array | null;
  const at = [...Array(width * height * 4).keys()].map((i) => (Math.floor(i / 4 / width) * 256 + ((i >> 2) % width)) * 4 + (i % 4));
  return { bits, size: [width, height], px: tile ? at.map((i) => Math.round(tile[i]! * 65535)) : null, seen: [...app.engine.composite(0, 0, width, height)] as number[] };
});

test("files with 16 bits open and export without rounding", async () => {
  const want = [...new Uint16Array(await Bun.file(join(samples, "deep.rgba16")).arrayBuffer())];
  await opened("deep.png", await sample("png_deep_alpha.png"));
  const got = await values();
  expect(got.bits).toBe(16);
  expect(got.px).toEqual(want);
  for (const [type, end] of [["png", "png"], ["tiff", "tif"], ["psd", "psd"]] as const) {
    await open();
    await field("Format", type);
    const file = await saved();
    expect(file.name).toBe(`deep.${end}`);
    await opened(`again.${end}`, file.data.toString("base64"));
    const again = await values();
    expect(again.bits).toBe(16);
    // Clear pixels have no color in the finished picture.
    expect(again.px!.filter((_, i) => want[i | 3])).toEqual(want.filter((_, i) => want[i | 3]));
    await command("document.close", { id: await page.run(() => (globalThis as any).webstudio.app.doc.id) });
    await command("document.activate", { id: await page.run(() => (globalThis as any).webstudio.app.state.documents.at(-1).id) });
  }
  // Without the choice, and in formats that cannot hold more, there are 8.
  await open();
  await field("Keep 16 bits per channel", false);
  const small = (await saved()).data;
  expect(small[24]).toBe(8);
  await open();
  await field("Format", "webp");
  await page.wait("the note", () => document.querySelector("dialog")!.textContent!.includes("8 bits per channel"));
  await page.key("Escape");
  await page.wait("the dialog to close", () => !document.querySelector("dialog"));
});

test("colors of files with a profile are the known ones, wherever they are decoded", async () => {
  // From another program, for the colors that the samples were made from.
  const want = [[255, 255, 255], [0, 0, 0], [129, 129, 129], [219, 37, 34], [0, 185, 46], [6, 58, 209], [255, 0, 0]];
  for (const [name, bits, most] of [["wide.png", 8, 1], ["wide16.png", 16, 0], ["wide.tif", 8, 0], ["wide.psd", 16, 0], ["wide.jpg", 8, 4]] as const) {
    await opened(name, await sample(name));
    const { bits: found, size, seen } = await values();
    expect(found).toBe(bits);
    const step = size[0]! / 7;
    const row = Math.floor(size[1]! / 2) * size[0]!;
    const got = want.map((_, i) => seen.slice((row + Math.floor((i + 0.5) * step)) * 4, (row + Math.floor((i + 0.5) * step)) * 4 + 3));
    const worst = Math.max(...got.flatMap((c, i) => c.map((v, k) => Math.abs(v - want[i]![k]!))));
    console.log(name, "differs by", worst);
    expect(worst).toBeLessThanOrEqual(most);
  }
});

test("a document tab can be dragged to another place", async () => {
  await fresh(20, 16, [255, 255, 255]);
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.run("document.create", { width: 20, height: 16, background: [0, 0, 0], name: "Second" });
    app.run("document.create", { width: 20, height: 16, background: [40, 80, 120], name: "Third" });
  });
  expect(await page.run(() => [...document.querySelectorAll("#tabs .tab > button:first-child")].map((b) => b.textContent?.replace(" •", "").trim()))).toEqual(["Test", "Second", "Third"]);
  const boxes = await page.run(() => [...document.querySelectorAll("#tabs .tab > button:first-child")].map((b) => {
    const r = b.getBoundingClientRect();
    return [r.x + r.width / 2, r.y + r.height / 2] as [number, number];
  }));
  await page.run((from, to) => {
    const start = document.querySelectorAll<HTMLElement>("#tabs .tab > button:first-child")[0]!;
    start.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true, button: 0, clientX: from[0], clientY: from[1], pointerId: 1 }));
    start.dispatchEvent(new PointerEvent("pointermove", { bubbles: true, button: 0, clientX: to[0], clientY: to[1], pointerId: 1 }));
    start.dispatchEvent(new PointerEvent("pointerup", { bubbles: true, button: 0, clientX: to[0], clientY: to[1], pointerId: 1 }));
  }, boxes[0]!, boxes[2]!);
  expect(await page.run(() => [...document.querySelectorAll("#tabs .tab > button:first-child")].map((b) => b.textContent?.replace(" •", "").trim()))).toEqual(["Second", "Third", "Test"]);
  expect(await page.run(() => document.querySelector("#tabs .tab.active > button")!.textContent?.replace(" •", "").trim())).toBe("Test");
});
