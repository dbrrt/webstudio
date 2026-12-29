import { expect, test } from "bun:test";
import { page, useBrowser } from "./helpers.ts";

useBrowser("fig/");

test("FigFool opens an empty file and can add a frame", async () => {
  await page.wait("FigFool", () => document.title === "FigFool" && document.documentElement.dataset.ready === "true");
  expect(await page.run(() => (globalThis as any).figfool.app.state.layers.length)).toBe(0);
  await page.run(() => (globalThis as any).figfool.app.run("layer.add.frame", { name: "Phone", w: 390, h: 844 }));
  expect(await page.run(() => (globalThis as any).figfool.app.state.layers.length)).toBe(1);
  await page.run(() => (globalThis as any).figfool.app.run("layer.resize", { id: (globalThis as any).figfool.app.state.layers[0].id, w: 200, h: 120 }));
  expect(await page.run(() => (globalThis as any).figfool.app.state.layers[0].w)).toBe(200);
});

test("FigFool GPU canvas matches the CPU render", async () => {
  await page.run(() => {
    const app = (globalThis as any).figfool.app;
    app.run("document.new", { name: "Gpu" });
    app.run("layer.add.rectangle", { name: "Card", x: 0, y: 0, w: 40, h: 40 });
    app.run("layer.fill", { id: app.state.layers[0].id, r: 10, g: 20, b: 30 });
  });
  await page.wait("preview", async () => ((await (globalThis as any).figfool.app.preview()) as Uint8Array).length > 0);
  const result = await page.run(async () => {
    const app = (globalThis as any).figfool.app;
    const cpu = [...app.engine.frame(40, 40, 0, 0)];
    const gpu = [...await app.preview()];
    return { kind: app.gpu, cpu: cpu.slice(0, 4), gpu: gpu.slice(0, 4) };
  });
  expect(["webgpu", "webgl2"]).toContain(result.kind);
  expect(result.gpu[0]).toBeGreaterThan(result.cpu[0] - 3);
  expect(result.gpu[0]).toBeLessThan(result.cpu[0] + 3);
  expect(result.cpu.slice(0, 3)).toEqual([10, 20, 30]);
});

test("FigFool layout gate: auto layout a row, resize a child, and undo", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).figfool.app;
    app.run("document.new", { name: "Layout" });
    app.run("layer.add.frame", { name: "Row", x: 0, y: 0, w: 200, h: 60 });
    app.run("layer.add.rectangle", { name: "A", w: 40, h: 20, parent: app.state.layers[0].id });
    app.run("layout.auto", { id: app.state.layers[0].id, dir: "row", gap: 10, pad: 8 });
    const before = app.state.layers[1].x;
    app.run("layer.resize", { id: app.state.layers[1].id, w: 60, h: 20 });
    app.run("edit.undo");
    return { before, after: app.state.layers[1].w };
  });
  expect(result.before).toBe(8);
  expect(result.after).toBe(40);
});

test("FigFool gate: layout, component, variable, prototype, inspect, export, save", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).figfool.app;
    app.run("document.new", { name: "Gate" });
    app.run("layer.add.frame", { name: "Phone", w: 390, h: 844 });
    app.run("layer.add.rectangle", { name: "Card" });
    app.run("layout.auto", { id: app.state.layers[0].id, dir: "row" });
    app.run("component.create", { id: app.state.layers[1].id });
    app.run("variable.set", { name: "accent", value: "#112233" });
    app.run("variable.bind", { id: app.state.layers[1].id });
    app.run("prototype.link", { from: app.state.layers[0].id, to: app.state.layers[1].id });
    app.run("inspect.css", { id: app.state.layers[0].id });
    app.run("export.png");
    const saved = [...app.engine.save()];
    app.engine.open(new Uint8Array(saved));
    app.refresh();
    return app.state.layers.length;
  });
  expect(result).toBe(2);
});

test("FigFool files gate: a reopened file keeps layout and nesting, and a damaged file changes nothing", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).figfool.app;
    app.run("document.new", { name: "Files" });
    app.run("layer.add.rectangle", { name: "Gone" });
    app.run("layer.add.frame", { name: "Row", x: 0, y: 0, w: 200, h: 60 });
    app.run("layer.add.rectangle", { name: "A", w: 40, h: 20, parent: 2 });
    app.run("layout.auto", { id: 2, dir: "row", gap: 12, pad: 8 });
    app.run("layer.remove", { id: 1 });
    const saved = app.engine.save();
    app.run("document.new", { name: "Other" });
    app.engine.open(saved);
    let refused = "";
    try { app.engine.open(new TextEncoder().encode("FIGFOOL2\n{")); } catch (e) { refused = (e as Error).message; }
    app.refresh();
    return { refused, name: app.state.name, auto: app.state.layers[0].auto, parent: app.state.layers[1].parent, same: String(app.engine.save()) === String(saved) };
  });
  expect(result).toEqual({ refused: "This file is damaged or incomplete.", name: "Files", auto: "row", parent: 2, same: true });
});

test("FigFool canvas gate: rotate, radius, pages, pick, export SVG & PNG", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).figfool.app;
    app.run("document.new", { name: "Canvas" });
    app.run("layer.add.frame", { name: "Card", x: 10, y: 10, w: 80, h: 60 });
    app.run("layer.rotate", { id: 1, angle: 30 });
    app.run("layer.radius", { id: 1, radius: 10 });
    app.run("layer.stroke", { id: 1, w: 2, r: 255, g: 200, b: 100 });
    app.run("export.svg");
    const png = app.engine.exportPng(1);
    const picked = app.engine.pick(40, 40);
    app.run("page.add", { name: "Page 2" });
    const p2Picked = app.engine.pick(40, 40);
    app.run("page.select", { id: 1 });
    return {
      pages: app.state.pages.length,
      svgHasRect: app.state.export_text.includes("<rect"),
      pngHeader: String.fromCharCode(...png.slice(1, 4)),
      picked,
      p2Picked,
      rot: app.state.layers[0].rotation,
    };
  });
  expect(result).toEqual({
    pages: 2,
    svgHasRect: true,
    pngHeader: "PNG",
    picked: 1,
    p2Picked: 0,
    rot: 30,
  });
});
