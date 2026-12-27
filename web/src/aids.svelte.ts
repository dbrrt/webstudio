/** Rulers, guides, the grid, snapping and measuring. Of these, only guides are in the document. */
import type { App } from "./app.svelte.ts";
import type { Guide } from "./engine.ts";
import type { Box, Point } from "./handles.ts";
import { closest, edges, type Places } from "./aids.ts";
import { readStore, writeStore } from "./store.ts";

/** How close things snap, in pixels of the page. */
const REACH = 6;
/** Beyond this many layers, looking for all their edges would hold up the start of a drag. */
const MOST = 60;

/** Holding Ctrl or Command turns snapping off for the moment. */
type Keys = { ctrlKey: boolean; metaKey: boolean };
export interface Hold {
  /** How much further to move so that the box meets something. */
  box(b: Box, keys: Keys): Point;
  /** The point, moved to what is close. */
  point(p: Point, keys: Keys): Point;
}

type Setting = "rulers" | "guides" | "grid" | "snap";
const read = (key: string) => readStore(key);

export class Aids {
  rulers = $state(read("aid-rulers") === "on");
  guides = $state(read("aid-guides") !== "off");
  grid = $state(read("aid-grid") === "on");
  snap = $state(read("aid-snap") !== "off");
  gridSize = $state(Math.min(1000, Math.max(2, Number(read("grid-size")) || 50)));
  /** What the current drag snapped to. */
  lines: Guide[] = $state.raw([]);
  /** The guide being dragged. It is new when `index` is -1. */
  held: { index: number; guide: Guide } | null = $state.raw(null);
  /** The line of the measure tool. */
  line: [Point, Point] | null = $state.raw(null);

  constructor(readonly app: App) {}

  toggle(key: Setting): void {
    this[key] = !this[key];
    this.#keep(`aid-${key}`, this[key] ? "on" : "off");
  }

  setGrid(size: number): void {
    this.gridSize = size;
    this.#keep("grid-size", String(size));
  }

  #keep(key: string, value: string): void {
    try {
      writeStore(key, value);
    } catch {
      // Without storage the choice lasts until the page closes.
    }
  }

  /** Finds everything to snap to, except for the edges of some layers. Without `skip`, no layers count. */
  hold(skip?: number[], own = true): Hold {
    const { app } = this;
    const doc = app.doc!;
    const places: Places = { x: [0, doc.width, doc.width / 2], y: [0, doc.height, doc.height / 2] };
    if (this.snap && this.guides && own) for (const g of doc.guides) places[g.axis].push(g.at);
    if (this.snap && skip) {
      const others = doc.layers.filter((l) => l.kind === "pixel" && !skip.includes(l.id) && shown(app, l.id)).slice(-MOST);
      for (const l of others) {
        const box = app.engine.extent([l.id]);
        if (!box) continue;
        const e = edges(box);
        places.x.push(...e.x);
        places.y.push(...e.y);
      }
    }
    const near = (mine: Places, keys: Keys): Point => {
      if (!this.snap || keys.ctrlKey || keys.metaKey) {
        this.lines = [];
        return [0, 0];
      }
      const reach = (REACH * app.dpr) / app.view.scale;
      const grid = this.grid ? this.gridSize : 0;
      const [x, y] = [closest(mine.x, places.x, reach, grid), closest(mine.y, places.y, reach, grid)];
      this.lines = [...(x ? [{ axis: "x" as const, at: x.at }] : []), ...(y ? [{ axis: "y" as const, at: y.at }] : [])];
      return [x?.by ?? 0, y?.by ?? 0];
    };
    return {
      box: (b, keys) => near(edges(b), keys),
      point: (p, keys) => {
        const at: Point = [Math.round(p[0]), Math.round(p[1])];
        const [dx, dy] = near({ x: [at[0]], y: [at[1]] }, keys);
        return [at[0] + dx, at[1] + dy];
      },
    };
  }

  setGuides(guides: Guide[]): boolean {
    return this.app.run("guides.set", { guides });
  }

  add(guide: Guide): void {
    if (!this.setGuides([...this.app.doc!.guides, guide])) return;
    if (!this.guides) this.toggle("guides");
  }

  /** Starts to drag a guide from a ruler, or one that exists. */
  take(axis: Guide["axis"], e: PointerEvent, index = -1): void {
    const { app } = this;
    if (e.button !== 0 || app.dialog || app.engine.changing) return;
    e.preventDefault();
    app.renderer.canvas.focus({ preventScroll: true });
    if (!this.guides) this.toggle("guides");
    const hold = this.hold([], false);
    const at = (m: PointerEvent): Guide => {
      const p = app.point(m);
      const q = hold.point(axis === "x" ? [p[0], -1e9] : [-1e9, p[1]], m);
      return { axis, at: Math.max(-(2 ** 20), Math.min(2 ** 20, q[axis === "x" ? 0 : 1])) };
    };
    this.held = { index, guide: at(e) };
    const ends = new AbortController();
    const done = () => {
      ends.abort();
      this.held = null;
      this.lines = [];
    };
    const options = { signal: ends.signal, capture: true };
    window.addEventListener("pointermove", (m) => (this.held = { index, guide: at(m) }), options);
    window.addEventListener("pointercancel", done, options);
    window.addEventListener("pointerup", (m) => {
      const guide = at(m);
      const { guides } = app.doc!;
      done();
      // Off the picture, or back on its ruler, it is gone.
      const r = app.renderer.canvas.closest("main")!.getBoundingClientRect();
      const edge = this.rulers && !app.view.angle ? RULER : 0;
      const away = m.clientX < r.left + (axis === "x" ? edge : 0) || m.clientX > r.right || m.clientY < r.top + (axis === "y" ? edge : 0) || m.clientY > r.bottom;
      if (away) index >= 0 && this.setGuides(guides.toSpliced(index, 1));
      else if (index < 0) this.add(guide);
      else if (guides[index]!.at !== guide.at) this.setGuides(guides.with(index, guide));
    }, options);
    window.addEventListener("keydown", (k) => {
      // Nothing else changes the document during a drag.
      k.preventDefault();
      k.stopImmediatePropagation();
      if (k.key === "Escape") done();
    }, options);
  }
}

/** The width of a ruler, in pixels of the page. */
export const RULER = 20;

/** Whether a layer and all groups around it are visible. */
function shown(app: App, id: number): boolean {
  const l = app.doc!.layers.find((x) => x.id === id);
  return !l || (l.visible && (!l.parent || shown(app, l.parent)));
}
