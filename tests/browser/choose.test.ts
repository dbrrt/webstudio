import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, tool, useBrowser } from "./helpers.ts";

useBrowser();
const [CTRL, SHIFT] = [2, 8];

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const chosen = () => page.run(() => (globalThis as any).webstudio.app.chosen.map((l: any) => l.id) as number[]);
const layer = async (id: number) => (await active()).layers.find((l: any) => l.id === id);
/** Clicks a layer in the panel like a person does. */
async function click(name: string, keys = 0): Promise<void> {
  const [x, y] = await page.run((n) => {
    const b = document.querySelector(`[aria-label="Layer ${n}"]`)!;
    b.scrollIntoView({ block: "nearest" });
    const r = b.getBoundingClientRect();
    return [r.x + r.width / 2, r.y + r.height / 2];
  }, name) as [number, number];
  await page.mouse("mousePressed", x, y, keys);
  await page.mouse("mouseReleased", x, y, keys);
}
async function boxes(): Promise<void> {
  await fresh(300, 200, [255, 255, 255]);
  for (const [i, x] of [20, 90, 200].entries()) {
    await command("layer.add");
    await command("layer.set", { id: i + 2, name: `Box ${i + 1}` });
    await command("select.rectangle", { x, y: 20 + 30 * i, width: 30, height: 30 });
    await command("paint.fill", { layer: i + 2, color: [200, 30 * i, 20] });
    await command("select.none");
  }
}

test("several layers are chosen with Ctrl and Shift, and change together", async () => {
  await boxes();
  await click("Box 1");
  await click("Box 3", CTRL);
  expect(await chosen()).toEqual([2, 4]);
  await tool("Move");
  // Exact distances are checked, whatever is close.
  await page.run(() => void ((globalThis as any).webstudio.app.aids.snap = false));
  await page.drag([[150, 100], [160, 105], [170, 110]]);
  expect([await layer(2), await layer(3), await layer(4)].map((l) => [l.x, l.y])).toEqual([[20, 10], [0, 0], [20, 10]]);
  await command("history.undo");
  expect((await layer(4)).x).toBe(0);
  expect(await chosen()).toEqual([2, 4]);
  await click("Box 3", CTRL);
  expect(await chosen()).toEqual([2]);
  await click("Box 3", SHIFT);
  expect(await chosen()).toEqual([2, 3, 4]);
  await act("align-top");
  await act("distribute-horizontal");
  expect([await layer(2), await layer(3), await layer(4)].map((l) => [l.x, l.y])).toEqual([[0, 0], [20, -30], [0, -60]]);
  await act("layer-group");
  expect((await active()).layers.filter((l: any) => l.parent === 5).map((l: any) => l.id)).toEqual([2, 3, 4]);
  await command("history.undo");
  await click("Box 1");
  await click("Box 2", CTRL);
  await act("layer-delete");
  expect((await active()).layers.map((l: any) => l.id)).toEqual([1, 4]);
  await command("history.undo");
  expect((await active()).layers.length).toBe(4);
  expect(await notices()).toBe("");
});

test("layers are found by name, kind and label, and locks and versions work from the menu", async () => {
  await boxes();
  await command("layer.set", { id: 3, label: "green" });
  await command("layer.add_adjustment", { settings: { invert: {} } });
  const shown = () => page.run(() => [...document.querySelectorAll(".stack .name span")].map((s) => s.textContent));
  const set = (label: string, value: string) => page.run((l, v) => {
    const f = document.querySelector<HTMLInputElement>(`[aria-label="${l}"]`)!;
    f.value = v;
    for (const type of ["input", "change"]) f.dispatchEvent(new Event(type, { bubbles: true }));
  }, label, value);
  await set("Find layers", "box");
  expect(await shown()).toEqual(["Box 3", "Box 2", "Box 1"]);
  await set("Show kind of layer", "green");
  expect(await shown()).toEqual(["Box 2"]);
  await set("Find layers", "");
  await set("Show kind of layer", "adjustment");
  expect(await shown()).toEqual(["Invert"]);
  await set("Show kind of layer", "");
  expect((await shown()).length).toBe(5);
  await click("Box 1");
  await act("lock-position");
  expect(await command("layer.move", { id: 2, dx: 1, dy: 1 })).toBe(false);
  expect(await notices()).toContain("position of this layer is locked");
  await command("version.save", { name: "First" });
  await command("layer.set", { id: 2, visible: false });
  await command("version.apply", { name: "First" });
  expect((await layer(2)).visible).toBe(true);
  expect((await active()).versions).toEqual(["First"]);
});

test("a recording plays changes to several layers", async () => {
  await boxes();
  const steps = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.recorder.start();
    app.choose(2);
    app.choose(3, true);
    app.setLayers({ opacity: 0.5 });
    app.run("layer.move", { id: 2, dx: 4, dy: 0, also: [3] });
    app.recorder.keep("Pair", app.recorder.stop());
    return app.recorder.list.find((r: any) => r.name === "Pair").steps;
  });
  expect(JSON.stringify(steps)).toContain('"also":[{"named":"Box 2"}]');
  await boxes();
  expect(await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    return app.recorder.play(app.recorder.list.find((r: any) => r.name === "Pair"));
  })).toBe(true);
  expect([await layer(2), await layer(3), await layer(4)].map((l) => [l.opacity, l.x])).toEqual([[0.5, 4], [0.5, 4], [1, 0]]);
});

test("pictures of many large layers stay within a small part of a frame", async () => {
  await fresh(3000, 2000, [255, 255, 255]);
  await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    await app.change("paint.gradient", { brush: { layer: 1, color: [250, 0, 0] }, from: [0, 0], to: [3000, 0], end: [0, 0, 250] });
    // Drawing so many on the canvas is not what is measured here.
    app.run("layer.set", { id: 1, visible: false });
    for (let i = 0; i < 59; i++) app.engine.command("layer.duplicate", { id: 1 });
    app.refresh();
  });
  await page.wait("the pictures", () => (globalThis as any).webstudio.app.thumbs.idle && document.querySelectorAll(".thumb").length === 60);
  const seen = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const px = [...document.querySelectorAll<HTMLCanvasElement>(".thumb")].map((c) => [...c.getContext("2d")!.getImageData(1, 9, 1, 1).data, ...c.getContext("2d")!.getImageData(26, 9, 1, 1).data]);
    // A slider that moves asks for all of them again and again.
    const times: number[] = [];
    for (let i = 0; i < 30; i++) {
      app.thumbs.longest = 0;
      app.run("layer.set", { id: 1, opacity: 1 - i / 100 }, "slide");
      await new Promise((r) => requestAnimationFrame(() => setTimeout(r)));
      times.push(app.thumbs.longest);
    }
    return { px, middle: times.sort((a, b) => a - b)[15]! };
  });
  for (const p of seen.px) {
    expect(p[0]!).toBeGreaterThan(200);
    expect(p[6]!).toBeGreaterThan(200);
  }
  console.log("time for pictures in one frame, in ms:", seen.middle);
  expect(seen.middle).toBeLessThan(8);
});
