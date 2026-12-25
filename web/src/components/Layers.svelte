<script lang="ts">
  import { available, NEW_ADJUSTMENTS, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { baseOf, MODES, type Doc, type Layer, type Mode } from "../engine.ts";
  import type { Icon } from "../icons.ts";
  import IconButton from "./IconButton.svelte";
  import Panel from "./Panel.svelte";
  import Slider from "./Slider.svelte";
  let { app, doc, action }: { app: App; doc: Doc; action: (id: string) => Action } = $props();

  let dragged = $state(0);
  let over = $state(0);
  const layer = $derived(app.layer);
  const sentence = (s: string) => (s[0]!.toUpperCase() + s.slice(1)).replaceAll("_", " ");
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
    return out;
  });

  const about = (l: Layer) =>
    [l.kind === "pixel" ? (l.text ? "Text" : l.shape ? "Shape" : "") : sentence(l.kind), l.style ? "Styled" : "", l.filters.length ? "Filtered" : "", baseOf(doc, l) ? "Clipped" : "", l.mode === "normal" ? "" : sentence(l.mode), l.opacity < 1 ? percent(l.opacity) : "",
      l.mask ? (l.mask_enabled ? "Masked" : "Mask off") : ""].filter(Boolean).join(", ");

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

  const BUTTONS: [string, Icon][] = [["layer-add", "plus"], ["layer-group", "group"], ["layer-duplicate", "copy"], ["mask-add", "mask"], ["layer-up", "up"], ["layer-down", "down"], ["layer-delete", "trash"]];
</script>

<Panel {app} name="layers">
  {#if layer}
    <section class="properties" aria-label="Layer settings">
      <label class="row"><span>Blend</span>
        <select aria-label="Blend mode" value={layer.through ? "through" : layer.mode}
          onchange={(e) => app.run("layer.set", { id: layer.id, ...(e.currentTarget.value === "through" ? { through: true } : { mode: e.currentTarget.value as Mode }) })}>
          {#if layer.kind === "group"}<option value="through">Pass through</option>{/if}
          {#each MODES as m (m)}<option value={m}>{sentence(m)}</option>{/each}
        </select>
      </label>
      {#key layer.id}
        <Slider label="Layer opacity" value={layer.opacity} min={0} max={1} step={0.01} show={percent} set={(opacity, key) => app.run("layer.set", { id: layer.id, opacity }, key)} />
        {#if layer.kind === "pixel" && (layer.style || layer.fill < 1)}
          <Slider label="Opacity without effects" value={layer.fill} min={0} max={1} step={0.01} show={percent} set={(fill, key) => app.run("layer.set", { id: layer.id, fill }, key)} />
        {/if}
      {/key}
      <label class="check"><input type="checkbox" checked={layer.clip} disabled={!layer.clip && !available(app, action("layer-clip"))}
        onchange={(e) => {
          action("layer-clip").run();
          // The engine can refuse, and then the box has to follow.
          e.currentTarget.checked = !!app.layer?.clip;
        }} />Clip to layer below</label>
    </section>
  {/if}
  <ul class="stack" aria-label="Layers, top first">
    {#each rows as { layer: l, depth } (l.id)}
      <li class={["layer", { active: l.id === doc.layer, over: over === l.id && dragged !== l.id }]} style:padding-inline-start={`${(depth + (baseOf(doc, l) ? 1 : 0)) * 16}px`} draggable="true"
        ondragstart={() => (dragged = l.id)} ondragend={() => (dragged = over = 0)}
        ondragover={(e) => dragged && (e.preventDefault(), (over = l.id))} ondragleave={() => (over = 0)} ondrop={(e) => drop(e, l)}>
        <IconButton name={l.visible ? "eye" : "hidden"} label={`${l.visible ? "Hide" : "Show"} ${l.name}`} onclick={() => app.run("layer.set", { id: l.id, visible: !l.visible })} />
        <button type="button" class="name" aria-label={`Layer ${l.name}`} aria-current={l.id === doc.layer ? "true" : undefined}
          onclick={() => l.id !== doc.layer && app.run("layer.activate", { id: l.id })} ondblclick={() => action("rename").run()}>
          <span>{l.name}</span>{#if about(l)}<small>{about(l)}</small>{/if}
        </button>
        <IconButton name={l.locked ? "lock" : "unlock"} label={`${l.locked ? "Unlock" : "Lock"} ${l.name}`} onclick={() => app.run("layer.set", { id: l.id, locked: !l.locked })} />
      </li>
    {/each}
  </ul>
  <footer>
    {#each BUTTONS as [id, name] (id)}
      <IconButton {name} label={action(id).title} disabled={!available(app, action(id))} onclick={action(id).run} />
    {/each}
    <select aria-label="Add adjustment" onchange={(e) => {
      const settings = NEW_ADJUSTMENTS[e.currentTarget.value];
      e.currentTarget.value = "";
      if (settings) app.run("layer.add_adjustment", { settings });
    }}>
      <option value="">Adjust</option>
      {#each Object.keys(NEW_ADJUSTMENTS) as k (k)}<option>{k}</option>{/each}
    </select>
  </footer>
</Panel>
