<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  let { app, doc }: { app: App; doc: Doc } = $props();
  const now = $derived(doc.states.at(-1)!.id);
  /** Keeps the current step in sight. */
  const seen = (on: boolean) => (el: HTMLElement) => {
    if (on) el.scrollIntoView({ block: "nearest" });
  };
</script>

<ol class="steps">
  {#each [...doc.states, ...doc.later] as s, i (s.id)}
    <li><button type="button" class={{ later: i >= doc.states.length }} aria-current={s.id === now ? "step" : undefined} onclick={() => app.goTo(s.id)} {@attach seen(s.id === now)}>{s.label}</button></li>
  {/each}
</ol>
