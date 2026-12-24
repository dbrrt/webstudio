import { expect, test } from "bun:test";
import { MODES } from "../../web/src/engine.ts";
import { command, difference, differences, fresh, page, pixel, SOFT, SOLID, useBrowser } from "./helpers.ts";

useBrowser();

/** Two soft, colorful, partly transparent layers over a gradient of strokes. */
async function scene(): Promise<void> {
  await fresh(320, 300, null);
  const stroke = (layer: number, color: number[], points: number[][], opacity = 1) =>
    command("paint.stroke", { brush: { layer, color, size: 90, hardness: 0, opacity }, points });
  await stroke(1, [230, 60, 20], [[20, 40, 1], [300, 60, 1]]);
  await stroke(1, [20, 90, 220], [[20, 150, 1], [300, 160, 1]]);
  await stroke(1, [128, 128, 128], [[20, 250, 1], [300, 250, 1]], 0.6);
  await command("layer.add");
  await stroke(2, [250, 220, 40], [[60, 10, 1], [70, 290, 1]]);
  await stroke(2, [40, 180, 120], [[170, 10, 1], [160, 290, 1]], 0.7);
  await stroke(2, [10, 10, 30], [[270, 10, 1], [260, 290, 1]]);
}

test("GPU and engine agree for every blend mode", async () => {
  const steps = MODES.map((mode): [string, object] => ["layer.set", { id: 2, mode, opacity: 0.8 }]);
  await scene();
  const soft = await differences(steps);
  await fresh(320, 300, [90, 140, 200]);
  await command("paint.stroke", { brush: { layer: 1, color: [250, 30, 90], size: 200, hardness: 0 }, points: [[20, 20, 1], [300, 280, 1]] });
  await command("layer.add");
  await command("paint.fill", { layer: 2, color: [30, 200, 120] });
  await command("paint.stroke", { brush: { layer: 2, color: [240, 220, 10], size: 200, hardness: 0 }, points: [[300, 20, 1], [20, 280, 1]] });
  const solid = await differences(steps);
  console.log("largest difference by blend mode, in 8-bit steps:", Object.fromEntries(MODES.map((m, i) => [m, { soft: soft[i], solid: solid[i] }])));
  MODES.forEach((mode, i) => {
    expect(soft[i]!, mode).toBeLessThanOrEqual(SOFT);
    expect(solid[i]!, mode).toBeLessThanOrEqual(SOLID);
  });
});

test("GPU and engine agree for groups, masks and offsets", async () => {
  await scene();
  await command("layer.group", { id: 2 });
  await command("select.ellipse", { x: 40, y: 30, width: 220, height: 230 });
  await command("select.feather", { radius: 12 });
  await command("mask.add", { id: 3 });
  await command("layer.set", { id: 3, mode: "overlay", opacity: 0.6 });
  await command("layer.move", { id: 3, dx: -33, dy: 21 });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
});

test("losing the graphics context loses no work", async () => {
  await scene();
  const before = await pixel(100, 100);
  await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const c = app.renderer.canvas as HTMLCanvasElement;
    const x = c.getContext("webgl2")!.getExtension("WEBGL_lose_context")!;
    x.loseContext();
    await new Promise((r) => setTimeout(r, 100));
    x.restoreContext();
    await new Promise((r) => c.addEventListener("webglcontextrestored", r, { once: true }));
  });
  expect(await pixel(100, 100)).toEqual(before);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
});

test("a panned view is identical to a full redraw", async () => {
  await scene();
  await command("select.rectangle", { x: 60, y: 60, width: 120, height: 90 });
  await command("layer.add_adjustment", { settings: { hue_saturation: { hue: 30, saturation: 0, lightness: 0 } } });
  const changed = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    const gl = app.renderer.canvas.getContext("webgl2");
    const [w, h] = [app.renderer.canvas.width, app.renderer.canvas.height];
    const shot = () => {
      app.renderer.draw(app.doc, app.view, [0.2, 0.2, 0.2], 1, 0);
      const px = new Uint8Array(w * h * 4);
      gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
      return px;
    };
    const counts: number[] = [];
    for (const scale of [1, 2.5]) {
      app.view = { x: 10, y: 10, scale };
      shot();
      for (const [dx, dy] of [[17, 0], [0, -23], [-31, 12], [40, 40]]) {
        app.view = { ...app.view, x: app.view.x + dx! / scale, y: app.view.y + dy! / scale };
        const quick = shot();
        app.engine.version++;
        const full = shot();
        counts.push(full.reduce((n, v, i) => n + (Math.abs(v - quick[i]!) > 1 ? 1 : 0), 0));
      }
    }
    return counts;
  });
  expect(changed).toEqual([0, 0, 0, 0, 0, 0, 0, 0]);
});

test("a zoom on a heavy document ends in the sharp image", async () => {
  await scene();
  await command("select.rectangle", { x: 60, y: 60, width: 120, height: 90 });
  const result = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const r = app.renderer;
    const gl = r.canvas.getContext("webgl2");
    const frame = app.onFrame;
    app.onFrame = () => {};
    const shot = () => {
      const more = r.draw(app.doc, app.view, [0.2, 0.2, 0.2], 1, 0);
      const px = new Uint8Array(r.canvas.width * r.canvas.height * 4);
      gl.readPixels(0, 0, r.canvas.width, r.canvas.height, gl.RGBA, gl.UNSIGNED_BYTE, px);
      return { more, px };
    };
    const settle = async () => {
      while (r.draw(app.doc, app.view, [0.2, 0.2, 0.2], 1, 0)) await new Promise((f) => setTimeout(f, 10));
      app.engine.version++; // forces the comparison image to be made from nothing
      return shot().px;
    };
    const off = (a: Uint8Array, b: Uint8Array) => a.reduce((n, v, i) => n + Math.abs(v - b[i]!), 0) / a.length;
    const out: { more: boolean; reduced: number; sharp: number }[] = [];
    const limit = r.reduceAbove;
    for (const scale of [0.6, 1.7, 3]) {
      app.view = { x: 0, y: 0, scale: 1 };
      await settle();
      r.reduceAbove = 0;
      app.view = { x: 5, y: 5, scale };
      const quick = shot();
      while (r.draw(app.doc, app.view, [0.2, 0.2, 0.2], 1, 0)) await new Promise((f) => setTimeout(f, 10));
      const sharp = shot().px;
      app.engine.version++;
      const full = shot().px;
      out.push({ more: quick.more, reduced: off(quick.px, full), sharp: off(sharp, full) });
    }
    r.reduceAbove = limit;
    app.onFrame = frame;
    return out;
  });
  for (const r of result) {
    expect(r.more).toBe(true);
    expect(r.sharp).toBe(0);
    expect(r.reduced).toBeGreaterThan(0); // it really was the reduced image
    expect(r.reduced).toBeLessThan(6); // and it lines up with the sharp one
  }
});
