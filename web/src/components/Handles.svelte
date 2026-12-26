<script lang="ts">
  import { untrack } from "svelte";
  import type { Hold } from "../aids.svelte.ts";
  import type { App } from "../app.svelte.ts";
  import type { Doc, Layer } from "../engine.ts";
  import { convex, grid, place, STILL, stretch, turned, type Box, type Point, type Turn } from "../handles.ts";
  let { app, doc, layer }: { app: App; doc: Doc; layer: Layer } = $props();

  interface Shape { turn: Turn; points: Point[] }
  const MESH = 3;
  const mode = $derived(app.options.shaping);
  const ids = $derived([layer.id, ...app.moving.filter((id) => id !== layer.id)]);
  const revision = $derived(app.state.documents.find((d) => d.id === doc.id)!.revision);
  const key = $derived(`${doc.id} ${revision} ${mode} ${ids}`);

  /** What the handles belong to. It ends as soon as something else changes the document. */
  let ours: { key: string; box: Box | null; applied: boolean; good: Shape } = $state.raw({ key: "", box: null, applied: false, good: { turn: STILL, points: [] } });
  let now: Shape = $state.raw({ turn: STILL, points: [] });
  let drag: { move(p: Point, e: PointerEvent): void; before: Shape } | null = null;
  let hold: Hold;
  let running = false;
  let again = false;

  $effect.pre(() => {
    void key;
    untrack(() => !running && ours.key !== key && start());
  });

  function start(): void {
    const box = app.engine.extent(ids);
    const points = !box ? [] : mode === "mesh" ? grid(box, MESH, MESH) : ([[box.x, box.y], [box.x + box.w, box.y], [box.x + box.w, box.y + box.h], [box.x, box.y + box.h]] as Point[]);
    now = { turn: STILL, points };
    ours = { key, box, applied: false, good: now };
    drag = null;
  }

  /** Shows the newest shape, always made from the layers as they were at first. */
  async function show(): Promise<void> {
    again = true;
    if (running) return;
    running = true;
    const mine = ours;
    while (again) {
      again = false;
      const shape = now;
      const base = { id: layer.id, ...(app.also.length ? { also: app.also } : {}) };
      const { sx, sy, rotate, dx, dy } = shape.turn;
      const done = await (mode === "scale" ? app.change("layer.transform", { ...base, scale_x: sx, scale_y: sy, rotate, dx, dy }, mine.applied)
        : mode === "corners" ? app.change("layer.distort", { ...base, corners: shape.points }, mine.applied)
          : app.change("layer.warp", { ...base, columns: MESH, rows: MESH, points: shape.points }, mine.applied));
      if (done) {
        mine.applied = true;
        mine.good = shape;
      } else {
        again = false;
        now = mine.good;
      }
    }
    running = false;
    ours = { ...mine, key };
  }

  function down(e: PointerEvent & { currentTarget: Element }, move: (start: Point, was: Shape) => (p: Point, e: PointerEvent) => void) {
    if (e.button !== 0 || app.dialog) return;
    e.preventDefault();
    e.currentTarget.setPointerCapture(e.pointerId);
    app.renderer.canvas.focus();
    hold = app.aids.hold(ids);
    drag = { move: move(app.point(e), now), before: now };
  }
  function moved(e: PointerEvent) {
    if (!drag) return;
    drag.move(app.point(e), e);
    void show();
  }
  const set = (points: Point[]) => {
    if (mode === "mesh" || convex(points)) now = { ...now, points };
  };
  /** The box around the layers as they are shown. */
  const outer = (turn: Turn): Box => {
    const all = SIDES.slice(0, 4).map((s) => place(ours.box!, turn, s));
    const [x, y] = [Math.min(...all.map((p) => p[0])), Math.min(...all.map((p) => p[1]))];
    return { x, y, w: Math.max(...all.map((p) => p[0])) - x, h: Math.max(...all.map((p) => p[1])) - y };
  };
  const shift = (start: Point, was: Shape) => (p: Point, e: PointerEvent) => {
    let [dx, dy] = [Math.round(p[0] - start[0]), Math.round(p[1] - start[1])];
    if (mode === "scale") {
      const b = outer({ ...was.turn, dx: was.turn.dx + dx, dy: was.turn.dy + dy });
      const [sx, sy] = hold.box(b, e);
      [dx, dy] = [dx + sx, dy + sy];
    }
    if (mode === "scale") now = { ...was, turn: { ...was.turn, dx: was.turn.dx + dx, dy: was.turn.dy + dy } };
    else set(was.points.map(([x, y]): Point => [x + dx, y + dy]));
  };
  const some = (which: number[]) => (start: Point, was: Shape) => (p: Point) =>
    set(was.points.map(([x, y], i): Point => (which.includes(i) ? [Math.round(x + p[0] - start[0]), Math.round(y + p[1] - start[1])] : [x, y])));

  function release() {
    if (drag) app.aids.lines = [];
    drag = null;
  }
  function keydown(e: KeyboardEvent) {
    if (!drag) return;
    // Nothing else changes the document during a drag.
    e.stopImmediatePropagation();
    e.preventDefault();
    if (e.key !== "Escape") return;
    now = drag.before;
    release();
    void show();
  }

  const { screen } = $derived(app);
  const SIDES: Point[] = [[-1, -1], [1, -1], [1, 1], [-1, 1], [0, -1], [1, 0], [0, 1], [-1, 0]];
  const outline = $derived.by((): Point[] => {
    if (!ours.box) return [];
    if (mode === "scale") return SIDES.slice(0, 4).map((s) => screen(place(ours.box!, now.turn, s)));
    if (mode === "corners") return now.points.map(screen);
    const n = MESH + 1;
    const edge = [...Array(MESH).keys()];
    return [...edge, ...edge.map((i) => i * n + MESH), ...edge.map((i) => n * n - 1 - i), ...edge.map((i) => (MESH - i) * n)].map((i) => screen(now.points[i]!));
  });
  const list = (p: Point[]) => p.map((q) => q.join()).join(" ");
  const sides = $derived(ours.box && mode === "scale" ? SIDES.map((side) => ({ side, p: screen(place(ours.box!, now.turn, side)) })) : []);
  const points = $derived(mode === "scale" ? [] : now.points.map(screen));
  const middles = $derived(mode === "corners" && points.length ? [0, 1, 2, 3].map((i): Point => [(points[i]![0] + points[(i + 1) % 4]![0]) / 2, (points[i]![1] + points[(i + 1) % 4]![1]) / 2]) : []);
  const knob = $derived.by(() => {
    if (!ours.box || mode !== "scale") return null;
    const [a, c] = [screen(place(ours.box, now.turn, [0, -1])), screen(place(ours.box, now.turn, [0, 0]))];
    const len = Math.hypot(a[0] - c[0], a[1] - c[1]) || 1;
    return { a, p: [a[0] + ((a[0] - c[0]) / len) * 24, a[1] + ((a[1] - c[1]) / len) * 24] as Point };
  });
</script>

<!-- On the window, so that a drag goes on wherever the pointer is. -->
<svelte:window onkeydowncapture={keydown} onpointermove={moved} onpointerup={release} onpointercancel={release} />
{#if ours.box}
  <!-- Every change here can also be made with the forms in the Edit menu, by keyboard. -->
  <svg id="handles" aria-hidden="true" onwheel={(e) => { e.preventDefault(); app.renderer.canvas.dispatchEvent(new WheelEvent(e.type, e)); }}>
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <polygon class="body" points={list(outline)} onpointerdown={(e) => down(e, shift)} />
    {#if mode === "scale"}
      {#if knob}
        <line x1={knob.a[0]} y1={knob.a[1]} x2={knob.p[0]} y2={knob.p[1]} />
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <circle data-handle="turn" cx={knob.p[0]} cy={knob.p[1]} r="6" onpointerdown={(e) => down(e, (start, was) => (p, m) => (now = { ...was, turn: turned(ours.box!, was.turn, start, p, m.shiftKey) }))} />
      {/if}
      {#each sides as { side, p } (side.join())}
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <rect data-handle={side.join()} x={p[0] - 5} y={p[1] - 5} width="10" height="10"
          onpointerdown={(e) => down(e, (_, was) => (q, m) => (now = { ...was, turn: stretch(ours.box!, was.turn, side, was.turn.rotate % 90 || m.shiftKey ? q : hold.point(q, m), m.shiftKey, m.altKey) }))} />
      {/each}
    {:else}
      {#if mode === "corners"}
        {#each middles as p, i (i)}
          <!-- svelte-ignore a11y_no_static_element_interactions -->
          <rect data-handle={`side ${i}`} x={p[0] - 4} y={p[1] - 4} width="8" height="8" onpointerdown={(e) => down(e, some([i, (i + 1) % 4]))} />
        {/each}
      {:else}
        {#each [...Array(MESH + 1).keys()] as i (i)}
          <polyline points={list([...Array(MESH + 1).keys()].map((j) => points[i * (MESH + 1) + j]!))} />
          <polyline points={list([...Array(MESH + 1).keys()].map((j) => points[j * (MESH + 1) + i]!))} />
        {/each}
      {/if}
      {#each points as p, i (i)}
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <circle data-handle={`point ${i}`} cx={p[0]} cy={p[1]} r="6" onpointerdown={(e) => down(e, some([i]))} />
      {/each}
    {/if}
  </svg>
{/if}
