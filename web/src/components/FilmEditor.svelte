<script lang="ts">
  import type { FilmApp } from "../film-app.svelte.ts";
  import { tr } from "../i18n.ts";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: FilmApp } = $props();
  let file = $state<HTMLInputElement>();
  let project = $state<HTMLInputElement>();
  let menu = $state("");
  let canvas = $state<HTMLCanvasElement>();
  const tools = [
    { name: "select", label: tr("Select"), key: "v" },
    { name: "razor", label: tr("Razor"), key: "c" },
    { name: "ripple", label: tr("Ripple"), key: "b" },
    { name: "roll", label: tr("Roll"), key: "n" },
    { name: "slip", label: tr("Slip"), key: "y" },
    { name: "slide", label: tr("Slide"), key: "u" },
    { name: "rate", label: tr("Rate"), key: "r" },
    { name: "hand", label: tr("Hand"), key: "h" },
  ];
  const current = $derived(tools.find((t) => t.name === app.tool) ?? tools[0]!);

  function choose(fn: () => void) {
    menu = "";
    fn();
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
  }

  function draw() {
    if (!canvas || !app.state.sequence) return;
    const seq = app.state.sequence;
    canvas.width = seq.width;
    canvas.height = seq.height;
    const pixels = app.engine.frame(app.state.playhead, seq.width, seq.height);
    const ctx = canvas.getContext("2d")!;
    ctx.putImageData(new ImageData(new Uint8ClampedArray(pixels), seq.width, seq.height), 0, 0);
  }

  $effect(() => {
    app.state.playhead;
    app.state.sequence;
    draw();
  });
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
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("interchange.otio"))}>{tr("Write timeline")}</button>
          </div>
        {/if}
      </div>
      <div class="menu">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "view"} onclick={() => menu = menu === "view" ? "" : "view"}>{tr("View")}</button>
        {#if menu === "view"}
          <div role="menu" aria-label={tr("View")}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.play())}>{app.state.playing ? tr("Stop") : tr("Play")}</button>
          </div>
        {/if}
      </div>
    </div>
    <span class="grow"></span>
    <button type="button" class="play" onclick={() => app.play()}>{app.state.playing ? tr("Stop") : tr("Play")}</button>
    <output class="time">{app.state.playhead}</output>
  </header>
  <div id="workspace">
    <aside id="bins">
      <div class="panel-head"><strong>{tr("Bins")}</strong></div>
      {#if app.state.bins.length === 0}
        <p class="note">{tr("Add a still, a video, or a sound.")}</p>
      {/if}
      {#each app.state.bins as item (item.id)}
        <button type="button" class="file" onclick={() => app.run("clip.place", { source: item.id, start: app.state.playhead })} ondblclick={() => app.run("clip.viewer", { id: item.id })}>
          <strong>{item.name}</strong>
          <small>{item.kind} {item.width} × {item.height}</small>
        </button>
      {/each}
    </aside>
    <section id="viewer">
      <div id="tools">
        {#each tools as tool (tool.name)}
          <button type="button" aria-label={tool.label} aria-pressed={app.tool === tool.name} onclick={() => app.run("tool.set", { name: tool.name })}>{tool.label}</button>
        {/each}
      </div>
      <canvas bind:this={canvas} width="640" height="360" aria-label={tr("Sequence viewer")}></canvas>
    </section>
  </div>
  <section id="timeline">
    {#each app.state.sequence?.tracks ?? [] as track (track.id)}
      <div class="track">
        <span>{track.name}</span>
        <div class="lane">
          {#each (app.state.sequence?.clips ?? []).filter((c) => c.track === track.id) as clip (clip.id)}
            <button type="button" class="clip" style="left:{clip.start * 4}px;width:{Math.max(16, clip.length * 4)}px" onclick={() => app.run("clip.razor", { id: clip.id, at: app.state.playhead })}>{clip.id}</button>
          {/each}
        </div>
      </div>
    {/each}
  </section>
  <footer id="status">{app.notice || "FilmFool"}</footer>
  <input bind:this={file} type="file" hidden accept=".png,.jpg,.jpeg,.webp,.gif,.bmp,.mp4,.webm,.mov,.wav,image/*,video/*,audio/wav" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.importFile(f); e.currentTarget.value = ""; }} />
  <input bind:this={project} type="file" hidden accept=".filmfool" onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) app.openProject(f); e.currentTarget.value = ""; }} />
  {#if app.recover}
    <dialog open>
      <p>{tr("Recover unsaved work?")}</p>
      <p>{app.recover}</p>
      <button type="submit" onclick={() => app.takeRecovery()}>{tr("Recover")}</button>
    </dialog>
  {/if}
</div>
