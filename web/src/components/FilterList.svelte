<script lang="ts">
  import { editFilter, filterOf, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import type { Kept, Layer } from "../engine.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  import { tr } from "../i18n.ts";
  let { app, layer, action }: { app: App; layer: Layer; action: (id: string) => Action } = $props();
  const rows = $derived(layer.filters.map((k) => ({ k, f: filterOf(k) })));
  const set = (filters: Kept[]) => app.change("layer.set_filters", { id: layer.id, filters });
  const swap = (a: number, b: number) => set(layer.filters.with(a, layer.filters[b]!).with(b, layer.filters[a]!));
</script>

<div role="group" aria-label={tr("Filters, first to last")} class="filters">
  {#each rows as { k, f }, i (i)}
    <div class="row">
      <input type="checkbox" aria-label={tr`${f.title} on`} checked={k.on} onchange={() => set(layer.filters.with(i, { ...k, on: !k.on }))} />
      <button type="button" class="name" aria-label={tr`Change ${f.title}`} disabled={!f.fields.length} onclick={() => editFilter(app, layer, i)}>{f.title}</button>
      <IconButton name="up" label={tr`Apply ${f.title} earlier`} disabled={i === 0} onclick={() => swap(i, i - 1)} />
      <IconButton name="down" label={tr`Apply ${f.title} later`} disabled={i === layer.filters.length - 1} onclick={() => swap(i, i + 1)} />
      <IconButton name="trash" label={tr`Delete ${f.title}`} onclick={() => set(layer.filters.toSpliced(i, 1))} />
    </div>
  {/each}
  <div class="row">
    {#if layer.filter_mask}
      <label class="check"><input type="checkbox" aria-label={tr("Paint on filter mask")} bind:checked={() => app.editFilterMask, (on) => app.paintOn(on ? "filter_mask" : "pixels")} />{tr("Paint filter mask")}</label>
      <ActionButton {app} action={action("filter-mask-delete")} text={tr("Delete")} />
    {:else}
      <ActionButton {app} action={action("filter-mask-add")} text={tr("Add filter mask")} />
    {/if}
  </div>
</div>
