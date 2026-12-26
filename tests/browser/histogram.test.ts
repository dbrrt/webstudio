import { expect, test } from "bun:test";
import { command, fresh, page, useBrowser } from "./helpers.ts";

useBrowser();

const text = () => page.run(() => document.querySelector("#histogram .numbers")?.textContent ?? "");
async function wait(what: string): Promise<void> {
  for (let i = 0; i < 200 && !(await text()).includes(what); i++) await Bun.sleep(25);
  expect(await text()).toContain(what);
}

test("the histogram panel counts the image and follows changes", async () => {
  await fresh(700, 500, [100, 100, 100]);
  expect(await page.run(() => !!document.querySelector("#histogram svg.histogram"))).toBe(false);
  await page.run(() => document.querySelector<HTMLElement>("#histogram h2 button")!.click());
  await wait("350,000 pixels");
  expect(await text()).toContain("Average 100");
  await command("select.rectangle", { x: 0, y: 0, width: 350, height: 500 });
  await command("paint.fill", { layer: 1, color: [200, 200, 200] });
  await wait("Average 150");
  expect(await text()).toContain("350,000 pixels");
  await command("paint.fill", { layer: 1, erase: true });
  await wait("175,000 pixels");
});

test("counting a large image does not hold up the interface", async () => {
  await fresh(4000, 3000, [100, 120, 140]);
  // The first drawing on a new page waits for the graphics to start, and is not about counting.
  await page.run(() => new Promise<void>((done) => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(done)))));
  const longest = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    let [last, longest, done] = [performance.now(), 0, false];
    const watch = () => {
      const now = performance.now();
      longest = Math.max(longest, now - last);
      last = now;
      if (!done) setTimeout(watch, 0);
    };
    app.panels.histogram = true;
    app.refresh();
    await new Promise((r) => setTimeout(r, 200));
    last = performance.now();
    watch();
    while (!document.querySelector("#histogram .numbers")?.textContent!.includes("12,000,000")) await new Promise((r) => setTimeout(r, 20));
    done = true;
    return longest;
  });
  console.log("longest interruption while counting:", longest);
  expect(longest).toBeLessThan(100);
});
