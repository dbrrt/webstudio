import { expect, test } from "bun:test";
import { active, command, drop, finished, fresh, notices, page, pixel, tool, useBrowser } from "./helpers.ts";

useBrowser();

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
const start = () => page.run(() => (globalThis as any).webstudio.app.recorder.start());
/** Ends the recording and keeps it under a name. */
const keep = (name: string) => page.run((n) => {
  const { recorder } = (globalThis as any).webstudio.app;
  recorder.keep(n, recorder.stop());
  return recorder.list.find((r: any) => r.name === n).steps as { name: string; params: any }[];
}, name);
const play = (name: string) => page.run((n) => {
  const { recorder } = (globalThis as any).webstudio.app;
  return recorder.play(recorder.list.find((r: any) => r.name === n)) as boolean;
}, name);
const image = () => page.run(async () => {
  const { app } = (globalThis as any).webstudio;
  const px = app.engine.composite(0, 0, app.doc.width, app.doc.height);
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", px))].join();
});

test("a recording gives the same pixels on another document, in one undo step", async () => {
  await fresh(400, 300, [200, 210, 220]);
  await start();
  await tool("Paint");
  await page.drag([[50, 50], [200, 150], [350, 60]]);
  await command("layer.add");
  await command("paint.fill", { layer: 2, color: [250, 0, 0] });
  await command("history.undo");
  await command("select.ellipse", { x: 50, y: 50, width: 200, height: 150 });
  await command("paint.fill", { layer: 2, color: [0, 90, 250] });
  await command("layer.set", { id: 2, mode: "multiply" });
  await command("layer.activate", { id: 1 });
  await command("filter.pixelate", { layer: 1 });
  await command("layer.activate", { id: 2 });
  // A drag is one step in the recording.
  await page.run(() => [5, 7, 9].forEach((dx) => (globalThis as any).webstudio.app.run("layer.move", { id: 2, dx, dy: 1 }, "drag")));
  const want = await image();
  const steps = await keep("Look");
  expect(steps.map((s) => s.name)).toEqual(["paint.stroke", "layer.add", "select.ellipse", "paint.fill", "layer.set", "layer.activate", "filter.pixelate", "layer.activate", "layer.move"]);
  expect([steps.at(-1)!.params.dx, steps.at(-1)!.params.dy]).toEqual([21, 3]);

  // The same image, but with other layer numbers and names.
  await fresh(400, 300, null);
  for (let i = 0; i < 3; i++) await command("layer.add");
  for (const id of [1, 2, 3]) await command("layer.delete", { id });
  await command("paint.fill", { layer: 4, color: [200, 210, 220] });
  const before = await image();
  expect(await play("Look")).toBe(true);
  expect(await image()).toBe(want);
  await command("history.undo");
  expect(await image()).toBe(before);
});

test("a step that fails takes the others back and says which one it was", async () => {
  await fresh(60, 40, [9, 9, 9]);
  await start();
  await command("paint.fill", { layer: 1, color: [1, 2, 3] });
  await command("mask.add", { id: 1 });
  await command("mask.delete", { id: 1 });
  await keep("Breaks");
  await page.run(() => (globalThis as any).webstudio.app.recorder.list.find((r: any) => r.name === "Breaks").steps.splice(1, 1));
  await fresh(60, 40, [9, 9, 9]);
  expect(await play("Breaks")).toBe(false);
  expect(await pixel(5, 5)).toEqual([9, 9, 9, 255]);
  expect((await active()).undo).toBe(null);
  expect(await notices()).toContain("step 2 of 2 (Delete mask)");
});

test("recordings survive a reload, and are shared as files", async () => {
  await page.run(() => (globalThis as any).webstudio.app.recorder.list.length = 0);
  await fresh(60, 40, [9, 9, 9]);
  await act("record");
  expect(await page.run(() => document.querySelector("#status")!.textContent)).toContain("Recording");
  await command("paint.fill", { layer: 1, color: [1, 2, 3] });
  await act("record");
  await page.wait("the form", () => !!document.querySelector("dialog"));
  await page.key("Enter");
  await page.wait("the form to close", () => !document.querySelector("dialog"));
  const text = await page.run(() => {
    const { recorder } = (globalThis as any).webstudio.app;
    return recorder.file(recorder.list[0]) as string;
  });
  expect(await page.run(() => JSON.parse(localStorage.getItem("photofool:recordings")!).length)).toBe(1);
  await page.run(() => (globalThis as any).webstudio.app.recorder.remove("Recording 1"));
  await drop("mine.json", btoa(text));
  await page.wait("the recording", () => (globalThis as any).webstudio.app.recorder.list.length === 1);
  await fresh(60, 40, [9, 9, 9]);
  expect(await play("Recording 1")).toBe(true);
  expect(await pixel(5, 5)).toEqual([1, 2, 3, 255]);
  const bad = [
    "{", "[]", '{"webstudio_recordings":1}', '{"webstudio_recordings":2,"recordings":[]}',
    '{"webstudio_recordings":1,"recordings":[{"name":"x","steps":[{"name":"document.close","params":{}}]}]}',
    '{"webstudio_recordings":1,"recordings":[{"name":"x","steps":[{"name":"paint.fill","params":[]}]}]}',
    '{"webstudio_recordings":1,"recordings":[{"name":"","steps":[]}]}',
  ];
  for (const file of bad) {
    await page.run(() => ((globalThis as any).webstudio.app.notices = []));
    await drop("bad.json", btoa(file));
    await page.wait(`a message about ${file}`, () => !!document.querySelector("#notices .error"));
  }
  expect(await page.run(() => (globalThis as any).webstudio.app.recorder.list.length)).toBe(1);
});

test("many files at once, where a damaged one does not stop the rest", async () => {
  await fresh(60, 40, [9, 9, 9]);
  await start();
  await command("document.rotate", { turns: 1 });
  await command("paint.fill", { layer: 1, color: [250, 128, 0] });
  await keep("Turn");
  const saved = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const png = async (w: number, h: number) => {
      const c = new OffscreenCanvas(w, h);
      c.getContext("2d")!.fillRect(0, 0, w, h);
      return c.convertToBlob({ type: "image/png" });
    };
    const files = [new File([await png(30, 20)], "a.png"), new File(["nonsense"], "b.png"), new File([await png(50, 10)], "c.png")];
    const out: [string, Blob][] = [];
    const turn = app.recorder.list.find((r: any) => r.name === "Turn");
    await app.recorder.playFiles(turn, files, { type: "png", quality: 0.9 }, (blob: Blob, name: string) => out.push([name, blob]));
    return Promise.all(out.map(async ([name, blob]) => {
      const b = await createImageBitmap(blob);
      return [name, b.width, b.height];
    }));
  });
  expect(saved).toEqual([["a.png", 20, 30], ["c.png", 10, 50]]);
  expect(await notices()).toContain("2 of 3");
  // The document that was open is still there, and nothing else.
  expect(await page.run(() => (globalThis as any).webstudio.app.state.documents.map((d: any) => d.name))).toEqual(["Test"]);
  await finished();
});
