import { expect, test } from "bun:test";
import { command, fresh, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

test("a stroke ends when the button is released over a message, even if the canvas has lost the pointer", async () => {
  await fresh(400, 300);
  await tool("Paint");
  const [x, y] = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    Object.assign(app.options, { size: 20, hardness: 1, color: [200, 0, 0] });
    app.notice("A message", "error");
    const r = app.renderer.canvas.getBoundingClientRect();
    app.renderer.canvas.addEventListener("pointerdown", (e: PointerEvent) => setTimeout(() => app.renderer.canvas.releasePointerCapture(e.pointerId)));
    return [r.x + r.width / 2, r.y + r.height / 2];
  });
  await page.wait("the message", () => !!document.querySelector("#notices .notice"));
  const [nx, ny] = await page.run(() => {
    const r = document.querySelector("#notices .notice")!.getBoundingClientRect();
    return [r.x + 20, r.y + r.height / 2];
  });
  await page.mouse("mousePressed", x!, y!);
  await page.mouse("mouseMoved", x! + 10, y!);
  await page.run(() => new Promise((r) => setTimeout(r, 50)));
  await page.mouse("mouseMoved", nx!, ny!);
  await page.mouse("mouseReleased", nx!, ny!);
  await page.wait("the stroke", () => !(globalThis as any).webstudio.app.engine.changing);
  expect(await command("layer.set", { id: 1, name: "After" })).toBe(true);
  expect(await pixel(200, 150)).toEqual([200, 0, 0, 255]);
});
