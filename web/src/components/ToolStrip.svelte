<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex } from "../color.ts";
  import { TOOLS } from "../tools.ts";
  import Icon from "./Icon.svelte";
  import IconButton from "./IconButton.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();
</script>

<div id="tools" role="toolbar" aria-label="Tools" aria-orientation="vertical">
  {#each TOOLS as t (t.name)}
    {#if t.apart}<hr />{/if}
    <button type="button" title={`${t.label} (${t.key.toUpperCase()})`} aria-label={t.label} aria-pressed={app.tool === t.name} onclick={() => (app.tool = t.name)}>
      <Icon name={t.icon} />
    </button>
  {/each}
  <div class="colors">
    <input type="color" title="Main color" aria-label="Main color" value={toHex(app.options.color)} oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} />
    <input type="color" title="Second color" aria-label="Second color" value={toHex(app.options.back)} oninput={(e) => (app.options.back = fromHex(e.currentTarget.value))} />
  </div>
  <IconButton name="swap" label="Swap colors (X)" onclick={action("colors-swap").run} />
</div>
