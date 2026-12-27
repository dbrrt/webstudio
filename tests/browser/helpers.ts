import { afterAll, afterEach, beforeAll, expect } from "bun:test";
import { Chrome, Page, Server } from "./chrome.ts";

export const server = new Server();
export let chrome: Chrome;
export let page: Page;

/** The Layers editor, which the older tests still open. */
export const layersUrl = () => `${server.url}layers/`;

/** Gives a test file its own server and browser, and fails on any page error. */
export function useBrowser(path = "layers/"): void {
  beforeAll(async () => {
    [chrome] = await Promise.all([Chrome.start(), server.start()]);
    page = await chrome.page();
    await page.open(server.url + path);
  });
  afterEach(() => expect(page.errors.splice(0)).toEqual([]));
  afterAll(async () => {
    await Promise.all([chrome?.stop(), server.stop()]);
  });
}

export async function setPage(p: Page): Promise<void> {
  page = p;
}

/** Closes every document and starts a new one. */
export const fresh = (width: number, height: number, background: number[] | null = [255, 255, 255]) =>
  page.run((w, h, b) => {
    const { app } = (globalThis as any).webstudio;
    for (const d of [...app.state.documents]) app.run("document.close", { id: d.id });
    app.run("document.create", { width: w, height: h, background: b, name: "Test" });
  }, width, height, background);

/** Loads the editor again without documents, which it would offer to recover. */
export async function reload(): Promise<void> {
  await page.run(async () => {
    const { app, recovery } = (globalThis as any).webstudio;
    for (const d of [...app.state.documents]) app.run("document.close", { id: d.id });
    await recovery.store();
  });
  await page.open(layersUrl());
}

export const command = (name: string, params: object = {}) =>
  page.run((n, p) => (globalThis as any).webstudio.app.run(n, p) as boolean, name, params);

/** Waits for a change that is made in steps. */
export const finished = () => page.wait("the change to finish", () => !(globalThis as any).webstudio.app.engine.changing);

export const active = () => page.run(() => (globalThis as any).webstudio.app.engine.state().active);

export const pixel = (x: number, y: number): Promise<number[]> =>
  page.run((a, b) => [...(globalThis as any).webstudio.app.engine.composite(a, b, 1, 1)], x, y);

export const tool = (label: string) => page.run((l) => ([...document.querySelectorAll<HTMLElement>("#tools button")].find((b) => b.getAttribute("aria-label") === l)!.click()), label);

/** Uses the drop handler, as a person dragging a file would. */
export const drop = (name: string, base64: string, on = "main") =>
  page.run((n, b, o) => {
    const data = new DataTransfer();
    data.items.add(new File([Uint8Array.from(atob(b), (c) => c.charCodeAt(0))], n));
    document.querySelector(o)!.dispatchEvent(new DragEvent("drop", { dataTransfer: data, bubbles: true, cancelable: true }));
  }, name, base64, on);

export const notices = () => page.run(() => [...document.querySelectorAll("#notices .notice span")].map((n) => n.textContent).join("\n"));

/**
 * The largest difference between the GPU and the engine over mid-gray, in 8-bit steps, after each
 * command. A command is undone before the next one. Nothing is drawn on screen in between, because
 * software rendering makes that slow. With `share`, returns the part of the pixels that differ by more
 * than 2 steps instead.
 */
export const differences = (commands: [string, object][], share = false) =>
  page.run((list, share) => {
    const { app } = (globalThis as any).webstudio;
    return list.map(([name, params]) => {
      if (name) app.engine.command(name, params);
      const doc = app.engine.state().active;
      const gpu = app.renderer.readOverGray(doc);
      const cpu = app.engine.composite(0, 0, doc.width, doc.height);
      if (name) app.engine.command("history.undo");
      let [worst, many] = [0, 0];
      for (let i = 0; i < cpu.length; i += 4) {
        const a = cpu[i + 3] / 255;
        let off = 0;
        for (let c = 0; c < 3; c++) off = Math.max(off, Math.abs(gpu[i + c] - (cpu[i + c] * a + 127.5 * (1 - a))));
        worst = Math.max(worst, off);
        if (off > 2) many++;
      }
      return Number((share ? many / (cpu.length / 4) : worst).toFixed(4));
    });
  }, commands, share);

export const difference = async () => (await differences([["", {}]]))[0]!;

/** Limits in steps of 255: for layers that are not see-through, and for all others. */
export const SOLID = 1;
export const SOFT = 2;

const soft = (size: number, layer: number, color: number[], points: number[][], opacity = 1) =>
  command("paint.stroke", { brush: { layer, color, size, hardness: 0, opacity }, points });

/** Two soft, colorful, partly transparent layers over a gradient of strokes. */
export async function scene(): Promise<void> {
  await fresh(320, 300, null);
  await soft(90, 1, [230, 60, 20], [[20, 40, 1], [300, 60, 1]]);
  await soft(90, 1, [20, 90, 220], [[20, 150, 1], [300, 160, 1]]);
  await soft(90, 1, [128, 128, 128], [[20, 250, 1], [300, 250, 1]], 0.6);
  await command("layer.add");
  await soft(90, 2, [250, 220, 40], [[60, 10, 1], [70, 290, 1]]);
  await soft(90, 2, [40, 180, 120], [[170, 10, 1], [160, 290, 1]], 0.7);
  await soft(90, 2, [10, 10, 30], [[270, 10, 1], [260, 290, 1]]);
}

/** A soft shape (2) with a colorful layer (3) that can be clipped to it, over a plain background. */
export async function clipScene(): Promise<void> {
  await fresh(320, 300, [90, 140, 200]);
  await command("layer.add");
  await soft(110, 2, [240, 200, 40], [[40, 60, 1], [280, 240, 1]]);
  await command("layer.add");
  await soft(110, 3, [200, 30, 90], [[60, 20, 1], [60, 280, 1]]);
  await soft(110, 3, [30, 160, 90], [[200, 20, 1], [210, 280, 1]], 0.7);
}
