<script lang="ts">
  import { showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex } from "../color.ts";
  import { toolsOf } from "../tools.ts";
  import Icon from "./Icon.svelte";
  import IconButton from "./IconButton.svelte";
  import { tr } from "../i18n.ts";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();

  /** Names the keys as well, if there are any. */
  const hint = (label: string, id: string) => {
    const { keys } = action(id);
    return keys ? `${label} (${showKeys(keys)})` : label;
  };
  let strip: HTMLElement;
  /** Arrow keys move the focus, so that Tab passes the tools in one step. */
  function key(e: KeyboardEvent) {
    const all = [...strip.querySelectorAll<HTMLElement>("button[aria-pressed]")];
    const at = all.indexOf(e.target as HTMLElement);
    const by = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
    if (at < 0 || !by) return;
    e.preventDefault();
    e.stopPropagation();
    all.at((at + by) % all.length)!.focus();
  }
</script>

<div id="tools" role="toolbar" aria-label={tr("Tools")} aria-orientation="vertical" tabindex="-1" bind:this={strip} onkeydown={key}>
  {#each toolsOf(app) as t (t.name)}
    {#if t.apart}<hr />{/if}
    <button type="button" title={hint(t.label, `tool-${t.name}`)} aria-label={t.label} aria-pressed={app.tool === t.name} tabindex={app.tool === t.name ? 0 : -1} onclick={() => (app.tool = t.name)}>
      <Icon name={t.icon} />
    </button>
  {/each}
  <hr />
  <input type="color" title={tr("Main color")} aria-label={tr("Main color")} value={toHex(app.options.color)} oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} />
  <input type="color" title={tr("Second color")} aria-label={tr("Second color")} value={toHex(app.options.back)} oninput={(e) => (app.options.back = fromHex(e.currentTarget.value))} />
  <IconButton name="swap" label={hint(tr("Swap colors"), "colors-swap")} onclick={action("colors-swap").run} />
</div>
