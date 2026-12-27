import { expect, test } from "bun:test";
import { active, chrome, command, difference, drop, fresh, notices, page, scene, server, setPage, SOFT, SOLID, useBrowser } from "./helpers.ts";

useBrowser();

function cube(size: number, f: (c: number[]) => number[]): string {
  const rows = [`LUT_3D_SIZE ${size}`];
  for (let b = 0; b < size; b++) for (let g = 0; g < size; g++) for (let r = 0; r < size; r++) rows.push(f([r, g, b].map((v) => v / (size - 1))).map((v) => v.toFixed(6)).join(" "));
  return rows.join("\n");
}
const warm = cube(9, ([r, g, b]) => [Math.sqrt(r!), g! * 0.9 + 0.05, b! * b!]);

test("a dropped .cube file becomes a layer, and the GPU and engine agree", async () => {
  await scene();
  await drop("Warm evening.cube", Buffer.from(warm).toString("base64"));
  await page.wait("the layer", () => (globalThis as any).webstudio.app.doc.layers.length === 3);
  expect((await active()).layers.at(-1)).toMatchObject({ name: "Warm evening", kind: "adjustment", adjustment: { lookup: { size: 9 } } });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await command("layer.set", { id: 3, mode: "screen", opacity: 0.6 });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await fresh(300, 200, [90, 140, 200]);
  await drop("Warm.cube", Buffer.from(warm).toString("base64"));
  await page.wait("the layer", () => (globalThis as any).webstudio.app.doc.layers.length === 2);
  expect(await difference()).toBeLessThanOrEqual(SOLID);
});

test("a damaged table is refused with a reason", async () => {
  await fresh(20, 20);
  await drop("bad.cube", Buffer.from("LUT_3D_SIZE 2\n0 0 0").toString("base64"));
  await page.wait("a notice", () => document.querySelector("#notices .error"));
  expect(await notices()).toContain("bad.cube: This file is damaged or incomplete.");
  expect((await active()).layers.length).toBe(1);
});

test("a table comes back after the tab is killed", async () => {
  await fresh(300, 200, [90, 140, 200]);
  await drop("Warm.cube", Buffer.from(warm).toString("base64"));
  await page.wait("the layer", () => (globalThis as any).webstudio.app.doc.layers.length === 2);
  const colors = () => page.run(() => [...(globalThis as any).webstudio.app.engine.composite(5, 5, 1, 1)]);
  const before = await colors();
  await page.run(() => (globalThis as any).webstudio.recovery.store());
  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "layers/");
  await page.wait("the offer", () => document.querySelector("dialog")?.textContent?.includes("Recover unsaved work?"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the document", () => (globalThis as any).webstudio.app.doc?.layers.length === 2);
  expect(await colors()).toEqual(before);
});
