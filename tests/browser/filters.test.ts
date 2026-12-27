import { beforeEach, expect, test } from "bun:test";
import { active, command, finished, fresh, notices, page, pixel, useBrowser } from "./helpers.ts";

useBrowser();
// These are about filters that change pixels at once; `kept-filters.test.ts` is about the others.
beforeEach(() => page.run(() => void ((globalThis as any).webstudio.app.keepFilters = false)));

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);

async function halves(): Promise<void> {
  await fresh(200, 100, [255, 255, 255]);
  await command("select.rectangle", { x: 0, y: 0, width: 100, height: 100 });
  await command("paint.fill", { layer: 1, color: [0, 0, 0] });
  await command("select.none");
}

test("a filter previews while its form is open, and applies as one step", async () => {
  await halves();
  await act("filter-gaussian_blur");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Gaussian blur");
  const first = await pixel(103, 50);
  expect(first[0]).toBeGreaterThan(150);
  await page.run(() => {
    const f = document.querySelector<HTMLInputElement>("dialog input")!;
    f.value = "12";
    f.dispatchEvent(new Event("input", { bubbles: true }));
  });
  await page.wait("the new preview", () => (globalThis as any).webstudio.app.engine.composite(103, 50, 1, 1)[0] < 170);
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  expect((await active()).undo).toBe("Gaussian blur");
  await command("history.undo");
  expect(await pixel(103, 50)).toEqual([255, 255, 255, 255]);
  expect((await active()).undo).toBe("Clear selection");
});

test("cancelling a filter restores the image", async () => {
  await halves();
  await act("filter-emboss");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Emboss");
  await page.key("Escape");
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  expect(await pixel(150, 50)).toEqual([255, 255, 255, 255]);
  expect((await active()).undo).toBe("Clear selection");
});

test("shadows and highlights can be chosen from the menu", async () => {
  await fresh(100, 60, [40, 40, 40]);
  await act("filter-shadows_highlights");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Shadows and highlights");
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  expect((await pixel(50, 30))[0]).toBeGreaterThan(45);
});

test("every filter works with the settings its form starts with", async () => {
  const ids = await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id as string).filter((id: string) => /^filter-(?!last|mask)/.test(id)) as string[]);
  expect(ids.length).toBeGreaterThan(12);
  await fresh(90, 60, [200, 120, 60]);
  await command("filter.noise", { layer: 1, settings: { amount: 30, gray: false } });
  for (const id of ids) {
    await command("layer.set", { id: 1, name: id });
    await act(id);
    await page.wait("the form or the change", () => !!document.querySelector("dialog") || (globalThis as any).webstudio.app.doc.undo !== "Change layer");
    await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")?.click());
    await page.wait(`${id} to finish`, () => !document.querySelector("dialog") && !(globalThis as any).webstudio.app.engine.changing && (globalThis as any).webstudio.app.doc.undo !== "Change layer");
    expect([id, await notices()]).toEqual([id, ""]);
    await command("history.undo");
  }
});

test("the last filter can be repeated with the same settings", async () => {
  await halves();
  await act("filter-noise");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Add noise");
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  const all = () => page.run(() => [...(globalThis as any).webstudio.app.engine.composite(0, 0, 200, 20)].join());
  const once = await all();
  await command("history.undo");
  await page.run(() => document.querySelector<HTMLElement>("#canvas")!.focus());
  await page.run((mac) => document.activeElement!.dispatchEvent(new KeyboardEvent("keydown", { key: "F", ctrlKey: !mac, metaKey: mac, shiftKey: true, bubbles: true })), process.platform === "darwin");
  await page.wait("the change", () => (globalThis as any).webstudio.app.doc.undo === "Add noise");
  expect(await all()).toBe(once);
});

test("filters without settings run at once", async () => {
  await halves();
  await act("filter-find_edges");
  await finished();
  expect((await pixel(100, 50))[0]).toBeLessThan(20);
  expect((await pixel(50, 50))[0]).toBe(255);
});

/** Starts a filter that takes seconds, and waits until its progress shows. */
async function slow(): Promise<void> {
  await fresh(2400, 1800);
  await command("paint.gradient", { brush: { layer: 1 }, from: [0, 0], to: [2400, 0], end: [255, 255, 255] });
  await page.run(() => void (globalThis as any).webstudio.app.change("filter.median", { layer: 1, settings: { radius: 20 } }));
  await page.wait("the progress", () => !!document.querySelector("#notices progress"));
}

test("the interface works during a long filter, and changes wait for it", async () => {
  await slow();
  // Moving the view works, and nothing of the filter is visible yet.
  const x = await page.run(() => (globalThis as any).webstudio.app.view.x);
  await page.run(() => document.querySelector<HTMLElement>("#canvas")!.focus());
  await page.key("ArrowRight");
  expect(await page.run(() => (globalThis as any).webstudio.app.view.x)).toBeGreaterThan(x);
  expect((await active()).undo).toBe("Gradient");
  expect(await command("layer.add")).toBe(false);
  expect(await notices()).toContain("Another change is still being made");
  expect(await page.run(() => (globalThis as any).webstudio.app.engine.changing)).toBe(true);
  await page.run(() => [...document.querySelectorAll<HTMLElement>("#notices button")].find((b) => b.textContent === "Cancel")!.click());
  expect(await page.run(() => !!document.querySelector("#notices progress"))).toBe(false);
  expect((await active()).undo).toBe("Gradient");
  expect(await command("layer.add")).toBe(true);
});

test("Escape and undo cancel a long filter", async () => {
  for (const cancel of [() => page.key("Escape"), () => act("undo")]) {
    await slow();
    await cancel();
    expect(await page.run(() => (globalThis as any).webstudio.app.engine.changing)).toBe(false);
    expect((await active()).undo).toBe("Gradient");
  }
});

test("canceling after the form was accepted leaves no preview behind", async () => {
  await fresh(2400, 1800);
  await command("paint.gradient", { brush: { layer: 1 }, from: [0, 0], to: [2400, 0], end: [255, 255, 255] });
  await act("filter-pixelate");
  await page.wait("the preview", () => (globalThis as any).webstudio.app.doc.undo === "Pixelate");
  await page.run(() => {
    const f = document.querySelector<HTMLInputElement>("dialog input")!;
    f.value = "2";
    f.dispatchEvent(new Event("input", { bubbles: true }));
    // Every pause of a change reports to this, so the cancel always comes while it is being made.
    const { app } = (globalThis as any).webstudio;
    const real = app.onFrame;
    app.onFrame = () => {
      real();
      if (!app.engine.changing) return;
      app.onFrame = real;
      app.cancelChange();
    };
    f.form!.requestSubmit();
  });
  await page.wait("the preview to go", () => (globalThis as any).webstudio.app.doc.undo === "Gradient");
  expect(await page.run(() => (globalThis as any).webstudio.app.engine.changing)).toBe(false);
});
