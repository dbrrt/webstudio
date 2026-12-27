import { expect, test } from "bun:test";
import { active, command, fresh, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);

test("shortcuts change, and never belong to two actions", async () => {
  await fresh(300, 200);
  await act("shortcuts");
  await page.wait("the dialog", () => document.querySelector(".shortcuts"));
  expect(await page.run(() => { const d = document.querySelector("dialog")!; return [d.scrollWidth - d.clientWidth, d.scrollHeight - d.clientHeight]; })).toEqual([0, 0]);
  const press = (name: string) => page.run((n) => { const b = [...document.querySelectorAll<HTMLElement>(".shortcuts li button")].find((x) => x.getAttribute("aria-label")!.startsWith(n))!; b.focus(); b.click(); }, name);
  const label = (name: string) => page.run((n) => [...document.querySelectorAll<HTMLElement>(".shortcuts li button")].find((x) => x.getAttribute("aria-label")!.startsWith(n))!.getAttribute("aria-label"), name);
  await press("Keys for Tool: Paint");
  await page.key("e");
  expect(await label("Keys for Tool: Paint")).toBe("Keys for Tool: Paint: E");
  expect(await label("Keys for Tool: Erase")).toBe("Keys for Tool: Erase: none");
  expect(await page.run(() => document.querySelector(".shortcuts [role=status]")!.textContent)).toContain("“Tool: Erase” does not have these keys any more");
  // Escape keeps the old keys, and does not close the dialog.
  await press("Keys for Tool: Erase");
  await page.key("Escape");
  expect(await label("Keys for Tool: Erase")).toBe("Keys for Tool: Erase: none");
  await press("Keys for Fit to window");
  await page.key("Q", 2 | 8);
  expect(await label("Keys for Fit to window")).toBe(`Keys for Fit to window: ${process.platform === "darwin" ? "⌘⇧Q" : "Ctrl+Shift+Q"}`);
  await page.run(() => document.querySelector<HTMLElement>(".shortcuts .primary")!.click());
  await page.wait("the end of the dialog", () => !document.querySelector("dialog"));

  await tool("Pan");
  await page.key("b");
  expect(await page.run(() => (globalThis as any).webstudio.app.tool)).toBe("hand");
  await page.key("e");
  expect(await page.run(() => (globalThis as any).webstudio.app.tool)).toBe("brush");
  await page.run(() => (globalThis as any).webstudio.app.zoomTo(3));
  await page.key("Q", 2 | 8);
  expect(await page.run(() => { const { app } = (globalThis as any).webstudio; return app.view.scale / app.dpr; })).toBeLessThanOrEqual(1);
  // Tips name the new keys, and they are there again after a restart.
  expect(await page.run(() => document.querySelector('#tools [aria-label="Paint"]')!.getAttribute("title"))).toBe("Paint (E)");
  expect(await page.run(() => JSON.parse(localStorage.getItem("photofool:shortcuts")!))).toEqual({ "tool-brush": "E", "tool-eraser": "", "zoom-fit": "Mod+Shift+Q" });
  await page.run(() => (globalThis as any).webstudio.app.shortcuts.reset());
  await page.key("b");
  await page.key("v");
  expect(await page.run(() => (globalThis as any).webstudio.app.tool)).toBe("move");
});

test("two fingers zoom and pan without a mark, and one finger uses the tool", async () => {
  await fresh(300, 200);
  await tool("Paint");
  await page.run(() => { const { app } = (globalThis as any).webstudio; Object.assign(app.options, { size: 20, hardness: 1, color: [200, 0, 0], opacity: 1 }); app.fit(); });
  const touch = (type: "touchStart" | "touchMove" | "touchEnd", points: [number, number][]) => page.send("Input.dispatchTouchEvent", { type, touchPoints: points.map(([x, y], id) => ({ x, y, id })) });
  const main = await page.run(() => { const r = document.querySelector("main")!.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2] as [number, number]; });
  const under = (p: [number, number]) => page.run(([x, y]) => (globalThis as any).webstudio.app.point({ clientX: x, clientY: y }) as [number, number], p);
  const at = (x: number, y: number): [number, number] => [main[0] + x, main[1] + y];
  for (const angle of [0, 30]) {
    await page.run((a) => { const { app } = (globalThis as any).webstudio; app.turn(a); app.fit(); }, angle);
    await page.run(() => void ((globalThis as any).before = (globalThis as any).webstudio.app.view.scale));
    const [a, b] = [await under(at(-40, 0)), await under(at(40, 0))];
    await touch("touchStart", [at(-40, 0)]);
    await touch("touchStart", [at(-40, 0), at(40, 0)]);
    await touch("touchMove", [at(-60, 10), at(60, 10)]);
    await touch("touchMove", [at(-50, 30), at(110, 30)]);
    // The browser hands over moves when it is ready for them.
    await page.wait("the moves", () => { const { app } = (globalThis as any).webstudio; return Math.abs(app.view.scale / (globalThis as any).before - 2) < 0.01; });
    // Twice as far apart, and each finger is still over the same place of the picture.
    const [c, d] = [await under(at(-50, 30)), await under(at(110, 30))];
    for (const [p, q] of [[a, c], [b, d]] as const) for (const i of [0, 1] as const) expect(Math.abs(p[i] - q[i])).toBeLessThan(1);
    await touch("touchMove", [at(-50, 30)]);
    await touch("touchEnd", []);
  }
  await Bun.sleep(150);
  expect((await active()).undo).toBeNull();
  await page.run(() => { const { app } = (globalThis as any).webstudio; app.turn(0); app.fit(); });
  const [x, y] = await under(at(0, 0));
  // A stroke that already started goes away as well.
  await touch("touchStart", [at(0, 0)]);
  await touch("touchMove", [at(30, 0)]);
  await touch("touchMove", [at(60, 0)]);
  await touch("touchStart", [at(60, 0), at(100, 50)]);
  await touch("touchEnd", []);
  expect((await active()).undo).toBeNull();
  await page.run(() => (globalThis as any).webstudio.app.fit());
  // One finger paints, and a short tap leaves a dot.
  await touch("touchStart", [at(0, 0)]);
  await touch("touchMove", [at(30, 0)]);
  await touch("touchMove", [at(60, 0)]);
  await touch("touchEnd", []);
  await page.wait("the stroke", () => (globalThis as any).webstudio.app.doc.undo);
  expect(await pixel(Math.floor(x), Math.floor(y))).toEqual([200, 0, 0, 255]);
  await command("history.undo");
  await touch("touchStart", [at(0, 0)]);
  await touch("touchEnd", []);
  await page.wait("the dot", () => (globalThis as any).webstudio.app.doc.undo);
  expect(await pixel(Math.floor(x), Math.floor(y))).toEqual([200, 0, 0, 255]);
});
