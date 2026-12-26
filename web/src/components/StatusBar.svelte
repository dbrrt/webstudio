<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  import { tr } from "../i18n.ts";
  let { app, doc, action }: { app: App; doc: Doc; action: (id: string) => Action } = $props();
</script>

<footer id="status">
  <IconButton name="minus" label={tr("Zoom out")} onclick={action("zoom-out").run} />
  <button type="button" class="percent" title={tr("Zoom to 100%")} aria-label={tr("Zoom to 100%")} onclick={action("zoom-100").run}>{Math.round((app.view.scale / app.dpr) * 100)}%</button>
  <IconButton name="plus" label={tr("Zoom in")} onclick={action("zoom-in").run} />
  <ActionButton {app} action={action("zoom-fit")} text={tr("Fit")} />
  {#if app.recorder.on}
    <span class="recording">{app.recorder.count === 1 ? tr("Recording, 1 step") : tr`Recording, ${app.recorder.count} steps`}</span>
    <ActionButton {app} action={action("record")} text={tr("Stop recording")} />
  {/if}
  <span class="note">{doc.width} × {doc.height} px</span>
</footer>
