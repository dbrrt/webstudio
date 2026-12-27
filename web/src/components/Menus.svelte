<script lang="ts">
  import { flushSync } from "svelte";
  import { available, showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import { MENUS, PATH_MENUS, type Entry } from "../menus.ts";
  import Icon from "./Icon.svelte";
  import { tr } from "../i18n.ts";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();

  const menus = $derived(app.kind === "paths" ? PATH_MENUS : MENUS);
  let open = $state(-1);
  /** The title of the open submenu. */
  let sub = $state("");
  /** The title that Tab stops at. */
  let stop = $state(0);
  let bar: HTMLElement;

  const ITEMS = ":scope > button:not(:disabled), :scope > .menu > button";
  const buttons = (list: Element) => [...list.querySelectorAll<HTMLElement>(ITEMS)];

  function show(i: number, focus = false) {
    [open, sub] = [i, ""];
    if (i >= 0) stop = i;
    flushSync();
    if (focus) buttons(bar.querySelector("[role=menu]")!)[0]?.focus();
  }

  function showSub(title: string, from: HTMLElement, focus: boolean) {
    sub = title;
    flushSync();
    if (focus) buttons(from.parentElement!.querySelector("[role=menu]")!)[0]?.focus();
  }

  function choose(a: Action) {
    show(-1);
    // Afterwards the keyboard acts on the image, also when a dialog closes.
    if (app.doc) app.renderer.canvas.focus({ preventScroll: true });
    void a.run();
  }

  function toTitle(i: number, focusItem: boolean) {
    const next = (i + menus.length) % menus.length;
    if (focusItem) return show(next, true);
    if (open >= 0) show(next);
    stop = next;
    buttons(bar)[next]!.focus();
  }

  function key(e: KeyboardEvent) {
    // Shortcuts wait until the menu is closed.
    if (open >= 0) e.stopPropagation();
    const on = e.target as HTMLElement;
    const list = on.closest("[role=menu]");
    const parent = list?.parentElement!.closest("[role=menu]") ? list.parentElement!.querySelector<HTMLElement>("button") : null;
    if (e.key === "Tab") return show(-1);
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    if (!list) {
      const at = open >= 0 ? open : buttons(bar).indexOf(on);
      if (e.key === "ArrowLeft" || e.key === "ArrowRight") toTitle(at + (e.key === "ArrowRight" ? 1 : -1), false);
      else if (e.key === "ArrowDown") show(at, true);
      else if (e.key === "Escape" && open >= 0) show(-1);
      else return;
    } else if ((e.key === "ArrowLeft" || e.key === "Escape") && parent) {
      parent.focus();
      sub = "";
    } else if (e.key === "Escape") {
      show(-1);
      buttons(bar)[stop]!.focus();
    } else if (e.key === "ArrowRight" && on.ariaHasPopup) on.click();
    else if (e.key === "ArrowLeft" || e.key === "ArrowRight") toTitle(open + (e.key === "ArrowRight" ? 1 : -1), true);
    else {
      const all = buttons(list);
      const at = all.indexOf(on);
      const starts = (b: HTMLElement) => b.querySelector("span")!.textContent!.toLowerCase().startsWith(e.key.toLowerCase());
      const to = e.key === "ArrowDown" ? all[(at + 1) % all.length]
        : e.key === "ArrowUp" ? all.at(at - 1)
        : e.key === "Home" ? all[0]
        : e.key === "End" ? all.at(-1)
        : e.key.length === 1 && e.key !== " " ? [...all.slice(at + 1), ...all.slice(0, at + 1)].find(starts) : undefined;
      if (!to) return;
      to.focus();
    }
    e.preventDefault();
    e.stopPropagation();
  }
</script>

<!-- Entering is not enough: the browser also reports it when a menu opens under a pointer at rest. -->
{#snippet item(a: Action, text: string | undefined, nested: boolean)}
  <button type="button" role={a.on ? "menuitemcheckbox" : "menuitem"} tabindex="-1" aria-checked={a.on?.()} disabled={!available(app, a)}
    onpointermove={() => !nested && sub && (sub = "")} onclick={() => choose(a)}>
    <i>{#if a.on?.()}<Icon name="check" />{/if}</i><span>{text ?? a.title}{a.asks ? "…" : ""}</span>{#if a.keys}<kbd>{showKeys(a.keys)}</kbd>{/if}
  </button>
{/snippet}

{#snippet menu(title: string, items: Entry[], nested: boolean)}
  <div role="menu" aria-label={title}>
    {#each items as e, i (i)}
      {#if e === "-"}
        <hr />
      {:else if "items" in e}
        <div class="menu" role="none">
          <button type="button" role="menuitem" tabindex="-1" aria-haspopup="menu" aria-expanded={sub === e.title}
            onpointermove={(p) => sub !== e.title && showSub(e.title, p.currentTarget, false)} onclick={(c) => showSub(e.title, c.currentTarget, c.detail === 0)}>
            <i></i><span>{e.title}</span><Icon name="right" />
          </button>
          {#if sub === e.title}{@render menu(e.title, e.items, true)}{/if}
        </div>
      {:else}
        {@render item(action(e.id), e.text, nested)}
      {/if}
    {/each}
  </div>
{/snippet}

{#if open >= 0}
  <!-- Takes the click that closes a menu, so that it does not paint. -->
  <div class="shade" role="presentation" onpointerdown={() => show(-1)}></div>
{/if}
<div id="menus" role="menubar" aria-label={tr("Main menu")} tabindex="-1" bind:this={bar} onkeydown={key}>
  {#each menus as m, i (m.title)}
    <div class="menu" role="none">
      <button type="button" role="menuitem" tabindex={stop === i ? 0 : -1} aria-haspopup="menu" aria-expanded={open === i}
        onpointermove={() => open >= 0 && open !== i && show(i)} onclick={(e) => show(open === i ? -1 : i, open !== i && e.detail === 0)}><span>{m.title}</span></button>
      {#if open === i}{@render menu(m.title, m.items, false)}{/if}
    </div>
  {/each}
</div>
