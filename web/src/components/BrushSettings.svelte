<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import ActionButton from "./ActionButton.svelte";
  import Slider from "./Slider.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();
  const o = $derived(app.options);
  const percent = (v: number) => `${Math.round(v * 100)}%`;
  const MIRRORS = [["none", "Off"], ["across", "Left and right"], ["down", "Top and bottom"], ["both", "All four corners"], ["turn", "Around the middle"]] as const;
</script>

<div class="properties">
  {#if app.brushes.list.length}
    <label class="row"><span>Saved brush</span>
      <select value="" onchange={(e) => {
        const b = app.brushes.list.find((x) => x.name === e.currentTarget.value);
        e.currentTarget.value = "";
        if (b) app.brushes.use(b);
      }}>
        <option value="">Choose</option>
        {#each app.brushes.list as b (b.name)}<option>{b.name}</option>{/each}
      </select>
    </label>
  {/if}
  <label class="row"><span>Tip</span>
    <select value={String(o.tip)} onchange={(e) => (app.options.tip = Number(e.currentTarget.value))}>
      <option value="0">Round</option>
      {#each app.brushes.tips as t, i (t.id)}<option value={String(t.id)}>{`Tip ${i + 1}, ${t.width} × ${t.height}`}</option>{/each}
    </select>
  </label>
  <Slider label="Spacing" value={o.spacing} min={0.01} max={3} step={0.01} show={percent} set={(v) => (app.options.spacing = v)} />
  <Slider label="Angle" value={o.angle} min={-180} max={180} step={1} show={(v) => `${v}°`} set={(v) => (app.options.angle = v)} />
  <Slider label="Roundness" value={o.roundness} min={0.02} max={1} step={0.01} show={percent} set={(v) => (app.options.roundness = v)} />
  <Slider label="Scatter" value={o.scatter} min={0} max={5} step={0.05} show={percent} set={(v) => (app.options.scatter = v)} />
  <Slider label="Size variation" value={o.vary} min={0} max={1} step={0.01} show={percent} set={(v) => (app.options.vary = v)} />
  <Slider label="Flow" value={o.flow} min={0.01} max={1} step={0.01} show={percent} set={(v) => (app.options.flow = v)} />
  <Slider label="Smoothing" value={o.smooth} min={0} max={1} step={0.01} show={percent} set={(v) => (app.options.smooth = v)} />
  <label class="check"><input type="checkbox" bind:checked={app.options.airbrush} />Keep painting while held still</label>
  <label class="row"><span>Symmetry</span>
    <select bind:value={app.options.mirror}>{#each MIRRORS as [value, text] (value)}<option {value}>{text}</option>{/each}</select>
  </label>
  {#if o.mirror === "turn"}
    <Slider label="Turns" value={o.turns} min={2} max={16} step={1} set={(v) => (app.options.turns = v)} />
  {/if}
  <div class="row">
    <ActionButton {app} action={action("brush-save")} text="Save brush" />
    <ActionButton {app} action={action("brush-tip")} text="Make a tip" />
  </div>
</div>
