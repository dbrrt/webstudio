<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import { fromHsl, fromHsv, readHex, toHex, toHsl, toHsv, type Color, type Triple } from "../color.ts";
  import Slider from "./Slider.svelte";
  import { tr } from "../i18n.ts";
  let { app }: { app: App } = $props();

  const color = $derived(app.options.color);
  /**
   * What was chosen last, by hue. Grays have no hue and black no saturation, so without this the
   * controls would jump while a person moves them.
   */
  let held: { color: string; hsl: Triple; hsv: Triple } = $state.raw({ color: "", hsl: [0, 0, 0], hsv: [0, 0, 0] });
  const now = $derived.by(() => {
    const hex = toHex(color);
    if (held.color === hex) return held;
    const [hsl, hsv] = [toHsl(color), toHsv(color)];
    if (!hsl[1]) hsl[0] = hsv[0] = held.hsl[0];
    return { color: hex, hsl, hsv };
  });

  function set(next: Color, chosen: { hsl?: Triple; hsv?: Triple }) {
    const [hsl, hsv] = [chosen.hsl ?? toHsl(next), chosen.hsv ?? toHsv(next)];
    const h = (chosen.hsl ?? chosen.hsv!)[0];
    held = { color: toHex(next), hsl: [h, hsl[1], hsl[2]], hsv: [h, hsv[1], hsv[2]] };
    app.options.color = next;
  }
  const setHsl = (i: number, v: number) => {
    const hsl = now.hsl.with(i, v) as Triple;
    set(fromHsl(hsl), { hsl });
  };
  const setHsv = (hsv: Triple) => set(fromHsv(hsv), { hsv });

  const RING = 13;
  const R = 70;
  /** Half of a side of the square, which touches the ring with its corners. */
  const HALF = Math.floor((R - RING - 2) / Math.SQRT2);
  let grip: "ring" | "square" | null = null;
  function spot(e: PointerEvent & { currentTarget: HTMLElement }): [number, number] {
    const r = e.currentTarget.getBoundingClientRect();
    return [e.clientX - r.x - R, e.clientY - r.y - R];
  }
  function move(e: PointerEvent & { currentTarget: HTMLElement }) {
    const [x, y] = spot(e);
    // Red is at the top, and hues follow clockwise.
    if (grip === "ring") setHsv([((Math.atan2(x, -y) * 180) / Math.PI + 360) % 360, now.hsv[1], now.hsv[2]]);
    else if (grip === "square") {
      const part = (v: number) => Math.max(0, Math.min(1, (v + HALF) / (2 * HALF)));
      setHsv([now.hsv[0], part(x), 1 - part(y)]);
    }
  }
  function down(e: PointerEvent & { currentTarget: HTMLElement }) {
    if (e.button !== 0) return;
    const [x, y] = spot(e);
    const far = Math.hypot(x, y);
    grip = far > R - RING - 1 && far <= R + 2 ? "ring" : Math.abs(x) <= HALF && Math.abs(y) <= HALF ? "square" : null;
    if (!grip) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    move(e);
  }
  const angle = $derived((now.hsv[0] * Math.PI) / 180);
  const percent = (v: number) => Math.round(v * 100);
</script>

<div class="properties">
  <div class="row">
    <select aria-label={tr("How to choose colors")} value={app.colorBy} onchange={(e) => app.setColorBy(e.currentTarget.value)}>
      <option value="rgb">{tr("Red, green, blue")}</option><option value="hsl">{tr("Hue, saturation, lightness")}</option><option value="wheel">{tr("Wheel")}</option>
    </select>
    <input class="hex" type="text" aria-label={tr("Color as hex")} spellcheck="false" autocomplete="off" value={toHex(color)} onchange={(e) => {
      const next = readHex(e.currentTarget.value);
      if (next) app.options.color = next;
      else app.notice(tr("Write a color like #26c or #2266cc."), "error");
      e.currentTarget.value = toHex(app.options.color);
    }} />
  </div>
  {#if app.colorBy === "rgb"}
    {#each [tr("Red"), tr("Green"), tr("Blue")] as label, i (label)}
      <Slider {label} entry value={color[i]!} min={0} max={255} step={1} set={(v) => (app.options.color = color.with(i, v) as Color)} />
    {/each}
  {:else if app.colorBy === "hsl"}
    <Slider label={tr("Hue")} entry value={Math.round(now.hsl[0])} min={0} max={360} step={1} show={(v) => `${v}°`} set={(v) => setHsl(0, v)} />
    <Slider label={tr("Saturation")} entry value={percent(now.hsl[1])} min={0} max={100} step={1} show={(v) => `${v}%`} set={(v) => setHsl(1, v / 100)} />
    <Slider label={tr("Lightness")} entry value={percent(now.hsl[2])} min={0} max={100} step={1} show={(v) => `${v}%`} set={(v) => setHsl(2, v / 100)} />
  {:else}
    <!-- The sliders for hue, saturation and lightness do the same by keyboard. -->
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div class="wheel" aria-hidden="true" onpointerdown={down} onpointermove={move} onpointerup={() => (grip = null)} onpointercancel={() => (grip = null)}>
      <div class="ring" style:padding="{RING}px"></div>
      <div class="square" style:inset="{R - HALF}px" style:background-color={toHex(fromHsv([now.hsv[0], 1, 1]))}></div>
      <i style:left="{R + Math.sin(angle) * (R - RING / 2)}px" style:top="{R - Math.cos(angle) * (R - RING / 2)}px"></i>
      <i style:left="{R - HALF + now.hsv[1] * 2 * HALF}px" style:top="{R + HALF - now.hsv[2] * 2 * HALF}px"></i>
    </div>
  {/if}
</div>
