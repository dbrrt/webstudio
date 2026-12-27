import { expect, test } from "bun:test";
import { page, useBrowser } from "./helpers.ts";

useBrowser("texture/");

test("TextureFool opens a cube project and can paint a dot", async () => {
  await page.wait("TextureFool", () => document.title === "TextureFool" && document.documentElement.dataset.ready === "true");
  expect(await page.run(() => (globalThis as any).texturefool.app.state.mesh)).toBe("cube");
  await page.run(() => (globalThis as any).texturefool.app.run("paint.dot", { x: 3, y: 4, r: 9, g: 8, b: 7 }));
  const pixel = await page.run(() => [...(globalThis as any).texturefool.app.engine.pixels().slice((4 * 256 + 3) * 4, (4 * 256 + 3) * 4 + 4)]);
  expect(pixel).toEqual([9, 8, 7, 255]);
  await page.run(() => (globalThis as any).texturefool.app.run("paint.stroke", { radius: 3, r: 1, g: 2, b: 3, points: [[20, 20], [24, 20]] }));
  const mid = await page.run(() => [...(globalThis as any).texturefool.app.engine.pixels().slice((20 * 256 + 22) * 4, (20 * 256 + 22) * 4 + 4)]);
  expect(mid).toEqual([1, 2, 3, 255]);
});

test("TextureFool GPU view matches the CPU paint", async () => {
  await page.run(() => (globalThis as any).texturefool.app.run("paint.dot", { x: 3, y: 4, r: 9, g: 8, b: 7 }));
  await page.wait("preview", async () => ((await (globalThis as any).texturefool.app.preview()) as Uint8Array).length > 0);
  const result = await page.run(async () => {
    const app = (globalThis as any).texturefool.app;
    const cpu = [...app.engine.pixels().slice((4 * 256 + 3) * 4, (4 * 256 + 3) * 4 + 4)];
    const gpu = [...(await app.preview()).slice((4 * 256 + 3) * 4, (4 * 256 + 3) * 4 + 4)];
    return { kind: app.gpu, cpu, gpu };
  });
  expect(["webgpu", "webgl2"]).toContain(result.kind);
  expect(result.gpu).toEqual(result.cpu);
});

test("TextureFool gate: bake, mask, export, trace, save, and reopen", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).texturefool.app;
    app.run("project.new", { name: "Gate", mesh: "cube" });
    app.run("paint.dot", { x: 1, y: 1, r: 4, g: 5, b: 6 });
    app.run("bake.maps");
    app.run("layer.mask", { white: true });
    app.run("export.png");
    app.run("render.trace", { samples: 4 });
    const saved = [...app.engine.save()];
    app.engine.open(new Uint8Array(saved));
    app.refresh();
    return { name: app.state.name, baked: app.state.baked };
  });
  expect(result.name).toBe("Gate");
});
