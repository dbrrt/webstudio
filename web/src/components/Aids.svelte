<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import type { Doc, Guide } from "../engine.ts";
  import { measured } from "../aids.ts";
  import { digits } from "../i18n.ts";
  let { app, doc }: { app: App; doc: Doc } = $props();

  const k = $derived(app.view.scale / app.dpr);
  const { aids } = $derived(app);
  // A line that is far away would make browsers round what is close.
  const FAR = 20000;
  const at = (g: Guide) => (g.axis === "x" ? (g.at - app.view.x) * k : (g.at - app.view.y) * k);
  const ends = (g: Guide) => (g.axis === "x" ? { x1: at(g), x2: at(g), y1: -FAR, y2: FAR } : { x1: -FAR, x2: FAR, y1: at(g), y2: at(g) });
  const guides = $derived.by(() => {
    const { held } = aids;
    const all = doc.guides.map((guide, index) => ({ guide: held?.index === index ? held.guide : guide, index }));
    return held?.index === -1 ? [...all, { guide: held.guide, index: -1 }] : all;
  });
  const cell = $derived.by(() => {
    let size = aids.gridSize;
    // Lines that touch each other would hide the picture.
    while (size * k < 6) size *= 5;
    return size * k;
  });
  const corner = $derived(app.screen([0, 0]));
  const line = $derived(app.tool === "measure" && aids.line ? aids.line.map(app.screen) : null);
  const label = $derived(aids.line ? `${digits(measured(...aids.line).distance, 1)} px` : "");
</script>

<!-- The View menu adds, moves and removes guides by keyboard. -->
<svg id="aids" aria-hidden="true">
  {#if aids.grid}
    <defs><pattern id="grid" patternUnits="userSpaceOnUse" x={corner[0]} y={corner[1]} width={cell} height={cell}><path d="M{cell} 0H0V{cell}" /></pattern></defs>
    <rect class="grid" x={corner[0]} y={corner[1]} width={doc.width * k} height={doc.height * k} fill="url(#grid)" />
  {/if}
  {#if aids.guides}
    {#each guides as { guide, index } (index)}
      <line class="guide" data-guide={index} {...ends(guide)} />
      {#if app.tool === "move"}
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <line class={["grip", guide.axis]} {...ends(guide)} onpointerdown={(e) => aids.take(guide.axis, e, index)} />
      {/if}
    {/each}
  {/if}
  {#if app.tool === "slice"}
    {#each doc.slices as s, i (i)}
      <g transform="translate({app.screen([s.x, s.y]).join(' ')})">
        <rect class="slice" data-slice={i} width={s.width * k} height={s.height * k} />
        <text class="slice" x="5" y="15">{s.name}</text>
      </g>
    {/each}
  {/if}
  {#each aids.lines as l (l.axis)}<line class="hit" {...ends(l)} />{/each}
  {#if line}
    <line class="measure" x1={line[0]![0]} y1={line[0]![1]} x2={line[1]![0]} y2={line[1]![1]} />
    {#each line as p, i (i)}<path class="measure" d="M{p[0] - 5} {p[1]}h10M{p[0]} {p[1] - 5}v10" />{/each}
    <text x={(line[0]![0] + line[1]![0]) / 2} y={(line[0]![1] + line[1]![1]) / 2 - 8}>{label}</text>
  {/if}
</svg>
