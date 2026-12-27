<script lang="ts">
  import { untrack } from "svelte";
  import { documentName, download } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fine, informed, layered, make, TYPES, typesOf, WHAT, type FileType, type Made, type Settings } from "../export.ts";
  import { canWrite } from "../images.ts";
  import Modal from "./Modal.svelte";
  import { digits, tr } from "../i18n.ts";
  let { app, done }: { app: App; done: () => void } = $props();

  const s: Settings = $state(untrack(() => ({ ...app.presets.last })));
  let preset = $state("");
  let name = $state("");
  let made: Made | null = $state.raw(null);
  let status = $state("");
  let said = $state("");
  let avif = $state(true);
  void canWrite(TYPES.avif.mime).then((can) => (avif = can));

  /** Adjustments that other programs calculate in their own way. */
  const CLOSE = ["hue_saturation", "exposure", "vibrance", "color_balance", "photo_filter"];
  const doc = $derived(app.doc!);
  const whole = $derived(layered(s.type));
  const what = $derived(whole ? "image" : s.what);
  const timed = $derived(doc.layers.some((l) => l.delay && !l.parent));
  /** What another program will not find in the file. */
  const losses = $derived.by(() => {
    const all = doc.layers;
    if (s.type === "svg") return [
      all.some((l) => l.kind === "pixel" && (l.filters.length || (!l.text && !l.shape && !l.cover))) && tr("Layers with pixels or filters become pictures inside the file, which this editor leaves out when it opens SVG files."),
      all.some((l) => l.text) && tr("Text becomes shapes."),
      all.some((l) => l.adjustment) && tr("Adjustment layers are left out."),
      all.some((l) => l.style) && tr("Layer styles are left out."),
      all.some((l) => l.clip || (l.mask && (l.kind === "group" || l.shape || l.text || l.cover))) && tr("Clipping and masks of shapes and groups are left out."),
    ].filter(Boolean).join(" ");
    return [
      all.some((l) => l.text || l.shape || l.cover) && tr("Text, shapes and fills become pixels."),
      all.some((l) => l.flat) && tr("Groups with a style become one layer."),
      all.some((l) => l.style) && tr("Layer styles become pixels, with shadows, glows and outlines in a layer of their own."),
      all.some((l) => l.adjustment && "lookup" in l.adjustment) && tr("Color tables are left out, so the layers look different. Only the flattened image in the file shows them."),
      all.some((l) => l.adjustment && CLOSE.some((k) => k in l.adjustment!)) && tr("Some adjustments can look a little different in other programs."),
    ].filter(Boolean).join(" ");
  });

  // The file is made before saving, so that its real size can be shown.
  $effect(() => {
    const now = { ...$state.snapshot(s), what };
    const from = app.doc!;
    let stale = false;
    made = null;
    status = tr("Preparing the image…");
    const timer = setTimeout(async () => {
      try {
        const out = await make(app.engine, from, documentName(app), now, (part) => {
          if (!stale) status = tr`Preparing the image, ${Math.round(part * 100)}%`;
        });
        if (stale) return;
        made = out;
        const kb = out.blob.size / 1024;
        status = `${out.about}${out.about.endsWith(".") ? " " : ", "}${kb < 1024 ? `${digits(kb, 1)} KB` : `${digits(kb / 1024, 2)} MB`}`;
      } catch (e) {
        if (!stale) status = e instanceof Error ? e.message : String(e);
      }
    }, 150);
    return () => {
      stale = true;
      clearTimeout(timer);
      app.engine.cancelExport();
    };
  });

  function choose() {
    const p = app.presets.list.find((p) => p.name === preset);
    if (p) Object.assign(s, p.settings);
  }
  function keep() {
    const n = name.trim();
    if (!n || !app.presets.save(n, $state.snapshot(s))) return;
    [preset, name, said] = [n, "", tr`Saved the preset “${n}”.`];
  }
  function finish() {
    if (!made) return;
    app.presets.last = $state.snapshot(s);
    download(made.blob, made.name);
  }
</script>

<Modal label={tr("Export image")} onclose={done}>
  <form method="dialog" onsubmit={finish}>
    <h2>{tr("Export image")}</h2>
    {#if app.presets.list.length}
      <label class="row"><span>{tr("Preset")}</span>
        <select bind:value={preset} onchange={choose}><option value="">{tr("None")}</option>{#each app.presets.list as p (p.name)}<option>{p.name}</option>{/each}</select>
      </label>
    {/if}
    <label class="row"><span>{tr("Format")}</span>
      <select id="export-type" bind:value={s.type}>
        {#each Object.entries(typesOf(app.kind)) as [type, { title }] (type)}<option value={type as FileType} disabled={type === "avif" && !avif}>{title}{type === "avif" && !avif ? tr(" (not in this browser)") : ""}</option>{/each}
      </select>
    </label>
    {#if !whole}
      <label class="row"><span>{tr("What to export")}</span>
        <select id="export-what" bind:value={s.what}>{#each Object.entries(WHAT) as [value, text] (value)}<option {value}>{text}</option>{/each}</select>
      </label>
      <label class="row"><span>{tr("Scale (%)")}</span><input type="number" min="1" max="400" required bind:value={s.scale} /></label>
    {/if}
    {#if what === "layers" || what === "sheet"}
      <label class="row"><span>{tr("Cut off transparent edges")}</span><input type="checkbox" bind:checked={s.trim} /></label>
    {/if}
    {#if what === "sheet"}<label class="row"><span>{tr("Space between (px)")}</span><input type="number" min="0" max="200" required bind:value={s.gap} /></label>{/if}
    {#if whole && losses}<p class="note" id="losses">{losses} {tr("Save the document as well to keep everything.")}</p>{/if}
    {#if doc.bits === 16}
      {#if fine({ ...s, what })}
        <label class="row"><span>{tr("Keep 16 bits per channel")}</span><input type="checkbox" bind:checked={s.deep} /></label>
      {:else if s.type !== "svg"}
        <p class="note">{tr("These files have 8 bits per channel. PNG, TIFF and PSD can keep 16.")}</p>
      {/if}
    {/if}
    {#if s.type === "jpeg" || s.type === "webp" || s.type === "avif"}<label class="row"><span>{tr("Quality")}</span><input type="range" min="1" max="100" bind:value={s.quality} /></label>{/if}
    {#if s.type === "jpeg"}<label class="row"><span>{tr("Fill transparent areas with")}</span><input type="color" bind:value={s.fill} /></label>{/if}
    {#if s.type === "gif"}
      {#if what === "image"}
        <label class="row"><span>{tr("Animation with layers as frames")}</span><input type="checkbox" bind:checked={s.frames} /></label>
        {#if s.frames}
          {#if timed}
            <p class="note">{tr("Layers with a frame time are the frames, from the lowest to the highest. Other visible layers show in all of them.")}</p>
          {:else}
            <label class="row"><span>{tr("Time of each frame (ms)")}</span><input type="number" min="20" max="655350" step="10" required bind:value={s.delay} /></label>
          {/if}
          <label class="row"><span>{tr("Repeat")}</span><input type="checkbox" bind:checked={s.loop} /></label>
        {/if}
        <label class="row"><span>{tr("Mix colors for soft transitions")}</span><input type="checkbox" bind:checked={s.dither} /></label>
      {/if}
      <p class="note">{tr("GIF has 255 colors for each frame. Pixels are either clear or solid.")}</p>
    {/if}
    {#if doc.info !== null}
      {#if informed(s)}
        <label class="row"><span>{tr("Keep photo information")}</span><input type="checkbox" bind:checked={s.info} /></label>
        {#if s.info && doc.info}<label class="row"><span>{tr("Keep the place where it was taken")}</span><input type="checkbox" bind:checked={s.location} /></label>{/if}
      {:else}
        <p class="note">{tr("Photo information, such as the camera, is left out of these files.")}</p>
      {/if}
    {/if}
    <p class="note" role="status" id="export-status">{status}</p>
    <div class="row">
      <input type="text" maxlength="60" placeholder={tr("Name of a preset")} aria-label={tr("Name of a preset")} bind:value={name} onkeydown={(e) => { if (e.key === "Enter") { e.preventDefault(); keep(); } }} />
      <button type="button" disabled={!name.trim()} onclick={keep}>{tr("Save preset")}</button>
      {#if preset}<button type="button" onclick={() => { app.presets.remove(preset); said = tr`Deleted the preset “${preset}”.`; preset = ""; }}>{tr("Delete preset")}</button>{/if}
    </div>
    <p class="note" role="status">{said}</p>
    <div class="buttons">
      <button type="button" onclick={(e) => e.currentTarget.closest("dialog")!.close()}>{tr("Cancel")}</button>
      <button type="submit" class="primary" disabled={!made}>{tr("Save image")}</button>
    </div>
  </form>
</Modal>
