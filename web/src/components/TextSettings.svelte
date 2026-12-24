<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { Text } from "../engine.ts";
  import Slider, { gesture } from "./Slider.svelte";
  let { app, id, text }: { app: App; id: number; text: Text } = $props();

  let area: HTMLTextAreaElement;
  let key = gesture();
  const set = (change: Partial<Text>, coalesce = "") => app.run("layer.set_text", { id, text: { ...text, ...change } }, coalesce);
  // The font of an opened document may be missing here, and still has to be shown.
  const fonts = $derived([...new Set([...app.fonts, text.font])].sort());

  $effect(() => {
    if (app.editText === handled) return;
    handled = app.editText;
    area.focus();
    area.select();
  });
</script>

<script module lang="ts">
  /** The last request for the focus that was met. */
  let handled = 0;
</script>

<textarea aria-label="Text" value={text.text} bind:this={area} oninput={(e) => set({ text: e.currentTarget.value }, key)} onblur={() => (key = gesture())}></textarea>
<label class="row"><span>Font</span>
  <select aria-label="Font" value={text.font} onchange={(e) => set({ font: e.currentTarget.value })}>
    {#each fonts as f (f)}<option value={f} disabled={!app.fonts.includes(f)}>{f}{app.fonts.includes(f) ? "" : " (missing)"}</option>{/each}
  </select>
</label>
<label class="row"><span>Alignment</span>
  <select aria-label="Alignment" value={text.alignment} onchange={(e) => set({ alignment: e.currentTarget.value as Text["alignment"] })}>
    <option value="left">Left</option><option value="center">Center</option><option value="right">Right</option>
  </select>
</label>
<Slider label="Text size" value={Math.min(400, text.size)} min={4} max={400} step={1} show={() => `${Math.round(text.size)}`} set={(size, k) => set({ size }, k)} />
<Slider label="Line height" value={text.line_height} min={0.5} max={3} step={0.05} set={(line_height, k) => set({ line_height }, k)} />
<Slider label="Letter spacing" value={text.spacing} min={-20} max={100} step={0.5} set={(spacing, k) => set({ spacing }, k)} />
<label class="row"><span>Text color</span><input type="color" value={toHex(text.color as Color)} oninput={(e) => set({ color: fromHex(e.currentTarget.value) }, `text-color-${id}`)} /></label>
