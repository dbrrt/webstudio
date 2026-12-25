import { expect, test } from "bun:test";
import { active, command, difference, fresh, notices, page, pixel, SOFT, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const set = (label: string, value: string) => page.run((l, v) => {
  const f = [...document.querySelectorAll<HTMLInputElement>(".properties input, .properties select")].find((e) => e.ariaLabel === l || e.closest("label")?.textContent?.trim().startsWith(l))!;
  f.value = v;
  for (const type of ["input", "change"]) f.dispatchEvent(new Event(type, { bubbles: true }));
}, label, value);

test("a fill layer covers the canvas and is edited in its panel", async () => {
  await fresh(700, 500, [255, 255, 255]);
  await page.run(() => { (globalThis as any).webstudio.app.options.color = [10, 200, 30]; });
  await act("add-fill-color");
  expect(await pixel(699, 499)).toEqual([10, 200, 30, 255]);
  await set("Color", "#0a0b0c");
  expect(await pixel(300, 300)).toEqual([10, 11, 12, 255]);
  await set("Kind of fill", "gradient");
  await set("Last color", "#fa0b0c");
  await set("Start across (px)", "0");
  await set("End across (px)", "700");
  await set("End down (px)", "0");
  const [left, right] = [await pixel(5, 250), await pixel(690, 250)] as [number[], number[]];
  expect(left[0]!).toBeLessThan(20);
  expect(right[0]!).toBeGreaterThan(240);
  await command("document.resize_canvas", { width: 900, height: 600 });
  expect((await pixel(899, 599))[0]!).toBe(250);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  // Every step can be undone, back to the plain image.
  await command("history.undo");
  expect((await pixel(690, 250))[0]!).toBeGreaterThan(240);
  expect(await notices()).toBe("");
});

test("a pattern layer repeats without a seam, and explains what is missing", async () => {
  await fresh(600, 300, [255, 255, 255]);
  await act("add-fill-pattern");
  expect(await notices()).toContain("Make a pattern first");
  await command("select.rectangle", { x: 0, y: 0, width: 8, height: 20 });
  await command("paint.fill", { layer: 1, color: [200, 0, 0] });
  await command("select.rectangle", { x: 0, y: 0, width: 20, height: 20 });
  await act("pattern-make");
  await command("select.none");
  await act("add-fill-pattern");
  expect((await active()).layers.at(-1).cover.kind).toBe("pattern");
  for (const x of [3, 263, 583]) expect(await pixel(x, 250)).toEqual([200, 0, 0, 255]);
  for (const x of [10, 255, 599]) expect(await pixel(x, 250)).toEqual([255, 255, 255, 255]);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  // A solid layer shares its tiles, so moving, masking and rasterizing must not mix them up.
  await command("select.ellipse", { x: 100, y: 50, width: 300, height: 200 });
  await act("add-fill-color");
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  const { layer } = await active();
  await command("select.none");
  await command("layer.rasterize", { id: layer });
  await command("select.rectangle", { x: 200, y: 100, width: 30, height: 30 });
  await command("paint.fill", { layer, color: [1, 2, 250] });
  expect(await pixel(215, 115)).toEqual([1, 2, 250, 255]);
  expect((await pixel(300, 150))[2]!).not.toBe(250);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
});
