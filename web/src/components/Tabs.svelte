<script lang="ts">
  import { closeDocument } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import IconButton from "./IconButton.svelte";
  let { app }: { app: App } = $props();
</script>

{#if app.state.documents.length}
  <nav id="tabs" aria-label="Documents">
    {#each app.state.documents as d (d.id)}
      <div class={["tab", { active: d.id === app.doc?.id }]}>
        <button type="button" aria-current={d.id === app.doc?.id ? "true" : undefined} title={app.unsaved(d.id) ? "Has unsaved changes" : ""}
          onclick={() => app.run("document.activate", { id: d.id })}>{d.name}{app.unsaved(d.id) ? " •" : ""}</button>
        <IconButton name="close" label={`Close ${d.name}`} onclick={() => closeDocument(app, d.id)} />
      </div>
    {/each}
  </nav>
{/if}
