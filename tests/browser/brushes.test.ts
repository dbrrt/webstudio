import { expect, test } from "bun:test";
import { active, command, drop, fresh, notices, page, pixel, server, tool, useBrowser } from "./helpers.ts";

useBrowser();
const SHIFT = 8;

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const options = (o: object) => page.run((v) => void Object.assign((globalThis as any).webstudio.app.options, v), o);
const reset = () => page.run(() => void (globalThis as any).webstudio.actions.find((a: any) => a.id === "brush-reset").run());
/** Where a point of the document is on the page. */
const at = (x: number, y: number) => page.run((x, y) => {
  const { app } = (globalThis as any).webstudio;
  const r = app.renderer.canvas.getBoundingClientRect();
  return [r.left + ((x - app.view.x) * app.view.scale) / app.dpr, r.top + ((y - app.view.y) * app.view.scale) / app.dpr];
}, x, y) as Promise<[number, number]>;
const image = () => page.run(() => {
  const { app } = (globalThis as any).webstudio;
  return [...app.engine.composite(0, 0, app.doc.width, app.doc.height)] as number[];
});

test("a tip made from the selection stamps the same pixels", async () => {
  await fresh(200, 100, [255, 255, 255]);
  await reset();
  await command("select.rectangle", { x: 10, y: 10, width: 30, height: 20 });
  await command("paint.gradient", { brush: { layer: 1, color: [0, 0, 0] }, from: [10, 0], to: [40, 0], end: [200, 200, 200] });
  await act("brush-tip");
  expect(await notices()).toBe("");
  await command("select.none");
  await tool("Paint");
  await options({ color: [0, 0, 0] });
  await page.drag([[115, 60]]);
  for (const x of [0, 8, 29]) expect(Math.abs((await pixel(100 + x, 60))[0]! - (await pixel(10 + x, 20))[0]!)).toBeLessThanOrEqual(1);
  expect((await pixel(98, 60))[0]).toBe(255);
});

test("a saved brush survives a reload, and can be shared as a file", async () => {
  await fresh(60, 60);
  await options({ size: 33, spacing: 0.5, scatter: 1, flow: 0.4 });
  await act("brush-save");
  await page.wait("the form", () => document.querySelector("dialog input"));
  await page.run(() => {
    const f = document.querySelector<HTMLInputElement>("dialog input")!;
    f.value = "Dry";
    f.dispatchEvent(new Event("input", { bubbles: true }));
    document.querySelector<HTMLElement>("dialog [type=submit]")!.click();
  });
  await page.wait("the brush", () => (globalThis as any).webstudio.app.brushes.list.length === 1);
  const file = await page.run(() => (globalThis as any).webstudio.app.brushes.file((globalThis as any).webstudio.app.brushes.list) as string);
  await page.open(server.url);
  const dry = () => page.run(() => {
    const { app } = (globalThis as any).webstudio;
    const b = app.brushes.list[0];
    if (!b) return null;
    app.brushes.use(b);
    const { size, spacing, scatter, flow, tip } = app.options;
    return { name: b.name, size, spacing, scatter, flow, tips: app.brushes.tips.length, known: tip === 0 || app.brushes.tips.some((t: any) => t.id === tip) };
  });
  const want = { name: "Dry", size: 33, spacing: 0.5, scatter: 1, flow: 0.4, tips: 1, known: true };
  expect(await dry()).toEqual(want);
  await page.run(() => localStorage.removeItem("brushes"));
  await page.open(server.url);
  expect(await dry()).toBeNull();
  await fresh(60, 60);
  await drop("dry.json", Buffer.from(file).toString("base64"));
  await page.wait("the notice", () => document.querySelector("#notices .notice"));
  expect(await notices()).toContain("“Dry”");
  expect(await dry()).toEqual(want);
  // Its tip came along and can be painted with.
  expect(await command("paint.stroke", { brush: { layer: 1, tip: await page.run(() => (globalThis as any).webstudio.app.options.tip) }, points: [[30, 30, 1]] })).toBe(true);
  await drop("broken.json", Buffer.from('{"webstudio_brushes":1,"brushes":[{"name":3}],"tips":[]}').toString("base64"));
  await page.wait("the error", () => document.querySelector("#notices .error"));
  expect(await notices()).toContain("damaged");
});

test("Shift joins the last point with a straight line", async () => {
  await fresh(200, 100, [255, 255, 255]);
  await reset();
  await options({ size: 6, color: [0, 0, 0] });
  await tool("Paint");
  await page.drag([[20, 20]]);
  expect((await pixel(100, 50))[0]).toBe(255);
  await page.drag([[180, 80]], SHIFT);
  expect((await pixel(100, 50))[0]).toBeLessThan(40);
  expect((await pixel(180, 80))[0]).toBeLessThan(40);
  expect((await active()).undo).toBe("Paint");
});

test("symmetry, the pencil and the airbrush work with the pointer", async () => {
  await fresh(200, 100, [255, 255, 255]);
  await reset();
  await options({ size: 10, color: [0, 0, 0], mirror: "across" });
  await tool("Pencil");
  await page.drag([[20, 20], [60, 70]]);
  const px = await image();
  let dark = 0;
  for (let y = 0; y < 100; y++) for (let x = 0; x < 200; x++) {
    const v = px[(y * 200 + x) * 4]!;
    expect(v === 0 || v === 255).toBe(true);
    if (v !== px[(y * 200 + 199 - x) * 4]) throw new Error(`${x}, ${y} differs from the other half`);
    dark += v === 0 ? 1 : 0;
  }
  expect(dark).toBeGreaterThan(500);
  await options({ mirror: "none", size: 20, flow: 0.05, airbrush: true });
  await tool("Paint");
  const [x, y] = await at(100, 50);
  const seen = await page.run(async (x, y) => {
    const c = document.querySelector("#canvas")!;
    c.setPointerCapture = () => {};
    const { app } = (globalThis as any).webstudio;
    c.dispatchEvent(new PointerEvent("pointerdown", { clientX: x, clientY: y, button: 0, pointerId: 1, bubbles: true }));
    const first = app.engine.composite(100, 50, 1, 1)[0];
    await new Promise((r) => setTimeout(r, 500));
    c.dispatchEvent(new PointerEvent("pointerup", { clientX: x, clientY: y, button: 0, pointerId: 1, bubbles: true }));
    return [first, app.engine.composite(100, 50, 1, 1)[0]];
  }, x, y);
  expect(seen[1]!).toBeLessThan(seen[0]! - 25);
  await options({ airbrush: false, flow: 1 });
});
