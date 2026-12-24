<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import type { Settings } from "../engine.ts";
  import Curves from "./Curves.svelte";
  import Slider from "./Slider.svelte";
  let { app, id, settings }: { app: App; id: number; settings: Settings } = $props();

  type Spec = [field: string, label: string, min: number, max: number, step: number];
  const SPECS: Record<string, Spec[]> = {
    levels: [["in_black", "Black point", 0, 254, 1], ["in_white", "White point", 1, 255, 1], ["gamma", "Midtones", 0.1, 5, 0.01], ["out_black", "Darkest output", 0, 255, 1], ["out_white", "Lightest output", 0, 255, 1]],
    hue_saturation: [["hue", "Hue", -180, 180, 1], ["saturation", "Saturation", -100, 100, 1], ["lightness", "Lightness", -100, 100, 1]],
    brightness_contrast: [["brightness", "Brightness", -100, 100, 1], ["contrast", "Contrast", -100, 100, 1]],
  };
  const kind = $derived(Object.keys(settings)[0]!);
  const values = $derived(Object.values(settings)[0] as Record<string, number>);

  function set(field: string, v: number, key: string) {
    const next = { ...values, [field]: v };
    // The black point has to stay below the white point.
    if (field === "in_black") next.in_white = Math.max(next.in_white!, v + 1);
    if (field === "in_white") next.in_black = Math.min(next.in_black!, v - 1);
    app.run("layer.set_adjustment", { id, settings: { [kind]: next } }, key);
  }
</script>

{#if "curves" in settings}
  <Curves {app} {id} points={settings.curves.points} />
{:else}
  {#each SPECS[kind]! as [field, label, min, max, step] (field)}
    <Slider {label} value={values[field]!} {min} {max} {step} set={(v, key) => set(field, v, key)} />
  {/each}
{/if}
