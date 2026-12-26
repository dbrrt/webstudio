import { expect, test } from "bun:test";
import { command, fresh, page, useBrowser } from "./helpers.ts";

useBrowser();

test("the page stays quick while a slider changes the effects of a large layer", async () => {
  await fresh(3000, 2000, [255, 255, 255]);
  await command("layer.add_shape", { x: 200, y: 200, shape: { kind: "ellipse", width: 2600, height: 1600, fill: [220, 60, 30] } });
  await command("layer.set_style", { id: 2, style: { shadow: { size: 30 }, bevel: { size: 10 }, gradient: { angle: 10 } } });
  // The first drawing prepares the shaders and the whole picture, and is not about the slider.
  await page.run(() => new Promise<void>((done) => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(done)))));
  const { gaps, size } = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const slider = document.querySelector<HTMLInputElement>('[aria-label="Shadow"] input[aria-label="Softness"]')!;
    const gaps: number[] = [];
    let last = performance.now();
    let on = true;
    const channel = new MessageChannel();
    channel.port1.onmessage = () => {
      const now = performance.now();
      gaps.push(now - last);
      last = now;
      if (on) channel.port2.postMessage(0);
    };
    channel.port2.postMessage(0);
    for (let v = 31; v <= 50; v++) {
      slider.value = String(v);
      slider.dispatchEvent(new Event("input", { bubbles: true }));
      await new Promise((r) => setTimeout(r, 30));
    }
    slider.dispatchEvent(new Event("change", { bubbles: true }));
    await app.follow("layer.set", { id: 2, name: "Done" }, "");
    on = false;
    return { gaps: gaps.sort((a, b) => b - a).slice(0, 5).map(Math.round), size: app.layer.style.shadow.size };
  });
  console.log("longest waits while a slider moves, in ms:", gaps);
  expect(size).toBe(50);
  expect(gaps[0]).toBeLessThan(50);
});
