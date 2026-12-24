import { expect, test } from "bun:test";
import { active, command, fresh, page, pixel, useBrowser } from "./helpers.ts";

useBrowser();

test("layer panel actions change the image and undo", async () => {
  await fresh(100, 100, [255, 0, 0]);
  const press = (label: string) => page.run((l) => document.querySelector<HTMLElement>(`#layers [aria-label="${l}"]`)!.click(), label);
  await press("Add layer");
  expect((await active()).layers.length).toBe(2);
  await command("paint.fill", { layer: 2, color: [0, 0, 255] });
  await press("Hide Layer 2");
  expect(await pixel(5, 5)).toEqual([255, 0, 0, 255]);
  await press("Show Layer 2");
  await press("Move layer down");
  expect((await active()).layers.map((l: any) => l.id)).toEqual([2, 1]);
  await page.key("z", 2);
  expect((await active()).layers.map((l: any) => l.id)).toEqual([1, 2]);
  await press("Duplicate layer");
  await press("Group layer");
  await press("Delete layer");
  expect((await active()).layers.length).toBe(2);
});

test("one slider drag is one undo step", async () => {
  await fresh(20, 20);
  await page.run(() => {
    const s = document.querySelector<HTMLInputElement>('[aria-label="Layer opacity"]')!;
    for (const v of ["0.9", "0.6", "0.3"]) {
      s.value = v;
      s.dispatchEvent(new Event("input", { bubbles: true }));
    }
  });
  expect((await active()).layers[0].opacity).toBeCloseTo(0.3, 5);
  await command("history.undo");
  expect((await active()).layers[0].opacity).toBe(1);
});

test("the action finder runs what it finds", async () => {
  await fresh(20, 20);
  await page.key("k", 2);
  await page.type("duplicate");
  await page.key("Enter");
  expect((await active()).layers.length).toBe(2);
});
