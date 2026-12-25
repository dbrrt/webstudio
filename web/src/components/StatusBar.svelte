<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  let { app, doc, action }: { app: App; doc: Doc; action: (id: string) => Action } = $props();
</script>

<footer id="status">
  <IconButton name="minus" label="Zoom out" onclick={action("zoom-out").run} />
  <button type="button" class="percent" title="Zoom to 100%" aria-label="Zoom to 100%" onclick={action("zoom-100").run}>{Math.round((app.view.scale / app.dpr) * 100)}%</button>
  <IconButton name="plus" label="Zoom in" onclick={action("zoom-in").run} />
  <ActionButton {app} action={action("zoom-fit")} text="Fit" />
  {#if app.recorder.on}
    <span class="recording">Recording, {app.recorder.count} {app.recorder.count === 1 ? "step" : "steps"}</span>
    <ActionButton {app} action={action("record")} text="Stop recording" />
  {/if}
  <span class="note">{doc.width} × {doc.height} px</span>
</footer>
