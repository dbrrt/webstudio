/** Measures frame times on a 4000 × 3000 document with 10 layers. Run with GPU=1 WINDOW=1920,1080. */
import { loadavg } from "node:os";
import { join } from "node:path";
import { Chrome, Server } from "./chrome.ts";

const server = new Server();
const [chrome] = await Promise.all([Chrome.start(), server.start()]);
try {
  const page = await chrome.page();
  await page.open(server.url + "layers/");
  const report = setInterval(async () => console.error(await page.run(() => (globalThis as any).phase ?? "loading")), 5000);
  const result = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const began = performance.now();
    const phase = (name: string) => ((globalThis as any).phase = `${name} at ${Math.round(performance.now() - began)} ms`);
    const w = 4000, h = 3000;
    const px = new Uint8Array(w * h * 4);
    for (let i = 0; i < px.length; i += 4) {
      const x = (i / 4) % w, y = (i / 4 / w) | 0;
      px[i] = x >> 4; px[i + 1] = y >> 4; px[i + 2] = (x ^ y) & 255; px[i + 3] = 255;
    }
    app.engine.addImage(px, w, h, "Base", true);
    const modes = ["multiply", "screen", "overlay", "normal", "soft_light", "normal", "color", "normal"];
    for (const mode of modes) {
      app.engine.addImage(px, w, h, mode, false);
      const id = app.engine.state().active.layer;
      app.engine.command("layer.set", { id, mode, opacity: 0.5 });
    }
    app.engine.command("layer.add", {});
    app.refresh();
    const gl = app.renderer.canvas.getContext("webgl2");
    const info = gl.getExtension("WEBGL_debug_renderer_info");
    const one = new Uint8Array(4);
    const draw = () => {
      app.renderer.draw(app.doc, app.view, [0.2, 0.2, 0.2], app.dpr, 0);
      gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, one); // waits for the GPU
    };
    app.onFrame = () => {}; // only the frames below are measured
    const time = async (n: number, step: (i: number) => void) => {
      const all: number[] = [];
      const end = performance.now() + 4000; // on a busy machine, report fewer frames
      for (let i = 0; i < n && performance.now() < end; i++) {
        const a = performance.now();
        step(i);
        draw();
        all.push(performance.now() - a);
        if (i % 10 === 9) await new Promise((r) => setTimeout(r));
      }
      all.sort((a, b) => a - b);
      const m = all.length;
      return { frames: m, median: +all[m >> 1]!.toFixed(1), p95: +all[Math.floor(m * 0.95)]!.toFixed(1), max: +all[m - 1]!.toFixed(1) };
    };
    phase("first image");
    app.fit();
    const opened = performance.now();
    draw();
    const first = +(performance.now() - opened).toFixed(1);
    const fit = { ...app.view };
    // Alternating runs with and without reduced images, so that other load affects both alike.
    const limit = app.renderer.reduceAbove;
    const zoom: Record<string, object[]> = { reduced: [], "always sharp": [] };
    for (let run = 0; run < 4; run++) {
      phase(`zoom ${run}`);
      app.renderer.reduceAbove = run % 2 ? Infinity : limit;
      app.view = fit;
      draw();
      zoom[run % 2 ? "always sharp" : "reduced"]!.push(await time(40, (i) => (app.view = { ...fit, scale: fit.scale * (1 + (i + 1) / 20) })));
    }
    app.renderer.reduceAbove = limit;
    phase("past 100%");
    const past = await time(60, (i) => (app.view = { x: 1000, y: 1000, scale: 0.7 + i / 40 }));
    // After the last zoom step, frames continue until the sharp image is complete.
    phase("settle");
    const settle: number[] = [];
    for (let more = true; more && settle.length < 500; ) {
      const a = performance.now();
      more = app.renderer.draw(app.doc, app.view, [0.2, 0.2, 0.2], app.dpr, 0);
      gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, one);
      settle.push(performance.now() - a);
      await new Promise((r) => setTimeout(r, 4));
    }
    app.view = { x: 500, y: 500, scale: 1 };
    draw();
    phase("pan");
    const pan = await time(120, (i) => (app.view = { x: 500 + i * 12, y: 500 + i * 8, scale: 1 }));
    const paint = async (scale: number, size: number) => {
      phase(`paint ${size} at ${scale}`);
      app.view = scale === 1 ? { x: 1000, y: 1000, scale } : fit;
      draw();
      app.engine.strokeBegin({ layer: app.doc.layer, target: "pixels", color: [200, 50, 20], size, hardness: 0.5, opacity: 0.8 });
      const r = await time(150, (i) => app.engine.strokePoint(1200 + i * 6, 1300 + Math.sin(i / 8) * 200, 1));
      app.engine.strokeEnd(true);
      return r;
    };
    const p = { "paint 40 px at 100%": await paint(1, 40), "paint 200 px at 100%": await paint(1, 200), "paint 200 px, fitted": await paint(0, 200) };
    return { gpu: gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER), canvas: [app.renderer.canvas.width, app.renderer.canvas.height],
      layers: app.doc.layers.length, "first image": first, zoom, "zoom past 100%": past, "frames to sharpen": settle.length, "longest frame when sharpening": +Math.max(...settle).toFixed(1), pan, ...p };
  });
  clearInterval(report);
  console.log(JSON.stringify({ load: loadavg().map((v) => v.toFixed(1)), ...result }, null, 1));
  if (process.argv[2]) await page.screenshot(join(process.argv[2], "measure.png"));
} finally {
  await Promise.all([chrome.stop(), server.stop()]);
}
