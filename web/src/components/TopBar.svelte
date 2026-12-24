<script lang="ts">
  import { closeDocument, showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();
</script>

<header id="top">
  <strong class="brand">WebStudio</strong>
  <ActionButton {app} action={action("open")} text="Open" />
  <ActionButton {app} action={action("new")} text="New" />
  <nav class="tabs" aria-label="Documents">
    {#each app.state.documents as d (d.id)}
      <div class={["tab", { active: d.id === app.doc?.id }]}>
        <button type="button" aria-current={d.id === app.doc?.id ? "true" : undefined} title={app.unsaved(d.id) ? "Has unsaved changes" : ""}
          onclick={() => app.run("document.activate", { id: d.id })}>{d.name}{app.unsaved(d.id) ? " •" : ""}</button>
        <IconButton name="close" label={`Close ${d.name}`} onclick={() => closeDocument(app, d.id)} />
      </div>
    {/each}
  </nav>
  <IconButton name="undo" label={app.doc?.undo ? `Undo: ${app.doc.undo}` : "Undo"} disabled={!app.doc?.undo} onclick={action("undo").run} />
  <IconButton name="redo" label={app.doc?.redo ? `Redo: ${app.doc.redo}` : "Redo"} disabled={!app.doc?.redo} onclick={action("redo").run} />
  <IconButton name="search" label={`Find an action (${showKeys("Mod+K")})`} onclick={action("find").run} />
  <ActionButton {app} action={action("save")} text="Save" />
  <ActionButton {app} action={action("export")} text="Export" primary />
</header>
