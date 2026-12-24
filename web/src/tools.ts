/** Pointer input on the canvas. */
import type { App, ToolName } from "./app.svelte.ts";
import type { Icon } from "./icons.ts";

/** In the order of the tool strip; a new group starts at each `apart`. */
export const TOOLS: { name: ToolName; label: string; key: string; icon: Icon; apart?: true }[] = [
  { name: "move", label: "Move", key: "v", icon: "move" },
  { name: "rectangle", label: "Box", key: "m", icon: "rectangle", apart: true },
  { name: "ellipse", label: "Oval", key: "o", icon: "ellipse" },
  { name: "lasso", label: "Lasso", key: "l", icon: "lasso" },
  { name: "similar", label: "Similar", key: "w", icon: "similar" },
  { name: "crop", label: "Crop", key: "c", icon: "crop", apart: true },
  { name: "picker", label: "Pick", key: "i", icon: "picker" },
  { name: "brush", label: "Paint", key: "b", icon: "brush", apart: true },
  { name: "eraser", label: "Erase", key: "e", icon: "eraser" },
  { name: "fill", label: "Fill", key: "g", icon: "fill" },
  { name: "hand", label: "Pan", key: "h", icon: "hand", apart: true },
];

type Drag = { move(e: PointerEvent): void; end(e: PointerEvent): void; cancel(): void };

export class Tools {
  #drag: Drag | null = null;
  #space = false;
  #serial = 0;

  constructor(readonly app: App, readonly canvas: HTMLCanvasElement, readonly overlay: SVGSVGElement) {
    canvas.addEventListener("pointerdown", (e) => this.#down(e));
    canvas.addEventListener("pointermove", (e) => {
      this.#cursor(e);
      this.#drag?.move(e);
    });
    canvas.addEventListener("pointerup", (e) => {
      const d = this.#drag;
      this.#drag = null;
      d?.end(e);
    });
    canvas.addEventListener("pointercancel", () => this.cancel());
    canvas.addEventListener("pointerleave", () => !this.#drag && this.overlay.replaceChildren());
    canvas.addEventListener("wheel", (e) => this.#wheel(e), { passive: false });
    window.addEventListener("keydown", (e) => {
      if (e.key === "Escape") this.cancel();
      if (e.key === " " && document.activeElement === canvas) {
        this.#space = true;
        canvas.style.cursor = "grab";
        e.preventDefault();
      }
    });
    window.addEventListener("keyup", (e) => {
      if (e.key !== " ") return;
      this.#space = false;
      canvas.style.cursor = "";
    });
  }

  get dragging(): boolean {
    return this.#drag !== null;
  }

  cancel(): void {
    const d = this.#drag;
    this.#drag = null;
    d?.cancel();
    this.overlay.replaceChildren();
  }

  #at(e: MouseEvent): { x: number; y: number } {
    const { view, dpr } = this.app;
    return { x: view.x + (e.offsetX * dpr) / view.scale, y: view.y + (e.offsetY * dpr) / view.scale };
  }

  #wheel(e: WheelEvent): void {
    if (!this.app.doc) return;
    e.preventDefault();
    const { dpr } = this.app;
    const unit = e.deltaMode === 1 ? 20 : 1;
    if (e.ctrlKey || e.metaKey || !e.shiftKey && e.deltaX === 0 && Math.abs(e.deltaY) >= 50) {
      this.app.zoom(Math.exp((-e.deltaY * unit) / (e.ctrlKey && Math.abs(e.deltaY) < 50 ? 100 : 500)), e.offsetX * dpr, e.offsetY * dpr);
    } else {
      const v = this.app.view;
      const [dx, dy] = e.shiftKey && !e.deltaX ? [e.deltaY, 0] : [e.deltaX, e.deltaY];
      this.app.view = { ...v, x: v.x + (dx * unit * dpr) / v.scale, y: v.y + (dy * unit * dpr) / v.scale };
    }
  }

  #cursor(e: PointerEvent): void {
    const { app } = this;
    if (this.#drag && app.tool !== "brush" && app.tool !== "eraser") return;
    if (!app.doc || (app.tool !== "brush" && app.tool !== "eraser")) return this.overlay.replaceChildren();
    const c = document.createElementNS("http://www.w3.org/2000/svg", "circle");
    c.setAttribute("cx", String(e.offsetX));
    c.setAttribute("cy", String(e.offsetY));
    c.setAttribute("r", String(Math.max(1, (app.options.size / 2) * (app.view.scale / app.dpr))));
    this.overlay.replaceChildren(c);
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
    canvas.setPointerCapture(e.pointerId);
    const tool = this.#space || e.button === 1 ? "hand" : app.tool;
    const start = this.#at(e);
    const inside = start.x >= 0 && start.y >= 0 && start.x < app.doc.width && start.y < app.doc.height;
    const pixel = { x: Math.floor(start.x), y: Math.floor(start.y) };
    if (tool === "hand") this.#drag = this.#pan(e);
    else if (tool === "move") this.#drag = this.#move(start);
    else if (tool === "brush" || tool === "eraser") this.#drag = this.#stroke(e, tool === "eraser");
    else if (tool === "picker") {
      if (inside) this.#drag = this.#pick(e);
    } else if (tool === "fill") {
      if (inside && app.layer) {
        const brush = { layer: app.layer.id, target: app.target, color: app.options.color, opacity: app.options.opacity };
        app.run("paint.bucket", { brush, ...pixel, tolerance: app.options.tolerance, contiguous: app.options.contiguous });
      }
    } else if (tool === "similar") {
      if (inside) app.run("select.similar", { ...pixel, tolerance: app.options.tolerance, contiguous: app.options.contiguous, combine: this.#combine(e) });
    } else if (tool === "lasso") this.#drag = this.#lasso(e, start);
    else this.#drag = this.#box(e, start, tool);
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

  #move(start: { x: number; y: number }): Drag | null {
    const { app } = this;
    const id = app.layer?.id;
    if (!id) return null;
    const key = `move-${++this.#serial}`;
    let [dx, dy] = [0, 0];
    let ok = true;
    const to = (x: number, y: number) => {
      if (!ok || (x === dx && y === dy)) return;
      ok = app.run("layer.move", { id, dx: x - dx, dy: y - dy }, key);
      [dx, dy] = [x, y];
    };
    return {
      move: (e) => {
        const p = this.#at(e);
        to(Math.round(p.x - start.x), Math.round(p.y - start.y));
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

  #stroke(e: PointerEvent, erase: boolean): Drag | null {
    const { app } = this;
    const o = app.options;
    if (!app.layer) {
      app.notice("Choose a layer first.", "error");
      return null;
    }
    const point = (m: PointerEvent) => {
      const p = this.#at(m);
      app.engine.strokePoint(p.x, p.y, m.pointerType === "pen" ? m.pressure : 1);
    };
    const stop = (keep: boolean) => {
      try {
        app.engine.strokeEnd(keep);
      } catch (err) {
        app.fail(err);
      }
      app.refresh();
    };
    try {
      app.engine.strokeBegin({
        layer: app.layer.id, target: app.target, erase, color: o.color, size: o.size, hardness: o.hardness, opacity: o.opacity,
        pressure_size: o.pressureSize, pressure_opacity: o.pressureOpacity,
      });
      point(e);
      app.onFrame();
    } catch (err) {
      app.engine.strokeEnd(false);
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

  #box(e: PointerEvent, start: { x: number; y: number }, tool: ToolName): Drag {
    const { app } = this;
    const combine = this.#combine(e);
    const a = { x: Math.round(start.x), y: Math.round(start.y) };
    let b = a;
    return {
      move: (m) => {
        const p = this.#at(m);
        b = { x: Math.round(p.x), y: Math.round(p.y) };
        this.#outline([a, { x: b.x, y: a.y }, b, { x: a.x, y: b.y }], tool === "ellipse");
      },
      end: () => {
        this.overlay.replaceChildren();
        const d = app.doc!;
        const box = { x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), width: Math.abs(b.x - a.x), height: Math.abs(b.y - a.y) };
        const empty = !box.width || !box.height;
        if (tool === "crop") {
          const x = Math.max(0, box.x);
          const y = Math.max(0, box.y);
          const width = Math.min(d.width, box.x + box.width) - x;
          const height = Math.min(d.height, box.y + box.height) - y;
          if (width > 0 && height > 0 && app.run("document.crop", { x, y, width, height })) app.fit();
        } else if (!empty) app.run(`select.${tool}`, { ...box, combine });
        else if (d.selection && combine === "replace") app.run("select.none");
      },
      cancel: () => {},
    };
  }
}
