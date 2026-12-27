<script lang="ts">
  import type { TextureApp } from "../texture-boot.svelte.ts";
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
  let chosen = $state(0);
  let yaw = $state(0.6);
  let pitch = $state(0.4);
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
  ];
  let menu = $state("");
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);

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

  function drawUv() {
    if (!uv) return;
    const w = app.state.width, h = app.state.height;
    uv.width = w;
    uv.height = h;
    const gl = uv.getContext("webgl2", { preserveDrawingBuffer: true });
    if (!gl) return;
    const pixels = app.engine.pixels();
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    const vs = gl.createShader(gl.VERTEX_SHADER)!;
    gl.shaderSource(vs, "#version 300 es\nin vec2 p;out vec2 uv;void main(){uv=p*0.5+0.5;gl_Position=vec4(p,0,1);}");
    gl.compileShader(vs);
    const fs = gl.createShader(gl.FRAGMENT_SHADER)!;
    gl.shaderSource(fs, "#version 300 es\nprecision mediump float;in vec2 uv;uniform sampler2D t;out vec4 c;void main(){c=texture(t,vec2(uv.x,1.0-uv.y));}");
    gl.compileShader(fs);
    const prog = gl.createProgram()!;
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.bindAttribLocation(prog, 0, "p");
    gl.linkProgram(prog);
    gl.useProgram(prog);
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.viewport(0, 0, w, h);
    gl.clearColor(0.08, 0.08, 0.09, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }

  function drawMesh() {
    if (!view) return;
    const box = view.getBoundingClientRect();
    const w = Math.max(1, Math.floor(box.width));
    const h = Math.max(1, Math.floor(box.height));
    view.width = w;
    view.height = h;
    const gl = view.getContext("webgl2", { preserveDrawingBuffer: true });
    if (!gl) return;
    const pixels = app.engine.pixels();
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, app.state.width, app.state.height, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    const vs = gl.createShader(gl.VERTEX_SHADER)!;
    gl.shaderSource(vs, `#version 300 es
      in vec3 p; in vec2 t; uniform float yaw; uniform float pitch; out vec2 uv; out float light;
      void main(){
        uv = t;
        float cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch);
        vec3 r = vec3(cy * p.x + sy * p.z, p.y, -sy * p.x + cy * p.z);
        vec3 q = vec3(r.x, cp * r.y - sp * r.z, sp * r.y + cp * r.z);
        light = 0.45 + 0.55 * max(0.0, q.z);
        gl_Position = vec4(q.x * 0.42, q.y * 0.42, -q.z * 0.2, 1.0);
      }`);
    gl.compileShader(vs);
    const fs = gl.createShader(gl.FRAGMENT_SHADER)!;
    gl.shaderSource(fs, `#version 300 es
      precision mediump float; in vec2 uv; in float light; uniform sampler2D s; out vec4 c;
      void main(){ vec4 t=texture(s,uv); vec3 base = t.a < 0.05 ? vec3(0.42,0.45,0.48) : t.rgb; c = vec4(base * light, 1.0); }`);
    gl.compileShader(fs);
    const prog = gl.createProgram()!;
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.bindAttribLocation(prog, 0, "p");
    gl.bindAttribLocation(prog, 1, "t");
    gl.linkProgram(prog);
    gl.useProgram(prog);
    const faces: number[][] = [
      [-1,-1,1, 1,-1,1, 1,1,1, -1,1,1],
      [1,-1,-1, -1,-1,-1, -1,1,-1, 1,1,-1],
      [-1,-1,-1, -1,-1,1, -1,1,1, -1,1,-1],
      [1,-1,1, 1,-1,-1, 1,1,-1, 1,1,1],
      [-1,1,1, 1,1,1, 1,1,-1, -1,1,-1],
      [-1,-1,-1, 1,-1,-1, 1,-1,1, -1,-1,1],
    ];
    const data: number[] = [];
    for (const f of faces) {
      const q = [[f[0]!, f[1]!, f[2]!, 0, 1], [f[3]!, f[4]!, f[5]!, 1, 1], [f[6]!, f[7]!, f[8]!, 1, 0], [f[0]!, f[1]!, f[2]!, 0, 1], [f[6]!, f[7]!, f[8]!, 1, 0], [f[9]!, f[10]!, f[11]!, 0, 0]];
      for (const v of q) data.push(...v);
    }
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(data), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 12);
    gl.uniform1f(gl.getUniformLocation(prog, "yaw"), yaw);
    gl.uniform1f(gl.getUniformLocation(prog, "pitch"), pitch);
    gl.viewport(0, 0, w, h);
    gl.enable(gl.DEPTH_TEST);
    gl.clearColor(0.08, 0.09, 0.1, 1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.drawArrays(gl.TRIANGLES, 0, 36);
  }

  function draw() {
    drawUv();
    drawMesh();
  }

  $effect(() => {
    app.state.layers;
    app.state.undo;
    yaw;
    pitch;
    draw();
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

<svelte:window onresize={draw} />

<div id="texture">
  <header id="top">
    <ProductSwitch kind="texture" tool={current} />
    <button type="button" onclick={() => app.run("project.new", { name: tr("Untitled"), mesh: "cube" })}>{tr("New project")}</button>
    <button type="button" onclick={() => meshFile?.click()}>{tr("Open mesh")}</button>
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
        <button type="button" class={["file", { on: chosen === layer.id }]} onclick={() => (chosen = layer.id)}>{layer.name}</button>
      {/each}
      <div class="panel-head"><strong>{tr("Brush")}</strong></div>
      <label>{tr("Size")} <input type="range" min="1" max="32" bind:value={size} /></label>
      <label>{tr("Color")} <input type="color" bind:value={color} /></label>
    </aside>
    <section id="view">
      <div id="tools">
        {#each tools as tool (tool.name)}
          <button type="button" aria-label={tool.label} aria-pressed={app.tool === tool.name} onclick={() => app.run("tool.set", { name: tool.name })}>{tool.label}</button>
        {/each}
      </div>
      <div class="views">
        <canvas bind:this={view} aria-label={tr("Mesh view")} onpointerdown={meshDown} onpointermove={meshMove} onpointerup={meshUp}></canvas>
        <canvas bind:this={uv} aria-label={tr("Texture view")} onpointerdown={uvDown} onpointermove={uvMove} onpointerup={uvUp}></canvas>
      </div>
    </section>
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
