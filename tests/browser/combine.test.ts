import { expect, test } from "bun:test";
import { MODES } from "../../web/src/engine.ts";
import { active, command, difference, differences, finished, fresh, page, pixel, SOFT, SOLID, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const stroke = (layer: number, color: number[], points: number[][], opacity = 1) =>
  command("paint.stroke", { brush: { layer, color, size: 110, hardness: 0, opacity }, points });

/** A soft shape (2) with a colorful layer (3) that can be clipped to it, over a plain background. */
async function scene(): Promise<void> {
  await fresh(320, 300, [90, 140, 200]);
  await command("layer.add");
  await stroke(2, [240, 200, 40], [[40, 60, 1], [280, 240, 1]]);
  await command("layer.add");
  await stroke(3, [200, 30, 90], [[60, 20, 1], [60, 280, 1]]);
  await stroke(3, [30, 160, 90], [[200, 20, 1], [210, 280, 1]], 0.7);
}

test("GPU and engine agree for clipped layers in every blend mode", async () => {
  await scene();
  await command("layer.set", { id: 3, clip: true });
  const top = await differences(MODES.map((mode): [string, object] => ["layer.set", { id: 3, mode, opacity: 0.8 }]));
  await command("layer.set", { id: 3, mode: "soft_light" });
  const below = await differences(MODES.map((mode): [string, object] => ["layer.set", { id: 2, mode, opacity: 0.7 }]));
  // Where layers are not see-through, less is allowed.
  await command("paint.fill", { layer: 2, color: [70, 130, 90] });
  await command("paint.fill", { layer: 3, color: [30, 200, 120] });
  const solid = await differences(MODES.map((mode): [string, object] => ["layer.set", { id: 3, mode, opacity: 0.8 }]));
  console.log("largest difference for clipped layers, in 8-bit steps:", { top, below, solid });
  for (const v of [...top, ...below]) expect(v).toBeLessThanOrEqual(SOFT);
  for (const v of solid) expect(v).toBeLessThanOrEqual(SOLID);
});

test("GPU and engine agree for clipped groups, adjustments, masks and effects", async () => {
  await scene();
  await command("layer.set_style", { id: 2, style: { shadow: { distance: 20, size: 10 }, overlay: { opacity: 0.5 } } });
  await command("layer.set_style", { id: 3, style: { glow: { size: 20 } } });
  await command("layer.set", { id: 3, clip: true });
  await command("layer.add_adjustment", { settings: { hue_saturation: { hue: 80, saturation: 20, lightness: 0 } } });
  await command("layer.set", { id: 4, clip: true, opacity: 0.8 });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await command("layer.group", { id: 3 });
  await command("layer.set", { id: 5, mode: "multiply" });
  await command("select.ellipse", { x: 40, y: 30, width: 220, height: 230 });
  await command("mask.add", { id: 2 });
  await command("mask.add", { id: 5 });
  expect((await active()).layers.find((l: any) => l.id === 5).clip).toBe(true);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
});

test("GPU and engine agree for pass-through groups", async () => {
  await scene();
  await command("layer.set", { id: 3, mode: "multiply" });
  await command("layer.group", { id: 3 });
  await command("layer.activate", { id: 3 });
  await command("layer.add_adjustment", { settings: { hue_saturation: { hue: 80, saturation: 20, lightness: 0 } } });
  const group = (await active()).layers.find((l: any) => l.kind === "group");
  expect(group.through).toBe(true);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  // Faded, masked, one inside another, and as the base of a clipped layer.
  await command("layer.set", { id: group.id, opacity: 0.6 });
  await command("select.ellipse", { x: 40, y: 30, width: 220, height: 230 });
  await command("mask.add", { id: group.id });
  await command("select.none");
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await command("layer.group", { id: group.id });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  const outer = (await active()).layer;
  await command("layer.add");
  const top = (await active()).layer;
  await command("layer.arrange", { id: top, parent: 0, above: outer });
  await stroke(top, [250, 240, 30], [[20, 150, 1], [300, 150, 1]]);
  await command("layer.set", { id: top, clip: true });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
});

test("a group passes through or gets a blend mode in the layer panel", async () => {
  await scene();
  await command("layer.group", { id: 3 });
  const choose = (v: string) => page.run((v) => {
    const s = document.querySelector<HTMLSelectElement>('[aria-label="Blend mode"]')!;
    const was = s.value;
    s.value = v;
    s.dispatchEvent(new Event("change", { bubbles: true }));
    return was;
  }, v);
  const group = async () => (await active()).layers.find((l: any) => l.kind === "group");
  expect(await choose("screen")).toBe("through");
  expect(await group()).toMatchObject({ through: false, mode: "screen" });
  expect(await choose("through")).toBe("screen");
  expect(await group()).toMatchObject({ through: true, mode: "normal" });
});

test("painting on a clipped layer shows at once", async () => {
  await fresh(300, 300, [255, 255, 255]);
  await command("layer.add");
  await command("select.rectangle", { x: 50, y: 50, width: 100, height: 100 });
  await command("paint.fill", { layer: 2, color: [0, 0, 0] });
  await command("select.none");
  await command("layer.add");
  await act("layer-clip");
  const shown = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    const gl = app.renderer.canvas.getContext("webgl2");
    const h = app.renderer.canvas.height;
    app.view = { x: 0, y: 0, scale: 1 };
    const at = (x: number, y: number) => {
      app.renderer.draw(app.doc, app.view, [0.2, 0.2, 0.2], 1, 0);
      const px = new Uint8Array(4);
      gl.readPixels(x, h - 1 - y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
      return [...px.slice(0, 3)];
    };
    const out = [at(100, 100)];
    app.engine.strokeBegin({ layer: 3, target: "pixels", color: [255, 0, 0], size: 40, hardness: 1 });
    app.engine.strokePoint(20, 100, 1);
    app.engine.strokePoint(280, 100, 1);
    out.push(at(100, 100), at(200, 100));
    app.engine.strokeEnd(true);
    app.refresh();
    return out;
  });
  expect(shown).toEqual([[0, 0, 0], [255, 0, 0], [255, 255, 255]]);
});

test("merging from the menu keeps the look, and asks before hidden layers are lost", async () => {
  await scene();
  const before = await pixel(150, 150);
  await act("merge-down");
  await finished();
  expect((await active()).layers.map((l: any) => l.id)).toEqual([1, 2]);
  (await pixel(150, 150)).forEach((v, i) => expect(Math.abs(v - before[i]!)).toBeLessThanOrEqual(1));
  await command("layer.add");
  await command("layer.set", { id: (await active()).layer, visible: false });
  await act("flatten");
  await page.wait("the question", () => !!document.querySelector("dialog"));
  await page.key("Escape");
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  expect((await active()).layers.length).toBe(3);
  await act("flatten");
  await page.wait("the question", () => !!document.querySelector("dialog"));
  await page.run(() => document.querySelector<HTMLElement>("dialog .primary")!.click());
  await page.wait("one layer", () => (globalThis as any).webstudio.app.doc.layers.length === 1);
  await page.key("z", 2);
  expect((await active()).layers.length).toBe(3);
});

test("selected pixels move to their own layer, and the image can be turned", async () => {
  await fresh(300, 200, [10, 20, 30]);
  await command("select.rectangle", { x: 20, y: 30, width: 50, height: 40 });
  await act("selection-cut");
  expect((await active()).layers.length).toBe(2);
  await command("layer.set", { id: 1, visible: false });
  expect(await pixel(20, 30)).toEqual([10, 20, 30, 255]);
  expect((await pixel(19, 30))[3]).toBe(0);
  await act("rotate-right");
  const d = await active();
  expect([d.width, d.height, d.selection]).toEqual([200, 300, true]);
  expect(await pixel(199 - 30, 20)).toEqual([10, 20, 30, 255]);
  expect(await difference()).toBeLessThanOrEqual(SOLID);
  await act("rotate-left");
  expect(await pixel(20, 30)).toEqual([10, 20, 30, 255]);
});
