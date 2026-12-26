<script lang="ts">
  import type { App } from "../app.svelte.ts";
  import type { Doc } from "../engine.ts";
  import { toHex, toHsl, type Color } from "../color.ts";
  import { tr } from "../i18n.ts";
  let { app, doc }: { app: App; doc: Doc } = $props();

  const at = $derived.by(() => {
    if (!app.pointer) return null;
    const [x, y] = app.pointer.map(Math.floor) as [number, number];
    return x >= 0 && y >= 0 && x < doc.width && y < doc.height ? { x, y } : null;
  });
  const px = $derived.by(() => {
    void app.state; // a new one arrives with every change
    return at ? [...app.engine.composite(at.x, at.y, 1, 1)] : null;
  });
  const color = $derived(px?.[3] ? (px.slice(0, 3) as Color) : null);
  const hsl = $derived(color && toHsl(color));
  const box = $derived.by(() => {
    void app.state;
    return app.moving.length ? app.engine.extent(app.moving) : null;
  });
  const rows = $derived([
    [tr("Position"), at ? `${at.x}, ${at.y}` : "–"],
    [tr("Color"), color ? toHex(color) : px ? tr("Transparent") : "–"],
    [tr("Red, green, blue"), color ? color.join(", ") : "–"],
    [tr("Hue, saturation, lightness"), hsl ? `${Math.round(hsl[0])}°, ${Math.round(hsl[1] * 100)}%, ${Math.round(hsl[2] * 100)}%` : "–"],
    [tr("Opacity"), px ? `${Math.round((px[3]! / 255) * 100)}%` : "–"],
    [tr("Layer starts at"), box ? `${box.x}, ${box.y}` : "–"],
    [tr("Layer size"), box ? `${box.w} × ${box.h} px` : "–"],
  ] as const);
</script>

<dl class="info">{#each rows as [name, value] (name)}<dt>{name}</dt><dd>{value}</dd>{/each}</dl>
