<script lang="ts">
  import { documentName, download } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { encode, flatten } from "../images.ts";
  import Modal from "./Modal.svelte";
  let { app, done }: { app: App; done: () => void } = $props();

  let format: "png" | "jpeg" | "webp" = $state("png");
  let scale = $state(100);
  let quality = $state(90);
  let fill = $state("#ffffff");
  let blob: Blob | null = $state.raw(null);
  let status = $state("");

  // The file is made before saving, so that its real size can be shown.
  $effect(() => {
    const [type, s, q, color] = [format, scale / 100, quality / 100, fill];
    const doc = app.doc!;
    let stale = false;
    blob = null;
    status = "Preparing the image…";
    const timer = setTimeout(async () => {
      try {
        const w = Math.max(1, Math.round(doc.width * s));
        const h = Math.max(1, Math.round(doc.height * s));
        let out: Blob;
        if (type === "png") out = new Blob([app.engine.exportPng(s)], { type: "image/png" });
        else {
          const px = app.engine.exportRgba(s);
          if (type === "jpeg") flatten(px, [1, 3, 5].map((i) => parseInt(color.slice(i, i + 2), 16)) as [number, number, number]);
          out = await encode(px, w, h, `image/${type}`, q);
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
    };
  });
</script>

<Modal label="Export image" onclose={done}>
  <form method="dialog" onsubmit={() => blob && download(blob, `${documentName(app)}.${format === "jpeg" ? "jpg" : format}`)}>
    <h2>Export image</h2>
    <label class="row"><span>Format</span>
      <select bind:value={format}><option value="png">PNG</option><option value="jpeg">JPEG</option><option value="webp">WebP</option></select>
    </label>
    <label class="row"><span>Scale (%)</span><input type="number" min="1" max="400" required bind:value={scale} /></label>
    {#if format !== "png"}<label class="row"><span>Quality</span><input type="range" min="1" max="100" bind:value={quality} /></label>{/if}
    {#if format === "jpeg"}<label class="row"><span>Fill transparent areas with</span><input type="color" bind:value={fill} /></label>{/if}
    <p class="note" role="status">{status}</p>
    <div class="buttons">
      <button type="button" onclick={(e) => e.currentTarget.closest("dialog")!.close()}>Cancel</button>
      <button type="submit" class="primary" disabled={!blob}>Save image</button>
    </div>
  </form>
</Modal>
