import { expect, test } from "bun:test";
import { active, fresh, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

/** The middle of the visible button or menu item with this text. */
const find = (text: string) => page.run((t) => {
  const b = [...document.querySelectorAll<HTMLElement>("#menus button")].find((x) => x.querySelector("span")!.textContent === t);
  const r = b?.getBoundingClientRect();
  return r ? [r.x + r.width / 2, r.y + r.height / 2] : null;
}, text);
async function hover(text: string): Promise<void> {
  const [x, y] = (await find(text))!;
  await page.mouse("mouseMoved", x!, y!);
}
async function click(text: string): Promise<void> {
  const [x, y] = (await find(text))!;
  await page.mouse("mouseMoved", x!, y!);
  await page.mouse("mousePressed", x!, y!);
  await page.mouse("mouseReleased", x!, y!);
}
const open = () => page.run(() => [...document.querySelectorAll("#menus [role=menu]")].map((m) => m.getAttribute("aria-label")));
const focused = () => page.run(() => document.activeElement?.querySelector("span")?.textContent ?? document.activeElement?.id);

test("menus work with the pointer", async () => {
  await fresh(400, 300, [10, 20, 30]);
  await click("File");
  expect(await open()).toEqual(["File"]);
  await hover("Layer");
  expect(await open()).toEqual(["Layer"]);
  await click("Add layer");
  expect(await open()).toEqual([]);
  expect((await active()).layers.length).toBe(2);
  await click("Layer");
  await hover("New adjustment layer");
  expect(await open()).toEqual(["Layer", "New adjustment layer"]);
  await click("Levels");
  expect((await active()).layers.length).toBe(3);
});

test("clicking away closes a menu without painting", async () => {
  await fresh(400, 300, [10, 20, 30]);
  await tool("Paint");
  await click("Help");
  await page.drag([[200, 150], [210, 150]]);
  expect(await open()).toEqual([]);
  expect((await active()).undo).toBe(null);
  expect(await pixel(200, 150)).toEqual([10, 20, 30, 255]);
});

test("menus work from the keyboard", async () => {
  await fresh(40, 30);
  await page.run(() => document.querySelector<HTMLElement>("#menus button")!.focus());
  await page.key("ArrowRight");
  await page.key("ArrowRight");
  await page.key("ArrowRight");
  expect(await focused()).toBe("Layer");
  await page.key("ArrowDown");
  expect(await focused()).toBe("Add layer");
  await page.key("ArrowDown");
  expect(await focused()).toBe("New adjustment layer");
  await page.key("ArrowRight");
  expect(await focused()).toBe("Levels");
  await page.key("ArrowLeft");
  expect(await focused()).toBe("New adjustment layer");
  await page.key("d");
  expect(await focused()).toBe("Duplicate layer");
  await page.key("Enter");
  expect(await open()).toEqual([]);
  expect(await focused()).toBe("canvas");
  expect((await active()).layers.length).toBe(2);
  await page.run(() => document.querySelector<HTMLElement>("#menus button")!.focus());
  await page.key("ArrowDown");
  await page.key("Escape");
  expect(await open()).toEqual([]);
  expect(await focused()).toBe("File");
});

test("actions that cannot run are dimmed", async () => {
  await fresh(40, 30);
  const dimmed = (text: string) => page.run((t) => [...document.querySelectorAll<HTMLButtonElement>("#menus [role=menu] button")].find((x) => x.querySelector("span")!.textContent === t)!.disabled, text);
  await click("Edit");
  expect(await dimmed("Undo")).toBe(true);
  expect(await dimmed("Clear pixels")).toBe(false);
  await page.key("Escape");
});

test("panels collapse from the header and the Window menu", async () => {
  await fresh(40, 30);
  const shown = () => page.run(() => !!document.querySelector('#layers [aria-label="Layer opacity"]'));
  expect(await shown()).toBe(true);
  await page.run(() => document.querySelector<HTMLElement>("#layers h2 button")!.click());
  expect(await shown()).toBe(false);
  await click("Window");
  await click("Layers panel");
  expect(await shown()).toBe(true);
});

test("the two colors swap and reset", async () => {
  await fresh(40, 30);
  const colors = () => page.run(() => {
    const o = (globalThis as any).webstudio.app.options;
    return [[...o.color], [...o.back]];
  });
  const [main, second] = (await colors()) as [number[], number[]];
  await page.key("x");
  expect(await colors()).toEqual([second, main]);
  await page.key("d");
  expect(await colors()).toEqual([[0, 0, 0], [255, 255, 255]]);
});

test("choosing a tool does not resize the canvas, and the image is fitted between the bars", async () => {
  await fresh(4000, 3000);
  const size = () => page.run(() => {
    const c = document.getElementById("canvas")!;
    return [c.clientWidth, c.clientHeight];
  });
  const before = await size();
  for (const t of ["Paint", "Fill", "Box", "Crop", "Move", "Pan"]) {
    await tool(t);
    expect(await size()).toEqual(before);
  }
  const edges = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    const c = app.renderer.canvas;
    const top = -app.view.y * app.view.scale;
    return [top, c.height - (top + 3000 * app.view.scale)];
  });
  expect(edges[0]!).toBeGreaterThan(0);
  expect(edges[0]!).toBeCloseTo(edges[1]!, 0);
});

test("the tools float over the image, move, and stay inside the image area", async () => {
  const resize = (height: number) => page.send("Emulation.setDeviceMetricsOverride", { width: 1000, height, deviceScaleFactor: 1, mobile: false });
  await resize(900);
  await fresh(4000, 3000);
  const box = () => page.run(() => {
    const [t, m] = ["#tools", "main"].map((s) => document.querySelector(s)!.getBoundingClientRect()) as [DOMRect, DOMRect];
    return { left: t.left - m.left, top: t.top - m.top, right: m.right - t.right, bottom: m.bottom - t.bottom };
  });
  const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
  /** Drags the grip by this many pixels. */
  const drag = async (dx: number, dy: number) => {
    const [x, y] = await page.run(() => {
      const r = document.querySelector("#tools .grip")!.getBoundingClientRect();
      return [r.x + r.width / 2, r.y + r.height / 2] as [number, number];
    });
    await page.mouse("mousePressed", x, y);
    await page.mouse("mouseMoved", x + dx / 2, y + dy / 2);
    await page.mouse("mouseMoved", x + dx, y + dy);
    await page.mouse("mouseReleased", x + dx, y + dy);
  };
  const imageLeft = () => page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.fit();
    return (-app.view.x * app.view.scale) / app.dpr;
  });
  expect(await box()).toMatchObject({ left: 8, top: 8 });
  expect(await imageLeft()).toBeGreaterThan(82);
  await drag(120, 15);
  expect(await box()).toMatchObject({ left: 128, top: 23 });
  expect((await active()).undo).toBe(null);
  await drag(3000, 3000);
  expect(await box()).toMatchObject({ right: 8, bottom: 8 });
  await page.key("ArrowLeft");
  expect((await box()).right).toBe(24);
  await page.open(await page.run(() => location.href));
  await fresh(4000, 3000); // The panels only show with a document.
  expect((await box()).right).toBe(24);
  await act("tools-right");
  expect(await box()).toMatchObject({ right: 8, top: 8 });
  await act("tools-left");
  expect(await box()).toMatchObject({ left: 8, top: 8 });
  // Without room to move down, dragging sideways keeps the tools at the top when the window grows.
  await resize(500);
  await drag(100, 30);
  expect(await box()).toMatchObject({ left: 108, top: 8, bottom: 8 });
  await resize(900);
  expect(await box()).toMatchObject({ left: 108, top: 8 });
});
