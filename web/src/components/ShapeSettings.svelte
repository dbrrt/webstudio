<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHex, toHex, type Color } from "../color.ts";
  import type { PathNode, Shape } from "../engine.ts";
  import type { Point } from "../handles.ts";
  import { curved } from "../path.ts";
  import Slider from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app, id, shape }: { app: App; id: number; shape: Required<Shape> } = $props();

  /** What the controls show while the engine still draws an earlier value. */
  let draft: Partial<Shape> = $state.raw({});
  let latest = 0;
  const now = $derived({ ...shape, ...draft });
  async function set(change: Partial<Shape>, key = "") {
    draft = { ...draft, ...change };
    const mine = ++latest;
    await app.follow("layer.set_shape", { id, shape: { ...shape, ...draft } }, key);
    if (mine === latest) draft = {};
  }
  const line = $derived(shape.kind === "line" || shape.kind === "arrow");
  const path = $derived(shape.kind === "path");
  const open = $derived(shape.kind === "line" || (path && now.outlines.some((o) => !o.closed)));
  const dashed = $derived(now.dash[0] > 0 && now.dash[1] > 0);
  const percent = (v: number) => `${Math.round(v * 100)}%`;
  function size(field: "width" | "height", e: Event & { currentTarget: HTMLInputElement }) {
    const v = e.currentTarget.valueAsNumber;
    const other = shape[field === "width" ? "height" : "width"];
    if (!e.currentTarget.checkValidity() || Number.isNaN(v) || (line && !v && !other)) e.currentTarget.value = String(shape[field]);
    else void set({ [field]: v });
  }

  const { pen } = $derived(app);
  const spots = $derived(path ? shape.outlines.flatMap((o, outline) => o.nodes.map((_, node) => ({ outline, node }))) : []);
  const spot = $derived(pen.node && pen.spot ? pen.spot : null);
  const place = $derived(pen.node ? pen.place([pen.node[0], pen.node[1]]).map((v) => Number(v.toFixed(2))) as Point : null);
  function move(axis: 0 | 1, e: Event & { currentTarget: HTMLInputElement }) {
    const v = e.currentTarget.valueAsNumber;
    if (!e.currentTarget.checkValidity() || Number.isNaN(v)) return void (e.currentTarget.value = String(place![axis]));
    const n = pen.node!;
    const [x, y] = pen.back(place!.with(axis, v) as Point);
    void pen.change(spot!, [x, y, n[2], n[3], n[4], n[5]] as PathNode);
  }
</script>

{#if path}
  <label class="row"><span>{tr("Point")}</span>
    <select aria-label={tr("Point of the path")} value={spot ? `${spot.outline} ${spot.node}` : ""} onchange={(e) => { const [outline, node] = e.currentTarget.value.split(" ").map(Number); pen.spot = e.currentTarget.value ? { outline: outline!, node: node! } : null; }}>
      <option value="">{tr("None")}</option>
      {#each spots as s (`${s.outline} ${s.node}`)}<option value={`${s.outline} ${s.node}`}>{shape.outlines.length > 1 ? tr`Outline ${s.outline + 1}, point ${s.node + 1}` : tr`Point ${s.node + 1}`}</option>{/each}
    </select>
  </label>
  {#if spot && place}
    {#each [tr("From the left (px)"), tr("From the top (px)")] as label, axis (label)}
      <label class="row"><span>{label}</span><input type="number" min="-16384" max="16384" step="any" value={place[axis]} onchange={(e) => move(axis as 0 | 1, e)} /></label>
    {/each}
    <div class="row">
      <label class="check"><input type="checkbox" checked={curved(pen.node!)} onchange={() => pen.toggle(spot)} />{tr("Round")}</label>
      <button type="button" onclick={() => pen.remove()}>{tr("Remove point")}</button>
    </div>
  {/if}
{:else}
  {#each [["width", tr("Width (px)")], ["height", tr("Height (px)")]] as const as [field, label] (field)}
    <label class="row"><span>{label}</span><input type="number" min={line ? -16384 : 1} max="16384" step="any" value={shape[field]} onchange={(e) => size(field, e)} /></label>
  {/each}
{/if}
{#if shape.kind === "rectangle"}
  <Slider label={tr("Corner radius")} value={now.radius} min={0} max={200} step={1} set={(radius, key) => set({ radius }, key)} />
{:else if shape.kind === "polygon" || shape.kind === "star"}
  <Slider label={shape.kind === "star" ? tr("Tips") : tr("Corners")} value={now.sides} min={3} max={Math.max(30, shape.sides)} step={1} set={(sides, key) => set({ sides }, key)} />
  {#if shape.kind === "star"}<Slider label={tr("Depth of the tips")} value={1 - now.inner} min={0} max={0.95} step={0.01} show={percent} set={(v, key) => set({ inner: 1 - v }, key)} />{/if}
{:else if shape.kind === "arrow"}
  <Slider label={tr("Size of the head")} value={now.head} min={1} max={12} step={0.1} set={(head, key) => set({ head }, key)} />
{/if}
{#each line ? [["stroke", tr("Color")]] as const : [["fill", tr("Fill")], ["stroke", tr("Outline")]] as const as [part, label] (part)}
  <div class="row">
    {#if line}<span>{label}</span>{:else}
      <label class="check"><input type="checkbox" checked={!!now[part]} onchange={(e) => set({ [part]: e.currentTarget.checked ? app.options[part === "fill" ? "color" : "back"] : null })} />{label}</label>
    {/if}
    {#if now[part]}
      <input type="color" aria-label={tr`${label} color`} value={toHex(now[part] as Color)} oninput={(e) => set({ [part]: fromHex(e.currentTarget.value) }, `shape-${part}-${id}`)} />
    {/if}
  </div>
{/each}
{#if now.fill && !line}
  <div class="row">
    <label class="check"><input type="checkbox" checked={!!now.fade} onchange={(e) => set({ fade: e.currentTarget.checked ? { end: [...app.options.back], opacity: 1, end_opacity: 1, angle: 90, radial: false } : null })} />{tr("Fill with a gradient")}</label>
    {#if now.fade}<input type="color" aria-label={tr("Last color of the gradient")} value={toHex(now.fade.end as Color)} oninput={(e) => set({ fade: { ...now.fade!, end: fromHex(e.currentTarget.value) } }, `shape-fade-${id}`)} />{/if}
  </div>
  {#if now.fade}
    {@render fading(now.fade)}
  {/if}
{/if}
{#if now.stroke}
  <Slider label={tr("Line width")} value={now.stroke_width} min={1} max={100} step={1} set={(stroke_width, key) => set({ stroke_width }, key)} />
  {#if shape.kind !== "arrow"}
    {#if !open}
      <label class="row"><span>{tr("Line position")}</span><select value={now.position} onchange={(e) => set({ position: e.currentTarget.value as Shape["position"] })}><option value="inside">{tr("Inside")}</option><option value="center">{tr("Centered")}</option><option value="outside">{tr("Outside")}</option></select></label>
    {/if}
    <label class="check"><input type="checkbox" checked={dashed} onchange={(e) => set({ dash: e.currentTarget.checked ? [now.stroke_width * 3, now.stroke_width * 2] : [0, 0] })} />{tr("Dashes")}</label>
    {#if dashed}
      <Slider label={tr("Dash length")} value={now.dash[0]} min={1} max={Math.max(200, shape.dash[0])} step={1} set={(v, key) => set({ dash: [v, now.dash[1]] }, key)} />
      <Slider label={tr("Gap length")} value={now.dash[1]} min={1} max={Math.max(200, shape.dash[1])} step={1} set={(v, key) => set({ dash: [now.dash[0], v] }, key)} />
    {/if}
    {#if open || dashed}
      <label class="row"><span>{tr("Line ends")}</span><select value={now.cap} onchange={(e) => set({ cap: e.currentTarget.value as Shape["cap"] })}><option value="butt">{tr("Flat")}</option><option value="round">{tr("Round")}</option><option value="square">{tr("Square")}</option></select></label>
    {/if}
    {#if shape.kind !== "line" && shape.kind !== "ellipse"}
      <label class="row"><span>{tr("Line corners")}</span><select value={now.join} onchange={(e) => set({ join: e.currentTarget.value as Shape["join"] })}><option value="miter">{tr("Pointed")}</option><option value="round">{tr("Round")}</option><option value="bevel">{tr("Cut off")}</option></select></label>
    {/if}
  {/if}
{/if}
{#snippet fading(fade: NonNullable<Shape["fade"]>)}
  <Slider label={tr("First opacity")} value={fade.opacity} min={0} max={1} step={0.01} show={percent} set={(opacity, key) => set({ fade: { ...fade, opacity } }, key)} />
  <Slider label={tr("Last opacity")} value={fade.end_opacity} min={0} max={1} step={0.01} show={percent} set={(end_opacity, key) => set({ fade: { ...fade, end_opacity } }, key)} />
  {#if !fade.radial}<Slider label={tr("Direction (°)")} value={fade.angle} min={-180} max={180} step={1} set={(angle, key) => set({ fade: { ...fade, angle } }, key)} />{/if}
  <label class="check"><input type="checkbox" checked={fade.radial} onchange={(e) => set({ fade: { ...fade, radial: e.currentTarget.checked } })} />{tr("From the middle outward")}</label>
{/snippet}
