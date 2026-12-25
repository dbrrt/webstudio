import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();
const ALT = 1;

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const options = (o: object) => page.run((v) => void Object.assign((globalThis as any).webstudio.app.options, v), o);
const click = (x: number, y: number, keys = 0) => page.drag([[x, y]], keys);
const picked = (points: [number, number][]) => page.run((list) => list.map(([x, y]) => (globalThis as any).webstudio.app.engine.selected(x, y) as boolean), points);
/** Fills the fields of the open form by their labels, and accepts it. */
async function answer(values: Record<string, string>): Promise<void> {
  await page.wait("the form", () => document.querySelector("dialog [type=submit]"));
  await page.run((v) => {
    for (const [label, value] of Object.entries(v)) {
      const f = [...document.querySelectorAll("dialog label")].find((l) => l.textContent!.includes(label))!.querySelector<HTMLInputElement>("input, select")!;
      f.value = value;
      for (const type of ["input", "change"]) f.dispatchEvent(new Event(type, { bubbles: true }));
    }
    document.querySelector<HTMLElement>("dialog [type=submit]")!.click();
  }, values);
  await page.wait("the form to close", () => !document.querySelector("dialog") && !(globalThis as any).webstudio.app.engine.changing);
}
/** A dark box on a light document. */
async function boxed(): Promise<void> {
  await fresh(300, 200, [235, 235, 230]);
  await options({ size: 30, tolerance: 24, combine: "replace", opacity: 1, hardness: 1 });
  await command("select.rectangle", { x: 100, y: 50, width: 100, height: 100 });
  await command("paint.fill", { layer: 1, color: [180, 40, 30] });
  await command("select.none");
}

test("a polygon closes on its first point, with Enter, and goes back with Backspace", async () => {
  await boxed();
  await tool("Polygon");
  for (const [x, y] of [[20, 20], [120, 20], [120, 90]] as const) await click(x, y);
  expect((await active()).selection).toBe(false);
  await click(20, 20);
  expect((await active()).selection).toBe(true);
  expect(await picked([[100, 30], [40, 80]])).toEqual([true, false]);
  await command("select.none");
  for (const [x, y] of [[20, 20], [120, 20], [280, 190], [120, 90]] as const) {
    await click(x, y);
    if (x === 280) await page.key("Backspace");
  }
  await page.key("Enter");
  expect(await picked([[100, 30], [150, 90]])).toEqual([true, false]);
  await command("select.none");
  await click(20, 20);
  await click(120, 20);
  await page.key("Escape");
  await click(120, 90);
  await page.key("Enter");
  expect((await active()).selection).toBe(false);
  await page.key("Escape");
});

test("the magnetic outline follows the edges of a box", async () => {
  await boxed();
  await tool("Magnetic");
  // Each click is a few pixels off, and the document is shown at a scale of about one.
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.view = { ...app.view, scale: app.dpr * 2, x: 0, y: 0 };
  });
  for (const [x, y] of [[103, 53], [197, 48], [203, 147], [98, 152]] as const) await click(x, y);
  await page.key("Enter");
  expect(await picked([[150, 52], [150, 48], [198, 100], [201, 100], [150, 148], [150, 152], [101, 100], [98, 100]])).toEqual([true, false, true, false, true, false, true, false]);
  expect(await notices()).toBe("");
});

test("quick selection stops at the edge, and Alt takes away", async () => {
  await boxed();
  await tool("Quick select");
  await page.drag([[110, 100], [150, 100]]);
  expect(await picked([[101, 51], [198, 148], [98, 100], [203, 100]])).toEqual([true, true, false, false]);
  await page.drag([[150, 100]], ALT);
  expect(await picked([[101, 51], [150, 100]])).toEqual([false, false]);
});

test("dragging inside a selection moves it, and the pixels stay", async () => {
  await boxed();
  await command("select.rectangle", { x: 100, y: 50, width: 50, height: 50 });
  await tool("Box");
  await page.drag([[120, 70], [130, 75], [160, 100]]);
  expect(await picked([[105, 55], [185, 125]])).toEqual([false, true]);
  expect(await pixel(105, 55)).toEqual([180, 40, 30, 255]);
  await page.key("ArrowRight");
  expect(await picked([[140, 100], [190, 100]])).toEqual([false, true]);
  await command("history.undo");
  await command("history.undo");
  expect(await picked([[105, 55]])).toEqual([true]);
  await click(120, 70);
  expect((await active()).selection).toBe(false);
  await act("select-subject");
  expect(await picked([[105, 55], [150, 100], [90, 100]])).toEqual([true, true, false]);
  void act("select-transform");
  await answer({ "Width": "50" });
  expect(await picked([[110, 100], [150, 100]])).toEqual([false, true]);
});

test("painting on the selection shows a red cover, and saved selections come back", async () => {
  await boxed();
  await act("select-paint");
  await tool("Paint");
  await page.drag([[50, 100], [80, 100]]);
  expect(await picked([[60, 100], [60, 60]])).toEqual([true, false]);
  expect(await pixel(60, 100)).toEqual([235, 235, 230, 255]);
  // What the canvas shows, not the document.
  const seen = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
    app.renderer.draw(app.doc, app.view, [0, 0, 0], app.dpr, 0);
    const c = app.renderer.canvas as HTMLCanvasElement;
    const gl = c.getContext("webgl2")!;
    return [[60, 100], [60, 60]].map(([x, y]) => {
      const out = new Uint8Array(4);
      gl.readPixels(Math.floor((x! + 0.5 - app.view.x) * app.view.scale), c.height - 1 - Math.floor((y! + 0.5 - app.view.y) * app.view.scale), 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, out);
      return [...out];
    });
  });
  expect(seen[0]!.slice(0, 3)).toEqual([235, 235, 230]);
  expect(seen[1]![0]! - seen[1]![1]!).toBeGreaterThan(80);
  await tool("Erase");
  await page.drag([[50, 100]]);
  expect(await picked([[50, 100], [80, 100]])).toEqual([false, true]);
  await act("select-paint");
  void act("select-save");
  await answer({ Name: "Left" });
  expect((await active()).saved).toEqual(["Left"]);
  void act("select-hue");
  await answer({ Hue: "4" });
  expect(await picked([[150, 100], [80, 100]])).toEqual([true, false]);
  void act("select-load");
  await answer({ "What to do": "add" });
  expect(await picked([[150, 100], [80, 100]])).toEqual([true, true]);
  void act("select-load");
  await answer({ "What to do": "delete" });
  expect((await active()).saved).toEqual([]);
  void act("select-lightness");
  await answer({ "From": "80" });
  expect(await picked([[150, 100], [20, 20]])).toEqual([false, true]);
  expect(await notices()).toBe("");
});
