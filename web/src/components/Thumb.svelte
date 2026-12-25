<script lang="ts">
  import type { App } from "../app.svelte.ts";
  let { app, id, width, height }: { app: App; id: number; width: number; height: number } = $props();
  let canvas: HTMLCanvasElement;
  $effect(() => {
    // Any change can be one to this layer. The queue keeps the work within a small part of each frame.
    void app.state;
    app.thumbs.ask(id, canvas);
    return () => app.thumbs.drop(id);
  });
</script>

<canvas class="thumb" {width} {height} bind:this={canvas} aria-hidden="true"></canvas>
