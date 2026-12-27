<script lang="ts">
  import { flushSync } from "svelte";
  import type { SoundApp } from "../sound-app.svelte.ts";
  import { tr } from "../i18n.ts";
  import Icon from "./Icon.svelte";
  import IconButton from "./IconButton.svelte";
  import ProductSwitch from "./ProductSwitch.svelte";

  let { app }: { app: SoundApp } = $props();
  let file: HTMLInputElement;
  let menu = $state("");
  let menuBox = $state<HTMLElement>();
  let headers = $state<HTMLElement>();
  let timeline = $state<HTMLElement>();
  let px = $state(0.01);
  let trackId = $state<number | null>(null);
  let drag = $state<{ id: number; x: number; start: number; track: number } | null>(null);
  const time = $derived(format(app.state.playhead, app.state.rate));
  const length = $derived(format(app.state.length, app.state.rate));
  const selected = $derived(app.state.clips.find((c) => c.id === app.selected) ?? null);
  const track = $derived(app.state.tracks.find((t) => t.id === trackId) ?? app.state.tracks.find((t) => t.id === selected?.track) ?? null);
  const keys = $derived(app.state.tracks.find((t) => t.kind === "instrument") ?? null);
  const span = $derived(Math.max(app.state.length, app.state.rate * 8, app.state.playhead + app.state.rate));
  const width = $derived(Math.ceil(span * px));
  const ticks = $derived(Array.from({ length: Math.ceil(span / app.state.rate) + 1 }, (_, i) => i));
  const pitches = [72, 71, 70, 69, 68, 67, 66, 65, 64, 63, 62, 61, 60];
  const hues = ["#3f6b58", "#3d5f7a", "#7a5a32", "#5a4578", "#7a4548"];

  function format(samples: number, rate: number): string {
    const s = samples / rate;
    const m = Math.floor(s / 60);
    const rest = (s - m * 60).toFixed(2).padStart(5, "0");
    return `${m}:${rest}`;
  }

  function noteName(pitch: number): string {
    return `${["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][pitch % 12]}${Math.floor(pitch / 12) - 1}`;
  }

  function wave(source: number, clipWidth: number, mid: number): string {
    const n = Math.max(8, Math.floor(clipWidth));
    const peaks = app.engine.peaks(source, n);
    const up = [...peaks].map((p, i) => `${i},${mid - p * 14}`);
    const down = [...peaks].map((p, i) => `${i},${mid + p * 14}`).reverse();
    return [...up, ...down].join(" ");
  }

  function stereo(source: number): boolean {
    return (app.state.sources.find((s) => s.id === source)?.channels ?? 1) > 1;
  }

  function trackIndex(id: number): number {
    return Math.max(0, app.state.tracks.findIndex((t) => t.id === id));
  }

  function sourceName(id: number): string {
    return app.state.sources.find((s) => s.id === id)?.name ?? tr("Clip");
  }

  function addTrack(kind: "audio" | "instrument") {
    app.run("track.add", { kind, name: kind === "audio" ? tr("Audio") : tr("Instrument") });
    trackId = app.state.tracks.at(-1)?.id ?? null;
  }

  function seek(e: MouseEvent, box: HTMLElement) {
    const r = box.getBoundingClientRect();
    const at = Math.max(0, Math.round((e.clientX - r.left + box.scrollLeft) / px));
    app.run("transport.seek", { at });
  }

  function seekRatio(e: MouseEvent, box: HTMLElement) {
    const r = box.getBoundingClientRect();
    app.run("transport.seek", { at: Math.max(0, Math.round(((e.clientX - r.left) / r.width) * span)) });
  }

  function place(source: number) {
    let id = track?.kind === "audio" ? track.id : app.state.tracks.find((t) => t.kind === "audio")?.id;
    if (!id) {
      app.run("track.add", { kind: "audio", name: sourceName(source) });
      id = app.state.tracks.at(-1)?.id;
    }
    if (id) app.run("clip.add", { track: id, source, start: app.state.playhead });
  }

  function zoom(next: number) {
    px = Math.min(0.04, Math.max(0.002, next));
  }

  function showMenu(next: string) {
    menu = next;
    flushSync();
    if (next) menuBox?.querySelector<HTMLElement>("[aria-expanded=true]")?.parentElement?.querySelector<HTMLElement>("[role=menuitem]")?.focus();
  }

  function menuKey(e: KeyboardEvent) {
    if (!menu) return;
    const all = [...(menuBox?.querySelectorAll<HTMLElement>(`#${menu} [role=menuitem]`) ?? [])];
    const at = all.indexOf(e.target as HTMLElement);
    if (e.key === "Escape") {
      const title = menu;
      showMenu("");
      menuBox?.querySelector<HTMLElement>(`#${title} > button`)?.focus();
    } else if (e.key === "ArrowDown") all[(at + 1) % all.length]?.focus();
    else if (e.key === "ArrowUp") all[(at - 1 + all.length) % all.length]?.focus();
    else if (e.key === "Home") all[0]?.focus();
    else if (e.key === "End") all.at(-1)?.focus();
    else return;
    e.preventDefault();
  }

  function choose(run: () => void) {
    showMenu("");
    run();
  }

  function sync(from: HTMLElement, to: HTMLElement | undefined) {
    if (to && to.scrollTop !== from.scrollTop) to.scrollTop = from.scrollTop;
  }

  function startDrag(e: PointerEvent, clip: { id: number; start: number; track: number }) {
    e.stopPropagation();
    app.selected = clip.id;
    trackId = clip.track;
    drag = { id: clip.id, x: e.clientX, start: clip.start, track: clip.track };
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
  }

  function moveDrag(e: PointerEvent) {
    if (!drag) return;
    const next = Math.max(0, Math.round(drag.start + (e.clientX - drag.x) / px));
    const clip = app.state.clips.find((c) => c.id === drag!.id);
    if (clip) clip.start = next;
  }

  function endDrag() {
    if (!drag) return;
    const clip = app.state.clips.find((c) => c.id === drag!.id);
    const start = clip?.start ?? drag.start;
    const id = drag.id;
    const moved = start !== drag.start;
    drag = null;
    app.refresh();
    if (moved) app.run("clip.move", { id, start });
  }

  function setInsert(trackId: number, slot: number, plugin: string) {
    if (plugin) app.run("mix.insert", { track: trackId, plugin, slot });
    else app.run("mix.clear", { track: trackId, slot });
  }

  function onKey(e: KeyboardEvent) {
    if (e.code === "Space" && !(e.target instanceof HTMLInputElement) && !(e.target instanceof HTMLSelectElement) && !(e.target instanceof HTMLTextAreaElement)) {
      e.preventDefault();
      if (app.state.playing) app.stop();
      else void app.play();
    }
    if ((e.metaKey || e.ctrlKey) && e.key === "z") {
      e.preventDefault();
      app.run(e.shiftKey ? "edit.redo" : "edit.undo");
    }
  }
</script>

<svelte:window onkeydown={onKey} />

<div id="sound" style="--beat:{app.state.rate * px}px">
  <header id="top">
    <ProductSwitch kind="sound" />
    {#if menu}
      <div class="shade" role="presentation" onpointerdown={() => showMenu("")}></div>
    {/if}
    <div id="menus" bind:this={menuBox}>
      <div class="menu" id="session">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "session"} onclick={() => showMenu(menu === "session" ? "" : "session")} onkeydown={menuKey}>{tr("Session")}</button>
        {#if menu === "session"}
          <div role="menu" aria-label={tr("Session")} tabindex="-1" onkeydown={menuKey}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("session.new", { name: tr("Untitled") }))}>{tr("New session")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.run("session.demo"))}>{tr("Open the demo song")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => file.click())}>{tr("Import audio")}</button>
            <hr />
            <button type="button" role="menuitem" onclick={() => choose(() => app.save())}>{tr("Save session")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.bounce())}>{tr("Bounce mix")}</button>
          </div>
        {/if}
      </div>
      <div class="menu" id="edit">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "edit"} onclick={() => showMenu(menu === "edit" ? "" : "edit")} onkeydown={menuKey}>{tr("Edit")}</button>
        {#if menu === "edit"}
          <div role="menu" aria-label={tr("Edit")} tabindex="-1" onkeydown={menuKey}>
            <button type="button" role="menuitem" disabled={!app.state.undo} onclick={() => choose(() => app.run("edit.undo"))}>{tr("Undo")}</button>
            <button type="button" role="menuitem" disabled={!app.state.redo} onclick={() => choose(() => app.run("edit.redo"))}>{tr("Redo")}</button>
            <hr />
            <button type="button" role="menuitem" disabled={!selected} onclick={() => choose(() => selected && app.run("clip.split", { id: selected.id, at: app.state.playhead }))}>{tr("Split at playhead")}</button>
            <button type="button" role="menuitem" disabled={!selected} onclick={() => choose(() => { if (selected) { app.run("clip.remove", { id: selected.id }); app.selected = null; } })}>{tr("Delete clip")}</button>
          </div>
        {/if}
      </div>
      <div class="menu" id="view">
        <button type="button" aria-haspopup="menu" aria-expanded={menu === "view"} onclick={() => showMenu(menu === "view" ? "" : "view")} onkeydown={menuKey}>{tr("View")}</button>
        {#if menu === "view"}
          <div role="menu" aria-label={tr("View")} tabindex="-1" onkeydown={menuKey}>
            <button type="button" role="menuitem" onclick={() => choose(() => app.view = "edit")}>{tr("Arrange")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => app.view = "mix")}>{tr("Mix")}</button>
            <hr />
            <button type="button" role="menuitem" onclick={() => choose(() => zoom(px * 1.25))}>{tr("Zoom in")}</button>
            <button type="button" role="menuitem" onclick={() => choose(() => zoom(px / 1.25))}>{tr("Zoom out")}</button>
          </div>
        {/if}
      </div>
    </div>
    <IconButton name="undo" label={tr("Undo")} disabled={!app.state.undo} onclick={() => app.run("edit.undo")} />
    <IconButton name="redo" label={tr("Redo")} disabled={!app.state.redo} onclick={() => app.run("edit.redo")} />
    <div class="views" role="tablist" aria-label={tr("View")}>
      <button type="button" role="tab" aria-selected={app.view === "edit"} class={{ on: app.view === "edit" }} onclick={() => app.view = "edit"}>{tr("Arrange")}</button>
      <button type="button" role="tab" aria-selected={app.view === "mix"} class={{ on: app.view === "mix" }} onclick={() => app.view = "mix"}>{tr("Mix")}</button>
    </div>
    <span class="grow"></span>
    <span class="session-name">{app.state.name || tr("Untitled")}</span>
    <button type="button" onclick={() => file.click()}>{tr("Import audio")}</button>
    <button type="button" class="primary" onclick={() => app.bounce()}>{tr("Bounce mix")}</button>
    <input bind:this={file} type="file" accept="audio/wav,.wav" hidden onchange={(e) => { const f = e.currentTarget.files?.[0]; if (f) void app.openWav(f); e.currentTarget.value = ""; }} />
  </header>

  {#if app.state.tracks.length === 0 && app.view === "edit"}
    <section id="start">
      <h1>{tr("Start a session")}</h1>
      <p>{tr("Open the demo song, import a WAV file, or add a track. Files stay on this device.")}</p>
      <div class="buttons">
        <button type="button" class="primary" onclick={() => app.run("session.demo")}>{tr("Open the demo song")}</button>
        <button type="button" onclick={() => file.click()}>{tr("Import audio")}</button>
        <button type="button" onclick={() => addTrack("audio")}>{tr("Add audio track")}</button>
      </div>
    </section>
  {:else}
    <div id="workspace">
      <aside id="files">
        <div class="panel-head">
          <strong>{tr("Files")}</strong>
          <IconButton name="plus" label={tr("Import audio")} onclick={() => file.click()} />
        </div>
        <div class="file-head"><span>{tr("Name")}</span><span>{tr("Duration")}</span></div>
        {#each app.state.sources as source (source.id)}
          <button type="button" class="file" onclick={() => place(source.id)}>
            <b>{source.name}</b>
            <small>{source.channels === 1 ? tr("Mono") : tr("Stereo")} · {format(source.frames, source.rate)}</small>
          </button>
        {:else}
          <p class="note">{tr("No files in this session.")}</p>
        {/each}
        <div class="panel-head">
          <strong>{tr("Tracks")}</strong>
          <IconButton name="plus" label={tr("Add audio track")} onclick={() => addTrack("audio")} />
          <button type="button" class="tiny" title={tr("Add instrument track")} aria-label={tr("Add instrument track")} onclick={() => addTrack("instrument")}>{tr("Instrument")}</button>
        </div>
        {#if track}
          <div class="props">
            <strong>{tr("Properties")}</strong>
            <label>{tr("Name")} <input type="text" value={track.name} onchange={(e) => app.run("track.set", { id: track.id, name: e.currentTarget.value })} /></label>
            {#if selected}
              <p>{sourceName(selected.source)}</p>
              <button type="button" onclick={() => app.run("clip.split", { id: selected.id, at: app.state.playhead })}>{tr("Split at playhead")}</button>
              <button type="button" onclick={() => { app.run("clip.remove", { id: selected.id }); app.selected = null; }}>{tr("Delete clip")}</button>
            {/if}
            <button type="button" onclick={() => { app.run("track.remove", { id: track.id }); trackId = null; app.selected = null; }}>{tr("Remove track")}</button>
          </div>
          <div class="props">
            <strong>{tr("Effects")}</strong>
            {#each [0, 1, 2, 3] as slot (slot)}
              <label>{tr("Insert")} {slot + 1}
                <select value={track.inserts[slot]?.kind ?? ""} onchange={(e) => setInsert(track.id, slot, e.currentTarget.value)}>
                  <option value="">{tr("None")}</option>
                  <option value="gain">{tr("Gain")}</option>
                  <option value="tone">{tr("Tone")}</option>
                  <option value="squeeze">{tr("Squeeze")}</option>
                  <option value="echo">{tr("Echo")}</option>
                  <option value="room">{tr("Room")}</option>
                </select>
              </label>
            {/each}
          </div>
        {/if}
      </aside>

      {#if app.view === "edit"}
        <section id="editor">
          <button type="button" class="navigator" aria-label={tr("Seek")} onclick={(e) => seekRatio(e, e.currentTarget)}>
            {#each app.state.clips as clip (clip.id)}
              <i style="left:{(clip.start / span) * 100}%;width:{Math.max(0.4, (clip.length / span) * 100)}%;top:{4 + (trackIndex(clip.track) % 4) * 5}px;background:{hues[trackIndex(clip.track) % hues.length]}"></i>
            {/each}
            <b style="left:{(app.state.playhead / span) * 100}%"></b>
          </button>
          <div class="tools">
            <span class="time" aria-label={tr("Playhead")}>{time}</span>
            <span class="note">{length}</span>
            <span class="grow"></span>
            <IconButton name="minus" label={tr("Zoom out")} onclick={() => zoom(px / 1.25)} />
            <IconButton name="plus" label={tr("Zoom in")} onclick={() => zoom(px * 1.25)} />
          </div>
          <div id="arrange">
            <div class="headers" bind:this={headers} onscroll={() => headers && sync(headers, timeline)}>
              <div class="row head"><span>{tr("Tracks")}</span></div>
              {#each app.state.tracks as item, i (item.id)}
                <div class={["row", { on: track?.id === item.id }]} style="--hue:{hues[i % hues.length]}">
                  <button type="button" class="pick" onclick={() => trackId = item.id}>
                    <i class="pip"></i>
                    <b>{item.name}</b>
                  </button>
                  <div class="msr">
                    <button type="button" class="tiny" aria-pressed={item.mute} onclick={() => app.run("track.set", { id: item.id, mute: !item.mute })}>{tr("Mute")}</button>
                    <button type="button" class="tiny" aria-pressed={item.solo} onclick={() => app.run("track.set", { id: item.id, solo: !item.solo })}>{tr("Solo")}</button>
                    <button type="button" class="tiny" aria-pressed={item.arm} onclick={() => app.run("track.set", { id: item.id, arm: !item.arm })}>{tr("Arm")}</button>
                  </div>
                  <label>{tr("Volume")} <input type="range" min="-60" max="12" step="0.5" value={item.volume} oninput={(e) => app.run("track.set", { id: item.id, volume: +e.currentTarget.value })} /> <output>{item.volume.toFixed(1)}</output></label>
                  <label>{tr("Balance")} <input type="range" min="-1" max="1" step="0.05" value={item.pan} oninput={(e) => app.run("track.set", { id: item.id, pan: +e.currentTarget.value })} /></label>
                </div>
              {/each}
            </div>
            <div class="timeline" role="list" bind:this={timeline} onscroll={() => timeline && sync(timeline, headers)}>
              <button type="button" class="ruler" style="width:{width}px" aria-label={tr("Seek")} onclick={(e) => seek(e, e.currentTarget.parentElement!)}>
                {#each ticks as t (t)}
                  <span style="left:{t * app.state.rate * px}px">{t}s</span>
                {/each}
              </button>
              {#each app.state.tracks as item, i (item.id)}
                <div class="lane" role="listitem" aria-label={item.name} style="width:{width}px;--hue:{hues[i % hues.length]}">
                  <button type="button" class="seek" aria-label={tr("Seek")} onclick={(e) => { trackId = item.id; seek(e, e.currentTarget.parentElement!.parentElement!); }}></button>
                  {#if item.kind === "audio"}
                    {#each app.state.clips.filter((c) => c.track === item.id) as clip (clip.id)}
                      <button type="button" class={["clip", { on: app.selected === clip.id }]} style="left:{clip.start * px}px;width:{Math.max(24, clip.length * px)}px"
                        onclick={(e) => { e.stopPropagation(); app.selected = clip.id; trackId = clip.track; }}
                        onpointerdown={(e) => startDrag(e, clip)} onpointermove={moveDrag} onpointerup={endDrag} aria-label={sourceName(clip.source)}>
                        <em>{sourceName(clip.source)}</em>
                        {#if stereo(clip.source)}
                          <svg viewBox="0 0 {Math.max(8, Math.floor(clip.length * px))} 64" preserveAspectRatio="none">
                            <polygon points={wave(clip.source, clip.length * px, 16)} />
                            <polygon points={wave(clip.source, clip.length * px, 48)} />
                          </svg>
                        {:else}
                          <svg viewBox="0 0 {Math.max(8, Math.floor(clip.length * px))} 64" preserveAspectRatio="none">
                            <polygon points={wave(clip.source, clip.length * px, 32)} />
                          </svg>
                        {/if}
                      </button>
                    {/each}
                  {:else}
                    {#each app.state.notes.filter((n) => n.track === item.id) as note (note.id)}
                      <span class="pitch" style="left:{note.start * px}px;width:{Math.max(8, note.length * px)}px;bottom:{(note.pitch - 60) * 4}px"></span>
                    {/each}
                  {/if}
                </div>
              {/each}
              <i class="playhead" style="left:{app.state.playhead * px}px"></i>
            </div>
          </div>
          {#if keys && track?.kind === "instrument"}
            <section id="roll" aria-label={tr("Note roll")}>
              <div class="keys">
                {#each pitches as pitch (pitch)}
                  <button type="button" class={["key", { black: [1, 3, 6, 8, 10].includes(pitch % 12) }]}
                    onclick={() => app.run("note.add", { track: keys.id, pitch, start: app.state.playhead, length: 12000, velocity: 100 })}
                    aria-label={tr("Add a note")}>{noteName(pitch)}</button>
                {/each}
              </div>
              <div class="grid" style="width:{width}px">
                {#each pitches as pitch (pitch)}
                  <div class={["step", { black: [1, 3, 6, 8, 10].includes(pitch % 12) }]}></div>
                {/each}
                {#each app.state.notes.filter((n) => n.track === keys.id) as note (note.id)}
                  <button type="button" class="pitch" style="left:{note.start * px}px;width:{Math.max(8, note.length * px)}px;top:{(72 - note.pitch) * 18}px"
                    aria-label={tr("Remove note")} onclick={() => app.run("note.remove", { id: note.id })}></button>
                {/each}
                <i class="playhead" style="left:{app.state.playhead * px}px"></i>
              </div>
            </section>
          {/if}
        </section>
      {:else}
        <section id="mixer">
          {#each app.state.tracks as item, i (item.id)}
            <article style="--hue:{hues[i % hues.length]}">
              <i class="pip"></i>
              <strong>{item.name}</strong>
              <small>{item.kind === "audio" ? tr("Audio") : tr("Instrument")}</small>
              <label>{tr("Insert")}
                <select value={item.inserts[0]?.kind ?? ""} onchange={(e) => setInsert(item.id, 0, e.currentTarget.value)}>
                  <option value="">{tr("None")}</option>
                  <option value="gain">{tr("Gain")}</option>
                  <option value="tone">{tr("Tone")}</option>
                  <option value="squeeze">{tr("Squeeze")}</option>
                  <option value="echo">{tr("Echo")}</option>
                  <option value="room">{tr("Room")}</option>
                </select>
              </label>
              <label>{tr("Balance")}
                <input type="range" min="-1" max="1" step="0.05" value={item.pan} aria-label={tr("Balance")}
                  oninput={(e) => app.run("track.set", { id: item.id, pan: +e.currentTarget.value })} />
              </label>
              <output>{item.volume.toFixed(1)} {tr("dB")}</output>
              <input class="fader" type="range" min="-60" max="12" step="0.5" value={item.volume} aria-label={tr("Volume")}
                oninput={(e) => app.run("track.set", { id: item.id, volume: +e.currentTarget.value })} />
              <div class="pair">
                <button type="button" class="tiny" aria-pressed={item.mute} onclick={() => app.run("track.set", { id: item.id, mute: !item.mute })}>{tr("Mute")}</button>
                <button type="button" class="tiny" aria-pressed={item.solo} onclick={() => app.run("track.set", { id: item.id, solo: !item.solo })}>{tr("Solo")}</button>
                <button type="button" class="tiny" aria-pressed={item.arm} onclick={() => app.run("track.set", { id: item.id, arm: !item.arm })}>{tr("Arm")}</button>
              </div>
            </article>
          {:else}
            <p class="note">{tr("Add a track to mix.")}</p>
          {/each}
        </section>
      {/if}
    </div>
  {/if}

  <footer id="transport">
    <IconButton name="skip" label={tr("Return")} onclick={() => { app.stop(); app.run("transport.seek", { at: 0 }); }} />
    <button type="button" class="icon play" title={tr("Play")} aria-label={tr("Play")} disabled={app.state.playing} onclick={() => app.play()}>
      <Icon name="play" />
    </button>
    <button type="button" class="icon" title={tr("Stop")} aria-label={tr("Stop")} onclick={() => app.stop()}>
      <Icon name="stop" />
    </button>
    <button type="button" class={{ recording: app.recording }} onclick={() => app.record()}>{app.recording ? tr("Stop recording") : tr("Record")}</button>
    <span class="time" aria-label={tr("Playhead")}>{time}</span>
    <div class="meters" aria-label={tr("Meters")}>
      <i style="height:{Math.round(app.meter[0]! * 100)}%"></i>
      <i style="height:{Math.round(app.meter[1]! * 100)}%"></i>
    </div>
    <span class="note">{app.state.tracks.length === 1 ? tr("1 track") : tr`${app.state.tracks.length} tracks`}</span>
    {#if app.state.playing}<span class="note">{tr("Playing")}</span>{/if}
    {#if app.notice}<span class="bad" role="alert">{app.notice}</span>{/if}
  </footer>
</div>
