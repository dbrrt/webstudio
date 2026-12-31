import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser("paths/");

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const layer = async () => {
  const d = await active();
  return d.layers.find((l: any) => l.id === d.layer);
};
const options = (o: object) => page.run((v) => void Object.assign((globalThis as any).webstudio.app.options, v), o);

test("the pen draws a path, including a dragged smooth point", async () => {
  await fresh(300, 200, [255, 255, 255]);
  await options({ color: [200, 0, 0], filled: true, outlined: false });
  await tool("Pen");
  await page.drag([[50, 50]]);
  await page.drag([[150, 40], [170, 20], [190, 40]]);
  await page.drag([[150, 150]]);
  await page.drag([[50, 50]]);
  expect((await layer()).shape).toMatchObject({ kind: "path", fill: [200, 0, 0], outlines: [{ closed: true }] });
  const nodes = (await layer()).shape.outlines[0].nodes as number[][];
  expect(nodes).toHaveLength(3);
  expect(nodes[1]!.slice(2)).not.toEqual([0, 0, 0, 0]);
  expect(await pixel(120, 90)).toEqual([200, 0, 0, 255]);
});

test("Direct Selection moves one anchor without moving the whole object", async () => {
  await fresh(300, 200, [255, 255, 255]);
  await command("layer.add_shape", { x: 40, y: 40, shape: { kind: "path", fill: [0, 0, 200], outlines: [{ closed: true, nodes: [[0, 0, 0, 0, 0, 0], [80, 0, 0, 0, 0, 0], [80, 80, 0, 0, 0, 0], [0, 80, 0, 0, 0, 0]] }] } });
  const before = await layer();
  await tool("Direct Selection");
  await page.drag([[120, 40], [140, 50]]);
  await page.wait("the point", () => (globalThis as any).webstudio.app.layer.shape.outlines[0].nodes[1][0] === 100);
  const after = await layer();
  expect(after.x).toBe(before.x);
  expect(after.y).toBe(before.y);
  expect(after.shape.outlines[0].nodes[0].slice(0, 2)).toEqual([0, 0]);
  expect(after.shape.outlines[0].nodes[1].slice(0, 2)).toEqual([100, 10]);
});

test("Selection moves the whole object", async () => {
  await fresh(300, 200, [255, 255, 255]);
  await command("layer.add_shape", { x: 40, y: 40, shape: { kind: "rectangle", width: 60, height: 40, fill: [0, 140, 0] } });
  await tool("Selection");
  await page.drag([[70, 60], [100, 80]]);
  await page.wait("the object", () => (globalThis as any).webstudio.app.engine.extent([(globalThis as any).webstudio.app.layer.id])?.x === 70);
  expect(await page.run(() => (globalThis as any).webstudio.app.engine.extent([(globalThis as any).webstudio.app.layer.id]))).toMatchObject({ x: 70, y: 60, w: 60, h: 40 });
  expect(await layer()).toMatchObject({ shape: { kind: "rectangle", width: 60, height: 40 } });
  expect(await pixel(90, 80)).toEqual([0, 140, 0, 255]);
});

test("Unite of two overlapping shapes leaves one object", async () => {
  await fresh(200, 120, [255, 255, 255]);
  await command("layer.add_shape", { x: 20, y: 20, shape: { kind: "rectangle", width: 60, height: 60, fill: [200, 0, 0] } });
  await command("layer.add_shape", { x: 50, y: 20, shape: { kind: "rectangle", width: 60, height: 60, fill: [200, 0, 0] } });
  const ids = (await active()).layers.filter((l: any) => l.shape).map((l: any) => l.id);
  await page.run((all) => {
    const { app } = (globalThis as any).webstudio;
    app.choose(all[0]);
    app.also = [all[1]];
  }, ids);
  await act("shape-join");
  const shapes = (await active()).layers.filter((l: any) => l.shape);
  expect(shapes).toHaveLength(1);
  expect(await pixel(40, 50)).toEqual([200, 0, 0, 255]);
  expect(await pixel(90, 50)).toEqual([200, 0, 0, 255]);
});

test("Paths exports SVG", async () => {
  await fresh(120, 80, [255, 255, 255]);
  await command("layer.add_shape", { x: 10, y: 10, shape: { kind: "ellipse", width: 50, height: 40, fill: [0, 0, 180] } });
  const text = await page.run(async () => new TextDecoder().decode(await (globalThis as any).webstudio.app.engine.job("svg")));
  expect(text).toContain("<svg");
  expect(text).toMatch(/ellipse|path|circle/);
});

test("a Layers file opens in Paths", async () => {
  await fresh(80, 60, [255, 255, 255]);
  await command("layer.add_shape", { x: 10, y: 10, shape: { kind: "rectangle", width: 30, height: 20, fill: [10, 20, 30] } });
  const opened = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const file = app.engine.save();
    await app.openFiles([new File([file], "from-layers.webstudio")], "document");
    const doc = app.engine.state().active;
    return { width: doc.width, height: doc.height, shapes: doc.layers.filter((l: any) => l.shape).length };
  });
  expect(opened).toEqual({ width: 80, height: 60, shapes: 1 });
  expect(await pixel(20, 20)).toEqual([10, 20, 30, 255]);
});

test("text stands on the path of a shape, and turns into a shape", async () => {
  await fresh(300, 300, [255, 255, 255]);
  await options({ color: [0, 0, 0], textSize: 30, filled: true, outlined: false });
  await tool("Ellipse");
  await page.drag([[50, 50], [100, 100], [250, 250]]);
  const shape = await layer();
  await tool("Type");
  await page.drag([[20, 20]]);
  await page.wait("the text field", () => document.activeElement?.tagName === "TEXTAREA");
  await page.run(() => {
    const area = document.activeElement as HTMLTextAreaElement;
    area.setRangeText("Round and round it goes", area.selectionStart, area.selectionEnd, "end");
    area.dispatchEvent(new InputEvent("input", { bubbles: true }));
  });
  const text = await layer();
  await act("text-path");
  expect(await notices()).toContain("Choose a text layer and a layer with a shape first");
  await page.run((id) => (globalThis as any).webstudio.app.choose(id, true), shape.id);
  await act("text-path");
  expect((await layer()).id).toBe(text.id);
  expect((await layer()).text.path).toHaveLength(1);
  await act("text-shape");
  const drawn = await layer();
  expect(drawn.text).toBeNull();
  expect(drawn.shape).toMatchObject({ kind: "path", fill: [0, 0, 0] });
  expect(drawn.shape.outlines.length).toBeGreaterThan(19);
  await command("history.undo");
  expect((await layer()).text.text).toBe("Round and round it goes");
  expect(await pixel(150, 150)).toEqual([0, 0, 0, 255]);
});

test("cut, copy and paste keep vector objects editable within and across documents", async () => {
  await fresh(120, 80, [255, 255, 255]);
  await command("layer.add_shape", { x: 10, y: 10, shape: { kind: "rectangle", width: 30, height: 20, fill: [200, 0, 0] } });
  await command("layer.add_shape", { x: 60, y: 20, shape: { kind: "ellipse", width: 30, height: 30, fill: [0, 0, 200] } });
  const ids = (await active()).layers.filter((l: any) => l.shape).map((l: any) => l.id);
  await page.run((all) => {
    const { app } = (globalThis as any).webstudio;
    app.choose(all[1]);
    app.also = [all[0]];
  }, ids);
  // Copy and paste both shapes in the same document.
  await page.key("c", 2);
  await page.key("v", 2);
  await page.wait("pasted shapes", () => (globalThis as any).webstudio.app.doc?.layers.filter((l: any) => l.shape).length === 4);
  let doc = await active();
  expect(doc.layers.filter((l: any) => l.shape)).toHaveLength(4);
  expect(await page.run(() => (globalThis as any).webstudio.app.also.length)).toBe(1);
  // Cut removes both pasted shapes in one undoable step.
  await page.key("x", 2);
  doc = await active();
  expect(doc.layers.filter((l: any) => l.shape)).toHaveLength(2);
  await page.key("z", 2);
  doc = await active();
  expect(doc.layers.filter((l: any) => l.shape)).toHaveLength(4);
  // Pasting into another document preserves the editable shapes and their colors.
  await command("document.create", { width: 120, height: 80, background: [255, 255, 255] });
  await page.key("v", 2);
  await page.wait("cross-doc paste", () => (globalThis as any).webstudio.app.doc?.layers.filter((l: any) => l.shape).length === 2);
  doc = await active();
  const pasted = doc.layers.filter((l: any) => l.shape);
  expect(pasted.map((l: any) => l.shape.kind)).toEqual(["rectangle", "ellipse"]);
  expect(await pixel(20, 20)).toEqual([200, 0, 0, 255]);
  expect(await pixel(75, 35)).toEqual([0, 0, 200, 255]);
});
