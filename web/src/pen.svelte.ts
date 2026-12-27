/** Draws paths point by point, and changes the points of those that exist. */
import type { App } from "./app.svelte.ts";
import type { Layer, Outline, PathNode, Shape } from "./engine.ts";
import type { Point } from "./handles.ts";
import { closest, corner, inverse, mapped, pulled, split, toggled, without, type Matrix } from "./path.ts";
import { newShape } from "./tools.ts";
import { tr } from "./i18n.ts";

export interface Spot { outline: number; node: number }

export class Pen {
  /** The points of a path that is not finished, in document pixels. */
  draft: PathNode[] = $state.raw([]);
  /** The point that the keyboard and the panel change. */
  spot: Spot | null = $state.raw(null);
  #gestures = 0;

  constructor(readonly app: App) {}

  /** The layer whose points can be changed. */
  get layer(): (Layer & { shape: Required<Shape>; matrix: Matrix }) | null {
    const l = this.app.layer;
    return l?.shape?.kind === "path" && l.matrix ? (l as Layer & { shape: Required<Shape>; matrix: Matrix }) : null;
  }

  get node(): PathNode | null {
    return (this.spot && this.layer?.shape.outlines[this.spot.outline]?.nodes[this.spot.node]) ?? null;
  }

  place(p: Point, l = this.layer!): Point {
    const [x, y] = mapped(l.matrix, p);
    return [x + l.x, y + l.y];
  }

  back(p: Point, l = this.layer!): Point {
    return mapped(inverse(l.matrix), [p[0] - l.x, p[1] - l.y]);
  }

  gesture(): string {
    return `path-${++this.#gestures}`;
  }

  set(outlines: Outline[], key = ""): Promise<void> {
    const l = this.layer!;
    return this.app.follow("layer.set_shape", { id: l.id, shape: { ...l.shape, outlines } }, key);
  }

  change(spot: Spot, node: PathNode, key = "", from = this.layer!.shape.outlines): Promise<void> {
    const o = from[spot.outline]!;
    return this.set(from.with(spot.outline, { ...o, nodes: o.nodes.with(spot.node, node) }), key);
  }

  /** A press on the canvas. Dragging on gives the new point handles. */
  down(p: Point): { move(p: Point): void; end(): void; cancel(): void } {
    const { app } = this;
    if (!this.draft.length && this.layer && this.app.kind !== "paths") {
      const near = closest(this.layer.shape.outlines.map((o) => ({ ...o, nodes: o.nodes.map((n) => this.#moved(n)) })), p);
      if (near && (near.distance * app.view.scale) / app.dpr < 6) {
        const all = this.layer.shape.outlines;
        this.spot = { outline: near.outline, node: near.node + 1 };
        void this.set(all.with(near.outline, split(all[near.outline]!, near.node, near.t)));
        return { move() {}, end() {}, cancel() {} };
      }
    }
    this.spot = null;
    const at: Point = [Math.round(p[0]), Math.round(p[1])];
    this.draft = [...this.draft, corner(at)];
    return {
      move: (q) => {
        const [dx, dy] = [Math.round(q[0] - at[0]), Math.round(q[1] - at[1])];
        this.draft = this.draft.with(-1, [...at, -dx, -dy, dx, dy]);
      },
      end: () => {},
      cancel: () => (this.draft = this.draft.slice(0, -1)),
    };
  }

  /** A node of the layer in document pixels. */
  #moved(n: PathNode): PathNode {
    const [x, y] = this.place([n[0], n[1]]);
    const { a, b, c, d } = this.layer!.matrix;
    const turn = (u: number, v: number): Point => [a * u + c * v, b * u + d * v];
    return [x, y, ...turn(n[2], n[3]), ...turn(n[4], n[5])];
  }

  pull(spot: Spot, which: "before" | "after", to: Point, alone: boolean, key: string): void {
    const n = this.layer?.shape.outlines[spot.outline]?.nodes[spot.node];
    if (n) void this.change(spot, pulled(n, which, to, alone), key);
  }

  toggle(spot: Spot): void {
    const o = this.layer?.shape.outlines[spot.outline];
    if (o) void this.change(spot, toggled(o.nodes, spot.node, o.closed));
  }

  remove(): void {
    const l = this.layer;
    if (!l || !this.spot || !this.node) return;
    const left = without(l.shape.outlines, this.spot.outline, this.spot.node);
    if (!left.length) return this.app.notice(tr("A path needs at least two points. To remove it, delete the layer."));
    this.spot = null;
    void this.set(left);
  }

  /** Makes a layer from the points so far. An open path is a line, so it has no fill. */
  finish(closed: boolean): void {
    const { app, draft } = this;
    this.draft = [];
    if (draft.length < 2 || !app.doc) return;
    const [x, y] = [Math.min(...draft.map((n) => n[0])), Math.min(...draft.map((n) => n[1]))];
    const nodes = draft.map((n): PathNode => [n[0] - x, n[1] - y, n[2], n[3], n[4], n[5]]);
    const shape = newShape(app, closed ? "path" : "line", 1, 1);
    app.run("layer.add_shape", { x, y, shape: { ...shape, kind: "path", outlines: [{ op: "add", closed, nodes }] } });
  }

  /** Returns whether the key was for the pen. */
  key(e: KeyboardEvent): boolean {
    if (this.draft.length) {
      if (e.key === "Enter") this.finish(e.shiftKey);
      else if (e.key === "Backspace" || e.key === "Delete") this.draft = this.draft.slice(0, -1);
      else if (e.key === "Escape") this.draft = [];
      else return false;
      return true;
    }
    if (!this.node || !this.spot) return false;
    if (e.key === "Backspace" || e.key === "Delete") this.remove();
    else if (e.key === "Escape") this.spot = null;
    else if (e.key.startsWith("Arrow") && !e.ctrlKey && !e.metaKey && !e.altKey) {
      const step = e.shiftKey ? 10 : 1;
      const [dx, dy] = { ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] }[e.key] as Point;
      const n = this.node;
      const p = this.place([n[0], n[1]]);
      const [x, y] = this.back([p[0] + dx, p[1] + dy]);
      void this.change(this.spot, [x, y, n[2], n[3], n[4], n[5]], `nudge-point-${this.spot.outline}-${this.spot.node}`);
    } else return false;
    return true;
  }
}
