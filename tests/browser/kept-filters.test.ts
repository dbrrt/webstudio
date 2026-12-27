import { expect, test } from "bun:test";
import { active, chrome, command, difference, finished, fresh, notices, page, pixel, scene, server, setPage, SOFT, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const press = (label: string) => page.run((l) => document.querySelector<HTMLElement>(`[aria-label="${l}"]`)!.click(), label);
const submit = async () => {
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the form to close", () => !document.querySelector("dialog") && !(globalThis as any).webstudio.app.engine.changing);
};
const layer = async (i = 0) => (await active()).layers[i];

async function halves(): Promise<void> {
  await fresh(200, 100, [255, 255, 255]);
  await command("select.rectangle", { x: 0, y: 0, width: 100, height: 100 });
  await command("paint.fill", { layer: 1, color: [0, 0, 0] });
  await command("select.none");
}

test("a filter stays editable: change, turn off, reorder, delete, apply", async () => {
  await halves();
  await act("filter-gaussian_blur");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Add filter");
  await submit();
  const soft = (await pixel(103, 50))[0]!;
  expect(soft).toBeLessThan(250);
  await press("Change Gaussian blur");
  await page.wait("the form", () => document.querySelector<HTMLInputElement>("dialog input")?.value === "4");
  await page.run(() => {
    const f = document.querySelector<HTMLInputElement>("dialog input")!;
    f.value = "12";
    f.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await submit();
  expect((await layer()).filters).toEqual([{ filter: { gaussian_blur: { radius: 12 } }, on: true }]);
  expect((await pixel(103, 50))[0]).toBeLessThan(soft);
  await press("Gaussian blur on");
  await finished();
  expect(await pixel(103, 50)).toEqual([255, 255, 255, 255]);
  await press("Gaussian blur on");
  await finished();
  await act("filter-pixelate");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.layers[0].filters.length === 2);
  await submit();
  await press("Apply Pixelate earlier");
  await finished();
  expect((await layer()).filters.map((k: any) => Object.keys(k.filter)[0])).toEqual(["pixelate", "gaussian_blur"]);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await press("Delete Pixelate");
  await finished();
  const before = await pixel(103, 50);
  await act("filters-apply");
  expect((await layer()).filters).toEqual([]);
  expect(await pixel(103, 50)).toEqual(before);
  expect(await notices()).toBe("");
});

const everyFilter = async (part: number) => {
  await fresh(90, 60, [200, 120, 60]);
  await command("filter.noise", { layer: 1, settings: { amount: 30, gray: false } });
  const ids = await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id as string).filter((id: string) => /^filter-(?!last|mask)/.test(id)) as string[]);
  for (const id of ids.filter((_, i) => i % 4 === part)) {
    await act(id);
    await page.wait(`${id} on the layer`, () => (globalThis as any).webstudio.app.doc.layers[0].filters.length === 1);
    if (await page.run(() => !!document.querySelector("dialog"))) await submit();
    expect([id, await notices(), (await difference()) <= SOFT]).toEqual([id, "", true]);
    await command("history.undo");
  }
};
test("the first quarter of all filters can be kept, and both compositors agree", () => everyFilter(0));
test("the second quarter of all filters can be kept, and both compositors agree", () => everyFilter(1));
test("the third quarter of all filters can be kept, and both compositors agree", () => everyFilter(2));
test("the last quarter of all filters can be kept, and both compositors agree", () => everyFilter(3));

test("the graphics card shows filters with masks, styles and blend modes like the engine", async () => {
  await scene();
  await command("select.ellipse", { x: 40, y: 30, width: 220, height: 230 });
  await command("select.feather", { radius: 12 });
  await command("layer.add_filter", { id: 2, filter: { gaussian_blur: { radius: 9 } } });
  await command("select.none");
  await command("layer.add_filter", { id: 2, filter: { twirl: { angle: 50 } } });
  await command("layer.set", { id: 2, mode: "overlay", opacity: 0.7, fill: 0.6 });
  await command("layer.set_style", { id: 2, style: { shadow: {}, stroke: {} } });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await command("layer.set_style", { id: 2, style: { shadow: {}, overlay: { opacity: 0.4 } } });
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  const filters = (await layer(1)).filters.map((k: any) => Object.keys(k.filter)[0]);
  expect([filters, await notices()]).toEqual([["gaussian_blur", "twirl"], ""]);
});

test("painting on the filter mask, and on a layer with a slow filter", async () => {
  await fresh(800, 600, [255, 255, 255]);
  await command("paint.gradient", { brush: { layer: 1 }, from: [0, 0], to: [800, 0], end: [255, 255, 255] });
  await command("layer.add_filter", { id: 1, filter: { radial_blur: { amount: 60 } } });
  await act("filter-mask-add");
  const stroke = (x: number, y: number) => page.run(async (x, y) => {
    const { app } = (globalThis as any).webstudio;
    app.engine.strokeBegin({ layer: 1, target: app.target, color: [0, 0, 0], size: 60, hardness: 1 });
    app.engine.strokePoint(x, y, 1);
    app.engine.strokePoint(x + 30, y, 1);
    const during = [...app.engine.composite(x, y, 1, 1)];
    await app.endStroke(true);
    return [during, [...app.engine.composite(x, y, 1, 1)]];
  }, x, y) as Promise<number[][]>;
  const [during, after] = await stroke(600, 200);
  // The dab shows at once, and the filter follows.
  expect(during).toEqual([0, 0, 0, 255]);
  expect(after![0]).toBeGreaterThan(20);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await press("Paint on filter mask");
  expect(await page.run(() => (globalThis as any).webstudio.app.target)).toBe("filter_mask");
  const [, bare] = await stroke(600, 200);
  expect(bare).toEqual([0, 0, 0, 255]);
  await act("filter-mask-delete");
  expect(await page.run(() => (globalThis as any).webstudio.app.target)).toBe("pixels");
  expect(await notices()).toBe("");
});

test("filters come back from a file and from a recovery copy", async () => {
  await halves();
  await command("select.rectangle", { x: 0, y: 0, width: 200, height: 50 });
  await command("layer.add_filter", { id: 1, filter: { texture: { from: [10, 20, 30], size: 30 } } });
  await command("select.none");
  const same = await page.run(async () => {
    const { app, recovery } = (globalThis as any).webstudio;
    const [layers, image] = [JSON.stringify(app.doc.layers), app.engine.composite(0, 0, 200, 100)];
    await app.openFiles([new File([app.engine.save()], "kept.webstudio")], "document");
    const again = app.engine.composite(0, 0, 200, 100);
    app.run("document.close", { id: app.doc.id });
    await recovery.store();
    return [JSON.stringify(app.doc.layers) === layers, image.every((v: number, i: number) => v === again[i])];
  });
  expect(same).toEqual([true, true]);
  const [top, low] = [await pixel(50, 20), await pixel(50, 80)];
  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "layers/");
  await page.wait("the offer", () => document.querySelector("dialog")?.textContent?.includes("Recover unsaved work?"));
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the document", () => (globalThis as any).webstudio.app.doc?.layers[0].filter_mask);
  expect([await pixel(50, 20), await pixel(50, 80)]).toEqual([top, low]);
  expect(low).toEqual([0, 0, 0, 255]);
});
