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

test("a pointer at rest does not disturb a menu used from the keyboard", async () => {
  await fresh(400, 300);
  await click("Layer");
  const [x, y] = (await find("Duplicate layer"))!;
  await page.key("Escape");
  await page.mouse("mouseMoved", x!, y!);
  await page.run(() => document.querySelector<HTMLElement>("#menus button")!.focus());
  for (const key of ["ArrowRight", "ArrowRight", "ArrowRight", "ArrowDown", "ArrowDown", "ArrowRight"]) await page.key(key);
  // The browser reports what appeared under the pointer a little later.
  await Bun.sleep(300);
  expect(await focused()).toBe("Levels");
  expect(await open()).toEqual(["Layer", "New adjustment layer"]);
  await page.key("Tab");
  expect(await open()).toEqual([]);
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
