<script lang="ts">
  import { MAC, showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { pressed } from "../shortcuts.ts";
  import Modal from "./Modal.svelte";
  let { app, all, done }: { app: App; all: Action[]; done: () => void } = $props();

  let text = $state("");
  /** The action that waits for its keys. */
  let waiting = $state("");
  let message = $state("");
  const shown = $derived.by(() => {
    const words = text.toLowerCase().split(/\s+/);
    return all.filter((a) => words.every((w) => a.title.toLowerCase().includes(w)));
  });
  const title = (id: string) => all.find((a) => a.id === id)?.title ?? id;

  function key(e: KeyboardEvent) {
    if (!waiting) return;
    if (e.key === "Tab") return void (waiting = "");
    // Nothing else acts on these keys, not even the form.
    e.preventDefault();
    e.stopPropagation();
    if (e.key === "Escape") return void (waiting = "");
    const got = pressed(e, MAC);
    if (!got) return;
    if ("problem" in got) return void (message = got.problem);
    const from = app.shortcuts.set(waiting, got.keys);
    message = `${title(waiting)}: ${showKeys(got.keys)}.${from ? ` “${title(from)}” does not have these keys any more.` : ""}`;
    waiting = "";
  }
</script>

<Modal label="Shortcuts" onclose={done}>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="shortcuts" onkeydowncapture={key}>
    <h2>Shortcuts</h2>
    <p class="note">Choose the keys of an action, then press the new ones. Escape keeps the old ones.</p>
    <input type="text" placeholder="Find an action" aria-label="Find an action" bind:value={text} />
    <ul>
      {#each shown as a (a.id)}
        <li>
          <span>{a.title}</span>
          <button type="button" aria-label="Keys for {a.title}: {a.keys ? showKeys(a.keys) : 'none'}" class={{ waiting: waiting === a.id }}
            onclick={() => ([waiting, message] = [a.id, ""])} onblur={() => (waiting = "")}>{waiting === a.id ? "Press keys" : a.keys ? showKeys(a.keys) : "None"}</button>
          <button type="button" aria-label="Remove the keys of {a.title}" disabled={!a.keys} onclick={() => { app.shortcuts.set(a.id, ""); message = `${a.title} has no keys now.`; }}>Remove</button>
        </li>
      {:else}
        <li class="note">No action matches. Try a shorter word.</li>
      {/each}
    </ul>
    <p role="status">{message}</p>
    <div class="buttons">
      <button type="button" onclick={() => { app.shortcuts.reset(); message = "All shortcuts are as they were at first."; }}>Reset all</button>
      <button type="button" class="primary" onclick={(e) => e.currentTarget.closest("dialog")!.close()}>Done</button>
    </div>
  </div>
</Modal>
