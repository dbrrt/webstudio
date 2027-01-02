import { deflateSync } from "node:zlib";
import { expect, test } from "bun:test";
import { active, command, drop, fresh, notices, page, pixel, server, useBrowser } from "./helpers.ts";

useBrowser();

function png(w: number, h: number, rgba: Uint8Array): Uint8Array {
  const chunk = (name: string, data: Uint8Array) => {
    const body = Buffer.concat([Buffer.from(name), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length);
    body.copy(out, 4);
    out.writeUInt32BE(Bun.hash.crc32(body), body.length + 4);
    return out;
  };
  const head = Buffer.from([0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0]);
  head.writeUInt32BE(w, 0);
  head.writeUInt32BE(h, 4);
  const rows = Buffer.alloc((w * 4 + 1) * h);
  for (let y = 0; y < h; y++) rows.set(rgba.subarray(y * w * 4, (y + 1) * w * 4), y * (w * 4 + 1) + 1);
  return Buffer.concat([Buffer.from("\x89PNG\r\n\x1a\n", "latin1"), chunk("IHDR", head), chunk("IDAT", deflateSync(rows)), chunk("IEND", new Uint8Array())]);
}

function sample(w: number, h: number): Uint8Array {
  const px = new Uint8Array(w * h * 4);
  for (let i = 0; i < w * h; i++) px.set([(i * 7) & 255, (i * 13) & 255, (i * 29) & 255, i % 5 ? 255 : 60 + (i % 190)], i * 4);
  return px;
}
const b64 = (b: Uint8Array) => Buffer.from(b).toString("base64");

test("a dropped PNG opens and exports with identical pixels", async () => {
  const px = sample(300, 270);
  await drop("holiday.png", b64(png(300, 270, px)));
  await page.wait("the image", () => (globalThis as any).webstudio.app.doc?.width === 300);
  const doc = await active();
  expect(doc.layers.length).toBe(1);
  expect(doc.layers[0].name).toBe("holiday");
  const result = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const file = app.engine.exportPng(1);
    const id = app.doc.id;
    await app.openFiles([new File([file], "again.png")], "document");
    const again = app.engine.composite(0, 0, 300, 270);
    app.run("document.close", { id: app.doc.id });
    app.run("document.activate", { id });
    return btoa(String.fromCharCode(...again.slice(0, 40000)));
  });
  expect(Buffer.from(result, "base64").equals(Buffer.from(px.slice(0, 40000)))).toBe(true);
});

test("the wheel zooms around the pointer and the hand pans", async () => {
  await fresh(800, 600);
  const view = () => page.run(() => ({ ...(globalThis as any).webstudio.app.view }));
  const at = (v: any) => [v.x + (400 * 1) / v.scale, v.y + 300 / v.scale];
  const box = await page.run(() => {
    const r = document.getElementById("canvas")!.getBoundingClientRect();
    return [r.x, r.y];
  });
  await page.run(() => ((globalThis as any).webstudio.app.view = { x: 0, y: 0, scale: 1 }));
  const a = await view();
  await page.send("Input.dispatchMouseEvent", { type: "mouseWheel", x: box[0]! + 400, y: box[1]! + 300, deltaX: 0, deltaY: -240 });
  await page.wait("zoom", () => (globalThis as any).webstudio.app.view.scale > 1.2);
  const b = await view();
  expect(b.scale).toBeGreaterThan(a.scale);
  expect(at(b)[0]).toBeCloseTo(at(a)[0]!, 3);
  expect(at(b)[1]).toBeCloseTo(at(a)[1]!, 3);
  await page.drag([[300, 300], [340, 310]]);
  const c = await view();
  expect(c.x).toBeCloseTo(b.x - 40, 0);
});

test("export shows the size and offers a fill color for JPEG", async () => {
  await fresh(200, 100, null);
  await page.key("e", 2);
  await page.wait("the size", () => /200 × 100 px, .*KB/.test(document.querySelector("dialog [role=status]")?.textContent ?? ""));
  await page.run(() => {
    const s = document.querySelector<HTMLSelectElement>("dialog select")!;
    s.value = "jpeg";
    s.dispatchEvent(new Event("change", { bubbles: true }));
  });
  await page.wait("the JPEG", () => {
    const text = document.querySelector<HTMLElement>("dialog")!.innerText;
    return text.includes("Fill transparent areas with") && /KB/.test(text);
  });
  await page.key("Escape");
  await page.wait("the dialog to close", () => !document.querySelector("dialog"));
});

test("crop, image size and canvas size", async () => {
  await fresh(400, 300, [10, 200, 30]);
  await page.run(() => ((globalThis as any).webstudio.app.tool = "crop"));
  const at = (x: number, y: number) =>
    page.run((dx, dy) => {
      const { app } = (globalThis as any).webstudio;
      const r = app.renderer.canvas.getBoundingClientRect();
      return [r.x + ((dx - app.view.x) * app.view.scale) / app.dpr, r.y + ((dy - app.view.y) * app.view.scale) / app.dpr] as [number, number];
    }, x, y);
  const cursor = () => page.run(() => getComputedStyle(document.getElementById("canvas")!).cursor);

  const [outX, outY] = await at(-20, -20);
  await page.mouse("mouseMoved", outX, outY);
  expect(await cursor()).toBe("auto");
  const [inX, inY] = await at(200, 150);
  await page.mouse("mouseMoved", inX, inY);
  expect(await cursor()).toBe("crosshair");
  await page.run(() => ((globalThis as any).webstudio.app.tool = "move"));
  expect(await cursor()).toBe("move");
  await page.run(() => ((globalThis as any).webstudio.app.tool = "text"));
  expect(await cursor()).toBe("text");
  await page.run(() => ((globalThis as any).webstudio.app.tool = "crop"));
  expect(await cursor()).toBe("crosshair");

  await page.drag([[100, 50], [200, 100], [300, 250]]);
  let d = await active();
  expect([d.width, d.height]).toEqual([400, 300]);
  expect(await page.run(() => ({
    shown: !!document.querySelector("#crop .body"),
    handles: document.querySelectorAll("#crop [data-handle]").length,
    text: document.querySelector("#crop text")?.textContent,
    crop: (globalThis as any).webstudio.app.crop,
  }))).toEqual({ shown: true, handles: 8, text: "200 × 200 px", crop: { x: 100, y: 50, width: 200, height: 200 } });

  await page.key("Escape");
  expect(await page.run(() => !!document.querySelector("#crop"))).toBe(false);
  d = await active();
  expect([d.width, d.height]).toEqual([400, 300]);

  await page.drag([[100, 50], [200, 100], [300, 250]]);
  await page.key("Enter");
  d = await active();
  expect([d.width, d.height]).toEqual([200, 200]);
  expect(await page.run(() => !!document.querySelector("#crop"))).toBe(false);

  await command("document.resize_image", { width: 100, height: 50 });
  expect(await pixel(99, 49)).toEqual([10, 200, 30, 255]);
  await command("history.undo");
  await command("history.undo");
  d = await active();
  expect([d.width, d.height]).toEqual([400, 300]);

  await page.drag([[100, 50], [200, 150]]);
  // Resize bottom-right handle from (200, 150) to (250, 200), then move body right by 10 and down by 10.
  await page.drag([[200, 150], [250, 200]]);
  expect(await page.run(() => (globalThis as any).webstudio.app.crop)).toEqual({ x: 100, y: 50, width: 150, height: 150 });
  await page.drag([[150, 100], [160, 110]]);
  expect(await page.run(() => (globalThis as any).webstudio.app.crop)).toEqual({ x: 110, y: 60, width: 150, height: 150 });
  await page.run(() => document.querySelector<HTMLButtonElement>("#options button.primary")!.click());
  d = await active();
  expect([d.width, d.height]).toEqual([150, 150]);
});

test("damaged and unsupported files are named and do no harm", async () => {
  await fresh(10, 10);
  const good = png(20, 20, sample(20, 20));
  await drop("cut.png", b64(good.slice(0, good.length - 20)));
  await drop("notes.txt", b64(Buffer.from("hello")));
  await page.wait("notices", () => document.querySelectorAll("#notices .error").length >= 2);
  const text = await notices();
  expect(text).toContain("cut.png: This file is damaged or incomplete.");
  expect(text).toContain("notes.txt: This kind of file is not supported.");
  expect((await active()).width).toBe(10);
});

test("works offline, and sends nothing about the images", async () => {
  await page.wait("the offline copy", async () => {
    const r = await navigator.serviceWorker.ready;
    return r.active?.state === "activated" && (await caches.keys()).length === 1;
  });
  await server.stop();
  await page.open(server.url + "layers/");
  await fresh(50, 50, [1, 2, 3]);
  expect(await pixel(5, 5)).toEqual([1, 2, 3, 255]);
  expect(await page.run(() => (globalThis as any).webstudio.app.engine.exportPng(1).length)).toBeGreaterThan(50);
  await server.start();
  for (const r of page.requests) {
    expect(r.method).toBe("GET");
    expect(r.url.startsWith(server.url) || r.url.startsWith("blob:") || r.url.startsWith("data:")).toBe(true);
    expect(r.url).not.toContain("holiday");
  }
});

test("the interface keeps running during an export, which ignores later changes", async () => {
  await fresh(2400, 1800, [40, 90, 160]);
  for (let i = 0; i < 3; i++) await command("layer.duplicate", { id: 1 });
  const r = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    let [last, longest, done] = [performance.now(), 0, false];
    const watch = () => {
      const now = performance.now();
      longest = Math.max(longest, now - last);
      last = now;
      if (!done) setTimeout(watch, 0);
    };
    watch();
    const seen: number[] = [];
    const began = performance.now();
    const work = app.engine.job("png", { progress: (p: number) => seen.push(p) });
    await new Promise((f) => setTimeout(f, 30));
    for (const l of app.engine.state().active.layers) app.engine.command("layer.set", { id: l.id, visible: false });
    const file = await work;
    const total = performance.now() - began;
    done = true;
    app.refresh();
    const bitmap = await createImageBitmap(new Blob([file]));
    const ctx = new OffscreenCanvas(1, 1).getContext("2d")!;
    ctx.drawImage(bitmap, -2399, -1799);
    return { longest, total, size: [bitmap.width, bitmap.height], corner: [...ctx.getImageData(0, 0, 1, 1).data], steps: seen.length };
  });
  console.log("export in the background:", r);
  expect(r.size).toEqual([2400, 1800]);
  expect(r.corner).toEqual([40, 90, 160, 255]);
  expect(r.steps).toBeGreaterThan(5);
  expect(r.longest).toBeLessThan(r.total / 3);
});

test("a newer export replaces an older one", async () => {
  await fresh(600, 600);
  const r = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    const first = app.engine.job("png").then(() => "finished", (e: any) => e.code);
    const second = app.engine.job("rgba", { scale: 0.5, fill: [1, 2, 3] });
    return [await first, (await second).length];
  });
  expect(r).toEqual(["Canceled", 300 * 300 * 4]);
});
