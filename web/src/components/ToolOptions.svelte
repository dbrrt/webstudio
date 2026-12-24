<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  import Slider from "./Slider.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();

  const o = $derived(app.options);
  const t = $derived(app.tool);
  const percent = (v: number) => `${Math.round(v * 100)}%`;
  const hex = $derived(`#${o.color.map((v) => v.toString(16).padStart(2, "0")).join("")}`);
  const COMBINE = [["replace", "New selection"], ["add", "Add"], ["subtract", "Subtract"], ["intersect", "Overlap"]] as const;

  function setColor(v: string) {
    app.options.color = [1, 3, 5].map((i) => parseInt(v.slice(i, i + 2), 16)) as [number, number, number];
  }
</script>

<div id="options" role="toolbar" aria-label="Tool options">
  {#if t === "brush" || t === "fill" || t === "picker"}
    <label class="swatch"><span>Color</span><input type="color" value={hex} aria-label="Color" oninput={(e) => setColor(e.currentTarget.value)} /></label>
  {/if}
  {#if t === "brush" || t === "eraser"}
    <!-- The scale is exponential, so that small sizes are easy to reach. -->
    <Slider label="Size" value={Math.log2(o.size)} min={0} max={10} step={0.05} show={(v) => `${Math.round(2 ** v)} px`} set={(v) => (app.options.size = Math.round(2 ** v))} />
    <Slider label="Hardness" value={o.hardness} min={0} max={1} step={0.01} show={percent} set={(v) => (app.options.hardness = v)} />
  {/if}
  {#if t === "brush" || t === "eraser" || t === "fill"}
    <Slider label="Opacity" value={o.opacity} min={0.01} max={1} step={0.01} show={percent} set={(v) => (app.options.opacity = v)} />
  {/if}
  {#if t === "brush" || t === "eraser"}
    <label class="check"><input type="checkbox" bind:checked={app.options.pressureSize} />Pen changes size</label>
    <label class="check"><input type="checkbox" bind:checked={app.options.pressureOpacity} />Pen changes opacity</label>
  {/if}
  {#if t === "fill" || t === "similar"}
    <Slider label="Tolerance" value={o.tolerance} min={0} max={255} step={1} set={(v) => (app.options.tolerance = v)} />
    <label class="check"><input type="checkbox" bind:checked={app.options.contiguous} />Connected only</label>
  {/if}
  {#if t === "rectangle" || t === "ellipse" || t === "lasso" || t === "similar"}
    <select aria-label="How to combine selections" bind:value={app.options.combine}>
      {#each COMBINE as [value, text] (value)}<option {value}>{text}</option>{/each}
    </select>
    {#if app.doc?.selection}
      <ActionButton {app} action={action("select-invert")} text="Invert" />
      <ActionButton {app} action={action("select-feather")} text="Feather" />
      <ActionButton {app} action={action("select-none")} text="Clear" />
    {/if}
  {/if}
  {#if t === "crop"}<span>Drag over the area to keep.</span>{/if}
  {#if t === "move"}
    <ActionButton {app} action={action("transform")} text="Scale and rotate" />
    <ActionButton {app} action={action("flip-h")} text="Flip left to right" />
    <ActionButton {app} action={action("flip-v")} text="Flip top to bottom" />
  {/if}
  <span class="zoom">
    <IconButton name="minus" label="Zoom out" onclick={() => app.zoom(0.8)} />
    <button type="button" title="Zoom to 100%" aria-label="Zoom to 100%" onclick={() => app.zoomTo(1)}>{Math.round((app.view.scale / app.dpr) * 100)}%</button>
    <IconButton name="plus" label="Zoom in" onclick={() => app.zoom(1.25)} />
    <ActionButton {app} action={action("zoom-fit")} text="Fit" />
  </span>
</div>
