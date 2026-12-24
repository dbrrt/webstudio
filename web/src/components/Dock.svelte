<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { TOOLS } from "../tools.ts";
  import Icon from "./Icon.svelte";
  let { app }: { app: App } = $props();
</script>

<div id="dock" role="toolbar" aria-label="Tools">
  {#each TOOLS as t (t.name)}
    <button type="button" title={`${t.label} (${t.key.toUpperCase()})`} aria-pressed={app.tool === t.name} onclick={() => (app.tool = t.name)}>
      <Icon name={t.icon} /><span>{t.label}</span>
    </button>
  {/each}
</div>
