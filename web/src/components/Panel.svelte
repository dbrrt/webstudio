<script lang="ts">
  import type { Snippet } from "svelte";
  import type { App } from "../app.svelte.ts";
  import Icon from "./Icon.svelte";
  let { app, name, children }: { app: App; name: keyof App["panels"]; children: Snippet } = $props();
  const title = $derived(name[0]!.toUpperCase() + name.slice(1));
  const open = $derived(app.panels[name]);
</script>

<section id={name} class={["panel", { open }]} aria-label={title}>
  <h2><button type="button" aria-expanded={open} onclick={() => (app.panels[name] = !open)}><Icon name="right" />{title}</button></h2>
  {#if open}{@render children()}{/if}
</section>
