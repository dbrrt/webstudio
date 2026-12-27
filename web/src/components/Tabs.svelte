<script lang="ts">
  import { closeDocument } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import IconButton from "./IconButton.svelte";
  import { tr } from "../i18n.ts";
  let { app }: { app: App } = $props();

  let dragged = $state(0);
  let over = $state(0);
  let from = $state<{ id: number; x: number; y: number } | null>(null);
  let moved = false;

  function tabAt(x: number, y: number): number {
    const hit = document.elementFromPoint(x, y)?.closest("#tabs .tab");
    const buttons = [...document.querySelectorAll("#tabs .tab > button:first-child")];
    const at = buttons.findIndex((b) => b.closest(".tab") === hit);
    return at < 0 ? 0 : app.state.documents[at]?.id ?? 0;
  }

  function down(e: PointerEvent, id: number) {
    if (e.button !== 0) return;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    from = { id, x: e.clientX, y: e.clientY };
    moved = false;
  }

  function move(e: PointerEvent) {
    if (!from) return;
    if (!moved && Math.hypot(e.clientX - from.x, e.clientY - from.y) < 4) return;
    if (!moved) {
      moved = true;
      dragged = from.id;
      app.run("document.activate", { id: from.id });
    }
    over = tabAt(e.clientX, e.clientY);
  }

  function up() {
    const id = dragged;
    const toId = over;
    const start = from;
    from = null;
    dragged = over = 0;
    if (!start || !moved || !id || !toId || id === toId) return;
    const to = app.state.documents.findIndex((d) => d.id === toId);
    if (to >= 0) app.run("document.order", { id, to });
  }

  function click(id: number) {
    if (moved) {
      moved = false;
      return;
    }
    app.run("document.activate", { id });
  }
</script>

{#if app.state.documents.length}
  <nav id="tabs" aria-label={tr("Documents")}>
    {#each app.state.documents as d (d.id)}
      <div class={["tab", { active: d.id === app.doc?.id, dragging: dragged === d.id, over: over === d.id && dragged !== d.id }]}>
        <button type="button" aria-current={d.id === app.doc?.id ? "true" : undefined} title={app.unsaved(d.id) ? tr("Has unsaved changes") : ""}
          onclick={() => click(d.id)} onpointerdown={(e) => down(e, d.id)} onpointermove={move} onpointerup={up} onpointercancel={up}>{d.name}{app.unsaved(d.id) ? " •" : ""}</button>
        <IconButton name="close" label={tr`Close ${d.name}`} onclick={() => closeDocument(app, d.id)} />
      </div>
    {/each}
  </nav>
{/if}
