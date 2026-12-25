<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import type { Color } from "../color.ts";
  import type { Doc } from "../engine.ts";
  import ActionButton from "./ActionButton.svelte";
  import Adjustment from "./Adjustment.svelte";
  import BrushSettings from "./BrushSettings.svelte";
  import FilterList from "./FilterList.svelte";
  import Histogram from "./Histogram.svelte";
  import Layers from "./Layers.svelte";
  import Panel from "./Panel.svelte";
  import FillSettings from "./FillSettings.svelte";
  import ShapeSettings from "./ShapeSettings.svelte";
  import Slider from "./Slider.svelte";
  import StyleSettings from "./StyleSettings.svelte";
  import TextSettings from "./TextSettings.svelte";
  let { app, doc, action }: { app: App; doc: Doc; action: (id: string) => Action } = $props();
  const layer = $derived(app.layer);
</script>

<aside id="panels" aria-label="Panels">
  <Panel {app} name="color">
    <div class="properties">
      {#each ["Red", "Green", "Blue"] as label, i (label)}
        <Slider {label} value={app.options.color[i]!} min={0} max={255} step={1} set={(v) => (app.options.color = app.options.color.with(i, v) as Color)} />
      {/each}
    </div>
  </Panel>
  <Panel {app} name="brush"><BrushSettings {app} {action} /></Panel>
  <Panel {app} name="histogram"><Histogram {app} {doc} /></Panel>
  <Panel {app} name="properties">
    <div class="properties">
      {#if layer?.mask || layer?.adjustment || layer?.kind === "pixel"}
        {#key layer.id}
          {#if layer.mask}
            <div class="row">
              <label class="check"><input type="checkbox" aria-label="Paint on mask" bind:checked={() => app.editMask, (on) => app.paintOn(on ? "mask" : "pixels")} />Paint mask</label>
              <label class="check"><input type="checkbox" aria-label="Mask on" checked={layer.mask_enabled} onchange={() => action("mask-toggle").run()} />Mask on</label>
              <ActionButton {app} action={action("mask-delete")} text="Delete" />
            </div>
          {/if}
          {#if layer.text}<TextSettings {app} id={layer.id} text={layer.text} />{/if}
          {#if layer.cover}<FillSettings {app} id={layer.id} cover={layer.cover} />{/if}
          {#if layer.shape}<ShapeSettings {app} id={layer.id} shape={layer.shape} />{/if}
          {#if layer.filters.length}<FilterList {app} {layer} {action} />{/if}
          {#if layer.kind === "pixel"}<StyleSettings {app} {layer} />{/if}
          {#if layer.adjustment}<Adjustment {app} id={layer.id} settings={layer.adjustment} />{/if}
        {/key}
      {:else}
        <p class="note">{layer ? "This layer has no mask or adjustment." : "No layer is chosen."}</p>
      {/if}
    </div>
  </Panel>
  <Layers {app} {doc} {action} />
</aside>
