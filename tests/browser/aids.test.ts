import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
/** Turns an aid on or off, whatever it was. */
const aid = (name: string, on: boolean) => page.run((n, o) => { const { aids } = (globalThis as any).webstudio.app; if (aids[n] !== o) aids.toggle(n); }, name, on);
const layer = async () => { const d = await active(); return d.layers.find((l: any) => l.id === d.layer); };
/** Where document points are in the window, also when the view is turned. */
const at = (points: [number, number][]) =>
  page.run((list) => {
    const { app } = (globalThis as any).webstudio;
    const r = document.querySelector("main")!.getBoundingClientRect();
    const [w, h] = [app.renderer.canvas.clientWidth, app.renderer.canvas.clientHeight];
    const a = ((app.view.angle ?? 0) * Math.PI) / 180;
    return list.map((p) => {
      const [x, y] = app.screen(p);
      const [u, v] = [x - w / 2, y - h / 2];
      return [r.x + r.width / 2 + u * Math.cos(a) - v * Math.sin(a), r.y + r.height / 2 + u * Math.sin(a) + v * Math.cos(a)] as [number, number];
    });
  }, points);
async function drag(points: [number, number][], modifiers = 0): Promise<void> {
  await page.mouse("mousePressed", ...points[0]!, modifiers);
  for (const p of points.slice(1)) await page.mouse("mouseMoved", ...p, modifiers);
  await page.mouse("mouseReleased", ...points.at(-1)!, modifiers);
}

test("guides come from the rulers, move, and go away", async () => {
  await fresh(400, 300);
  await aid("rulers", true);
  await aid("snap", false);
  await page.wait("the rulers", () => document.querySelectorAll("[data-ruler]").length === 2);
  const [to, , off] = await at([[120, 150], [0, 0], [120, 100]]);
  const left = await page.run(() => { const r = document.querySelector("[data-ruler=x]")!.getBoundingClientRect(); return [r.x + 10, r.y + 200] as [number, number]; });
  const top = await page.run(() => { const r = document.querySelector("[data-ruler=y]")!.getBoundingClientRect(); return [r.x + 200, r.y + 10] as [number, number]; });
  await drag([left, [left[0] + 60, left[1]], to!]);
  expect((await active()).guides).toEqual([{ axis: "x", at: 120 }]);
  await drag([top, off!]);
  expect((await active()).guides).toEqual([{ axis: "x", at: 120 }, { axis: "y", at: 100 }]);

  // The move tool takes them along, in one step.
  await tool("Move");
  const [from, next] = await at([[120, 200], [180, 200]]);
  await drag([from!, next!]);
  expect((await active()).guides[0]).toEqual({ axis: "x", at: 180 });
  await command("history.undo");
  expect((await active()).guides[0]).toEqual({ axis: "x", at: 120 });
  // Escape leaves it where it was, and back on the ruler it is gone.
  await page.mouse("mousePressed", ...from!);
  await page.mouse("mouseMoved", ...next!);
  await page.key("Escape");
  await page.mouse("mouseReleased", ...next!);
  expect((await active()).guides[0]).toEqual({ axis: "x", at: 120 });
  await drag([from!, [left[0], from![1]]]);
  expect((await active()).guides).toEqual([{ axis: "y", at: 100 }]);

  // By keyboard, with the form.
  await act("guide-change");
  await page.wait("the form", () => document.querySelector("dialog select"));
  await page.run(() => {
    const f = document.querySelector<HTMLInputElement>("dialog input")!;
    f.value = "33";
    f.dispatchEvent(new Event("input", { bubbles: true }));
    f.form!.requestSubmit();
  });
  await page.wait("the guide", () => (globalThis as any).webstudio.app.doc.guides[0].at === 33);
  // They are never part of the picture.
  expect(await pixel(33, 33)).toEqual([255, 255, 255, 255]);
  await act("guides-clear");
  expect((await active()).guides).toEqual([]);
  await aid("rulers", false);
  await aid("snap", true);
});

test("layers and shapes snap to guides, the grid and other layers on the exact pixel", async () => {
  await fresh(400, 300);
  await aid("snap", true);
  await page.run(() => void ((globalThis as any).webstudio.app.view = { x: -20, y: -20, scale: 1.37 }));
  const box = (x: number, y: number, width: number, height: number) => command("layer.add_shape", { x, y, shape: { kind: "rectangle", width, height, radius: 0, fill: [0, 0, 200], stroke: null, stroke_width: 1 } });
  await command("guides.set", { guides: [{ axis: "x", at: 97 }, { axis: "y", at: 211 }] });
  await box(20, 20, 31, 40);
  await tool("Move");
  const left = async () => { const { id } = await layer(); return page.run((i) => { const b = (globalThis as any).webstudio.app.engine.extent([i]); return [b.x, b.y]; }, id); };
  await page.drag([[30, 30], [60, 60], [104, 30]]);
  // The left side was 3 pixels off the guide.
  expect(await left()).toEqual([97, 20]);
  // With Ctrl, nothing snaps.
  await page.drag([[110, 30], [113, 30]], 2);
  expect(await left()).toEqual([100, 20]);
  // The right side meets the left side of another layer.
  const first = (await layer()).id;
  await box(250, 100, 50, 50);
  await command("layer.activate", { id: first });
  await page.drag([[110, 30], [226, 30]]);
  expect(await left()).toEqual([219, 20]);

  // A new box starts and ends on the grid.
  await page.run(() => void (globalThis as any).webstudio.app.aids.setGrid(40));
  await aid("grid", true);
  await command("layer.add_shape", { x: 42, y: 158, shape: { kind: "rectangle", width: 80, height: 80, fill: [0, 0, 200] } });
  await tool("Move");
  await page.drag([[80, 190], [82, 192]]);
  expect((await layer()).shape).toMatchObject({ width: 80, height: 80 });
  expect(await left()).toEqual([40, 160]);
  expect(await page.run(() => document.querySelectorAll("#aids .hit").length)).toBe(0);
  await aid("grid", false);
});

test("the measure tool shows distance and angle", async () => {
  await fresh(400, 300);
  await aid("snap", false);
  await tool("Measure");
  await page.drag([[50, 200], [80, 180], [90, 170]]);
  const shown = () => page.run(() => document.querySelector("#options output")!.textContent!.trim());
  expect(await shown()).toBe("Distance 50.0 px, angle 36.9°, 40 × 30 px");
  await page.run(() => {
    const f = [...document.querySelectorAll<HTMLInputElement>("#options input[type=number]")].at(-1)!;
    f.value = "200";
    f.dispatchEvent(new Event("change", { bubbles: true }));
  });
  await page.wait("the numbers", () => document.querySelector("#options output")!.textContent!.includes("40.0 px"));
  expect(await shown()).toBe("Distance 40.0 px, angle 0.0°, 40 × 0 px");
  await aid("snap", true);
});

test("painting lands under the pointer in a turned view", async () => {
  for (const angle of [30, -75, 90, 180]) {
    await fresh(400, 300);
    await page.run((a) => { const { app } = (globalThis as any).webstudio; app.view = { x: -40, y: -20, scale: 1.3 * app.dpr }; app.turn(a); }, angle);
    await page.wait("the canvas", () => { const c = (globalThis as any).webstudio.app.renderer.canvas; return c.width === Math.round(c.clientWidth * devicePixelRatio); });
    await tool("Paint");
    await page.run(() => void Object.assign((globalThis as any).webstudio.app.options, { size: 9, hardness: 1, color: [200, 0, 0], opacity: 1 }));
    const [a, b] = await at([[100, 80], [300, 220]]);
    await drag([a!, b!]);
    expect(await pixel(100, 80)).toEqual([200, 0, 0, 255]);
    expect(await pixel(200, 150)).toEqual([200, 0, 0, 255]);
    expect(await pixel(300, 220)).toEqual([200, 0, 0, 255]);
    expect(await pixel(100, 88)).toEqual([255, 255, 255, 255]);
    // What is on screen there is what was painted.
    const color = await page.run(([x, y]) => { const { app } = (globalThis as any).webstudio; return app.point({ clientX: x, clientY: y }).map(Math.round); }, b as number[]);
    expect(color).toEqual([300, 220]);
  }
  // Panning follows the pointer, and turning back keeps the middle.
  await page.run(() => (globalThis as any).webstudio.app.turn(90));
  await tool("Pan");
  const [p] = await at([[200, 150]]);
  await drag([p!, [p![0] + 40, p![1] - 25]]);
  const [q] = await at([[200, 150]]);
  expect([q![0] - p![0], q![1] - p![1]].map(Math.round)).toEqual([40, -25]);
  await act("view-turn-back");
  await page.wait("the view", () => !(globalThis as any).webstudio.app.view.angle && !document.getElementById("stage")!.style.rotate);
  await act("zoom-fit");
  // The keyboard does the same.
  await act("view-turn-right");
  expect(await page.run(() => (globalThis as any).webstudio.app.view.angle)).toBe(15);
  await tool("Turn view");
  await page.run(() => (globalThis as any).webstudio.app.turn(0));
  const main = await page.run(() => { const r = document.querySelector("main")!.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2] as [number, number]; });
  await drag([[main[0] + 100, main[1]], [main[0] + 70, main[1] + 70], [main[0], main[1] + 100]]);
  expect(await page.run(() => (globalThis as any).webstudio.app.view.angle)).toBe(90);
  await page.run(() => (globalThis as any).webstudio.app.turn(0));
  expect(await notices()).toBe("");
});
