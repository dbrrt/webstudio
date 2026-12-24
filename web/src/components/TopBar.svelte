<script lang="ts">
  import { showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  import ActionButton from "./ActionButton.svelte";
  import IconButton from "./IconButton.svelte";
  import Menus from "./Menus.svelte";
  let { app, action }: { app: App; action: (id: string) => Action } = $props();
</script>

<header id="top">
  <strong class="brand">WebStudio</strong>
  <Menus {app} {action} />
  <IconButton name="undo" label={app.doc?.undo ? `Undo: ${app.doc.undo}` : "Undo"} disabled={!app.doc?.undo} onclick={action("undo").run} />
  <IconButton name="redo" label={app.doc?.redo ? `Redo: ${app.doc.redo}` : "Redo"} disabled={!app.doc?.redo} onclick={action("redo").run} />
  <IconButton name="search" label={`Find an action (${showKeys("Mod+K")})`} onclick={action("find").run} />
  <ActionButton {app} action={action("export")} text="Export" primary />
</header>
