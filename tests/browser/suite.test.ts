import { expect, test } from "bun:test";
import { chrome, page, server, setPage, useBrowser } from "./helpers.ts";

useBrowser("");

const names = () => page.run(() => [...document.querySelectorAll("#apps a strong")].map((a) => a.textContent?.trim()));

test("the home screen lists Layers and Paths, and each tile opens that app", async () => {
  expect(await page.run(() => document.title)).toBe("WebStudio");
  expect(await names()).toEqual(["Layers", "Paths"]);
  expect(await page.run(() => [...document.querySelectorAll("#apps a")].map((a) => (a as HTMLAnchorElement).getAttribute("href")))).toEqual(["layers/", "paths/"]);
  expect(await page.run(() => performance.getEntriesByType("resource").some((e) => e.name.includes("engine.wasm")))).toBe(false);

  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="layers/"]')!.click());
  await page.wait("Layers", () => document.title === "Layers" && !!document.querySelector("#tools button"));
  expect(await page.run(() => document.title)).toBe("Layers");
  expect(await page.run(() => document.querySelector("#top .brand")!.textContent)).toBe("Layers");
  expect(await page.run(() => !!document.querySelector('#tools button[aria-label="Paint"]'))).toBe(true);

  await page.open(server.url);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="paths/"]')!.click());
  await page.wait("Paths", () => document.title === "Paths" && !!document.querySelector("#tools button"));
  expect(await page.run(() => document.title)).toBe("Paths");
  expect(await page.run(() => document.querySelector("#top .brand")!.textContent)).toBe("Paths");
  expect(await page.run(() => [...document.querySelectorAll("#tools button[aria-pressed]")].map((b) => b.getAttribute("aria-label")))).toEqual([
    "Selection", "Direct Selection", "Pen", "Rectangle", "Ellipse", "Polygon", "Star", "Line", "Type", "Hand",
  ]);
  expect(await page.run(() => !!document.querySelector('#tools button[aria-label="Paint"]'))).toBe(false);
});

test("each product keeps its page, script, icon and manifest in its own folder", async () => {
  const pageOf = async (path: string) => {
    const r = await fetch(server.url + path);
    expect(r.status).toBe(200);
    return r.text();
  };
  const file = async (path: string) => {
    const r = await fetch(server.url + path);
    expect(r.status).toBe(200);
    return r;
  };

  expect(await pageOf("")).toContain('src="home.js"');
  expect((await file("home.js")).headers.get("content-type")).toContain("javascript");

  const layers = await pageOf("layers/");
  expect(layers).toContain('src="layers.js"');
  expect(layers).toContain('href="layers.svg"');
  expect(layers).toContain('href="layers.webmanifest"');
  expect((await file("layers/layers.js")).headers.get("content-type")).toContain("javascript");
  expect((await file("layers/layers.svg")).headers.get("content-type")).toBe("image/svg+xml");
  expect(await (await file("layers/layers.webmanifest")).json()).toMatchObject({ name: "Layers", start_url: "./" });

  const paths = await pageOf("paths/");
  expect(paths).toContain('src="paths.js"');
  expect(paths).toContain('href="paths.svg"');
  expect(paths).toContain('href="paths.webmanifest"');
  expect((await file("paths/paths.js")).headers.get("content-type")).toContain("javascript");
  expect((await file("paths/paths.svg")).headers.get("content-type")).toBe("image/svg+xml");
  expect(await (await file("paths/paths.webmanifest")).json()).toMatchObject({ name: "Paths", start_url: "./" });
});

test("Layers still creates a document and paints", async () => {
  const other = await chrome.page();
  await setPage(other);
  await other.open(server.url + "layers/");
  await other.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.run("document.create", { width: 40, height: 30, background: [255, 255, 255], name: "Test" });
  });
  await other.run(() => ([...document.querySelectorAll<HTMLElement>("#tools button")].find((b) => b.getAttribute("aria-label") === "Paint")!.click()));
  await other.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.run("paint.stroke", { brush: { layer: app.layer.id, color: [200, 0, 0], size: 8, hardness: 1 }, points: [[10, 10, 1], [20, 10, 1]] });
  });
  const pixel = await other.run(() => [...(globalThis as any).webstudio.app.engine.composite(12, 10, 1, 1)]);
  expect(pixel).toEqual([200, 0, 0, 255]);
});
