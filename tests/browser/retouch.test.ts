import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, server, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const options = (o: object) => page.run((v) => void Object.assign((globalThis as any).webstudio.app.options, v), o);
/** A red box in the middle of a white document. */
async function boxed(): Promise<void> {
  await fresh(200, 100, [255, 255, 255]);
  await act("brush-reset");
  await command("select.rectangle", { x: 80, y: 0, width: 40, height: 100 });
  await command("paint.fill", { layer: 1, color: [200, 30, 40] });
  await command("select.none");
  await options({ size: 30, hardness: 1, opacity: 1, tolerance: 24, color: [20, 60, 220] });
}

test("the smudge tool drags color along", async () => {
  await boxed();
  await tool("Smudge");
  await options({ opacity: 0.9 });
  await page.drag([[90, 50], [110, 50], [140, 50]]);
  expect((await pixel(125, 50))[1]).toBeLessThan(200);
  expect(await pixel(125, 10)).toEqual([255, 255, 255, 255]);
  expect((await active()).undo).toBe("Smudge");
  // Larger brushes than the engine can smudge with still work.
  await options({ size: 1000 });
  await page.drag([[100, 50], [110, 50]]);
  expect(await notices()).toBe("");
});

test("replacing a color, erasing one, and bringing back the start", async () => {
  await boxed();
  await tool("Replace color");
  await page.drag([[100, 50]]);
  const blue = await pixel(100, 50);
  expect(blue[2]!).toBeGreaterThan(blue[0]! + 50);
  await tool("Erase color");
  await page.drag([[20, 50], [180, 50]]);
  expect((await pixel(30, 50))[3]).toBe(0);
  expect(await pixel(100, 50)).toEqual(blue);
  await tool("Bring back");
  const states = await page.run(() => [...document.querySelectorAll<HTMLOptionElement>("[aria-label='State to bring back'] option")].map((o) => o.textContent));
  expect(states).toEqual((await active()).states.map((s: any, i: number) => `${i + 1}. ${s.label}`));
  await page.drag([[30, 50], [100, 50]]);
  // The oldest state is an all white document.
  expect(await pixel(30, 50)).toEqual([255, 255, 255, 255]);
  expect(await pixel(100, 50)).toEqual([255, 255, 255, 255]);
  await page.run(() => {
    const s = document.querySelector<HTMLSelectElement>("[aria-label='State to bring back']")!;
    s.value = [...s.options].find((o) => o.textContent!.includes("Fill"))!.value;
    s.dispatchEvent(new Event("change", { bubbles: true }));
  });
  await page.drag([[100, 50]]);
  expect(await pixel(100, 50)).toEqual([200, 30, 40, 255]);
  expect(await notices()).toBe("");
});

test("a pattern paints and fills, and survives a reload", async () => {
  await boxed();
  await tool("Paint pattern");
  await page.drag([[20, 50]]);
  expect(await notices()).toContain("Choose a pattern first");
  await command("select.rectangle", { x: 70, y: 0, width: 20, height: 10 });
  await act("pattern-make");
  await command("select.none");
  await command("layer.add");
  await page.drag([[30, 50]]);
  // The left half of the pattern is white, the right one red.
  expect(await pixel(25, 50)).toEqual([255, 255, 255, 255]);
  expect(await pixel(35, 50)).toEqual([200, 30, 40, 255]);
  await page.open(server.url);
  expect(await page.run(() => (globalThis as any).webstudio.app.brushes.patterns.map((p: any) => [p.width, p.height]))).toEqual([[20, 10]]);
  await boxed();
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    Object.assign(app.options, { filling: "pattern", pattern: app.brushes.patterns[0].id });
  });
  await tool("Fill");
  await page.drag([[10, 10]]);
  await page.wait("the fill", () => { const { app } = (globalThis as any).webstudio; return !app.engine.changing && app.doc.undo === "Fill area"; });
  expect(await pixel(15, 80)).toEqual([200, 30, 40, 255]);
  expect(await pixel(5, 80)).toEqual([255, 255, 255, 255]);
  expect(await pixel(185, 80)).toEqual([255, 255, 255, 255]);
  await options({ filling: "erase" });
  await page.drag([[100, 50]]);
  await page.wait("the fill", () => !(globalThis as any).webstudio.app.engine.changing);
  expect((await pixel(100, 5))[3]).toBe(0);
});
