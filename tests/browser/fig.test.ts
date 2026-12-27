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
