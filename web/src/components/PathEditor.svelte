<script lang="ts">
  import { onDestroy } from "svelte";
  import type { App } from "../app.svelte.ts";
  import type { Outline, PathNode } from "../engine.ts";
  import type { Point } from "../handles.ts";
  import { after, before, curved, drawn } from "../path.ts";
  import type { Spot } from "../pen.svelte.ts";
  let { app }: { app: App } = $props();

  const { pen } = $derived(app);
  const layer = $derived(pen.layer);
  const screen = ([x, y]: Point): Point => [((x - app.view.x) * app.view.scale) / app.dpr, ((y - app.view.y) * app.view.scale) / app.dpr];
  const placed = (p: Point): Point => screen(pen.place(p));
  const at = (e: MouseEvent): Point => {
    const r = app.renderer.canvas.getBoundingClientRect();
    return [app.view.x + ((e.clientX - r.x) * app.dpr) / app.view.scale, app.view.y + ((e.clientY - r.y) * app.dpr) / app.view.scale];
  };
  onDestroy(() => pen.finish(false));

  let drag: { move(p: Point, e: PointerEvent): void; undo(): void } | null = null;
  function down(e: PointerEvent, spot: Spot, what: "node" | "before" | "after") {
    if (e.button !== 0 || app.dialog || !layer) return;
    e.preventDefault();
    app.renderer.canvas.focus();
    pen.spot = spot;
    const from = layer.shape.outlines;
    const start = at(e);
    const n = from[spot.outline]!.nodes[spot.node]!;
    const key = pen.gesture();
    let moved = false;
    drag = {
      move: (p, m) => {
        // A click only chooses.
        if (!moved && Math.hypot(p[0] - start[0], p[1] - start[1]) * app.view.scale < 2) return;
        moved = true;
        if (what !== "node") return pen.pull(spot, what, pen.back(p), m.altKey, key);
        const was = pen.place([n[0], n[1]]);
        const [x, y] = pen.back([Math.round(was[0] + p[0] - start[0]), Math.round(was[1] + p[1] - start[1])]);
        void pen.change(spot, [x, y, n[2], n[3], n[4], n[5]], key, from);
      },
      undo: () => moved && void pen.set(from, key),
    };
  }
  function keydown(e: KeyboardEvent) {
    if (app.dialog) return;
    const used = drag ? e.key === "Escape" : e.target === app.renderer.canvas && pen.key(e);
    if (drag && used) {
      drag.undo();
      drag = null;
    }
    if (!used && !drag) return;
    // Nothing else changes the document during a drag.
    e.preventDefault();
    e.stopImmediatePropagation();
  }
  const shown = $derived(!pen.draft.length && layer ? (layer.shape.outlines as Outline[]) : []);
  const chosen = (o: number, n: number) => pen.spot?.outline === o && pen.spot.node === n;
  const xy = (n: PathNode): Point => [n[0], n[1]];
  const ends = $derived(pen.node && !pen.draft.length && curved(pen.node) ? ([["before", placed(before(pen.node))], ["after", placed(after(pen.node))]] as ["before" | "after", Point][]) : []);
  const middle = $derived(ends.length ? placed(xy(pen.node!)) : null);
</script>

<svelte:window onkeydowncapture={keydown} onpointermove={(e) => drag?.move(at(e), e)} onpointerup={() => (drag = null)} onpointercancel={() => (drag = null)} />
<!-- The panel changes the same points by number, by keyboard. -->
<svg id="path" class="handles" aria-hidden="true" onwheel={(e) => { e.preventDefault(); app.renderer.canvas.dispatchEvent(new WheelEvent(e.type, e)); }}>
  {#if pen.draft.length}
    <path d={drawn([{ nodes: pen.draft, closed: false }], screen)} />
    {#each pen.draft as n, i (i)}
      {#if i === pen.draft.length - 1 && curved(n)}
        <line x1={screen(before(n))[0]} y1={screen(before(n))[1]} x2={screen(after(n))[0]} y2={screen(after(n))[1]} />
      {/if}
      <!-- svelte-ignore a11y_no_static_element_interactions -->
      <circle data-draft={i} class={{ still: i > 0 }} cx={screen(xy(n))[0]} cy={screen(xy(n))[1]} r="5"
        onpointerdown={(e) => { if (i === 0 && e.button === 0) { e.preventDefault(); app.renderer.canvas.focus(); pen.finish(pen.draft.length > 2); } }} />
    {/each}
  {/if}
  <path d={drawn(shown, placed)} />
  {#if middle}{#each ends as [which, p] (which)}
    <line x1={middle[0]} y1={middle[1]} x2={p[0]} y2={p[1]} />
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <circle data-pull={which} cx={p[0]} cy={p[1]} r="5" onpointerdown={(e) => down(e, pen.spot!, which)} />
  {/each}{/if}
  {#each shown as o, i (i)}
    {#each o.nodes as n, j (j)}
      {@render point(placed(xy(n)), i, j)}
    {/each}
  {/each}
</svg>
{#snippet point(p: Point, outline: number, node: number)}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <rect data-node={`${outline} ${node}`} class={{ chosen: chosen(outline, node) }} x={p[0] - 5} y={p[1] - 5} width="10" height="10"
    onpointerdown={(e) => down(e, { outline, node }, "node")} ondblclick={() => pen.toggle({ outline, node })} />
{/snippet}
