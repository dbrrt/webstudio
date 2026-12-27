import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser("paths/");

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const layer = async () => { const d = await active(); return d.layers.find((l: any) => l.id === d.layer); };
const options = (o: object) => page.run((v) => void Object.assign((globalThis as any).webstudio.app.options, v), o);
const nodes = async () => (await layer()).shape.outlines[0].nodes as number[][];

test("the pen draws a path, and its points and handles can be moved", async () => {
  await fresh(300, 200, [255, 255, 255]);
  await options({ color: [200, 0, 0], filled: true, outlined: false });
  await tool("Pen");
  await page.drag([[50, 50]]);
  await page.drag([[150, 50]]);
  await page.drag([[150, 150]]);
  await page.drag([[60, 160]]);
  // Backspace takes the last point back.
  await page.key("Backspace");
  await page.drag([[50, 150]]);
  await page.drag([[50, 50]]);
  expect((await layer()).shape).toMatchObject({ kind: "path", fill: [200, 0, 0], outlines: [{ closed: true }] });
  expect(await nodes()).toHaveLength(4);
  expect(await pixel(100, 100)).toEqual([200, 0, 0, 255]);
  expect(await pixel(149, 149)).toEqual([200, 0, 0, 255]);

  await tool("Direct Selection");
  await page.drag([[150, 150], [170, 165], [190, 180]]);
  await page.wait("the point", () => (globalThis as any).webstudio.app.layer.shape.outlines[0].nodes[2][0] === 140);
  expect(await pixel(180, 172)).toEqual([200, 0, 0, 255]);
  // A drag is one step.
  await command("history.undo");
  expect((await nodes())[2]!.slice(0, 2)).toEqual([100, 100]);
  await command("history.redo");

  // The arrow keys move the chosen point, and Delete removes it.
  await page.key("ArrowRight");
  await page.wait("the point", () => (globalThis as any).webstudio.app.layer.shape.outlines[0].nodes[2][0] === 141);
  await page.key("Delete");
  await page.wait("the points", () => (globalThis as any).webstudio.app.layer.shape.outlines[0].nodes.length === 3);
  // A click on the line adds a point, which can become round and get other handles.
  await tool("Pen");
  await page.drag([[100, 50]]);
  await page.wait("the points", () => (globalThis as any).webstudio.app.layer.shape.outlines[0].nodes.length === 4);
  await page.run(() => { const { pen } = (globalThis as any).webstudio.app; pen.toggle(pen.spot); });
  await page.wait("the handles", () => document.querySelectorAll("#path [data-pull]").length === 2);
  const [, , , , ax, ay] = (await nodes())[1]!;
  await page.drag([[100 + ax!, 50 + ay!], [130, 30], [130, 20]]);
  await page.wait("the curve", () => (globalThis as any).webstudio.app.layer.shape.outlines[0].nodes[1][5] === -30);
  // The other handle stays opposite, so the curve dips on its side.
  expect((await nodes())[1]![3]).toBeGreaterThan(0);
  expect(await pixel(120, 45)).toEqual([200, 0, 0, 255]);
});

test("an open path is a line, and dragging while drawing makes curves", async () => {
  await fresh(300, 200, [255, 255, 255]);
  await options({ color: [0, 0, 200], outline: 10 });
  await tool("Pen");
  await page.drag([[50, 100], [50, 70], [50, 40]]);
  await page.drag([[150, 100], [150, 130], [150, 160]]);
  await page.key("Enter");
  const l = await layer();
  expect(l.shape).toMatchObject({ kind: "path", fill: null, stroke: [0, 0, 200], outlines: [{ closed: false }] });
  expect(await nodes()).toHaveLength(2);
  expect(await pixel(50, 95)).toEqual([0, 0, 200, 255]);
  expect(await pixel(100, 100)).toEqual([255, 255, 255, 255]);
  // Escape forgets the points of a path that is not finished.
  await page.drag([[250, 20]]);
  await page.key("Escape");
  expect((await active()).layers).toHaveLength(2);
  expect(await page.run(() => (globalThis as any).webstudio.app.pen.draft.length)).toBe(0);
});

test("shapes with corners, tips and heads are drawn, combined and dashed", async () => {
  await fresh(300, 200, [255, 255, 255]);
  // Exact sizes are checked, whatever is close.
  await page.run(() => void ((globalThis as any).webstudio.app.aids.snap = false));
  await options({ color: [200, 0, 0], back: [0, 0, 0], filled: true, outlined: false, sides: 6 });
  await tool("Polygon");
  await page.drag([[20, 20], [60, 60], [120, 120]]);
  const first = await layer();
  expect(first.shape).toMatchObject({ kind: "polygon", sides: 6, width: 100 });
  await tool("Star");
  await page.drag([[70, 20], [100, 60], [170, 120]]);
  const second = await layer();
  expect(second.shape.kind).toBe("star");
  await page.run((a) => { const { app } = (globalThis as any).webstudio; app.choose(a); }, first.id);
  await act("shape-subtract");
  expect(await notices()).toContain("Choose two or more layers");
  await page.run((b) => (globalThis as any).webstudio.app.choose(b, true), second.id);
  await act("shape-subtract");
  const all = (await active()).layers;
  expect(all).toHaveLength(2);
  expect(all[1].shape.outlines.map((o: any) => [o.op, o.nodes.length])).toEqual([["add", 6], ["subtract", 12]]);
  expect(await pixel(40, 70)).toEqual([200, 0, 0, 255]);
  expect(await pixel(105, 70)).toEqual([255, 255, 255, 255]);

  await tool("Line");
  await page.drag([[20, 160], [100, 160], [220, 160]]);
  expect((await layer()).shape).toMatchObject({ kind: "line", width: 200, height: 0 });
  await act("shape-path");
  expect(await nodes()).toHaveLength(2);
  // The panel sets dashes and a gradient.
  const check = (label: string) => page.run((t) => [...document.querySelectorAll<HTMLElement>("#panels .check")].find((e) => e.textContent!.trim() === t)!.querySelector("input")!.click(), label);
  if (!(await layer()).shape.stroke) await check("Outline");
  await page.wait("the outline", () => (globalThis as any).webstudio.app.layer.shape.stroke);
  await page.wait("the dashes box", () => [...document.querySelectorAll("#panels .check")].some((e) => e.textContent!.trim() === "Dashes"));
  await check("Dashes");
  await page.wait("the dashes", () => (globalThis as any).webstudio.app.layer.shape.dash[0] > 0);
  if (!(await layer()).shape.fill) await check("Fill");
  await page.wait("the fill", () => (globalThis as any).webstudio.app.layer.shape.fill);
  await check("Fill with a gradient");
  await page.wait("the gradient", () => (globalThis as any).webstudio.app.layer.shape.fade);
  expect(await page.run(() => (globalThis as any).webstudio.app.unsaved((globalThis as any).webstudio.app.doc.id))).toBe(true);
});
