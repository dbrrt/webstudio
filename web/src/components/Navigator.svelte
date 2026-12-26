<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  import type { Point } from "../handles.ts";
  import { turnBy } from "../view.ts";
  import Slider from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app, doc }: { app: App; doc: Doc } = $props();

  const small = $derived(Math.min(240 / doc.width, 150 / doc.height));
  const w = $derived(Math.max(1, Math.round(doc.width * small)));
  const h = $derived(Math.max(1, Math.round(doc.height * small)));
  let canvas: HTMLCanvasElement;
  $effect(() => {
    void app.state; // a new one arrives with every change
    const [d, width, height] = [doc, w, h];
    // Quick changes are drawn once.
    const timer = setTimeout(() => {
      try {
        const px = app.renderer.picture(d, width, height);
        if (px) canvas.getContext("2d")!.putImageData(new ImageData(px, width, height), 0, 0);
      } catch (e) {
        app.fail(e);
      }
    }, 150);
    return () => clearTimeout(timer);
  });

  const zoom = $derived(app.view.scale / app.dpr);
  const middle = $derived(app.middle);
  /** The corners of what the window shows, on the small picture. */
  const frame = $derived(([[-1, -1], [1, -1], [1, 1], [-1, 1]] as Point[]).map((c) => {
    const [x, y] = turnBy([(c[0] * app.room[0]) / 2 / zoom, (c[1] * app.room[1]) / 2 / zoom], -(app.view.angle ?? 0));
    return [((middle[0] + x) / doc.width) * w, ((middle[1] + y) / doc.height) * h].map((v) => v.toFixed(1)).join();
  }).join(" "));

  let grabbed = false;
  function move(e: PointerEvent & { currentTarget: Element }) {
    if (!grabbed) return;
    const r = e.currentTarget.getBoundingClientRect();
    const part = (v: number) => Math.max(0, Math.min(1, v));
    app.center([part((e.clientX - r.x) / r.width) * doc.width, part((e.clientY - r.y) / r.height) * doc.height]);
  }
  function down(e: PointerEvent & { currentTarget: Element }) {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    grabbed = true;
    move(e);
  }
</script>

<div class="properties">
  <!-- On the picture itself, the arrow keys move the view. -->
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="navigator" aria-hidden="true" style:width="{w}px" style:height="{h}px" onpointerdown={down} onpointermove={move} onpointerup={() => (grabbed = false)} onpointercancel={() => (grabbed = false)}>
    <canvas width={w} height={h} bind:this={canvas}></canvas>
    <svg viewBox="0 0 {w} {h}"><polygon points={frame} /></svg>
  </div>
  <Slider label={tr("Zoom")} value={Math.log2(zoom)} min={-4.3} max={5} step={0.1} show={(v) => `${Math.round(2 ** v * 100)}%`} set={(v) => app.zoomTo(2 ** v)} />
</div>
