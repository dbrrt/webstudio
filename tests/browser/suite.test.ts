import { expect, test } from "bun:test";
import { chrome, page, server, setPage, useBrowser } from "./helpers.ts";


useBrowser("");

const names = () => page.run(() => [...document.querySelectorAll("#apps a strong")].map((a) => a.textContent?.trim()));

test("the home screen lists PhotoFool, VectorFool, SoundFool, FilmFool, FigFool, and TextureFool, and each tile opens that app", async () => {
  expect(await page.run(() => document.title)).toBe("WebStudio");
  expect(await names()).toEqual(["PhotoFool", "VectorFool", "SoundFool", "FilmFool", "FigFool", "TextureFool"]);
  expect(await page.run(() => [...document.querySelectorAll("#apps a")].map((a) => (a as HTMLAnchorElement).getAttribute("href")))).toEqual(["layers/", "paths/", "sound/", "film/", "fig/", "texture/"]);
  expect(await page.run(() => performance.getEntriesByType("resource").some((e) => e.name.includes("engine.wasm")))).toBe(false);

  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="layers/"]')!.click());
  await page.wait("PhotoFool", () => document.title === "PhotoFool" && !!document.querySelector("#tools button"));
  expect(await page.run(() => document.title)).toBe("PhotoFool");
  expect(await page.run(() => document.querySelector("#top .brand")!.textContent)).toContain("Pan");
  expect(await page.run(() => !!document.querySelector('#tools button[aria-label="Paint"]'))).toBe(true);
  await page.run(() => document.querySelector<HTMLButtonElement>('#tools button[aria-label="Paint"]')!.click());
  expect(await page.run(() => document.querySelector("#top .brand")!.textContent)).toContain("Paint");

  await page.open(server.url);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="paths/"]')!.click());
  await page.wait("VectorFool", () => document.title === "VectorFool" && !!document.querySelector("#tools button"));
  expect(await page.run(() => document.title)).toBe("VectorFool");
  expect(await page.run(() => document.querySelector("#top .brand")!.textContent)).toContain("Selection");
  expect(await page.run(() => [...document.querySelectorAll("#tools button[aria-pressed]")].map((b) => b.getAttribute("aria-label")))).toEqual([
    "Selection", "Direct Selection", "Pen", "Rectangle", "Ellipse", "Polygon", "Star", "Line", "Type", "Hand",
  ]);
  expect(await page.run(() => !!document.querySelector('#tools button[aria-label="Paint"]'))).toBe(false);

  await page.open(server.url);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="sound/"]')!.click());
  await page.wait("SoundFool", () => document.title === "SoundFool" && !!document.querySelector("#sound"));
  expect(await page.run(() => document.title)).toBe("SoundFool");
  expect(await page.run(() => document.querySelector("#top .brand, #sound #products > button")!.textContent)).toContain("SoundFool");
  expect(await page.run(() => !!document.querySelector('#sound button'))).toBe(true);

  await page.open(server.url);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="film/"]')!.click());
  await page.wait("FilmFool", () => document.title === "FilmFool" && !!document.querySelector("#film"));
  expect(await page.run(() => document.querySelector("#top .brand, #film #products > button")!.textContent)).toContain("Select");

  await page.open(server.url);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="fig/"]')!.click());
  await page.wait("FigFool", () => document.title === "FigFool" && !!document.querySelector("#fig"));
  expect(await page.run(() => document.querySelector("#top .brand, #fig #products > button")!.textContent)).toContain("Move");

  await page.open(server.url);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#apps a[href="texture/"]')!.click());
  await page.wait("TextureFool", () => document.title === "TextureFool" && !!document.querySelector("#texture"));
  expect(await page.run(() => document.querySelector("#top .brand, #texture #products > button")!.textContent)).toContain("Paint");
});

test("the WebStudio logo opens a menu of PhotoFool, VectorFool, SoundFool, FilmFool, FigFool, and TextureFool", async () => {
  await page.open(server.url);
  await page.wait("home", () => document.title === "WebStudio" && !!document.querySelector("#home header"));
  expect(await page.run(() => {
    const header = document.querySelector("#home header")!;
    const first = header.firstElementChild as HTMLElement;
    const button = first.id === "products" ? first.querySelector("button") : null;
    return {
      first: first.id || first.tagName.toLowerCase(),
      label: button?.getAttribute("aria-label") ?? null,
      icon: button?.querySelector("img")?.getAttribute("src") ?? null,
    };
  })).toEqual({ first: "products", label: "Choose a product", icon: "./icon.svg" });
  await page.run(() => document.querySelector<HTMLButtonElement>("#home #products > button")!.click());
  expect(await page.run(() => [...document.querySelectorAll("#home #products [role=menuitem]")].map((a) => a.textContent?.replace(/\s+/g, " ").trim()))).toEqual([
    "WebStudio", "PhotoFool", "VectorFool", "SoundFool", "FilmFool", "FigFool", "TextureFool", "Docs",
  ]);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#home #products a[href="paths/"]')!.click());
  await page.wait("VectorFool", () => document.title === "VectorFool" && !!document.querySelector("#top #products > button"));

  await page.open(server.url + "layers/");
  await page.wait("PhotoFool", () => document.title === "PhotoFool" && !!document.querySelector("#top #products"));
  expect(await page.run(() => {
    const top = document.querySelector("#top")!;
    const first = top.firstElementChild as HTMLElement;
    return first.id === "products" && !!first.querySelector("button .tool svg, button img");
  })).toBe(true);
  expect(await page.run(() => document.querySelector("#products > button")!.textContent)).toContain("Pan");
  await page.run(() => document.querySelector<HTMLButtonElement>("#products > button")!.click());
  const items = await page.run(() => [...document.querySelectorAll("#products [role=menuitem]")].map((a) => ({
    name: a.textContent?.replace(/\s+/g, " ").trim(),
    href: (a as HTMLAnchorElement).getAttribute("href"),
    icon: a.querySelector("img")?.getAttribute("src"),
  })));
  expect(items).toEqual([
    { name: "WebStudio", href: "../", icon: "../icon.svg" },
    { name: "PhotoFool", href: "./", icon: "layers.svg" },
    { name: "VectorFool", href: "../paths/", icon: "../paths/paths.svg" },
    { name: "SoundFool", href: "../sound/", icon: "../sound/sound.svg" },
    { name: "FilmFool", href: "../film/", icon: "../film/film.svg" },
    { name: "FigFool", href: "../fig/", icon: "../fig/fig.svg" },
    { name: "TextureFool", href: "../texture/", icon: "../texture/texture.svg" },
    { name: "Docs", href: "../docs/", icon: "../icon.svg" },
  ]);
  await page.run(() => document.querySelector<HTMLAnchorElement>('#products a[href="../paths/"]')!.click());
  await page.wait("VectorFool", () => document.title === "VectorFool" && !!document.querySelector("#products > button"));
  await page.run(() => document.querySelector<HTMLButtonElement>("#products > button")!.click());
  expect(await page.run(() => document.querySelector("#products [aria-current=page]")!.textContent)).toContain("VectorFool");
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
  expect(layers).toContain("<title>PhotoFool</title>");
  expect((await file("layers/layers.js")).headers.get("content-type")).toContain("javascript");
  expect((await file("layers/layers.svg")).headers.get("content-type")).toBe("image/svg+xml");
  expect(await (await file("layers/layers.webmanifest")).json()).toMatchObject({ name: "PhotoFool", start_url: "./" });

  const paths = await pageOf("paths/");
  expect(paths).toContain('src="paths.js"');
  expect(paths).toContain('href="paths.svg"');
  expect(paths).toContain('href="paths.webmanifest"');
  expect(paths).toContain("<title>VectorFool</title>");
  expect((await file("paths/paths.js")).headers.get("content-type")).toContain("javascript");
  expect((await file("paths/paths.svg")).headers.get("content-type")).toBe("image/svg+xml");
  expect(await (await file("paths/paths.webmanifest")).json()).toMatchObject({ name: "VectorFool", start_url: "./" });

  const sound = await pageOf("sound/");
  expect(sound).toContain('src="sound.js"');
  expect(sound).toContain('href="sound.svg"');
  expect(sound).toContain('href="sound.webmanifest"');
  expect(sound).toContain("<title>SoundFool</title>");
  expect((await file("sound/sound.js")).headers.get("content-type")).toContain("javascript");
  expect((await file("sound/sound.svg")).headers.get("content-type")).toBe("image/svg+xml");
  expect(await (await file("sound/sound.webmanifest")).json()).toMatchObject({ name: "SoundFool", start_url: "./" });
  expect((await file("sound.wasm")).headers.get("content-type")).toBe("application/wasm");

  const film = await pageOf("film/");
  expect(film).toContain('src="film.js"');
  expect(film).toContain("<title>FilmFool</title>");
  expect((await file("film.wasm")).headers.get("content-type")).toBe("application/wasm");

  const fig = await pageOf("fig/");
  expect(fig).toContain('src="fig.js"');
  expect(fig).toContain("<title>FigFool</title>");
  expect((await file("fig.wasm")).headers.get("content-type")).toBe("application/wasm");

  const texture = await pageOf("texture/");
  expect(texture).toContain('src="texture.js"');
  expect(texture).toContain("<title>TextureFool</title>");
  expect((await file("texture.wasm")).headers.get("content-type")).toBe("application/wasm");
});

test("OpenMint docs are at /docs, with a section for each product", async () => {
  const docs = await fetch(server.url + "docs/");
  expect(docs.status).toBe(200);
  const html = await docs.text();
  expect(html).toContain("WebStudio");
  expect(html).toContain("PhotoFool");
  expect(html).toContain("VectorFool");
  expect(html).toContain("SoundFool");
  expect(html).toContain("FilmFool");
  expect(html).toContain("FigFool");
  expect(html).toContain("TextureFool");
  expect((await fetch(server.url + "docs")).status).toBe(200);
  expect(await (await fetch(server.url + "docs/photofool/")).text()).toContain("PhotoFool");
  expect(await (await fetch(server.url + "docs/vectorfool/")).text()).toContain("VectorFool");
  expect(await (await fetch(server.url + "docs/soundfool/")).text()).toContain("SoundFool");
  expect(await (await fetch(server.url + "docs/filmfool/")).text()).toContain("FilmFool");
  expect(await (await fetch(server.url + "docs/figfool/")).text()).toContain("FigFool");
  expect(await (await fetch(server.url + "docs/texturefool/")).text()).toContain("TextureFool");
  expect(await (await fetch(server.url + "docs/process/")).text()).toMatch(/process/i);
});

test("PhotoFool becomes ready even when recovery storage does not answer", async () => {
  const added = await page.send("Page.addScriptToEvaluateOnNewDocument", {
    source: `indexedDB.open = () => ({ set onsuccess(_f) {}, set onerror(_f) {}, set onupgradeneeded(_f) {}, set onblocked(_f) {} });`,
  });
  try {
    await page.send("Page.navigate", { url: server.url + "layers/" });
    await page.wait("PhotoFool ready", () => document.documentElement.dataset.ready === "true" && !!document.querySelector("#tools button"));
    expect(await page.run(() => document.title)).toBe("PhotoFool");
  } finally {
    await page.send("Page.removeScriptToEvaluateOnNewDocument", { identifier: added.identifier });
    await page.open(server.url + "layers/");
  }
});

const tools = () => page.run(() => [...document.querySelectorAll("#tools button[aria-pressed]")].map((b) => b.getAttribute("aria-label")));
const menus = () => page.run(() => [...document.querySelectorAll("[role=menubar] > .menu > button span")].map((s) => s.textContent));
const panels = () => page.run(() => [...document.querySelectorAll("#panels > .panel")].map((p) => p.id));

test("PhotoFool keeps picture tools, and VectorFool keeps drawing tools", async () => {
  await page.open(server.url + "layers/");
  await page.wait("PhotoFool", () => document.title === "PhotoFool" && !!document.querySelector("#tools button"));
  expect(await tools()).toContain("Paint");
  expect(await tools()).toContain("Crop");
  expect(await tools()).toContain("Text");
  expect(await tools()).not.toContain("Draw path");
  expect(await tools()).not.toContain("Draw box");
  expect(await tools()).not.toContain("Pen");
  expect(await tools()).not.toContain("Selection");
  expect(await menus()).toEqual(["File", "Edit", "Image", "Layer", "Select", "Filter", "View", "Window", "Help"]);
  expect(await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id))).not.toContain("tool-pen");
  expect(await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id))).not.toContain("shape-join");

  await page.open(server.url + "paths/");
  await page.wait("VectorFool", () => document.title === "VectorFool" && !!document.querySelector("#tools button"));
  expect(await tools()).toEqual(["Selection", "Direct Selection", "Pen", "Rectangle", "Ellipse", "Polygon", "Star", "Line", "Type", "Hand"]);
  expect(await tools()).not.toContain("Paint");
  expect(await tools()).not.toContain("Crop");
  expect(await menus()).toEqual(["File", "Edit", "Object", "View", "Help"]);
  expect(await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id))).not.toContain("tool-brush");
  expect(await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id))).toContain("shape-join");
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.panels.brush = true;
    app.panels.histogram = true;
  });
  expect(await panels()).not.toContain("brush");
  expect(await panels()).not.toContain("histogram");
});

test("each product keeps its own recovery copies and shortcuts", async () => {
  await page.open(server.url + "layers/");
  await page.wait("PhotoFool", () => document.documentElement.dataset.ready === "true");
  await page.run(async () => {
    const { app, recovery } = (globalThis as any).webstudio;
    app.run("document.create", { width: 32, height: 24, background: [255, 255, 255], name: "Photo copy" });
    app.run("layer.add");
    localStorage.setItem("photofool:shortcuts", JSON.stringify({ "tool-brush": "E" }));
    const copies = async () => {
      const db = await new Promise<IDBDatabase>((ok, no) => {
        const open = indexedDB.open("photofool-recovery", 1);
        open.onsuccess = () => ok(open.result);
        open.onerror = () => no(open.error);
      });
      const all = await new Promise<unknown[]>((ok, no) => {
        const get = db.transaction("copies").objectStore("copies").getAll();
        get.onsuccess = () => ok(get.result);
        get.onerror = () => no(get.error);
      });
      db.close();
      return all.length;
    };
    for (let i = 0; i < 40 && !(await copies()); i++) {
      await recovery.store();
      await new Promise((ok) => setTimeout(ok, 50));
    }
    if (!(await copies())) throw new Error("PhotoFool did not keep a recovery copy");
  });

  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "paths/");
  await page.wait("VectorFool", () => document.documentElement.dataset.ready === "true");
  const until = Date.now() + 3500;
  while (Date.now() < until) {
    expect(await page.run(() => document.body.textContent)).not.toContain("Recover unsaved work?");
    await Bun.sleep(50);
  }
  expect(await page.run(() => localStorage.getItem("vectorfool:shortcuts"))).toBeNull();
  expect(await page.run(() => (globalThis as any).webstudio.app.shortcuts.changed)).toEqual({});

  await chrome.kill(page);
  await setPage(await chrome.page());
  await page.open(server.url + "layers/");
  await page.wait("PhotoFool recover", () => !!document.querySelector("dialog")?.textContent?.includes("Recover unsaved work?"));
  expect(await page.run(() => document.querySelector("dialog")!.textContent)).toContain("Photo copy");
  await page.run(() => document.querySelector<HTMLElement>("dialog [type=submit]")!.click());
});

test("PhotoFool opens pictures, VectorFool opens SVG, and a WebStudio file still moves between them", async () => {
  await page.open(server.url + "layers/");
  await page.wait("PhotoFool", () => document.documentElement.dataset.ready === "true");
  const accept = () => page.run(async () => {
    let seen = "";
    const open = (window as any).showOpenFilePicker;
    (window as any).showOpenFilePicker = async (options: { types?: { description: string }[] }) => {
      seen = (options.types ?? []).map((t) => t.description).join(" ");
      throw new DOMException("The user aborted a request.", "AbortError");
    };
    try { await (globalThis as any).webstudio.actions.find((a: any) => a.id === "open").run(); }
    finally { (window as any).showOpenFilePicker = open; }
    return seen;
  });
  expect(await accept()).toContain(".png");
  expect(await accept()).not.toContain(".svg");

  await page.open(server.url + "paths/");
  await page.wait("VectorFool", () => document.documentElement.dataset.ready === "true");
  expect(await accept()).toContain(".svg");

  const moved = await page.run(async () => {
    const { app } = (globalThis as any).webstudio;
    app.run("document.create", { width: 40, height: 30, background: [255, 255, 255], name: "Shared" });
    app.run("layer.add_shape", { x: 4, y: 4, shape: { kind: "rectangle", width: 12, height: 10, fill: [10, 20, 30] } });
    const file = app.engine.save();
    return [...file];
  });
  await page.open(server.url + "layers/");
  await page.wait("PhotoFool again", () => document.documentElement.dataset.ready === "true");
  const opened = await page.run(async (bytes) => {
    const { app } = (globalThis as any).webstudio;
    await app.openFiles([new File([new Uint8Array(bytes)], "shared.webstudio")], "document");
    const doc = app.engine.state().active;
    return { width: doc.width, shapes: doc.layers.filter((l: any) => l.shape).length };
  }, moved);
  expect(opened).toEqual({ width: 40, shapes: 1 });
});

test("PhotoFool still creates a document and paints", async () => {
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
