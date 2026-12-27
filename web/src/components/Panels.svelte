<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  import ActionButton from "./ActionButton.svelte";
  import Adjustment from "./Adjustment.svelte";
  import BrushSettings from "./BrushSettings.svelte";
  import FilterList from "./FilterList.svelte";
  import ColorPanel from "./ColorPanel.svelte";
  import History from "./History.svelte";
  import Info from "./Info.svelte";
  import Navigator from "./Navigator.svelte";
  import Swatches from "./Swatches.svelte";
  import Histogram from "./Histogram.svelte";
  import Layers from "./Layers.svelte";
  import Panel from "./Panel.svelte";
  import FillSettings from "./FillSettings.svelte";
  import ShapeSettings from "./ShapeSettings.svelte";
  import StyleSettings from "./StyleSettings.svelte";
  import TextSettings from "./TextSettings.svelte";
  import { tr } from "../i18n.ts";
  let { app, doc, action }: { app: App; doc: Doc; action: (id: string) => Action } = $props();
  const layer = $derived(app.layer);
</script>

<aside id="panels" aria-label={tr("Panels")}>
  <Panel {app} name="navigator" extra><Navigator {app} {doc} /></Panel>
  <Panel {app} name="info" extra><Info {app} {doc} /></Panel>
  <Panel {app} name="history" extra><History {app} {doc} /></Panel>
  <Panel {app} name="color"><ColorPanel {app} /></Panel>
  <Panel {app} name="swatches" extra><Swatches {app} {action} /></Panel>
  {#if app.kind !== "paths"}
    <Panel {app} name="brush"><BrushSettings {app} {action} /></Panel>
    <Panel {app} name="histogram"><Histogram {app} {doc} /></Panel>
  {/if}
  <Panel {app} name="properties">
    <div class="properties">
      {#if layer}
        {#key layer.id}
          {#if layer.mask}
            <div class="row">
              <label class="check"><input type="checkbox" aria-label={tr("Paint on mask")} bind:checked={() => app.editMask, (on) => app.paintOn(on ? "mask" : "pixels")} />{tr("Paint mask")}</label>
              <label class="check"><input type="checkbox" aria-label={tr("Mask on")} checked={layer.mask_enabled} onchange={() => action("mask-toggle").run()} />{tr("Mask on")}</label>
              <ActionButton {app} action={action("mask-delete")} text={tr("Delete")} />
            </div>
          {/if}
          {#if layer.text}<TextSettings {app} id={layer.id} text={layer.text} />{/if}
          {#if layer.cover}<FillSettings {app} id={layer.id} cover={layer.cover} />{/if}
          {#if layer.shape}<ShapeSettings {app} id={layer.id} shape={layer.shape} />{/if}
          {#if layer.filters.length}<FilterList {app} {layer} {action} />{/if}
          {#if layer.kind !== "adjustment"}<StyleSettings {app} {layer} />{/if}
          {#if layer.adjustment}<Adjustment {app} id={layer.id} settings={layer.adjustment} />{/if}
        {/key}
      {:else}
        <p class="note">{tr("No layer is chosen.")}</p>
      {/if}
    </div>
  </Panel>
  <Layers {app} {doc} {action} />
</aside>
