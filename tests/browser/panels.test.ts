import { expect, test } from "bun:test";
import { active, command, drop, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const open = (name: string) => page.run((n) => void ((globalThis as any).webstudio.app.panels[n] = true), name);
const paint = (color: number[], x: number) => command("paint.stroke", { brush: { layer: 1, color, size: 20, hardness: 1 }, points: [[x, 20, 1], [x, 80, 1]] });

test("one click in the history goes to any step", async () => {
  await fresh(200, 100);
  await paint([200, 0, 0], 30);
  await paint([0, 200, 0], 90);
  await paint([0, 0, 200], 150);
  await act("panel-history");
  const steps = () => page.run(() => [...document.querySelectorAll("#history button[aria-current], #history li button")].length);
  const click = (i: number) => page.run((n) => document.querySelectorAll<HTMLElement>("#history li button")[n]!.click(), i);
  expect(await page.run(() => document.querySelectorAll("#history li").length)).toBe(4);
  await click(1);
  expect([await pixel(30, 50), await pixel(90, 50), await pixel(150, 50)]).toEqual([[200, 0, 0, 255], [255, 255, 255, 255], [255, 255, 255, 255]]);
  // The later steps stay, until something else changes.
  expect(await steps()).toBe(4);
  expect(await page.run(() => [...document.querySelectorAll("#history li button")].findIndex((b) => b.getAttribute("aria-current") === "step"))).toBe(1);
  await click(3);
  expect(await pixel(150, 50)).toEqual([0, 0, 200, 255]);
  await click(0);
  expect(await pixel(30, 50)).toEqual([255, 255, 255, 255]);
  await paint([9, 9, 9], 60);
  expect(await page.run(() => document.querySelectorAll("#history li").length)).toBe(2);
  await page.run(() => document.querySelector<HTMLElement>('[aria-label="Close the History panel"]')!.click());
  expect(await page.run(() => !!document.getElementById("history"))).toBe(false);
});

test("the navigator shows the picture and follows the view", async () => {
  await fresh(800, 400, [255, 255, 255]);
  await command("paint.stroke", { brush: { layer: 1, color: [200, 0, 0], size: 200, hardness: 1 }, points: [[700, 100, 1]] });
  await open("navigator");
  const small = (x: number, y: number) => page.run((u, v) => { const c = document.querySelector<HTMLCanvasElement>(".navigator canvas")!; return [...c.getContext("2d")!.getImageData(u * c.width, v * c.height, 1, 1).data]; }, x, y);
  await page.wait("the picture", () => { const c = document.querySelector<HTMLCanvasElement>(".navigator canvas")!; return c.getContext("2d")!.getImageData(0.875 * c.width, 0.25 * c.height, 1, 1).data[0] === 200; });
  expect(await small(0.875, 0.25)).toEqual([200, 0, 0, 255]);
  expect(await small(0.2, 0.7)).toEqual([255, 255, 255, 255]);
  await page.run(() => (globalThis as any).webstudio.app.zoomTo(4));
  const at = await page.run(() => { const r = document.querySelector(".navigator")!.getBoundingClientRect(); return [r.x + r.width * 0.875, r.y + r.height * 0.25] as [number, number]; });
  await page.mouse("mousePressed", ...at);
  await page.mouse("mouseReleased", ...at);
  const [x, y] = await page.run(() => (globalThis as any).webstudio.app.middle);
  expect(Math.abs(x - 700)).toBeLessThan(3);
  expect(Math.abs(y - 100)).toBeLessThan(3);
  // The frame is as large as what the window shows, also when the view is turned.
  const frame = () => page.run(() => {
    const p = document.querySelector(".navigator polygon")!.getAttribute("points")!.split(" ").map((s) => s.split(",").map(Number));
    const main = document.querySelector("main")!;
    const { width, clientWidth } = document.querySelector<HTMLCanvasElement>(".navigator canvas")!;
    return [Math.hypot(p[1]![0]! - p[0]![0]!, p[1]![1]! - p[0]![1]!) * (800 / width) * 4 / main.clientWidth, clientWidth];
  });
  expect((await frame())[0]).toBeCloseTo(1, 1);
  await page.run(() => (globalThis as any).webstudio.app.turn(40));
  expect((await frame())[0]).toBeCloseTo(1, 1);
  await page.run(() => { const { app } = (globalThis as any).webstudio; app.turn(0); app.panels.navigator = false; });
});

test("the readout matches the engine", async () => {
  await fresh(200, 100, null);
  await command("paint.stroke", { brush: { layer: 1, color: [70, 130, 180], size: 40, hardness: 1, opacity: 0.6 }, points: [[50, 50, 1]] });
  await open("info");
  await tool("Move");
  const info = () => page.run(() => [...document.querySelectorAll("#info dd")].map((d) => d.textContent));
  await page.drag([[50.5, 50.5]]);
  const [r, g, b, a] = (await pixel(50, 50)) as [number, number, number, number];
  expect((await info()).slice(0, 5)).toEqual(["50, 50", `#${[r, g, b].map((v) => v.toString(16).padStart(2, "0")).join("")}`, `${r}, ${g}, ${b}`, expect.stringMatching(/^20[678]°, 4\d%, \d\d%$/), `${Math.round((a / 255) * 100)}%`]);
  const box = await page.run(() => { const { app } = (globalThis as any).webstudio; return app.engine.extent([app.layer.id]); });
  expect(box.w).toBeGreaterThanOrEqual(40);
  expect((await info()).slice(5)).toEqual([`${box.x}, ${box.y}`, `${box.w} × ${box.h} px`]);
  await page.drag([[150.5, 50.5]]);
  expect((await info()).slice(0, 2)).toEqual(["150, 50", "Transparent"]);
  await page.run(() => void ((globalThis as any).webstudio.app.panels.info = false));
});

test("hex, RGB, HSL and the wheel agree", async () => {
  await fresh(40, 30);
  const color = () => page.run(() => [...(globalThis as any).webstudio.app.options.color]);
  const type = (label: string, text: string) => page.run((l, t) => {
    const f = document.querySelector<HTMLInputElement>(`#color [aria-label="${l}"]`)!;
    f.value = t;
    f.dispatchEvent(new Event("change", { bubbles: true }));
  }, label, text);
  const by = (what: string) => page.run((w) => { const s = document.querySelector<HTMLSelectElement>("#color select")!; s.value = w; s.dispatchEvent(new Event("change", { bubbles: true })); }, what);
  await type("Color as hex", "4682B4");
  expect(await color()).toEqual([70, 130, 180]);
  await type("Color as hex", "blue-ish");
  expect(await color()).toEqual([70, 130, 180]);
  expect(await notices()).toContain("Write a color like");
  await page.run(() => (globalThis as any).webstudio.app.notices = []);
  await type("Green as a number", "0");
  expect(await color()).toEqual([70, 0, 180]);
  await by("hsl");
  await type("Hue as a number", "120");
  await type("Saturation as a number", "100");
  await type("Lightness as a number", "50");
  expect(await color()).toEqual([0, 255, 0]);
  // Without saturation there is no hue in the color, but the control keeps it.
  await type("Saturation as a number", "0");
  expect(await color()).toEqual([128, 128, 128]);
  await type("Saturation as a number", "100");
  expect(await color()).toEqual([0, 255, 0]);
  await by("wheel");
  const wheel = await page.run(() => { const r = document.querySelector(".wheel")!.getBoundingClientRect(); return [r.x + 70, r.y + 70] as [number, number]; });
  const press = async (x: number, y: number) => {
    await page.mouse("mousePressed", wheel[0] + x, wheel[1] + y);
    await page.mouse("mouseReleased", wheel[0] + x, wheel[1] + y);
  };
  await press(0, -64);
  expect(await color()).toEqual([255, 0, 0]);
  await press(-38, -38);
  expect(await color()).toEqual([255, 255, 255]);
  await press(38, -38);
  expect(await color()).toEqual([255, 0, 0]);
  // What the wheel shows at a place is the color that a press there gives.
  await press(64, 0);
  const [r, g, b] = (await color()) as [number, number, number];
  expect(Math.abs(r - 128)).toBeLessThan(4);
  expect([g, b]).toEqual([255, 0]);
  await by("rgb");
});

test("swatches are chosen, kept and shared as a file", async () => {
  await fresh(40, 30);
  await open("swatches");
  await page.run(() => void ((globalThis as any).webstudio.app.options.color = [12, 34, 56]));
  await act("swatch-add");
  const names = () => page.run(() => [...document.querySelectorAll("#swatches .swatches button")].map((b) => b.getAttribute("aria-label")));
  expect((await names()).at(-1)).toBe("#0c2238");
  await page.run(() => document.querySelector<HTMLElement>('#swatches [aria-label="#c0392b"]')!.click());
  expect(await page.run(() => [...(globalThis as any).webstudio.app.options.color])).toEqual([192, 57, 43]);
  const file = await page.run(() => (globalThis as any).webstudio.app.swatches.file());
  expect(file).toStartWith("GIMP Palette\n");
  await page.run(() => {
    const b = document.querySelector<HTMLElement>('#swatches [aria-label="#0c2238"]')!;
    b.dispatchEvent(new KeyboardEvent("keydown", { key: "Delete", bubbles: true }));
  });
  expect(await names()).not.toContain("#0c2238");
  // The key changed the swatches, and not the picture.
  expect((await active()).undo).toBeNull();
  await drop("mine.gpl", Buffer.from(`${file}250 1 2\tSignal\n`).toString("base64"));
  await page.wait("the colors", () => document.querySelector('#swatches [aria-label="Signal, #fa0102"]'));
  expect(await names()).toContain("#0c2238");
  expect(await notices()).toContain("2 colors were added");
  await page.run(() => (globalThis as any).webstudio.app.notices = []);
  await drop("bad.gpl", Buffer.from("GIMP Palette\n1 2 x").toString("base64"));
  await page.wait("the error", () => document.querySelector("#notices .error"));
  expect(await notices()).toContain("damaged");
  await page.run(() => { const { app } = (globalThis as any).webstudio; app.notices = []; app.swatches.reset(); app.panels.swatches = false; });
});
