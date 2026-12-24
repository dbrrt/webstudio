<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex } from "../color.ts";
  import { TOOLS } from "../tools.ts";
  import Icon from "./Icon.svelte";
  import IconButton from "./IconButton.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();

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

  let height = $state(0);
  /** From the corner of the strip to the pointer, while it is dragged. */
  let held: [number, number] | null = null;

  /** Moves the strip to a place in the image area. At the far edges it stays there when the window grows. A direction without room to move keeps its value. */
  function place(x: number, y: number) {
    const area = strip.offsetParent!;
    const gap = parseFloat(getComputedStyle(strip).getPropertyValue("--gap"));
    const at = (v: number, most: number, now: number) => (most <= gap ? now : v >= most ? Infinity : v - gap);
    app.moveTools(at(x, area.clientWidth - strip.offsetWidth - gap, app.toolsAt.x), at(y, area.clientHeight - strip.offsetHeight - gap, app.toolsAt.y));
  }
  function grab(e: PointerEvent & { currentTarget: HTMLElement }) {
    if (e.button) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    held = [e.clientX - strip.offsetLeft, e.clientY - strip.offsetTop];
  }
  function drag(e: PointerEvent) {
    if (held) place(e.clientX - held[0], e.clientY - held[1]);
  }
  function nudge(e: KeyboardEvent) {
    const by = { ArrowLeft: [-16, 0], ArrowRight: [16, 0], ArrowUp: [0, -16], ArrowDown: [0, 16] }[e.key];
    if (!by) return;
    e.preventDefault();
    e.stopPropagation();
    place(strip.offsetLeft + by[0]!, strip.offsetTop + by[1]!);
  }
</script>

<div id="tools" role="toolbar" aria-label="Tools" aria-orientation="vertical" tabindex="-1" bind:this={strip} bind:offsetHeight={height} onkeydown={key}
  style:--x={`${app.toolsAt.x}px`} style:--y={`${app.toolsAt.y}px`} style:--height={`${height}px`}>
  <button type="button" class="grip" title="Drag to move the tools" aria-label="Move the tools with the arrow keys" onkeydown={nudge}
    onpointerdown={grab} onpointermove={drag} onlostpointercapture={() => (held = null)}>
    <Icon name="grip" />
  </button>
  {#each TOOLS as t (t.name)}
    {#if t.apart}<hr />{/if}
    <button type="button" title={`${t.label} (${t.key.toUpperCase()})`} aria-label={t.label} aria-pressed={app.tool === t.name} tabindex={app.tool === t.name ? 0 : -1} onclick={() => (app.tool = t.name)}>
      <Icon name={t.icon} />
    </button>
  {/each}
  <hr />
  <input type="color" title="Main color" aria-label="Main color" value={toHex(app.options.color)} oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} />
  <input type="color" title="Second color" aria-label="Second color" value={toHex(app.options.back)} oninput={(e) => (app.options.back = fromHex(e.currentTarget.value))} />
  <IconButton name="swap" label="Swap colors (X)" onclick={action("colors-swap").run} />
</div>
