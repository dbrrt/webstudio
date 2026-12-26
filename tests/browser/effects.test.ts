import { expect, test } from "bun:test";
import { active, clipScene, command, difference, differences, finished, fresh, page, pixel, reload, SOFT, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const choose = (id: number) => page.run((i) => void (globalThis as any).webstudio.app.choose(i), id);
const styleOf = async (id: number) => (await active()).layers.find((l: any) => l.id === id).style;

/** Makes a pattern of 20 by 10 pixels, white and red. */
async function pattern(): Promise<number> {
  await fresh(40, 20, [255, 255, 255]);
  await command("select.rectangle", { x: 10, y: 0, width: 10, height: 20 });
  await command("paint.fill", { layer: 1, color: [200, 30, 40] });
  await command("select.rectangle", { x: 0, y: 0, width: 20, height: 10 });
  await act("pattern-make");
  return page.run(() => (globalThis as any).webstudio.app.options.pattern as number);
}

test("every effect looks the same on the graphics card as in the engine", async () => {
  const id = await pattern();
  await clipScene();
  const styles: Record<string, object> = {
    "inner shadow": { inner_shadow: { distance: 9, size: 10 } },
    "inner glow": { inner_glow: { size: 16, mode: "screen" } },
    bevel: { bevel: { size: 12, soft: 4 } },
    gradient: { gradient: { color: [250, 20, 20], end: [20, 40, 250], angle: 30, mode: "overlay" } },
    pattern: { pattern: { id, opacity: 0.8 } },
    "centered outline": { stroke: { width: 9, position: "center", color: [20, 20, 20] } },
    "inside outline": { stroke: { width: 9, position: "inside", opacity: 0.7 } },
    "three modes behind": { shadow: { size: 20, distance: 20, mode: "multiply" }, glow: { size: 30, mode: "screen" }, stroke: { width: 6, mode: "difference" } },
    all: { shadow: { mode: "multiply" }, glow: { mode: "screen" }, stroke: { position: "center" }, inner_shadow: { size: 6 }, inner_glow: { size: 9 }, bevel: { size: 6 }, overlay: { opacity: 0.3 }, gradient: { opacity: 0.4, end_opacity: 0.1 }, pattern: { id, opacity: 0.3 } },
  };
  const check = async (when: string) => {
    const found = await differences(Object.values(styles).map((style): [string, object] => ["layer.set_style", { id: 2, style }]));
    console.log(`largest differences ${when}, in 8-bit steps:`, found);
    for (const [i, v] of found.entries()) expect([Object.keys(styles)[i], v <= SOFT]).toEqual([Object.keys(styles)[i]!, true]);
  };
  await check("plain");
  await command("layer.set", { id: 2, fill: 0.4, opacity: 0.8, mode: "multiply" });
  await check("with a blend mode and less fill");
  await command("layer.set", { id: 3, clip: true });
  await check("with a clipped layer");
});

test("effects are changed in the panel, and only the newest value of a slider is drawn", async () => {
  await fresh(600, 400, [255, 255, 255]);
  await command("layer.add_shape", { x: 100, y: 80, shape: { kind: "ellipse", width: 300, height: 200, fill: [220, 60, 30] } });
  await act("style-bevel");
  await finished();
  expect(await styleOf(2)).toMatchObject({ bevel: { size: 8 } });
  const steps = (await active()).states.length;
  const calls = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const real = app.change;
    let n = 0;
    app.change = function (...a: unknown[]) { n++; return real.apply(this, a); };
    const slider = document.querySelector<HTMLInputElement>('[aria-label="Bevel"] input[aria-label="Size"]')!;
    for (let v = 10; v <= 40; v++) {
      slider.value = String(v);
      slider.dispatchEvent(new Event("input", { bubbles: true }));
    }
    slider.dispatchEvent(new Event("change", { bubbles: true }));
    await app.follow("layer.set", { id: 2, name: "Done" }, "");
    app.change = real;
    return n;
  });
  expect((await styleOf(2)).bevel.size).toBe(40);
  expect(calls).toBeLessThan(6);
  // The whole gesture is one step, and naming the layer is another.
  expect((await active()).states.length).toBe(steps + 2);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
});

test("a style is copied to several layers, saved, and used again after a reload", async () => {
  const id = await pattern();
  await fresh(300, 100, null);
  for (const x of [10, 110, 210]) await command("layer.add_shape", { x, y: 20, shape: { kind: "rectangle", width: 60, height: 60, fill: [0, 0, 255] } });
  const [a, b, c] = (await active()).layers.filter((l: any) => l.shape).map((l: any) => l.id) as [number, number, number];
  await command("layer.set_style", { id: a, style: { pattern: { id }, stroke: { width: 4, position: "inside", color: [0, 255, 0] } } });
  await choose(a);
  await act("style-copy");
  await choose(b);
  await page.run((i) => void (globalThis as any).webstudio.app.choose(i, true), c);
  const before = (await active()).states.length;
  await act("style-paste");
  await finished();
  expect((await active()).states.length).toBe(before + 1);
  expect(await styleOf(b)).toEqual(await styleOf(a));
  expect(await styleOf(c)).toEqual(await styleOf(a));
  expect(await pixel(111, 50)).toEqual([0, 255, 0, 255]);

  await choose(a);
  await act("style-save");
  await page.wait("the form", () => document.querySelector("dialog input"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the style", () => (globalThis as any).webstudio.app.styles.list.length === 1);
  const file = await page.run(() => (globalThis as any).webstudio.app.styles.file((globalThis as any).webstudio.app.styles.list) as string);

  await reload();
  await fresh(100, 100, null);
  await command("layer.add_shape", { x: 20, y: 20, shape: { kind: "rectangle", width: 60, height: 60, fill: [0, 0, 255] } });
  await act("style-use");
  await page.wait("the form", () => document.querySelector("dialog select"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the style", () => (globalThis as any).webstudio.app.layer.style);
  await finished();
  expect(await pixel(21, 50)).toEqual([0, 255, 0, 255]);
  expect([[255, 255, 255, 255], [200, 30, 40, 255]]).toContainEqual(await pixel(50, 50));

  // A file has everything, so it also works in a browser that has neither the style nor the pattern.
  await page.run(() => localStorage.clear());
  await reload();
  const names = await page.run((text) => (globalThis as any).webstudio.app.styles.open(text), file);
  expect(names).toEqual(["Style 1"]);
  await fresh(100, 100, [0, 0, 255]);
  await page.run(() => { const { app } = (globalThis as any).webstudio; return app.styles.use(app.styles.list[0]); });
  expect(await pixel(1, 50)).toEqual([0, 255, 0, 255]);
  expect(await page.run(() => { try { (globalThis as any).webstudio.app.styles.open('{"webstudio_styles":1}'); return ""; } catch (e) { return (e as Error).message; } })).toBe("This is not a file with styles, or it is damaged.");
});

test("effects on groups look the same on the graphics card, also in groups and while a layer in them is painted", async () => {
  await clipScene();
  await command("layer.group", { id: 2, also: [3] });
  await command("layer.set_style", { id: 4, style: { stroke: { width: 5, color: [0, 0, 0] }, shadow: { size: 14, mode: "multiply" }, inner_glow: { size: 12 } } });
  const steps: [string, object][] = [
    ["", {}], ["layer.set", { id: 3, clip: true }], ["layer.set", { id: 4, opacity: 0.6, mode: "screen", fill: 0.5 }],
    ["layer.set_style", { id: 4, style: { glow: { size: 20 } } }], ["layer.set_style", { id: 4, style: null }], ["layer.move", { id: 3, dx: 37, dy: -21 }],
  ];
  const check = async (when: string) => {
    const found = await differences(steps);
    console.log(`largest differences ${when}, in 8-bit steps:`, found);
    for (const [i, v] of found.entries()) expect([i, v <= SOFT]).toEqual([i, true]);
  };
  await check("in a group");
  await command("layer.group", { id: 4 });
  await command("layer.set_style", { id: 5, style: { bevel: { size: 8 }, glow: { size: 12, mode: "screen" } } });
  await check("in two groups");
  // The panel offers effects for a group, and the picture of the group follows a stroke that is not finished.
  await choose(5);
  await page.wait("the effects of the group", () => document.querySelector('[role=group][aria-label="Bevel"]'));
  const painting = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.engine.strokeBegin({ layer: 3, color: [0, 255, 0], size: 40, hardness: 1 });
    app.engine.strokePoint(250, 60, 1);
    const doc = app.engine.state().active;
    const [gpu, cpu] = [app.renderer.readOverGray(doc), app.engine.composite(0, 0, doc.width, doc.height)];
    let worst = 0;
    for (let i = 0; i < cpu.length; i += 4) for (let c = 0; c < 3; c++) worst = Math.max(worst, Math.abs(gpu[i + c] - (cpu[i + c] * cpu[i + 3] / 255 + 127.5 * (1 - cpu[i + 3] / 255))));
    const at = [...cpu.slice((60 * doc.width + 250) * 4, (60 * doc.width + 250) * 4 + 3)];
    app.engine.strokeEnd(false);
    return { worst, at };
  });
  expect(painting.worst).toBeLessThanOrEqual(SOFT);
  expect(painting.at[1]).toBeGreaterThan(painting.at[0]!);
});
