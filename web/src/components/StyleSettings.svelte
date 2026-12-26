<script lang="ts">
  import { EFFECTS, toggleEffect } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import { MODES, type Layer, type Style } from "../engine.ts";
  import Slider from "./Slider.svelte";
  import { named, tr } from "../i18n.ts";
  let { app, layer }: { app: App; layer: Layer } = $props();

  type Kind = keyof Style;
  type Spec = [field: string, label: string, min: number, max: number, step: number];
  const OPACITY: Spec = ["opacity", tr("Opacity"), 0, 1, 0.01];
  const LIGHT: Spec = ["angle", tr("Light from (°)"), -180, 180, 1];
  const SPECS: Record<Kind, Spec[]> = {
    shadow: [OPACITY, LIGHT, ["distance", tr("Distance"), 0, 200, 1], ["size", tr("Softness"), 0, 100, 1]],
    glow: [OPACITY, ["size", tr("Size"), 1, 100, 1]],
    stroke: [OPACITY, ["width", tr("Width"), 1, 50, 1]],
    overlay: [OPACITY],
    inner_shadow: [OPACITY, LIGHT, ["distance", tr("Distance"), 0, 200, 1], ["size", tr("Softness"), 0, 100, 1]],
    inner_glow: [OPACITY, ["size", tr("Size"), 1, 100, 1]],
    bevel: [["size", tr("Size"), 1, 100, 1], ["soft", tr("Softness"), 0, 50, 1], ["strength", tr("Strength"), 0, 5, 0.05], LIGHT, ["light_opacity", tr("Light opacity"), 0, 1, 0.01], ["shade_opacity", tr("Shade opacity"), 0, 1, 0.01]],
    gradient: [["opacity", tr("First opacity"), 0, 1, 0.01], ["end_opacity", tr("Last opacity"), 0, 1, 0.01], ["angle", tr("Direction (°)"), -180, 180, 1]],
    pattern: [OPACITY],
  };
  const COLORS: Partial<Record<Kind, [field: string, label: string][]>> = { bevel: [["light", tr("light color")], ["shade", tr("shade color")]], gradient: [["color", tr("first color")], ["end", tr("last color")]], pattern: [] };
  const colors = (kind: Kind) => COLORS[kind] ?? [["color", tr("color")]];
  const KINDS = Object.keys(EFFECTS) as Kind[];

  /** What the controls show while the engine still draws an earlier value. */
  let draft: Style | null = $state.raw(null);
  let latest = 0;
  const now = $derived(draft ?? layer.style);
  const of = (kind: Kind) => now?.[kind] as Record<string, unknown> | null | undefined;
  const rows = $derived(KINDS.map((kind) => ({ kind, effect: of(kind) })));
  async function set(kind: Kind, field: string, v: unknown, key = "") {
    draft = { ...now, [kind]: { ...of(kind), [field]: v } };
    const mine = ++latest;
    await app.follow("layer.set_style", { id: layer.id, style: draft }, key);
    if (mine === latest) draft = null;
  }
</script>

{#each rows as { kind, effect } (kind)}
  <div class="row">
    <label class="check"><input type="checkbox" checked={!!effect} onchange={() => toggleEffect(app, kind)} />{EFFECTS[kind].title}</label>
    {#if effect}
      {#each colors(kind) as [field, label] (field)}
        <input type="color" aria-label={tr`${EFFECTS[kind].title} ${label}`} value={toHex(effect[field] as Color)} oninput={(e) => set(kind, field, fromHex(e.currentTarget.value), `style-${kind}-${field}-${layer.id}`)} />
      {/each}
    {/if}
  </div>
  {#if effect}
    <div class="effect" role="group" aria-label={EFFECTS[kind].title}>
      {#if kind === "pattern"}
        <select aria-label={tr("Pattern overlay")} value={String(effect.id)} onchange={(e) => set(kind, "id", Number(e.currentTarget.value))}>
          {#if !app.brushes.patterns.some((p) => p.id === effect.id)}<option value={String(effect.id)}>{tr("In use")}</option>{/if}
          {#each app.brushes.patterns as p, i (p.id)}<option value={String(p.id)}>{tr`Pattern ${i + 1}, ${p.width} × ${p.height}`}</option>{/each}
        </select>
      {/if}
      {#if kind === "stroke"}
        <select aria-label={tr("Outline position")} value={effect.position} onchange={(e) => set(kind, "position", e.currentTarget.value)}><option value="outside">{tr("Outside")}</option><option value="center">{tr("Centered")}</option><option value="inside">{tr("Inside")}</option></select>
      {/if}
      {#each SPECS[kind] as [field, label, min, max, step] (field)}
        <Slider {label} value={effect[field] as number} {min} {max} {step} show={field.endsWith("opacity") ? (v) => `${Math.round(v * 100)}%` : undefined} set={(v, key) => set(kind, field, v, key)} />
      {/each}
      {#if kind === "gradient"}
        <label class="check"><input type="checkbox" checked={!!effect.radial} onchange={(e) => set(kind, "radial", e.currentTarget.checked)} />{tr("From the middle outward")}</label>
      {/if}
      {#each kind === "bevel" ? [["light_mode", tr("Light blend")], ["shade_mode", tr("Shade blend")]] : [["mode", tr("Blend")]] as [field, label] (field)}
        <label class="row"><span>{label}</span>
          <select aria-label={`${EFFECTS[kind].title}: ${label}`} value={effect[field!]} onchange={(e) => set(kind, field!, e.currentTarget.value)}>{#each MODES as m (m)}<option value={m}>{named(m)}</option>{/each}</select>
        </label>
      {/each}
    </div>
  {/if}
{/each}
