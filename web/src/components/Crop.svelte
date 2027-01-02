<script lang="ts">
  import { onDestroy, untrack } from "svelte";
  import type { Hold } from "../aids.svelte.ts";
  import type { App } from "../app.svelte.ts";
  import { handleCursor, moveCrop, resizeCrop } from "../crop.ts";
  import type { Area, Doc } from "../engine.ts";
  import type { Point } from "../handles.ts";
  let { app, doc }: { app: App; doc: Doc } = $props();

  const SIDES: Point[] = [[-1, -1], [1, -1], [1, 1], [-1, 1], [0, -1], [1, 0], [0, 1], [-1, 0]];
  let drag: { move(p: Point, e: PointerEvent): void; before: Area } | null = null;
  let hold: Hold;

  const sizeKey = $derived(`${doc.width}x${doc.height}`);
  let lastSize = "";
  $effect.pre(() => {
    const next = sizeKey;
    untrack(() => {
      if (lastSize && lastSize !== next) app.crop = null;
      lastSize = next;
    });
  });
  onDestroy(() => {
    app.crop = null;
  });

  function down(e: PointerEvent & { currentTarget: Element }, move: (start: Point, was: Area) => (p: Point, e: PointerEvent) => void) {
    if (e.button !== 0 || app.dialog || !app.crop) return;
    e.preventDefault();
    e.currentTarget.setPointerCapture(e.pointerId);
    app.renderer.canvas.focus();
    hold = app.aids.hold([]);
    drag = { move: move(app.point(e), app.crop), before: app.crop };
  }

  function moved(e: PointerEvent) {
    if (!drag) return;
    drag.move(app.point(e), e);
  }

  function release() {
    if (drag) app.aids.lines = [];
    drag = null;
  }

  function keydown(e: KeyboardEvent) {
    if (!drag) return;
    e.stopImmediatePropagation();
    e.preventDefault();
    if (e.key !== "Escape") return;
    app.crop = drag.before;
    release();
  }

  const move = (start: Point, was: Area) => (p: Point, e: PointerEvent) => {
    const [dx, dy] = [Math.round(p[0] - start[0]), Math.round(p[1] - start[1])];
    const next = moveCrop(was, dx, dy, doc.width, doc.height);
    const [sx, sy] = hold.box({ x: next.x, y: next.y, w: next.width, h: next.height }, e);
    app.crop = moveCrop(was, dx + sx, dy + sy, doc.width, doc.height);
  };

  const resize = (side: Point) => (_: Point, was: Area) => (p: Point, e: PointerEvent) => {
    app.crop = resizeCrop(was, side, hold.point(p, e), doc.width, doc.height);
  };

  const { screen } = $derived(app);
  const angle = $derived(app.view.angle ?? 0);
  const crop = $derived(app.crop);
  const outer = $derived([screen([0, 0]), screen([doc.width, doc.height])] as const);
  const frame = $derived.by(() => {
    if (!crop) return null;
    const [[dx1, dy1], [dx2, dy2]] = outer;
    const [[x1, y1], [x2, y2]] = [screen([crop.x, crop.y]), screen([crop.x + crop.width, crop.y + crop.height])];
    const [w, h] = [x2 - x1, y2 - y1];
    const [xm, ym] = [(x1 + x2) / 2, (y1 + y2) / 2];
    const handles = SIDES.map((side) => ({
      side,
      p: [side[0] === -1 ? x1 : side[0] === 1 ? x2 : xm, side[1] === -1 ? y1 : side[1] === 1 ? y2 : ym] as Point,
    }));
    return { dx1, dy1, dx2, dy2, x1, y1, x2, y2, w, h, handles };
  });
</script>

<svelte:window onkeydowncapture={keydown} onpointermove={moved} onpointerup={release} onpointercancel={release} />
{#if crop && frame}
  <!-- Cropping can also be adjusted with the fields and buttons in the options bar, by keyboard. -->
  <svg id="crop" aria-hidden="true" onwheel={(e) => { e.preventDefault(); app.renderer.canvas.dispatchEvent(new WheelEvent(e.type, e)); }}>
    <path class="dim" fill-rule="evenodd" d="M{frame.dx1} {frame.dy1}H{frame.dx2}V{frame.dy2}H{frame.dx1}ZM{frame.x1} {frame.y1}H{frame.x2}V{frame.y2}H{frame.x1}Z" />
    <g class="frame">
      {#if frame.w > 24 && frame.h > 24}
        <line class="thirds" x1={frame.x1 + frame.w / 3} y1={frame.y1} x2={frame.x1 + frame.w / 3} y2={frame.y2} />
        <line class="thirds" x1={frame.x1 + (frame.w * 2) / 3} y1={frame.y1} x2={frame.x1 + (frame.w * 2) / 3} y2={frame.y2} />
        <line class="thirds" x1={frame.x1} y1={frame.y1 + frame.h / 3} x2={frame.x2} y2={frame.y1 + frame.h / 3} />
        <line class="thirds" x1={frame.x1} y1={frame.y1 + (frame.h * 2) / 3} x2={frame.x2} y2={frame.y1 + (frame.h * 2) / 3} />
      {/if}
      <!-- svelte-ignore a11y_no_static_element_interactions -->
      <rect class="body" x={frame.x1} y={frame.y1} width={frame.w} height={frame.h} onpointerdown={(e) => down(e, move)} ondblclick={() => app.applyCrop()} />
      {#each frame.handles as { side, p } (side.join())}
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <rect data-handle={side.join()} style:cursor={handleCursor(side, angle)} x={p[0] - 5} y={p[1] - 5} width="10" height="10"
          onpointerdown={(e) => down(e, resize(side))} />
      {/each}
    </g>
    <text class="size" x={(frame.x1 + frame.x2) / 2} y={frame.y1 >= 22 ? frame.y1 - 8 : frame.y2 + 16}>{`${crop.width} × ${crop.height} px`}</text>
  </svg>
{/if}
