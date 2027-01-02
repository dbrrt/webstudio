/** Pointer input on the canvas. */
import { sliceName } from "./actions.ts";
import { DEFAULT_FONT, type App, type ToolName } from "./app.svelte.ts";
import type { Area, Effect, Shape } from "./engine.ts";
import { clampCrop } from "./crop.ts";
import type { Hold } from "./aids.svelte.ts";
import { straight } from "./aids.ts";
import type { Box } from "./handles.ts";
import type { Icon } from "./icons.ts";
import { tr } from "./i18n.ts";

/** In the order of the tool strip; a new group starts at each `apart`. */
export const TOOLS: { name: ToolName; label: string; key?: string; icon: Icon; apart?: true }[] = [
  { name: "move", label: tr("Move"), key: "v", icon: "move" },
  { name: "transform", label: tr("Transform"), icon: "transform" },
  { name: "rectangle", label: tr("Box"), key: "m", icon: "rectangle", apart: true },
  { name: "ellipse", label: tr("Oval"), key: "o", icon: "ellipse" },
  { name: "lasso", label: tr("Lasso"), key: "l", icon: "lasso" },
  { name: "polygon", label: tr("Polygon"), icon: "polygon" },
  { name: "magnetic", label: tr("Magnetic"), icon: "magnetic" },
  { name: "quick", label: tr("Quick select"), icon: "quick" },
  { name: "similar", label: tr("Similar"), key: "w", icon: "similar" },
  { name: "crop", label: tr("Crop"), key: "c", icon: "crop", apart: true },
  { name: "picker", label: tr("Pick"), key: "i", icon: "picker" },
  { name: "measure", label: tr("Measure"), icon: "measure" },
  { name: "slice", label: tr("Slice"), icon: "slice" },
  { name: "brush", label: tr("Paint"), key: "b", icon: "brush", apart: true },
  { name: "pencil", label: tr("Pencil"), key: "f", icon: "pencil" },
  { name: "eraser", label: tr("Erase"), key: "e", icon: "eraser" },
  { name: "fill", label: tr("Fill"), key: "g", icon: "fill" },
  { name: "gradient", label: tr("Gradient"), key: "a", icon: "gradient" },
  { name: "clone", label: tr("Clone"), key: "s", icon: "clone", apart: true },
  { name: "heal", label: tr("Heal"), key: "j", icon: "heal" },
  { name: "dodge", label: tr("Lighten"), key: "k", icon: "dodge" },
  { name: "burn", label: tr("Darken"), key: "q", icon: "burn" },
  { name: "blur", label: tr("Blur"), key: "r", icon: "blur" },
  { name: "sharpen", label: tr("Sharpen"), key: "p", icon: "sharpen" },
  { name: "smudge", label: tr("Smudge"), icon: "smudge" },
  { name: "recolor", label: tr("Replace color"), icon: "recolor" },
  { name: "history", label: tr("Bring back"), icon: "history" },
  { name: "pattern", label: tr("Paint pattern"), icon: "pattern" },
  { name: "wipe", label: tr("Erase color"), icon: "wipe" },
  { name: "text", label: tr("Text"), key: "t", icon: "text", apart: true },
  { name: "hand", label: tr("Pan"), key: "h", icon: "hand", apart: true },
  { name: "turn", label: tr("Turn view"), icon: "turn" },
];

/** Paths keeps the vector tools, with object selection apart from point selection. */
export const PATH_TOOLS: typeof TOOLS = [
  { name: "select", label: tr("Selection"), key: "v", icon: "move" },
  { name: "direct", label: tr("Direct Selection"), key: "a", icon: "pen" },
  { name: "pen", label: tr("Pen"), key: "p", icon: "pen", apart: true },
  { name: "box", label: tr("Rectangle"), key: "u", icon: "box" },
  { name: "oval", label: tr("Ellipse"), key: "y", icon: "oval" },
  { name: "sided", label: tr("Polygon"), icon: "sided" },
  { name: "star", label: tr("Star"), icon: "star" },
  { name: "line", label: tr("Line"), key: "n", icon: "line" },
  { name: "text", label: tr("Type"), key: "t", icon: "text" },
  { name: "hand", label: tr("Hand"), key: "h", icon: "hand", apart: true },
];

export const toolsOf = (app: App) => (app.kind === "paths" ? PATH_TOOLS : TOOLS);

/** Tools that work along a stroke, and what each stroke does. */
export const STROKES: Partial<Record<ToolName, Effect>> = {
  brush: "paint", pencil: "paint", eraser: "paint", clone: "clone", heal: "heal", dodge: "dodge", burn: "burn", blur: "blur", sharpen: "sharpen",
  smudge: "smudge", recolor: "recolor", history: "history", pattern: "pattern", wipe: "remove",
};
/** Smudging keeps every pixel under the brush in memory, so the engine limits its size. */
const MAX_SMUDGE = 500;
const SHAPES = { box: "rectangle", oval: "ellipse", line: "line", sided: "polygon", star: "star", arrow: "arrow" } as const;
const isShape = (tool: ToolName): tool is keyof typeof SHAPES => tool in SHAPES;
/** These run from one corner to the opposite one, and have the color of a line. */
const lineLike = (kind: Shape["kind"]) => kind === "line" || kind === "arrow";

/** The settings of a new shape with the current colors and options. */
export function newShape(app: App, kind: Shape["kind"], width: number, height: number): Shape {
  const { color, back, filled, outlined, outline, radius, sides } = app.options;
  const line = lineLike(kind);
  return { kind, width, height, radius: kind === "rectangle" ? radius : 0, fill: line || !filled ? null : color, stroke: line ? color : outlined ? back : null, stroke_width: outline, sides };
}

/** With a width, lines wrap in a box. */
export async function addText(app: App, x: number, y: number, width = 0): Promise<void> {
  await app.loadFonts();
  const { color, textSize: size } = app.options;
  if (!app.doc || !app.run("layer.add_text", { x, y, text: { text: tr("Text"), font: DEFAULT_FONT, size, color, width } })) return;
  app.panels.properties = true;
  app.editText++;
}

type Point = { x: number; y: number };
/** An outline that grows with each click. */
interface Path {
  tool: ToolName;
  doc: number;
  combine: string;
  points: Point[];
  /** How many points there were after each click. */
  clicks: number[];
}
/** How close to the first point a click closes the outline, in pixels of the page. */
const CLOSE = 8;
/** How far a magnetic outline moves to an edge, in pixels of the page. */
const SNAP = 10;
/** How long a finger waits for a second one, in milliseconds, unless it moves this far, in pixels of the page. */
const FINGERS = 90;
const STILL = 6;
type Drag = { move(e: PointerEvent): void; end(e: PointerEvent): void; cancel(): void };

/** The CSS cursor to show over the canvas for the active tool and pointer state. */
export function toolCursor(
  tool: ToolName,
  { doc, inside, dragging, overSelection = false, overSlice = false }: { doc: boolean; inside: boolean; dragging: boolean; overSelection?: boolean; overSlice?: boolean },
): string {
  if (!doc) return "";
  if (tool === "hand" || tool === "turn") return dragging ? "grabbing" : "grab";
  if (!inside && !dragging) return "";
  if (tool === "select" || tool === "direct") return dragging ? "move" : "";
  if (tool === "move" || tool === "transform" || overSelection || overSlice) return "move";
  if (tool === "text") return "text";
  return "crosshair";
}

/** Goes around an area. */
const corners = (b: Area): Point[] => [{ x: b.x, y: b.y }, { x: b.x + b.width, y: b.y }, { x: b.x + b.width, y: b.y + b.height }, { x: b.x, y: b.y + b.height }];

export class Tools {
  #drag: Drag | null = null;
  /** The newest event of the pointer that drags. */
  #newest: PointerEvent | null = null;
  #space = false;
  #serial = 0;
  /** The newest event of every finger on the canvas. */
  #fingers = new Map<number, PointerEvent>();
  /** A finger that went down a moment ago. */
  #pressed: { e: PointerEvent; timer: number } | null = null;
  #pinch: (() => void) | null = null;
  /** Where the last stroke ended, for a straight line from there. */
  #path: Path | null = null;
  #ended: { doc: number; x: number; y: number } | null = null;

  constructor(readonly app: App, readonly canvas: HTMLCanvasElement, readonly overlay: SVGSVGElement) {
    canvas.addEventListener("pointerdown", (e) => {
      if (e.pointerType !== "touch") return this.#down(e);
      this.#fingers.set(e.pointerId, e);
      if (this.#fingers.size === 1) {
        // Another finger can follow, which turns this into a pinch that must not leave a mark.
        const timer = window.setTimeout(() => this.#press(), FINGERS);
        this.#pressed = { e, timer };
      } else if (this.#fingers.size === 2) {
        clearTimeout(this.#pressed?.timer);
        this.#pressed = null;
        this.cancel();
        this.#pinch = this.#zoom();
      }
    });
    canvas.addEventListener("pointermove", (e) => {
      if (this.#fingers.has(e.pointerId)) {
        this.#fingers.set(e.pointerId, e);
        if (this.#pinch) return this.#pinch();
        const { e: from } = this.#pressed ?? {};
        if (from && Math.hypot(e.clientX - from.clientX, e.clientY - from.clientY) < STILL) return;
        this.#press();
      }
      const p = this.#at(e);
      app.pointer = [p.x, p.y];
      this.#cursor(e);
      if (this.#drag) this.#newest = e;
      this.#drag?.move(e);
    });
    const lift = (e: PointerEvent) => {
      this.#fingers.delete(e.pointerId);
      // The finger that stays does nothing, until all are up.
      if (!this.#fingers.size) this.#pinch = null;
    };
    canvas.addEventListener("pointerup", (e) => {
      this.#press();
      lift(e);
      const d = this.#drag;
      this.#drag = null;
      d?.end(e);
      app.aids.lines = [];
      this.syncCursor();
    });
    // The canvas can lose the pointer. Its drag then ends where the canvas last saw it, instead of never.
    for (const type of ["pointerup", "pointercancel"] as const) window.addEventListener(type, (e) => {
      if (e.target === canvas || !this.#newest || e.pointerId !== this.#newest.pointerId) return;
      lift(e);
      const d = this.#drag;
      if (type === "pointercancel") return this.cancel();
      this.#drag = null;
      d?.end(this.#newest);
      if (d) app.aids.lines = [];
      this.syncCursor();
    });
    canvas.addEventListener("dblclick", () => this.#close());
    // Before other shortcuts, because these keys mean something else without an outline.
    window.addEventListener("keydown", (e) => {
      if (app.dialog || !this.#live() || !["Enter", "Backspace"].includes(e.key) || e.target !== canvas) return;
      e.preventDefault();
      e.stopImmediatePropagation();
      if (e.key === "Enter") return this.#close();
      const path = this.#path!;
      path.clicks.pop();
      path.points.length = path.clicks.at(-1) ?? 0;
      if (path.points.length) this.#preview(path.points);
      else this.cancel();
    }, true);
    canvas.addEventListener("pointercancel", (e) => {
      clearTimeout(this.#pressed?.timer);
      this.#pressed = null;
      lift(e);
      this.cancel();
    });
    canvas.addEventListener("pointerleave", () => {
      app.pointer = null;
      if (!this.#drag) this.overlay.replaceChildren();
      this.syncCursor();
    });
    canvas.addEventListener("wheel", (e) => this.#wheel(e), { passive: false });
    window.addEventListener("keydown", (e) => {
      // An open form has its own use for this key.
      if (e.key === "Escape" && !this.#drag && !app.dialog && app.engine.changing) app.cancelChange();
      if (e.key === "Escape") this.cancel();
      if (e.key === " " && document.activeElement === canvas) {
        this.#space = true;
        this.syncCursor();
        e.preventDefault();
      }
    });
    window.addEventListener("keyup", (e) => {
      if (e.key !== " ") return;
      this.#space = false;
      this.syncCursor();
    });
    window.addEventListener("blur", () => {
      if (!this.#space) return;
      this.#space = false;
      this.syncCursor();
    });
  }

  /** Lets the tool act where a finger went down. */
  #press(): void {
    const p = this.#pressed;
    if (!p) return;
    clearTimeout(p.timer);
    this.#pressed = null;
    this.#down(p.e);
  }

  /** Two fingers keep the points of the picture under them, as far as zooming and moving can. */
  #zoom(): () => void {
    const { app } = this;
    const now = () => {
      const [a, b] = [...this.#fingers.values()] as [PointerEvent, PointerEvent];
      return { clientX: (a.clientX + b.clientX) / 2, clientY: (a.clientY + b.clientY) / 2, apart: Math.max(1, Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY)) };
    };
    const from = now();
    const at = app.point(from);
    const { scale } = app.view;
    return () => {
      if (this.#fingers.size < 2 || !app.doc) return;
      const to = now();
      app.hold(at, to, (scale * to.apart) / from.apart);
    };
  }

  get dragging(): boolean {
    return this.#drag !== null;
  }

  cancel(): void {
    const d = this.#drag;
    this.#drag = null;
    this.#path = null;
    d?.cancel();
    this.app.aids.lines = [];
    this.overlay.replaceChildren();
    this.syncCursor();
  }

  /** Updates the canvas cursor for the active tool and whether the pointer is over the image. */
  syncCursor(): void {
    const { app, canvas } = this;
    const doc = app.doc;
    const p = app.pointer;
    const inside = !!doc && !!p && p[0] >= 0 && p[1] >= 0 && p[0] < doc.width && p[1] < doc.height;
    const tool = this.#space ? "hand" : app.tool;
    const overSelection = inside && !this.#drag && (tool === "rectangle" || tool === "ellipse" || tool === "lasso")
      && app.options.combine === "replace" && !!doc.selection && app.engine.selected(Math.floor(p[0]), Math.floor(p[1]));
    const overSlice = inside && !this.#drag && tool === "slice"
      && doc.slices.some((s) => p[0] >= s.x && p[1] >= s.y && p[0] < s.x + s.width && p[1] < s.y + s.height);
    canvas.style.cursor = toolCursor(tool, { doc: !!doc, inside, dragging: !!this.#drag, overSelection, overSlice });
  }

  #at(e: MouseEvent): { x: number; y: number } {
    const { view, dpr } = this.app;
    return { x: view.x + (e.offsetX * dpr) / view.scale, y: view.y + (e.offsetY * dpr) / view.scale };
  }

  /** The point on whole pixels, or on what it snaps to. */
  #pin(hold: Hold, e: PointerEvent): Point {
    const p = this.#at(e);
    const [x, y] = hold.point([p.x, p.y], e);
    return { x, y };
  }

  #wheel(e: WheelEvent): void {
    if (!this.app.doc) return;
    e.preventDefault();
    const { dpr } = this.app;
    const unit = e.deltaMode === 1 ? 20 : 1;
    if (e.ctrlKey || e.metaKey || !e.shiftKey && e.deltaX === 0 && Math.abs(e.deltaY) >= 50) {
      this.app.zoom(Math.exp((-e.deltaY * unit) / (e.ctrlKey && Math.abs(e.deltaY) < 50 ? 100 : 500)), e.offsetX * dpr, e.offsetY * dpr);
    } else {
      const [dx, dy] = e.shiftKey && !e.deltaX ? [e.deltaY, 0] : [e.deltaX, e.deltaY];
      this.app.pan(dx * unit, dy * unit);
    }
    const p = this.#at(e);
    this.app.pointer = [p.x, p.y];
    this.syncCursor();
  }

  #size(tool: ToolName): number {
    return tool === "smudge" ? Math.min(this.app.options.size, MAX_SMUDGE) : this.app.options.size;
  }

  /** Says what is missing when no pattern is chosen. */
  #pattern(): boolean {
    if (this.app.options.pattern) return true;
    this.app.notice(tr("Choose a pattern first. To make one, select an area and choose “Make a pattern from the selection” in the Edit menu under Brushes."));
    return false;
  }

  #cursor(e: PointerEvent): void {
    const { app } = this;
    this.syncCursor();
    if (this.#drag && !STROKES[app.tool]) return;
    const path = this.#live();
    if (path) {
      const p = this.#at(e);
      return this.#preview([...path.points, ...(app.tool === "magnetic" ? this.#trace(path.points.at(-1)!, p) : [p])]);
    }
    if (!app.doc || !(STROKES[app.tool] || app.tool === "quick")) return this.overlay.replaceChildren();
    const oval = (x: number, y: number, r: number, flat = 1) => {
      const c = document.createElementNS("http://www.w3.org/2000/svg", "ellipse");
      for (const [k, v] of Object.entries({ cx: x, cy: y, rx: r, ry: r * flat, transform: `rotate(${-app.options.angle} ${x} ${y})` })) c.setAttribute(k, String(v));
      return c;
    };
    const k = app.view.scale / app.dpr;
    const marks = [oval(e.offsetX, e.offsetY, Math.max(1, (this.#size(app.tool) / 2) * k), app.options.roundness)];
    if (app.source && (app.tool === "clone" || app.tool === "heal")) {
      // Shows where the pixels come from.
      const p = this.#at(e);
      const from = app.offset ? { x: p.x + app.offset[0], y: p.y + app.offset[1] } : app.source;
      marks.push(oval((from.x - app.view.x) * k, (from.y - app.view.y) * k, 4));
    }
    this.overlay.replaceChildren(...marks);
  }

  /** The outline in progress, unless the tool or the document changed since. */
  #live(): Path | null {
    if (this.#path && (this.#path.tool !== this.app.tool || this.#path.doc !== this.app.doc?.id)) this.#path = null;
    return this.#path;
  }

  /** Shows an open line, with a ring on its first point. */
  #preview(points: Point[]): void {
    const { view, dpr } = this.app;
    const p = points.map((q) => [((q.x - view.x) * view.scale) / dpr, ((q.y - view.y) * view.scale) / dpr] as const);
    const svg = (name: string, values: object) => {
      const el = document.createElementNS("http://www.w3.org/2000/svg", name);
      for (const [k, v] of Object.entries({ fill: "none", ...values })) el.setAttribute(k, String(v));
      return el;
    };
    this.overlay.replaceChildren(svg("polyline", { points: p.map((q) => q.join()).join(" ") }), svg("circle", { cx: p[0]![0], cy: p[0]![1], r: CLOSE / 2 }));
  }

  #trace(from: Point, to: Point): Point[] {
    const { app } = this;
    try {
      return app.engine.trace([from.x, from.y], [to.x, to.y], Math.min(50, (SNAP * app.dpr) / app.view.scale)).map(([x, y]) => ({ x, y }));
    } catch (e) {
      app.fail(e);
      return [to];
    }
  }

  #click(e: PointerEvent, tool: ToolName): void {
    const { app } = this;
    const p = this.#at(e);
    const path = this.#live();
    if (!path) {
      const first = tool === "magnetic" ? this.#trace(p, p).at(-1)! : p;
      this.#path = { tool, doc: app.doc!.id, combine: this.#combine(e), points: [first], clicks: [1] };
      return this.#preview([first]);
    }
    const [first, last] = [path.points[0]!, path.points.at(-1)!];
    const near = (Math.hypot(p.x - first.x, p.y - first.y) * app.view.scale) / app.dpr <= CLOSE;
    if (near && path.points.length > 2) return this.#close();
    // The second half of a double click adds nothing.
    if (p.x === last.x && p.y === last.y) return;
    path.points.push(...(tool === "magnetic" ? this.#trace(last, p).slice(1) : [p]));
    path.clicks.push(path.points.length);
    this.#preview(path.points);
  }

  #close(): void {
    const path = this.#live();
    if (!path) return;
    const { points, combine } = path;
    if (points.length < 3) return;
    if (path.tool === "magnetic") points.push(...this.#trace(points.at(-1)!, points[0]!).slice(1, -1));
    this.cancel();
    this.app.run("select.lasso", { points, combine });
  }

  /** Moves the selection, or clears it when the pointer stays in place. */
  #shift(start: Point): Drag {
    const { app } = this;
    const key = `select-${++this.#serial}`;
    let [dx, dy] = [0, 0];
    let ok = true;
    return {
      move: (e) => {
        const p = this.#at(e);
        const [x, y] = [Math.round(p.x - start.x), Math.round(p.y - start.y)];
        if (!ok || (x === dx && y === dy)) return;
        ok = app.run("select.move", { dx: x - dx, dy: y - dy }, key);
        [dx, dy] = [x, y];
      },
      end: (e) => {
        const p = this.#at(e);
        if (!dx && !dy && Math.hypot(p.x - start.x, p.y - start.y) < 1) app.run("select.none");
      },
      cancel: () => {
        if (dx || dy) app.run("history.undo");
      },
    };
  }

  #quick(e: PointerEvent, start: Point): Drag {
    const { app } = this;
    const points = [start];
    const combine = this.#combine(e);
    return {
      move: (m) => {
        const all = m.getCoalescedEvents?.() ?? [];
        for (const c of all.length ? all : [m]) points.push(this.#at(c));
        this.#preview(points);
      },
      end: () => {
        this.overlay.replaceChildren();
        app.run("select.quick", { points: points.map((p) => [p.x, p.y]), size: app.options.size, tolerance: app.options.tolerance, combine });
      },
      cancel: () => {},
    };
  }

  #outline(points: { x: number; y: number }[], oval = false): void {
    const { view, dpr } = this.app;
    const p = points.map((q) => ({ x: ((q.x - view.x) * view.scale) / dpr, y: ((q.y - view.y) * view.scale) / dpr }));
    const shape = document.createElementNS("http://www.w3.org/2000/svg", oval ? "ellipse" : "polygon");
    if (oval) {
      const [a, b] = [p[0]!, p[2]!];
      shape.setAttribute("cx", String((a.x + b.x) / 2));
      shape.setAttribute("cy", String((a.y + b.y) / 2));
      shape.setAttribute("rx", String(Math.abs(b.x - a.x) / 2));
      shape.setAttribute("ry", String(Math.abs(b.y - a.y) / 2));
    } else shape.setAttribute("points", p.map((q) => `${q.x},${q.y}`).join(" "));
    this.overlay.replaceChildren(shape);
  }

  #down(e: PointerEvent): void {
    const { app, canvas } = this;
    if (!app.doc || this.#drag || (e.button !== 0 && e.button !== 1)) return;
    canvas.focus({ preventScroll: true });
    // A finger that is up again cannot be captured.
    if (e.pointerType !== "touch" || this.#fingers.has(e.pointerId)) canvas.setPointerCapture(e.pointerId);
    const tool = this.#space || e.button === 1 ? "hand" : app.tool;
    this.#newest = e;
    const start = this.#at(e);
    app.pointer = [start.x, start.y];
    const inside = start.x >= 0 && start.y >= 0 && start.x < app.doc.width && start.y < app.doc.height;
    const pixel = { x: Math.floor(start.x), y: Math.floor(start.y) };
    if (tool === "hand") this.#drag = this.#pan(e);
    else if (tool === "turn") this.#drag = this.#turn(e);
    else if (tool === "measure") this.#drag = this.#measure(e);
    else if (app.engine.changing) app.notice(tr("Another change is still being made. Wait for it, or cancel it."));
    else if (tool === "slice") this.#drag = this.#slice(e, start);
    else if (tool === "polygon" || tool === "magnetic") this.#click(e, tool);
    else if (tool === "direct") this.#drag = this.#direct(start);
    else if (tool === "pen") {
      const d = app.pen.down([start.x, start.y]);
      const hold = app.aids.hold();
      const at = (m: PointerEvent) => { const p = this.#pin(hold, m); return [p.x, p.y] as [number, number]; };
      this.#drag = { move: (m) => d.move(at(m)), end: d.end, cancel: d.cancel };
    } else if (tool === "quick") this.#drag = this.#quick(e, start);
    else if ((tool === "rectangle" || tool === "ellipse" || tool === "lasso") && this.#combine(e) === "replace" && app.engine.selected(pixel.x, pixel.y)) this.#drag = this.#shift(start);
    else if (tool === "transform") {
      if (!app.layer) app.notice(tr("Choose a layer first."));
    } else if (tool === "move" || tool === "select") this.#drag = this.#move(start, tool === "select");
    else if ((tool === "clone" || tool === "heal") && e.altKey) app.setSource(start.x, start.y);
    else if (STROKES[tool]) this.#drag = this.#stroke(e, tool, STROKES[tool]);
    else if (tool === "gradient") this.#drag = this.#gradient(start);
    else if (isShape(tool)) this.#drag = this.#shape(e, SHAPES[tool]);
    else if (tool === "text") {
      // The browser gives the focus to the canvas after this event, and the text field needs it.
      e.preventDefault();
      this.#drag = this.#text(e, start);
    }
    else if (tool === "picker") {
      if (inside) this.#drag = this.#pick(e);
    } else if (tool === "fill") {
      if (inside && (app.layer || app.target === "selection")) {
        const { filling, opacity, pattern } = app.options;
        const color = app.target === "selection" ? [255, 255, 255] : app.options.color;
        if (filling === "pattern" && !this.#pattern()) return;
        if (filling === "pattern" && app.target !== "pixels") return app.notice(tr("Patterns work on pixels. Turn off painting on the mask or selection first."), "error");
        const brush = { layer: app.layer?.id ?? 0, target: app.target, color, opacity, ...(filling === "pattern" ? { effect: "pattern", pattern } : { erase: filling === "erase" }) };
        void app.change("paint.bucket", { brush, ...pixel, tolerance: app.options.tolerance, contiguous: app.options.contiguous });
      }
    } else if (tool === "similar") {
      if (inside) app.run("select.similar", { ...pixel, tolerance: app.options.tolerance, contiguous: app.options.contiguous, combine: this.#combine(e) });
    } else if (tool === "lasso") this.#drag = this.#lasso(e, start);
    else if (tool === "crop") this.#drag = this.#crop(e);
    else this.#drag = this.#box(e, tool);
    this.syncCursor();
  }

  #combine(e: PointerEvent): string {
    return e.shiftKey && e.altKey ? "intersect" : e.shiftKey ? "add" : e.altKey ? "subtract" : this.app.options.combine;
  }

  #pan(e: PointerEvent): Drag {
    const { app } = this;
    const from = app.view;
    const [x, y] = [e.offsetX, e.offsetY];
    return {
      move: (m) => {
        app.view = { ...from, x: from.x - ((m.offsetX - x) * app.dpr) / from.scale, y: from.y - ((m.offsetY - y) * app.dpr) / from.scale };
      },
      end: () => {},
      cancel: () => (app.view = from),
    };
  }

  #turn(e: PointerEvent): Drag {
    const { app, canvas } = this;
    const from = app.view;
    const r = canvas.getBoundingClientRect();
    const angle = (m: PointerEvent) => (Math.atan2(m.clientY - r.y - r.height / 2, m.clientX - r.x - r.width / 2) * 180) / Math.PI;
    const start = angle(e);
    return {
      move: (m) => {
        const to = (from.angle ?? 0) + angle(m) - start;
        app.turn(m.shiftKey ? Math.round(to / 15) * 15 : Math.round(to));
      },
      end: () => {},
      cancel: () => (app.view = from),
    };
  }

  #measure(e: PointerEvent): Drag {
    const { aids } = this.app;
    const before = aids.line;
    const hold = aids.hold([]);
    const a = this.#pin(hold, e);
    const show = (m: PointerEvent) => {
      const b = this.#pin(hold, m);
      const to: [number, number] = [b.x, b.y];
      aids.line = [[a.x, a.y], m.shiftKey ? straight([a.x, a.y], to) : to];
    };
    show(e);
    return { move: show, end: () => {}, cancel: () => (aids.line = before) };
  }

  /** Draws a new slice, or moves the one under the pointer. */
  #slice(e: PointerEvent, start: Point): Drag {
    const { app } = this;
    const { slices } = app.doc!;
    const index = slices.findLastIndex((s) => start.x >= s.x && start.y >= s.y && start.x < s.x + s.width && start.y < s.y + s.height);
    const old = slices[index];
    if (old && !e.shiftKey) {
      let to = old;
      return {
        move: (m) => {
          const p = this.#at(m);
          to = { ...old, x: Math.round(old.x + p.x - start.x), y: Math.round(old.y + p.y - start.y) };
          this.#outline(corners(to));
        },
        end: () => {
          this.overlay.replaceChildren();
          if (to.x !== old.x || to.y !== old.y) app.run("slices.set", { slices: slices.with(index, to) });
        },
        cancel: () => this.overlay.replaceChildren(),
      };
    }
    const hold = app.aids.hold();
    const a = this.#pin(hold, e);
    let box = { x: 0, y: 0, width: 0, height: 0 };
    return {
      move: (m) => {
        const b = this.#pin(hold, m);
        const [x, y] = [Math.round(Math.min(a.x, b.x)), Math.round(Math.min(a.y, b.y))];
        box = { x, y, width: Math.round(Math.max(a.x, b.x)) - x, height: Math.round(Math.max(a.y, b.y)) - y };
        this.#outline(corners(box));
      },
      end: () => {
        this.overlay.replaceChildren();
        if (box.width && box.height) app.run("slices.set", { slices: [...slices, { name: sliceName(app), ...box }] });
      },
      cancel: () => this.overlay.replaceChildren(),
    };
  }

  #hit(x: number, y: number): number | null {
    const layers = this.app.doc?.layers ?? [];
    for (let i = layers.length - 1; i >= 0; i--) {
      const l = layers[i]!;
      if (!l.visible) continue;
      const box = this.app.engine.extent([l.id]);
      if (box && x >= box.x && y >= box.y && x < box.x + box.w && y < box.y + box.h) return l.id;
    }
    return null;
  }

  #direct(start: { x: number; y: number }): Drag | null {
    const { app } = this;
    const id = this.#hit(start.x, start.y);
    if (id) app.choose(id);
    const layer = app.pen.layer;
    if (!layer) return null;
    const near = [...layer.shape.outlines].flatMap((o, outline) => o.nodes.map((n, node) => {
      const p = app.pen.place([n[0], n[1]], layer);
      return { outline, node, d: Math.hypot(p[0] - start.x, p[1] - start.y) };
    })).sort((a, b) => a.d - b.d)[0];
    if (!near || (near.d * app.view.scale) / app.dpr > 8) return null;
    app.pen.spot = { outline: near.outline, node: near.node };
    const from = layer.shape.outlines;
    const n = from[near.outline]!.nodes[near.node]!;
    const key = app.pen.gesture();
    let moved = false;
    return {
      move: (e) => {
        const p = this.#at(e);
        if (!moved && Math.hypot(p.x - start.x, p.y - start.y) * app.view.scale < 2) return;
        moved = true;
        const was = app.pen.place([n[0], n[1]], layer);
        const [x, y] = app.pen.back([Math.round(was[0] + p.x - start.x), Math.round(was[1] + p.y - start.y)], layer);
        void app.pen.change({ outline: near.outline, node: near.node }, [x, y, n[2], n[3], n[4], n[5]], key, from);
      },
      end: () => {},
      cancel: () => moved && void app.pen.set(from, key),
    };
  }

  #move(start: { x: number; y: number }, pick = false): Drag | null {
    const { app } = this;
    if (pick) {
      const id = this.#hit(start.x, start.y);
      if (id) app.choose(id);
    }
    const id = app.layer?.id;
    if (!id) return null;
    const key = `move-${++this.#serial}`;
    const { moving } = app;
    const hold = app.aids.hold(moving);
    const box: Box | null = app.engine.extent(moving);
    let [dx, dy] = [0, 0];
    let ok = true;
    const to = (x: number, y: number) => {
      if (!ok || (x === dx && y === dy)) return;
      ok = app.run("layer.move", { id, dx: x - dx, dy: y - dy, ...(app.also.length ? { also: app.also } : {}) }, key);
      [dx, dy] = [x, y];
    };
    return {
      move: (e) => {
        const p = this.#at(e);
        const [x, y] = [Math.round(p.x - start.x), Math.round(p.y - start.y)];
        const [sx, sy] = box ? hold.box({ ...box, x: box.x + x, y: box.y + y }, e) : [0, 0];
        to(x + sx, y + sy);
      },
      end: () => {},
      cancel: () => {
        if (dx || dy) app.run("history.undo");
      },
    };
  }

  #pick(e: PointerEvent): Drag {
    const { app } = this;
    const pick = (m: PointerEvent) => {
      const p = this.#at(m);
      if (!app.doc || p.x < 0 || p.y < 0 || p.x >= app.doc.width || p.y >= app.doc.height) return;
      const c = app.engine.composite(Math.floor(p.x), Math.floor(p.y), 1, 1);
      if (c[3]) app.options.color = [c[0]!, c[1]!, c[2]!];
    };
    pick(e);
    return { move: pick, end: () => {}, cancel: () => {} };
  }

  #gradient(start: Point): Drag {
    const { app } = this;
    const { color, back, fade, gradient, opacity } = app.options;
    let end = start;
    return {
      move: (e) => {
        end = this.#at(e);
        this.#outline([start, end]);
      },
      end: () => {
        this.overlay.replaceChildren();
        if (!app.layer) return app.notice(tr("Choose a layer first."), "error");
        if (Math.abs(end.x - start.x) + Math.abs(end.y - start.y) < 1) return app.notice(tr("Drag from where the gradient starts to where it ends."));
        void app.change("paint.gradient", {
          brush: { layer: app.layer.id, target: app.target, color, opacity }, kind: gradient,
          from: [start.x, start.y], to: [end.x, end.y], end: fade ? color : back, end_opacity: fade ? 0 : 1,
        });
      },
      cancel: () => {},
    };
  }

  /** A click starts a line, and a drag a box. */
  #text(down: PointerEvent, start: Point): Drag {
    const hold = this.app.aids.hold([]);
    const a = this.#pin(hold, down);
    let b = a;
    return {
      move: (e) => {
        b = this.#pin(hold, e);
        this.#outline([a, { x: b.x, y: a.y }, b, { x: a.x, y: b.y }]);
      },
      end: () => {
        this.overlay.replaceChildren();
        const width = Math.abs(b.x - a.x);
        const far = (width * this.app.view.scale) / this.app.dpr > 4;
        void (far ? addText(this.app, Math.min(a.x, b.x), Math.min(a.y, b.y), width) : addText(this.app, Math.floor(start.x), Math.floor(start.y)));
      },
      cancel: () => this.overlay.replaceChildren(),
    };
  }

  #shape(down: PointerEvent, kind: Shape["kind"]): Drag {
    const { app } = this;
    const hold = app.aids.hold([]);
    const a = this.#pin(hold, down);
    let b = a;
    return {
      move: (e) => {
        const p = this.#pin(hold, e);
        let [w, h] = [p.x - a.x, p.y - a.y];
        if (e.shiftKey) {
          // Equal sides, or a line in steps of 45°.
          const most = Math.max(Math.abs(w), Math.abs(h));
          const flat = lineLike(kind) && Math.min(Math.abs(w), Math.abs(h)) < most * 0.414;
          if (!flat) [w, h] = [Math.sign(w || 1) * most, Math.sign(h || 1) * most];
          else if (Math.abs(w) > Math.abs(h)) h = 0;
          else w = 0;
        }
        b = { x: a.x + w, y: a.y + h };
        this.#outline(lineLike(kind) ? [a, b] : [a, { x: b.x, y: a.y }, b, { x: a.x, y: b.y }], kind === "ellipse");
      },
      end: () => {
        this.overlay.replaceChildren();
        const [w, h] = [b.x - a.x, b.y - a.y];
        if (lineLike(kind) ? !w && !h : !w || !h) return app.notice(tr("Drag to draw. To use numbers instead, choose “Add shape by numbers” in the Layer menu."));
        if (lineLike(kind)) app.run("layer.add_shape", { ...a, shape: newShape(app, kind, w, h) });
        else app.run("layer.add_shape", { x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), shape: newShape(app, kind, Math.abs(w), Math.abs(h)) });
      },
      cancel: () => {},
    };
  }

  #stroke(e: PointerEvent, tool: ToolName, effect: Effect): Drag | null {
    const { app } = this;
    const o = app.options;
    if (!app.layer && app.target !== "selection") {
      app.notice(tr("Choose a layer first."), "error");
      return null;
    }
    if (effect === "clone" || effect === "heal") {
      if (!app.source) {
        app.notice(tr("First hold Alt and click where to copy from."));
        return null;
      }
      const p = this.#at(e);
      app.offset ??= [Math.round(app.source.x - p.x), Math.round(app.source.y - p.y)];
    }
    if (effect === "pattern" && !this.#pattern()) return null;
    if (effect !== "paint" && app.target !== "pixels") {
      app.notice(tr("This tool works on pixels. Turn off painting on the mask or selection first."), "error");
      return null;
    }
    const doc = app.doc!;
    let last: [x: number, y: number, pressure: number] = [0, 0, 1];
    const point = (m: PointerEvent) => {
      const p = this.#at(m);
      last = [p.x, p.y, m.pointerType === "pen" ? m.pressure : 1];
      app.engine.strokePoint(...last);
    };
    let still = 0;
    const stop = (keep: boolean) => {
      clearInterval(still);
      if (keep) this.#ended = { doc: doc.id, x: last[0], y: last[1] };
      void app.endStroke(keep);
    };
    try {
      app.engine.strokeBegin({
        layer: app.layer?.id ?? 0, target: app.target, erase: tool === "eraser", effect, offset: app.offset ?? [0, 0], color: app.target === "selection" ? [255, 255, 255] : o.color, size: this.#size(tool), hardness: o.hardness, opacity: o.opacity,
        pressure_size: o.pressureSize, pressure_opacity: o.pressureOpacity, pencil: tool === "pencil",
        spacing: o.spacing, angle: o.angle, roundness: o.roundness, scatter: o.scatter, vary: o.vary, seed: Math.floor(Math.random() * 2 ** 32),
        flow: o.flow, airbrush: o.airbrush, smooth: o.smooth, tip: o.tip, mirror: o.mirror, turns: o.turns, center: [doc.width / 2, doc.height / 2],
        pattern: o.pattern, tolerance: o.tolerance, pick: effect === "remove",
        // A state that undo cannot reach any more gives way to the oldest one.
        past: (doc.states.find((s) => s.id === o.past) ?? doc.states[0])!.id,
      });
      // With Shift, a straight line joins the last stroke to this one.
      if (e.shiftKey && this.#ended?.doc === doc.id) app.engine.strokePoint(this.#ended.x, this.#ended.y, e.pointerType === "pen" ? e.pressure : 1);
      point(e);
      app.onFrame();
      if (o.airbrush) still = window.setInterval(() => {
        app.engine.strokePoint(...last);
        app.onFrame();
      }, 40);
    } catch (err) {
      void app.engine.strokeEnd(false).catch(() => {});
      app.fail(err);
      return null;
    }
    return {
      move: (m) => {
        try {
          const all = m.getCoalescedEvents?.() ?? [];
          for (const c of all.length ? all : [m]) point(c);
          app.onFrame();
        } catch (err) {
          this.#drag = null;
          stop(false);
          app.fail(err);
        }
      },
      end: () => stop(true),
      cancel: () => stop(false),
    };
  }

  #lasso(e: PointerEvent, start: { x: number; y: number }): Drag {
    const points = [start];
    const combine = this.#combine(e);
    return {
      move: (m) => {
        const all = m.getCoalescedEvents?.() ?? [];
        for (const c of all.length ? all : [m]) points.push(this.#at(c));
        this.#outline(points);
      },
      end: () => {
        this.overlay.replaceChildren();
        if (points.length >= 3) this.app.run("select.lasso", { points, combine });
        else if (this.app.doc?.selection && combine === "replace") this.app.run("select.none");
      },
      cancel: () => {},
    };
  }

  #crop(e: PointerEvent): Drag {
    const { app } = this;
    const doc = app.doc!;
    const before = app.crop;
    const hold = app.aids.hold([]);
    const a = this.#pin(hold, e);
    let b = a;
    const set = () => {
      app.crop = clampCrop({ x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), width: Math.abs(b.x - a.x), height: Math.abs(b.y - a.y) }, doc.width, doc.height);
    };
    return {
      move: (m) => {
        const p = this.#pin(hold, m);
        if (m.shiftKey) {
          const [w, h] = [p.x - a.x, p.y - a.y];
          const side = Math.max(Math.abs(w), Math.abs(h));
          b = { x: a.x + Math.sign(w || 1) * side, y: a.y + Math.sign(h || 1) * side };
        } else b = p;
        set();
      },
      end: () => set(),
      cancel: () => (app.crop = before),
    };
  }

  #box(e: PointerEvent, tool: ToolName): Drag {
    const { app } = this;
    const combine = this.#combine(e);
    const hold = app.aids.hold([]);
    const a = this.#pin(hold, e);
    let b = a;
    return {
      move: (m) => {
        b = this.#pin(hold, m);
        this.#outline([a, { x: b.x, y: a.y }, b, { x: a.x, y: b.y }], tool === "ellipse");
      },
      end: () => {
        this.overlay.replaceChildren();
        const d = app.doc!;
        const box = { x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), width: Math.abs(b.x - a.x), height: Math.abs(b.y - a.y) };
        const empty = !box.width || !box.height;
        if (!empty) app.run(`select.${tool}`, { ...box, combine });
        else if (d.selection && combine === "replace") app.run("select.none");
      },
      cancel: () => {},
    };
  }
}
