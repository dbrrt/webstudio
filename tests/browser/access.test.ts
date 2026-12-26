/** Checks from WCAG 2.2 AA that a program can make. What needs a person is listed in accessibility.md. */
import { expect, test } from "bun:test";
import { active, command, fresh, notices, page, tool, useBrowser } from "./helpers.ts";

useBrowser();

/** Problems with the controls and text now on the page. */
const audit = () => page.run(() => {
  const out: string[] = [];
  const shown = (e: Element) => (e as HTMLElement).checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getBoundingClientRect().width > 0;
  const name = (e: Element) => `${e.tagName.toLowerCase()} "${(e.getAttribute("aria-label") ?? e.textContent ?? "").trim().slice(0, 40)}"`;
  const rgb = (s: string) => (s.match(/[\d.]+/g) ?? []).map(Number);
  const light = (c: number[]) => {
    const [r, g, b] = c.map((v) => (v / 255 <= 0.04045 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4)) as [number, number, number];
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  };
  const ratio = (a: number[], b: number[]) => {
    const [x, y] = [light(a), light(b)];
    return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
  };
  const behind = (e: Element | null): number[] => {
    for (; e; e = e.parentElement) {
      const c = rgb(getComputedStyle(e).backgroundColor);
      if (c.length && (c[3] ?? 1) > 0.99) return c.slice(0, 3);
    }
    return [0, 0, 0];
  };
  const controls = [...document.querySelectorAll<HTMLElement>("button, select, input, textarea, [tabindex]")].filter(shown);
  for (const e of controls) {
    // 2.5.8 Target Size. A label is part of its field's target.
    const r = (e.closest("label") ?? e).getBoundingClientRect();
    if (r.height < 23.99 || r.width < 23.99) out.push(`${name(e)} is ${r.width.toFixed(0)} × ${r.height.toFixed(0)} px`);
    // 1.4.11 Non-text Contrast, for fields that only their edge or filling shows.
    if (e.matches("select, textarea, input[type=text], input[type=number], input[type=color]")) {
      const s = getComputedStyle(e);
      const best = Math.max(ratio(rgb(s.borderTopColor), behind(e.parentElement)), ratio(behind(e), behind(e.parentElement)));
      if (best < 3) out.push(`${name(e)} has an edge with contrast ${best.toFixed(2)}`);
    }
  }
  // 1.4.3 Contrast (Minimum). Disabled controls are exempt.
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let n = walk.nextNode(); n; n = walk.nextNode()) {
    const e = n.parentElement!;
    if (!n.textContent!.trim() || !shown(e) || e.closest(":disabled, script, style, option")) continue;
    const c = ratio(rgb(getComputedStyle(e).color).slice(0, 3), behind(e));
    if (c < 4.5) out.push(`text "${n.textContent!.trim().slice(0, 30)}" has contrast ${c.toFixed(2)}`);
  }
  // Ids are unique, and references to them resolve.
  const ids = [...document.querySelectorAll("[id]")].map((e) => e.id);
  for (const id of new Set(ids)) if (ids.filter((x) => x === id).length > 1) out.push(`id ${id} is used twice`);
  for (const e of document.querySelectorAll("[aria-controls]")) if (!document.getElementById(e.getAttribute("aria-controls")!)) out.push(`${name(e)} controls nothing`);
  return [...new Set(out)];
});

/** Focusable things without an accessible name, as the browser computes it. */
async function unnamed(): Promise<string[]> {
  const { nodes } = await page.send("Accessibility.getFullAXTree");
  return nodes.filter((n: any) => !n.ignored && n.role?.value !== "RootWebArea" && n.role?.value !== "dialog" &&
    n.properties?.some((p: any) => p.name === "focusable" && p.value.value) && !n.name?.value).map((n: any) => n.role.value);
}

const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);

async function clean(what: string): Promise<void> {
  expect({ what, problems: await audit(), unnamed: await unnamed() }).toEqual({ what, problems: [], unnamed: [] });
}

test("the start page and the editor pass the audit with every tool", async () => {
  await clean("start");
  await fresh(300, 200);
  await command("mask.add", { id: 1 });
  const labels = await page.run(() => [...document.querySelectorAll("#tools > button[aria-pressed]")].map((b) => b.getAttribute("aria-label")!));
  for (const t of labels) {
    await tool(t);
    await clean(t);
  }
});

test("dialogs, menus and every adjustment pass the audit", async () => {
  await fresh(300, 200);
  for (const id of ["find", "new", "export", "image-size", "transform"]) {
    await page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
    await page.wait("a dialog", () => document.querySelector("dialog[open]"));
    await clean(id);
    await page.key("Escape");
    await page.wait("the dialog to close", () => !document.querySelector("dialog"));
  }
  for (const i of await page.run(() => [...document.querySelectorAll("#menus > .menu")].map((_, n) => n))) {
    await page.run((n) => document.querySelectorAll<HTMLElement>("#menus > .menu > button")[n]!.click(), i);
    await clean(`menu ${i}`);
    await page.key("Escape");
  }
  for (const id of await page.run(() => (globalThis as any).webstudio.actions.map((a: any) => a.id).filter((x: string) => x.startsWith("add-")) as string[])) {
    await page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
    await clean(id);
  }
});

test("the tool strip is one stop, and arrow keys move inside it", async () => {
  await fresh(300, 200);
  await tool("Move");
  expect(await page.run(() => document.querySelectorAll('#tools > button[aria-pressed]:not([tabindex="-1"])').length)).toBe(1);
  await page.run(() => document.querySelector<HTMLElement>('#tools [aria-label="Move"]')!.focus());
  await page.key("ArrowDown");
  const focused = () => page.run(() => document.activeElement?.getAttribute("aria-label"));
  expect(await focused()).toBe("Transform");
  await page.key("ArrowUp");
  await page.key("ArrowUp");
  expect(await focused()).not.toBe("Move");
});

test("errors stay until they are dismissed", async () => {
  await fresh(300, 200);
  await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.noticeTime = 50;
    app.notice("Passing", "info");
    app.notice("Staying", "error");
  });
  await page.wait("the first to go", () => !document.querySelector("#notices")!.textContent!.includes("Passing"));
  await Bun.sleep(150);
  expect(await notices()).toContain("Staying");
});

test("areas can be selected and cropped without dragging", async () => {
  await fresh(300, 200);
  const act = (id: string) => page.run((i) => void (globalThis as any).webstudio.actions.find((a: any) => a.id === i).run(), id);
  await act("select-exact");
  await page.wait("the form", () => document.querySelector("dialog[open]"));
  await page.run(() => {
    const set = (label: string, v: string) => {
      const l = [...document.querySelectorAll("dialog label")].find((x) => x.textContent!.includes(label))!;
      const f = l.querySelector("input")!;
      f.value = v;
      f.dispatchEvent(new Event("input", { bubbles: true }));
    };
    set("Left", "10");
    set("Top", "20");
    set("Width", "50");
    set("Height", "40");
    document.querySelector<HTMLElement>("dialog [type=submit]")!.click();
  });
  await page.wait("the selection", () => (globalThis as any).webstudio.app.doc.selection);
  await act("crop-selection");
  const d = await active();
  expect([d.width, d.height, d.selection]).toEqual([50, 40, false]);
});

test("the panels of text, shapes and layer styles pass the audit", async () => {
  await fresh(300, 200);
  await page.run(() => (globalThis as any).webstudio.app.loadFonts());
  const color = [9, 9, 9];
  await command("layer.add_text", { text: { text: "Hi", font: "Liberation Sans" } });
  await clean("text");
  for (const kind of ["rectangle", "line"]) {
    await command("layer.add_shape", { shape: { kind, width: 50, height: 40, stroke: color } });
    await clean(kind);
  }
  await command("layer.set_style", { id: 2, style: { shadow: { distance: 5 }, glow: { size: 5 }, stroke: { width: 2 }, overlay: { opacity: 1 } } });
  await command("layer.activate", { id: 2 });
  await clean("styles");
});

test("the light appearance passes the audit, and changes at once", async () => {
  const look = (l: string) => page.run((v) => (globalThis as any).webstudio.app.setLook(v), l);
  const panel = () => page.run(() => getComputedStyle(document.getElementById("top")!).backgroundColor + getComputedStyle(document.body).backgroundColor);
  await fresh(300, 200);
  await look("dark");
  const dark = await panel();
  await look("light");
  await page.wait("the light colors", () => document.documentElement.dataset.look === "light");
  expect(await panel()).not.toBe(dark);
  await command("layer.add_text", { text: { text: "Hi", font: "Liberation Sans" } });
  await command("mask.add", { id: 2 });
  await command("layer.set_style", { id: 2, style: { shadow: { distance: 5 }, stroke: { width: 2 } } });
  await page.run(() => Object.assign((globalThis as any).webstudio.app.panels, { navigator: true, info: true, history: true, swatches: true, brush: true, histogram: true }));
  for (const t of ["Paint", "Text", "Measure", "Transform", "Fill"]) {
    await tool(t);
    await clean(`light ${t}`);
  }
  for (const id of ["shortcuts", "new", "export", "find"]) {
    await act(id);
    await page.wait("the dialog", () => document.querySelector("dialog"));
    await clean(`light ${id}`);
    await page.run(() => document.querySelector<HTMLDialogElement>("dialog")!.close());
    await page.wait("the end of the dialog", () => !document.querySelector("dialog"));
  }
  await page.run(() => (globalThis as any).webstudio.app.notice("Something went wrong.", "error"));
  await clean("light notice");
  // The graphics card draws the area around the picture in the same color.
  const around = await page.run(() => {
    const { app } = (globalThis as any).webstudio;
    app.notices = [];
    const c = app.renderer.canvas, gl = c.getContext("webgl2"), px = new Uint8Array(4);
    app.renderer.draw(app.doc, app.view, [0xc9, 0xcc, 0xd0].map((v) => v / 255), app.dpr, 0);
    gl.readPixels(2, 2, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
    return [[...px].slice(0, 3), getComputedStyle(document.querySelector("main")!).backgroundColor];
  });
  expect(around).toEqual([[0xc9, 0xcc, 0xd0], "rgb(201, 204, 208)"]);
  // Without a choice, the system decides.
  await look("system");
  for (const value of ["light", "dark"]) {
    await page.send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value }] });
    await page.wait(value, value === "light" ? () => document.documentElement.dataset.look === "light" : () => document.documentElement.dataset.look === "dark");
  }
  await page.run(() => Object.assign((globalThis as any).webstudio.app.panels, { navigator: false, info: false, history: false, swatches: false, brush: false, histogram: false }));
});

test("the panels for colors, history and the view pass the audit", async () => {
  await fresh(300, 200);
  await page.run(() => Object.assign((globalThis as any).webstudio.app.panels, { navigator: true, info: true, history: true, swatches: true }));
  for (const by of ["rgb", "hsl", "wheel"]) {
    await page.run((b) => (globalThis as any).webstudio.app.setColorBy(b), by);
    await clean(by);
  }
  await page.run(() => { const { app } = (globalThis as any).webstudio; app.setColorBy("rgb"); Object.assign(app.panels, { navigator: false, info: false, history: false, swatches: false }); });
});

test("shortcuts that only type a character can be turned off", async () => {
  await fresh(300, 200);
  await tool("Pan");
  const press = async () => {
    await page.key("b");
    return page.run(() => (globalThis as any).webstudio.app.tool as string);
  };
  const toggle = () => page.run(() => void (globalThis as any).webstudio.actions.find((a: any) => a.id === "typed-keys").run());
  await toggle();
  expect(await press()).toBe("hand");
  await toggle();
  expect(await press()).toBe("brush");
});
