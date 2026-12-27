import { expect, test } from "bun:test";
import { active, chrome, command, difference, differences, finished, fresh, page, scene, server, setPage, SOFT, SOLID, useBrowser } from "./helpers.ts";

useBrowser();

const menu = async (...titles: string[]) => {
  for (const title of titles) {
    await page.run((t) => {
      const all = [...document.querySelectorAll<HTMLElement>("[role=menubar] button, [role=menu] button")];
      const b = all.find((e) => e.textContent!.trim().startsWith(t));
      if (!b) throw new Error(`No ${t} in ${all.map((e) => e.textContent)}`);
      b.click();
    }, title);
    await page.run(() => new Promise((r) => setTimeout(r, 50)));
  }
};
const ramp = (layer: number, target = "pixels") =>
  command("paint.gradient", { brush: { layer, target, color: [0, 0, 0] }, end: [255, 255, 255], from: [0, 0], to: [500, 0] });

/** How many different values of green a row on the GPU has. */
const steps = () =>
  page.run(() => {
    const { app } = (globalThis as any).webstudio;
    const doc = app.engine.state().active;
    const px = app.renderer.readOverGray(doc);
    const row = Array.from({ length: doc.width }, (_, x) => px[(10 * doc.width + x) * 4 + 1]);
    return new Set(row).size;
  });

/** A gradient that is squeezed into a tenth of the range, merged, and spread out again. */
async function squeezed(): Promise<void> {
  await ramp(1);
  await command("layer.add_adjustment", { settings: { levels: { out_black: 100, out_white: 125 } } });
  await command("document.flatten");
  await finished();
  await command("layer.add_adjustment", { settings: { levels: { in_black: 100, in_white: 125 } } });
}

test("with 16 bits, a gradient has no bands after strong changes", async () => {
  await fresh(500, 40);
  await squeezed();
  expect(await steps()).toBeLessThan(30);
  await fresh(500, 40);
  await menu("Image", "Color depth", "16 bits per channel");
  expect((await active()).bits).toBe(16);
  await squeezed();
  expect(await steps()).toBeGreaterThan(200);
  expect(await difference()).toBeLessThanOrEqual(SOLID);
  await menu("Image", "Color depth", "8 bits per channel");
  expect((await active()).bits).toBe(8);
  expect(await steps()).toBeLessThan(30);
  await command("history.undo");
  expect((await active()).bits).toBe(16);
});

test("the GPU and the engine agree with 16 bits", async () => {
  await scene();
  await command("document.set_depth", { bits: 16 });
  await command("mask.add", { id: 2 });
  await ramp(2, "mask");
  await command("layer.add_fill", { fill: { kind: "gradient", color: [255, 0, 0], end: [0, 0, 255], opacity: 0.5, to: [320, 300] } });
  const all = await differences([
    ["", {}],
    ["layer.set", { id: 2, mode: "overlay" }],
    ["layer.set", { id: 2, mode: "luminosity", opacity: 0.5 }],
    ["layer.add_adjustment", { settings: { hue_saturation: { hue: 40 } } }],
    ["layer.set_style", { id: 2, style: { gradient: { color: [0, 0, 0], end: [255, 255, 255], opacity: 0.7, angle: 30 }, shadow: { color: [0, 0, 0], opacity: 0.5, size: 8, distance: 4, angle: 120 } } }],
    ["layer.add_filter", { id: 2, filter: { gaussian_blur: { radius: 3 } } }],
  ]);
  console.log("differences:", all);
  for (const d of all) expect(d).toBeLessThanOrEqual(SOFT);
});

test("16 bits stay after a tab is killed", async () => {
  await fresh(500, 40);
  await command("document.set_depth", { bits: 16 });
  await squeezed();
  const read = () => page.run(() => [...(globalThis as any).webstudio.app.engine.composite(0, 10, 500, 1)]);
  const before = await read();
  await page.run(() => (globalThis as any).webstudio.recovery.store());
  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "layers/");
  await page.wait("the offer", () => document.querySelector("dialog")?.textContent?.includes("Recover unsaved work?"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the document", () => (globalThis as any).webstudio.app.doc?.layers.length === 2);
  expect((await active()).bits).toBe(16);
  expect(await read()).toEqual(before);
});
