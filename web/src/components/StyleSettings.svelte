<script lang="ts">
  import { EFFECTS, toggleEffect } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { Layer, Style } from "../engine.ts";
  import Slider from "./Slider.svelte";
  let { app, layer }: { app: App; layer: Layer } = $props();

  type Spec = [field: string, label: string, min: number, max: number, step: number];
  const OPACITY: Spec = ["opacity", "Opacity", 0, 1, 0.01];
  const SPECS: Record<keyof Style, Spec[]> = {
    shadow: [OPACITY, ["angle", "Light from (°)", -180, 180, 1], ["distance", "Distance", 0, 200, 1], ["size", "Softness", 0, 100, 1]],
    glow: [OPACITY, ["size", "Size", 1, 100, 1]],
    stroke: [OPACITY, ["width", "Width", 1, 50, 1]],
    overlay: [OPACITY],
  };
  const KINDS = Object.keys(EFFECTS) as (keyof Style)[];
  const of = (kind: keyof Style) => layer.style?.[kind] as Record<string, number> | null | undefined;
  const set = (kind: keyof Style, field: string, v: unknown, key: string) =>
    app.run("layer.set_style", { id: layer.id, style: { ...layer.style, [kind]: { ...layer.style![kind], [field]: v } } }, key);
</script>

{#each KINDS as kind (kind)}
  <div class="row">
    <label class="check"><input type="checkbox" checked={!!of(kind)} onchange={() => toggleEffect(app, kind)} />{EFFECTS[kind].title}</label>
    {#if of(kind)}
      <input type="color" aria-label={`${EFFECTS[kind].title} color`} value={toHex(layer.style![kind]!.color as Color)} oninput={(e) => set(kind, "color", fromHex(e.currentTarget.value), `style-${kind}-${layer.id}`)} />
    {/if}
  </div>
  {#if of(kind)}
    <div class="effect" role="group" aria-label={EFFECTS[kind].title}>
      {#each SPECS[kind] as [field, label, min, max, step] (field)}
        <Slider {label} value={of(kind)![field]!} {min} {max} {step} show={field === "opacity" ? (v) => `${Math.round(v * 100)}%` : undefined} set={(v, key) => set(kind, field, v, key)} />
      {/each}
    </div>
  {/if}
{/each}
