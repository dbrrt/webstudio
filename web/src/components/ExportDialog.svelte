<script lang="ts">
  import { documentName, download } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { fromHex } from "../color.ts";
  import { encode } from "../images.ts";
  import Modal from "./Modal.svelte";
  let { app, done }: { app: App; done: () => void } = $props();

  let format: "png" | "jpeg" | "webp" | "psd" = $state("png");
  let scale = $state(100);
  let quality = $state(90);
  let fill = $state("#ffffff");
  let blob: Blob | null = $state.raw(null);
  let status = $state("");

  /** What another program will not find in a PSD file. */
  const losses = $derived.by(() => {
    const all = app.doc!.layers;
    return [
      all.some((l) => l.text || l.shape) && "Text and shapes become pixels.",
      all.some((l) => l.style) && "Layer styles become pixels, with shadows, glows and outlines in a layer of their own.",
      all.some((l) => l.adjustment) && "Adjustment layers are left out, so the layers look different. Only the flattened image in the file shows the adjustments.",
    ].filter(Boolean).join(" ");
  });

  // The file is made before saving, so that its real size can be shown.
  $effect(() => {
    const [type, s, q, color] = [format, format === "psd" ? 1 : scale / 100, quality / 100, fill];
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
        let out: Blob;
        if (type === "png") out = new Blob([await app.engine.job("png", { scale: s, progress })], { type: "image/png" });
        else if (type === "psd") out = new Blob([await app.engine.job("psd", { progress })], { type: "image/vnd.adobe.photoshop" });
        else {
          const px = await app.engine.job("rgba", { scale: s, progress, ...(type === "jpeg" ? { fill: fromHex(color) } : {}) });
          if (stale) return;
          out = await encode(new Uint8ClampedArray(px.buffer), w, h, `image/${type}`, q);
        }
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
      <select bind:value={format}><option value="png">PNG</option><option value="jpeg">JPEG</option><option value="webp">WebP</option><option value="psd">PSD (with layers)</option></select>
    </label>
    {#if format !== "psd"}<label class="row"><span>Scale (%)</span><input type="number" min="1" max="400" required bind:value={scale} /></label>{/if}
    {#if format === "psd" && losses}<p class="note" id="losses">{losses} Save the document as well to keep everything.</p>{/if}
    {#if format === "jpeg" || format === "webp"}<label class="row"><span>Quality</span><input type="range" min="1" max="100" bind:value={quality} /></label>{/if}
    {#if format === "jpeg"}<label class="row"><span>Fill transparent areas with</span><input type="color" bind:value={fill} /></label>{/if}
    <p class="note" role="status">{status}</p>
    <div class="buttons">
      <button type="button" onclick={(e) => e.currentTarget.closest("dialog")!.close()}>Cancel</button>
      <button type="submit" class="primary" disabled={!blob}>Save image</button>
    </div>
  </form>
</Modal>
