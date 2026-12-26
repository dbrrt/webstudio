<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { Text } from "../engine.ts";
  import { characters, lookOf, restyle, retype, type Look } from "../text.ts";
  import Slider, { gesture } from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app, id, text }: { app: App; id: number; text: Text } = $props();

  let area: HTMLTextAreaElement | null = null;
  let key = gesture();
  /** The letters selected in the field, from one to another. */
  let marked = $state.raw<[number, number]>([0, 0]);
  /** The browser can tell about a selection after the field has gone. */
  const mark = () => { if (area) marked = [characters(area.value, area.selectionStart), characters(area.value, area.selectionEnd)]; };
  const count = $derived(characters(text.text));
  const some = $derived(marked[1] > marked[0] && marked[1] - marked[0] < count && marked[1] <= count);
  const look = $derived(some ? lookOf(text, ...marked) : lookOf(text, 0, count));
  const send = (next: Text, coalesce = "") => app.run("layer.set_text", { id, text: next }, coalesce);
  const set = (change: Partial<Text>, coalesce = "") => send({ ...text, ...change }, coalesce);
  const style = (change: Partial<Look>, coalesce = "") => send(some ? restyle(text, ...marked, change) : restyle(text, 0, count, change), coalesce);
  // The font of an opened document may be missing here, and still has to be shown.
  const fonts = $derived([...new Set([...app.fonts, text.font, ...text.styles.flatMap((s) => s.font ?? [])])].sort());

  $effect(() => {
    if (app.editText === handled) return;
    handled = app.editText;
    area?.focus();
    area?.select();
  });
  function number(field: "width" | "indent" | "before" | "after", e: Event & { currentTarget: HTMLInputElement }) {
    const v = e.currentTarget.value === "" ? 0 : e.currentTarget.valueAsNumber;
    if (!e.currentTarget.checkValidity() || Number.isNaN(v)) e.currentTarget.value = String(text[field] || "");
    else set({ [field]: v });
  }
</script>

<script module lang="ts">
  /** The last request for the focus that was met. */
  let handled = 0;
</script>

<textarea aria-label={tr("Text")} value={text.text} bind:this={area} onselect={mark} onkeyup={mark} onpointerup={mark}
  oninput={(e) => { send(retype(text, e.currentTarget.value), key); mark(); }} onblur={() => (key = gesture())}></textarea>
<p class="note">{some ? tr("Font, size and color change the selected letters.") : tr("Select letters above to change only their font, size or color.")}</p>
<label class="row"><span>{tr("Font")}</span>
  <select aria-label={tr("Font")} value={look.font ?? ""} onchange={(e) => style({ font: e.currentTarget.value })}>
    {#if look.font === null}<option value="" disabled>{tr("Several")}</option>{/if}
    {#each fonts as f (f)}<option value={f} disabled={!app.fonts.includes(f)}>{f}{app.fonts.includes(f) ? "" : tr(" (missing)")}</option>{/each}
  </select>
</label>
<Slider label={tr("Text size")} value={Math.min(400, look.size ?? text.size)} min={4} max={400} step={1} show={() => (look.size === null ? tr("Several") : `${Math.round(look.size)}`)} set={(size, k) => style({ size }, k)} />
<label class="row"><span>{tr("Text color")}</span><input type="color" value={toHex((look.color ?? text.color) as Color)} oninput={(e) => style({ color: fromHex(e.currentTarget.value) }, `text-color-${id}`)} /></label>
<label class="row"><span>{tr("Alignment")}</span>
  <select aria-label={tr("Alignment")} value={text.alignment} onchange={(e) => set({ alignment: e.currentTarget.value as Text["alignment"] })}>
    <option value="left">{tr("Left")}</option><option value="center">{tr("Center")}</option><option value="right">{tr("Right")}</option><option value="justify">{tr("Both edges")}</option>
  </select>
</label>
<Slider label={tr("Letter spacing")} value={text.spacing} min={-20} max={100} step={0.5} set={(spacing, k) => set({ spacing }, k)} />
<label class="check"><input type="checkbox" checked={text.kerning} onchange={(e) => set({ kerning: e.currentTarget.checked })} />{tr("Adjust pairs of letters")}</label>
<label class="check"><input type="checkbox" checked={text.ligatures} onchange={(e) => set({ ligatures: e.currentTarget.checked })} />{tr("Join letters such as fi")}</label>
{#if text.path.length}
  <Slider label={tr("Move along the path")} value={text.start} min={-1000} max={1000} step={1} set={(start, k) => set({ start }, k)} />
  <label class="check"><input type="checkbox" checked={text.flip} onchange={(e) => set({ flip: e.currentTarget.checked })} />{tr("On the other side")}</label>
  <button type="button" onclick={() => set({ path: [], start: 0, flip: false })}>{tr("Take text off the path")}</button>
{:else}
  <Slider label={tr("Line height")} value={text.line_height} min={0.5} max={3} step={0.05} set={(line_height, k) => set({ line_height }, k)} />
  {#each [["width", tr("Box width (px)"), 1, 16384], ["indent", tr("First line indent (px)"), -4000, 4000], ["before", tr("Space above paragraphs (px)"), 0, 4000], ["after", tr("Space below paragraphs (px)"), 0, 4000]] as const as [field, label, min, max] (field)}
    <label class="row"><span>{label}</span><input type="number" {min} {max} step="any" placeholder={field === "width" ? tr("None") : "0"} value={text[field] || ""} onchange={(e) => number(field, e)} /></label>
  {/each}
{/if}
