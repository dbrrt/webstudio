<script lang="ts">
  import type { Snippet } from "svelte";
  import type { App } from "../app.svelte.ts";
  import Icon from "./Icon.svelte";
  import IconButton from "./IconButton.svelte";
  import { named, tr } from "../i18n.ts";
  let { app, name, extra = false, children }: { app: App; name: keyof App["panels"]; extra?: boolean; children: Snippet } = $props();
  const title = $derived(named(name));
  const open = $derived(app.panels[name]);
</script>

<!-- An extra panel is only there while it is open, so that the others keep their room. -->
{#if !extra}
  <section id={name} class={["panel", { open }]} aria-label={title}>
    <h2><button type="button" aria-expanded={open} onclick={() => (app.panels[name] = !open)}><Icon name="right" />{title}</button></h2>
    {#if open}{@render children()}{/if}
  </section>
{:else if open}
  <section id={name} class="panel open" aria-label={title}>
    <div class="extra">
      <h2>{title}</h2>
      <IconButton name="close" label={tr`Close the ${title} panel`} onclick={() => { app.panels[name] = false; app.renderer.canvas.focus({ preventScroll: true }); }} />
    </div>
    {@render children()}
  </section>
{/if}
