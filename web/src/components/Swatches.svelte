<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { toHex } from "../color.ts";
  import type { Swatch } from "../palette.ts";
  import ActionButton from "./ActionButton.svelte";
  import { tr } from "../i18n.ts";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();
  const { swatches } = $derived(app);
  const label = ({ name, color }: Swatch) => (name && name !== toHex(color) ? `${name}, ${toHex(color)}` : toHex(color));
  const now = $derived(toHex(app.options.color));
</script>

<div class="properties">
  <div class="swatches">
    {#each swatches.list as s, i (toHex(s.color))}
      <button type="button" title={label(s)} aria-label={label(s)} aria-pressed={toHex(s.color) === now} style:background-color={toHex(s.color)}
        onclick={(e) => (app.options[e.shiftKey ? "back" : "color"] = [...s.color])}
        onkeydown={(e) => {
          if (e.key !== "Delete") return;
          e.stopPropagation();
          swatches.remove(i);
        }}></button>
    {/each}
  </div>
  <div class="row">
    <ActionButton {app} action={action("swatch-add")} text={tr("Add main color")} />
    <ActionButton {app} action={action("swatch-remove")} text={tr("Remove")} />
  </div>
</div>
