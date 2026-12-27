import { expect, test } from "bun:test";
import { page, useBrowser } from "./helpers.ts";

useBrowser("film/");

test("FilmFool opens an empty project and can run a command", async () => {
  await page.wait("FilmFool", () => document.title === "FilmFool" && document.documentElement.dataset.ready === "true");
  expect(await page.run(() => (globalThis as any).filmfool.app.state.open)).toBe(true);
  expect(await page.run(() => (globalThis as any).filmfool.app.state.bins.length)).toBe(0);
  expect(await page.run(() => document.body.textContent)).toContain("Add a still, a video, or a sound.");
  await page.run(() => (globalThis as any).filmfool.app.run("sequence.new", { width: 64, height: 36, rate: 24 }));
  expect(await page.run(() => (globalThis as any).filmfool.app.state.sequence.width)).toBe(64);
});

test("FilmFool can razor a clip and undo the cut", async () => {
  await page.run(() => {
    const app = (globalThis as any).filmfool.app;
    app.engine.addStill(new Uint8Array([255, 0, 0, 255]), "dot.png", 1, 1);
    app.refresh();
    const source = app.state.bins[0].id;
    app.run("clip.place", { source, start: 0, length: 24 });
    const clip = app.state.sequence.clips[0].id;
    app.run("clip.razor", { id: clip, at: 10 });
  });
  expect(await page.run(() => (globalThis as any).filmfool.app.state.sequence.clips.length)).toBe(2);
  await page.run(() => {
    const app = (globalThis as any).filmfool.app;
    const id = app.state.sequence.clips[0].id;
    app.run("clip.select", { id });
    app.run("clip.move", { id, start: 6 });
  });
  expect(await page.run(() => (globalThis as any).filmfool.app.state.sequence.clips[0].start)).toBe(6);
  await page.run(() => (globalThis as any).filmfool.app.run("edit.undo"));
  expect(await page.run(() => (globalThis as any).filmfool.app.state.sequence.clips[0].start)).toBe(0);
  await page.run(() => (globalThis as any).filmfool.app.run("edit.undo"));
  expect(await page.run(() => (globalThis as any).filmfool.app.state.sequence.clips.length)).toBe(1);
});

test("FilmFool editing gate: insert, razor, ripple delete, and undo", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).filmfool.app;
    app.run("project.new", { name: "Gate" });
    app.engine.addStill(new Uint8Array([1, 2, 3, 255]), "a.png", 1, 1);
    app.engine.addStill(new Uint8Array([4, 5, 6, 255]), "b.png", 1, 1);
    app.refresh();
    app.run("sequence.new", { width: 32, height: 18, rate: 24 });
    app.run("clip.place", { source: app.state.bins[0].id, start: 0, length: 24 });
    app.run("mark.in", { at: 0 });
    app.run("mark.out", { at: 12 });
    app.run("edit.insert", { source: app.state.bins[1].id });
    const clip = app.state.sequence.clips[0].id;
    app.run("clip.razor", { id: clip, at: app.state.sequence.clips[0].start + 4 });
    const afterRazor = app.state.sequence.clips.length;
    app.run("clip.rippleDelete", { id: app.state.sequence.clips[0].id });
    const afterRipple = app.state.sequence.clips.length;
    app.run("edit.undo");
    return { afterRazor, afterRipple, undone: app.state.sequence.clips.length };
  });
  expect(result.afterRazor).toBeGreaterThan(1);
  expect(result.afterRipple).toBeLessThan(result.afterRazor);
  expect(result.undone).toBe(result.afterRazor);
});

test("FilmFool color gate: grade a clip, read scopes, save, and reopen", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).filmfool.app;
    app.run("project.new", { name: "Color" });
    app.engine.addStill(new Uint8Array([80, 80, 80, 255]), "g.png", 1, 1);
    app.refresh();
    app.run("sequence.new", { width: 1, height: 1, rate: 24 });
    app.run("clip.place", { source: app.state.bins[0].id, start: 0, length: 4 });
    const clip = app.state.sequence.clips[0].id;
    app.run("grade.set", { id: clip, exposure: 0.6, temperature: 0.3 });
    app.run("scope.read", { kind: "waveform" });
    const saved = [...app.engine.save()];
    app.engine.open(new Uint8Array(saved));
    app.refresh();
    return { exposure: app.state.sequence.clips[0].exposure, name: app.state.name };
  });
  expect(result.name).toBe("Color");
  expect(result.exposure).toBeCloseTo(0.6);
});

test("FilmFool GPU preview matches the CPU frame", async () => {
  await page.run(() => {
    const app = (globalThis as any).filmfool.app;
    app.run("project.new", { name: "Gpu" });
    app.engine.addStill(new Uint8Array([200, 40, 10, 255, 200, 40, 10, 255, 200, 40, 10, 255, 200, 40, 10, 255]), "hot.png", 2, 2);
    app.refresh();
    app.run("sequence.new", { width: 2, height: 2, rate: 24 });
    app.run("clip.place", { source: app.state.bins[0].id, start: 0, length: 4 });
  });
  await page.wait("preview", async () => ((await (globalThis as any).filmfool.app.preview()) as Uint8Array).length > 0);
  const result = await page.run(async () => {
    const app = (globalThis as any).filmfool.app;
    const cpu = [...app.engine.frame(0, 2, 2)];
    const gpu = [...await app.preview()];
    let worst = 0;
    for (let i = 0; i < cpu.length; i++) worst = Math.max(worst, Math.abs(cpu[i] - gpu[i]));
    return { kind: app.gpu, worst, cpu: cpu.slice(0, 4), gpu: gpu.slice(0, 4) };
  });
  expect(["webgpu", "webgl2"]).toContain(result.kind);
  expect(result.worst).toBeLessThanOrEqual(2);
});

test("FilmFool gate: grade, title, caption, timeline write, save, and reopen", async () => {
  const result = await page.run(() => {
    const app = (globalThis as any).filmfool.app;
    app.run("project.new", { name: "Close" });
    app.engine.addStill(new Uint8Array([10, 20, 30, 255]), "a.png", 1, 1);
    app.refresh();
    app.run("sequence.new", { width: 32, height: 18, rate: 24 });
    app.run("clip.place", { source: app.state.bins[0].id, start: 0, length: 24 });
    const clip = app.state.sequence.clips[0].id;
    app.run("grade.set", { id: clip, exposure: 1 });
    app.run("title.add", { text: "Open" });
    app.run("caption.add", { start: 0, end: 12, text: "Hi" });
    app.run("interchange.otio");
    const saved = [...app.engine.save()];
    app.engine.open(new Uint8Array(saved));
    app.refresh();
    return { name: app.state.name, clips: app.state.sequence.clips.length };
  });
  expect(result.name).toBe("Close");
  expect(result.clips).toBeGreaterThan(0);
});
