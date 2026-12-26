<script lang="ts">
  import { available, showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import Modal from "./Modal.svelte";
  import { tr } from "../i18n.ts";
  let { app, all, done }: { app: App; all: Action[]; done: () => void } = $props();

  let text = $state("");
  let at = $state(0);
  let list: HTMLUListElement;
  const shown = $derived.by(() => {
    const words = text.toLowerCase().split(/\s+/);
    return all.filter((a) => a.id !== "find" && available(app, a) && words.every((w) => a.title.toLowerCase().includes(w)));
  });
  $effect(() => list.children[at]?.scrollIntoView({ block: "nearest" }));

  function choose(a: Action | undefined) {
    if (!a) return;
    done(); // first, because the action may open a dialog of its own
    void a.run();
  }
  function key(e: KeyboardEvent) {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") at = (at + (e.key === "ArrowDown" ? 1 : -1) + shown.length) % Math.max(1, shown.length);
    else if (e.key === "Enter") choose(shown[at]);
    else return;
    e.preventDefault();
  }
</script>

<Modal label={tr("Find an action")} finder onclose={done}>
  <input type="text" placeholder={tr("Find an action")} aria-label={tr("Find an action")} role="combobox" aria-expanded="true" aria-controls="finder-list"
    aria-activedescendant={shown.length ? `finder-${at}` : undefined} bind:value={text} oninput={() => (at = 0)} onkeydown={key} />
  <ul id="finder-list" role="listbox" bind:this={list}>
    {#each shown as a, i (a.id)}
      <!-- svelte-ignore a11y_click_events_have_key_events (the text field handles keys) -->
      <li id={`finder-${i}`} role="option" aria-selected={i === at} onclick={() => choose(a)}><span>{a.title}</span>{#if a.keys}<kbd>{showKeys(a.keys)}</kbd>{/if}</li>
    {:else}
      <li class="note">{tr("No action matches. Try a shorter word.")}</li>
    {/each}
  </ul>
</Modal>
