<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { Shape } from "../engine.ts";
  import Slider from "./Slider.svelte";
  let { app, id, shape }: { app: App; id: number; shape: Required<Shape> } = $props();

  const set = (change: Partial<Shape>, key = "") => app.run("layer.set_shape", { id, shape: { ...shape, ...change } }, key);
  const line = $derived(shape.kind === "line");
  function size(field: "width" | "height", e: Event & { currentTarget: HTMLInputElement }) {
    const v = e.currentTarget.valueAsNumber;
    if (!e.currentTarget.checkValidity() || Number.isNaN(v) || !set({ [field]: v })) e.currentTarget.value = String(shape[field]);
  }
</script>

{#each [["width", "Width (px)"], ["height", "Height (px)"]] as const as [field, label] (field)}
  <label class="row"><span>{label}</span><input type="number" min={line ? -16384 : 1} max="16384" step="any" value={shape[field]} onchange={(e) => size(field, e)} /></label>
{/each}
{#if shape.kind === "rectangle"}
  <Slider label="Corner radius" value={shape.radius} min={0} max={200} step={1} set={(radius, key) => set({ radius }, key)} />
{/if}
{#each line ? [["stroke", "Color"]] as const : [["fill", "Fill"], ["stroke", "Outline"]] as const as [part, label] (part)}
  <div class="row">
    {#if line}<span>{label}</span>{:else}
      <label class="check"><input type="checkbox" checked={!!shape[part]} onchange={(e) => set({ [part]: e.currentTarget.checked ? app.options[part === "fill" ? "color" : "back"] : null })} />{label}</label>
    {/if}
    {#if shape[part]}
      <input type="color" aria-label={`${label} color`} value={toHex(shape[part] as Color)} oninput={(e) => set({ [part]: fromHex(e.currentTarget.value) }, `shape-${part}-${id}`)} />
    {/if}
  </div>
{/each}
{#if shape.stroke}
  <Slider label="Line width" value={shape.stroke_width} min={1} max={100} step={1} set={(stroke_width, key) => set({ stroke_width }, key)} />
{/if}
