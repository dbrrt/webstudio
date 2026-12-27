<script lang="ts">
  import { available, NEW_ADJUSTMENTS, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { baseOf, LABELS, MODES, type Doc, type Layer, type Mode } from "../engine.ts";
  import type { Icon } from "../icons.ts";
  import IconButton from "./IconButton.svelte";
  import Panel from "./Panel.svelte";
  import Slider from "./Slider.svelte";
  import Thumb from "./Thumb.svelte";
  import { named, tr } from "../i18n.ts";
  let { app, doc, action }: { app: App; doc: Doc; action: (id: string) => Action } = $props();

  let dragged = $state(0);
  let over = $state(0);
  let words = $state("");
  let kind = $state("");
  const KINDS: [string, string, (l: Layer) => boolean][] = [
    ["pixel", tr("Pixels"), (l) => l.kind === "pixel" && !l.text && !l.shape && !l.cover], ["text", tr("Text"), (l) => !!l.text], ["shape", tr("Shapes"), (l) => !!l.shape], ["fill", tr("Fills"), (l) => !!l.cover],
    ["group", tr("Groups"), (l) => l.kind === "group"], ["adjustment", tr("Adjustments"), (l) => l.kind === "adjustment"],
    ...LABELS.slice(1).map((c): [string, string, (l: Layer) => boolean] => [c, tr`${named(c)} label`, (l) => l.label === c]),
  ];
  const layer = $derived(app.layer);
  const percent = (v: number) => `${Math.round(v * 100)}%`;

  /** Top layer first, with the contents of a group below it. */
  const rows = $derived.by(() => {
    const out: { layer: Layer; depth: number }[] = [];
    const walk = (parent: number, depth: number) => {
      for (const l of doc.layers.filter((x) => x.parent === parent).reverse()) {
        out.push({ layer: l, depth });
        if (l.kind === "group") walk(l.id, depth + 1);
      }
    };
    walk(0, 0);
    const find = words.trim().toLowerCase();
    if (!find && !kind) return out;
    const fits = KINDS.find(([k]) => k === kind)?.[2] ?? (() => true);
    return out.filter(({ layer: l }) => l.name.toLowerCase().includes(find) && fits(l)).map(({ layer: l }) => ({ layer: l, depth: 0 }));
  });

  const about = (l: Layer) =>
    [l.kind === "pixel" ? (l.text ? tr("Text") : l.shape ? tr("Shape") : l.cover ? tr("Fill") : "") : named(l.kind), l.style ? tr("Styled") : "", l.filters.length ? tr("Filtered") : "", baseOf(doc, l) ? tr("Clipped") : "", l.mode === "normal" ? "" : named(l.mode), l.opacity < 1 ? percent(l.opacity) : "",
      l.delay ? `${l.delay} ms` : "", l.link ? tr("Linked") : "", locks(l) ? tr("Partly locked") : "", l.mask ? (l.mask_enabled ? tr("Masked") : tr("Mask off")) : ""].filter(Boolean).join(", ");

  function drop(e: DragEvent, on: Layer) {
    if (!dragged) return;
    e.preventDefault();
    const id = dragged;
    dragged = over = 0;
    if (id === on.id) return;
    if (on.kind === "group") {
      const inside = doc.layers.filter((x) => x.parent === on.id && x.id !== id);
      app.run("layer.arrange", { id, parent: on.id, above: inside.at(-1)?.id ?? 0 });
    } else app.run("layer.arrange", { id, parent: on.parent, above: on.id });
  }

  /** Ctrl adds or takes away one layer, and Shift adds all up to it. */
  function choose(e: MouseEvent, l: Layer) {
    if (!e.shiftKey) return app.choose(l.id, e.ctrlKey || e.metaKey);
    const ids = rows.map((r) => r.layer.id);
    const [a, b] = [ids.indexOf(doc.layer), ids.indexOf(l.id)].sort((x, y) => x - y) as [number, number];
    app.also = ids.slice(Math.max(0, a), b + 1).filter((id) => id !== doc.layer);
  }

  /** The canvas in small, at most 28 pixels each way. */
  const small = $derived.by(() => {
    const k = 28 / Math.max(doc.width, doc.height);
    return { width: Math.max(1, Math.round(doc.width * k)), height: Math.max(1, Math.round(doc.height * k)) };
  });
  const locks = (l: Layer) => l.lock_alpha || l.lock_pixels || l.lock_position;

  const BUTTONS: [string, Icon][] = $derived(app.kind === "paths"
    ? [["layer-add", "plus"], ["layer-group", "group"], ["layer-duplicate", "copy"], ["layer-up", "up"], ["layer-down", "down"], ["layer-delete", "trash"]]
    : [["layer-add", "plus"], ["layer-group", "group"], ["layer-duplicate", "copy"], ["mask-add", "mask"], ["layer-up", "up"], ["layer-down", "down"], ["layer-delete", "trash"]]);
</script>

<Panel {app} name="layers">
  {#if layer}
    <section class="properties" aria-label={tr("Layer settings")}>
      <label class="row"><span>{tr("Blend")}</span>
        <select aria-label={tr("Blend mode")} value={layer.through ? "through" : layer.mode}
          onchange={(e) => e.currentTarget.value === "through" ? app.run("layer.set", { id: layer.id, through: true }) : app.setLayers({ mode: e.currentTarget.value as Mode })}>
          {#if layer.kind === "group"}<option value="through" disabled={!!layer.style}>{tr("Pass through")}</option>{/if}
          {#each MODES as m (m)}<option value={m}>{named(m)}</option>{/each}
        </select>
      </label>
      {#key layer.id}
        <Slider label={tr("Layer opacity")} value={layer.opacity} min={0} max={1} step={0.01} show={percent} set={(opacity, key) => app.setLayers({ opacity }, key)} />
        {#if layer.style || layer.fill < 1}
          <Slider label={tr("Opacity without effects")} value={layer.fill} min={0} max={1} step={0.01} show={percent} set={(fill, key) => app.follow("layer.set", { id: layer.id, fill }, key)} />
        {/if}
      {/key}
      {#if app.kind !== "paths"}
        <label class="check"><input type="checkbox" checked={layer.clip} disabled={!layer.clip && !available(app, action("layer-clip"))}
          onchange={(e) => {
            action("layer-clip").run();
            // The engine can refuse, and then the box has to follow.
            e.currentTarget.checked = !!app.layer?.clip;
          }} />{tr("Clip to layer below")}</label>
      {/if}
    </section>
  {/if}
  <div class="find">
    <input type="search" aria-label={tr("Find layers")} placeholder={tr("Find")} bind:value={words} />
    <select aria-label={tr("Show kind of layer")} bind:value={kind}><option value="">{tr("All")}</option>{#each KINDS as [k, text] (k)}<option value={k}>{text}</option>{/each}</select>
  </div>
  <ul class="stack" aria-label={tr("Layers, top first")}>
    {#each rows as { layer: l, depth } (l.id)}
      <li class={["layer", l.label !== "none" && `label-${l.label}`, { active: l.id === doc.layer, also: app.also.includes(l.id), over: over === l.id && dragged !== l.id }]} style:padding-inline-start={`${(depth + (baseOf(doc, l) ? 1 : 0)) * 16}px`} draggable="true"
        ondragstart={() => (dragged = l.id)} ondragend={() => (dragged = over = 0)}
        ondragover={(e) => dragged && (e.preventDefault(), (over = l.id))} ondragleave={() => (over = 0)} ondrop={(e) => drop(e, l)}>
        <IconButton name={l.visible ? "eye" : "hidden"} label={l.visible ? tr`Hide ${l.name}` : tr`Show ${l.name}`} onclick={() => app.run("layer.set", { id: l.id, visible: !l.visible })} />
        {#if l.kind === "pixel"}<Thumb {app} id={l.id} {...small} />{/if}
        <button type="button" class="name" aria-label={tr`Layer ${l.name}`} aria-current={l.id === doc.layer ? "true" : undefined} aria-pressed={app.also.length ? l.id === doc.layer || app.also.includes(l.id) : undefined}
          onclick={(e) => choose(e, l)} ondblclick={() => action("rename").run()}>
          <span>{l.name}</span>{#if about(l)}<small>{about(l)}</small>{/if}
        </button>
        <IconButton name={l.locked ? "lock" : "unlock"} label={l.locked ? tr`Unlock ${l.name}` : tr`Lock ${l.name}`} onclick={() => app.run("layer.set", { id: l.id, locked: !l.locked })} />
      </li>
    {:else}
      <li class="note">{tr("No layer fits.")}</li>
    {/each}
  </ul>
  <footer>
    {#each BUTTONS as [id, name] (id)}
      <IconButton {name} label={action(id).title} disabled={!available(app, action(id))} onclick={action(id).run} />
    {/each}
    {#if app.kind !== "paths"}
      <select aria-label={tr("Add adjustment")} onchange={(e) => {
        const settings = NEW_ADJUSTMENTS[e.currentTarget.value];
        e.currentTarget.value = "";
        if (settings) app.run("layer.add_adjustment", { settings });
      }}>
        <option value="">{tr("Adjust")}</option>
        {#each Object.keys(NEW_ADJUSTMENTS) as k (k)}<option value={k}>{tr(k)}</option>{/each}
      </select>
    {/if}
  </footer>
</Panel>
