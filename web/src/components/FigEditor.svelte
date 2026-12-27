<script lang="ts">
  import type { FigApp } from "../fig-boot.svelte.ts";
  import { tr } from "../i18n.ts";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: FigApp } = $props();
  let file = $state<HTMLInputElement>();
  let canvas = $state<HTMLCanvasElement>();
  const tools = [
    { name: "move", label: tr("Move") },
    { name: "frame", label: tr("Frame") },
    { name: "rectangle", label: tr("Rectangle") },
    { name: "ellipse", label: tr("Ellipse") },
    { name: "text", label: tr("Text") },
    { name: "hand", label: tr("Hand") },
  ];
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);

  function draw() {
    if (!canvas) return;
    canvas.width = 800;
    canvas.height = 600;
    const ctx = canvas.getContext("2d")!;
    ctx.fillStyle = "#1a1c1e";
    ctx.fillRect(0, 0, 800, 600);
    for (const layer of app.state.layers) {
      ctx.fillStyle = layer.kind === "frame" ? "#2c3330" : "#f0a35e";
      ctx.fillRect(layer.x, layer.y, layer.w, layer.h);
      ctx.fillStyle = "#f4f7f2";
      ctx.fillText(layer.text || layer.name, layer.x + 6, layer.y + 16);
    }
  }

  $effect(() => {
    app.state.layers;
    draw();
  });

  function add() {
    const kind = app.tool === "frame" ? "layer.add.frame" : app.tool === "ellipse" ? "layer.add.ellipse" : app.tool === "text" ? "layer.add.text" : "layer.add.rectangle";
    if (app.tool === "move" || app.tool === "hand") return;
    app.run(kind, { name: current.label });
  }
</script>

<div id="fig">
  <header id="top">
    <ProductSwitch kind="fig" tool={current} />
    <div id="menus">
      <div class="menu">
        <button type="button">{tr("File")}</button>
      </div>
    </div>
    <button type="button" onclick={() => app.run("document.new", { name: tr("Untitled") })}>{tr("New file")}</button>
    <button type="button" onclick={() => file?.click()}>{tr("Open file")}</button>
    <button type="button" onclick={() => app.save()}>{tr("Save file")}</button>
    <button type="button" onclick={() => app.run("edit.undo")}>{tr("Undo")}</button>
    <button type="button" onclick={() => app.run("layout.auto", { id: app.state.layers[0]?.id, dir: "row" })}>{tr("Auto layout")}</button>
    <button type="button" onclick={() => app.state.layers[0] && app.run("component.create", { id: app.state.layers[0].id })}>{tr("Make component")}</button>
    <button type="button" onclick={() => app.run("variable.set", { name: "accent", value: "#112233" })}>{tr("Add variable")}</button>
    <button type="button" onclick={() => app.state.layers[0] && app.state.layers[1] && app.run("prototype.link", { from: app.state.layers[0].id, to: app.state.layers[1].id })}>{tr("Link screens")}</button>
    <button type="button" onclick={() => app.state.layers[0] && app.run("inspect.css", { id: app.state.layers[0].id })}>{tr("Read CSS")}</button>
    <button type="button" onclick={() => app.run("document.new", { name: tr("Untitled"), board: true })}>{tr("New board")}</button>
    <button type="button" onclick={() => app.run("board.sticky")}>{tr("Add sticky")}</button>
    <button type="button" onclick={() => app.run("export.png")}>{tr("Export PNG")}</button>
    <span class="grow"></span>
  </header>
  <div id="workspace">
    <aside id="layers">
      <div class="panel-head"><strong>{tr("Layers")}</strong></div>
      {#if app.state.layers.length === 0}<p class="note">{tr("Draw a frame to start a screen.")}</p>{/if}
      {#each app.state.layers as layer (layer.id)}
        <button type="button" class="file">{layer.name}</button>
      {/each}
    </aside>
    <section id="stage">
      <div id="tools">
        {#each tools as tool (tool.name)}
          <button type="button" aria-label={tool.label} aria-pressed={app.tool === tool.name} onclick={() => app.run("tool.set", { name: tool.name })}>{tool.label}</button>
        {/each}
      </div>
      <canvas bind:this={canvas} aria-label={tr("Design canvas")} onclick={add}></canvas>
    </section>
  </div>
  <footer id="status">{app.notice || "FigFool"}</footer>
  <input bind:this={file} type="file" hidden accept=".figfool" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.openFile(f); }} />
  {#if app.recover}
    <dialog open>
      <p>{tr("Recover unsaved work?")}</p>
      <button type="submit" onclick={() => app.takeRecovery()}>{tr("Recover")}</button>
    </dialog>
  {/if}
</div>
