<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { Cover } from "../engine.ts";
  import Slider from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app, id, cover }: { app: App; id: number; cover: Cover } = $props();

  const set = (change: Partial<Cover>, key = "", pattern = 0) => app.run("layer.set_fill", { id, fill: { ...cover, ...change }, ...(pattern ? { pattern } : {}) }, key);
  const percent = (v: number) => `${Math.round(v * 100)}%`;
  /** A layer that has no pattern yet takes the one in use. */
  function kind(e: Event & { currentTarget: HTMLSelectElement }) {
    const to = e.currentTarget.value as Cover["kind"];
    const pattern = to === "pattern" ? app.options.pattern || app.brushes.patterns[0]?.id || 0 : 0;
    if (to === "pattern" && !pattern) app.notice(tr("Make a pattern first: select an area and choose “Make a pattern from the selection”."));
    else if (set({ kind: to }, "", pattern)) return;
    e.currentTarget.value = cover.kind;
  }
  function place(end: "from" | "to", axis: 0 | 1, e: Event & { currentTarget: HTMLInputElement }) {
    const v = e.currentTarget.valueAsNumber;
    const point: [number, number] = [...cover[end]];
    point[axis] = v;
    if (!e.currentTarget.checkValidity() || Number.isNaN(v) || !set({ [end]: point })) e.currentTarget.value = String(cover[end][axis]);
  }
</script>

<label class="row"><span>{tr("Fill")}</span>
  <select aria-label={tr("Kind of fill")} value={cover.kind} onchange={kind}><option value="solid">{tr("Color")}</option><option value="gradient">{tr("Gradient")}</option><option value="pattern">{tr("Pattern")}</option></select>
</label>
{#if cover.kind === "pattern"}
  {#if app.brushes.patterns.length}
    <label class="row"><span>{tr("Pattern")}</span>
      <select aria-label={tr("Pattern of the layer")} value="0" onchange={(e) => { set({}, "", Number(e.currentTarget.value)); e.currentTarget.value = "0"; }}>
        <option value="0">{tr`${cover.size[0]} × ${cover.size[1]}, in use`}</option>
        {#each app.brushes.patterns as p, i (p.id)}<option value={String(p.id)}>{tr`Pattern ${i + 1}, ${p.width} × ${p.height}`}</option>{/each}
      </select>
    </label>
  {/if}
{:else}
  {#each cover.kind === "solid" ? [["color", tr("Color")]] as const : [["color", tr("First color")], ["end", tr("Last color")]] as const as [part, label] (part)}
    <label class="row"><span>{label}</span><input type="color" value={toHex(cover[part] as Color)} oninput={(e) => set({ [part]: fromHex(e.currentTarget.value) }, `cover-${part}-${id}`)} /></label>
  {/each}
{/if}
{#if cover.kind === "gradient"}
  <Slider label={tr("First opacity")} value={cover.opacity} min={0} max={1} step={0.01} show={percent} set={(opacity, key) => set({ opacity }, key)} />
  <Slider label={tr("Last opacity")} value={cover.end_opacity} min={0} max={1} step={0.01} show={percent} set={(end_opacity, key) => set({ end_opacity }, key)} />
  <label class="check"><input type="checkbox" checked={cover.radial} onchange={(e) => set({ radial: e.currentTarget.checked })} />{tr("From the middle outward")}</label>
  {#each [["from", tr("Start")], ["to", tr("End")]] as const as [end, label] (end)}
    <div class="row"><span>{label} (px)</span>
      {#each ["across", "down"] as const as axis, i (axis)}
        <input type="number" step="any" min="-100000" max="100000" aria-label={axis === "across" ? tr`${label} across (px)` : tr`${label} down (px)`} value={cover[end][i]} onchange={(e) => place(end, i as 0 | 1, e)} />
      {/each}
    </div>
  {/each}
{/if}
