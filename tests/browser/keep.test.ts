import { expect, test } from "bun:test";
import { active, chrome, command, drop, fresh, notices, page, pixel, server, setPage, useBrowser } from "./helpers.ts";

useBrowser();

test("a saved document reopens the same", async () => {
  await fresh(300, 280, [20, 60, 90]);
  await command("layer.add");
  await command("paint.stroke", { brush: { layer: 2, color: [250, 200, 10], size: 60, hardness: 0.3 }, points: [[20, 20, 1], [280, 260, 1]] });
  await command("select.ellipse", { x: 30, y: 30, width: 200, height: 200 });
  await command("mask.add", { id: 2 });
  await command("layer.group", { id: 2 });
  await command("layer.add_adjustment", { settings: { hue_saturation: { hue: 40, saturation: 10, lightness: 5 } } });
  const same = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const [layers, image] = [JSON.stringify(app.doc.layers), app.engine.composite(0, 0, 300, 280)];
    await app.openFiles([new File([app.engine.save()], "kept.webstudio")], "document");
    const again = app.engine.composite(0, 0, 300, 280);
    return [app.state.documents.length, JSON.stringify(app.doc.layers) === layers, image.every((v: number, i: number) => v === again[i])];
  });
  expect(same).toEqual([2, true, true]);
});

test("a damaged document is refused", async () => {
  await fresh(20, 20);
  await drop("broken.webstudio", Buffer.from("WSTUDIO1 not really").toString("base64"));
  await page.wait("a notice", () => document.querySelector("#notices .error"));
  expect(await notices()).toContain("broken.webstudio: This file is damaged or incomplete.");
  expect((await active()).width).toBe(20);
});

test("unsaved work comes back after the tab is killed", async () => {
  await fresh(300, 280, [20, 60, 90]);
  await command("layer.add");
  await command("paint.fill", { layer: 2, color: [9, 8, 7] });
  await page.run(() => (globalThis as any).webstudio.recovery.store());
  await command("layer.set", { id: 2, name: "Kept" });
  await page.run(() => (globalThis as any).webstudio.recovery.store());
  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "layers/");
  await page.wait("the offer", () => document.querySelector("dialog")?.textContent?.includes("Recover unsaved work?"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the document", () => (globalThis as any).webstudio.app.doc?.layers.length === 2);
  expect((await active()).layers[1].name).toBe("Kept");
  expect(await pixel(150, 100)).toEqual([9, 8, 7, 255]);
});

test("a recovery copy has the pixels of patterns and saved selections too", async () => {
  await page.run(async () => {
    // Nothing from the test before.
    const { app, recovery } = (globalThis as any).webstudio;
    for (const d of [...app.state.documents]) app.run("document.close", { id: d.id });
    await recovery.store();
  });
  await fresh(100, 60, [20, 60, 90]);
  await command("select.rectangle", { x: 0, y: 0, width: 10, height: 10 });
  const pattern = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.brushes.makePattern();
    return app.options.pattern as number;
  });
  await command("select.save", { name: "Corner" });
  await command("select.none");
  await command("layer.add_fill", { fill: { kind: "pattern" }, pattern });
  await command("layer.add_shape", { x: 20, y: 20, shape: { kind: "rectangle", width: 20, height: 20, fill: [250, 0, 0] } });
  await command("layer.set_style", { id: 3, style: { pattern: { id: pattern } } });
  await command("paint.fill", { layer: 1, color: [250, 250, 250] });
  expect(await pixel(30, 30)).toEqual([20, 60, 90, 255]);
  await page.run(() => (globalThis as any).webstudio.recovery.store());
  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "layers/");
  await page.wait("the offer", () => document.querySelector("dialog")?.textContent?.includes("Recover unsaved work?"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the document", () => (globalThis as any).webstudio.app.doc?.layers.length === 3);
  expect((await active()).saved).toEqual(["Corner"]);
  for (const [x, y] of [[30, 30], [80, 50]] as const) expect(await pixel(x, y)).toEqual([20, 60, 90, 255]);
});
