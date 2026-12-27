<script lang="ts">
  import type { TextureApp } from "../texture-boot.svelte.ts";
  import { tr } from "../i18n.ts";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: TextureApp } = $props();
  let file = $state<HTMLInputElement>();
  let canvas = $state<HTMLCanvasElement>();
  const tools = [
    { name: "paint", label: tr("Paint") },
    { name: "erase", label: tr("Erase") },
    { name: "fill", label: tr("Fill") },
  ];
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);

  function draw() {
    if (!canvas) return;
    const w = app.state.width, h = app.state.height;
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext("2d")!;
    ctx.putImageData(new ImageData(new Uint8ClampedArray(app.engine.pixels()), w, h), 0, 0);
  }

  $effect(() => {
    app.state.layers;
    app.state.undo;
    draw();
  });

  function paint(e: MouseEvent) {
    if (!canvas) return;
    const box = canvas.getBoundingClientRect();
    const x = Math.floor((e.clientX - box.left) / box.width * app.state.width);
    const y = Math.floor((e.clientY - box.top) / box.height * app.state.height);
    app.run(app.tool === "erase" ? "paint.erase" : app.tool === "fill" ? "paint.fill" : "paint.dot", { x, y });
  }
</script>

<div id="texture">
  <header id="top">
    <ProductSwitch kind="texture" tool={current} />
    <button type="button" onclick={() => app.run("project.new", { name: tr("Untitled"), mesh: "cube" })}>{tr("New project")}</button>
    <button type="button" onclick={() => file?.click()}>{tr("Open project")}</button>
    <button type="button" onclick={() => app.save()}>{tr("Save project")}</button>
    <button type="button" onclick={() => app.run("edit.undo")}>{tr("Undo")}</button>
    <button type="button" onclick={() => app.run("bake.maps")}>{tr("Bake maps")}</button>
    <button type="button" onclick={() => app.run("layer.add", { kind: "fill", name: tr("Fill") })}>{tr("Add fill layer")}</button>
    <button type="button" onclick={() => app.run("layer.mask", { white: true })}>{tr("Add mask")}</button>
    <button type="button" onclick={() => app.run("export.png")}>{tr("Export PNG")}</button>
    <button type="button" onclick={() => app.run("render.trace", { samples: 8 })}>{tr("Trace preview")}</button>
    <span class="grow"></span>
  </header>
  <div id="workspace">
    <aside id="sets">
      <div class="panel-head"><strong>{tr("Layers")}</strong></div>
      {#each app.state.layers as layer (layer.id)}
        <button type="button" class="file">{layer.name}</button>
      {/each}
    </aside>
    <section id="view">
      <div id="tools">
        {#each tools as tool (tool.name)}
          <button type="button" aria-label={tool.label} aria-pressed={app.tool === tool.name} onclick={() => app.run("tool.set", { name: tool.name })}>{tool.label}</button>
        {/each}
      </div>
      <canvas bind:this={canvas} aria-label={tr("Texture view")} onclick={paint}></canvas>
    </section>
  </div>
  <footer id="status">{app.notice || (app.state.baked ? tr("Maps are baked.") : "TextureFool")}</footer>
  <input bind:this={file} type="file" hidden accept=".texturefool" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.openFile(f); }} />
  {#if app.recover}
    <dialog open>
      <p>{tr("Recover unsaved work?")}</p>
      <button type="submit" onclick={() => app.takeRecovery()}>{tr("Recover")}</button>
    </dialog>
  {/if}
</div>
