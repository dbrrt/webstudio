/** What happens when a document does not fit into memory. */
import { expect, test } from "bun:test";
import { command, fresh, notices, page, useBrowser } from "./helpers.ts";

useBrowser();

const digest = () => page.run(async () => {
  const { app } = (globalThis as any).webstudio;
  let all = "";
  for (let y = 0; y < app.doc.height; y += 1000)
    all += [...new Uint8Array(await crypto.subtle.digest("SHA-256", app.engine.composite(0, y, app.doc.width, Math.min(1000, app.doc.height - y))))].join();
  return all;
});

test("a full memory gives a clear message, loses nothing, and still saves", async () => {
  await fresh(2000, 1500, [200, 210, 220]);
  await page.run(() => {
    const { engine } = (globalThis as any).webstudio.app;
    engine.limitMemory(engine.limitMemory(0) + 96);
  });
  // Every layer takes 12 MB.
  let made = 0;
  while (made < 12) {
    if (!(await command("layer.add"))) break;
    const layer = await page.run(() => (globalThis as any).webstudio.app.doc.layer as number);
    if (!(await command("paint.gradient", { brush: { layer, color: [250, 30, made * 9] }, end: [0, 40, 255], from: [0, 0], to: [2000, 1500 - made] }))) break;
    await command("layer.set", { id: layer, opacity: 0.4 });
    made++;
  }
  expect(made).toBeGreaterThanOrEqual(3);
  expect(made).toBeLessThan(12);
  expect(await notices()).toContain("There is not enough memory for this. Nothing was changed. Close other documents or clear the undo history");

  // Whatever else is tried, the document stays as it is.
  const state = () => page.run(() => JSON.stringify((globalThis as any).webstudio.app.engine.state()));
  const [image, was] = [await digest(), await state()];
  for (let i = 0; i < 5; i++) {
    expect(await command("paint.gradient", { brush: { layer: 2, color: [1, 2, 3] }, end: [0, 40, 255], from: [0, 0], to: [900, 100 + i] })).toBe(false);
    expect(await state()).toBe(was);
  }
  expect(await digest()).toBe(image);

  // It can still be saved, in the same way as with the menu.
  const size = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const file = new Blob(await app.engine.native());
    (globalThis as any).kept = new Uint8Array(await file.arrayBuffer());
    return file.size;
  });
  expect(size).toBeGreaterThan(1e5);
  expect(await state()).toBe(was);

  // Clearing the history makes room, and closing gives everything back.
  await page.run(() => void (globalThis as any).webstudio.actions.find((a: any) => a.id === "clear-history").run());
  await page.wait("the question", () => !!document.querySelector("dialog[open]"));
  await page.run(() => [...document.querySelectorAll<HTMLElement>("dialog[open] button")].find((b) => b.textContent!.trim() === "Clear")!.click());
  await page.wait("the history to be empty", () => !(globalThis as any).webstudio.app.doc.undo);
  expect(await digest()).toBe(image);
  expect(await command("layer.delete", { id: 2 })).toBe(true);
  await command("history.clear");
  expect(await command("paint.fill", { layer: 1, color: [1, 2, 3] })).toBe(true);
  await fresh(10, 10);

  // The file holds the whole document.
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.engine.open((globalThis as any).kept, "Kept");
    app.refresh();
  });
  expect(await digest()).toBe(image);
}, 120000);
