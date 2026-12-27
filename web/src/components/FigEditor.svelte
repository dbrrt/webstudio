<script lang="ts">
  import type { FigApp } from "../fig-boot.svelte.ts";
  import type { FigLayer } from "../fig.ts";
  import { tr } from "../i18n.ts";
  import type { Icon as IconName } from "../icons.ts";
  import Icon from "./Icon.svelte";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: FigApp } = $props();
  let file = $state<HTMLInputElement>();
  let canvas = $state<HTMLCanvasElement>();
  let menu = $state("");
  let chosen = $state(0);
  let pan = $state({ x: 40, y: 40 });
  let draft = $state<{ x: number; y: number; w: number; h: number } | null>(null);
  let drag = $state<{ id: number; x: number; y: number; ox: number; oy: number; ow: number; oh: number; resize: boolean } | null>(null);
  const tools: { name: string; label: string; icon: IconName }[] = [
    { name: "move", label: tr("Move"), icon: "move" },
    { name: "frame", label: tr("Frame"), icon: "frame" },
    { name: "rectangle", label: tr("Rectangle"), icon: "rectangle" },
    { name: "ellipse", label: tr("Ellipse"), icon: "ellipse" },
    { name: "text", label: tr("Text"), icon: "text" },
    { name: "pen", label: tr("Pen"), icon: "pen" },
    { name: "hand", label: tr("Hand"), icon: "hand" },
  ];
  let panel = $state("design");
  let side = $state("layers");
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);
  const layer = $derived(app.state.layers.find((l) => l.id === chosen) ?? null);

  function choose(fn: () => void) {
    menu = "";
    fn();
  }

  function point(e: PointerEvent) {
    const box = canvas!.getBoundingClientRect();
    return { x: e.clientX - box.left - pan.x, y: e.clientY - box.top - pan.y };
  }

  function hit(x: number, y: number): FigLayer | undefined {
    return [...app.state.layers].reverse().find((l) => !l.hidden && x >= l.x && y >= l.y && x <= l.x + l.w && y <= l.y + l.h);
  }

  function draw() {
    if (!canvas) return;
    const box = canvas.getBoundingClientRect();
    const w = Math.max(1, Math.floor(box.width));
    const h = Math.max(1, Math.floor(box.height));
    canvas.width = w;
    canvas.height = h;
    const gl = canvas.getContext("webgl2", { preserveDrawingBuffer: true });
    if (!gl) return;
    gl.viewport(0, 0, w, h);
    gl.clearColor(0.10, 0.11, 0.12, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    const vs = gl.createShader(gl.VERTEX_SHADER)!;
    gl.shaderSource(vs, "#version 300 es\nin vec2 p;void main(){gl_Position=vec4(p,0,1);}");
    gl.compileShader(vs);
    const fs = gl.createShader(gl.FRAGMENT_SHADER)!;
    gl.shaderSource(fs, "#version 300 es\nprecision mediump float;uniform vec4 c;out vec4 o;void main(){o=c;}");
    gl.compileShader(fs);
    const prog = gl.createProgram()!;
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.bindAttribLocation(prog, 0, "p");
    gl.linkProgram(prog);
    gl.useProgram(prog);
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    const loc = gl.getUniformLocation(prog, "c");
    const rect = (x: number, y: number, rw: number, rh: number, color: [number, number, number, number]) => {
      const x0 = ((x + pan.x) / w) * 2 - 1;
      const y0 = 1 - ((y + pan.y) / h) * 2;
      const x1 = ((x + rw + pan.x) / w) * 2 - 1;
      const y1 = 1 - ((y + rh + pan.y) / h) * 2;
      gl.uniform4f(loc, color[0], color[1], color[2], color[3]);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([x0, y0, x1, y0, x0, y1, x1, y1]), gl.STREAM_DRAW);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    };
    for (const item of app.state.layers) {
      if (item.hidden) continue;
      const fill = item.fill ?? (item.kind === "frame" ? [44, 51, 48] : [240, 163, 94]);
      rect(item.x, item.y, item.w, item.h, [fill[0]! / 255, fill[1]! / 255, fill[2]! / 255, item.kind === "frame" ? 0.55 : 1]);
      if (item.id === chosen) {
        rect(item.x - 1, item.y - 1, item.w + 2, 2, [0.94, 0.64, 0.37, 1]);
        rect(item.x - 1, item.y + item.h - 1, item.w + 2, 2, [0.94, 0.64, 0.37, 1]);
        rect(item.x - 1, item.y, 2, item.h, [0.94, 0.64, 0.37, 1]);
        rect(item.x + item.w - 1, item.y, 2, item.h, [0.94, 0.64, 0.37, 1]);
        rect(item.x + item.w - 4, item.y + item.h - 4, 8, 8, [0.94, 0.64, 0.37, 1]);
      }
    }
    if (draft) rect(draft.x, draft.y, draft.w, draft.h, [0.94, 0.64, 0.37, 0.35]);
  }

  $effect(() => {
    app.state.layers;
    chosen;
    pan.x;
    pan.y;
    draft;
    draw();
  });

  function down(e: PointerEvent) {
    if (!canvas) return;
    canvas.setPointerCapture(e.pointerId);
    const p = point(e);
    if (app.tool === "hand") {
      drag = { id: 0, x: e.clientX, y: e.clientY, ox: pan.x, oy: pan.y, ow: 0, oh: 0, resize: false };
      return;
    }
    if (app.tool === "move") {
      const item = hit(p.x, p.y);
      chosen = item?.id ?? 0;
      if (!item) return;
      const resize = p.x > item.x + item.w - 10 && p.y > item.y + item.h - 10;
      drag = { id: item.id, x: e.clientX, y: e.clientY, ox: item.x, oy: item.y, ow: item.w, oh: item.h, resize };
      return;
    }
    draft = { x: p.x, y: p.y, w: 0, h: 0 };
  }

  function move(e: PointerEvent) {
    if (drag && app.tool === "hand") {
      pan = { x: drag.ox + e.clientX - drag.x, y: drag.oy + e.clientY - drag.y };
      return;
    }
    if (drag && app.tool === "move") {
      const item = app.state.layers.find((l) => l.id === drag!.id);
      if (!item) return;
      if (drag.resize) draft = { x: item.x, y: item.y, w: Math.max(8, drag.ow + e.clientX - drag.x), h: Math.max(8, drag.oh + e.clientY - drag.y) };
      else draft = { x: drag.ox + e.clientX - drag.x, y: drag.oy + e.clientY - drag.y, w: item.w, h: item.h };
      return;
    }
    if (!draft) return;
    const p = point(e);
    draft = { x: Math.min(draft.x, p.x), y: Math.min(draft.y, p.y), w: Math.abs(p.x - draft.x), h: Math.abs(p.y - draft.y) };
  }

  function up() {
    if (drag && app.tool === "move" && draft) {
      if (drag.resize) app.run("layer.resize", { id: drag.id, w: draft.w, h: draft.h });
      else app.run("layer.move", { id: drag.id, x: draft.x, y: draft.y });
    } else if (draft && draft.w > 2 && draft.h > 2 && app.tool !== "move" && app.tool !== "hand") {
      const kind = app.tool === "frame" ? "layer.add.frame" : app.tool === "ellipse" ? "layer.add.ellipse" : app.tool === "text" ? "layer.add.text" : app.tool === "pen" ? "vector.pen" : "layer.add.rectangle";
      const parent = app.state.layers.find((l) => l.kind === "frame" && draft!.x >= l.x && draft!.y >= l.y && draft!.x + draft!.w <= l.x + l.w && draft!.y + draft!.h <= l.y + l.h)?.id ?? 0;
      if (kind === "vector.pen") app.run(kind);
      else app.run(kind, { name: current.label, x: draft.x, y: draft.y, w: draft.w, h: draft.h, parent });
      chosen = app.state.layers.at(-1)?.id ?? 0;
    }
    drag = null;
    draft = null;
  }

  function key(e: KeyboardEvent) {
    if (e.target instanceof HTMLInputElement) return;
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "z") {
      e.preventDefault();
      app.run(e.shiftKey ? "edit.redo" : "edit.undo");
    }
    if ((e.key === "Delete" || e.key === "Backspace") && chosen) app.run("layer.remove", { id: chosen });
  }
</script>

<svelte:window onkeydown={key} onresize={draw} />

<div id="fig">
  <header id="top">
    <ProductSwitch kind="fig" tool={current} />
    <div id="menus">
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "file"} onclick={() => menu = menu === "file" ? "" : "file"}>{tr("File")}</button>
        {#if menu === "file"}
          <div role="menu" aria-label={tr("File")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("document.new", { name: tr("Untitled") }))}>{tr("New file")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => file?.click())}>{tr("Open file")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.save())}>{tr("Save file")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("export.png"))}>{tr("Export PNG")}</button>
          </div>
        {/if}
      </div>
    </div>
    <strong class="doc">{app.state.name}</strong>
    <span class="grow"></span>
    <button type="button" onclick={() => app.run("edit.undo")}>{tr("Undo")}</button>
    <button type="button" class="primary" onclick={() => app.run("prototype.present")}>{tr("Present")}</button>
  </header>
  <div id="workspace">
    <aside id="layers">
      <div class="tabs">
        <button type="button" class={{ on: side === "layers" }} onclick={() => (side = "layers")}>{tr("Layers")}</button>
        <button type="button" class={{ on: side === "assets" }} onclick={() => (side = "assets")}>{tr("Assets")}</button>
      </div>
      {#if side === "layers"}
        <div class="panel-head"><strong>{tr("Pages")}</strong></div>
        <button type="button" class="file on">{app.state.name}</button>
        <div class="panel-head"><strong>{tr("Layers")}</strong></div>
        {#if app.state.layers.length === 0}<p class="note">{tr("Draw a frame to start a screen.")}</p>{/if}
        {#each app.state.layers as item (item.id)}
          <button type="button" class={["file", item.kind, { on: chosen === item.id }]} onclick={() => (chosen = item.id)}>{item.name}</button>
        {/each}
      {:else}
        <button type="button" class="file" onclick={() => layer && app.run("component.create", { id: layer.id })}>{tr("Make component")}</button>
        <button type="button" class="file" onclick={() => app.run("variable.set", { name: "accent", value: "#112233" })}>{tr("Add variable")}</button>
        {#each app.state.layers.filter((l) => l.kind === "component") as item (item.id)}
          <button type="button" class="file" onclick={() => app.run("component.instance", { id: item.id })}>{item.name}</button>
        {/each}
      {/if}
    </aside>
    <section id="stage">
      <canvas bind:this={canvas} aria-label={tr("Design canvas")} onpointerdown={down} onpointermove={move} onpointerup={up}></canvas>
      <div id="tools">
        {#each tools as tool (tool.name)}
          <button type="button" aria-label={tool.label} title={tool.label} aria-pressed={app.tool === tool.name} onclick={() => app.run("tool.set", { name: tool.name })}><Icon name={tool.icon} /></button>
        {/each}
      </div>
    </section>
    <aside id="props">
      <div class="tabs">
        <button type="button" class={{ on: panel === "design" }} onclick={() => (panel = "design")}>{tr("Design")}</button>
        <button type="button" class={{ on: panel === "prototype" }} onclick={() => (panel = "prototype")}>{tr("Prototype")}</button>
      </div>
      {#if panel === "design"}
        {#if layer}
          <div class="panel-head"><strong>{tr("Layout")}</strong></div>
          <div class="pair">
            <label>X <input type="number" value={Math.round(layer.x)} onchange={(e) => app.run("layer.move", { id: layer.id, x: +e.currentTarget.value, y: layer.y })} /></label>
            <label>Y <input type="number" value={Math.round(layer.y)} onchange={(e) => app.run("layer.move", { id: layer.id, x: layer.x, y: +e.currentTarget.value })} /></label>
            <label>{tr("Width")} <input type="number" value={Math.round(layer.w)} onchange={(e) => app.run("layer.resize", { id: layer.id, w: +e.currentTarget.value, h: layer.h })} /></label>
            <label>{tr("Height")} <input type="number" value={Math.round(layer.h)} onchange={(e) => app.run("layer.resize", { id: layer.id, w: layer.w, h: +e.currentTarget.value })} /></label>
          </div>
          <button type="button" onclick={() => app.run("layout.auto", { id: layer.id, dir: "row" })}>{tr("Auto layout")}</button>
          <div class="panel-head"><strong>{tr("Fill")}</strong></div>
          <label>{tr("Fill")} <input type="color" value={`#${(layer.fill ?? [240, 163, 94]).map((n) => n.toString(16).padStart(2, "0")).join("")}`} oninput={(e) => { const v = e.currentTarget.value; app.run("layer.fill", { id: layer.id, r: parseInt(v.slice(1, 3), 16), g: parseInt(v.slice(3, 5), 16), b: parseInt(v.slice(5, 7), 16) }); }} /></label>
          {#if layer.kind === "text"}
            <label>{tr("Text")} <input value={layer.text} onchange={(e) => app.run("layer.text", { id: layer.id, text: e.currentTarget.value })} /></label>
          {/if}
        {:else}
          <p class="note">{tr("Choose a layer first.")}</p>
        {/if}
      {:else}
        <button type="button" onclick={() => app.state.layers[0] && app.state.layers[1] && app.run("prototype.link", { from: app.state.layers[0].id, to: app.state.layers[1].id })}>{tr("Link screens")}</button>
        <button type="button" onclick={() => layer && app.run("inspect.css", { id: layer.id })}>{tr("Read CSS")}</button>
        <button type="button" onclick={() => app.run("document.new", { name: tr("Untitled"), board: true })}>{tr("New board")}</button>
        <button type="button" onclick={() => app.run("board.sticky")}>{tr("Add sticky")}</button>
      {/if}
    </aside>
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
