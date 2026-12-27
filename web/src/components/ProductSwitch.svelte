<script lang="ts">
  import { flushSync } from "svelte";
  import type { App, ProductKind as Kind } from "../app.svelte.ts";
  import { tr } from "../i18n.ts";
  import { DOCS, PRODUCTS, SUITE, href, iconHref } from "../products.ts";
  import { toolsOf } from "../tools.ts";
  import type { Icon as IconName } from "../icons.ts";
  import Icon from "./Icon.svelte";

  let { kind = "home", app, tool: given }: { kind?: Kind | "home"; app?: App; tool?: { label: string; icon?: IconName } } = $props();
  let open = $state(false);
  let box: HTMLElement;
  const tool = $derived(given ?? (app && toolsOf(app).find((t) => t.name === app.tool)));
  const names: Record<string, string> = { sound: "SoundFool", film: "FilmFool", fig: "FigFool", texture: "TextureFool" };
  const name = $derived(tool?.label ?? names[kind ?? ""] ?? "WebStudio");

  const items = $derived([
    { name: SUITE.name, href: href(SUITE.path, kind), icon: iconHref(SUITE.icon, kind), current: kind === "home" },
    ...PRODUCTS.map((p) => ({ name: p.name, href: href(p.path, kind), icon: iconHref(p.icon, kind), current: kind === p.kind })),
    { name: DOCS.name, href: href(DOCS.path, kind), icon: iconHref(DOCS.icon, kind), current: false },
  ]);

  function show(next: boolean) {
    open = next;
    flushSync();
    if (next) box.querySelector<HTMLElement>("[role=menuitem]")?.focus();
  }

  function key(e: KeyboardEvent) {
    if (!open) return;
    const all = [...box.querySelectorAll<HTMLElement>("[role=menuitem]")];
    const at = all.indexOf(e.target as HTMLElement);
    if (e.key === "Escape") {
      show(false);
      box.querySelector("button")!.focus();
    } else if (e.key === "ArrowDown") all[(at + 1) % all.length]?.focus();
    else if (e.key === "ArrowUp") all[(at - 1 + all.length) % all.length]?.focus();
    else if (e.key === "Home") all[0]?.focus();
    else if (e.key === "End") all.at(-1)?.focus();
    else return;
    e.preventDefault();
  }
</script>

{#if open}
  <div class="shade" role="presentation" onpointerdown={() => show(false)}></div>
{/if}
<div id="products" bind:this={box}>
  <button type="button" class={["brand", { logo: kind === "home" }]} aria-haspopup="menu" aria-expanded={open} aria-label={tr("Choose a product")}
    onclick={() => show(!open)} onkeydown={key}>
    {#if tool?.icon}
      <span class="tool"><Icon name={tool.icon} /></span>
    {:else}
      <img src={iconHref(SUITE.icon, kind)} alt="" width={kind === "home" ? 48 : 18} height={kind === "home" ? 48 : 18} />
    {/if}
    {#if kind !== "home"}<span>{name}</span>{/if}
    <Icon name="down" />
  </button>
  {#if open}
    <div role="menu" aria-label={tr("Products")} tabindex="-1" onkeydown={key}>
      {#each items as item (item.name)}
        <a role="menuitem" href={item.href} aria-current={item.current ? "page" : undefined}>
          <img src={item.icon} alt="" width="20" height="20" />
          <span>{item.name}</span>
        </a>
      {/each}
    </div>
  {/if}
</div>
