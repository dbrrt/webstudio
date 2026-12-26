<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { GradientMap } from "../engine.ts";
  import Slider from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app, id, map }: { app: App; id: number; map: GradientMap } = $props();

  const stops = $derived(map.stops ?? []);
  const all = $derived([{ at: 0, color: map.from }, ...stops, { at: 255, color: map.to }]);
  const set = (next: Partial<GradientMap>, key = "") => app.run("layer.set_adjustment", { id, settings: { gradient_map: { ...map, ...next } } }, key);
  const change = (i: number, next: object, key: string) => set({ stops: stops.map((s, j) => (j === i ? { ...s, ...next } : s)) }, key);

  /** Puts a color in the middle of the widest gap, where it changes nothing at first. */
  function add() {
    let gap = 0;
    for (let i = 1; i + 1 < all.length; i++) if (all[i + 1]!.at - all[i]!.at > all[gap + 1]!.at - all[gap]!.at) gap = i;
    const [a, b] = [all[gap]!, all[gap + 1]!];
    const at = Math.round((a.at + b.at) / 2);
    const color = a.color.map((v, i) => Math.round(v + ((b.color[i]! - v) * (at - a.at)) / (b.at - a.at)));
    set({ stops: stops.toSpliced(gap, 0, { at, color }) });
  }
</script>

<div class="gradient" aria-hidden="true" style:background={`linear-gradient(to right, ${all.map((s) => `${toHex(s.color as Color)} ${(s.at / 255) * 100}%`).join(", ")})`}></div>
<label class="row"><span>{tr("Color for black")}</span><input type="color" value={toHex(map.from as Color)} oninput={(e) => set({ from: fromHex(e.currentTarget.value) }, `map-${id}-from`)} /></label>
{#each stops as s, i (i)}
  <div class="row">
    <label><span>{tr`Color ${i + 1}`}</span> <input type="color" value={toHex(s.color as Color)} oninput={(e) => change(i, { color: fromHex(e.currentTarget.value) }, `map-${id}-${i}`)} /></label>
    <button type="button" aria-label={tr`Remove color ${i + 1}`} onclick={() => set({ stops: stops.toSpliced(i, 1) })}>{tr("Remove")}</button>
  </div>
  <!-- A color stays between its neighbours. -->
  <Slider label={tr`Lightness of color ${i + 1}`} value={s.at} min={all[i]!.at + 1} max={all[i + 2]!.at - 1} step={1} set={(at, key) => change(i, { at }, key)} />
{/each}
<label class="row"><span>{tr("Color for white")}</span><input type="color" value={toHex(map.to as Color)} oninput={(e) => set({ to: fromHex(e.currentTarget.value) }, `map-${id}-to`)} /></label>
<button type="button" disabled={stops.length >= 14} onclick={add}>{tr("Add color")}</button>
