<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  import { language, tr } from "../i18n.ts";
  let { app, doc }: { app: App; doc: Doc } = $props();

  const SIZE = 256;
  /** For how long to count before the interface gets a turn, in ms. */
  const SLICE = 8;
  let counts = $state.raw<Uint32Array | null>(null);

  $effect(() => {
    const { width, height } = doc; // a new state arrives with every change
    let open = true;
    void (async () => {
      // Quick changes, such as those of a slider, are counted once.
      await new Promise((r) => setTimeout(r, 150));
      const sum = new Uint32Array(1024);
      let until = performance.now() + SLICE;
      for (let y = 0; y < height; y += SIZE) for (let x = 0; x < width; x += SIZE) {
        if (performance.now() > until) {
          await new Promise((r) => setTimeout(r, 0));
          until = performance.now() + SLICE;
        }
        if (!open) return;
        app.engine.histogram(x, y, Math.min(SIZE, width - x), Math.min(SIZE, height - y)).forEach((v, i) => (sum[i]! += v));
      }
      counts = sum;
    })().catch((e) => open && app.fail(e));
    return () => (open = false);
  });

  const total = $derived(counts ? counts.subarray(768).reduce((a, b) => a + b, 0) : 0);
  const mean = $derived(counts && total ? counts.subarray(768).reduce((a, n, v) => a + n * v, 0) / total : 0);
  /** Single high peaks, such as a plain background, would flatten the rest. */
  const top = $derived(counts ? Math.max(1, [...counts].sort((a, b) => b - a)[12]!) : 1);
  const area = (c: number) => `M0 100${[...counts!.subarray(c * 256, c * 256 + 256)].map((n, x) => `L${x} ${(100 - Math.min(1, n / top) * 100).toFixed(1)}`).join("")}L255 100Z`;
</script>

<div class="properties">
  {#if counts}
    <svg class="histogram" viewBox="0 0 255 100" preserveAspectRatio="none" aria-hidden="true">
      {#each ["red", "green", "blue", "light"] as name, c (name)}<path class={name} d={area(c)} />{/each}
    </svg>
    <p class="numbers">{tr`${total.toLocaleString(language)} pixels. Average ${Math.round(mean)} of 255.`}</p>
  {:else}
    <p class="note">{tr("Counting…")}</p>
  {/if}
</div>
