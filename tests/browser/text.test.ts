import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const set = (o: object) => page.run((v) => void Object.assign((globalThis as any).webstudio.app.options, v), o);
const layer = async () => { const d = await active(); return d.layers.find((l: any) => l.id === d.layer); };
/** The part of the canvas that the layer covers. */
const extent = () => page.run(() => { const { app } = (globalThis as any).webstudio; return app.engine.extent([app.layer.id]); });
const field = () => page.wait("the text field", () => document.activeElement?.tagName === "TEXTAREA");
const type = (text: string) => page.run((t) => {
  const area = document.activeElement as HTMLTextAreaElement;
  area.setRangeText(t, area.selectionStart, area.selectionEnd, "end");
  area.dispatchEvent(new InputEvent("input", { bubbles: true }));
}, text);

test("a drag makes a text box, and selected letters get their own style", async () => {
  await fresh(300, 200, [255, 255, 255]);
  await set({ color: [0, 0, 0], textSize: 30 });
  await tool("Text");
  await page.drag([[20, 10], [60, 60], [140, 100]]);
  await field();
  await type("one two three four");
  expect((await layer()).text).toMatchObject({ text: "one two three four", width: 120, size: 30 });
  // Four words of 30 pixels do not fit on one line of 120.
  const wide = await extent();
  expect(wide.w).toBeLessThanOrEqual(121);
  expect(wide.h).toBeGreaterThan(50);

  // Select “two”, and change its color and size.
  await page.run(() => { const area = document.querySelector<HTMLTextAreaElement>("#panels textarea")!; area.setSelectionRange(4, 7); area.dispatchEvent(new Event("select")); });
  await page.wait("the hint", () => document.querySelector("#panels")!.textContent!.includes("change the selected letters"));
  await page.run(() => {
    const color = [...document.querySelectorAll<HTMLElement>("#panels label")].find((l) => l.textContent!.includes("Text color"))!.querySelector("input")!;
    color.value = "#ff0000";
    color.dispatchEvent(new Event("input", { bubbles: true }));
  });
  expect((await layer()).text).toMatchObject({ color: [0, 0, 0], styles: [{ from: 4, to: 7, color: [255, 0, 0] }] });
  // Typing before it moves the style along.
  await page.run(() => { const area = document.querySelector<HTMLTextAreaElement>("#panels textarea")!; area.focus(); area.setSelectionRange(0, 0); });
  await type("A ");
  expect((await layer()).text.styles).toMatchObject([{ from: 6, to: 9, color: [255, 0, 0] }]);
  await command("history.undo");
  await command("history.undo");
  expect((await layer()).text.styles).toEqual([]);
});

test("text stands on the path of a shape, and turns into a shape", async () => {
  await fresh(300, 300, [255, 255, 255]);
  await set({ color: [0, 0, 0], textSize: 30, filled: true, outlined: false });
  await tool("Draw oval");
  await page.drag([[50, 50], [100, 100], [250, 250]]);
  const shape = await layer();
  await tool("Text");
  await page.drag([[20, 20]]);
  await field();
  await type("Round and round it goes");
  const text = await layer();
  await act("text-path");
  expect(await notices()).toContain("Choose a text layer and a layer with a shape first");
  await page.run((id) => (globalThis as any).webstudio.app.choose(id, true), shape.id);
  await act("text-path");
  expect((await layer()).id).toBe(text.id);
  expect((await layer()).text.path).toHaveLength(1);
  // The letters leave the line they were on.
  expect((await extent()).h).toBeGreaterThan(100);
  await act("text-shape");
  const l = await layer();
  expect(l.text).toBeNull();
  expect(l.shape).toMatchObject({ kind: "path", fill: [0, 0, 0] });
  expect(l.shape.outlines.length).toBeGreaterThan(19);
  await command("history.undo");
  expect((await layer()).text.text).toBe("Round and round it goes");
  expect(await pixel(150, 150)).toEqual([0, 0, 0, 255]);
});
