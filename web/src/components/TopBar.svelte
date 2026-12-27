<script lang="ts">
  import { showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  import Menus from "./Menus.svelte";
  import ProductSwitch from "./ProductSwitch.svelte";
  import { tr } from "../i18n.ts";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();
</script>

<header id="top">
  <ProductSwitch kind={app.kind} {app} />
  <Menus {app} {action} />
  <IconButton name="undo" label={app.doc?.undo ? tr`Undo: ${app.doc.undo}` : tr("Undo")} disabled={!app.doc?.undo} onclick={action("undo").run} />
  <IconButton name="redo" label={app.doc?.redo ? tr`Redo: ${app.doc.redo}` : tr("Redo")} disabled={!app.doc?.redo} onclick={action("redo").run} />
  <IconButton name="search" label={tr`Find an action (${showKeys("Mod+K")})`} onclick={action("find").run} />
  <ActionButton {app} action={action("export")} text={tr("Export")} primary />
</header>
