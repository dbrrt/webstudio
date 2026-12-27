<script lang="ts">
  import type { FilmApp } from "../film-app.svelte.ts";
  import type { FilmClip } from "../film.ts";
  import { tr } from "../i18n.ts";
  import type { Icon as IconName } from "../icons.ts";
  import Icon from "./Icon.svelte";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: FilmApp } = $props();
  let file = $state<HTMLInputElement>();
  let project = $state<HTMLInputElement>();
  let menu = $state("");
  let program = $state<HTMLCanvasElement>();
  let source = $state<HTMLCanvasElement>();
  let find = $state("");
  let search = $state("");
  let space = $state("edit");
  let drag = $state<{ id: number; x: number; start: number } | null>(null);
  const tools: { name: string; label: string; key: string; icon: IconName }[] = [
    { name: "select", label: tr("Select"), key: "v", icon: "move" },
    { name: "razor", label: tr("Razor"), key: "c", icon: "razor" },
    { name: "ripple", label: tr("Ripple"), key: "b", icon: "right" },
    { name: "roll", label: tr("Roll"), key: "n", icon: "swap" },
    { name: "slip", label: tr("Slip"), key: "y", icon: "skip" },
    { name: "slide", label: tr("Slide"), key: "u", icon: "hand" },
    { name: "rate", label: tr("Rate"), key: "r", icon: "play" },
    { name: "hand", label: tr("Hand"), key: "h", icon: "hand" },
  ];
  const spaces = [
    { name: "edit", label: tr("Edit") },
    { name: "color", label: tr("Color") },
    { name: "effects", label: tr("Effects") },
    { name: "audio", label: tr("Audio") },
  ];
  const bins = $derived(app.state.bins.filter((b) => b.name.toLowerCase().includes(search.trim().toLowerCase())));
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);
  const clip = $derived(app.state.sequence?.clips.find((c) => c.id === app.state.selected) ?? app.state.sequence?.clips[0]);
  const px = 4;

  function choose(fn: () => void) {
    menu = "";
    fn();
  }

  function binName(id: number) {
    return app.state.bins.find((b) => b.id === id)?.name ?? String(id);
  }

  function onKey(e: KeyboardEvent) {
    if (e.target instanceof HTMLInputElement) return;
    if (e.code === "Space") {
      e.preventDefault();
      app.play();
    }
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "z") {
      e.preventDefault();
      app.run(e.shiftKey ? "edit.redo" : "edit.undo");
    }
    const tool = tools.find((t) => t.key === e.key.toLowerCase());
    if (tool) app.run("tool.set", { name: tool.name });
    if (e.key === "i") app.run("mark.in", { at: app.state.playhead });
    if (e.key === "o") app.run("mark.out", { at: app.state.playhead });
    if (e.key === ",") app.state.bins[0] && app.run("edit.insert", { source: app.state.bins[0].id });
    if (e.key === ".") app.state.bins[0] && app.run("edit.overwrite", { source: app.state.bins[0].id });
    if (e.key === ";") app.run("edit.lift");
    if (e.key === "'") app.run("edit.extract");
    if (e.key === "m") app.run("marker.add");
    if (e.key === "j" || e.key === "k" || e.key === "l") app.run("transport.jkl", { key: e.key });
    if ((e.key === "Delete" || e.key === "Backspace") && clip) app.run("clip.remove", { id: clip.id });
  }

  function blit(canvas: HTMLCanvasElement | undefined, pixels: Uint8Array, width: number, height: number) {
    if (!canvas) return;
    canvas.width = width;
    canvas.height = height;
    const gl = canvas.getContext("webgl2", { preserveDrawingBuffer: true });
    if (!gl) return;
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, width, height, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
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
    gl.viewport(0, 0, width, height);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }

  function draw() {
    if (!app.state.sequence) return;
    const seq = app.state.sequence;
    try {
      blit(program, app.engine.frame(app.state.playhead, seq.width, seq.height), seq.width, seq.height);
    } catch { /* sequence may be empty */ }
    const bin = app.state.bins.find((b) => b.id === app.state.viewer) ?? app.state.bins[0];
    if (bin && source && app.state.sequence) {
      try {
        blit(source, app.engine.frame(0, app.state.sequence.width, app.state.sequence.height), app.state.sequence.width, app.state.sequence.height);
      } catch { /* source stays empty until a sequence exists */ }
    }
  }

  $effect(() => {
    app.state.playhead;
    app.state.sequence;
    app.state.viewer;
    draw();
  });

  function seek(e: PointerEvent, lane: HTMLElement) {
    const box = lane.getBoundingClientRect();
    app.run("transport.seek", { at: Math.max(0, Math.round((e.clientX - box.left) / px)) });
  }

  function clipDown(e: PointerEvent, item: FilmClip) {
    e.stopPropagation();
    app.run("clip.select", { id: item.id });
    if (app.tool === "razor") {
      app.run("clip.razor", { id: item.id, at: app.state.playhead });
      return;
    }
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    drag = { id: item.id, x: e.clientX, start: item.start };
  }

  function clipMove(e: PointerEvent) {
    if (!drag || app.tool !== "select") return;
    const start = Math.max(0, Math.round(drag.start + (e.clientX - drag.x) / px));
    if (start !== drag.start) app.run("clip.move", { id: drag.id, start });
    drag = { ...drag, x: e.clientX, start };
  }

  function clipUp() {
    drag = null;
  }

  function timecode(frames: number) {
    const rate = app.state.sequence?.rate || 24;
    const f = Math.max(0, frames);
    const ff = String(f % rate).padStart(2, "0");
    const s = Math.floor(f / rate);
    const ss = String(s % 60).padStart(2, "0");
    const m = Math.floor(s / 60);
    const mm = String(m % 60).padStart(2, "0");
    const hh = String(Math.floor(m / 60)).padStart(2, "0");
    return `${hh}:${mm}:${ss}:${ff}`;
  }

  function trim(kind: string) {
    if (!clip) return;
    if (kind === "ripple" || kind === "slide") app.run(`clip.${kind}`, { id: clip.id, delta: 1 });
    else if (kind === "roll") app.run("clip.roll", { id: clip.id, delta: 1 });
    else if (kind === "slip") app.run("clip.slip", { id: clip.id, delta: 1 });
    else if (kind === "rate") app.run("clip.rate", { id: clip.id, speed: 2 });
  }
</script>

<svelte:window onkeydown={onKey} />

<div id="film">
  <header id="top">
    <ProductSwitch kind="film" tool={current} />
    <div id="menus">
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "file"} onclick={() => menu = menu === "file" ? "" : "file"}>{tr("File")}</button>
        {#if menu === "file"}
          <div role="menu" aria-label={tr("File")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("project.new", { name: tr("Untitled") }))}>{tr("New project")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => file?.click())}>{tr("Import media")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => project?.click())}>{tr("Open project")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.save())}>{tr("Save project")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("export.video", { format: "webm", encoder: true }))}>{tr("Export WebM")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("audio.export"))}>{tr("Export mix")}</button>
          </div>
        {/if}
      </div>
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "edit"} onclick={() => menu = menu === "edit" ? "" : "edit"}>{tr("Edit")}</button>
        {#if menu === "edit"}
          <div role="menu" aria-label={tr("Edit")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("edit.undo"))}>{tr("Undo")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("edit.redo"))}>{tr("Redo")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("edit.insert", { source: app.state.bins[0]?.id }))}>{tr("Insert clip")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("edit.overwrite", { source: app.state.bins[0]?.id }))}>{tr("Overwrite")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("edit.lift"))}>{tr("Lift")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("edit.extract"))}>{tr("Extract")}</button>
          </div>
        {/if}
      </div>
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "clip"} onclick={() => menu = menu === "clip" ? "" : "clip"}>{tr("Clip")}</button>
        {#if menu === "clip"}
          <div role="menu" aria-label={tr("Clip")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.state.bins[0] && app.run("sequence.fromClip", { id: app.state.bins[0].id }))}>{tr("New sequence from clip")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => clip && app.run("grade.set", { id: clip.id, exposure: 0.5 }))}>{tr("Raise exposure")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => clip && app.run("effect.dissolve", { id: clip.id, duration: 8 }))}>{tr("Add dissolve")}</button>
          </div>
        {/if}
      </div>
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "sequence"} onclick={() => menu = menu === "sequence" ? "" : "sequence"}>{tr("Sequence")}</button>
        {#if menu === "sequence"}
          <div role="menu" aria-label={tr("Sequence")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("sequence.new"))}>{tr("New sequence")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("marker.add"))}>{tr("Add marker")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("sequence.addEdit"))}>{tr("Add edit")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("nest.make"))}>{tr("Nest clips")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("title.add", { text: tr("Title") }))}>{tr("Add title")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("caption.add", { start: app.state.playhead, end: app.state.playhead + 24, text: tr("Caption") }))}>{tr("Add caption")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("interchange.otio"))}>{tr("Write timeline")}</button>
          </div>
        {/if}
      </div>
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "view"} onclick={() => menu = menu === "view" ? "" : "view"}>{tr("View")}</button>
        {#if menu === "view"}
          <div role="menu" aria-label={tr("View")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.play())}>{app.state.playing ? tr("Stop") : tr("Play")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("workspace.set", { name: "color" }))}>{tr("Color layout")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("workspace.set", { name: "audio" }))}>{tr("Audio layout")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("scope.read", { kind: "waveform" }))}>{tr("Read waveform")}</button>
          </div>
        {/if}
      </div>
    </div>
    <div class="spaces">
      {#each spaces as item (item.name)}
        <button type="button" class={{ on: space === item.name }} onclick={() => { space = item.name; app.run("workspace.set", { name: item.name === "edit" ? "edit" : item.name }); }}>{item.label}</button>
      {/each}
    </div>
    <label class="find">{tr("Find")}<input bind:value={find} onkeydown={(e) => { if (e.key === "Enter") app.run("find.command", { q: find }); }} /></label>
    <span class="grow"></span>
    <output class="time">{timecode(app.state.playhead)}</output>
  </header>
  <div id="workspace">
    <aside id="bins">
      <div class="panel-head">
        <strong>{tr("Bins")}</strong>
        <button type="button" onclick={() => file?.click()}>{tr("Import")}</button>
      </div>
      <label class="search">{tr("Search")}<input bind:value={search} /></label>
      {#if app.state.bins.length === 0}
        <p class="note">{tr("Add a still, a video, or a sound.")}</p>
      {/if}
      <div class="bin-grid">
        {#each bins as item (item.id)}
          <button type="button" class={["file", { on: app.state.viewer === item.id }]} onclick={() => app.run("clip.viewer", { id: item.id })} ondblclick={() => app.run("clip.place", { source: item.id, start: app.state.playhead })}>
            <i class={item.kind}></i>
            <strong>{item.name}</strong>
            <small>{item.kind} {item.width} × {item.height}</small>
          </button>
        {/each}
      </div>
    </aside>
    <section id="viewer">
      <div class="monitors">
        <figure>
          <figcaption>{tr("Source")}</figcaption>
          <canvas bind:this={source} width="320" height="180" aria-label={tr("Source")}></canvas>
          <div class="transport">
            <button type="button" onclick={() => app.run("mark.in", { at: app.state.playhead })}>{tr("Mark in")}</button>
            <button type="button" onclick={() => app.run("mark.out", { at: app.state.playhead })}>{tr("Mark out")}</button>
            <button type="button" onclick={() => app.state.bins[0] && app.run("edit.insert", { source: app.state.viewer || app.state.bins[0].id })}>{tr("Insert")}</button>
            <button type="button" onclick={() => app.state.bins[0] && app.run("edit.overwrite", { source: app.state.viewer || app.state.bins[0].id })}>{tr("Overwrite")}</button>
          </div>
        </figure>
        <figure>
          <figcaption>{tr("Program")}</figcaption>
          <canvas bind:this={program} width="640" height="360" aria-label={tr("Sequence viewer")}></canvas>
          <div class="transport">
            <button type="button" class="icon" aria-label={app.state.playing ? tr("Stop") : tr("Play")} onclick={() => app.play()}><Icon name={app.state.playing ? "stop" : "play"} /></button>
            <output>{timecode(app.state.playhead)}</output>
          </div>
        </figure>
      </div>
    </section>
    <aside id="grade">
      <div class="panel-head"><strong>{space === "edit" ? tr("Inspector") : spaces.find((s) => s.name === space)?.label}</strong></div>
      {#if !clip}
        <p class="note">{tr("Choose a clip first.")}</p>
      {:else if space === "color" || space === "edit"}
        <label>{tr("Exposure")} <input type="range" min="-2" max="2" step="0.05" value={clip.exposure} oninput={(e) => app.run("grade.set", { id: clip.id, exposure: +e.currentTarget.value })} /></label>
        <label>{tr("Saturation")} <input type="range" min="0" max="2" step="0.05" value="1" oninput={(e) => app.run("grade.set", { id: clip.id, saturation: +e.currentTarget.value })} /></label>
        <label>{tr("Opacity")} <input type="range" min="0" max="1" step="0.05" value={clip.opacity} oninput={(e) => app.run("motion.set", { id: clip.id, opacity: +e.currentTarget.value })} /></label>
        <button type="button" onclick={() => app.run("grade.set", { id: clip.id, temperature: 0.4, tint: 0.1 })}>{tr("Warm the clip")}</button>
        <button type="button" onclick={() => app.run("grade.look", { id: clip.id, name: "warm", intensity: 1 })}>{tr("Apply look")}</button>
        <button type="button" onclick={() => app.run("grade.vignette", { id: clip.id, amount: 0.5 })}>{tr("Add vignette")}</button>
        <button type="button" onclick={() => app.run("scope.read", { kind: "vectorscope" })}>{tr("Read vectorscope")}</button>
      {/if}
      {#if clip && (space === "effects" || space === "edit")}
        <button type="button" onclick={() => app.run("effect.add", { id: clip.id, kind: "blur" })}>{tr("Add blur")}</button>
        <button type="button" onclick={() => app.run("effect.dissolve", { id: clip.id, duration: 8 })}>{tr("Add dissolve")}</button>
        <button type="button" onclick={() => app.run("keyframe.add", { id: clip.id, opacity: 0.7, at: app.state.playhead })}>{tr("Keyframe opacity")}</button>
        <button type="button" onclick={() => app.run("mask.add", { id: clip.id, kind: "ellipse", cx: 4, cy: 4, rx: 3, ry: 3 })}>{tr("Add ellipse mask")}</button>
      {/if}
      {#if clip && (space === "audio" || space === "edit")}
        <label>{tr("Volume")} <input type="range" min="0" max="2" step="0.05" value={clip.volume ?? 1} oninput={(e) => app.run("audio.volume", { id: clip.id, volume: +e.currentTarget.value })} /></label>
        <button type="button" onclick={() => app.run("audio.fade", { id: clip.id, in: 6, out: 6 })}>{tr("Fade clip")}</button>
        <button type="button" onclick={() => app.run("audio.loudness")}>{tr("Read loudness")}</button>
      {/if}
    </aside>
  </div>
  <section id="timeline">
    <div id="tools">
      {#each tools as tool (tool.name)}
        <button type="button" aria-label={tool.label} title={tool.label} aria-pressed={app.tool === tool.name} onclick={() => { app.run("tool.set", { name: tool.name }); if (tool.name !== "select" && tool.name !== "razor" && tool.name !== "hand") trim(tool.name); }}><Icon name={tool.icon} /></button>
      {/each}
    </div>
    <div class="tracks">
      <div class="ruler">
        <button type="button" class="seek" aria-label={tr("Playhead")} onpointerdown={(e) => seek(e, e.currentTarget)}></button>
        <b style="left:{app.state.playhead * px}px"></b>
      </div>
      {#each app.state.sequence?.tracks ?? [] as track (track.id)}
        <div class="track">
          <div class="head">
            <strong>{track.name}</strong>
            <button type="button" aria-pressed={track.mute} onclick={() => app.run("track.mix", { id: track.id, mute: !track.mute })}>{tr("Mute")}</button>
          </div>
          <div class="lane">
            {#each (app.state.sequence?.clips ?? []).filter((c) => c.track === track.id) as item (item.id)}
              <button type="button" class={["clip", track.kind, { on: clip?.id === item.id }]} style="left:{item.start * px}px;width:{Math.max(16, item.length * px)}px"
                onpointerdown={(e) => clipDown(e, item)} onpointermove={clipMove} onpointerup={clipUp}>{binName(item.source)}</button>
            {/each}
          </div>
        </div>
      {/each}
    </div>
    <aside class="meters" aria-hidden="true"><i></i><i></i></aside>
  </section>
  <footer id="status">{app.notice || "FilmFool"}</footer>
  <input bind:this={file} type="file" hidden accept=".png,.jpg,.jpeg,.webp,.gif,.bmp,.tif,.tiff,.mp4,.webm,.mov,.wav,.mp3,.flac,.aac,image/*,video/*,audio/*" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.importFile(f); e.currentTarget.value = ""; }} />
  <input bind:this={project} type="file" hidden accept=".filmfool" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.openProject(f); e.currentTarget.value = ""; }} />
  {#if app.recover}
    <dialog open>
      <p>{tr("Recover unsaved work?")}</p>
      <p>{app.recover}</p>
      <button type="submit" onclick={() => app.takeRecovery()}>{tr("Recover")}</button>
    </dialog>
  {/if}
</div>
