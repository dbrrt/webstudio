<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { Settings } from "../engine.ts";
  import Curves from "./Curves.svelte";
  import GradientMap from "./GradientMap.svelte";
  import Slider from "./Slider.svelte";
  import { named, tr } from "../i18n.ts";
  let { app, id, settings }: { app: App; id: number; settings: Settings } = $props();

  type Spec = [field: string, label: string, min: number, max: number, step: number];
  const SPECS: Record<string, Spec[]> = {
    levels: [["in_black", tr("Black point"), 0, 254, 1], ["in_white", tr("White point"), 1, 255, 1], ["gamma", tr("Midtones"), 0.1, 5, 0.01], ["out_black", tr("Darkest output"), 0, 255, 1], ["out_white", tr("Lightest output"), 0, 255, 1]],
    hue_saturation: [["hue", tr("Hue"), -180, 180, 1], ["saturation", tr("Saturation"), -100, 100, 1], ["lightness", tr("Lightness"), -100, 100, 1]],
    hue_range: [["center", tr("Hue in the middle (°)"), 0, 360, 1], ["width", tr("Range (°)"), 0, 359, 1], ["soft", tr("Soft edge (°)"), 0, 180, 1]],
    exposure: [["stops", tr("Exposure"), -5, 5, 0.05], ["offset", tr("Offset"), -0.5, 0.5, 0.005], ["gamma", tr("Midtones"), 0.1, 5, 0.01]],
    vibrance: [["vibrance", tr("Vibrance"), -100, 100, 1], ["saturation", tr("Saturation"), -100, 100, 1]],
    temperature: [["warmth", tr("Warmth"), -100, 100, 1], ["tint", tr("Tint, green to magenta"), -100, 100, 1]],
    color_balance: (["low", "mid", "high"] as const).flatMap((part) => (["red", "green", "blue"] as const).map((c): Spec =>
      [`${part}_${c}`, tr`${{ low: tr("Dark"), mid: tr("Middle"), high: tr("Light") }[part]} ${tr(c)}`, -100, 100, 1])),
    black_white: [["red", tr("Red share"), -200, 300, 1], ["green", tr("Green share"), -200, 300, 1], ["blue", tr("Blue share"), -200, 300, 1]],
    channel_mixer: (["red", "green", "blue"] as const).flatMap((to) => (["red", "green", "blue", "add"] as const).map((from): Spec =>
      [`${to}_${from}`, from === "add" ? tr`Add to ${tr(to)}` : tr`${named(to)} from ${tr(from)}`, -200, 200, 1])),
    posterize: [["levels", tr("Levels"), 2, 64, 1]],
    threshold: [["level", tr("Lightness"), 1, 255, 1]],
    brightness_contrast: [["brightness", tr("Brightness"), -100, 100, 1], ["contrast", tr("Contrast"), -100, 100, 1]],
  };
  const kind = $derived(Object.keys(settings)[0]!);
  /** For levels, which channel the sliders change; -1 stands for all. */
  let channel = $state(-1);
  const whole = $derived(Object.values(settings)[0] as Record<string, number>);
  const parts = $derived("levels" in settings ? (settings.levels.channels as Record<string, number>[]) : null);
  const values = $derived((channel >= 0 && parts?.[channel]) || whole);

  function set(field: string, v: number, key: string) {
    const next = { ...values, [field]: v };
    // The black point has to stay below the white point.
    if (field === "in_black") next.in_white = Math.max(next.in_white!, v + 1);
    if (field === "in_white") next.in_black = Math.min(next.in_black!, v - 1);
    const all = parts && channel >= 0 ? { ...whole, channels: parts.map((p, i) => (i === channel ? next : p)) } : next;
    app.run("layer.set_adjustment", { id, settings: { [kind]: all } }, key);
  }

  const RANGES = [[tr("All"), "all"], [tr("Reds"), "0"], [tr("Yellows"), "60"], [tr("Greens"), "120"], [tr("Cyans"), "180"], [tr("Blues"), "240"], [tr("Magentas"), "300"]] as const;
  const range = $derived(kind !== "hue_saturation" || values.width === 360 ? "all"
    : values.width === 30 && values.soft === 30 && RANGES.some(([, c]) => c === String(values.center)) ? String(values.center) : "own");
  const choose = (v: string) => v !== "own" && app.run("layer.set_adjustment", { id, settings: { [kind]: { ...values, ...(v === "all" ? { center: 0, width: 360, soft: 30 } : { center: Number(v), width: 30, soft: 30 }) } } as Settings });
  const photo = (next: object, key = "") => app.run("layer.set_adjustment", { id, settings: { photo_filter: { ...values, ...next } } as unknown as Settings }, key);
</script>

{#if "curves" in settings}
  <Curves {app} {id} curves={settings.curves} />
{:else if "gradient_map" in settings}
  <GradientMap {app} {id} map={settings.gradient_map} />
{:else if "photo_filter" in settings}
  <label class="row"><span>{tr("Color")}</span><input type="color" value={toHex(settings.photo_filter.color as Color)} oninput={(e) => photo({ color: fromHex(e.currentTarget.value) }, `photo-${id}`)} /></label>
  <Slider label={tr("Density")} value={settings.photo_filter.density} min={0} max={100} step={1} set={(density, key) => photo({ density }, key)} />
  <label class="check"><input type="checkbox" checked={settings.photo_filter.keep} onchange={(e) => photo({ keep: e.currentTarget.checked })} />{tr("Keep lightness")}</label>
{:else if "lookup" in settings}
  <p class="note">{tr`Colors come from a table with ${settings.lookup.size} steps per side. To use another one, open its .cube file.`}</p>
{:else if "invert" in settings}
  <p class="note">{tr("This adjustment has no settings.")}</p>
{:else}
  {#if parts}
    <label class="row"><span>{tr("Channel")}</span><select value={channel} onchange={(e) => (channel = Number(e.currentTarget.value))}>
      {#each [tr("All"), tr("Red"), tr("Green"), tr("Blue")] as name, i (name)}<option value={i - 1}>{name}</option>{/each}
    </select></label>
  {/if}
  {#if kind === "hue_saturation"}
    <label class="row"><span>{tr("Colors")}</span><select value={range} onchange={(e) => choose(e.currentTarget.value)}>
      {#each RANGES as [name, center] (name)}<option value={center}>{name}</option>{/each}
      {#if range === "own"}<option value="own">{tr("Own range")}</option>{/if}
    </select></label>
  {/if}
  {#each [...SPECS[kind]!, ...(kind === "hue_saturation" && range !== "all" ? SPECS.hue_range! : [])] as [field, label, min, max, step] (field)}
    <Slider {label} value={values[field]!} {min} {max} {step} set={(v, key) => set(field, v, key)} />
  {/each}
{/if}
