<script lang="ts">
  import { documentName, download } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex } from "../color.ts";
  import { encodeDocument } from "../images.ts";
  import Modal from "./Modal.svelte";
  let { app, done }: { app: App; done: () => void } = $props();

  let format = $state<"png" | "jpeg" | "webp" | "psd" | "svg">("png");
  let scale = $state(100);
  let quality = $state(90);
  let fill = $state("#ffffff");
  let blob: Blob | null = $state.raw(null);
  let status = $state("");

  /** These keep the size of the document. */
  const layered = $derived(format === "psd" || format === "svg");
  /** What another program will not find in the file. */
  const losses = $derived.by(() => {
    const all = app.doc!.layers;
    if (format === "svg") return [
      all.some((l) => l.kind === "pixel" && (l.filters.length || (!l.text && !l.shape && !l.cover))) && "Layers with pixels or filters become pictures inside the file, which this editor leaves out when it opens SVG files.",
      all.some((l) => l.text) && "Text becomes shapes.",
      all.some((l) => l.adjustment) && "Adjustment layers are left out.",
      all.some((l) => l.style) && "Layer styles are left out.",
      all.some((l) => l.clip || (l.mask && (l.kind === "group" || l.shape || l.text || l.cover))) && "Clipping and masks of shapes and groups are left out.",
    ].filter(Boolean).join(" ");
    return [
      all.some((l) => l.text || l.shape || l.cover) && "Text, shapes and fills become pixels.",
      all.some((l) => l.flat) && "Groups with a style become one layer.",
      all.some((l) => l.style) && "Layer styles become pixels, with shadows, glows and outlines in a layer of their own.",
      all.some((l) => l.adjustment) && "Adjustment layers are left out, so the layers look different. Only the flattened image in the file shows the adjustments.",
    ].filter(Boolean).join(" ");
  });

  // The file is made before saving, so that its real size can be shown.
  $effect(() => {
    const [type, s, q, color] = [format, layered ? 1 : scale / 100, quality / 100, fill];
    const doc = app.doc!;
    let stale = false;
    blob = null;
    status = "Preparing the image…";
    const timer = setTimeout(async () => {
      try {
        const w = Math.max(1, Math.round(doc.width * s));
        const h = Math.max(1, Math.round(doc.height * s));
        const progress = (part: number) => {
          if (!stale) status = `Preparing the image, ${Math.round(part * 100)}%`;
        };
        const out = type === "psd"
          ? new Blob([await app.engine.job("psd", { progress })], { type: "image/vnd.adobe.photoshop" })
          : type === "svg" ? new Blob([await app.engine.job("svg", { progress })], { type: "image/svg+xml" })
          : await encodeDocument(app.engine, doc, type, { scale: s, quality: q, fill: fromHex(color), progress });
        if (stale) return;
        blob = out;
        const kb = out.size / 1024;
        status = `${w} × ${h} px, ${kb < 1024 ? `${kb.toFixed(1)} KB` : `${(kb / 1024).toFixed(2)} MB`}`;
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
</script>

<Modal label="Export image" onclose={done}>
  <form method="dialog" onsubmit={() => blob && download(blob, `${documentName(app)}.${format === "jpeg" ? "jpg" : format}`)}>
    <h2>Export image</h2>
    <label class="row"><span>Format</span>
      <select bind:value={format}><option value="png">PNG</option><option value="jpeg">JPEG</option><option value="webp">WebP</option><option value="psd">PSD (with layers)</option><option value="svg">SVG (sharp shapes)</option></select>
    </label>
    {#if !layered}<label class="row"><span>Scale (%)</span><input type="number" min="1" max="400" required bind:value={scale} /></label>{/if}
    {#if layered && losses}<p class="note" id="losses">{losses} Save the document as well to keep everything.</p>{/if}
    {#if format === "jpeg" || format === "webp"}<label class="row"><span>Quality</span><input type="range" min="1" max="100" bind:value={quality} /></label>{/if}
    {#if format === "jpeg"}<label class="row"><span>Fill transparent areas with</span><input type="color" bind:value={fill} /></label>{/if}
    <p class="note" role="status">{status}</p>
    <div class="buttons">
      <button type="button" onclick={(e) => e.currentTarget.closest("dialog")!.close()}>Cancel</button>
      <button type="submit" class="primary" disabled={!blob}>Save image</button>
    </div>
  </form>
</Modal>
