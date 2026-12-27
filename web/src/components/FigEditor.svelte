<script lang="ts">
  import type { FigApp } from "../fig-boot.svelte.ts";
  import type { FigLayer } from "../fig.ts";
  import { offscreen, viewOf, type Rect } from "../gpu.ts";
  import { tr } from "../i18n.ts";
  import type { Icon as IconName } from "../icons.ts";
  import Icon from "./Icon.svelte";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: FigApp } = $props();
  let file = $state<HTMLInputElement>();
  let canvas = $state<HTMLCanvasElement>();
  let menu = $state("");
  let chosen = $state(0);
  let pan = $state({ x: 48, y: 56 });
  let draft = $state<{ x: number; y: number; w: number; h: number } | null>(null);
  let drag = $state<{ id: number; x: number; y: number; ox: number; oy: number; ow: number; oh: number; resize: boolean } | null>(null);
  const tools: { name: string; label: string; key: string; icon: IconName }[] = [
    { name: "move", label: tr("Move"), key: "v", icon: "move" },
    { name: "frame", label: tr("Frame"), key: "f", icon: "frame" },
    { name: "rectangle", label: tr("Rectangle"), key: "r", icon: "rectangle" },
    { name: "ellipse", label: tr("Ellipse"), key: "o", icon: "ellipse" },
    { name: "text", label: tr("Text"), key: "t", icon: "text" },
    { name: "pen", label: tr("Pen"), key: "p", icon: "pen" },
    { name: "hand", label: tr("Hand"), key: "h", icon: "hand" },
  ];
  let panel = $state("design");
  let side = $state("layers");
  let rail = $state("file");
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);
  const layer = $derived(app.state.layers.find((l) => l.id === chosen) ?? null);
  const frames = $derived(app.state.layers.filter((l) => l.kind === "frame" && !l.hidden));

  function choose(fn: () => void) {
    menu = "";
    fn();
  }

  function kids(parent: number) {
    return app.state.layers.filter((l) => l.parent === parent);
  }

  function point(e: PointerEvent) {
    const box = canvas!.getBoundingClientRect();
    return { x: e.clientX - box.left - pan.x, y: e.clientY - box.top - pan.y };
  }

  function hit(x: number, y: number): FigLayer | undefined {
    return [...app.state.layers].reverse().find((l) => !l.hidden && x >= l.x && y >= l.y && x <= l.x + l.w && y <= l.y + l.h);
  }

  function layerRects(shiftX: number, shiftY: number, handles: boolean): Rect[] {
    const items: Rect[] = [];
    for (const item of app.state.layers) {
      if (item.hidden) continue;
      const raw = item.fill ?? [240, 163, 94];
      const fill = item.kind === "frame" && raw[0] === 240 && raw[1] === 163 && raw[2] === 94 ? [42, 45, 48] : raw;
      if (item.kind === "frame") items.push({ x: item.x + 3 + shiftX, y: item.y + 4 + shiftY, w: item.w, h: item.h, color: [0, 0, 0, 0.28] });
      items.push({ x: item.x + shiftX, y: item.y + shiftY, w: item.w, h: item.h, color: [fill[0]! / 255, fill[1]! / 255, fill[2]! / 255, 1] });
      if (handles && item.id === chosen) {
        items.push({ x: item.x - 1 + shiftX, y: item.y - 1 + shiftY, w: item.w + 2, h: 2, color: [0.94, 0.64, 0.37, 1] });
        items.push({ x: item.x - 1 + shiftX, y: item.y + item.h - 1 + shiftY, w: item.w + 2, h: 2, color: [0.94, 0.64, 0.37, 1] });
        items.push({ x: item.x - 1 + shiftX, y: item.y + shiftY, w: 2, h: item.h, color: [0.94, 0.64, 0.37, 1] });
        items.push({ x: item.x + item.w - 1 + shiftX, y: item.y + shiftY, w: 2, h: item.h, color: [0.94, 0.64, 0.37, 1] });
        for (const [hx, hy] of [[item.x, item.y], [item.x + item.w, item.y], [item.x, item.y + item.h], [item.x + item.w, item.y + item.h]] as const) {
          items.push({ x: hx - 4 + shiftX, y: hy - 4 + shiftY, w: 8, h: 8, color: [0.94, 0.64, 0.37, 1] });
        }
      }
    }
    if (handles && draft) items.push({ x: draft.x + shiftX, y: draft.y + shiftY, w: draft.w, h: draft.h, color: [0.94, 0.64, 0.37, 0.35] });
    return items;
  }

  async function draw() {
    if (!canvas) return;
    const box = canvas.getBoundingClientRect();
    const w = Math.max(1, Math.floor(box.width));
    const h = Math.max(1, Math.floor(box.height));
    const gpu = viewOf(canvas);
    await gpu.ready();
    gpu.rects(w, h, layerRects(pan.x, pan.y, true), [0.12, 0.13, 0.14, 1]);
    app.gpu = gpu.kind;
    app.preview = async () => {
      const shot = await offscreen(40, 40);
      shot.rects(40, 40, layerRects(0, 0, false), [0.12, 0.13, 0.14, 1]);
      app.gpu = shot.kind;
      return shot.read();
    };
  }

  $effect(() => {
    app.state.layers;
    chosen;
    pan.x;
    pan.y;
    draft;
    void draw();
    app.preview = async () => {
      if (!canvas) return new Uint8Array();
      draw();
      const box = canvas.getBoundingClientRect();
      const h = Math.max(1, Math.floor(box.height));
      const out = new Uint8Array(4);
      const gl = canvas.getContext("webgl2", { preserveDrawingBuffer: true });
      gl?.readPixels(Math.floor(pan.x + 2), Math.floor(h - pan.y - 3), 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, out);
      return out;
    };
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
    const tool = tools.find((t) => t.key === e.key.toLowerCase());
    if (tool) app.run("tool.set", { name: tool.name });
    if ((e.key === "Delete" || e.key === "Backspace") && chosen) app.run("layer.remove", { id: chosen });
  }
</script>

{#snippet tree(parent: number, depth: number)}
  {#each kids(parent) as item (item.id)}
    <button type="button" class={["file", item.kind, { on: chosen === item.id }]} style="padding-inline-start:{10 + depth * 14}px" onclick={() => (chosen = item.id)}>
      <Icon name={item.kind === "frame" ? "frame" : item.kind === "ellipse" ? "ellipse" : item.kind === "text" ? "text" : item.kind === "component" ? "group" : "rectangle"} />
      <span>{item.name}</span>
    </button>
    {@render tree(item.id, depth + 1)}
  {/each}
{/snippet}

<svelte:window onkeydown={key} onresize={() => void draw()} />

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
    <button type="button" class="icon" aria-label={tr("Undo")} onclick={() => app.run("edit.undo")}><Icon name="undo" /></button>
    <button type="button" class="primary" onclick={() => app.run("prototype.present")}>{tr("Present")}</button>
  </header>
  <div id="workspace">
    <nav id="rail">
      <button type="button" class={{ on: rail === "file" }} aria-label={tr("File")} onclick={() => { rail = "file"; side = "layers"; }}><Icon name="group" /><span>{tr("File")}</span></button>
      <button type="button" class={{ on: rail === "assets" }} aria-label={tr("Assets")} onclick={() => { rail = "assets"; side = "assets"; }}><Icon name="pattern" /><span>{tr("Assets")}</span></button>
      <button type="button" class={{ on: rail === "variables" }} aria-label={tr("Variables")} onclick={() => { rail = "variables"; side = "assets"; }}><Icon name="adjust" /><span>{tr("Variables")}</span></button>
    </nav>
    <aside id="layers">
      <div class="panel-head">
        <strong>{app.state.name}</strong>
      </div>
      <div class="tabs">
        <button type="button" class={{ on: side === "layers" }} onclick={() => (side = "layers")}>{tr("Layers")}</button>
        <button type="button" class={{ on: side === "assets" }} onclick={() => (side = "assets")}>{tr("Assets")}</button>
      </div>
      {#if side === "layers"}
        <div class="panel-head"><strong>{tr("Pages")}</strong></div>
        <button type="button" class="file on">{app.state.name}</button>
        <div class="panel-head"><strong>{tr("Layers")}</strong></div>
        {#if app.state.layers.length === 0}<p class="note">{tr("Draw a frame to start a screen.")}</p>{/if}
        {@render tree(0, 0)}
        {#each app.state.layers.filter((l) => l.parent && !app.state.layers.some((p) => p.id === l.parent)) as item (item.id)}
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
      {#each frames as item (item.id)}
        <span class="frame-name" style="left:{item.x + pan.x}px;top:{item.y + pan.y - 18}px">{item.name}</span>
      {/each}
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
        <span class="grow"></span>
        <small>100%</small>
      </div>
      {#if panel === "design"}
        {#if layer}
          <div class="panel-head"><strong>{layer.name}</strong></div>
          <div class="panel-head"><strong>{tr("Layout")}</strong></div>
          <div class="pair">
            <label>X <input type="number" value={Math.round(layer.x)} onchange={(e) => app.run("layer.move", { id: layer.id, x: +e.currentTarget.value, y: layer.y })} /></label>
            <label>Y <input type="number" value={Math.round(layer.y)} onchange={(e) => app.run("layer.move", { id: layer.id, x: layer.x, y: +e.currentTarget.value })} /></label>
            <label>{tr("Width")} <input type="number" value={Math.round(layer.w)} onchange={(e) => app.run("layer.resize", { id: layer.id, w: +e.currentTarget.value, h: layer.h })} /></label>
            <label>{tr("Height")} <input type="number" value={Math.round(layer.h)} onchange={(e) => app.run("layer.resize", { id: layer.id, w: layer.w, h: +e.currentTarget.value })} /></label>
            <label>{tr("Rotation")} <input type="number" value="0" /></label>
          </div>
          <div class="align">
            <button type="button" aria-label={tr("Layout")} onclick={() => app.run("layout.align", { id: layer.id })}><Icon name="left" /></button>
            <button type="button" aria-label={tr("Width")} onclick={() => app.run("layout.align", { id: layer.id })}><Icon name="right" /></button>
            <button type="button" aria-label={tr("Height")} onclick={() => app.run("layout.align", { id: layer.id })}><Icon name="up" /></button>
            <button type="button" aria-label={tr("Move")} onclick={() => app.run("layout.align", { id: layer.id })}><Icon name="down" /></button>
          </div>
          <div class="panel-head"><strong>{tr("Auto layout")}</strong></div>
          <div class="align">
            <button type="button" onclick={() => app.run("layout.auto", { id: layer.id, dir: "row" })}>{tr("Auto layout")}</button>
            <button type="button" onclick={() => app.run("layout.column", { id: layer.id })}>{tr("Column")}</button>
            <button type="button" onclick={() => app.run("layout.wrap", { id: layer.id })}>{tr("Wrap")}</button>
            <button type="button" onclick={() => app.run("layout.grid", { id: layer.id })}>{tr("Grid")}</button>
          </div>
          <div class="panel-head"><strong>{tr("Appearance")}</strong></div>
          <label>{tr("Opacity")} <input type="range" min="0" max="1" step="0.05" value="1" /></label>
          <div class="panel-head"><strong>{tr("Fill")}</strong></div>
          <label class="swatch">{tr("Fill")} <input type="color" value={`#${(layer.fill ?? [240, 163, 94]).map((n) => n.toString(16).padStart(2, "0")).join("")}`} oninput={(e) => { const v = e.currentTarget.value; app.run("layer.fill", { id: layer.id, r: parseInt(v.slice(1, 3), 16), g: parseInt(v.slice(3, 5), 16), b: parseInt(v.slice(5, 7), 16) }); }} /></label>
          {#if layer.kind === "text"}
            <label>{tr("Text")} <input value={layer.text} onchange={(e) => app.run("layer.text", { id: layer.id, text: e.currentTarget.value })} /></label>
          {/if}
          <div class="panel-head"><strong>{tr("Effects")}</strong></div>
          <button type="button" onclick={() => app.run("paint.gradient", { id: layer.id, kind: "linear" })}>{tr("Gradient")}</button>
          <button type="button" onclick={() => app.run("paint.shadow", { id: layer.id })}>{tr("Shadow")}</button>
          <button type="button" onclick={() => app.run("inspect.ready", { id: layer.id })}>{tr("Ready")}</button>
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
  <footer id="status">{app.notice || current.label}</footer>
  <input bind:this={file} type="file" hidden accept=".figfool" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.openFile(f); }} />
  {#if app.recover}
    <dialog open>
      <p>{tr("Recover unsaved work?")}</p>
      <button type="submit" onclick={() => app.takeRecovery()}>{tr("Recover")}</button>
    </dialog>
  {/if}
</div>
