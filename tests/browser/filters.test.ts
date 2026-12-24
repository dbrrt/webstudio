import { expect, test } from "bun:test";
import { active, command, fresh, page, pixel, useBrowser } from "./helpers.ts";

useBrowser();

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

test("filters without settings run at once", async () => {
  await halves();
  await act("filter-find_edges");
  expect((await pixel(100, 50))[0]).toBeLessThan(20);
  expect((await pixel(50, 50))[0]).toBe(255);
});
