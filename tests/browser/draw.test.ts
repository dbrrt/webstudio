import { expect, test } from "bun:test";
import { active, command, difference, differences, finished, fresh, notices, page, pixel, SOFT, SOLID, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const set = (options: object) => page.run((o) => void Object.assign((globalThis as any).webstudio.app.options, o), options);
const layer = async () => {
  const d = await active();
  return d.layers.find((l: any) => l.id === d.layer);
};
const drag = (from: [number, number], to: [number, number]) => page.drag([from, to]);
const ALT = 1;

test("a gradient follows the drag, and a form does the same without a pointer", async () => {
  await fresh(200, 100);
  await set({ color: [0, 0, 0], back: [255, 0, 0], opacity: 1, fade: false, gradient: "linear" });
  await tool("Gradient");
  await drag([20, 50], [180, 50]);
  await finished();
  expect((await active()).undo).toBe("Gradient");
  const middle = await pixel(100, 10);
  expect(middle[0]).toBeGreaterThan(115);
  expect(middle[0]).toBeLessThan(140);
  expect(await pixel(10, 90)).toEqual([0, 0, 0, 255]);
  await command("history.undo");
  await act("gradient");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Gradient");
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  expect((await pixel(100, 98))[0]).toBeGreaterThan(245);
});

test("a drawn shape stays editable, and is protected from painting", async () => {
  await fresh(200, 100);
  await set({ color: [0, 0, 200], filled: true, outlined: false, radius: 0 });
  await tool("Draw box");
  await drag([20, 20], [80, 60]);
  expect(await layer()).toMatchObject({ kind: "pixel", shape: { kind: "rectangle", width: 60, height: 40 } });
  expect(await pixel(50, 40)).toEqual([0, 0, 200, 255]);
  await page.run(() => {
    const f = [...document.querySelectorAll<HTMLInputElement>("#properties input[type=number]")][0]!;
    f.value = "120";
    f.dispatchEvent(new Event("change", { bubbles: true }));
  });
  expect(await pixel(130, 40)).toEqual([0, 0, 200, 255]);
  expect(await difference()).toBeLessThanOrEqual(SOLID);
  await tool("Paint");
  await drag([30, 30], [60, 50]);
  expect(await notices()).toContain("Turn it into pixels");
  await page.run(() => (globalThis as any).webstudio.app.notices.splice(0));
  await act("rasterize");
  expect((await layer()).shape).toBeNull();
});

test("a text layer is written in the panel, saved and opened again", async () => {
  await fresh(400, 200);
  await set({ color: [0, 0, 0], textSize: 60 });
  await tool("Text");
  await page.drag([[20, 20]]);
  await page.wait("the text field", () => document.activeElement?.tagName === "TEXTAREA");
  await page.run(() => {
    const f = document.activeElement as HTMLTextAreaElement;
    for (const v of ["H", "Hé", "Hé!\nÅ"]) {
      f.value = v;
      f.dispatchEvent(new Event("input", { bubbles: true }));
    }
  });
  expect(await layer()).toMatchObject({ text: { text: "Hé!\nÅ", font: "Liberation Sans", size: 60 } });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  // Typing is one undo step.
  await command("history.undo");
  expect((await layer()).text.text).toBe("Text");
  await command("history.redo");
  const same = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    const image = () => [...app.engine.composite(0, 0, 400, 200)].join();
    const before = image();
    app.engine.open(app.engine.save(), "copy");
    app.refresh();
    return image() === before;
  });
  expect(same).toBe(true);
  expect((await layer()).text.text).toBe("Hé!\nÅ");
});

test("effects match the engine on the graphics card, also with a mask and a blend mode", async () => {
  await fresh(600, 300, [120, 160, 200]);
  await command("layer.add_shape", { x: 200, y: 80, shape: { kind: "ellipse", width: 160, height: 120, fill: [220, 60, 30] } });
  await act("style-shadow");
  await finished();
  expect((await layer()).style.shadow).toBeTruthy();
  const style = {
    shadow: { color: [0, 0, 0], opacity: 0.7, angle: 120, distance: 14, size: 16 }, glow: { color: [255, 255, 0], opacity: 0.8, size: 30 },
    stroke: { color: [255, 255, 255], opacity: 1, width: 5 }, overlay: { color: [0, 200, 90], opacity: 0.5 },
  };
  const found = await differences([
    ["", {}], ["layer.set_style", { id: 2, style }], ["layer.set_style", { id: 2, style: { overlay: style.overlay } }],
  ]);
  await command("layer.set_style", { id: 2, style });
  const faded = await differences([0, 0.4].map((fill): [string, object] => ["layer.set", { id: 2, fill }]));
  for (const v of faded) expect(v).toBeLessThanOrEqual(SOFT);
  await command("select.rectangle", { x: 150, y: 50, width: 150, height: 200 });
  await command("select.feather", { radius: 12 });
  found.push(...(await differences([["mask.add", { id: 2 }], ["layer.set", { id: 2, mode: "multiply", opacity: 0.7 }]])));
  console.log("largest difference with effects, in 8-bit steps:", found);
  for (const d of found) expect(d).toBeLessThanOrEqual(SOFT);
});

test("cloning asks for a source, then copies from it", async () => {
  await fresh(200, 100);
  await command("select.rectangle", { x: 0, y: 0, width: 60, height: 100 });
  await command("paint.fill", { layer: 1, color: [200, 0, 0] });
  await command("select.none");
  await set({ size: 20, hardness: 1, opacity: 1, pressureSize: false });
  await tool("Clone");
  await drag([150, 50], [160, 50]);
  expect(await notices()).toContain("Alt");
  expect(await pixel(150, 50)).toEqual([255, 255, 255, 255]);
  await page.drag([[30, 50]], ALT);
  await drag([150, 50], [160, 50]);
  expect(await pixel(150, 50)).toEqual([200, 0, 0, 255]);
  expect((await active()).undo).toBe("Copy pixels");
  await tool("Lighten");
  await drag([20, 20], [40, 20]);
  expect((await pixel(30, 20))[0]).toBeGreaterThan(205);
});

test("a PSD export says what it leaves out, and opens again", async () => {
  await fresh(300, 200);
  await command("layer.add_shape", { x: 20, y: 20, shape: { kind: "rectangle", width: 100, height: 60, fill: [0, 90, 0] } });
  await command("layer.set_style", { id: 2, style: { shadow: { distance: 10 } } });
  const look = await page.run(() => (globalThis as any).webstudio.app.engine.composite(0, 0, 300, 200).join());
  await command("layer.add_adjustment", { settings: { invert: {} } });
  await act("export");
  await page.run(() => {
    const f = document.querySelector<HTMLSelectElement>("dialog select")!;
    f.value = "psd";
    f.dispatchEvent(new Event("change", { bubbles: true }));
  });
  await page.wait("the file", () => !document.querySelector<HTMLButtonElement>("dialog [type=submit]")!.disabled);
  const text = await page.run(() => document.querySelector("#losses")!.textContent);
  for (const part of ["shapes and fills become pixels", "styles become pixels"]) expect(text).toContain(part);
  // Adjustment layers go into the file.
  expect(text).not.toContain("left out");
  await page.key("Escape");
  await page.wait("the dialog to close", () => !document.querySelector("dialog"));
  await command("layer.delete", { id: 3 });
  const again = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const file = await app.engine.job("psd");
    const warnings = app.engine.open(file, "copy");
    app.refresh();
    return [warnings.length, app.doc.layers.map((l: any) => l.name).join(), app.engine.composite(0, 0, 300, 200).join()];
  });
  expect(again).toEqual([0, "Background,Box effects,Box", look]);
});
