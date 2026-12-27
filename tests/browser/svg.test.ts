import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, useBrowser } from "./helpers.ts";

useBrowser("paths/");

const open = (name: string, text: string) => page.run(async (n, t) => (globalThis as any).webstudio.app.openFiles([new File([t], n, { type: "image/svg+xml" })], "document"), name, text);

test("an SVG file from the export dialog looks the same in the browser and opens as shapes", async () => {
  await fresh(200, 100, [240, 240, 240]);
  await page.run(() => (globalThis as any).webstudio.app.loadFonts());
  await command("layer.add_shape", { x: 10, y: 10, shape: { kind: "star", width: 60, height: 60, fill: [255, 0, 0], fade: { end: [0, 0, 255], angle: 0 }, stroke: [0, 90, 0], stroke_width: 4, position: "outside" } });
  await command("layer.add_shape", { x: 90, y: 20, shape: { kind: "rectangle", width: 40, height: 40, radius: 9, fill: [255, 200, 0], stroke: [0, 0, 0], stroke_width: 6, position: "inside" } });
  await command("layer.add_text", { x: 140, y: 20, text: { text: "R8", font: "Liberation Sans", size: 40, color: [0, 0, 160] } });
  await page.run(() => (globalThis as any).webstudio.actions.find((a: any) => a.id === "export").run());
  await page.run(() => { const s = document.querySelector<HTMLSelectElement>("dialog select")!; s.value = "svg"; s.dispatchEvent(new Event("change", { bubbles: true })); });
  await page.wait("the file", () => !document.querySelector<HTMLButtonElement>("dialog .primary")!.disabled);
  const losses = await page.run(() => document.querySelector("#losses")!.textContent);
  expect(losses).toContain("Text becomes shapes.");
  await page.run(() => document.querySelector<HTMLDialogElement>("dialog")!.close());

  // The browser is the judge of what the file means.
  const { most, text } = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const file: Uint8Array = await app.engine.job("svg");
    const image = new Image();
    image.src = URL.createObjectURL(new Blob([file as BlobPart], { type: "image/svg+xml" }));
    await image.decode();
    // Drawn eight times as large and averaged, because browsers smooth edges only roughly.
    const c = new OffscreenCanvas(1600, 800).getContext("2d")!;
    c.drawImage(image, 0, 0, 1600, 800);
    const large = c.getImageData(0, 0, 1600, 800).data;
    const theirs = new Float64Array(200 * 100 * 4);
    for (let i = 0; i < large.length; i++) theirs[((i >> 2) % 1600 >> 3) * 4 + ((i >> 2) / 1600 >> 3) * 800 + (i & 3)]! += large[i]! / 64;
    const ours: Uint8Array = app.engine.composite(0, 0, 200, 100);
    let most = 0;
    for (let i = 0; i < ours.length; i++) most = Math.max(most, Math.abs(ours[i]! - theirs[i]!));
    return { most, text: new TextDecoder().decode(file) };
  });
  console.log("largest difference between the browser and the engine:", most);
  // Round corners are made of short lines, up to a twentieth of a pixel inside the curve.
  expect(most).toBeLessThan(20);
  expect(text).not.toContain("<image");

  const before = await pixel(40, 45);
  await open("poster.svg", text);
  const d = await active();
  expect(d).toMatchObject({ width: 200, height: 100 });
  expect(await page.run(() => (globalThis as any).webstudio.app.state.documents.at(-1).name)).toBe("poster");
  expect(d.layers.filter((l: any) => l.shape)).toHaveLength(4);
  expect(await pixel(40, 45)).toEqual(before);
});

test("what an SVG file asks for beyond shapes is left out and named", async () => {
  await fresh(20, 20);
  await open("bad.svg", '<svg width="20" height="20"><script>window.hit = 1</script><image href="https://example.com/x.png"/><rect width="20" height="20" fill="lime"/></svg>');
  expect(await pixel(5, 5)).toEqual([0, 255, 0, 255]);
  const said = await notices();
  for (const part of ["Scripts were left out.", "Pictures inside the file were left out."]) expect(said).toContain(part);
  expect(await page.run(() => (globalThis as any).hit)).toBeUndefined();
  await open("broken.svg", '<svg width="20"><g></svg>');
  expect(await notices()).toContain("broken.svg:");
});
