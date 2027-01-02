<script lang="ts">
  import type { Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { measured } from "../aids.ts";
  import { fromHex, toHex } from "../color.ts";
  import type { Point } from "../handles.ts";
  import { STROKES, toolsOf } from "../tools.ts";
  import ActionButton from "./ActionButton.svelte";
  import Slider from "./Slider.svelte";
  import { digits, tr } from "../i18n.ts";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();

  const o = $derived(app.options);
  const t = $derived(app.tool);
  const brush = $derived(!!STROKES[t]);
  const selects = $derived(["rectangle", "ellipse", "lasso", "polygon", "magnetic", "quick", "similar"].includes(t));
  const shape = $derived(["box", "oval", "line", "sided", "star", "arrow", "pen"].includes(t));
  const line = $derived(t === "line" || t === "arrow");
  const copies = $derived(t === "clone" || t === "heal");
  const states = $derived(app.doc?.states ?? []);
  const percent = (v: number) => `${Math.round(v * 100)}%`;
  const span = $derived(app.aids.line ?? ([[0, 0], [0, 0]] as [Point, Point]));
  const size = $derived(measured(...span));
  const COMBINE = [["replace", tr("New selection")], ["add", tr("Add")], ["subtract", tr("Subtract")], ["intersect", tr("Overlap")]] as const;
</script>

<div id="options" role="toolbar" aria-label={tr("Tool options")}>
  <strong>{toolsOf(app).find((x) => x.name === t)!.label}</strong>
  {#if t === "brush" || t === "pencil" || t === "recolor" || (t === "fill" && o.filling === "color") || t === "picker" || t === "text"}
    <label class="swatch"><span>{tr("Color")}</span><input type="color" value={toHex(o.color)} aria-label={tr("Color")} oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} /></label>
  {/if}
  {#if t === "gradient" || shape}
    <label class="swatch"><span>{t === "gradient" ? tr("From") : line ? tr("Color") : tr("Fill")}</span><input type="color" value={toHex(o.color)} aria-label={tr("Main color")} oninput={(e) => (app.options.color = fromHex(e.currentTarget.value))} /></label>
    {#if !line}
      <label class="swatch"><span>{t === "gradient" ? tr("To") : tr("Outline")}</span><input type="color" value={toHex(o.back)} aria-label={tr("Second color")} oninput={(e) => (app.options.back = fromHex(e.currentTarget.value))} /></label>
    {/if}
  {/if}
  {#if t === "transform"}
    <select aria-label={tr("What the handles do")} bind:value={app.options.shaping}><option value="scale">{tr("Scale and rotate")}</option><option value="corners">{tr("Move corners")}</option><option value="mesh">{tr("Bend a mesh")}</option></select>
    <span>{o.shaping === "scale" ? tr("Shift keeps the proportions, and Alt the middle.") : tr("Drag the points. Press Escape during a drag to take it back.")}</span>
  {/if}
  {#if t === "gradient"}
    <select aria-label={tr("Gradient shape")} bind:value={app.options.gradient}><option value="linear">{tr("Straight")}</option><option value="radial">{tr("Round")}</option></select>
    <label class="check"><input type="checkbox" bind:checked={app.options.fade} />{tr("End transparent")}</label>
  {/if}
  {#if shape && !line}
    <label class="check"><input type="checkbox" bind:checked={app.options.filled} />{tr("Filled")}</label>
    <label class="check"><input type="checkbox" bind:checked={app.options.outlined} />{tr("Outlined")}</label>
  {/if}
  {#if line || (shape && o.outlined)}
    <Slider label={tr("Line width")} value={o.outline} min={1} max={100} step={1} show={(v) => `${v} px`} set={(v) => (app.options.outline = v)} />
  {/if}
  {#if t === "box"}
    <Slider label={tr("Corner radius")} value={o.radius} min={0} max={200} step={1} show={(v) => `${v} px`} set={(v) => (app.options.radius = v)} />
  {/if}
  {#if t === "sided" || t === "star"}
    <Slider label={t === "star" ? tr("Tips") : tr("Corners")} value={o.sides} min={3} max={30} step={1} set={(v) => (app.options.sides = v)} />
  {/if}
  {#if t === "pen"}<span>{app.pen.draft.length ? tr("Click the first point to close, or press Enter to leave it open.") : app.pen.layer ? tr("Drag points. Click the line to add one, double-click one to round it.") : app.layer?.shape ? tr("Click to start a path. To move the points of this shape, turn it into a path.") : tr("Click for a corner. Drag for a curve.")}</span>{/if}
  {#if t === "pen" && app.layer?.shape && !app.pen.layer && !app.pen.draft.length}<ActionButton {app} action={action("shape-path")} text={tr("Turn into path")} />{/if}
  {#if t === "text"}
    <Slider label={tr("Size")} value={o.textSize} min={8} max={400} step={1} show={(v) => `${v} px`} set={(v) => (app.options.textSize = v)} />
    <span>{tr("Click where the text starts.")}</span>
  {/if}
  {#if t === "fill"}
    <select aria-label={tr("What to fill with")} bind:value={app.options.filling}><option value="color">{tr("Color")}</option><option value="pattern">{tr("Pattern")}</option><option value="erase">{tr("Nothing (erase)")}</option></select>
  {/if}
  {#if t === "pattern" || (t === "fill" && o.filling === "pattern")}
    {#if app.brushes.patterns.length}
      <select aria-label={tr("Pattern")} value={String(o.pattern)} onchange={(e) => (app.options.pattern = Number(e.currentTarget.value))}>
        <option value="0">{tr("Choose a pattern")}</option>
        {#each app.brushes.patterns as p, i (p.id)}<option value={String(p.id)}>{tr`Pattern ${i + 1}, ${p.width} × ${p.height}`}</option>{/each}
      </select>
    {/if}
    <ActionButton {app} action={action("pattern-make")} text={tr("Make a pattern")} />
  {/if}
  {#if t === "history" && app.doc}
    <select aria-label={tr("State to bring back")} value={String((states.find((s) => s.id === o.past) ?? states[0])!.id)} onchange={(e) => (app.options.past = Number(e.currentTarget.value))}>
      {#each states as s, i (s.id)}<option value={String(s.id)}>{`${i + 1}. ${s.label}`}</option>{/each}
    </select>
  {/if}
  {#if t === "wipe"}<span>{tr("Erases the color that you start on.")}</span>{/if}
  {#if copies}<span>{app.source ? tr("Alt+click sets a new source.") : tr("Alt+click where to copy from.")}</span>{/if}
  {#if app.target === "selection" && (brush || t === "fill")}<span>{tr("Painting selects, and the eraser takes away.")}</span><ActionButton {app} action={action("select-paint")} text={tr("Finish")} />{/if}
  {#if t === "polygon" || t === "magnetic"}<span>{tr("Click to add points. Click the first one or press Enter to close, Backspace to go back.")}</span>{/if}
  {#if brush || t === "quick"}
    <!-- The scale is exponential, so that small sizes are easy to reach. -->
    <Slider label={tr("Size")} value={Math.log2(o.size)} min={0} max={10} step={0.05} show={(v) => `${Math.round(2 ** v)} px`} set={(v) => (app.options.size = Math.round(2 ** v))} />
    {#if t !== "pencil" && t !== "quick"}<Slider label={tr("Hardness")} value={o.hardness} min={0} max={1} step={0.01} show={percent} set={(v) => (app.options.hardness = v)} />{/if}
  {/if}
  {#if brush || t === "fill" || t === "gradient"}
    <Slider label={brush && t !== "brush" && t !== "pencil" && t !== "eraser" && t !== "history" && t !== "pattern" && !copies ? tr("Strength") : tr("Opacity")} value={o.opacity} min={0.01} max={1} step={0.01} show={percent} set={(v) => (app.options.opacity = v)} />
  {/if}
  {#if brush}
    <label class="check"><input type="checkbox" bind:checked={app.options.pressureSize} />{tr("Pen changes size")}</label>
    <label class="check"><input type="checkbox" bind:checked={app.options.pressureOpacity} />{tr("Pen changes opacity")}</label>
  {/if}
  {#if t === "fill" || t === "similar" || t === "wipe" || t === "quick"}
    <Slider label={tr("Tolerance")} value={o.tolerance} min={0} max={255} step={1} set={(v) => (app.options.tolerance = v)} />
  {/if}
  {#if t === "fill" || t === "similar"}
    <label class="check"><input type="checkbox" bind:checked={app.options.contiguous} />{tr("Connected only")}</label>
  {/if}
  {#if selects}
    <select aria-label={tr("How to combine selections")} bind:value={app.options.combine}>
      {#each COMBINE as [value, text] (value)}<option {value}>{text}</option>{/each}
    </select>
    {#if app.doc?.selection}
      <ActionButton {app} action={action("select-invert")} text={tr("Invert")} />
      <ActionButton {app} action={action("select-feather")} text={tr("Feather")} />
      <ActionButton {app} action={action("select-none")} text={tr("Clear")} />
    {/if}
  {/if}
  {#if t === "hand"}<span>{tr("Drag to move the view. Turn the wheel to zoom.")}</span>{/if}
  {#if t === "turn"}
    <Slider label={tr("Angle")} value={app.view.angle ?? 0} min={-180} max={180} step={1} show={(v) => `${v}°`} set={(v) => app.turn(v)} />
    <ActionButton {app} action={action("view-turn-back")} text={tr("Set to 0°")} />
    <span>{tr("Drag to turn the view. With Shift, it turns in steps of 15°.")}</span>
  {/if}
  {#if t === "measure"}
    {#each [[tr("From X"), 0, 0], [tr("From Y"), 0, 1], [tr("To X"), 1, 0], [tr("To Y"), 1, 1]] as [label, end, i] (label)}
      <label>{label}<input type="number" step="1" value={span[end as 0 | 1][i as 0 | 1]} onchange={(e) => {
        if (e.currentTarget.checkValidity()) app.aids.line = span.with(end as number, span[end as 0 | 1].with(i as number, Number(e.currentTarget.value)) as Point) as [Point, Point];
      }} /></label>
    {/each}
    <output>{#if app.aids.line}{tr`Distance ${digits(size.distance, 1)} px, angle ${digits(size.angle, 1)}°, ${size.width} × ${size.height} px`}{:else}{tr("Drag from one point to another.")}{/if}</output>
  {/if}
  {#if t === "slice"}
    <span>{tr("Drag to draw a slice, or drag one to move it. With Shift, a new one starts on top of another.")}</span>
    <ActionButton {app} action={action("slice-change")} text={tr("Change or remove")} />
    <ActionButton {app} action={action("export")} text={tr("Export")} />
  {/if}
  {#if t === "crop"}
    {#if app.crop && app.doc}
      <label>X<input type="number" step="1" min="0" max={app.doc.width - 1} value={app.crop.x} onchange={(e) => e.currentTarget.checkValidity() && app.crop && app.setCrop({ ...app.crop, x: Number(e.currentTarget.value) })} /></label>
      <label>Y<input type="number" step="1" min="0" max={app.doc.height - 1} value={app.crop.y} onchange={(e) => e.currentTarget.checkValidity() && app.crop && app.setCrop({ ...app.crop, y: Number(e.currentTarget.value) })} /></label>
      <label>{tr("Width")}<input type="number" step="1" min="1" max={app.doc.width - app.crop.x} value={app.crop.width} onchange={(e) => e.currentTarget.checkValidity() && app.crop && app.setCrop({ ...app.crop, width: Number(e.currentTarget.value) })} /></label>
      <label>{tr("Height")}<input type="number" step="1" min="1" max={app.doc.height - app.crop.y} value={app.crop.height} onchange={(e) => e.currentTarget.checkValidity() && app.crop && app.setCrop({ ...app.crop, height: Number(e.currentTarget.value) })} /></label>
      <button type="button" class="primary" onclick={() => app.applyCrop()}>{tr("Crop")}</button>
      <button type="button" onclick={() => (app.crop = null)}>{tr("Cancel")}</button>
      <span>{tr("Press Enter to crop, or Escape to cancel.")}</span>
    {:else}
      <span>{tr("Drag over the area to keep.")}</span>
    {/if}
  {/if}
  {#if t === "move"}
    <ActionButton {app} action={action("transform")} text={tr("Scale and rotate")} />
    <ActionButton {app} action={action("flip-h")} text={tr("Flip left to right")} />
    <ActionButton {app} action={action("flip-v")} text={tr("Flip top to bottom")} />
  {/if}
</div>
