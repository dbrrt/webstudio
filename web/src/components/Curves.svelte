<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { curve } from "../curve.ts";
  import type { Point } from "../engine.ts";
  import { gesture } from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app, id, curves }: { app: App; id: number; curves: { points: Point[]; channels?: Point[][] } } = $props();
  /** Which curve is shown; -1 is the one for all channels. */
  let channel = $state(-1);
  const points = $derived(curves.channels?.[channel] ?? curves.points);

  // The graph is for the pointer. The point list and number fields do the same from the keyboard.
  let chosen = $state(0);
  let drag: { index: number; key: string } | null = null;
  const at = $derived(Math.min(chosen, points.length - 1));
  const path = $derived(curve(points).map((y, x) => `${x ? "L" : "M"}${x} ${255 - y}`).join(""));

  const set = (next: Point[], key = "") => {
    const all = channel < 0 ? { ...curves, points: next } : { ...curves, channels: curves.channels!.map((c, i) => (i === channel ? next : c)) };
    return app.run("layer.set_adjustment", { id, settings: { curves: all } }, key);
  };

  /** Keeps a point between its neighbours. */
  function limit(i: number, p: Point): Point {
    const lo = i > 0 ? points[i - 1]!.x + 1 : 0;
    const hi = i + 1 < points.length ? points[i + 1]!.x - 1 : 255;
    return { x: Math.round(Math.min(hi, Math.max(lo, p.x))), y: Math.round(Math.min(255, Math.max(0, p.y))) };
  }
  const moved = (i: number, p: Point) => points.map((q, j) => (j === i ? limit(i, p) : q));

  function read(e: PointerEvent & { currentTarget: SVGSVGElement }): Point {
    const r = e.currentTarget.getBoundingClientRect();
    return { x: ((e.clientX - r.x) / r.width) * 255, y: 255 - ((e.clientY - r.y) / r.height) * 255 };
  }

  function down(e: PointerEvent & { currentTarget: SVGSVGElement }) {
    const p = read(e);
    const key = gesture();
    let index = points.findIndex((q) => Math.hypot(q.x - p.x, q.y - p.y) < 14);
    if (index < 0) {
      if (points.length >= 16 || points.some((q) => Math.abs(q.x - p.x) < 2)) return;
      index = points.findIndex((q) => q.x > p.x);
      if (index < 0) index = points.length;
      if (!set(points.toSpliced(index, 0, { x: Math.round(p.x), y: Math.round(p.y) }), key)) return;
    }
    chosen = index;
    drag = { index, key };
    e.currentTarget.setPointerCapture(e.pointerId);
  }

  function add() {
    let gap = 0;
    for (let i = 1; i + 1 < points.length; i++) if (points[i + 1]!.x - points[i]!.x > points[gap + 1]!.x - points[gap]!.x) gap = i;
    const x = Math.round((points[gap]!.x + points[gap + 1]!.x) / 2);
    if (x <= points[gap]!.x || x >= points[gap + 1]!.x) return;
    chosen = gap + 1;
    set(points.toSpliced(gap + 1, 0, { x, y: curve(points)[x]! }));
  }
</script>

<label class="row"><span>{tr("Channel")}</span><select value={channel} onchange={(e) => ([channel, chosen] = [Number(e.currentTarget.value), 0])}>
  {#each [tr("All"), tr("Red"), tr("Green"), tr("Blue")] as name, i (name)}<option value={i - 1}>{name}</option>{/each}
</select></label>
<svg class="curve" viewBox="-4 -4 263 263" preserveAspectRatio="none" aria-hidden="true" onpointerdown={down}
  onpointermove={(e) => drag && set(moved(drag.index, read(e)), drag.key)} onpointerup={() => (drag = null)} onpointercancel={() => (drag = null)}>
  <path class="grid" d="M64 0V255M128 0V255M191 0V255M0 64H255M0 128H255M0 191H255" />
  <path d={path} />
  {#each points as p, i (i)}<rect class={{ chosen: i === at }} x={p.x - 4} y={251 - p.y} width="8" height="8" />{/each}
</svg>
<div class="row">
  <select aria-label={tr("Curve point")} value={at} onchange={(e) => (chosen = e.currentTarget.selectedIndex)}>
    {#each points as _, i (i)}<option value={i}>{tr`Point ${i + 1}`}</option>{/each}
  </select>
  <label>{tr("In")} <input type="number" min="0" max="255" value={points[at]!.x} onchange={(e) => set(moved(at, { ...points[at]!, x: Number(e.currentTarget.value) }))} /></label>
  <label>{tr("Out")} <input type="number" min="0" max="255" value={points[at]!.y} onchange={(e) => set(moved(at, { ...points[at]!, y: Number(e.currentTarget.value) }))} /></label>
</div>
<div class="row">
  <button type="button" disabled={points.length >= 16} onclick={add}>{tr("Add point")}</button>
  <button type="button" disabled={points.length <= 2} onclick={() => set(points.toSpliced(at, 1))}>{tr("Remove point")}</button>
</div>
