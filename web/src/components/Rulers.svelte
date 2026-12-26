<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { RULER } from "../aids.svelte.ts";
  import { rulerStep } from "../aids.ts";
  let { app, width, height }: { app: App; width: number; height: number } = $props();

  const k = $derived(app.view.scale / app.dpr);
  const step = $derived(rulerStep(k, 50));
  /** Short lines between the numbers, where whole pixels allow them. */
  const parts = $derived(step % 10 === 0 ? 10 : step % 5 === 0 ? 5 : step);
  function marks(from: number, length: number) {
    const small = step / parts;
    const first = Math.ceil(from / small);
    const last = Math.floor((from + length / k) / small);
    return Array.from({ length: Math.max(0, last - first + 1) }, (_, i) => first + i).map((n) => ({ n, p: (n * small - from) * k, value: n % parts === 0 ? n * small : null }));
  }
  const across = $derived(marks(app.view.x, width));
  const down = $derived(marks(app.view.y, height));
  const pointer = $derived(app.pointer && app.screen(app.pointer));
</script>

<!-- “Add a guide” in the View menu does the same by keyboard. -->
<svg class="ruler" data-ruler="y" aria-hidden="true" style:width="{width}px" style:height="{RULER}px" onpointerdown={(e) => app.aids.take("y", e)}>
  {#each across as m (m.n)}
    <line x1={m.p} x2={m.p} y1={m.value === null ? RULER - 5 : 0} y2={RULER} />
    {#if m.value !== null}<text x={m.p + 3} y="10">{m.value}</text>{/if}
  {/each}
  {#if pointer}<line class="here" x1={pointer[0]} x2={pointer[0]} y1="0" y2={RULER} />{/if}
</svg>
<svg class="ruler down" data-ruler="x" aria-hidden="true" style:width="{RULER}px" style:height="{height}px" onpointerdown={(e) => app.aids.take("x", e)}>
  {#each down as m (m.n)}
    <line y1={m.p} y2={m.p} x1={m.value === null ? RULER - 5 : 0} x2={RULER} />
    {#if m.value !== null}<text transform="translate(10 {m.p + 3}) rotate(90)">{m.value}</text>{/if}
  {/each}
  {#if pointer}<line class="here" y1={pointer[1]} y2={pointer[1]} x1="0" x2={RULER} />{/if}
  <rect width={RULER} height={RULER} />
</svg>
