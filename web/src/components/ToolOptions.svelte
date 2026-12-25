<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex } from "../color.ts";
  import { STROKES, TOOLS } from "../tools.ts";
  import ActionButton from "./ActionButton.svelte";
  import Slider from "./Slider.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();

  const o = $derived(app.options);
  const t = $derived(app.tool);
  const brush = $derived(!!STROKES[t]);
  const shape = $derived(t === "box" || t === "oval" || t === "line");
  const copies = $derived(t === "clone" || t === "heal");
  const percent = (v: number) => `${Math.round(v * 100)}%`;
  const COMBINE = [["replace", "New selection"], ["add", "Add"], ["subtract", "Subtract"], ["intersect", "Overlap"]] as const;
</script>

<div id="options" role="toolbar" aria-label="Tool options">
  <strong>{TOOLS.find((x) => x.name === t)!.label}</strong>
  {#if t === "brush" || t === "pencil" || t === "fill" || t === "picker" || t === "text"}
    <label class="swatch"><span>Color</span><input type="color" value={toHex(o.color)} aria-label="Color" oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} /></label>
  {/if}
  {#if t === "gradient" || shape}
    <label class="swatch"><span>{t === "gradient" ? "From" : t === "line" ? "Color" : "Fill"}</span><input type="color" value={toHex(o.color)} aria-label="Main color" oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} /></label>
    {#if t !== "line"}
      <label class="swatch"><span>{t === "gradient" ? "To" : "Outline"}</span><input type="color" value={toHex(o.back)} aria-label="Second color" oninput={(e) => (app.options.back = fromHex(e.currentTarget.value))} /></label>
    {/if}
  {/if}
  {#if t === "gradient"}
    <select aria-label="Gradient shape" bind:value={app.options.gradient}><option value="linear">Straight</option><option value="radial">Round</option></select>
    <label class="check"><input type="checkbox" bind:checked={app.options.fade} />End transparent</label>
  {/if}
  {#if t === "box" || t === "oval"}
    <label class="check"><input type="checkbox" bind:checked={app.options.filled} />Filled</label>
    <label class="check"><input type="checkbox" bind:checked={app.options.outlined} />Outlined</label>
  {/if}
  {#if t === "line" || (shape && o.outlined)}
    <Slider label="Line width" value={o.outline} min={1} max={100} step={1} show={(v) => `${v} px`} set={(v) => (app.options.outline = v)} />
  {/if}
  {#if t === "box"}
    <Slider label="Corner radius" value={o.radius} min={0} max={200} step={1} show={(v) => `${v} px`} set={(v) => (app.options.radius = v)} />
  {/if}
  {#if t === "text"}
    <Slider label="Size" value={o.textSize} min={8} max={400} step={1} show={(v) => `${v} px`} set={(v) => (app.options.textSize = v)} />
    <span>Click where the text starts.</span>
  {/if}
  {#if copies}<span>{app.source ? "Alt+click sets a new source." : "Alt+click where to copy from."}</span>{/if}
  {#if brush}
    <!-- The scale is exponential, so that small sizes are easy to reach. -->
    <Slider label="Size" value={Math.log2(o.size)} min={0} max={10} step={0.05} show={(v) => `${Math.round(2 ** v)} px`} set={(v) => (app.options.size = Math.round(2 ** v))} />
    {#if t !== "pencil"}<Slider label="Hardness" value={o.hardness} min={0} max={1} step={0.01} show={percent} set={(v) => (app.options.hardness = v)} />{/if}
  {/if}
  {#if brush || t === "fill" || t === "gradient"}
    <Slider label={brush && t !== "brush" && t !== "pencil" && t !== "eraser" && !copies ? "Strength" : "Opacity"} value={o.opacity} min={0.01} max={1} step={0.01} show={percent} set={(v) => (app.options.opacity = v)} />
  {/if}
  {#if brush}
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
  {#if t === "hand"}<span>Drag to move the view. Turn the wheel to zoom.</span>{/if}
  {#if t === "crop"}<span>Drag over the area to keep.</span>{/if}
  {#if t === "move"}
    <ActionButton {app} action={action("transform")} text="Scale and rotate" />
    <ActionButton {app} action={action("flip-h")} text="Flip left to right" />
    <ActionButton {app} action={action("flip-v")} text="Flip top to bottom" />
  {/if}
</div>
