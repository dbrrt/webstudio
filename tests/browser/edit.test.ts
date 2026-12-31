import { expect, test } from "bun:test";
import { active, command, difference, finished, differences, fresh, notices, page, pixel, SOFT, SOLID, tool, useBrowser } from "./helpers.ts";

useBrowser();

test("painting and erasing by dragging, with one undo per stroke", async () => {
  await fresh(400, 300, null);
  await page.run(() => Object.assign((globalThis as any).webstudio.app.options, { size: 20, hardness: 1, color: [200, 30, 60] }));
  await tool("Paint");
  await page.drag([[50, 150], [200, 150], [350, 150]]);
  for (let x = 50; x <= 350; x += 25) expect(await pixel(x, 150)).toEqual([200, 30, 60, 255]);
  await tool("Erase");
  await page.drag([[200, 100], [200, 200]]);
  expect((await pixel(200, 150))[3]).toBe(0);
  await page.key("z", 2);
  expect((await pixel(200, 150))[3]).toBe(255);
  await page.key("z", 2);
  expect((await pixel(200, 150))[3]).toBe(0);
  expect((await active()).undo).toBe(null);
});

test("Escape cancels a stroke", async () => {
  await fresh(400, 300, null);
  await tool("Paint");
  await page.mouse("mousePressed", 500, 350);
  await page.mouse("mouseMoved", 560, 360);
  await page.key("Escape");
  await page.mouse("mouseReleased", 560, 360);
  expect((await active()).undo).toBe(null);
});

test("painting on a locked layer explains itself", async () => {
  await fresh(400, 300);
  await command("layer.set", { id: 1, locked: true });
  await tool("Paint");
  await page.drag([[50, 50], [60, 60]]);
  expect(await notices()).toContain("This layer is locked. Unlock it before changing it.");
});

test("picking and filling a color", async () => {
  await fresh(400, 300, [12, 34, 56]);
  await tool("Pick");
  await page.drag([[50, 50]]);
  expect(await page.run(() => [...(globalThis as any).webstudio.app.options.color])).toEqual([12, 34, 56]);
  await command("layer.add");
  await command("select.rectangle", { x: 0, y: 0, width: 200, height: 300 });
  await page.run(() => ((globalThis as any).webstudio.app.options.color = [250, 0, 0]));
  await page.key("F", 8);
  await finished();
  expect(await pixel(199, 10)).toEqual([250, 0, 0, 255]);
  expect(await pixel(200, 10)).toEqual([12, 34, 56, 255]);
});

test("a selection becomes a mask that can be painted and turned off", async () => {
  await fresh(400, 300, [0, 120, 0]);
  await tool("Box");
  await page.drag([[100, 100], [150, 130], [300, 200]]);
  await page.drag([[300, 100], [320, 130], [350, 200]], 8);
  await command("mask.add", { id: 1 });
  expect((await pixel(50, 50))[3]).toBe(0);
  expect((await pixel(320, 150))[3]).toBe(255);
  expect(await difference()).toBeLessThanOrEqual(SOFT);
  await command("select.none");
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.editMask = true;
    Object.assign(app.options, { color: [255, 255, 255], size: 40, hardness: 1 });
  });
  await tool("Paint");
  await page.drag([[50, 50], [60, 50]]);
  expect(await pixel(50, 50)).toEqual([0, 120, 0, 255]);
  await page.run(() => document.querySelector<HTMLElement>('[aria-label="Mask on"]')!.click());
  expect((await pixel(10, 290))[3]).toBe(255);
});

test("adjustments change the view, stay editable and keep pixels", async () => {
  await fresh(300, 260, null);
  const strokes: [number[], number][] = [[[220, 80, 40], 40], [[40, 160, 220], 120], [[120, 120, 120], 200]];
  for (const [color, y] of strokes) await command("paint.stroke", { brush: { layer: 1, color, size: 80, hardness: 0 }, points: [[10, y, 1], [290, y, 1]] });
  const before = await pixel(150, 40);
  const all = [
    { levels: { in_black: 20, in_white: 220, gamma: 1.4, out_black: 10, out_white: 250 } },
    { curves: { points: [{ x: 0, y: 30 }, { x: 90, y: 160 }, { x: 255, y: 220 }] } },
    { hue_saturation: { hue: 75, saturation: 40, lightness: -20 } },
    { brightness_contrast: { brightness: 15, contrast: 35 } },
    { invert: {} },
    { exposure: { stops: 0.7, offset: -0.01, gamma: 1.2 } },
    { vibrance: { vibrance: 70, saturation: -20 } },
    { color_balance: { low_red: 40, mid_green: -60, high_blue: 80 } },
    { black_white: { red: 60, green: 20, blue: 30 } },
    { temperature: { warmth: 45, tint: -30 } },
    { hue_saturation: { hue: 75, saturation: 40, lightness: -20, center: 20, width: 50, soft: 40 } },
    { curves: { points: [{ x: 0, y: 0 }, { x: 255, y: 230 }], channels: [[{ x: 0, y: 40 }, { x: 255, y: 255 }], [{ x: 0, y: 0 }, { x: 120, y: 60 }, { x: 255, y: 255 }], [{ x: 0, y: 0 }, { x: 255, y: 200 }]] } },
    { levels: { in_black: 10, channels: [{ in_black: 40 }, { gamma: 1.8 }, { out_white: 180 }] } },
    { photo_filter: { color: [236, 138, 0], density: 60, keep: true } },
    { photo_filter: { color: [0, 90, 236], density: 80, keep: false } },
    { channel_mixer: { red_red: 40, red_green: 80, red_blue: -20, green_red: 10, green_green: 90, green_blue: 0, blue_red: 0, blue_green: 60, blue_blue: 70, red_add: 5, green_add: -8, blue_add: 0 } },
    { gradient_map: { from: [40, 0, 90], to: [255, 230, 120] } },
    { gradient_map: { from: [40, 0, 90], to: [255, 230, 120], stops: [{ at: 90, color: [200, 30, 60] }, { at: 170, color: [250, 140, 40] }] } },
  ];
  // At the jump of a table, any rounding decides between two far apart values. Those are checked on
  // solid colors, and for the share of pixels that differ.
  const stepped = [{ threshold: { level: 120 } }, { posterize: { levels: 5 } }];
  const compare = () => differences(all.map((settings) => ["layer.add_adjustment", { settings }]));
  const soft = await compare();
  const share = await differences(stepped.map((settings) => ["layer.add_adjustment", { settings }]), true);
  await command("layer.duplicate", { id: 1 });
  await command("paint.fill", { layer: 1, color: [70, 130, 90] });
  await command("layer.delete", { id: 2 });
  await command("paint.stroke", { brush: { layer: 1, color: [240, 200, 30], size: 200, hardness: 0 }, points: [[20, 20, 1], [280, 240, 1]] });
  const solid = await compare();
  console.log("largest difference by adjustment, in 8-bit steps:", { soft, solid });
  console.log("share of pixels that differ for tables with jumps:", share);
  for (const w of share) expect(w).toBeLessThan(0.01);
  for (const w of soft) expect(w).toBeLessThanOrEqual(SOFT);
  for (const w of solid) expect(w).toBeLessThanOrEqual(SOLID);
  for (let i = 0; i < 4; i++) await command("history.undo");
  await command("layer.add_adjustment", { settings: all[0] });
  await page.run(() => {
    const s = document.querySelector<HTMLInputElement>('[aria-label="Lightest output"]')!;
    s.value = "0";
    s.dispatchEvent(new Event("input", { bubbles: true }));
  });
  expect((await pixel(150, 40))[0]).toBeLessThan(15);
  await command("layer.delete", { id: 2 });
  expect(await pixel(150, 40)).toEqual(before);
});

test("pen pressure changes the stroke", async () => {
  await fresh(400, 300, null);
  await tool("Paint");
  const width = (y: number) => page.run((row) => {
    const px = (globalThis as any).webstudio.app.engine.composite(200, row - 40, 1, 80);
    let n = 0;
    for (let i = 3; i < px.length; i += 4) n += px[i] > 127 ? 1 : 0;
    return n;
  }, y);
  await page.run(() => Object.assign((globalThis as any).webstudio.app.options, { size: 40, hardness: 1, pressureSize: true }));
  for (const [y, force] of [[80, 0.25], [200, 1]] as const) {
    const at = await page.run((yy) => {
      const { app } = (globalThis as any).webstudio;
      const r = app.renderer.canvas.getBoundingClientRect();
      return [150, 250].map((x) => [r.x + ((x - app.view.x) * app.view.scale) / app.dpr, r.y + ((yy - app.view.y) * app.view.scale) / app.dpr]);
    }, y);
    const pen = (type: string, p: number[]) => page.send("Input.dispatchMouseEvent", { type, x: p[0], y: p[1], button: "left", buttons: type === "mouseReleased" ? 0 : 1, pointerType: "pen", force, clickCount: 1 });
    await pen("mousePressed", at[0]!);
    await pen("mouseMoved", at[1]!);
    await pen("mouseReleased", at[1]!);
  }
  const [light, heavy] = [await width(80), await width(200)];
  expect(heavy).toBeGreaterThan(light * 2);
});

test("levels can change one channel", async () => {
  await fresh(20, 20, [100, 100, 100]);
  await command("layer.add_adjustment", { settings: { levels: {} } });
  await page.wait("the panel", () => !!document.querySelector('[aria-label="Lightest output"]'));
  await page.run(async () => {
    const s = [...document.querySelectorAll("label")].find((l) => l.textContent!.startsWith("Channel"))!.querySelector("select")!;
    s.value = "1";
    s.dispatchEvent(new Event("change", { bubbles: true }));
    await new Promise((r) => setTimeout(r, 0));
    const i = document.querySelector<HTMLInputElement>('[aria-label="Lightest output"]')!;
    i.value = "0";
    i.dispatchEvent(new Event("input", { bubbles: true }));
  });
  expect(await pixel(5, 5)).toEqual([100, 0, 100, 255]);
});

test("the graph shows the curve that the engine uses, for each channel", async () => {
  await fresh(20, 20, [100, 100, 100]);
  const bend = [{ x: 10, y: 20 }, { x: 60, y: 140 }, { x: 130, y: 120 }, { x: 131, y: 200 }, { x: 240, y: 210 }];
  const line = [{ x: 0, y: 0 }, { x: 255, y: 255 }];
  /** Compares the graph with a table of the engine, where only one curve is bent. */
  const same = async (channel: number) => {
    await command("layer.add_adjustment", { settings: { curves: { points: channel < 0 ? bend : line, channels: [0, 1, 2].map((i) => (i === channel ? bend : line)) } } });
    return page.run(async (channel) => {
      const { app } = (globalThis as any).webstudio;
      app.refresh();
      await new Promise((r) => setTimeout(r, 50));
      const s = [...document.querySelectorAll("label")].find((l) => l.textContent!.startsWith("Channel"))!.querySelector("select")!;
      s.value = String(channel);
      s.dispatchEvent(new Event("change", { bubbles: true }));
      await new Promise((r) => setTimeout(r, 50));
      const drawn = document.querySelector("svg.curve path:not(.grid)")!.getAttribute("d")!.split(/[ML]/).slice(1).map((p) => 255 - Number(p.split(" ")[1]));
      const row = Math.max(0, channel);
      const table = [...app.engine.lut(app.doc.layer).subarray(row * 256, row * 256 + 256)].map(Math.round);
      return { count: drawn.length, off: Math.max(...table.map((v: number, i) => Math.abs(v - drawn[i]!))) };
    }, channel);
  };
  for (const channel of [-1, 0, 1, 2]) expect(await same(channel)).toEqual({ count: 256, off: 0 });
});

test("hue and saturation can change one range of colors", async () => {
  await fresh(20, 20, [200, 40, 40]);
  await command("select.rectangle", { x: 10, y: 0, width: 10, height: 20 });
  await command("paint.fill", { layer: 1, color: [40, 40, 200] });
  await command("select.none");
  await command("layer.add_adjustment", { settings: { hue_saturation: { saturation: -100 } } });
  const choose = (v: string) => page.run((v) => {
    const s = [...document.querySelectorAll("label")].find((l) => l.textContent!.startsWith("Colors"))!.querySelector("select")!;
    s.value = v;
    s.dispatchEvent(new Event("change", { bubbles: true }));
  }, v);
  expect(await pixel(15, 5)).toEqual([120, 120, 120, 255]);
  await choose("0");
  expect(await pixel(5, 5)).toEqual([120, 120, 120, 255]);
  expect(await pixel(15, 5)).toEqual([40, 40, 200, 255]);
  await choose("all");
  expect(await pixel(15, 5)).toEqual([120, 120, 120, 255]);
});

test("colors can be put into a gradient map and taken out", async () => {
  await fresh(20, 20, [100, 100, 100]);
  await command("layer.add_adjustment", { settings: { gradient_map: {} } });
  const stops = async () => (await active()).layers.at(-1).adjustment.gradient_map.stops;
  const press = (text: string) => page.run((t) => [...document.querySelectorAll<HTMLButtonElement>("#properties button")].find((b) => b.textContent!.trim() === t)!.click(), text);
  await press("Add color");
  await press("Add color");
  // The new ones lie on the gradient, so nothing changes yet.
  expect(await stops()).toEqual([{ at: 64, color: [64, 64, 64] }, { at: 128, color: [128, 128, 128] }]);
  expect(await pixel(5, 5)).toEqual([100, 100, 100, 255]);
  await press("Remove");
  expect(await stops()).toEqual([{ at: 128, color: [128, 128, 128] }]);
});

test("automatic contrast adds levels that can be changed", async () => {
  await fresh(100, 20, [90, 90, 90]);
  await command("select.rectangle", { x: 0, y: 0, width: 50, height: 20 });
  await command("paint.fill", { layer: 1, color: [160, 160, 160] });
  await command("select.none");
  await page.run(() => (globalThis as any).webstudio.actions.find((a: any) => a.id === "auto-contrast").run());
  expect(await pixel(75, 5)).toEqual([0, 0, 0, 255]);
  expect(await pixel(5, 5)).toEqual([255, 255, 255, 255]);
  expect((await active()).layers.at(-1).adjustment.levels).toMatchObject({ in_black: 90, in_white: 160 });
});

test("cut, copy, copy merged and paste work with shortcuts and clipboard events", async () => {
  await fresh(40, 30, [10, 20, 30]);
  // Copy and paste a selected rectangle at its original place.
  await command("select.rectangle", { x: 6, y: 5, width: 12, height: 10 });
  await page.key("c", 2);
  await page.key("v", 2);
  let doc = await active();
  expect(doc.layers.at(-1)).toMatchObject({ name: "Pasted", x: 6, y: 5 });
  expect(await pixel(10, 10)).toEqual([10, 20, 30, 255]);
  // Undo removes the pasted layer; cut clears the selected area on the background.
  await page.key("z", 2);
  await page.key("x", 2);
  expect(await pixel(10, 10)).toEqual([0, 0, 0, 0]);
  expect(await pixel(0, 0)).toEqual([10, 20, 30, 255]);
  // Paste puts the cut pixels back; two undos restore the original background.
  await page.key("v", 2);
  expect(await pixel(10, 10)).toEqual([10, 20, 30, 255]);
  await page.key("z", 2);
  expect(await pixel(10, 10)).toEqual([0, 0, 0, 0]);
  await page.key("z", 2);
  expect(await pixel(10, 10)).toEqual([10, 20, 30, 255]);
  // Copy merged combines visible layers, and pasting with no open document creates a new one.
  await command("layer.add");
  await command("paint.fill", { layer: 2, color: [200, 100, 50], opacity: 0.5 });
  const merged = await pixel(10, 10);
  await page.key("c", 2 | 8);
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    for (const d of [...app.state.documents]) app.run("document.close", { id: d.id });
  });
  await page.key("v", 2);
  doc = await active();
  expect(doc).toMatchObject({ width: 12, height: 10 });
  expect(await page.run(() => (globalThis as any).webstudio.app.state.documents[0].name)).toBe("Pasted");
  expect(await pixel(4, 4)).toEqual(merged);
  // A browser paste event carrying a PNG image pastes it as a new layer.
  const png = await page.run(() => Array.from((globalThis as any).webstudio.app.engine.exportPng(1) as Uint8Array));
  await fresh(40, 30, [0, 0, 0]);
  await page.run((bytes: number[]) => {
    const data = new DataTransfer();
    data.items.add(new File([new Uint8Array(bytes)], "image.png", { type: "image/png" }));
    window.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }));
  }, png);
  await page.wait("pasted layer", () => (globalThis as any).webstudio.app.doc?.layers.length === 2);
  doc = await active();
  expect(doc.layers.at(-1).name).toBe("Pasted");
  expect(await pixel(20, 15)).toEqual(merged);
  // Copying an empty layer reports that there is nothing to copy.
  await fresh(20, 20, null);
  await page.key("c", 2);
  expect(await notices()).toContain("There is nothing to copy here.");
});

test("paste into selection and mask clipboard work", async () => {
  await fresh(40, 30, [20, 40, 60]);
  await command("layer.add");
  await command("paint.fill", { layer: 2, color: [220, 30, 40] });
  await page.key("c", 2);
  await command("layer.delete", { id: 2 });
  // Paste into selection clips the pasted layer with a mask from the selection.
  await command("select.rectangle", { x: 10, y: 8, width: 12, height: 10 });
  await page.key("v", 2 | 8);
  await page.wait("pasted masked layer", () => (globalThis as any).webstudio.app.doc?.layers.length === 2);
  let doc = await active();
  const masked = doc.layers.at(-1);
  expect(masked).toMatchObject({ name: "Pasted", mask: true });
  expect(await pixel(15, 12)).toEqual([220, 30, 40, 255]);
  expect(await pixel(2, 2)).toEqual([20, 40, 60, 255]);
  // Cut and paste the layer mask plane directly while editing the mask.
  await command("select.none");
  await page.run(() => (globalThis as any).webstudio.app.paintOn("mask"));
  await page.key("x", 2);
  expect(await pixel(15, 12)).toEqual([20, 40, 60, 255]);
  await page.key("v", 2);
  expect(await pixel(15, 12)).toEqual([220, 30, 40, 255]);
  expect(await pixel(2, 2)).toEqual([20, 40, 60, 255]);
  // Undoing twice restores the mask before cut; two more undo Clear selection and Paste into selection.
  await page.key("z", 2);
  expect(await pixel(15, 12)).toEqual([20, 40, 60, 255]);
  await page.key("z", 2);
  expect(await pixel(15, 12)).toEqual([220, 30, 40, 255]);
  await page.key("z", 2);
  expect((await active()).selection).toBe(true);
  await page.key("z", 2);
  doc = await active();
  expect(doc.layers).toHaveLength(1);
});
