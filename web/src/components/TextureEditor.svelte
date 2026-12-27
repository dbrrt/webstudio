<script lang="ts">
  import type { TextureApp } from "../texture-boot.svelte.ts";
  import { offscreen, viewOf } from "../gpu.ts";
  import { tr } from "../i18n.ts";
  import type { Icon as IconName } from "../icons.ts";
  import Icon from "./Icon.svelte";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: TextureApp } = $props();
  let file = $state<HTMLInputElement>();
  let meshFile = $state<HTMLInputElement>();
  let uv = $state<HTMLCanvasElement>();
  let view = $state<HTMLCanvasElement>();
  let size = $state(8);
  let color = $state("#f0a35e");
  let metal = $state(0.1);
  let rough = $state(0.45);
  let chosen = $state(0);
  let yaw = $state(0.6);
  let pitch = $state(0.4);
  let search = $state("");
  let stroke = $state<[number, number][]>([]);
  let orbit = $state<{ x: number; y: number; yaw: number; pitch: number } | null>(null);
  const tools: { name: string; label: string; icon: IconName }[] = [
    { name: "paint", label: tr("Paint"), icon: "brush" },
    { name: "erase", label: tr("Erase"), icon: "eraser" },
    { name: "fill", label: tr("Fill"), icon: "fill" },
    { name: "smudge", label: tr("Smudge"), icon: "smudge" },
    { name: "clone", label: tr("Clone"), icon: "clone" },
  ];
  const materials = [
    { name: tr("Fill"), color: "#b4b4b4" },
    { name: tr("Color"), color: "#f0a35e" },
    { name: tr("Paint"), color: "#6d8f7a" },
    { name: tr("Steel"), color: "#9aa3ad" },
    { name: tr("Copper"), color: "#b87333" },
    { name: tr("Clay"), color: "#a56b4a" },
    { name: tr("Ink"), color: "#2c3338" },
    { name: tr("Paper"), color: "#e6e0d4" },
  ];
  let menu = $state("");
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);
  const shown = $derived(materials.filter((m) => m.name.toLowerCase().includes(search.trim().toLowerCase())));
  const layer = $derived(app.state.layers.find((l) => l.id === chosen) ?? app.state.layers[0]);

  function rgb() {
    return { r: parseInt(color.slice(1, 3), 16), g: parseInt(color.slice(3, 5), 16), b: parseInt(color.slice(5, 7), 16) };
  }

  function uvPoint(e: PointerEvent, canvas: HTMLCanvasElement) {
    const box = canvas.getBoundingClientRect();
    return {
      x: Math.floor((e.clientX - box.left) / box.width * app.state.width),
      y: Math.floor((e.clientY - box.top) / box.height * app.state.height),
    };
  }

  async function drawUv() {
    if (!uv) return;
    const gpu = viewOf(uv);
    await gpu.ready();
    gpu.blit(app.engine.pixels(), app.state.width, app.state.height, { empty: true });
    uv.style.width = "100%";
    uv.style.height = "100%";
    app.gpu = gpu.kind;
  }

  async function drawMesh() {
    if (!view) return;
    const box = view.getBoundingClientRect();
    const w = Math.max(1, Math.floor(box.width));
    const h = Math.max(1, Math.floor(box.height));
    const gpu = viewOf(view);
    await gpu.ready();
    gpu.resize(w, h);
    gpu.mesh(app.engine.pixels(), app.state.width, app.state.height, yaw, pitch);
    app.gpu = gpu.kind;
  }

  async function draw() {
    await drawUv();
    await drawMesh();
    app.preview = async () => {
      const gpu = await offscreen(app.state.width, app.state.height);
      gpu.blit(app.engine.pixels(), app.state.width, app.state.height);
      app.gpu = gpu.kind;
      return gpu.read();
    };
  }

  $effect(() => {
    app.state.layers;
    app.state.undo;
    yaw;
    pitch;
    void draw();
  });

  function uvDown(e: PointerEvent) {
    if (!uv) return;
    uv.setPointerCapture(e.pointerId);
    const p = uvPoint(e, uv);
    if (app.tool === "fill") {
      const c = rgb();
      app.run("paint.fill", { x: p.x, y: p.y, ...c });
      return;
    }
    stroke = [[p.x, p.y]];
  }

  function uvMove(e: PointerEvent) {
    if (!uv || stroke.length === 0) return;
    const p = uvPoint(e, uv);
    stroke = [...stroke, [p.x, p.y]];
  }

  function uvUp() {
    if (stroke.length === 0) return;
    const c = rgb();
    app.run("paint.stroke", { radius: size, points: stroke, erase: app.tool === "erase", ...c });
    stroke = [];
  }

  function meshDown(e: PointerEvent) {
    if (!view) return;
    view.setPointerCapture(e.pointerId);
    if (e.shiftKey || e.button === 1) {
      orbit = { x: e.clientX, y: e.clientY, yaw, pitch };
      return;
    }
    const box = view.getBoundingClientRect();
    const x = Math.floor((e.clientX - box.left) / box.width * app.state.width);
    const y = Math.floor((e.clientY - box.top) / box.height * app.state.height);
    stroke = [[x, y]];
  }

  function meshMove(e: PointerEvent) {
    if (orbit) {
      yaw = orbit.yaw + (e.clientX - orbit.x) * 0.01;
      pitch = Math.max(-1.2, Math.min(1.2, orbit.pitch + (e.clientY - orbit.y) * 0.01));
      return;
    }
    if (!view || stroke.length === 0) return;
    const box = view.getBoundingClientRect();
    stroke = [...stroke, [Math.floor((e.clientX - box.left) / box.width * app.state.width), Math.floor((e.clientY - box.top) / box.height * app.state.height)]];
  }

  function meshUp() {
    if (orbit) {
      orbit = null;
      return;
    }
    uvUp();
  }
</script>

<svelte:window onresize={() => void draw()} />

<div id="texture">
  <header id="top">
    <ProductSwitch kind="texture" tool={current} />
    <div id="menus">
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "file"} onclick={() => menu = menu === "file" ? "" : "file"}>{tr("File")}</button>
        {#if menu === "file"}
          <div role="menu" aria-label={tr("File")}>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.run("project.new", { name: tr("Untitled"), mesh: "cube" }); }}>{tr("New project")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; meshFile?.click(); }}>{tr("Open mesh")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; file?.click(); }}>{tr("Open project")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.save(); }}>{tr("Save project")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.run("export.png"); }}>{tr("Export PNG")}</button>
          </div>
        {/if}
      </div>
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "edit"} onclick={() => menu = menu === "edit" ? "" : "edit"}>{tr("Edit")}</button>
        {#if menu === "edit"}
          <div role="menu" aria-label={tr("Edit")}>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.run("edit.undo"); }}>{tr("Undo")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.run("edit.redo"); }}>{tr("Redo")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.run("bake.maps"); }}>{tr("Bake maps")}</button>
            <button type="button" role="menuitem" onclick={() => { menu = ""; app.run("render.trace", { samples: 8 }); }}>{tr("Trace preview")}</button>
          </div>
        {/if}
      </div>
    </div>
    <div class="spaces">
      <button type="button" class="on">{tr("Painting")}</button>
    </div>
    <span class="grow"></span>
    <button type="button" class="icon" aria-label={tr("Undo")} onclick={() => app.run("edit.undo")}><Icon name="undo" /></button>
    <button type="button" class="icon" aria-label={tr("Redo")} onclick={() => app.run("edit.redo")}><Icon name="redo" /></button>
  </header>
  <div id="workspace">
    <div id="tools">
      {#each tools as tool (tool.name)}
        <button type="button" aria-label={tool.label} title={tool.label} aria-pressed={app.tool === tool.name} onclick={() => app.run("tool.set", { name: tool.name })}><Icon name={tool.icon} /></button>
      {/each}
    </div>
    <aside id="shelf">
      <div class="panel-head"><strong>{tr("Assets")}</strong></div>
      <label class="search">{tr("Search")}<input bind:value={search} /></label>
      <div class="panel-head"><strong>{tr("Materials")}</strong></div>
      <div class="mats">
        {#each shown as mat (mat.name)}
          <button type="button" class="mat" onclick={() => { color = mat.color; app.run("material.apply"); }}>
            <i style="background:{mat.color}"></i>
            <span>{mat.name}</span>
          </button>
        {/each}
      </div>
    </aside>
    <section id="view">
      <div class="views">
        <figure>
          <figcaption>{tr("Mesh view")}</figcaption>
          <canvas bind:this={view} aria-label={tr("Mesh view")} onpointerdown={meshDown} onpointermove={meshMove} onpointerup={meshUp}></canvas>
        </figure>
        <figure>
          <figcaption>{tr("Texture view")}</figcaption>
          <canvas bind:this={uv} aria-label={tr("Texture view")} onpointerdown={uvDown} onpointermove={uvMove} onpointerup={uvUp}></canvas>
        </figure>
      </div>
    </section>
    <aside id="sets">
      <div class="panel-head"><strong>{tr("Texture sets")}</strong></div>
      <button type="button" class="file on">{app.state.mesh} {app.state.width}×{app.state.height}</button>
      <div class="panel-head">
        <strong>{tr("Layers")}</strong>
        <span>
          <button type="button" class="icon" aria-label={tr("Add fill layer")} onclick={() => app.run("layer.add", { kind: "fill", name: tr("Fill") })}><Icon name="plus" /></button>
          <button type="button" class="icon" aria-label={tr("Add mask")} onclick={() => app.run("layer.mask", { white: true })}><Icon name="mask" /></button>
        </span>
      </div>
      {#each app.state.layers as item (item.id)}
        <button type="button" class={["file", "layer", { on: chosen === item.id }]} onclick={() => (chosen = item.id)}>
          <Icon name="eye" />
          <i style="background:{color}"></i>
          <span>{item.name}</span>
          <small>{item.kind}</small>
        </button>
      {/each}
      <div class="panel-head"><strong>{tr("Properties")}</strong></div>
      <label>{tr("Size")} <input type="range" min="1" max="32" bind:value={size} /></label>
      <label>{tr("Color")} <input type="color" bind:value={color} /></label>
      <label>{tr("Fill")} <input type="range" min="0" max="1" step="0.05" bind:value={metal} /></label>
      <label>{tr("Opacity")} <input type="range" min="0" max="1" step="0.05" bind:value={rough} /></label>
      {#if layer}<p class="note">{layer.name}</p>{/if}
    </aside>
  </div>
  <footer id="status">{app.notice || (app.state.baked ? tr("Maps are baked.") : "TextureFool")}</footer>
  <input bind:this={file} type="file" hidden accept=".texturefool" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.openFile(f); }} />
  <input bind:this={meshFile} type="file" hidden accept=".obj,.gltf,.glb,.fbx,.stl,.ply" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.run("mesh.import", { name: f.name }); e.currentTarget.value = ""; }} />
  {#if app.recover}
    <dialog open>
      <p>{tr("Recover unsaved work?")}</p>
      <button type="submit" onclick={() => app.takeRecovery()}>{tr("Recover")}</button>
    </dialog>
  {/if}
</div>
