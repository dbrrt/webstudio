import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();
const SHIFT = 8;

const settle = () => page.wait("the change", () => !(globalThis as any).webstudio.app.engine.changing);
const extent = () => page.run(() => { const { app } = (globalThis as any).webstudio; return app.engine.extent([app.layer.id]); });
const image = () => page.run(() => { const { app } = (globalThis as any).webstudio; let h = 0; for (const v of app.engine.thumb(app.layer.id, 200, 150)) h = (h * 31 + v) >>> 0; return h; });
/** Drags a handle to a point of the document. */
async function pull(handle: string, to: [number, number], keys = 0): Promise<void> {
  const from = await page.run((h) => {
    const r = document.querySelector(`#handles ${h}`)!.getBoundingClientRect();
    const { app } = (globalThis as any).webstudio;
    const c = app.renderer.canvas.getBoundingClientRect();
    return [app.view.x + ((r.x + r.width / 2 - c.x) * app.dpr) / app.view.scale, app.view.y + ((r.y + r.height / 2 - c.y) * app.dpr) / app.view.scale];
  }, handle) as [number, number];
  await page.drag([from, [(from[0] + to[0]) / 2, (from[1] + to[1]) / 2], to], keys);
  await settle();
}
async function box(): Promise<void> {
  await fresh(400, 300, [255, 255, 255]);
  await command("layer.add");
  await command("select.rectangle", { x: 100, y: 80, width: 60, height: 40 });
  await command("paint.gradient", { brush: { layer: 2, color: [250, 0, 0] }, from: [100, 80], to: [160, 120], end: [0, 0, 250] });
  await command("select.none");
}

test("the handles give the same result as the form's numbers, in one step", async () => {
  await box();
  await tool("Transform");
  await pull('[data-handle="1,1"]', [220, 160]);
  expect(await extent()).toEqual({ x: 100, y: 80, w: 120, h: 80 });
  // A second drag starts from the original pixels, so nothing gets softer.
  await pull('[data-handle="1,1"]', [190, 140]);
  const seen = await image();
  await command("history.undo");
  expect(await extent()).toEqual({ x: 100, y: 80, w: 60, h: 40 });
  await command("layer.transform", { id: 2, scale_x: 1.5, scale_y: 1.5, dx: 15, dy: 10 });
  expect(await image()).toBe(seen);
  await command("history.undo");
  await pull('[data-handle="turn"]', [200, 100], SHIFT);
  await pull(".body", [150, 130]);
  expect(await extent()).toEqual({ x: 130, y: 100, w: 40, h: 60 });
  await command("history.undo");
  expect((await active()).undo).not.toContain("ransform");
  expect(await notices()).toBe("");
});

test("corners and mesh points go where they are dragged", async () => {
  await box();
  await tool("Transform");
  await page.run(() => void ((globalThis as any).webstudio.app.options.shaping = "corners"));
  await pull('[data-handle="point 1"]', [200, 60]);
  expect((await pixel(194, 65))[1]!).toBeLessThan(60);
  // A dent cannot be drawn, so the last good shape stays.
  await pull('[data-handle="point 1"]', [105, 118]);
  const e = (await extent())!;
  expect(e.w).toBeGreaterThan(55);
  await command("history.undo");
  await page.run(() => void ((globalThis as any).webstudio.app.options.shaping = "mesh"));
  await pull('[data-handle="point 3"]', [180, 60]);
  expect((await extent())!.y).toBeLessThan(70);
  await command("history.undo");
  expect(await extent()).toEqual({ x: 100, y: 80, w: 60, h: 40 });
  expect(await notices()).toBe("");
});

test("the forms distort, bend and scale by content from the keyboard", async () => {
  await box();
  const open = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
  const answer = async (values: Record<string, string>) => {
    await page.wait("the form", () => !!document.querySelector("dialog form"));
    await page.run((v) => {
      for (const [k, x] of Object.entries(v)) {
        const f = [...document.querySelectorAll("dialog label")].find((l) => l.querySelector("span")!.textContent === k)!.querySelector<HTMLInputElement>("input, select")!;
        f.value = x;
        for (const type of ["input", "change"]) f.dispatchEvent(new Event(type, { bubbles: true }));
      }
      document.querySelector<HTMLFormElement>("dialog form")!.requestSubmit();
    }, values);
    await page.wait("the end of the form", () => !document.querySelector("dialog form"));
    await settle();
  };
  await open("distort");
  await answer({ "Top right, across (px)": "210" });
  expect((await extent())!.w).toBe(110);
  await command("history.undo");
  await open("bend");
  await answer({ Shape: "arc", "Amount (%)": "100" });
  await page.wait("the bend", () => { const { app } = (globalThis as any).webstudio; return app.engine.extent([2]).h > 45; });
  await command("history.undo");
  await open("scale-content");
  await answer({ "Width (px)": "45", "Height (px)": "50" });
  await page.wait("the new size", () => { const { app } = (globalThis as any).webstudio; return app.engine.extent([2]).w === 45; });
  expect(await extent()).toEqual({ x: 100, y: 80, w: 45, h: 50 });
});
